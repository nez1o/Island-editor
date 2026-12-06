// Hooks and calls between the game and modkit (host.cpp), in the registers' own terms.

    .section .text.modkit_stubs, "ax", %progbits

// One stub per slot: a hooked function, or a callback, jumps to its stub (8 bytes each); w17 says which slot it is.
// x16 and x17 are free at a function's start, and the hook's own jump may have used x17 already.
    .global modkit_hook_stubs
    .hidden modkit_hook_stubs
    .type modkit_hook_stubs, %function
    .balign 16
modkit_hook_stubs:
    .set slot, 0
    .rept 1024
    movz w17, #slot
    b modkit_hook_common
    .set slot, slot + 1
    .endr
    .size modkit_hook_stubs, . - modkit_hook_stubs

// A HookFrame (host.cpp) on the stack: the arguments, the whole q0-q7, x8 and where the caller's stack arguments are,
// and what the function returns (as the registers are at the start, until the original runs); then modkit_dispatch
// (slot, frame), and the return registers from the frame.
    .type modkit_hook_common, %function
modkit_hook_common:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    sub sp, sp, #0x160
    stp x0, x1, [sp, #0x00]
    stp x2, x3, [sp, #0x10]
    stp x4, x5, [sp, #0x20]
    stp x6, x7, [sp, #0x30]
    stp d0, d1, [sp, #0x40]
    stp d2, d3, [sp, #0x50]
    stp d4, d5, [sp, #0x60]
    stp d6, d7, [sp, #0x70]
    stp q0, q1, [sp, #0x80]
    stp q2, q3, [sp, #0xa0]
    stp q4, q5, [sp, #0xc0]
    stp q6, q7, [sp, #0xe0]
    add x9, x29, #16
    stp x8, x9, [sp, #0x100]
    stp x0, x1, [sp, #0x110]
    stp q0, q1, [sp, #0x120]
    stp q2, q3, [sp, #0x140]
    mov w0, w17
    mov x1, sp
    bl modkit_dispatch
    ldp x0, x1, [sp, #0x110]
    ldp q0, q1, [sp, #0x120]
    ldp q2, q3, [sp, #0x140]
    mov sp, x29
    ldp x29, x30, [sp], #16
    ret
    .size modkit_hook_common, . - modkit_hook_common

// modkit_native_call(function, NativeCall*): calls it with x0-x7, x8, q0-q7 and 64 bytes of stack arguments from the
// NativeCall (host.cpp), and puts x0-x7 and q0-q7 back in it after.
    .global modkit_native_call
    .hidden modkit_native_call
    .type modkit_native_call, %function
modkit_native_call:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x1
    mov x16, x0
    sub sp, sp, #64
    ldr x9, [x19, #0x48]
    cbz x9, 1f
    ldp x10, x11, [x9, #0x00]
    stp x10, x11, [sp, #0x00]
    ldp x10, x11, [x9, #0x10]
    stp x10, x11, [sp, #0x10]
    ldp x10, x11, [x9, #0x20]
    stp x10, x11, [sp, #0x20]
    ldp x10, x11, [x9, #0x30]
    stp x10, x11, [sp, #0x30]
1:
    ldp q0, q1, [x19, #0x50]
    ldp q2, q3, [x19, #0x70]
    ldp q4, q5, [x19, #0x90]
    ldp q6, q7, [x19, #0xb0]
    ldp x0, x1, [x19, #0x00]
    ldp x2, x3, [x19, #0x10]
    ldp x4, x5, [x19, #0x20]
    ldp x6, x7, [x19, #0x30]
    ldr x8, [x19, #0x40]
    blr x16
    stp x0, x1, [x19, #0xd0]
    stp x2, x3, [x19, #0xe0]
    stp x4, x5, [x19, #0xf0]
    stp x6, x7, [x19, #0x100]
    stp q0, q1, [x19, #0x110]
    stp q2, q3, [x19, #0x130]
    stp q4, q5, [x19, #0x150]
    stp q6, q7, [x19, #0x170]
    mov sp, x29
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
    .size modkit_native_call, . - modkit_native_call
