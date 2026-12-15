// What devkitPro's newlib asks of the system (sys/iosupport.h), without libnx: locks (malloc's, from any game thread),
// clocks (Luau's os.clock and os.time), and abort.
#include <cerrno>
#include <cstdint>
#include <ctime>
#include <sys/iosupport.h>
#include <sys/lock.h>
#include <sys/time.h>

#include "lib/nx/nx.h"

namespace {

// Unique to the calling thread, never 0: its thread local region, 0x200 bytes each
uint32_t self() {
    uintptr_t tls;
    asm volatile("mrs %0, tpidrro_el0" : "=r"(tls));
    return uint32_t(tls >> 9);
}

bool try_take(_LOCK_T* lock, uint32_t me) {
    uint32_t free = 0;
    return __atomic_compare_exchange_n(lock, &free, me, false, __ATOMIC_ACQUIRE, __ATOMIC_RELAXED);
}

void take(_LOCK_T* lock, uint32_t me) {
    for (int spins = 0; !try_take(lock, me); spins++)
        if (spins >= 32) svcSleepThread(10'000);  // the holder may be on this core, lower in priority
}

uint64_t nanoseconds() {
    const uint64_t tick = svcGetSystemTick();
    return tick / 12 * 625 + tick % 12 * 625 / 12;  // 19.2 MHz
}

}  // namespace

extern "C" {

void __syscall_lock_acquire(_LOCK_T* lock) { take(lock, self()); }

int __syscall_lock_try_acquire(_LOCK_T* lock) { return try_take(lock, self()) ? 0 : 1; }

void __syscall_lock_release(_LOCK_T* lock) { __atomic_store_n(lock, 0, __ATOMIC_RELEASE); }

void __syscall_lock_acquire_recursive(_LOCK_RECURSIVE_T* lock) {
    const uint32_t me = self();
    if (__atomic_load_n(&lock->lock, __ATOMIC_RELAXED) != me) take(&lock->lock, me);
    lock->counter++;
}

int __syscall_lock_try_acquire_recursive(_LOCK_RECURSIVE_T* lock) {
    const uint32_t me = self();
    if (__atomic_load_n(&lock->lock, __ATOMIC_RELAXED) != me && !try_take(&lock->lock, me)) return 1;
    lock->counter++;
    return 0;
}

void __syscall_lock_release_recursive(_LOCK_RECURSIVE_T* lock) {
    if (--lock->counter == 0) __atomic_store_n(&lock->lock, 0, __ATOMIC_RELEASE);
}

// Both from the system tick: the time of day is not known here, os.time counts from when the console started
int __syscall_clock_gettime(clockid_t, struct timespec* tp) {
    const uint64_t ns = nanoseconds();
    tp->tv_sec = time_t(ns / 1'000'000'000), tp->tv_nsec = long(ns % 1'000'000'000);
    return 0;
}

int __syscall_gettod_r(struct _reent*, struct timeval* tp, struct timezone*) {
    const uint64_t ns = nanoseconds();
    if (tp) tp->tv_sec = time_t(ns / 1'000'000'000), tp->tv_usec = suseconds_t(ns % 1'000'000'000 / 1000);
    return 0;
}

void __syscall_abort() {
    static const char text[] = "modkit: abort";
    svcOutputDebugString(text, sizeof text - 1);
    svcBreak(0, 0, 0);
    for (;;) {}
}

void __syscall_exit(int) { __syscall_abort(); }

}  // extern "C"
