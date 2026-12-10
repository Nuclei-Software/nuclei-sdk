#include "riscv_encoding.h"
#include "cpufeature.h"
/* Include socfeature.h to get SoC feature macros, such as CFG_SOC_LOCAL_HARTID_MASK
 * which is used to get the local hart id inside current cluster */
#include "socfeature.h"

#ifndef __riscv_32e
#define portRegNum          32
#else
#define portRegNum          14
#endif

#define portCONTEXT_SIZE    ( portRegNum * REGBYTES )

/*  Byte offsets of the TX_THREAD fields touched by this file.
 *
 *  On this port LONG/ULONG are deliberately 32-bit on BOTH RV32 and RV64
 *  (ThreadX ABI requirement, see tx_port.h), while pointers are XLEN.  The
 *  first fields of TX_THREAD are therefore laid out as:
 *
 *      byte  0 : tx_thread_id          (ULONG)  - 4 bytes
 *      byte  4 : tx_thread_run_count   (ULONG)  - 4 bytes
 *      byte  8 : tx_thread_stack_ptr   (VOID *) - XLEN (4 on RV32, 8 on RV64)
 *      byte 16 : tx_thread_stack_start (VOID *)
 *      byte 24 : tx_thread_stack_end   (VOID *)
 *
 *  So tx_thread_run_count is at byte offset 4 and tx_thread_stack_ptr at byte
 *  offset 8 on BOTH RV32 and RV64.  These are NOT written as
 *  "1 * REGBYTES" / "2 * REGBYTES" any more: that only happened to be correct
 *  while ULONG was pointer-sized on RV64 (stack_ptr was at offset 16 then).
 *  Keep in sync with struct TX_THREAD_STRUCT in tx_api.h.  */
#define TX_THREAD_RUN_COUNT_OFFSET      4
#define TX_THREAD_STACK_PTR_OFFSET      8

    EXTERN _tx_thread_current_ptr

/* Execution profile hook (TX_EXECUTION_PROFILE_ENABLE / TX_ENABLE_EXECUTION_CHANGE_NOTIFY,
 * both defined by OS/ThreadX/build.mk when THREADX_EXECUTION_PROFILE=1).
 * A plain call is enough: the context frame is already on the stack, so the
 * callee saved registers live in the frame and ra is either reloaded from it or
 * overwritten by the code right after the hook (JALMNXTI, the next call). */
EXEC_PROFILE_CALL MACRO fn
#if defined(TX_EXECUTION_PROFILE_ENABLE) || defined(TX_ENABLE_EXECUTION_CHANGE_NOTIFY)
    call fn
#endif
    ENDM
    EXTERN _tx_thread_execute_ptr
    EXTERN _tx_find_ready_thread
    EXTERN CSTACK$$Limit
    EXTERN PortThreadSwitch
    PUBLIC _tx_thread_schedule, eclic_msip_handler

    SECTION `.text`:CODE:NOROOT(2)
    CODE

/*
 * VOID   _tx_thread_schedule(VOID);
 */

/* Start the first task.  This also clears the bit that indicates the FPU is
    in use in case the FPU was used before the scheduler was started - which
    would otherwise result in the unnecessary leaving of space in the stack
    for lazy saving of FPU registers. */
    ALIGN 3
_tx_thread_schedule:
    /* Setup Interrupt Stack using
       The stack that was used by main()
       before the scheduler is started is
       no longer required after the scheduler is started.
       Interrupt stack pointer is stored in CSR_MSCRATCH */
#if defined(SMP_CPU_CNT) && (SMP_CPU_CNT > 1)
    /* get correct sp for each cpu
     * each stack size is __STACK_SIZE
     * defined in linker script */
    EXTERN  __STACK_SIZE
    lui t1, %hi(__STACK_SIZE)
    addi t1, t1, %lo(__STACK_SIZE)
    la t0, CSTACK$$Limit
    csrr a0, CSR_MHARTID
    andi a0, a0, CFG_SOC_LOCAL_HARTID_MASK
    li a1, 0
_per_cpu_init_sp_cont:
    beq a0, a1, _per_cpu_init_sp_fin
    sub t0, t0, t1
    addi a1, a1, 1
    j _per_cpu_init_sp_cont
_per_cpu_init_sp_fin:
#else
    la t0, CSTACK$$Limit
#endif
    csrw CSR_MSCRATCH, t0
    /* Request _tx_find_ready_thread to set the current thread. */
    li a0, 1
    call _tx_find_ready_thread

    /* Increment the run count for this thread.  */
    /* _tx_thread_current_ptr[coreid] -> tx_thread_run_count++;  */
    lw    t0, TX_THREAD_RUN_COUNT_OFFSET(a0)
    addi  t0, t0, 1
    sw    t0, TX_THREAD_RUN_COUNT_OFFSET(a0)

    /* Read sp from the selected thread -> tx_thread_stack_ptr.  Offset is 8
       because the two ULONG fields ahead of it (tx_thread_id and
       tx_thread_run_count, 4 bytes each) occupy byte 0..7.  */
    LOAD sp, TX_THREAD_STACK_PTR_OFFSET(a0)
    EXEC_PROFILE_CALL _tx_execution_thread_enter
    /* Pop PC from stack and set MEPC */
    LOAD t0,  0  * REGBYTES(sp)
    csrw CSR_MEPC, t0
    /* Pop mstatus from stack and set it */
    LOAD t0,  (portRegNum - 1)  * REGBYTES(sp)
    csrw CSR_MSTATUS, t0
    /* Interrupt still disable here */
    /* Restore Registers from Stack */
    LOAD x1,  1  * REGBYTES(sp)    /* RA */
    LOAD x5,  2  * REGBYTES(sp)
    LOAD x6,  3  * REGBYTES(sp)
    LOAD x7,  4  * REGBYTES(sp)
    LOAD x8,  5  * REGBYTES(sp)
    LOAD x9,  6  * REGBYTES(sp)
    LOAD x10, 7  * REGBYTES(sp)
    LOAD x11, 8  * REGBYTES(sp)
    LOAD x12, 9  * REGBYTES(sp)
    LOAD x13, 10 * REGBYTES(sp)
    LOAD x14, 11 * REGBYTES(sp)
    LOAD x15, 12 * REGBYTES(sp)
#ifndef __riscv_32e
    LOAD x16, 13 * REGBYTES(sp)
    LOAD x17, 14 * REGBYTES(sp)
    LOAD x18, 15 * REGBYTES(sp)
    LOAD x19, 16 * REGBYTES(sp)
    LOAD x20, 17 * REGBYTES(sp)
    LOAD x21, 18 * REGBYTES(sp)
    LOAD x22, 19 * REGBYTES(sp)
    LOAD x23, 20 * REGBYTES(sp)
    LOAD x24, 21 * REGBYTES(sp)
    LOAD x25, 22 * REGBYTES(sp)
    LOAD x26, 23 * REGBYTES(sp)
    LOAD x27, 24 * REGBYTES(sp)
    LOAD x28, 25 * REGBYTES(sp)
    LOAD x29, 26 * REGBYTES(sp)
    LOAD x30, 27 * REGBYTES(sp)
    LOAD x31, 28 * REGBYTES(sp)
#endif

    addi sp, sp, portCONTEXT_SIZE

    mret

    ALIGN 2
eclic_msip_handler:
#if defined(__riscv_flen)
    addi sp, sp, -(2 * REGBYTES)
    STORE t0, 0 * REGBYTES(sp)
    STORE t1, 1 * REGBYTES(sp)
_save_fp_stack:
    csrr t0, CSR_MSTATUS
    li t1, MSTATUS_FS_DIRTY
    and t0,t0,t1
#if defined(__riscv_vector)
    bne t0, t1, _save_vector_stack
#else
    bne t0, t1, _save_integer_stack
#endif
    LOAD t0, 0 * REGBYTES(sp)
    LOAD t1, 1 * REGBYTES(sp)
    addi sp, sp, (2 * REGBYTES)

    /* Save fp registers and fcsr and 3 reserved reg space, make sure 16 bytes aligned */
    addi sp, sp, -(5 * REGBYTES)
    STORE t0,   0 * REGBYTES(sp)
    csrr  t0, CSR_FCSR
    STORE t0,   1 * REGBYTES(sp)
    LOAD t0, 0 * REGBYTES(sp)
    addi sp, sp, (1 * REGBYTES)
    addi sp, sp, -(32 * FPREGBYTES)
    FPSTORE f0 , 0  * FPREGBYTES(sp)
    FPSTORE f1 , 1  * FPREGBYTES(sp)
    FPSTORE f2 , 2  * FPREGBYTES(sp)
    FPSTORE f3 , 3  * FPREGBYTES(sp)
    FPSTORE f4 , 4  * FPREGBYTES(sp)
    FPSTORE f5 , 5  * FPREGBYTES(sp)
    FPSTORE f6 , 6  * FPREGBYTES(sp)
    FPSTORE f7 , 7  * FPREGBYTES(sp)
    FPSTORE f8 , 8  * FPREGBYTES(sp)
    FPSTORE f9 , 9  * FPREGBYTES(sp)
    FPSTORE f10, 10 * FPREGBYTES(sp)
    FPSTORE f11, 11 * FPREGBYTES(sp)
    FPSTORE f12, 12 * FPREGBYTES(sp)
    FPSTORE f13, 13 * FPREGBYTES(sp)
    FPSTORE f14, 14 * FPREGBYTES(sp)
    FPSTORE f15, 15 * FPREGBYTES(sp)
    FPSTORE f16, 16 * FPREGBYTES(sp)
    FPSTORE f17, 17 * FPREGBYTES(sp)
    FPSTORE f18, 18 * FPREGBYTES(sp)
    FPSTORE f19, 19 * FPREGBYTES(sp)
    FPSTORE f20, 20 * FPREGBYTES(sp)
    FPSTORE f21, 21 * FPREGBYTES(sp)
    FPSTORE f22, 22 * FPREGBYTES(sp)
    FPSTORE f23, 23 * FPREGBYTES(sp)
    FPSTORE f24, 24 * FPREGBYTES(sp)
    FPSTORE f25, 25 * FPREGBYTES(sp)
    FPSTORE f26, 26 * FPREGBYTES(sp)
    FPSTORE f27, 27 * FPREGBYTES(sp)
    FPSTORE f28, 28 * FPREGBYTES(sp)
    FPSTORE f29, 29 * FPREGBYTES(sp)
    FPSTORE f30, 30 * FPREGBYTES(sp)
    FPSTORE f31, 31 * FPREGBYTES(sp)
#endif
#if defined(__riscv_vector)
    addi sp, sp, -(2 * REGBYTES)
    STORE t0, 0 * REGBYTES(sp)
    STORE t1, 1 * REGBYTES(sp)
_save_vector_stack:
    csrr t0, CSR_MSTATUS
    li t1, MSTATUS_VS_DIRTY
    and t0,t0,t1
    bne t0, t1, _save_integer_stack
    LOAD t0, 0 * REGBYTES(sp)
    LOAD t1, 1 * REGBYTES(sp)
    addi sp, sp, (2 * REGBYTES)

    /* Save vector registers and vtype/vl/vstart/vcsr */
    addi sp, sp, -(6 * REGBYTES)
    STORE t0,   0 * REGBYTES(sp)
    STORE t1,   1 * REGBYTES(sp)
    csrr  t0, CSR_VSTART
    STORE t0,   2 * REGBYTES(sp)
    csrr  t0, CSR_VTYPE
    STORE t0,   3 * REGBYTES(sp)
    csrr  t0, CSR_VL
    STORE t0,   4 * REGBYTES(sp)
    csrr  t0, CSR_VCSR
    STORE t0,   5 * REGBYTES(sp)

    mv t1, sp
    csrr  t0, CSR_VLENB
    slli t0, t0, 5
    /* t1 is the new temp stack where t0, t1 saved */
    sub t1, t1, t0
    LOAD t0, 0 * REGBYTES(sp)
    STORE t0,   0 * REGBYTES(t1)
    LOAD t0, 1 * REGBYTES(sp)
    STORE t0,   1 * REGBYTES(t1)
    mv sp, t1
    /* new sp -> t1 to save vector registers */
    addi t1, t1, (2 * REGBYTES)
    vsetvli t0, x0, e8, m8, ta, ma
    vse8.v v0, (t1)
    add t1, t1, t0
    vse8.v v8, (t1)
    add t1, t1, t0
    vse8.v v16, (t1)
    add t1, t1, t0
    vse8.v v24, (t1)
    LOAD t0, 0 * REGBYTES(sp)
    LOAD t1, 1 * REGBYTES(sp)
    addi sp, sp, (2 * REGBYTES)
#endif

#if defined(__riscv_flen) || defined(__riscv_vector)
    addi sp, sp, -(2 * REGBYTES)
    STORE t0, 0 * REGBYTES(sp)
    STORE t1, 1 * REGBYTES(sp)
_save_integer_stack:
    LOAD t0, 0 * REGBYTES(sp)
    LOAD t1, 1 * REGBYTES(sp)
    addi sp, sp, (2 * REGBYTES)
#endif
    addi sp, sp, -portCONTEXT_SIZE
    STORE x1,  1  * REGBYTES(sp)    /* RA */
    STORE x5,  2  * REGBYTES(sp)
    STORE x6,  3  * REGBYTES(sp)
    STORE x7,  4  * REGBYTES(sp)
    STORE x8,  5  * REGBYTES(sp)
    STORE x9,  6  * REGBYTES(sp)
    STORE x10, 7  * REGBYTES(sp)
    STORE x11, 8  * REGBYTES(sp)
    STORE x12, 9  * REGBYTES(sp)
    STORE x13, 10 * REGBYTES(sp)
    STORE x14, 11 * REGBYTES(sp)
    STORE x15, 12 * REGBYTES(sp)
#ifndef __riscv_32e
    STORE x16, 13 * REGBYTES(sp)
    STORE x17, 14 * REGBYTES(sp)
    STORE x18, 15 * REGBYTES(sp)
    STORE x19, 16 * REGBYTES(sp)
    STORE x20, 17 * REGBYTES(sp)
    STORE x21, 18 * REGBYTES(sp)
    STORE x22, 19 * REGBYTES(sp)
    STORE x23, 20 * REGBYTES(sp)
    STORE x24, 21 * REGBYTES(sp)
    STORE x25, 22 * REGBYTES(sp)
    STORE x26, 23 * REGBYTES(sp)
    STORE x27, 24 * REGBYTES(sp)
    STORE x28, 25 * REGBYTES(sp)
    STORE x29, 26 * REGBYTES(sp)
    STORE x30, 27 * REGBYTES(sp)
    STORE x31, 28 * REGBYTES(sp)
#endif
    /* Push mstatus to stack */
    csrr t0, CSR_MSTATUS
    STORE t0,  (portRegNum - 1)  * REGBYTES(sp)
    /* Store last pc to thread stack */
    csrr t0, CSR_MEPC
    STORE t0, 0(sp)

    /* Push additional registers */


#if defined(SMP_CPU_CNT) && (SMP_CPU_CNT > 1)
    la t0, _tx_thread_current_ptr
    csrr t1, CSR_MHARTID
    andi t1, t1, CFG_SOC_LOCAL_HARTID_MASK
    slli t1, t1, LOG_REGBYTES
    add t0, t0, t1
#else
    la t0, _tx_thread_current_ptr
#endif
    LOAD t0, 0(t0)
    /* If _tx_thread_current_ptr[coreid] is null, no sp need to be saved */
    beqz t0, _tx_thread_save_switch
    /* Store sp to task stack to _tx_thread_current_ptr -> tx_thread_stack_ptr */
    STORE sp, TX_THREAD_STACK_PTR_OFFSET(t0)

_tx_thread_save_switch:
    /* Switch from the thread stack to the per-core interrupt stack to avoid
       corrupting the thread stack during scheduling. */
    csrrw sp, CSR_MSCRATCHCSWL, sp
    jal PortThreadSwitch
    csrrw sp, CSR_MSCRATCHCSWL, sp
    /* Switch back to the saved thread stack for now; a new stack pointer will
       be loaded for the selected thread below. */

    /* PortThreadSwitch has claimed and published the selected thread in
       _tx_thread_current_ptr[coreid].  Restore that exact thread instead of
       reloading _tx_thread_execute_ptr, which may be changed by another hart. */
#if defined(SMP_CPU_CNT) && (SMP_CPU_CNT > 1)
    la t0, _tx_thread_current_ptr
    csrr t1, CSR_MHARTID
    andi t1, t1, CFG_SOC_LOCAL_HARTID_MASK
    slli t1, t1, LOG_REGBYTES
    add t0, t0, t1
#else
    la t0, _tx_thread_current_ptr
#endif
    LOAD t0, 0(t0)
    /* If _tx_thread_current_ptr[coreid] is null, no sp need to be restored */
    beqz t0, _tx_thread_restore_switch
    LOAD sp, TX_THREAD_STACK_PTR_OFFSET(t0)
    EXEC_PROFILE_CALL _tx_execution_thread_enter
_tx_thread_restore_switch:


    /* Pop PC from stack and set MEPC */
    LOAD t0,  0  * REGBYTES(sp)
    csrw CSR_MEPC, t0
    /* Pop additional registers */

    /* Pop mstatus from stack and set it */
    LOAD t0,  (portRegNum - 1)  * REGBYTES(sp)
    csrw CSR_MSTATUS, t0
    /* Interrupt still disable here */
    /* Restore Registers from Stack */
    LOAD x1,  1  * REGBYTES(sp)    /* RA */
    LOAD x5,  2  * REGBYTES(sp)
    LOAD x6,  3  * REGBYTES(sp)
    LOAD x7,  4  * REGBYTES(sp)
    LOAD x8,  5  * REGBYTES(sp)
    LOAD x9,  6  * REGBYTES(sp)
    LOAD x10, 7  * REGBYTES(sp)
    LOAD x11, 8  * REGBYTES(sp)
    LOAD x12, 9  * REGBYTES(sp)
    LOAD x13, 10 * REGBYTES(sp)
    LOAD x14, 11 * REGBYTES(sp)
    LOAD x15, 12 * REGBYTES(sp)
#ifndef __riscv_32e
    LOAD x16, 13 * REGBYTES(sp)
    LOAD x17, 14 * REGBYTES(sp)
    LOAD x18, 15 * REGBYTES(sp)
    LOAD x19, 16 * REGBYTES(sp)
    LOAD x20, 17 * REGBYTES(sp)
    LOAD x21, 18 * REGBYTES(sp)
    LOAD x22, 19 * REGBYTES(sp)
    LOAD x23, 20 * REGBYTES(sp)
    LOAD x24, 21 * REGBYTES(sp)
    LOAD x25, 22 * REGBYTES(sp)
    LOAD x26, 23 * REGBYTES(sp)
    LOAD x27, 24 * REGBYTES(sp)
    LOAD x28, 25 * REGBYTES(sp)
    LOAD x29, 26 * REGBYTES(sp)
    LOAD x30, 27 * REGBYTES(sp)
    LOAD x31, 28 * REGBYTES(sp)
#endif

    addi sp, sp, portCONTEXT_SIZE


#if defined(__riscv_vector)
    /* Pop vector stack if needed */
    addi sp, sp, -(2 * REGBYTES)
    STORE t0, 0 * REGBYTES(sp)
    STORE t1, 1 * REGBYTES(sp)
_restore_vector_stack:
    csrr t0, CSR_MSTATUS
    li t1, MSTATUS_VS_DIRTY
    and t0,t0,t1
#if defined(__riscv_flen)
    bne t0, t1, _restore_fp_stack
#else
    bne t0, t1, _restore_done
#endif
    LOAD t0, 0 * REGBYTES(sp)
    LOAD t1, 1 * REGBYTES(sp)
    addi sp, sp, (2 * REGBYTES)

    /* pop vector registers and vtype/vl/vstart/vcsr */
    addi sp, sp, -(3 * REGBYTES)
    STORE t0,   0 * REGBYTES(sp)
    STORE t1,   1 * REGBYTES(sp)
    STORE t2,   2 * REGBYTES(sp)
    mv t2, sp
    /* temp regs are stored in t2 stack top */
    addi sp, sp, (3 * REGBYTES)
    vsetvli t0, x0, e8, m8, ta, ma
    vle8.v v0, (sp)
    add sp, sp, t0
    vle8.v v8, (sp)
    add sp, sp, t0
    vle8.v v16, (sp)
    add sp, sp, t0
    vle8.v v24, (sp)
    add sp, sp, t0

    LOAD t0,   2 * REGBYTES(sp)
    LOAD t1,   1 * REGBYTES(sp)
    vsetvl x0, t0, t1
    LOAD t0,   0 * REGBYTES(sp)
    csrw  CSR_VSTART, t0
    LOAD t0,   3 * REGBYTES(sp)
    csrw  CSR_VCSR, t0
    addi sp, sp, (4 * REGBYTES)

    LOAD t0,   0 * REGBYTES(t2)
    LOAD t1,   1 * REGBYTES(t2)
    LOAD t2,   2 * REGBYTES(t2)
#endif

#if defined(__riscv_flen)
    addi sp, sp, -(2 * REGBYTES)
    STORE t0, 0 * REGBYTES(sp)
    STORE t1, 1 * REGBYTES(sp)
_restore_fp_stack:
    csrr t0, CSR_MSTATUS
    li t1, MSTATUS_FS_DIRTY
    and t0,t0,t1
    bne t0, t1, _restore_done
    LOAD t0, 0 * REGBYTES(sp)
    LOAD t1, 1 * REGBYTES(sp)
    addi sp, sp, (2 * REGBYTES)

    /* Restore fp registers and fcsr and 3 reserved reg space */
    FPLOAD f0 , 0  * FPREGBYTES(sp)
    FPLOAD f1 , 1  * FPREGBYTES(sp)
    FPLOAD f2 , 2  * FPREGBYTES(sp)
    FPLOAD f3 , 3  * FPREGBYTES(sp)
    FPLOAD f4 , 4  * FPREGBYTES(sp)
    FPLOAD f5 , 5  * FPREGBYTES(sp)
    FPLOAD f6 , 6  * FPREGBYTES(sp)
    FPLOAD f7 , 7  * FPREGBYTES(sp)
    FPLOAD f8 , 8  * FPREGBYTES(sp)
    FPLOAD f9 , 9  * FPREGBYTES(sp)
    FPLOAD f10, 10 * FPREGBYTES(sp)
    FPLOAD f11, 11 * FPREGBYTES(sp)
    FPLOAD f12, 12 * FPREGBYTES(sp)
    FPLOAD f13, 13 * FPREGBYTES(sp)
    FPLOAD f14, 14 * FPREGBYTES(sp)
    FPLOAD f15, 15 * FPREGBYTES(sp)
    FPLOAD f16, 16 * FPREGBYTES(sp)
    FPLOAD f17, 17 * FPREGBYTES(sp)
    FPLOAD f18, 18 * FPREGBYTES(sp)
    FPLOAD f19, 19 * FPREGBYTES(sp)
    FPLOAD f20, 20 * FPREGBYTES(sp)
    FPLOAD f21, 21 * FPREGBYTES(sp)
    FPLOAD f22, 22 * FPREGBYTES(sp)
    FPLOAD f23, 23 * FPREGBYTES(sp)
    FPLOAD f24, 24 * FPREGBYTES(sp)
    FPLOAD f25, 25 * FPREGBYTES(sp)
    FPLOAD f26, 26 * FPREGBYTES(sp)
    FPLOAD f27, 27 * FPREGBYTES(sp)
    FPLOAD f28, 28 * FPREGBYTES(sp)
    FPLOAD f29, 29 * FPREGBYTES(sp)
    FPLOAD f30, 30 * FPREGBYTES(sp)
    FPLOAD f31, 31 * FPREGBYTES(sp)
    addi sp, sp, (32 * FPREGBYTES)

    addi sp, sp, -(1 * REGBYTES)
    STORE t0,   0 * REGBYTES(sp)
    LOAD  t0,   1 * REGBYTES(sp)
    csrw  CSR_FCSR, t0
    LOAD t0,   0 * REGBYTES(sp)
    addi sp, sp, (5 * REGBYTES)
#endif

#if defined(__riscv_flen) || defined(__riscv_vector)
    addi sp, sp, -(2 * REGBYTES)
    STORE t0, 0 * REGBYTES(sp)
    STORE t1, 1 * REGBYTES(sp)
_restore_done:
    LOAD t0, 0 * REGBYTES(sp)
    LOAD t1, 1 * REGBYTES(sp)
    addi sp, sp, (2 * REGBYTES)
#endif
    mret

    END
