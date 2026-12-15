// modkit's host on the Switch: Project Horizons' Luau mods in the running game, from an exlaunch module. As the recomp's
// host (runtime/src/mods.cpp), with the game's own memory and threads: guest addresses are the console's.
// The mods' bytecode is a RomFS file, modkit/mods.bin (tools/pack.py makes it and files.s); hooks go through stubs.s.
#include <atomic>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <malloc.h>
#include <new>
#include <string>

#include "lib.hpp"
#include "lib/nx/nx.h"
#include "nn/fs.hpp"
#include "nn/os.hpp"

#include "modkit.h"
#include "modkit_switch.hpp"

namespace nn::fs {
// The SDK has these, exlaunch's headers don't
Result DeleteFile(char const* path);
Result RenameFile(char const* from, char const* to);
struct CommitOption;
Result Commit(char const* mount, CommitOption const& option);  // the two the game commits its save with
Result Commit(char const* const* mounts, int count);
}

// What the game reads its controllers with, each frame (the recomp's mods_frame is in the same ones, hle_hid.cpp)
namespace nn::hid {
struct NpadFullKeyState;
struct NpadHandheldState;
struct NpadJoyDualState;
struct NpadStyleSet {
    uint32_t bits;
};
NpadStyleSet GetNpadStyleSet(const unsigned int& id);
void GetNpadState(NpadFullKeyState* state, const unsigned int& id);
void GetNpadState(NpadHandheldState* state, const unsigned int& id);
void GetNpadState(NpadJoyDualState* state, const unsigned int& id);
int GetNpadStates(NpadFullKeyState* states, int count, const unsigned int& id);
int GetNpadStates(NpadHandheldState* states, int count, const unsigned int& id);
int GetNpadStates(NpadJoyDualState* states, int count, const unsigned int& id);
}  // namespace nn::hid

namespace {

constexpr const char* kVersion = "3.0.3";
constexpr const char* kModsDir = "mods";       // in files.s: "mods/<mod>/<file>.luau"
constexpr const char* kSdDir = "sd:/modkit";   // the log, on the SD card
constexpr const char* kLogPath = "sd:/modkit/log.txt";
constexpr const char* kDataDir = "sd:/modkit/data";  // each mod's game.data, <mod>.json

mk_state* g_mods = nullptr;

// The process's memory (svcGetInfo: 6 what it may use, 7 what it uses)
uint64_t memory_info(uint32_t type) {
    uint64_t out = 0;
    svcGetInfo(&out, type, CUR_PROCESS_HANDLE, 0);
    return out;
}
uint64_t g_used_at_load = 0;
std::atomic<uint64_t> g_frame{0};
uintptr_t g_main_thread = 0;  // nnMain's

// ---- the log: the debug output (an emulator's log), and sd:/modkit/log.txt -----------------------------------------
//
// Until the first frame each line is written at once (a crash at the boot keeps them all). From then on lines wait in
// memory and a thread of the module's writes them once a second: on a Switch one write took the SD card up to 0.4 s,
// so a mod's print on the game's thread was a stutter, and fewer writes leave the card to the game.

bool g_sd = false;
int64_t g_log_at = 0;
mkswitch::Mutex* g_log_lock = nullptr;
uint64_t g_start_tick = 0;  // nnMain's start: the log's lines say the seconds since
constexpr size_t kLogRoom = 32 << 10;
char g_log_waiting[kLogRoom], g_log_writing[kLogRoom];
size_t g_log_size = 0;       // of g_log_waiting
uint64_t g_log_dropped = 0;  // lines that found it full
bool g_log_later = false;    // the writer runs
nn::os::ThreadType g_log_thread;
alignas(0x1000) char g_log_stack[0x8000];

void append_to_file(const char* text, size_t size) {
    nn::fs::FileHandle file;
    if (R_FAILED(nn::fs::OpenFile(&file, kLogPath, nn::fs::OpenMode_Write | nn::fs::OpenMode_Append))) return;
    const auto flush = nn::fs::WriteOption::CreateOption(nn::fs::WriteOptionFlag_Flush);
    if (R_SUCCEEDED(nn::fs::WriteFile(file, g_log_at, text, size, flush))) g_log_at += int64_t(size);
    nn::fs::CloseFile(file);
}

void write_waiting_data();  // (game.data, below)

void log_writer(void*) {
    uint64_t logged = svcGetSystemTick();
    for (;;) {
        svcSleepThread(100'000'000);
        write_waiting_data();
        if (svcGetSystemTick() - logged < 19'200'000) continue;  // the log: once a second
        logged = svcGetSystemTick();
        g_log_lock->lock();
        const size_t size = std::exchange(g_log_size, 0);
        std::memcpy(g_log_writing, g_log_waiting, size);
        const uint64_t dropped = std::exchange(g_log_dropped, 0);
        g_log_lock->unlock();
        if (size) append_to_file(g_log_writing, size);
        if (dropped) {
            char note[96];
            const int n = std::snprintf(note, sizeof note, "modkit: %lu lines were not logged: too many at once\n", dropped);
            append_to_file(note, size_t(n));
        }
    }
}

void log_later() {
    if (!g_sd || g_log_later || R_FAILED(nn::os::CreateThread(&g_log_thread, log_writer, nullptr, g_log_stack,
                                                              sizeof g_log_stack, 24)))
        return;
    nn::os::SetThreadNamePointer(&g_log_thread, "ModkitLog");
    nn::os::StartThread(&g_log_thread);
    g_log_lock->lock();
    g_log_later = true;
    g_log_lock->unlock();
}

void write_log(const char* text, size_t size) {
    svcOutputDebugString(text, size);
    if (!g_sd) return;

    char line[640];
    const uint64_t ms = (svcGetSystemTick() - g_start_tick) / 19200;
    size_t at = size_t(std::snprintf(line, 32, "%5lu.%02lu ", ms / 1000, ms % 1000 / 10));
    size = std::min(size, sizeof line - at - 1);
    std::memcpy(line + at, text, size);
    at += size;
    line[at++] = '\n';
    g_log_lock->lock();
    if (!g_log_later)
        append_to_file(line, at);
    else if (g_log_size + at <= kLogRoom)
        std::memcpy(g_log_waiting + g_log_size, line, at), g_log_size += at;
    else
        g_log_dropped++;
    g_log_lock->unlock();
}

[[gnu::format(printf, 1, 2)]] void log(const char* format, ...) {
    char text[512];
    va_list args;
    va_start(args, format);
    const int size = std::vsnprintf(text, sizeof text, format, args);
    va_end(args);
    if (size > 0) write_log(text, std::min(size_t(size), sizeof text - 1));
}

void host_log(void*, const char* text) {
    const std::string line = std::string("mods: ") + text;
    write_log(line.data(), line.size());
}

// ---- game.data: each mod's, sd:/modkit/data/<mod>.json --------------------------------------------------------------
//
// When the game commits its save, modkit's mk_save hands each mod's changed game.data to host_save_data, on the thread
// that committed, with Lua held: so the text waits here, and the log's thread writes it within a tenth of a second
// (before that thread runs, at once). Whole or not at all: <mod>.json.new first, then in the old one's place (a crash
// in between leaves the .new, which loads)

struct DataWaiting {
    char mod[64];
    char* text;  // malloc's, null when written
    size_t size;
};
DataWaiting g_data[8];
size_t g_data_mods = 0;

void write_data_file(const char* mod, const char* text, size_t size) {
    char path[128], fresh[136];
    std::snprintf(path, sizeof path, "%s/%s.json", kDataDir, mod);
    std::snprintf(fresh, sizeof fresh, "%s.new", path);
    nn::fs::CreateDirectory(kDataDir);
    nn::fs::DeleteFile(fresh);
    nn::fs::FileHandle file;
    bool good = R_SUCCEEDED(nn::fs::CreateFile(fresh, int64_t(size))) &&
                R_SUCCEEDED(nn::fs::OpenFile(&file, fresh, nn::fs::OpenMode_Write));
    if (good) {
        const auto flush = nn::fs::WriteOption::CreateOption(nn::fs::WriteOptionFlag_Flush);
        good = !size || R_SUCCEEDED(nn::fs::WriteFile(file, 0, text, size, flush));
        nn::fs::CloseFile(file);
    }
    if (good) {
        nn::fs::DeleteFile(path);
        good = R_SUCCEEDED(nn::fs::RenameFile(fresh, path));
    }
    if (good)
        log("modkit: %s's game.data saved (%zu bytes)", mod, size);
    else
        log("modkit: %s's game.data was not saved: the SD card said no", mod);
}

void write_waiting_data() {
    for (size_t k = 0;; k++) {
        g_log_lock->lock();
        if (k >= g_data_mods) {
            g_log_lock->unlock();
            return;
        }
        char mod[64];
        std::memcpy(mod, g_data[k].mod, sizeof mod);
        char* text = std::exchange(g_data[k].text, nullptr);
        const size_t size = g_data[k].size;
        g_log_lock->unlock();
        if (text) write_data_file(mod, text, size), std::free(text);
    }
}

void host_save_data(void*, const char* mod, const char* text, size_t size) {
    if (!g_sd) return;
    char* copy = static_cast<char*>(std::malloc(size ? size : 1));
    if (!copy) {
        log("modkit: %s's game.data was not saved: no memory for it", mod);
        return;
    }
    std::memcpy(copy, text, size);
    g_log_lock->lock();
    DataWaiting* slot = nullptr;
    for (size_t k = 0; k < g_data_mods && !slot; k++)
        if (!std::strcmp(g_data[k].mod, mod)) slot = &g_data[k];
    if (!slot && g_data_mods < std::size(g_data)) {
        slot = &g_data[g_data_mods++];
        std::snprintf(slot->mod, sizeof slot->mod, "%s", mod);
    }
    char* older = nullptr;
    if (slot) older = std::exchange(slot->text, copy), slot->size = size, copy = nullptr;
    const bool later = g_log_later;
    g_log_lock->unlock();
    std::free(older);
    if (copy) {
        log("modkit: %s's game.data was not saved: too many mods", mod);
        std::free(copy);
    } else if (!later) {
        write_waiting_data();
    }
}

// Its size, and up to `size` of it into `text`; 0: none
size_t host_load_data(void*, const char* mod, char* text, size_t size) {
    for (const char* end : {"", ".new"}) {
        char path[136];
        std::snprintf(path, sizeof path, "%s/%s.json%s", kDataDir, mod, end);
        nn::fs::FileHandle file;
        if (!g_sd || R_FAILED(nn::fs::OpenFile(&file, path, nn::fs::OpenMode_Read))) continue;
        long all = 0;
        nn::fs::GetFileSize(&all, file);
        if (text && size && all > 0) nn::fs::ReadFile(file, 0, text, ulong(std::min(size, size_t(all))));
        nn::fs::CloseFile(file);
        return all > 0 ? size_t(all) : 0;
    }
    return 0;
}

// ---- the mods' files: the RomFS sizes built into the module (files.s), the mods in content:/modkit/mods.bin --------

struct FileEntry {
    uint64_t name, data, size, kind;  // name and data: from the table's start
};
enum FileKind : uint64_t { kModFile = 0, kLibrary = 1, kMod = 2, kResourceSize = 3 };  // 3: no data, size = the size

// A count, then FileEntry (tools/pack.py)
struct Files {
    const uint64_t* table;
    uint64_t count() const { return table ? table[0] : 0; }
    const FileEntry& operator[](uint64_t k) const { return reinterpret_cast<const FileEntry*>(table + 1)[k]; }
    const char* name(const FileEntry& e) const { return reinterpret_cast<const char*>(table) + e.name; }
    const char* data(const FileEntry& e) const { return reinterpret_cast<const char*>(table) + e.data; }
};

extern "C" const uint64_t modkit_files[];
const Files g_sizes{modkit_files};  // the RomFS sizes: the game loads files before the first frame
Files g_mod_files{nullptr};         // read once the game runs: in the module it would take its room from the game's heaps
constexpr const char* kModsPath = "content:/modkit/mods.bin";  // the game's RomFS, the mod's LayeredFS files in it

// ---- resource sizes ----------------------------------------------------------------------------------------------

// The game makes a heap for each RomFS file it loads, of the size System/Resource/ResourceSizeTable.srsizetable has for
// it (without an entry: its decompressed size and about 2 KB, enough for all but models), and shrinks it once loaded.
// A mod's file can need more, and the table has only a few hundred bytes to spare (a bigger one crashes the boot): so
// the table's lookup, bool(table, {s32 size; bool dlc}*, sead::SafeString* name) at main+3e3cad0 of 3.0.3, answers
// what tools/pack.py measured for the mods' RomFS files, as the PC recomp's games/acnh/resource_sizes.cpp
constexpr uint64_t kSizeLookup = 0x3e3cad0;
constexpr uint64_t kSizeLookupHash = 0x22486e47ea62c6bb;  // FNV-1a of its first 25 instructions
bool g_sizes_hooked = false;
std::atomic<int> g_sizes_logged{0};

struct SizeOut {
    int32_t size;
    bool dlc;
};

int64_t mod_resource_size(const char* name) {
    for (uint64_t k = 0; k < g_sizes.count(); k++)
        if (g_sizes[k].kind == kResourceSize && !std::strcmp(g_sizes.name(g_sizes[k]), name)) return int64_t(g_sizes[k].size);
    return 0;
}

bool has_resource_sizes() { return g_sizes.count() > 0; }

// FNV-1a of `count` instructions of main at `offset`: whether the game's code there is the known one
bool is_code(uint64_t offset, int count, uint64_t known) {
    const auto* code = reinterpret_cast<const uint32_t*>(exl::util::modules::GetTargetStart() + offset);
    uint64_t hash = 0xcbf29ce484222325;
    for (int k = 0; k < count; k++) hash = (hash ^ code[k]) * 0x100000001b3;
    return hash == known;
}

// ---- memory ------------------------------------------------------------------------------------------------------

// What svcQueryMemory said, kept for a frame: the mods read a lot, and the game's memory seldom changes in a frame
struct Region {
    uint64_t start, end;
    uint32_t perm;
};
constexpr int kRegions = 16;
Region g_regions[kRegions];
int g_region_count = 0, g_region_next = 0;
uint64_t g_regions_frame = ~0ull;

bool query(uint64_t address, Region* region) {
    MemoryInfo info;
    u32 page;
    if (R_FAILED(svcQueryMemory(&info, &page, address)) || info.type == MemType_Unmapped) return false;
    *region = {info.addr, info.addr + info.size, info.perm};
    return true;
}

// Under modkit's lock: only Lua asks
bool region_of(uint64_t address, Region* region) {
    if (const uint64_t frame = g_frame.load(std::memory_order_relaxed); g_regions_frame != frame) g_region_count = 0, g_regions_frame = frame;
    for (int k = 0; k < g_region_count; k++) {
        if (address - g_regions[k].start < g_regions[k].end - g_regions[k].start) {
            *region = g_regions[k];
            return true;
        }
    }
    if (!query(address, region)) return false;
    if (g_region_count < kRegions) g_regions[g_region_count++] = *region;
    else g_regions[g_region_next++ % kRegions] = *region;
    return true;
}

void* host_map(void*, uint64_t address, uint64_t size, int write) {
    const uint32_t wanted = write ? Perm_Rw : Perm_R;
    const uint64_t end = address + (size ? size : 1);
    if (end < address) return nullptr;
    for (uint64_t at = address; at < end;) {
        Region region;
        if (!region_of(at, &region) || (region.perm & wanted) != wanted) return nullptr;
        at = region.end;
    }
    return reinterpret_cast<void*>(address);
}

// ---- the game's heaps (sead), and Lua's memory from them --------------------------------------------------------
//
// The game sizes its heap from what the process has left once the code is loaded, so the module's own memory (code,
// and the .bss) comes out of it. Its heaps are fixed sizes, but for the task heap cOthers, which gets the rest and holds
// AppStaticHeap (a fixed 2015 MB): what cOthers keeps free is spare (133 MB in Eden from the boot to the title, the
// same at every frame). A Switch leaves much less: 32 MB of .bss made AppStaticHeap not fit (a crash in the Prepare
// Thread). So the module keeps a small .bss, and Lua's memory comes from cOthers' spare, once AppStaticHeap is made
// (at the boot), as Lua uses it, leaving kKeepFree to the game. Where a console leaves little spare, the module
// makes AppStaticHeap smaller first (make_room, below).

constexpr uint64_t kRootHeaps = 0x59e7550;     // sead::HeapMgr::sRootHeaps: s32 count, s32 max, Heap** (at +8)
constexpr uint64_t kHeapTreeLock = 0x59e75e0;  // the nn::os::MutexType HeapMgr::findContainHeap takes

template <typename R, typename... A>
R virtual_call(uint64_t object, uint32_t slot, A... args) {
    const uint64_t vtable = *reinterpret_cast<uint64_t*>(object);
    return reinterpret_cast<R (*)(uint64_t, A...)>(*reinterpret_cast<uint64_t*>(vtable + slot))(object, args...);
}

// sead::Heap: name (SafeString) at 0x20, size 0x38, children (OffsetList: next 0x50, offset 0x5c) at 0x48; virtuals
// tryAlloc 0x30, free 0x38, getFreeSize 0x78, getMaxAllocatableSize 0x80
const char* heap_name(uint64_t heap) { return *reinterpret_cast<const char**>(heap + 0x28); }
uint64_t heap_size(uint64_t heap) { return *reinterpret_cast<uint64_t*>(heap + 0x38); }
uint64_t heap_free(uint64_t heap) { return virtual_call<uint64_t>(heap, 0x78); }

template <typename F>
void each_child(uint64_t heap, F f) {
    const uint64_t end = heap + 0x48;
    const int32_t offset = *reinterpret_cast<int32_t*>(heap + 0x5c);
    int count = 0;
    for (uint64_t node = *reinterpret_cast<uint64_t*>(heap + 0x50); node && node != end && count < 256;
         node = *reinterpret_cast<uint64_t*>(node + 8), count++)
        f(node - offset);
}

uint64_t child_named(uint64_t heap, const char* name) {
    uint64_t found = 0;
    each_child(heap, [&](uint64_t child) {
        if (!found && heap_name(child) && !std::strcmp(heap_name(child), name)) found = child;
    });
    return found;
}

template <typename F>
void with_root_heaps(F f) {
    const uint64_t base = exl::util::modules::GetTargetStart();
    auto* lock = reinterpret_cast<nn::os::MutexType*>(base + kHeapTreeLock);
    nn::os::LockMutex(lock);
    const int32_t count = *reinterpret_cast<int32_t*>(base + kRootHeaps);
    const uint64_t* heaps = *reinterpret_cast<uint64_t* const*>(base + kRootHeaps + 8);
    f(heaps && count > 0 ? heaps : nullptr, count < 4 ? count : 4);
    nn::os::UnlockMutex(lock);
}

void log_heap(uint64_t heap, int depth) {
    if (depth > 0 && heap_size(heap) < (1 << 20)) return;
    log("modkit: heap %*s%s: %lu KB, %lu KB free, %lu KB in one piece", depth * 2, "", heap_name(heap) ? heap_name(heap) : "?",
        heap_size(heap) >> 10, heap_free(heap) >> 10, virtual_call<uint64_t>(heap, 0x80, int32_t(8)) >> 10);
    if (depth < 3) each_child(heap, [&](uint64_t child) { log_heap(child, depth + 1); });
}

void log_heaps(uint64_t n) {
    with_root_heaps([&](const uint64_t* heaps, int count) {
        log("modkit: the game's heaps at frame %lu (%d root heaps; those of 1 MB and more)", n, count);
        for (int k = 0; heaps && k < count; k++) log_heap(heaps[k], 0);
    });
}

// Lua's blocks: up to kOwnBlock in size classes carved from kChunk pieces of cOthers (a freed block waits for the next
// of its class: Lua tells each one's size when it frees it), bigger ones each their own from cOthers
constexpr uint64_t kChunk = 1 << 20;
constexpr uint64_t kOwnBlock = 256 << 10;
constexpr uint64_t kKeepFree = 2 << 20;     // of cOthers, for the game
constexpr uint64_t kMostMemory = 64 << 20;  // what the mods may take at most
constexpr int kClasses = 48;                // 64-byte steps to 1 KB, then four steps a doubling to 256 KB

int size_class(uint64_t size) {
    if (size <= 1024) return int((size + 63) / 64) - 1 + (size == 0);
    const int bit = 63 - __builtin_clzll(size - 1);  // size in (2^bit, 2^(bit + 1)]
    return 16 + (bit - 10) * 4 + int(((size - 1) >> (bit - 2)) & 3);
}
uint64_t class_size(int c) {
    if (c < 16) return uint64_t(c + 1) * 64;
    const int bit = 10 + (c - 16) / 4;
    return (1ull << bit) + uint64_t((c - 16) % 4 + 1) * (1ull << (bit - 2));
}

struct Pool {
    uint64_t heap = 0;                     // cOthers
    uint64_t taken = 0, used = 0, most_used = 0, least_free = ~0ull;
    char *at = nullptr, *end = nullptr;  // what is left of the newest chunk
    void* free_lists[kClasses] = {};
    mkswitch::Mutex* lock = nullptr;
};
Pool g_pool;

bool pool_room(uint64_t size) {
    if (g_pool.taken + size > kMostMemory) return false;
    const uint64_t free = heap_free(g_pool.heap);
    if (free < g_pool.least_free) g_pool.least_free = free;
    return free >= size + kKeepFree;
}

void* pool_take(uint64_t size) {
    if (!g_pool.heap) return nullptr;
    if (size > kOwnBlock) {
        if (!pool_room(size)) return nullptr;
        void* p = virtual_call<void*>(g_pool.heap, 0x30, size, int32_t(16));
        if (p) g_pool.taken += size, g_pool.used += size;
        return p;
    }
    const int c = size_class(size);
    const uint64_t bytes = class_size(c);
    void* p = g_pool.free_lists[c];
    if (p) {
        g_pool.free_lists[c] = *static_cast<void**>(p);
    } else {
        if (uint64_t(g_pool.end - g_pool.at) < bytes) {
            // What the old chunk has left goes to the free lists, in the biggest classes that fit
            for (int k = kClasses - 1; k >= 0; k--) {
                while (uint64_t(g_pool.end - g_pool.at) >= class_size(k)) {
                    *reinterpret_cast<void**>(g_pool.at) = g_pool.free_lists[k];
                    g_pool.free_lists[k] = g_pool.at;
                    g_pool.at += class_size(k);
                }
            }
            if (!pool_room(kChunk)) return nullptr;
            char* chunk = virtual_call<char*>(g_pool.heap, 0x30, kChunk, int32_t(16));
            if (!chunk) return nullptr;
            g_pool.taken += kChunk;
            g_pool.at = chunk, g_pool.end = chunk + kChunk;
        }
        p = g_pool.at;
        g_pool.at += bytes;
    }
    g_pool.used += bytes;
    if (g_pool.used > g_pool.most_used) g_pool.most_used = g_pool.used;
    return p;
}

void pool_give(void* p, uint64_t size) {
    if (size > kOwnBlock) {
        virtual_call<void>(g_pool.heap, 0x38, p);
        g_pool.taken -= size, g_pool.used -= size;
        return;
    }
    const int c = size_class(size);
    *static_cast<void**>(p) = g_pool.free_lists[c];
    g_pool.free_lists[c] = p;
    g_pool.used -= class_size(c);
}

// The game's heaps are made once cOthers holds AppStaticHeap (before the first frame)
bool make_pool() {
    uint64_t others = 0;
    with_root_heaps([&](const uint64_t* heaps, int count) {
        for (int k = 0; heaps && k < count && !others; k++)
            if (const uint64_t heap = child_named(heaps[k], "cOthers"); heap && child_named(heap, "AppStaticHeap")) others = heap;
    });
    if (!others) return false;
    g_pool.lock = new mkswitch::Mutex;
    g_pool.heap = others;
    return true;
}

// C++'s new and delete: malloc's small heap in the module, and once that is full, Lua's memory (a block from there
// has its size before it)
extern "C" char __fake_heap[];

void* new_block(size_t size) {
    if (void* p = std::malloc(size ? size : 1)) return p;
    if (!g_pool.heap) return nullptr;
    g_pool.lock->lock();
    char* q = static_cast<char*>(pool_take(size + 16));
    g_pool.lock->unlock();
    if (!q) return nullptr;
    *reinterpret_cast<uint64_t*>(q) = size + 16;
    return q + 16;
}

void delete_block(void* p) {
    if (!p) return;
    if (p >= __fake_heap && p < __fake_heap + exl::setting::HeapSize) return std::free(p);
    char* q = static_cast<char*>(p) - 16;
    g_pool.lock->lock();
    pool_give(q, *reinterpret_cast<uint64_t*>(q));
    g_pool.lock->unlock();
}

uint64_t host_alloc(void*, uint64_t size) {
    g_pool.lock->lock();
    void* p = pool_take((size + 15) & ~15ull);
    g_pool.lock->unlock();
    if (!p) return 0;
    std::memset(p, 0, size);
    return reinterpret_cast<uint64_t>(p);
}

bool executable(uint64_t address) {
    Region region;
    return (address & 3) == 0 && query(address, &region) && (region.perm & Perm_X);
}

// ---- calls and hooks -----------------------------------------------------------------------------------------------

// What modkit_native_call (stubs.s) takes and gives back
struct alignas(16) NativeCall {
    uint64_t x[8];
    uint64_t x8;
    uint64_t stack;  // 64 bytes of stack arguments, or 0
    __uint128_t q[8];
    uint64_t result_x[8];
    __uint128_t result_q[8];
};
static_assert(offsetof(NativeCall, q) == 0x50 && offsetof(NativeCall, result_x) == 0xd0 && offsetof(NativeCall, result_q) == 0x110);

// What modkit_hook_common (stubs.s) keeps on the stack
struct alignas(16) HookFrame {
    mk_regs regs;
    __uint128_t q[8];  // as they came: the upper halves go on to the original
    uint64_t x8, stack;
    uint64_t result_x[2];  // x0 and x1, q0 to q3 when the hook returns
    __uint128_t result_q[4];
};
static_assert(offsetof(HookFrame, q) == 0x80 && offsetof(HookFrame, x8) == 0x100 && offsetof(HookFrame, result_x) == 0x110 &&
              offsetof(HookFrame, result_q) == 0x120 && sizeof(HookFrame) == 0x160);

extern "C" void modkit_native_call(uint64_t function, NativeCall* call);
extern "C" char modkit_hook_stubs[];
constexpr int kSlots = 1024;  // the stubs
constexpr int kMostHooks = int(exl::setting::JitSize / (50 * 4)) - 2;  // exlaunch's trampolines
uint64_t g_originals[kSlots];  // a hook's trampoline; 0: a callback
int g_hook_count = 0;

int host_call(void*, uint64_t address, mk_regs* regs) {
    if (!executable(address)) return 0;
    NativeCall call{};
    std::memcpy(call.x, regs->x, sizeof call.x);
    for (int k = 0; k < 8; k++) call.q[k] = regs->v[k];
    modkit_native_call(address, &call);
    std::memcpy(regs->x, call.result_x, sizeof regs->x);
    for (int k = 0; k < 8; k++) regs->v[k] = uint64_t(call.result_q[k]);
    return 1;
}

struct Original {
    HookFrame* frame;
    int slot;
    uint64_t game_ticks = 0;  // in the original
};

// The main thread's time in the mods since the last frame (their own: not the game's, in an original), to find
// stutters: all of it, the hook calls, the slowest one; and the main offset each slot hooks (0: a callback)
uint64_t g_mods_ticks = 0, g_slowest_ticks = 0;
uint32_t g_hook_calls = 0;
int g_slowest_slot = -1;
uint64_t g_hooked_at[kSlots];

void run_original(void* user, mk_regs* regs) {
    auto& o = *static_cast<Original*>(user);
    HookFrame& f = *o.frame;
    const uint64_t function = g_originals[o.slot];
    if (!function) {  // a callback: nothing under it
        regs->x[0] = 0, regs->v[0] = 0;
        f.result_x[0] = 0, f.result_q[0] = 0;
        return;
    }
    NativeCall call;
    std::memcpy(call.x, regs->x, sizeof call.x);
    call.x8 = f.x8;
    call.stack = f.stack;
    for (int k = 0; k < 8; k++) call.q[k] = (f.q[k] >> 64 << 64) | regs->v[k];
    const uint64_t at = svcGetSystemTick();
    modkit_native_call(function, &call);
    o.game_ticks += svcGetSystemTick() - at;
    std::memcpy(regs->x, call.result_x, sizeof regs->x);
    for (int k = 0; k < 8; k++) regs->v[k] = uint64_t(call.result_q[k]);
    f.result_x[0] = call.result_x[0], f.result_x[1] = call.result_x[1];
    for (int k = 0; k < 4; k++) f.result_q[k] = call.result_q[k];
}

int host_hook(void*, uint64_t address, int slot) {
    if (slot < 0 || slot >= kSlots || g_hook_count >= kMostHooks || !executable(address)) return 0;
    const uintptr_t stub = reinterpret_cast<uintptr_t>(modkit_hook_stubs + slot * 8);
    const int64_t distance = int64_t(stub - address);
    if (distance >= (1ll << 27) || distance < -(1ll << 27))  // 4 instructions are written over, not 1
        log("modkit: the hook at main+0x%lx is far from the module", address - exl::util::modules::GetTargetStart());
    g_originals[slot] = exl::hook::arch::Hook(address, stub, true);
    g_hooked_at[slot] = address - exl::util::modules::GetTargetStart();
    g_hook_count++;
    return 1;
}

uint64_t host_callback(void*, int slot) {
    if (slot < 0 || slot >= kSlots) return 0;
    g_originals[slot] = 0;
    g_hooked_at[slot] = 0;
    return reinterpret_cast<uint64_t>(modkit_hook_stubs + slot * 8);
}

// ---- starting ------------------------------------------------------------------------------------------------------

mk_lib g_libs[64];
size_t g_lib_count = 0;

// The game's heaps are made: main+0x6c106c of 3.0.3, "str x0, [x19, #0x538]", keeps the new AppStaticHeap (made by
// sead::ExpHeap::create of 0x7df24000 bytes from cOthers, just before). The game builds its UI after that (the phone's
// page is built at the boot, and mods listen to it being built), so the mods load there. Without it, on the first frame
constexpr uint64_t kHeapsMade = 0x6c106c;
constexpr uint64_t kHeapsMadeHash = 0x8b39e12ca99535e1;  // FNV-1a of the 24 instructions to it, from 0x6c1010
bool g_heaps_hooked = false;
bool g_mods_settled = false;  // loaded, or given up on

void load_presses();  // below: a test's button presses

void start() {
    g_start_tick = svcGetSystemTick();
    g_main_thread = mkswitch::thread_id();
    g_log_lock = new mkswitch::Mutex;
    if (R_SUCCEEDED(nn::fs::MountSdCardForDebug("sd"))) {
        nn::fs::CreateDirectory(kSdDir);
        nn::fs::DeleteFile(kLogPath);
        g_sd = R_SUCCEEDED(nn::fs::CreateFile(kLogPath, 0));
    }
    log("modkit for the Switch: main at 0x%lx, the module's stubs at 0x%lx", exl::util::modules::GetTargetStart(),
        reinterpret_cast<uint64_t>(modkit_hook_stubs));
    log("modkit: memory: the process may use %lu MB, used %lu MB as the module loaded, %lu MB now", memory_info(6) >> 20,
        g_used_at_load >> 20, memory_info(7) >> 20);
    if (has_resource_sizes())
        log(g_sizes_hooked ? "modkit: the mods' RomFS files get the resource sizes they need"
                           : "modkit: the resource size lookup is not the known one: mods' bigger RomFS files may not load");
    if (!g_heaps_hooked)
        log("modkit: where the game makes its heaps is not the known code: the mods load on the first frame, after the game "
            "has built some of its UI");
    load_presses();
}

// content:/modkit/mods.bin (tools/pack.py) into Lua's memory, checked: each name and data in the file
bool read_mods() {
    nn::fs::FileHandle file;
    if (R_FAILED(nn::fs::OpenFile(&file, kModsPath, nn::fs::OpenMode_Read))) {
        log("modkit: no %s (the mod's RomFS): the mods are not loaded", kModsPath);
        return false;
    }
    long size = 0;
    void* data = nullptr;
    if (R_SUCCEEDED(nn::fs::GetFileSize(&size, file)) && size >= 8) {
        g_pool.lock->lock();
        data = pool_take(uint64_t(size));
        g_pool.lock->unlock();
        if (data && R_FAILED(nn::fs::ReadFile(file, 0, data, uint64_t(size)))) data = nullptr;
    }
    nn::fs::CloseFile(file);
    const Files files{static_cast<const uint64_t*>(data)};
    bool good = data && files.count() <= (uint64_t(size) - 8) / sizeof(FileEntry);
    for (uint64_t k = 0; good && k < files.count(); k++) {
        const FileEntry& e = files[k];
        good = e.name < uint64_t(size) && std::memchr(files.name(e), 0, uint64_t(size) - e.name) && e.size <= uint64_t(size) &&
               e.data <= uint64_t(size) - e.size;
    }
    if (!good) {
        log("modkit: %s could not be read (%ld bytes): the mods are not loaded", kModsPath, size);
        return false;
    }
    g_mod_files.table = files.table;
    return true;
}

// A number in a file on the SD card (a setting, or a test's), or -1 when there is none
long sd_number(const char* path) {
    nn::fs::FileHandle file;
    if (!g_sd || R_FAILED(nn::fs::OpenFile(&file, path, nn::fs::OpenMode_Read))) return -1;
    char text[32] = {};
    long size = 0;
    if (R_SUCCEEDED(nn::fs::GetFileSize(&size, file)) && size > 0)
        nn::fs::ReadFile(file, 0, text, ulong(std::min(size, long(sizeof text - 1))));
    nn::fs::CloseFile(file);
    return text[0] >= '0' && text[0] <= '9' ? std::atol(text) : -1;
}

// Room for the mods. A Switch can give the game less memory than an emulator (one gave it 3173 MB of the 3285 MB Eden
// gives), all of it out of what cOthers keeps beside AppStaticHeap: 26 MB there, 138 MB in Eden. AppStaticHeap is a
// fixed 2015 MB of fixed-size heaps (617 KB left over), the biggest ResUnitMgr, the game's resource heap (1153 MB, of
// which an island used 297 MB). So where cOthers would keep less than kModsRoom, AppStaticHeap and ResUnitMgr are both
// made smaller by the difference (at most kMostLent). sd:/modkit/memory.txt: the room in MB instead (0: the game's heaps
// as they are). Both just before their sead::ExpHeap::create, in 3.0.3: main+0x6c1054, "stp x20, x8, [sp]", w0
// AppStaticHeap's size, x2 cOthers; main+0x3e2abe8, "add x1, x1, #0x10", x0 a resource heap's size, x1 its settings
// (their name's text at +0x18)
constexpr uint64_t kHeapsMaking = 0x6c1054;
constexpr uint64_t kResHeapMaking = 0x3e2abe8;
constexpr uint64_t kResHeapMakingHash = 0x3d7dba6f56fbebbf;  // FNV-1a of 11 instructions from 0x3e2abc4, to the create
constexpr uint64_t kModsRoom = 96 << 20;
constexpr uint64_t kMostLent = 256 << 20;
uint64_t g_lent = 0;  // what AppStaticHeap was made smaller by, until ResUnitMgr is too

uint64_t make_room(uint64_t others, uint64_t size) {
    if (!heap_name(others) || std::strcmp(heap_name(others), "cOthers")) {
        log("modkit: memory: AppStaticHeap is not made from cOthers here: the game's heaps are left as they are");
        return size;
    }
    // A test's squeeze (sd:/modkit/squeeze.txt, KB): cOthers keeps only that much beside AppStaticHeap, as on a Switch
    // that gives the game less (26901 on the one that gave it 112 MB less)
    uint64_t room = virtual_call<uint64_t>(others, 0x80, int32_t(8));
    if (const long keep = sd_number("sd:/modkit/squeeze.txt"); keep > 0 && size + (uint64_t(keep) << 10) < room) {
        const bool taken = virtual_call<void*>(others, 0x30, room - size - (uint64_t(keep) << 10), int32_t(16));
        room = virtual_call<uint64_t>(others, 0x80, int32_t(8));
        log("modkit: test squeeze: cOthers keeps %lu KB beside AppStaticHeap%s", room > size ? (room - size) >> 10 : 0,
            taken ? "" : " (the squeeze failed)");
    }
    const long mb = sd_number("sd:/modkit/memory.txt");
    const uint64_t want = mb >= 0 ? uint64_t(mb) << 20 : kModsRoom;
    const uint64_t short_by = size + want > room ? size + want - room : 0;
    const uint64_t lent = std::min((short_by + (1 << 20) - 1) & ~uint64_t((1 << 20) - 1), kMostLent);
    if (lent)
        log("modkit: memory: cOthers would keep %lu KB beside AppStaticHeap, the mods want %lu MB: AppStaticHeap and the "
            "game's resource heap are made %lu MB smaller", room > size ? (room - size) >> 10 : 0, want >> 20, lent >> 20);
    else
        log("modkit: memory: cOthers keeps %lu KB beside AppStaticHeap (the mods want %lu MB)", (room - size) >> 10, want >> 20);
    g_lent = lent;
    return size - lent;
}

// The mods, as soon as the game's heaps are made (above, "Lua's memory"): at the boot, else on the first frame
constexpr uint64_t kLeastMemory = 12 << 20;  // what the mods need (gyroid: 6 MB taken to load, at most 14 on a Switch)
constexpr uint64_t kWaitFrames = 900;       // for the game's heaps, at most

bool load_mods(uint64_t n) {
    if (!make_pool()) {
        if (n < kWaitFrames) return false;
        log("modkit: the game's heaps are not the known ones (no cOthers holding AppStaticHeap): the mods are not loaded");
        return true;
    }
    const uint64_t free = heap_free(g_pool.heap);
    const uint64_t room = free > kKeepFree ? std::min(free - kKeepFree, kMostMemory) : 0;
    if (n == 0)
        log("modkit: the game's heaps are made (on %s): cOthers has %lu KB to spare, the mods may take %lu KB of it",
            mkswitch::thread_id() == g_main_thread ? "the main thread" : "another thread", free >> 10, room >> 10);
    else
        log("modkit: frame %lu: the game's cOthers heap has %lu KB to spare, the mods may take %lu KB of it", n, free >> 10, room >> 10);
    if (room < kLeastMemory) {
        log("modkit: the mods need about %lu MB: not loaded", kLeastMemory >> 20);
        return true;
    }

    if (!read_mods()) return true;
    const Files& files = g_mod_files;
    for (uint64_t k = 0; k < files.count() && g_lib_count < std::size(g_libs); k++)
        if (files[k].kind == kLibrary) g_libs[g_lib_count++] = {files.name(files[k]), files.data(files[k]), files[k].size};

    mk_host host{};
    host.version = kVersion;
    host.base = exl::util::modules::GetTargetStart();
    host.mods_dir = kModsDir;
    host.memory = room;
    host.libs = g_libs;
    host.lib_count = g_lib_count;
    host.log = host_log;
    host.map = host_map;
    host.call = host_call;
    host.alloc = host_alloc;
    host.hook = host_hook;
    host.callback = host_callback;
    host.load_data = host_load_data;
    host.save_data = host_save_data;
    g_mods = mk_create(&host);

    for (uint64_t k = 0; k < files.count(); k++) {
        if (files[k].kind != kMod) continue;
        const uint64_t at = svcGetSystemTick();
        const bool good = mk_load(g_mods, files.name(files[k]));
        log("modkit: %s %s in %.1f ms", files.name(files[k]), good ? "loaded" : "failed", double(svcGetSystemTick() - at) / 19200.0);
    }
    const struct mallinfo m = mallinfo();
    log("modkit: %d hooks; Lua has %lu KB (%lu KB taken from cOthers); the module's own heap %zu KB in use, %zu KB of %zu KB taken",
        g_hook_count, g_pool.used >> 10, g_pool.taken >> 10, size_t(m.uordblks) >> 10, size_t(m.arena) >> 10,
        exl::setting::HeapSize >> 10);
    return true;
}

}  // namespace

HOOK_DEFINE_INLINE(HeapsMaking) {
    static void Callback(exl::hook::InlineCtx* ctx) {
        if (ctx->X[2]) ctx->X[0] = make_room(ctx->X[2], ctx->X[0]);
    }
};

HOOK_DEFINE_INLINE(ResHeapMaking) {
    static void Callback(exl::hook::InlineCtx* ctx) {
        const char* name = *reinterpret_cast<const char**>(ctx->X[1] + 0x18);
        if (!g_lent || !name || std::strcmp(name, "ResUnitMgr") || ctx->X[0] < 2 * g_lent) return;
        log("modkit: memory: ResUnitMgr is made %lu KB instead of %lu KB", (ctx->X[0] - g_lent) >> 10, ctx->X[0] >> 10);
        ctx->X[0] -= g_lent;
        g_lent = 0;
    }
};

HOOK_DEFINE_INLINE(HeapsMade) {
    static void Callback(exl::hook::InlineCtx* ctx) {
        if (!g_mods_settled && ctx->X[0]) g_mods_settled = load_mods(0);
    }
};

// The module's own, hidden: the loader links the game's modules by name, and main has no sized delete, so the SDK's
// would come here. Without these, the module's new and delete were main's (the game's heaps)
asm(".hidden _Znwm; .hidden _Znam; .hidden _ZnwmRKSt9nothrow_t; .hidden _ZnamRKSt9nothrow_t");
asm(".hidden _ZdlPv; .hidden _ZdaPv; .hidden _ZdlPvm; .hidden _ZdaPvm");
void* operator new(size_t size) {
    void* p = new_block(size);
    if (!p) abort();
    return p;
}
void* operator new[](size_t size) {
    void* p = new_block(size);
    if (!p) abort();
    return p;
}
void* operator new(size_t size, const std::nothrow_t&) noexcept { return new_block(size); }
void* operator new[](size_t size, const std::nothrow_t&) noexcept { return new_block(size); }
void operator delete(void* p) noexcept { delete_block(p); }
void operator delete[](void* p) noexcept { delete_block(p); }
void operator delete(void* p, size_t) noexcept { delete_block(p); }
void operator delete[](void* p, size_t) noexcept { delete_block(p); }

// ---- what modkit_switch.hpp leaves to the host ------------------------------------------------------------------

namespace mkswitch {

Mutex::Mutex() {
    static_assert(sizeof(nn::os::MutexType) <= sizeof storage_);
    nn::os::InitializeMutex(reinterpret_cast<nn::os::MutexType*>(storage_), false, 0);
}

void Mutex::lock() { nn::os::LockMutex(reinterpret_cast<nn::os::MutexType*>(storage_)); }

void Mutex::unlock() { nn::os::UnlockMutex(reinterpret_cast<nn::os::MutexType*>(storage_)); }

uintptr_t thread_id() { return reinterpret_cast<uintptr_t>(nn::os::GetCurrentThread()); }

bool read_file(const char* path, std::string* text) {
    for (uint64_t k = 0; k < g_mod_files.count(); k++) {
        const FileEntry& e = g_mod_files[k];
        if (e.kind == kModFile && !std::strcmp(g_mod_files.name(e), path)) {
            text->assign(g_mod_files.data(e), e.size);
            return true;
        }
    }
    return false;
}

void* lua_realloc(void* p, size_t before, size_t size) {
    if (p && before <= kOwnBlock && size <= kOwnBlock && size_class(before) == size_class(size)) return p;
    g_pool.lock->lock();
    void* q = pool_take(size);
    if (q && p) {
        std::memcpy(q, p, before < size ? before : size);
        pool_give(p, before);
    }
    g_pool.lock->unlock();
    return q;
}

void lua_free(void* p, size_t size) {
    if (!p) return;
    g_pool.lock->lock();
    pool_give(p, size);
    g_pool.lock->unlock();
}

}  // namespace mkswitch

// A hooked function or a callback was called (stubs.s)
extern "C" void modkit_dispatch(int slot, HookFrame* frame) {
    Original original{frame, slot};
    const uint64_t at = svcGetSystemTick();
    const int changed = mk_on_hook(g_mods, slot, &frame->regs, run_original, &original);
    if (mkswitch::thread_id() == g_main_thread) {
        const uint64_t own = svcGetSystemTick() - at - original.game_ticks;
        g_mods_ticks += own, g_hook_calls++;
        if (own > g_slowest_ticks) g_slowest_ticks = own, g_slowest_slot = slot;
    }
    if (changed & 1) frame->result_x[0] = frame->regs.x[0];
    for (int k = 0; k < (changed & 4 ? 3 : changed & 2 ? 1 : 0); k++) frame->result_q[k] = frame->regs.v[k];
}

extern "C" void nnMain();

// The game's nnMain, as the recomp's after_init: its libraries are set up, it has not started yet
HOOK_DEFINE_TRAMPOLINE(MainHook) {
    static void Callback() {
        start();
        Orig();
    }
};

namespace {

// ---- a test's button presses: sd:/modkit/input.txt, as the recomp's NX_INPUT_SCRIPT ("22:A:0.2;27:A:0.2": seconds
// after the first controller read, a button, seconds held), added to what the connected controllers give ----------

constexpr const char* kInputPath = "sd:/modkit/input.txt";

struct Press {
    uint64_t from, to;  // system ticks after the first controller read
    uint64_t bits;      // NpadButton: A 0, B 1, X 2, Y 3, L 6, R 7, ZL 8, ZR 9, + 10, - 11, left 12, up 13, right 14, down 15
    const char* name;
};
Press g_presses[512];
int g_press_count = 0, g_press_logged = -1;
uint64_t g_press_base = 0;  // the first controller read

void load_presses() {
    nn::fs::FileHandle file;
    if (!g_sd || R_FAILED(nn::fs::OpenFile(&file, kInputPath, nn::fs::OpenMode_Read))) return;
    long size = 0;
    std::string text;
    if (R_SUCCEEDED(nn::fs::GetFileSize(&size, file)) && size > 0 && size < (1 << 20)) {
        text.resize(size_t(size));
        if (R_FAILED(nn::fs::ReadFile(file, 0, text.data(), ulong(size)))) text.clear();
    }
    nn::fs::CloseFile(file);

    static const struct {
        const char* name;
        uint64_t bits;
    } names[] = {{"A", 1 << 0},     {"B", 1 << 1},      {"X", 1 << 2},     {"Y", 1 << 3},   {"L", 1 << 6},
                 {"R", 1 << 7},     {"ZL", 1 << 8},     {"ZR", 1 << 9},    {"PLUS", 1 << 10}, {"MINUS", 1 << 11},
                 {"LEFT", 1 << 12}, {"UP", 1 << 13},    {"RIGHT", 1 << 14}, {"DOWN", 1 << 15}};
    for (size_t pos = 0; pos < text.size() && g_press_count < int(std::size(g_presses));) {
        size_t end = text.find(';', pos);
        if (end == std::string::npos) end = text.size();
        const std::string item = text.substr(pos, end - pos);
        pos = end + 1;
        const size_t a = item.find(':'), b = a == std::string::npos ? a : item.find(':', a + 1);
        if (b == std::string::npos) continue;
        const std::string button = item.substr(a + 1, b - a - 1);
        const double at = std::atof(item.c_str()), hold = std::atof(item.c_str() + b + 1);
        for (const auto& n : names)
            if (button == n.name && at >= 0 && hold > 0)
                g_presses[g_press_count++] = {uint64_t(at * 19.2e6), uint64_t((at + hold) * 19.2e6), n.bits, n.name};
    }
    log("modkit: %d test presses (%s)", g_press_count, kInputPath);
}

// The presses held now
uint64_t pressed() {
    if (!g_press_count || !g_press_base) return 0;
    const uint64_t at = svcGetSystemTick() - g_press_base;
    const bool main = mkswitch::thread_id() == g_main_thread;
    uint64_t bits = 0;
    for (int k = 0; k < g_press_count; k++) {
        if (at < g_presses[k].from || at >= g_presses[k].to) continue;
        bits |= g_presses[k].bits;
        if (main && k > g_press_logged) g_press_logged = k, log("modkit: test press %s at %.1f s", g_presses[k].name, double(at) / 19.2e6);
    }
    return bits;
}

// A controller's samples, newest first: hid takes one a millisecond (Eden) and the game reads 16 a frame, telling a
// press from one sample to the one before it. So a press starts at the newest sample of the read that first sees it;
// the older ones in that read keep what was held before (were it in all 16, the button would never go down)
struct Track {
    uint64_t now = 0, before = 0;  // what is held from sample `from` on, and before it
    int64_t from = 0;
};
Track g_tracks[3][10];  // full key, handheld, joy dual; players 1 to 8, handheld (0x20), other (0x10)

// Npad*State, 0x28 bytes: sampling number, buttons (+8), the sticks, attributes (+0x20, bit 0: connected)
void add_presses(void* states, int count, int kind, unsigned id) {
    if (!g_press_count || count <= 0) return;
    Track& t = g_tracks[kind][id < 8 ? id : id == 0x20 ? 8 : 9];
    char* const first = static_cast<char*>(states);
    if (const uint64_t bits = pressed(); bits != t.now) t.before = t.now, t.now = bits, t.from = *reinterpret_cast<int64_t*>(first);
    for (int k = 0; k < count; k++) {
        char* state = first + k * 0x28;
        const uint64_t add = *reinterpret_cast<int64_t*>(state) >= t.from ? t.now : t.before;
        if (add && (*reinterpret_cast<uint32_t*>(state + 0x20) & 1)) *reinterpret_cast<uint64_t*>(state + 8) |= add;
    }
}

// mk_frame, as the recomp's mods_frame: from the main thread's controller reads, before them, once a frame. The reads
// of one frame come within a millisecond or so; frames are 33 ms apart
uint64_t g_frame_tick = 0;
uint64_t g_frames_logged = 0;

// A frame that comes kLateMs after the last, or before which the mods took kSlowMs of the main thread, is logged (at
// most twice a second): how late, and how much of it was the mods'
constexpr uint64_t kMs = 19200;  // ticks
constexpr uint64_t kLateMs = 70, kSlowMs = 8;
uint64_t g_slow_logged = 0;
uint64_t g_lua_used_before = 0;  // Lua's memory at the last frame: much less now, its garbage was collected

void check_frame(uint64_t n, uint64_t now, uint64_t gap) {
    const uint64_t mods = g_mods_ticks, used = g_pool.used, before = std::exchange(g_lua_used_before, used);
    if (n > 2 && (gap >= kLateMs * kMs || mods >= kSlowMs * kMs) && now - g_slow_logged >= 500 * kMs) {
        g_slow_logged = now;
        const int slot = g_slowest_slot;
        char slowest[48] = "none";
        if (slot >= 0 && g_hooked_at[slot])
            std::snprintf(slowest, sizeof slowest, "main+0x%lx", g_hooked_at[slot]);
        else if (slot >= 0)
            std::snprintf(slowest, sizeof slowest, "callback %d", slot);
        log("modkit: frame %lu came %lu ms after the last; the mods took %lu.%lu ms of it (%u hook calls, the slowest %s: "
            "%lu.%lu ms); Lua has %lu KB, %lu KB before", n, gap / kMs, mods / kMs, mods % kMs * 10 / kMs, g_hook_calls,
            slowest, g_slowest_ticks / kMs, g_slowest_ticks % kMs * 10 / kMs, used >> 10, before >> 10);
    }
    g_mods_ticks = g_slowest_ticks = 0;
    g_hook_calls = 0;
    g_slowest_slot = -1;
}

void frame() {
    if (mkswitch::thread_id() != g_main_thread) return;
    const uint64_t now = svcGetSystemTick();
    if (now - g_frame_tick < kMs * 5) return;
    const uint64_t gap = now - g_frame_tick;
    g_frame_tick = now;
    const uint64_t n = g_frame.fetch_add(1, std::memory_order_relaxed) + 1;
    if (n == 1) g_press_base = now, log_later(), log_heaps(n);
    check_frame(n, now, gap);
    if (!g_mods_settled) g_mods_settled = load_mods(n);
    if (n == 1 || n == g_frames_logged * 2) {
        g_frames_logged = n;
        if (g_pool.heap) {
            const uint64_t free = heap_free(g_pool.heap);
            if (free < g_pool.least_free) g_pool.least_free = free;
            const struct mallinfo m = mallinfo();
            log("modkit: frame %lu: Lua has %lu KB (at most %lu KB), %lu KB taken from cOthers, which has %lu KB free (least %lu "
                "KB); the module's own heap %zu KB", n, g_pool.used >> 10, g_pool.most_used >> 10, g_pool.taken >> 10, free >> 10,
                g_pool.least_free >> 10, size_t(m.uordblks) >> 10);
        }
        if (n == 4096 || n == 16384 || n == 65536) log_heaps(n);
    }
    if (g_mods) {
        const uint64_t at = svcGetSystemTick();
        mk_frame(g_mods);
        g_mods_ticks += svcGetSystemTick() - at;
    }
}

}  // namespace

// The resource size table's lookup (above, "resource sizes"): only ever raises what the game has
HOOK_DEFINE_TRAMPOLINE(SizeLookup) {
    static bool Callback(void* table, SizeOut* out, void* name) {
        const bool found = Orig(table, out, name);
        const char* text = *reinterpret_cast<const char* const*>(static_cast<char*>(name) + 8);  // sead::SafeString
        if (!text || (!found && std::strncmp(text, "Model/", 6) != 0)) return found;
        const int64_t size = mod_resource_size(text);
        if (size == 0 || size > INT32_MAX || (found && size <= out->size)) return found;
        if (g_sizes_logged.fetch_add(1, std::memory_order_relaxed) < 48)
            log("modkit: resource size of %s: %d -> %ld", text, found ? out->size : -1, long(size));
        if (!found) out->dlc = false;
        out->size = int32_t(size);
        return true;
    }
};

HOOK_DEFINE_TRAMPOLINE(StyleSetHook) {
    static nn::hid::NpadStyleSet Callback(const unsigned int& id) {
        frame();
        return Orig(id);
    }
};

#define NPAD_HOOKS(Type, Kind)                                                              \
    HOOK_DEFINE_TRAMPOLINE(State##Type) {                                               \
        static void Callback(nn::hid::Type* state, const unsigned int& id) {            \
            frame();                                                                    \
            Orig(state, id);                                                            \
            add_presses(state, 1, Kind, id);                                             \
        }                                                                               \
    };                                                                                  \
    HOOK_DEFINE_TRAMPOLINE(States##Type) {                                              \
        static int Callback(nn::hid::Type* states, int count, const unsigned int& id) { \
            frame();                                                                    \
            const int got = Orig(states, count, id);                                    \
            add_presses(states, got, Kind, id);                                         \
            return got;                                                                 \
        }                                                                               \
    };
NPAD_HOOKS(NpadFullKeyState, 0)
NPAD_HOOKS(NpadHandheldState, 1)
NPAD_HOOKS(NpadJoyDualState, 2)

// The game committed its save: the mods' game.data that changed goes with it (host_save_data)
HOOK_DEFINE_TRAMPOLINE(CommitOne) {
    static Result Callback(char const* mount, nn::fs::CommitOption const& option) {
        const Result result = Orig(mount, option);
        if (g_mods && R_SUCCEEDED(result)) mk_save(g_mods);
        return result;
    }
};
HOOK_DEFINE_TRAMPOLINE(CommitSome) {
    static Result Callback(char const* const* mounts, int count) {
        const Result result = Orig(mounts, count);
        if (g_mods && R_SUCCEEDED(result)) mk_save(g_mods);
        return result;
    }
};

#define NPAD_INSTALL(Type)                                                                                        \
    State##Type::InstallAtFuncPtr(static_cast<void (*)(nn::hid::Type*, const unsigned int&)>(nn::hid::GetNpadState)); \
    States##Type::InstallAtFuncPtr(static_cast<int (*)(nn::hid::Type*, int, const unsigned int&)>(nn::hid::GetNpadStates));

extern "C" void exl_main(void*, void*) {
    exl::hook::Initialize();
    g_used_at_load = memory_info(7);
    MainHook::InstallAtFuncPtr(nnMain);
    if (has_resource_sizes() && is_code(kSizeLookup, 25, kSizeLookupHash)) {
        SizeLookup::InstallAtOffset(kSizeLookup);
        g_sizes_hooked = true;
    }
    if (is_code(kHeapsMade - 23 * 4, 24, kHeapsMadeHash)) {  // kHeapsMaking is in there too
        if (is_code(kResHeapMaking - 9 * 4, 11, kResHeapMakingHash)) {
            HeapsMaking::InstallAtOffset(kHeapsMaking);
            ResHeapMaking::InstallAtOffset(kResHeapMaking);
        }
        HeapsMade::InstallAtOffset(kHeapsMade);
        g_heaps_hooked = true;
    }
    CommitOne::InstallAtFuncPtr(static_cast<Result (*)(char const*, nn::fs::CommitOption const&)>(nn::fs::Commit));
    CommitSome::InstallAtFuncPtr(static_cast<Result (*)(char const* const*, int)>(nn::fs::Commit));
    StyleSetHook::InstallAtFuncPtr(nn::hid::GetNpadStyleSet);
    NPAD_INSTALL(NpadFullKeyState)
    NPAD_INSTALL(NpadHandheldState)
    NPAD_INSTALL(NpadJoyDualState)
}

extern "C" NORETURN void exl_exception_entry() {
    EXL_ABORT("Default exception handler called!");
}
