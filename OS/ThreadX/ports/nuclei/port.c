#include "tx_api.h"
#include "tx_timer.h"
#include "tx_thread.h"
#include "tx_initialize.h"

#include "nuclei_sdk_soc.h"

#ifdef TX_REGRESSION_TEST
/* External reference for regression test ISR dispatch. */
extern void test_interrupt_dispatch(void);
#endif

// SOC_TIMER_FREQ should be provided in <Device>.h of NMSIS. eg. evalsoc.h
// TX_TIMER_TICKS_PER_SECOND defined in tx_user.h which can overwrite the default one in tx_api.h if TX_INCLUDE_USER_DEFINE_FILE defined
#define SYSTICK_TICK_CONST          (SOC_TIMER_FREQ / TX_TIMER_TICKS_PER_SECOND)
#define KERNEL_INTERRUPT_PRIORITY   0

// MUST define SysTick_Handler as eclic_mtip_handler, which is registered in vector table
#define SysTick_Handler     eclic_mtip_handler

/* This is the timer interrupt service routine. */
void SysTick_Handler(void)
{
    // Reload timer
    SysTick_Reload(SYSTICK_TICK_CONST);

    /* Increment system clock. */
    _tx_timer_system_clock++;

#ifdef TX_REGRESSION_TEST
    /* Call regression test interrupt dispatch for ISR testing. */
    test_interrupt_dispatch();
#endif

    /* Test for time-slice expiration. */
    if (_tx_timer_time_slice) {
        /* Decrement the time_slice.  */
        _tx_timer_time_slice--;
        /* Check for expiration.  */
        if (_tx_timer_time_slice == 0) {
           /* Set the time-slice expired flag.  */
           _tx_timer_expired_time_slice =  TX_TRUE;
        }
    }

    /* Test for timer expiration.  */
    if (*_tx_timer_current_ptr) {
        /* Set expiration flag.  */
        _tx_timer_expired =  TX_TRUE;
    } else {
        /* No timer expired, increment the timer pointer.  */
        _tx_timer_current_ptr++;
        /* Check for wrap-around.  */
        if (_tx_timer_current_ptr == _tx_timer_list_end) {
            /* Wrap to beginning of list.  */
            _tx_timer_current_ptr =  _tx_timer_list_start;
        }
    }

    /* See if anything has expired.  */
    if ((_tx_timer_expired_time_slice) || (_tx_timer_expired)) {
        /* Did a timer expire?  */
        if (_tx_timer_expired) {
            /* Process timer expiration.  */
            _tx_timer_expiration_process();
        }
        /* Did time slice expire?  */
        if (_tx_timer_expired_time_slice) {
            /* Time slice interrupted thread.  */
            _tx_thread_time_slice();
        }
    }
}

// Task Switch code called in eclic_msip_handler
void PortThreadSwitch(void)
{
    /* Honor ThreadX preemption disable state.  If scheduling is disabled,
       acknowledge this SWI and return without performing a context switch.
       ThreadX will request scheduling again when preemption is re-enabled. */
    if (_tx_thread_preempt_disable != 0) {
        SysTimer_ClearSWIRQ();
        __RWMB();
        return;
    }

#if defined(TX_ENABLE_EXECUTION_CHANGE_NOTIFY) || defined(TX_EXECUTION_PROFILE_ENABLE)
    _tx_execution_thread_exit();
#endif

    /* Acknowledge the interrupt that brought us here before scheduling.
       Any SWI raised after this point represents a new scheduling request
       and must remain pending for the restored thread. */
    SysTimer_ClearSWIRQ();
    __RWMB();

    /* Preserve the remaining time-slice, then mark this core as not running any
       thread, like the SMP port and the reference ports do: while idle
       _tx_thread_current_ptr is TX_NULL (the execution profile kit distinguishes
       idle from a running thread by exactly this pointer). */
    if (_tx_timer_time_slice && _tx_thread_current_ptr) {
        _tx_thread_current_ptr -> tx_thread_time_slice = _tx_timer_time_slice;
        _tx_timer_time_slice =  0;
    }
    _tx_thread_current_ptr =  TX_NULL;
    __RWMB();

    /*
     * Magic idle task emulation for threadx
     * ThreadX don't have idle task, so _tx_thread_execute_ptr could be NULL
     * If it is NULL, it means it should goto idle state, and wait for interrupt.
     * Note: context.S has already switched to the interrupt stack before calling
     * PortThreadSwitch, so __enable_irq() nesting uses the interrupt stack here.
     */
    if (!_tx_thread_execute_ptr) {
        /* increase the timer interrupt to higher priority to enable interrupt nesting */
        ECLIC_SetLevelIRQ(SysTimer_IRQn, KERNEL_INTERRUPT_PRIORITY + 1);
        /* mcause and msubm must be saved and restore if interrupt nested */
        rv_csr_t mcause = __RV_CSR_READ(CSR_MCAUSE);
        rv_csr_t msubm = __RV_CSR_READ(CSR_MSUBM);
        __enable_irq();
        __RWMB();
        /* If no ready task just go to idle and wait for interrupt */
        while (!_tx_thread_execute_ptr) {
            __WFI();
        }
        /* disable interrupt to avoid interrupt nesting since new task handle found */
        __disable_irq();
        /* restore mcause and msubm which is necessary since interrupt nested manually by us */
        __RV_CSR_WRITE(CSR_MSUBM, msubm);
        __RV_CSR_WRITE(CSR_MCAUSE, mcause);
        /* restore timer interrupt to origin kernel interrupt priority */
        ECLIC_SetLevelIRQ(SysTimer_IRQn, KERNEL_INTERRUPT_PRIORITY);
        __RWMB();
    }
    _tx_thread_current_ptr = _tx_thread_execute_ptr;
    /* Increment the run count for this thread.  */
    _tx_thread_current_ptr -> tx_thread_run_count++;
    /* Load the selected thread's current time-slice for SysTick accounting. */
    _tx_timer_time_slice =  _tx_thread_current_ptr -> tx_thread_time_slice;
    __RWMB();
}

void SetupSysTickInterrupt(void)
{
    uint64_t ticks = SYSTICK_TICK_CONST;

    /* Make SWI and SysTick the lowest priority interrupts. */
    /* Stop and clear the SysTimer. SysTimer as Non-Vector Interrupt */
    SysTick_Config(ticks);
    ECLIC_DisableIRQ(SysTimer_IRQn);
    ECLIC_SetLevelIRQ(SysTimer_IRQn, KERNEL_INTERRUPT_PRIORITY);
    ECLIC_SetShvIRQ(SysTimer_IRQn, ECLIC_NON_VECTOR_INTERRUPT);
    ECLIC_EnableIRQ(SysTimer_IRQn);

    /* Set SWI interrupt level to lowest level/priority, SysTimerSW as Vector Interrupt */
    ECLIC_SetShvIRQ(SysTimerSW_IRQn, ECLIC_VECTOR_INTERRUPT);
    ECLIC_SetLevelIRQ(SysTimerSW_IRQn, KERNEL_INTERRUPT_PRIORITY);
    ECLIC_EnableIRQ(SysTimerSW_IRQn);
}

// TODO
// No need to do it here, in void tx_application_define(void *first_unused_memory) function
// You don't need to use this first_unused_memory since it is not available in our port
// You should allocate an memory by your self such as memory_area array in threadx demo

//static uint64_t s_threadx_heap[TX_HEAP_SIZE/sizeof(uint64_t)];

VOID _tx_initialize_low_level(VOID)
{
//    _tx_initialize_unused_memory = s_threadx_heap;
    _tx_initialize_unused_memory = NULL;
    SetupSysTickInterrupt();
    _tx_thread_interrupt_control(0);

    // Enable interrupt and task sp swap
#if defined(ECLIC_HW_CTX_AUTO) && defined(CFG_HAS_ECLICV2)
    __RV_CSR_SET(CSR_MECLIC_CTL, MECLIC_CTL_TSP_EN);
#endif
}

UINT _tx_thread_interrupt_control(UINT new_posture)
{
    ULONG temp;

    if (new_posture == TX_INT_DISABLE) {
        // clear interrupt
        temp = __RV_CSR_READ_CLEAR(CSR_MSTATUS, MSTATUS_MIE) & MSTATUS_MIE;
    } else {
        temp = __RV_CSR_READ_SET(CSR_MSTATUS, MSTATUS_MIE) & MSTATUS_MIE;
    }
    __RWMB();
    return (UINT)temp;
}

// _tx_thread_schedule function implemented in context.S
// _tx_thread_system_return implemented in tx_port.h

/* Check if a reschedule is needed when returning from an IRQ handler.
 * This is called from irq_entry to reduce scheduling latency: if an
 * IRQ made a higher-priority thread ready, request the scheduler SWI
 * immediately instead of waiting for the next SysTick.
 */
void _tx_thread_irq_exit_schedule_check(void)
{
    /* Only schedule when fully out of ISR context. */
    if (_tx_thread_system_state != ((ULONG)0)) {
        return;
    }

    /* No scheduling needed if current thread already matches execute target. */
    if (_tx_thread_current_ptr == _tx_thread_execute_ptr) {
        return;
    }

    /* Honor ThreadX preemption disable state. */
    if (_tx_thread_preempt_disable != ((UINT)0)) {
        return;
    }

    SysTimer_SetSWIRQ();
    __RWMB();
}

VOID _tx_thread_exit(VOID)
{
    while (1) {
        __WFI();
    }
}

VOID _tx_thread_stack_build(TX_THREAD *thread_ptr, VOID (*function_ptr)(VOID))
{

    struct thread_stack_frame *frame;
    uint8_t *stk;
    int i;

    stk  = thread_ptr -> tx_thread_stack_end;
    /* https://github.com/riscv-non-isa/riscv-elf-psabi-doc/blob/master/riscv-cc.adoc */
    /* 32-bit boundary for ilp32e, and 128-bit boundary for others */
#ifndef __riscv_32e
    stk  = (uint8_t *)(((unsigned long)stk) & (~(unsigned long)(16 - 1)));
#else
    stk  = (uint8_t *)(((unsigned long)stk) & (~(unsigned long)(4 - 1)));
#endif
    stk -= sizeof(struct thread_stack_frame);

    frame = (struct thread_stack_frame*)stk;

    for (i = 0; i < sizeof(struct thread_stack_frame) / sizeof(unsigned long); i++) {
        ((unsigned long*)frame)[i] = 0xdeadbeef;
    }

    frame->epc     = (unsigned long)function_ptr;
    frame->ra     = (unsigned long)_tx_thread_exit;
    frame->mstatus = THREAD_INITIAL_MSTATUS;

    thread_ptr -> tx_thread_stack_ptr = stk;
}
