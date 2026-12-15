#pragma once

#include "common.hpp"

#define EXL_MODULE_NAME "modkit"

#define EXL_DEBUG
#define EXL_USE_FAKEHEAP

/*
#define EXL_SUPPORTS_REBOOTPAYLOAD
*/

namespace exl::setting {
    /* How large the fake .bss heap will be. */
    // malloc's, for the module's own C++ (Lua's memory comes from the game's heap: host.cpp, "Lua's memory"). The module's
    // memory comes out of the game's heaps, and a Switch leaves them little: 32 MB here crashed the game's boot
    constexpr size_t HeapSize = 0x80000;  // 512 KB (when it is full, C++ new takes Lua's memory)

    /* How large the JIT area will be for hooks. */
    constexpr size_t JitSize = 0x40000;  // ~1300 hooks

    /* How large the area will be inline hook pool. */
    constexpr size_t InlinePoolSize = 0x2000;

    /* How large the formatting buffer should be for logging. The buffer will be on the stack. */
    constexpr size_t LogBufferSize = 512;

    /* Sanity checks. */
    static_assert(ALIGN_UP(JitSize, PAGE_SIZE) == JitSize, "");
    static_assert(ALIGN_UP(InlinePoolSize, PAGE_SIZE) == InlinePoolSize, "");
}
