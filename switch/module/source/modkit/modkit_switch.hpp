// What modkit.cpp takes from the C++ library on a PC, done the Switch's way: no std::thread or std::mutex (they would
// need libnx), no steady_clock, no files (the mods are built into the module as bytecode). The host (program/host.cpp)
// fills in what needs nn::os.
#pragma once

#include <chrono>
#include <cstdint>
#include <string>

namespace mkswitch {

// The system tick, 19.2 MHz, as a std::chrono clock
struct Clock {
    using rep = int64_t;
    using period = std::nano;
    using duration = std::chrono::nanoseconds;
    using time_point = std::chrono::time_point<Clock>;
    static constexpr bool is_steady = true;

    static time_point now() noexcept {
        uint64_t tick;
        asm volatile("mrs %0, cntpct_el0" : "=r"(tick));
        return time_point(duration(int64_t(tick / 12 * 625 + tick % 12 * 625 / 12)));  // 1 tick = 625/12 ns
    }
};

// nn::os::MutexType, not recursive
class Mutex {
public:
    Mutex();
    void lock();
    void unlock();

private:
    alignas(8) unsigned char storage_[64];
};

// The calling thread's nn::os::ThreadType
uintptr_t thread_id();

// A file of the mods as built into the module ("<mods_dir>/<mod>/<file>.luau", bytecode); false: none
bool read_file(const char* path, std::string* text);

// Lua's memory, from the game's own heap (host.cpp): as realloc and free, told each block's size
void* lua_realloc(void* p, size_t before, size_t size);
void lua_free(void* p, size_t size);

// The parts of a text between separators, as std::getline gives them
class Parts {
public:
    Parts(std::string text, char separator) : text_(std::move(text)), separator_(separator) {}

    bool next(std::string& part) {
        if (at_ >= text_.size()) return false;
        size_t end = text_.find(separator_, at_);
        if (end == std::string::npos) end = text_.size();
        part.assign(text_, at_, end - at_);
        at_ = end + 1;
        return true;
    }

private:
    std::string text_;
    char separator_;
    size_t at_ = 0;
};

}  // namespace mkswitch
