#include "riscv_encoding.h"
#include "cpufeature.h"
/* Include socfeature.h to get SoC feature macros, such as CFG_SOC_LOCAL_HARTID_MASK
 * which is used to get the local hart id inside current cluster */
#include "socfeature.h"

DISABLE_MIE MACRO
  csrci CSR_MSTATUS, MSTATUS_MIE
  ENDM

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

/* Update ThreadX SMP per-core ISR nesting state.
 * This macro must be called after SAVE_CONTEXT because it clobbers t0-t2.
 */
UPDATE_THREADX_SYSTEM_STATE MACRO delta
    la t0, _tx_thread_system_state
    csrr t1, CSR_MHARTID
    andi t1, t1, CFG_SOC_LOCAL_HARTID_MASK
    /* _tx_thread_system_state[] is an array of 32-bit ULONG.  */
    slli t1, t1, 2
    add t0, t0, t1
    lw t2, 0(t0)
    addi t2, t2, delta
    sw t2, 0(t0)
  ENDM

SAVE_CONTEXT MACRO
#if defined(ECLIC_HW_CTX_AUTO) && defined(CFG_HAS_ECLICV2)
#else
    csrrw sp, CSR_MSCRATCHCSWL, sp
    /* Allocate stack space for context saving */
#ifndef __riscv_32e
    addi sp, sp, -20*REGBYTES
#else
    addi sp, sp, -14*REGBYTES
#endif /* __riscv_32e */

    STORE x1, 0*REGBYTES(sp)
    STORE x4, 1*REGBYTES(sp)
    STORE x5, 2*REGBYTES(sp)
    STORE x6, 3*REGBYTES(sp)
    STORE x7, 4*REGBYTES(sp)
    STORE x10, 5*REGBYTES(sp)
    STORE x11, 6*REGBYTES(sp)
    STORE x12, 7*REGBYTES(sp)
    STORE x13, 8*REGBYTES(sp)
    STORE x14, 9*REGBYTES(sp)
    STORE x15, 10*REGBYTES(sp)
#ifndef __riscv_32e
    STORE x16, 14*REGBYTES(sp)
    STORE x17, 15*REGBYTES(sp)
    STORE x28, 16*REGBYTES(sp)
    STORE x29, 17*REGBYTES(sp)
    STORE x30, 18*REGBYTES(sp)
    STORE x31, 19*REGBYTES(sp)
#endif /* __riscv_32e */
#endif
  ENDM

RESTORE_CONTEXT MACRO
#if defined(ECLIC_HW_CTX_AUTO) && defined(CFG_HAS_ECLICV2)
#else
    LOAD x1, 0*REGBYTES(sp)
    LOAD x4, 1*REGBYTES(sp)
    LOAD x5, 2*REGBYTES(sp)
    LOAD x6, 3*REGBYTES(sp)
    LOAD x7, 4*REGBYTES(sp)
    LOAD x10, 5*REGBYTES(sp)
    LOAD x11, 6*REGBYTES(sp)
    LOAD x12, 7*REGBYTES(sp)
    LOAD x13, 8*REGBYTES(sp)
    LOAD x14, 9*REGBYTES(sp)
    LOAD x15, 10*REGBYTES(sp)
#ifndef __riscv_32e
    LOAD x16, 14*REGBYTES(sp)
    LOAD x17, 15*REGBYTES(sp)
    LOAD x28, 16*REGBYTES(sp)
    LOAD x29, 17*REGBYTES(sp)
    LOAD x30, 18*REGBYTES(sp)
    LOAD x31, 19*REGBYTES(sp)

    /* De-allocate the stack space */
    addi sp, sp, 20*REGBYTES
#else
    /* De-allocate the stack space */
    addi sp, sp, 14*REGBYTES
#endif /* __riscv_32e */
    csrrw sp, CSR_MSCRATCHCSWL, sp
#endif
  ENDM

SAVE_CSR_CONTEXT MACRO
#if defined(ECLIC_HW_CTX_AUTO) && defined(CFG_HAS_ECLICV2)
#else
    /* Store CSR mcause to stack using pushmcause */
    csrrwi  x0, CSR_PUSHMCAUSE, 11
    /* Store CSR mepc to stack using pushmepc */
    csrrwi  x0, CSR_PUSHMEPC, 12
    /* Store CSR msub to stack using pushmsub */
    csrrwi  x0, CSR_PUSHMSUBM, 13
#endif
  ENDM

RESTORE_CSR_CONTEXT MACRO
#if defined(ECLIC_HW_CTX_AUTO) && defined(CFG_HAS_ECLICV2)
#else
    LOAD x5,  13*REGBYTES(sp)
    csrw CSR_MSUBM, x5
    LOAD x5,  12*REGBYTES(sp)
    csrw CSR_MEPC, x5
    LOAD x5,  11*REGBYTES(sp)
    csrw CSR_MCAUSE, x5
#endif
  ENDM

    PUBLIC exc_entry, irq_entry, default_intexc_handler
    PUBLIC Undef_Handler
    EXTERN core_exception_handler
    EXTERN _tx_thread_irq_exit_schedule_check
    EXTERN _tx_thread_system_state
    SECTION `.text`:CODE:NOROOT(2)
    CODE

/**
 * \brief  Exception/NMI Entry
 * \details
 * This function provide common entry functions for exception/nmi.
 * \remarks
 * This function provide a default exception/nmi entry.
 * ABI defined caller save register and some CSR registers
 * to be saved before enter interrupt handler and be restored before return.
 */
/* In CLIC mode, the exeception entry must be 64bytes aligned */
    ALIGN 6
exc_entry:
    /* Save the caller saving registers (context) */
    SAVE_CONTEXT
    /* Save the necessary CSR registers */
    SAVE_CSR_CONTEXT

    /*
     * Set the exception handler function arguments
     * argument 1: mcause value
     * argument 2: current stack point(SP) value
     */
    csrr a0, mcause
    mv a1, sp
    /*
     * TODO: Call the exception handler function
     * By default, the function template is provided in
     * system_Device.c, you can adjust it as you want
     */
    call core_exception_handler

    /* Restore the necessary CSR registers */
    RESTORE_CSR_CONTEXT
    /* Restore the caller saving registers (context) */
    RESTORE_CONTEXT

    /* Return to regular code */
#if defined(ECLIC_HW_CTX_AUTO) && defined(CFG_HAS_ECLICV2)
    csrrwi x0, CSR_POPXRET, 0
#else
    mret
#endif

/**
 * \brief  Non-Vector Interrupt Entry
 * \details
 * This function provide common entry functions for handling
 * non-vector interrupts
 * \remarks
 * This function provide a default non-vector interrupt entry.
 * ABI defined caller save register and some CSR registers need
 * to be saved before enter interrupt handler and be restored before return.
 */
/* In CLIC mode, the interrupt entry must be 4bytes aligned */
    ALIGN 2
/* This label will be set to MTVT2 register */
irq_entry:
    /* Save the caller saving registers (context) */
    SAVE_CONTEXT
    /* Save the necessary CSR registers */
    SAVE_CSR_CONTEXT

    /* Mark this core as being in a normal IRQ handler.
     * eclic_msip_handler is the scheduler SWI path and is handled separately.
     */
    UPDATE_THREADX_SYSTEM_STATE 1
    EXEC_PROFILE_CALL _tx_execution_isr_enter

    /* This special CSR read/write operation, which is actually
     * claim the CLIC to find its pending highest ID, if the ID
     * is not 0, then automatically enable the mstatus.MIE, and
     * jump to its vector-entry-label, and update the link register
     */
    csrrw ra, CSR_JALMNXTI, ra

    /* Critical section with interrupts disabled */
    DISABLE_MIE

    /* All nested IRQ work claimed by JALMNXTI is done; leave ThreadX ISR context
     * before restoring the interrupted context.
     */
    EXEC_PROFILE_CALL _tx_execution_isr_exit
    UPDATE_THREADX_SYSTEM_STATE -1

    /* If ThreadX is about to return to normal thread context and the
     * scheduler already selected a different execute thread for this core,
     * request the scheduler SWI now.
     */
    call _tx_thread_irq_exit_schedule_check

    /* Restore the necessary CSR registers */
    RESTORE_CSR_CONTEXT
    /* Restore the caller saving registers (context) */
    RESTORE_CONTEXT

    /* Return to regular code */
#if defined(ECLIC_HW_CTX_AUTO) && defined(CFG_HAS_ECLICV2)
    csrrwi x0, CSR_POPXRET, 0
#else
    mret
#endif

/* Default Handler for Exceptions / Interrupts */
Undef_Handler:
default_intexc_handler:
    j Undef_Handler

    END
