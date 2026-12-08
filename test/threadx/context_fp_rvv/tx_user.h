/*
 * ThreadX user configuration for the Nuclei FP / vector context test.
 */
#ifndef TX_USER_H
#define TX_USER_H

#define TX_MAX_PRIORITIES               32

/* The test threads get 4 KB of static stack each, sized to hold the fixed
 * frame plus the FP (272 bytes) and vector (32 * vlenb + 32 bytes) save areas
 * twice: once for the initial frame and once as headroom for the first
 * context switch. */
#define TX_MINIMUM_STACK                512

#define TX_TIMER_TICKS_PER_SECOND       (100UL)

/* Run application timer expiration functions from the system timer interrupt
 * instead of a dedicated timer thread.  The test uses this to run the
 * register check in interrupt context (interrupt save / restore path). */
#define TX_TIMER_PROCESS_IN_ISR

#endif /* TX_USER_H */
