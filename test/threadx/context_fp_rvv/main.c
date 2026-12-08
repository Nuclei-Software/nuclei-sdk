/*
 * ThreadX Nuclei port: floating point (f) and vector (v) context test.
 *
 * Thread A writes a known pattern into the whole FP register file (f0-f31 and
 * fcsr) and into the whole vector register file (v0-v31 plus vstart / vtype /
 * vl / vcsr), then sleeps so that thread B can run and overwrite all of them
 * with its own pattern.  When A is resumed the port must have restored its
 * context, so A verifies every register.
 *
 * The same check is repeated while a periodic timer callback runs in interrupt
 * context (TX_TIMER_PROCESS_IN_ISR) and clobbers f / v registers: the
 * interrupt entry / exit path has to preserve the interrupted thread state.
 *
 * Prints PASS/FAIL and counts the failed checks.
 *
 * Build with CORE=ux600fd                     (RV64FD)      for the FP part
 *       CORE=ux600f ARCH_EXT=_zve64f_zvl32b_zvl64b (RV64FV) for both parts.
 */

#include "tx_api.h"
#include "nuclei_sdk_soc.h"

#include <stdio.h>
#include <string.h>

#define TEST_STACK_SIZE         16384
/* Number of check iterations per thread A pass.  Override with
 * EXTRA_CFLAGS=-DTEST_ITERATIONS=<n> for a longer or shorter soak. */
#ifndef TEST_ITERATIONS
#define TEST_ITERATIONS         1000
#endif

/* Upper bound for the VLEN the test can hold: 32 * vlenb bytes per buffer.
 * The runtime value is checked at start up. */
#define VEC_MAX_VLENB           128

#if defined(__riscv_flen)
#define HAVE_FP                 1
#else
#define HAVE_FP                 0
#endif

#if defined(__riscv_vector)
#define HAVE_VEC                1
#else
#define HAVE_VEC                0
#endif

#if HAVE_FP
/* Use the widest FP load / store the target actually has. */
#if (__riscv_flen == 32)
#define FP_LD_OP                "flw"
#define FP_ST_OP                "fsw"
#define FP_REG_BYTES            4
typedef unsigned int            fp_word_t;
#else
#define FP_LD_OP                "fld"
#define FP_ST_OP                "fsd"
#define FP_REG_BYTES            8
typedef unsigned long long      fp_word_t;
#endif
#endif /* HAVE_FP */

#if __riscv_xlen == 64
#define STORE_OP      "sd"
#else
#define STORE_OP      "sw"
#endif

#define FP_CLOBBER    "f0", "f1", "f2", "f3", "f4", "f5", "f6", "f7", "f8", "f9", "f10", "f11", "f12", "f13", "f14", "f15", "f16", "f17", "f18", "f19", "f20", "f21", "f22", "f23", "f24", "f25", "f26", "f27", "f28", "f29", "f30", "f31"
#define VEC_CLOBBER   "v0", "v1", "v2", "v3", "v4", "v5", "v6", "v7", "v8", "v9", "v10", "v11", "v12", "v13", "v14", "v15", "v16", "v17", "v18", "v19", "v20", "v21", "v22", "v23", "v24", "v25", "v26", "v27", "v28", "v29", "v30", "v31"

/* Stringify a constant offset expression so it can be used inside the asm
 * templates below ("fld f0, <offset>(reg)"). */
#define TX_STR_(x)              #x
#define TX_STR(x)               TX_STR_(x)
#define FP_OFF(n)               TX_STR(n * FP_REG_BYTES)

static TX_THREAD    thread_a;
static TX_THREAD    thread_b;
static TX_THREAD    thread_c;
static TX_THREAD    thread_d;
static TX_TIMER     isr_timer;

static ULONG stack_a[TEST_STACK_SIZE / sizeof(ULONG)];
static ULONG stack_b[TEST_STACK_SIZE / sizeof(ULONG)];
static ULONG stack_c[TEST_STACK_SIZE / sizeof(ULONG)];
static ULONG stack_d[TEST_STACK_SIZE / sizeof(ULONG)];

static volatile ULONG isr_count;
static volatile ULONG fail_count;
static ULONG pass_count;

#if HAVE_FP
static fp_word_t fp_pat_a[32];
static fp_word_t fp_pat_b[32];
static fp_word_t fp_pat_c[32];
static fp_word_t fp_pat_d[32];
static fp_word_t fp_pat_garbage[32];
static fp_word_t fp_out[32];
#endif

#if HAVE_VEC
static unsigned char vec_pat_a[32 * VEC_MAX_VLENB] __attribute__((aligned(64)));
static unsigned char vec_pat_b[32 * VEC_MAX_VLENB] __attribute__((aligned(64)));
static unsigned char vec_pat_c[32 * VEC_MAX_VLENB] __attribute__((aligned(64)));
static unsigned char vec_pat_d[32 * VEC_MAX_VLENB] __attribute__((aligned(64)));
static unsigned char vec_pat_garbage[32 * VEC_MAX_VLENB] __attribute__((aligned(64)));
static unsigned char vec_out[32 * VEC_MAX_VLENB] __attribute__((aligned(64)));
static unsigned long vlenb_value;
/* Runtime probe: vector CSRs read right before the readback vse8.v. */
static volatile unsigned long vec_marker_bad;
#endif

/* -------------------------------------------------------------------------- */
/* Floating point helpers                                                     */
/* -------------------------------------------------------------------------- */
#if HAVE_FP

/* Read the FP control / status register (no FP instruction involved). */
static inline unsigned long fp_get_fcsr(void)
{
    unsigned long csr;
    __asm__ volatile ("csrr %0, 0x003" : "=r" (csr));
    return csr;
}

/* Write f0-f31 from \p in. */
__attribute__((noinline))
static void fp_write(const fp_word_t *in)
{
    __asm__ volatile (
        FP_LD_OP " f0, " FP_OFF(0) "(%0)\n\t"
        FP_LD_OP " f1, " FP_OFF(1) "(%0)\n\t"
        FP_LD_OP " f2, " FP_OFF(2) "(%0)\n\t"
        FP_LD_OP " f3, " FP_OFF(3) "(%0)\n\t"
        FP_LD_OP " f4, " FP_OFF(4) "(%0)\n\t"
        FP_LD_OP " f5, " FP_OFF(5) "(%0)\n\t"
        FP_LD_OP " f6, " FP_OFF(6) "(%0)\n\t"
        FP_LD_OP " f7, " FP_OFF(7) "(%0)\n\t"
        FP_LD_OP " f8, " FP_OFF(8) "(%0)\n\t"
        FP_LD_OP " f9, " FP_OFF(9) "(%0)\n\t"
        FP_LD_OP " f10, " FP_OFF(10) "(%0)\n\t"
        FP_LD_OP " f11, " FP_OFF(11) "(%0)\n\t"
        FP_LD_OP " f12, " FP_OFF(12) "(%0)\n\t"
        FP_LD_OP " f13, " FP_OFF(13) "(%0)\n\t"
        FP_LD_OP " f14, " FP_OFF(14) "(%0)\n\t"
        FP_LD_OP " f15, " FP_OFF(15) "(%0)\n\t"
        FP_LD_OP " f16, " FP_OFF(16) "(%0)\n\t"
        FP_LD_OP " f17, " FP_OFF(17) "(%0)\n\t"
        FP_LD_OP " f18, " FP_OFF(18) "(%0)\n\t"
        FP_LD_OP " f19, " FP_OFF(19) "(%0)\n\t"
        FP_LD_OP " f20, " FP_OFF(20) "(%0)\n\t"
        FP_LD_OP " f21, " FP_OFF(21) "(%0)\n\t"
        FP_LD_OP " f22, " FP_OFF(22) "(%0)\n\t"
        FP_LD_OP " f23, " FP_OFF(23) "(%0)\n\t"
        FP_LD_OP " f24, " FP_OFF(24) "(%0)\n\t"
        FP_LD_OP " f25, " FP_OFF(25) "(%0)\n\t"
        FP_LD_OP " f26, " FP_OFF(26) "(%0)\n\t"
        FP_LD_OP " f27, " FP_OFF(27) "(%0)\n\t"
        FP_LD_OP " f28, " FP_OFF(28) "(%0)\n\t"
        FP_LD_OP " f29, " FP_OFF(29) "(%0)\n\t"
        FP_LD_OP " f30, " FP_OFF(30) "(%0)\n\t"
        FP_LD_OP " f31, " FP_OFF(31) "(%0)\n\t"
        :
        : "r" (in)
        : "memory", FP_CLOBBER);
}

/* Read f0-f31 into \p out. */
__attribute__((noinline))
static void fp_read(fp_word_t *out)
{
    __asm__ volatile (
        FP_ST_OP " f0, " FP_OFF(0) "(%0)\n\t"
        FP_ST_OP " f1, " FP_OFF(1) "(%0)\n\t"
        FP_ST_OP " f2, " FP_OFF(2) "(%0)\n\t"
        FP_ST_OP " f3, " FP_OFF(3) "(%0)\n\t"
        FP_ST_OP " f4, " FP_OFF(4) "(%0)\n\t"
        FP_ST_OP " f5, " FP_OFF(5) "(%0)\n\t"
        FP_ST_OP " f6, " FP_OFF(6) "(%0)\n\t"
        FP_ST_OP " f7, " FP_OFF(7) "(%0)\n\t"
        FP_ST_OP " f8, " FP_OFF(8) "(%0)\n\t"
        FP_ST_OP " f9, " FP_OFF(9) "(%0)\n\t"
        FP_ST_OP " f10, " FP_OFF(10) "(%0)\n\t"
        FP_ST_OP " f11, " FP_OFF(11) "(%0)\n\t"
        FP_ST_OP " f12, " FP_OFF(12) "(%0)\n\t"
        FP_ST_OP " f13, " FP_OFF(13) "(%0)\n\t"
        FP_ST_OP " f14, " FP_OFF(14) "(%0)\n\t"
        FP_ST_OP " f15, " FP_OFF(15) "(%0)\n\t"
        FP_ST_OP " f16, " FP_OFF(16) "(%0)\n\t"
        FP_ST_OP " f17, " FP_OFF(17) "(%0)\n\t"
        FP_ST_OP " f18, " FP_OFF(18) "(%0)\n\t"
        FP_ST_OP " f19, " FP_OFF(19) "(%0)\n\t"
        FP_ST_OP " f20, " FP_OFF(20) "(%0)\n\t"
        FP_ST_OP " f21, " FP_OFF(21) "(%0)\n\t"
        FP_ST_OP " f22, " FP_OFF(22) "(%0)\n\t"
        FP_ST_OP " f23, " FP_OFF(23) "(%0)\n\t"
        FP_ST_OP " f24, " FP_OFF(24) "(%0)\n\t"
        FP_ST_OP " f25, " FP_OFF(25) "(%0)\n\t"
        FP_ST_OP " f26, " FP_OFF(26) "(%0)\n\t"
        FP_ST_OP " f27, " FP_OFF(27) "(%0)\n\t"
        FP_ST_OP " f28, " FP_OFF(28) "(%0)\n\t"
        FP_ST_OP " f29, " FP_OFF(29) "(%0)\n\t"
        FP_ST_OP " f30, " FP_OFF(30) "(%0)\n\t"
        FP_ST_OP " f31, " FP_OFF(31) "(%0)\n\t"
        :
        : "r" (out)
        : "memory", FP_CLOBBER);
}

/* Write f0-f31 from \p in, let other contexts run, then read them back.
 * Returns non zero when fcsr did not survive. */
__attribute__((noinline))
static ULONG fp_switch_roundtrip(const fp_word_t *in, fp_word_t *out, ULONG ticks)
{
    ULONG bad;
    __asm__ volatile (
        "li   %0, 0\n\t"
        FP_LD_OP " f0, " FP_OFF(0) "(%1)\n\t"
        FP_LD_OP " f1, " FP_OFF(1) "(%1)\n\t"
        FP_LD_OP " f2, " FP_OFF(2) "(%1)\n\t"
        FP_LD_OP " f3, " FP_OFF(3) "(%1)\n\t"
        FP_LD_OP " f4, " FP_OFF(4) "(%1)\n\t"
        FP_LD_OP " f5, " FP_OFF(5) "(%1)\n\t"
        FP_LD_OP " f6, " FP_OFF(6) "(%1)\n\t"
        FP_LD_OP " f7, " FP_OFF(7) "(%1)\n\t"
        FP_LD_OP " f8, " FP_OFF(8) "(%1)\n\t"
        FP_LD_OP " f9, " FP_OFF(9) "(%1)\n\t"
        FP_LD_OP " f10, " FP_OFF(10) "(%1)\n\t"
        FP_LD_OP " f11, " FP_OFF(11) "(%1)\n\t"
        FP_LD_OP " f12, " FP_OFF(12) "(%1)\n\t"
        FP_LD_OP " f13, " FP_OFF(13) "(%1)\n\t"
        FP_LD_OP " f14, " FP_OFF(14) "(%1)\n\t"
        FP_LD_OP " f15, " FP_OFF(15) "(%1)\n\t"
        FP_LD_OP " f16, " FP_OFF(16) "(%1)\n\t"
        FP_LD_OP " f17, " FP_OFF(17) "(%1)\n\t"
        FP_LD_OP " f18, " FP_OFF(18) "(%1)\n\t"
        FP_LD_OP " f19, " FP_OFF(19) "(%1)\n\t"
        FP_LD_OP " f20, " FP_OFF(20) "(%1)\n\t"
        FP_LD_OP " f21, " FP_OFF(21) "(%1)\n\t"
        FP_LD_OP " f22, " FP_OFF(22) "(%1)\n\t"
        FP_LD_OP " f23, " FP_OFF(23) "(%1)\n\t"
        FP_LD_OP " f24, " FP_OFF(24) "(%1)\n\t"
        FP_LD_OP " f25, " FP_OFF(25) "(%1)\n\t"
        FP_LD_OP " f26, " FP_OFF(26) "(%1)\n\t"
        FP_LD_OP " f27, " FP_OFF(27) "(%1)\n\t"
        FP_LD_OP " f28, " FP_OFF(28) "(%1)\n\t"
        FP_LD_OP " f29, " FP_OFF(29) "(%1)\n\t"
        FP_LD_OP " f30, " FP_OFF(30) "(%1)\n\t"
        FP_LD_OP " f31, " FP_OFF(31) "(%1)\n\t"
        "mv   a0, %2\n\t"
        "call _tx_thread_sleep\n\t"
        FP_ST_OP " f0, " FP_OFF(0) "(%3)\n\t"
        FP_ST_OP " f1, " FP_OFF(1) "(%3)\n\t"
        FP_ST_OP " f2, " FP_OFF(2) "(%3)\n\t"
        FP_ST_OP " f3, " FP_OFF(3) "(%3)\n\t"
        FP_ST_OP " f4, " FP_OFF(4) "(%3)\n\t"
        FP_ST_OP " f5, " FP_OFF(5) "(%3)\n\t"
        FP_ST_OP " f6, " FP_OFF(6) "(%3)\n\t"
        FP_ST_OP " f7, " FP_OFF(7) "(%3)\n\t"
        FP_ST_OP " f8, " FP_OFF(8) "(%3)\n\t"
        FP_ST_OP " f9, " FP_OFF(9) "(%3)\n\t"
        FP_ST_OP " f10, " FP_OFF(10) "(%3)\n\t"
        FP_ST_OP " f11, " FP_OFF(11) "(%3)\n\t"
        FP_ST_OP " f12, " FP_OFF(12) "(%3)\n\t"
        FP_ST_OP " f13, " FP_OFF(13) "(%3)\n\t"
        FP_ST_OP " f14, " FP_OFF(14) "(%3)\n\t"
        FP_ST_OP " f15, " FP_OFF(15) "(%3)\n\t"
        FP_ST_OP " f16, " FP_OFF(16) "(%3)\n\t"
        FP_ST_OP " f17, " FP_OFF(17) "(%3)\n\t"
        FP_ST_OP " f18, " FP_OFF(18) "(%3)\n\t"
        FP_ST_OP " f19, " FP_OFF(19) "(%3)\n\t"
        FP_ST_OP " f20, " FP_OFF(20) "(%3)\n\t"
        FP_ST_OP " f21, " FP_OFF(21) "(%3)\n\t"
        FP_ST_OP " f22, " FP_OFF(22) "(%3)\n\t"
        FP_ST_OP " f23, " FP_OFF(23) "(%3)\n\t"
        FP_ST_OP " f24, " FP_OFF(24) "(%3)\n\t"
        FP_ST_OP " f25, " FP_OFF(25) "(%3)\n\t"
        FP_ST_OP " f26, " FP_OFF(26) "(%3)\n\t"
        FP_ST_OP " f27, " FP_OFF(27) "(%3)\n\t"
        FP_ST_OP " f28, " FP_OFF(28) "(%3)\n\t"
        FP_ST_OP " f29, " FP_OFF(29) "(%3)\n\t"
        FP_ST_OP " f30, " FP_OFF(30) "(%3)\n\t"
        FP_ST_OP " f31, " FP_OFF(31) "(%3)\n\t"
        : "=&r" (bad)
        : "r" (in), "r" (ticks), "r" (out)
        : "t0", "t1", "t2", "t3", "t4", "t5", "t6",
          "a0", "a1", "a2", "a3", "a4", "a5", "a6", "a7", "ra", "memory",
          FP_CLOBBER);
    return bad;
}

/* Write f0-f31 from \p in, spin for \p delta timer ticks with interrupts
 * enabled (no C call, so only the interrupt path can damage the registers),
 * then read them back. */
__attribute__((noinline))
static void fp_isr_roundtrip(const fp_word_t *in, fp_word_t *out, ULONG delta)
{
    ULONG deadline;
    __asm__ volatile (
        FP_LD_OP " f0, " FP_OFF(0) "(%1)\n\t"
        FP_LD_OP " f1, " FP_OFF(1) "(%1)\n\t"
        FP_LD_OP " f2, " FP_OFF(2) "(%1)\n\t"
        FP_LD_OP " f3, " FP_OFF(3) "(%1)\n\t"
        FP_LD_OP " f4, " FP_OFF(4) "(%1)\n\t"
        FP_LD_OP " f5, " FP_OFF(5) "(%1)\n\t"
        FP_LD_OP " f6, " FP_OFF(6) "(%1)\n\t"
        FP_LD_OP " f7, " FP_OFF(7) "(%1)\n\t"
        FP_LD_OP " f8, " FP_OFF(8) "(%1)\n\t"
        FP_LD_OP " f9, " FP_OFF(9) "(%1)\n\t"
        FP_LD_OP " f10, " FP_OFF(10) "(%1)\n\t"
        FP_LD_OP " f11, " FP_OFF(11) "(%1)\n\t"
        FP_LD_OP " f12, " FP_OFF(12) "(%1)\n\t"
        FP_LD_OP " f13, " FP_OFF(13) "(%1)\n\t"
        FP_LD_OP " f14, " FP_OFF(14) "(%1)\n\t"
        FP_LD_OP " f15, " FP_OFF(15) "(%1)\n\t"
        FP_LD_OP " f16, " FP_OFF(16) "(%1)\n\t"
        FP_LD_OP " f17, " FP_OFF(17) "(%1)\n\t"
        FP_LD_OP " f18, " FP_OFF(18) "(%1)\n\t"
        FP_LD_OP " f19, " FP_OFF(19) "(%1)\n\t"
        FP_LD_OP " f20, " FP_OFF(20) "(%1)\n\t"
        FP_LD_OP " f21, " FP_OFF(21) "(%1)\n\t"
        FP_LD_OP " f22, " FP_OFF(22) "(%1)\n\t"
        FP_LD_OP " f23, " FP_OFF(23) "(%1)\n\t"
        FP_LD_OP " f24, " FP_OFF(24) "(%1)\n\t"
        FP_LD_OP " f25, " FP_OFF(25) "(%1)\n\t"
        FP_LD_OP " f26, " FP_OFF(26) "(%1)\n\t"
        FP_LD_OP " f27, " FP_OFF(27) "(%1)\n\t"
        FP_LD_OP " f28, " FP_OFF(28) "(%1)\n\t"
        FP_LD_OP " f29, " FP_OFF(29) "(%1)\n\t"
        FP_LD_OP " f30, " FP_OFF(30) "(%1)\n\t"
        FP_LD_OP " f31, " FP_OFF(31) "(%1)\n\t"
        "li   t0, 0x60\n\t"
        "csrw 0x003, t0\n\t"
        "csrr t2, 0xc01\n\t"           /* CSR_TIME */
        "add  %0, t2, %2\n\t"
        "1:\n\t"
        "csrr t2, 0xc01\n\t"
        "bltu t2, %0, 1b\n\t"
        FP_ST_OP " f0, " FP_OFF(0) "(%3)\n\t"
        FP_ST_OP " f1, " FP_OFF(1) "(%3)\n\t"
        FP_ST_OP " f2, " FP_OFF(2) "(%3)\n\t"
        FP_ST_OP " f3, " FP_OFF(3) "(%3)\n\t"
        FP_ST_OP " f4, " FP_OFF(4) "(%3)\n\t"
        FP_ST_OP " f5, " FP_OFF(5) "(%3)\n\t"
        FP_ST_OP " f6, " FP_OFF(6) "(%3)\n\t"
        FP_ST_OP " f7, " FP_OFF(7) "(%3)\n\t"
        FP_ST_OP " f8, " FP_OFF(8) "(%3)\n\t"
        FP_ST_OP " f9, " FP_OFF(9) "(%3)\n\t"
        FP_ST_OP " f10, " FP_OFF(10) "(%3)\n\t"
        FP_ST_OP " f11, " FP_OFF(11) "(%3)\n\t"
        FP_ST_OP " f12, " FP_OFF(12) "(%3)\n\t"
        FP_ST_OP " f13, " FP_OFF(13) "(%3)\n\t"
        FP_ST_OP " f14, " FP_OFF(14) "(%3)\n\t"
        FP_ST_OP " f15, " FP_OFF(15) "(%3)\n\t"
        FP_ST_OP " f16, " FP_OFF(16) "(%3)\n\t"
        FP_ST_OP " f17, " FP_OFF(17) "(%3)\n\t"
        FP_ST_OP " f18, " FP_OFF(18) "(%3)\n\t"
        FP_ST_OP " f19, " FP_OFF(19) "(%3)\n\t"
        FP_ST_OP " f20, " FP_OFF(20) "(%3)\n\t"
        FP_ST_OP " f21, " FP_OFF(21) "(%3)\n\t"
        FP_ST_OP " f22, " FP_OFF(22) "(%3)\n\t"
        FP_ST_OP " f23, " FP_OFF(23) "(%3)\n\t"
        FP_ST_OP " f24, " FP_OFF(24) "(%3)\n\t"
        FP_ST_OP " f25, " FP_OFF(25) "(%3)\n\t"
        FP_ST_OP " f26, " FP_OFF(26) "(%3)\n\t"
        FP_ST_OP " f27, " FP_OFF(27) "(%3)\n\t"
        FP_ST_OP " f28, " FP_OFF(28) "(%3)\n\t"
        FP_ST_OP " f29, " FP_OFF(29) "(%3)\n\t"
        FP_ST_OP " f30, " FP_OFF(30) "(%3)\n\t"
        FP_ST_OP " f31, " FP_OFF(31) "(%3)\n\t"
        : "=&r" (deadline)
        : "r" (in), "r" (delta), "r" (out)
        : "t0", "t2", "memory", FP_CLOBBER);
}
#endif /* HAVE_FP */

/* -------------------------------------------------------------------------- */
/* Vector helpers                                                             */
/* -------------------------------------------------------------------------- */
#if HAVE_VEC
/* The vector register file is copied with e8/m8 groups: one group is 8 * vlenb
 * bytes, the whole register file is 32 * vlenb bytes. */

__attribute__((noinline))
static void vec_write(const unsigned char *in)
{
    __asm__ volatile (
        "csrr t0, 0xc22\n\t"                 /* vlenb */
        "slli t0, t0, 3\n\t"                 /* 8 * vlenb */
        "vsetvli t1, x0, e8, m8, ta, ma\n\t"
        "vle8.v v0, (%0)\n\t"
        "add  t2, %0, t0\n\t"
        "vle8.v v8, (t2)\n\t"
        "add  t2, t2, t0\n\t"
        "vle8.v v16, (t2)\n\t"
        "add  t2, t2, t0\n\t"
        "vle8.v v24, (t2)\n\t"
        :
        : "r" (in)
        : "t0", "t1", "t2", "memory", VEC_CLOBBER);
}

__attribute__((noinline))
static void vec_read(unsigned char *out)
{
    __asm__ volatile (
        "csrr t0, 0xc22\n\t"
        "slli t0, t0, 3\n\t"
        "vsetvli t1, x0, e8, m8, ta, ma\n\t"
        "vse8.v v0, (%0)\n\t"
        "add  t2, %0, t0\n\t"
        "vse8.v v8, (t2)\n\t"
        "add  t2, t2, t0\n\t"
        "vse8.v v16, (t2)\n\t"
        "add  t2, t2, t0\n\t"
        "vse8.v v24, (t2)\n\t"
        :
        : "r" (out)
        : "t0", "t1", "t2", "memory", VEC_CLOBBER);
}

/* Write v0-v31 from \p in, let other contexts run, then copy the register
 * file back to \p out.  Only the register file itself is checked here:
 * vl / vtype / vcsr are call-clobbered by the vector ABI, so a C level call is
 * allowed to change them (vec_isr_roundtrip() checks them instead, where no C
 * call happens between the marker and the check). */
__attribute__((noinline))
static void vec_switch_roundtrip(const unsigned char *in, unsigned char *out, ULONG ticks)
{
    __asm__ volatile (
        "csrr t0, 0xc22\n\t"                 /* vlenb */
        "slli t0, t0, 3\n\t"                 /* 8 * vlenb, kept in t0 */
        "vsetvli t1, x0, e8, m8, ta, ma\n\t"
        "vle8.v v0, (%0)\n\t"
        "add  t2, %0, t0\n\t"
        "vle8.v v8, (t2)\n\t"
        "add  t2, t2, t0\n\t"
        "vle8.v v16, (t2)\n\t"
        "add  t2, t2, t0\n\t"
        "vle8.v v24, (t2)\n\t"
        "mv   a0, %2\n\t"
        "call _tx_thread_sleep\n\t"
        /* t0 is caller-saved: recompute 8*vlenb after the C call. */
        "csrr t0, 0xc22\n\t"
        "slli t0, t0, 3\n\t"
        "vsetvli t1, x0, e8, m8, ta, ma\n\t"
        "vse8.v v0, (%1)\n\t"
        "add  t2, %1, t0\n\t"
        "vse8.v v8, (t2)\n\t"
        "add  t2, t2, t0\n\t"
        "vse8.v v16, (t2)\n\t"
        "add  t2, t2, t0\n\t"
        "vse8.v v24, (t2)\n\t"
        :
        : "r" (in), "r" (out), "r" (ticks)
        : "t0", "t1", "t2", "t3", "t4", "t5", "t6",
          "a0", "a1", "a2", "a3", "a4", "a5", "a6", "a7", "ra",
          "memory", VEC_CLOBBER);
}

/* Write v0-v31 from \p in, set marker vl / vtype / vcsr, spin with interrupts
 * enabled (no C call, so only the interrupt path can damage the state), then
 * count the mismatching markers and copy the register file back to \p out.
 * The marker count is reported through vec_marker_bad. */
__attribute__((noinline))
static void vec_isr_roundtrip(const unsigned char *in, unsigned char *out, ULONG delta)
{
    __asm__ volatile (
        "csrr t0, 0xc22\n\t"
        "slli t0, t0, 3\n\t"
        "vsetvli t1, x0, e8, m8, ta, ma\n\t"
        "vle8.v v0, (%0)\n\t"
        "add  t2, %0, t0\n\t"
        "vle8.v v8, (t2)\n\t"
        "add  t2, t2, t0\n\t"
        "vle8.v v16, (t2)\n\t"
        "add  t2, t2, t0\n\t"
        "vle8.v v24, (t2)\n\t"
        /* marker: vl = 3, vtype = e32/m1, vcsr = 7 */
        "vsetvli t4, x0, e8, m1\n\t"     /* vl = vlenb, vtype = 0 */
        "li   t1, 7\n\t"
        "csrw 0x00f, t1\n\t"
        "csrr t2, 0xc01\n\t"                  /* CSR_TIME */
        "add  t3, t2, %1\n\t"
        "1:\n\t"
        "csrr t2, 0xc01\n\t"
        "bltu t2, t3, 1b\n\t"
        /* the interrupt handler must have left the markers alone */
        "li   t4, 0\n\t"
        "csrr t5, 0xc20\n\t"                  /* vl */
        "csrr t6, 0xc22\n\t"                  /* vlenb */
        "beq  t5, t6, 5f\n\t"
        "ori  t4, t4, 1\n\t"
        "5:\n\t"
        "csrr t5, 0xc21\n\t"                  /* vtype: e8/m1 == 0 */
        "beqz t5, 6f\n\t"
        "ori  t4, t4, 2\n\t"
        "6:\n\t"
        "csrr t5, 0x00f\n\t"                  /* vcsr */
        "li   t6, 7\n\t"
        "beq  t5, t6, 7f\n\t"
        "ori  t4, t4, 4\n\t"
        "7:\n\t"
        STORE_OP " t4, 0(%3)\n\t"
        "vsetvli t1, x0, e8, m8, ta, ma\n\t"
        "vse8.v v0, (%2)\n\t"
        "add  t2, %2, t0\n\t"
        "vse8.v v8, (t2)\n\t"
        "add  t2, t2, t0\n\t"
        "vse8.v v16, (t2)\n\t"
        "add  t2, t2, t0\n\t"
        "vse8.v v24, (t2)\n\t"
        :
        : "r" (in), "r" (delta), "r" (out), "r" (&vec_marker_bad)
        : "t0", "t1", "t2", "t3", "t4", "t5", "t6", "memory", VEC_CLOBBER);
}
#endif /* HAVE_VEC */

/* -------------------------------------------------------------------------- */
/* Test helpers                                                              */
/* -------------------------------------------------------------------------- */
static void report(ULONG *failed, const char *what)
{
    if (*failed == 0) {
        pass_count++;
    } else {
        fail_count++;
        printf("FAIL: %s (%lu mismatching registers/fields)\r\n", what, (unsigned long)*failed);
        *failed = 0;
    }
}

#if HAVE_FP
static void fp_fill(fp_word_t *pat, unsigned long seed)
{
    int i;

    for (i = 0; i < 32; i++) {
#if (__riscv_flen == 32)
        pat[i] = 0x3f800000u | ((unsigned int)(seed & 0xff) << 16) | ((unsigned int)i << 8);
#else
        pat[i] = 0x3ff0000000000000ULL | ((unsigned long long)(seed & 0xff) << 40)
                 | ((unsigned long long)i << 16);
#endif
    }
}
#endif

#if HAVE_VEC
static void vec_fill(unsigned char *pat, unsigned char seed)
{
    unsigned long i;

    for (i = 0; i < vlenb_value * 32; i++) {
        pat[i] = (unsigned char)((i * 37u + (unsigned long)seed * 11u + (i >> 8)) & 0xff);
    }
}
#endif

/* -------------------------------------------------------------------------- */
/* Thread A: the checker                                                      */
/* -------------------------------------------------------------------------- */
static void thread_a_entry(ULONG thread_input)
{
    ULONG iter;
    ULONG failed = 0;

    (void)thread_input;

    for (iter = 0; iter < TEST_ITERATIONS; iter++) {
#if HAVE_FP
        fp_fill(fp_pat_a, iter + 1);
        failed = fp_switch_roundtrip(fp_pat_a, fp_out, 2);
        if (memcmp(fp_pat_a, fp_out, sizeof(fp_pat_a)) != 0) {
            failed++;
        }
        report(&failed, "FP context across thread switch");

#endif
#if HAVE_VEC
        vec_fill(vec_pat_a, (unsigned char)(iter + 1));
        failed = 0;
        vec_switch_roundtrip(vec_pat_a, vec_out, 2);
        if (memcmp(vec_pat_a, vec_out, vlenb_value * 32) != 0) {
            ULONG k;

            for (k = 0; k < vlenb_value * 32; k++) {
                if (vec_pat_a[k] != vec_out[k]) {
                    printf("  first vector diff at byte %lu (v%lu, byte %lu): exp %02x got %02x\r\n",
                           (unsigned long)k, (unsigned long)(k / vlenb_value),
                           (unsigned long)(k % vlenb_value),
                           (unsigned)vec_pat_a[k], (unsigned)vec_out[k]);
                    break;
                }
            }
            failed++;
        }
        report(&failed, "vector context across thread switch");

#endif
        printf("iteration %lu done: isr_count = %lu\r\n",
               (unsigned long)iter, (unsigned long)isr_count);
    }

    printf("\r\n==== context_fp_rvv result: %s (pass %lu, fail %lu, isr %lu) ====\r\n",
           (fail_count == 0) ? "PASS" : "FAIL",
           (unsigned long)pass_count, (unsigned long)fail_count,
           (unsigned long)isr_count);
    printf("TEST_DONE\r\n");

    while (1) {
        tx_thread_sleep(TX_TIMER_TICKS_PER_SECOND);
    }
}

/* -------------------------------------------------------------------------- */
/* Thread B: overwrite the whole FP / vector state with a different pattern    */
/* -------------------------------------------------------------------------- */
static void thread_b_entry(ULONG thread_input)
{
    (void)thread_input;

    while (1) {
#if HAVE_FP
        fp_write(fp_pat_b);
#endif
#if HAVE_VEC
        vec_write(vec_pat_b);
#endif
        tx_thread_sleep(1);
    }
}

/* Additional overwriters: thread C sits between A and B in priority and uses a
 * time slice, thread D has a higher priority than A, so it preempts A every
 * time both are made ready in the same tick.  Both clobber the whole FP / vector
 * register file, so any missing save / restore shows up as a mismatch in A. */
static void thread_c_entry(ULONG thread_input)
{
    (void)thread_input;

    while (1) {
#if HAVE_FP
        fp_write(fp_pat_c);
#endif
#if HAVE_VEC
        vec_write(vec_pat_c);
#endif
        tx_thread_sleep(1);
    }
}

static void thread_d_entry(ULONG thread_input)
{
    (void)thread_input;

    while (1) {
#if HAVE_FP
        fp_write(fp_pat_d);
#endif
#if HAVE_VEC
        vec_write(vec_pat_d);
#endif
        tx_thread_sleep(2);
    }
}

/* -------------------------------------------------------------------------- */
/* Timer callback: runs in interrupt context (TX_TIMER_PROCESS_IN_ISR) and     */
/* clobbers the FP / vector register files of the interrupted thread.          */
/* -------------------------------------------------------------------------- */
static void isr_check_entry(ULONG id)
{
    (void)id;

    isr_count++;

}

/* -------------------------------------------------------------------------- */
/* main                                                                       */
/* -------------------------------------------------------------------------- */
int main(void)
{
#if HAVE_FP
    int i;

    fp_fill(fp_pat_b, 0xb0);
    fp_fill(fp_pat_garbage, 0xee);
    fp_fill(fp_pat_c, 0xc0);
    fp_fill(fp_pat_d, 0xd0);
    for (i = 0; i < 32; i++) {
        /* make sure the other contexts use values that never match thread A */
        fp_pat_b[i] ^= 0x00000000ffff0000ULL;
        fp_pat_garbage[i] ^= 0x000000000000ffffULL;
    }
#endif
#if HAVE_VEC
    {
        ULONG vlenb = (ULONG)__RV_CSR_READ(CSR_VLENB);

        if (vlenb == 0 || vlenb > VEC_MAX_VLENB) {
            printf("unsupported VLEN: vlenb = %lu (max %d)\r\n",
                   (unsigned long)vlenb, VEC_MAX_VLENB);
            return 1;
        }
        vlenb_value = vlenb;
        vec_fill(vec_pat_b, 0xb0);
        vec_fill(vec_pat_garbage, 0xee);
        vec_fill(vec_pat_c, 0xc0);
        vec_fill(vec_pat_d, 0xd0);
    }
#endif

    printf("ThreadX FP / vector context test, vlenb = %lu\r\n",
#if HAVE_VEC
           (unsigned long)vlenb_value
#else
           (unsigned long)0
#endif
          );

    tx_kernel_enter();

    return 0;
}

#if defined(SMP_CPU_CNT) && (SMP_CPU_CNT > 1)
/* SMP boot: the boot hart enters the kernel, the other harts wait inside the
 * SMP port until the kernel is initialized.  The weak default smp_main in the
 * SoC startup only parks them in WFI, which leaves the SMP kernel stuck. */
extern void _tx_thread_smp_initialize_wait(void);

void smp_main(void)
{
    if (__get_hart_id() == 0) {
        main();
    } else {
        _tx_thread_smp_initialize_wait();
    }
}
#endif

void tx_application_define(void *first_unused_memory)
{
    (void)first_unused_memory;

    /* thread A: the checker, higher priority, no time slice so that thread B
       only runs when A sleeps on purpose. */
    tx_thread_create(&thread_a, "thread A", thread_a_entry, 0,
                     stack_a, TEST_STACK_SIZE,
                     5, 5, TX_NO_TIME_SLICE, TX_AUTO_START);

    /* thread B: dirties the FP / vector context while A sleeps. */
    tx_thread_create(&thread_b, "thread B", thread_b_entry, 0,
                     stack_b, TEST_STACK_SIZE,
                     10, 10, TX_NO_TIME_SLICE, TX_AUTO_START);

    /* thread C: between A and B in priority, with a time slice. */
    tx_thread_create(&thread_c, "thread C", thread_c_entry, 0,
                     stack_c, TEST_STACK_SIZE,
                     7, 7, 1, TX_AUTO_START);

    /* thread D: higher priority than A, so it preempts A when both are ready. */
    tx_thread_create(&thread_d, "thread D", thread_d_entry, 0,
                     stack_d, TEST_STACK_SIZE,
                     3, 3, TX_NO_TIME_SLICE, TX_AUTO_START);

#if defined(TX_THREAD_SMP) && defined(SMP_CPU_CNT) && (SMP_CPU_CNT > 1)
    /* Keep the lowest priority overwriter on the other core, so the context
     * switch also crosses cores.  The FP / vector areas belong to the thread,
     * not to the core, so this must still work. */
    tx_thread_smp_core_exclude(&thread_b, 0x1);
#endif

    /* Timer callback in interrupt context: checks the interrupt entry / exit
       path (requires TX_TIMER_PROCESS_IN_ISR in tx_user.h). */
    tx_timer_create(&isr_timer, "isr check", isr_check_entry, 0,
                    (TX_TIMER_TICKS_PER_SECOND / 50),
                    (TX_TIMER_TICKS_PER_SECOND / 50),
                    TX_AUTO_ACTIVATE);
}
