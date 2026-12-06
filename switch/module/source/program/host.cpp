// modkit's host on the Switch: Project Dodo's Luau mods in the running game, from an exlaunch module. As the recomp's
// host (runtime/src/mods.cpp), with the game's own memory and threads: guest addresses are the console's.
// The mods are built into the module as bytecode (tools/pack.py, files.s); hooks go through stubs.s.
#include <atomic>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <malloc.h>
#include <string>

#include "lib.hpp"
#include "lib/nx/nx.h"
#include "nn/fs.hpp"
#include "nn/os.hpp"

#include "modkit.h"
#include "modkit_switch.hpp"

namespace nn::fs {
Result DeleteFile(char const* path);  // the SDK has it, exlaunch's headers don't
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

mk_state* g_mods = nullptr;
std::atomic<uint64_t> g_frame{0};
uintptr_t g_main_thread = 0;  // nnMain's

// ---- the log: the debug output (an emulator's log), and sd:/modkit/log.txt -----------------------------------------

bool g_sd = false;
int64_t g_log_at = 0;
mkswitch::Mutex* g_log_lock = nullptr;

void write_log(const char* text, size_t size) {
    svcOutputDebugString(text, size);
    if (!g_sd) return;

    g_log_lock->lock();
    nn::fs::FileHandle file;
    if (R_SUCCEEDED(nn::fs::OpenFile(&file, kLogPath, nn::fs::OpenMode_Write | nn::fs::OpenMode_Append))) {
        const auto flush = nn::fs::WriteOption::CreateOption(nn::fs::WriteOptionFlag_Flush);
        if (R_SUCCEEDED(nn::fs::WriteFile(file, g_log_at, text, size, flush))) g_log_at += int64_t(size);
        if (R_SUCCEEDED(nn::fs::WriteFile(file, g_log_at, "\n", 1, flush))) g_log_at += 1;
        nn::fs::CloseFile(file);
    }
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

// ---- the files built into the module (files.s) -------------------------------------------------------------------

struct FileEntry {
    uint64_t name, data, size, kind;  // name and data: from the table's start
};
enum FileKind : uint64_t { kModFile = 0, kLibrary = 1, kMod = 2, kResourceSize = 3 };  // 3: no data, size = the size

extern "C" const uint64_t modkit_files[];  // the count, then FileEntry

const FileEntry* entries() { return reinterpret_cast<const FileEntry*>(modkit_files + 1); }
const char* name_of(const FileEntry& e) { return reinterpret_cast<const char*>(modkit_files) + e.name; }
const char* data_of(const FileEntry& e) { return reinterpret_cast<const char*>(modkit_files) + e.data; }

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
    for (uint64_t k = 0; k < modkit_files[0]; k++)
        if (entries()[k].kind == kResourceSize && !std::strcmp(name_of(entries()[k]), name)) return int64_t(entries()[k].size);
    return 0;
}

bool has_resource_sizes() {
    for (uint64_t k = 0; k < modkit_files[0]; k++)
        if (entries()[k].kind == kResourceSize) return true;
    return false;
}

bool is_size_lookup(const uint32_t* code) {
    uint64_t hash = 0xcbf29ce484222325;
    for (int k = 0; k < 25; k++) hash = (hash ^ code[k]) * 0x100000001b3;
    return hash == kSizeLookupHash;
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

uint64_t host_alloc(void*, uint64_t size) {
    void* p = memalign(16, (size + 15) & ~15ull);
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
};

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
    modkit_native_call(function, &call);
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
    g_hook_count++;
    return 1;
}

uint64_t host_callback(void*, int slot) {
    if (slot < 0 || slot >= kSlots) return 0;
    g_originals[slot] = 0;
    return reinterpret_cast<uint64_t>(modkit_hook_stubs + slot * 8);
}

// ---- starting ------------------------------------------------------------------------------------------------------

mk_lib g_libs[64];
size_t g_lib_count = 0;

void load_presses();  // below: a test's button presses

void start() {
    g_main_thread = mkswitch::thread_id();
    g_log_lock = new mkswitch::Mutex;
    if (R_SUCCEEDED(nn::fs::MountSdCardForDebug("sd"))) {
        nn::fs::CreateDirectory(kSdDir);
        nn::fs::DeleteFile(kLogPath);
        g_sd = R_SUCCEEDED(nn::fs::CreateFile(kLogPath, 0));
    }
    const uint64_t base = exl::util::modules::GetTargetStart();
    log("modkit for the Switch: main at 0x%lx, the module's stubs at 0x%lx", base, reinterpret_cast<uint64_t>(modkit_hook_stubs));

    const uint64_t count = modkit_files[0];
    for (uint64_t k = 0; k < count && g_lib_count < std::size(g_libs); k++)
        if (entries()[k].kind == kLibrary) g_libs[g_lib_count++] = {name_of(entries()[k]), data_of(entries()[k]), entries()[k].size};

    mk_host host{};
    host.version = kVersion;
    host.base = base;
    host.mods_dir = kModsDir;
    host.memory = 32ull << 20;
    host.libs = g_libs;
    host.lib_count = g_lib_count;
    host.log = host_log;
    host.map = host_map;
    host.call = host_call;
    host.alloc = host_alloc;
    host.hook = host_hook;
    host.callback = host_callback;
    g_mods = mk_create(&host);

    for (uint64_t k = 0; k < count; k++) {
        if (entries()[k].kind != kMod) continue;
        const uint64_t at = svcGetSystemTick();
        const bool good = mk_load(g_mods, name_of(entries()[k]));
        log("modkit: %s %s in %.1f ms", name_of(entries()[k]), good ? "loaded" : "failed", double(svcGetSystemTick() - at) / 19200.0);
    }
    const struct mallinfo m = mallinfo();
    log("modkit: %d hooks; the heap has %zu KB in use, %zu KB taken of %zu KB", g_hook_count, size_t(m.uordblks) >> 10,
        size_t(m.arena) >> 10, exl::setting::HeapSize >> 10);
    if (has_resource_sizes())
        log(g_sizes_hooked ? "modkit: the mods' RomFS files get the resource sizes they need"
                           : "modkit: the resource size lookup is not the known one: mods' bigger RomFS files may not load");
    load_presses();
}

}  // namespace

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
    for (uint64_t k = 0; k < modkit_files[0]; k++) {
        const FileEntry& e = entries()[k];
        if (e.kind == kModFile && !std::strcmp(name_of(e), path)) {
            text->assign(data_of(e), e.size);
            return true;
        }
    }
    return false;
}

}  // namespace mkswitch

// A hooked function or a callback was called (stubs.s)
extern "C" void modkit_dispatch(int slot, HookFrame* frame) {
    Original original{frame, slot};
    const int changed = mk_on_hook(g_mods, slot, &frame->regs, run_original, &original);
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

void frame() {
    if (!g_mods || mkswitch::thread_id() != g_main_thread) return;
    const uint64_t now = svcGetSystemTick();
    if (now - g_frame_tick < 19200 * 5) return;
    g_frame_tick = now;
    const uint64_t n = g_frame.fetch_add(1, std::memory_order_relaxed) + 1;
    if (n == 1) g_press_base = now;
    if (n == 1 || n == g_frames_logged * 2) log("modkit: frame %lu", n), g_frames_logged = n;
    mk_frame(g_mods);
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

#define NPAD_INSTALL(Type)                                                                                        \
    State##Type::InstallAtFuncPtr(static_cast<void (*)(nn::hid::Type*, const unsigned int&)>(nn::hid::GetNpadState)); \
    States##Type::InstallAtFuncPtr(static_cast<int (*)(nn::hid::Type*, int, const unsigned int&)>(nn::hid::GetNpadStates));

extern "C" void exl_main(void*, void*) {
    exl::hook::Initialize();
    MainHook::InstallAtFuncPtr(nnMain);
    if (has_resource_sizes() &&
        is_size_lookup(reinterpret_cast<const uint32_t*>(exl::util::modules::GetTargetStart() + kSizeLookup))) {
        SizeLookup::InstallAtOffset(kSizeLookup);
        g_sizes_hooked = true;
    }
    StyleSetHook::InstallAtFuncPtr(nn::hid::GetNpadStyleSet);
    NPAD_INSTALL(NpadFullKeyState)
    NPAD_INSTALL(NpadHandheldState)
    NPAD_INSTALL(NpadJoyDualState)
}

extern "C" NORETURN void exl_exception_entry() {
    EXL_ABORT("Default exception handler called!");
}
