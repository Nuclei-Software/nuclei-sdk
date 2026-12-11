/* ThreadX execution profile kit demo.
 *
 * Runs three threads (one busy, one waking every tick, one reporter) and prints
 * one report block per second from the execution profile kit, so the numbers
 * can be checked against what the application is actually doing:
 *
 *   [execution profile] interval=1017 ms, ticks=100
 *     thread= 7392610 kcycles (+672319), isr=216805 kcycles (+20048)
 *     cpu: thread=26.4%, isr=0.7%, idle=72.3% (accounted 99.5%)
 *     worker1   7200410 kcycles  (+657343)   97% of thread time
 *     worker2     29656 kcycles    (+2811)    0% of thread time
 *     report      74731 kcycles    (+4305)    1% of thread time
 *     counters: w1=288096256 w2=1099
 *
 * What the fields mean
 * --------------------
 *   interval       wall clock time since the previous report, measured with the
 *                  system timer (mtime / SOC_TIMER_FREQ).  It is deliberately
 *                  NOT derived from the ThreadX tick, so a mismatch between
 *                  TX_TIMER_TICKS_PER_SECOND and the real tick rate shows up
 *                  here (a 100 tick sleep should read ~1000 ms).
 *   thread         time spent running threads, summed over cores.  The (+x) is
 *                  the delta of the last interval, the rest is cumulative since
 *                  the kernel started.
 *   isr            time spent in interrupt handlers, same conventions.
 *   cpu: thread%   thread delta / (wall clock x time source frequency).
 *                  On SMP this is summed over all cores, so 100% means "one
 *                  core busy", not "the system is fully loaded": with 2 cores a
 *                  value up to 200% is possible, and idle% can exceed 100% too
 *                  (e.g. idle=182% on a 2 core build).
 *   cpu: isr%      same, for interrupt time.
 *   cpu: idle%     same, for the idle loop (time when no thread was ready).
 *   accounted      (thread + isr + idle) / wall clock.  This is the self check:
 *                  it should be ~100% when the port accounts every cycle; a
 *                  lower value means some path (e.g. a switch that bypasses the
 *                  IRQ entry) is not covered.  Expect ~99.9% on hardware, and a
 *                  few percent less on QEMU, where mcycle does not advance at
 *                  the nominal clock rate.
 *   <thread> line  cumulative time of one thread, its delta, and its share of
 *                  the "thread" total (not of the wall clock).
 *   counters       plain application counters (worker1 loop iterations and
 *                  worker2 wake ups) used to cross check the time numbers.
 *
 * Time base and units, UP vs SMP
 * ------------------------------
 *   UP   uses __get_rv_cycle() (64-bit mcycle).  A single hart makes the per
 *        hart counter a valid time base, and the value is reported in
 *        "kcycles" (cycles / 1000).  The kit getters return a single value.
 *   SMP  uses __get_rv_time() (64-bit mtime).  Threads migrate between harts,
 *        so the per-hart cycle counter cannot be used: a thread could start on
 *        one core and stop on another, and mcycle is neither synchronized nor
 *        guaranteed to run on an idle hart.  mtime is the system wide counter,
 *        and the value is reported in "ticks" (SOC_TIMER_FREQ is 32768 Hz on
 *        evalsoc, i.e. ~30.5 us resolution).  The kit getters take an array
 *        indexed by core, and this demo sums it (see PROF_TIME_SLOTS), which is
 *        why percentages can go above 100% on SMP.
 *
 * Practical notes
 * ---------------
 *   - on QEMU (no icount) mcycle advances at a different rate than the wall
 *     clock, so absolute values are not comparable between UP and SMP, only the
 *     ratios inside one run are meaningful;
 *   - the reporter's own printf() is counted in its "report" line, so keep the
 *     report period long when measuring something tiny;
 *   - enable it with THREADX_EXECUTION_PROFILE=1 (the Makefile does that) and
 *     check OS/ThreadX/build.mk for the defines it adds.
 *
 * Reference results on hardware (DOWNLOAD=sram)
 * --------------------------------------------
 *   n300fd, RV32, 16 MHz, uniprocessor:
 *     interval=1027 ms, thread=16101 kcycles (97.9%), isr=17 kcycles (0.1%),
 *     idle=1.9%, accounted=99.9%.  worker1 runs ~9.0 cycles per loop iteration,
 *     a tick ISR costs ~170 cycles, and the reporter's printf costs ~515 kcycles
 *     (~32 ms) per block.  The FIRST interval reads accounted=93.5%: the time
 *     from reset to the first thread_enter() belongs to no thread.
 *
 *   nx600fd, RV64, 50 MHz, SMP=2:
 *     interval=1027 ms, thread=34090 ticks (101.2%), isr=0, idle=98.5%,
 *     accounted=199.7%.  On SMP the percentages are summed over both cores, so
 *     accounted ~200% means "both cores fully accounted", idle=98.5% means one
 *     core idling while worker1 owns the other, and thread slightly above 100%
 *     is normal (two cores, mtime deltas round up at the switch boundaries).
 *     isr stays at 0..1 tick because one ISR is far below the 30.5 us mtime
 *     resolution.  worker2 wakes 100 times per interval here (it runs on the
 *     idle core) against ~6 on the uniprocessor build.
 */

#include "tx_api.h"
#include <stdio.h>

#define DEMO_STACK_SIZE         4096
#define DEMO_BYTE_POOL_SIZE     20480

TX_THREAD       thread_worker1;
TX_THREAD       thread_worker2;
TX_THREAD       thread_report;
TX_BYTE_POOL    byte_pool_0;
UCHAR           memory_area[DEMO_BYTE_POOL_SIZE];

static volatile ULONG worker1_count;
static volatile ULONG worker2_count;

int main(void);

#if defined(SMP_CPU_CNT) && (SMP_CPU_CNT > 1)
extern void _tx_thread_smp_initialize_wait(void);

/* On an SMP build every hart enters here.  The default weak smp_main in
   startup_evalsoc.S runs main() on the boot hart only and parks the other harts
   in wfi, which leaves the SMP kernel waiting for the secondary cores forever. */
void smp_main(void)
{
    if (__get_local_hart_id() == BOOT_HARTID)
    {
        main();
    }
    else
    {
        _tx_thread_smp_initialize_wait();
    }
}
#endif

/* The uniprocessor kit returns a single value, the SMP kit returns one value per
   core (its getters take an array), so size the buffer accordingly and sum. */
#if defined(SMP_CPU_CNT) && (SMP_CPU_CNT > 1)
#define PROF_TIME_SLOTS     TX_THREAD_SMP_MAX_CORES
#define PROF_UNIT           "ticks"
#define PROF_SCALE          1u
#else
#define PROF_TIME_SLOTS     1
#define PROF_UNIT           "kcycles"
#define PROF_SCALE          1000u
#endif

static EXECUTION_TIME prof_total[PROF_TIME_SLOTS];
static EXECUTION_TIME prof_isr[PROF_TIME_SLOTS];
static EXECUTION_TIME prof_idle[PROF_TIME_SLOTS];

static EXECUTION_TIME prof_sum(EXECUTION_TIME *values)
{
    EXECUTION_TIME  sum = 0;
    unsigned int    i;

    for (i = 0; i < PROF_TIME_SLOTS; i++)
    {
        sum += values[i];
    }
    return sum;
}

/* Busy thread: mostly running, but yields now and then so the lower priority
   threads and the report thread get a chance to run. */
static void worker1_entry(ULONG thread_input)
{
    TX_PARAMETER_NOT_USED(thread_input);
    for (;;)
    {
        worker1_count++;
        if ((worker1_count & 0x3FFFFu) == 0u)
        {
            tx_thread_sleep(1);
        }
    }
}

/* Sleeping thread: wakes once per tick. */
static void worker2_entry(ULONG thread_input)
{
    TX_PARAMETER_NOT_USED(thread_input);
    for (;;)
    {
        worker2_count++;
        tx_thread_sleep(1);
    }
}

static void print_thread_time(const char *name, TX_THREAD *thread_ptr,
                             EXECUTION_TIME total, EXECUTION_TIME delta)
{
    EXECUTION_TIME  value = 0;

    if (_tx_execution_thread_time_get(thread_ptr, &value) != TX_SUCCESS)
    {
        printf("  %-8s n/a\r\n", name);
        return;
    }
    printf("  %-8s %8lu %-8s (+%lu)  %3lu%% of thread time\r\n", name,
           (unsigned long) (value / PROF_SCALE), PROF_UNIT,
           (unsigned long) (delta / PROF_SCALE),
           (unsigned long) (total ? (value * 100u) / total : 0u));
}

/* Per mille helper: numerator / denominator, guarded against a zero divisor. */
static unsigned long per_mille(unsigned long long num, unsigned long long den)
{
    if (den == 0ull)
    {
        return 0;
    }
    return (unsigned long) ((num * 1000ull) / den);
}

static void report_entry(ULONG thread_input)
{
    EXECUTION_TIME      total;
    EXECUTION_TIME      isr;
    EXECUTION_TIME      idle;
    EXECUTION_TIME      t1, t2, t3;
    EXECUTION_TIME      last_total = 0, last_isr = 0, last_idle = 0;
    EXECUTION_TIME      last_t1 = 0, last_t2 = 0, last_t3 = 0;
    unsigned long long  now, last_now = 0;
    unsigned long long  d_total, d_isr, d_idle, d_now;
    unsigned long       ms, util, isr_pm, idle_pm, accounted_pm;
    unsigned long long  cycles_per_second;
    unsigned int        i;

    TX_PARAMETER_NOT_USED(thread_input);

    /* Utilisation is measured against the profile time base, not against the
       CPU clock: the UP build counts mcycle, the SMP build counts mtime. */
#if defined(SMP_CPU_CNT) && (SMP_CPU_CNT > 1)
    cycles_per_second = (unsigned long long) SOC_TIMER_FREQ;
#else
    cycles_per_second = (unsigned long long) SystemCoreClock;
#endif

    for (;;)
    {
        tx_thread_sleep(TX_TIMER_TICKS_PER_SECOND);

        for (i = 0; i < PROF_TIME_SLOTS; i++)
        {
            prof_total[i] = 0;
            prof_isr[i] = 0;
            prof_idle[i] = 0;
        }
        _tx_execution_thread_total_time_get(prof_total);
        _tx_execution_isr_time_get(prof_isr);
        _tx_execution_idle_time_get(prof_idle);
        total = prof_sum(prof_total);
        isr = prof_sum(prof_isr);
        idle = prof_sum(prof_idle);

        _tx_execution_thread_time_get(&thread_worker1, &t1);
        _tx_execution_thread_time_get(&thread_worker2, &t2);
        _tx_execution_thread_time_get(&thread_report,  &t3);
        now = (unsigned long long) __get_rv_time();

        d_total = (unsigned long long) (total - last_total);
        d_isr   = (unsigned long long) (isr - last_isr);
        d_idle  = (unsigned long long) (idle - last_idle);
        d_now   = now - last_now;

        /* Wall clock interval from the system timer, independent of the tick. */
        ms = (unsigned long) ((d_now * 1000ull) / SOC_TIMER_FREQ);

        /* Utilisation of all cores together: thread cycles / (wall x clock). */
        util    = per_mille(d_total,  d_now * cycles_per_second / SOC_TIMER_FREQ);
        isr_pm  = per_mille(d_isr,    d_now * cycles_per_second / SOC_TIMER_FREQ);
        idle_pm = per_mille(d_idle,   d_now * cycles_per_second / SOC_TIMER_FREQ);
        accounted_pm = per_mille(d_total + d_isr + d_idle,
                                 d_now * cycles_per_second / SOC_TIMER_FREQ);

        printf("\r\n[execution profile] interval=%lu ms, ticks=%lu\r\n",
               ms, (unsigned long) TX_TIMER_TICKS_PER_SECOND);
        printf("  thread=%8lu %s (+%lu), isr=%lu %s (+%lu)\r\n",
               (unsigned long) (total / PROF_SCALE), PROF_UNIT,
               (unsigned long) (d_total / PROF_SCALE),
               (unsigned long) (isr / PROF_SCALE), PROF_UNIT,
               (unsigned long) (d_isr / PROF_SCALE));
        printf("  cpu: thread=%lu.%lu%%, isr=%lu.%lu%%, idle=%lu.%lu%% (accounted %lu.%lu%%)\r\n",
               util / 10ul, util % 10ul,
               isr_pm / 10ul, isr_pm % 10ul,
               idle_pm / 10ul, idle_pm % 10ul,
               accounted_pm / 10ul, accounted_pm % 10ul);
        print_thread_time("worker1", &thread_worker1, total, (EXECUTION_TIME) (t1 - last_t1));
        print_thread_time("worker2", &thread_worker2, total, (EXECUTION_TIME) (t2 - last_t2));
        print_thread_time("report",  &thread_report,  total, (EXECUTION_TIME) (t3 - last_t3));
        printf("  counters: w1=%lu w2=%lu\r\n", worker1_count, worker2_count);

        last_total = total;
        last_isr   = isr;
        last_idle  = idle;
        last_t1 = t1; last_t2 = t2; last_t3 = t3;
        last_now = now;
    }
}

void tx_application_define(void *first_unused_memory)
{
    CHAR *pointer = TX_NULL;

    TX_PARAMETER_NOT_USED(first_unused_memory);

    tx_byte_pool_create(&byte_pool_0, "byte pool 0", memory_area, DEMO_BYTE_POOL_SIZE);

    tx_byte_allocate(&byte_pool_0, (VOID **) &pointer, DEMO_STACK_SIZE, TX_NO_WAIT);
    tx_thread_create(&thread_worker1, "worker1", worker1_entry, 0, pointer, DEMO_STACK_SIZE,
                     10, 10, TX_NO_TIME_SLICE, TX_AUTO_START);

    tx_byte_allocate(&byte_pool_0, (VOID **) &pointer, DEMO_STACK_SIZE, TX_NO_WAIT);
    tx_thread_create(&thread_worker2, "worker2", worker2_entry, 0, pointer, DEMO_STACK_SIZE,
                     20, 20, TX_NO_TIME_SLICE, TX_AUTO_START);

    tx_byte_allocate(&byte_pool_0, (VOID **) &pointer, DEMO_STACK_SIZE, TX_NO_WAIT);
    tx_thread_create(&thread_report, "report", report_entry, 0, pointer, DEMO_STACK_SIZE,
                     1, 1, TX_NO_TIME_SLICE, TX_AUTO_START);
}

int main(void)
{
    CSR_MCFGINFO_Type mcfg_info;

#if defined(CPU_SERIES) && CPU_SERIES == 100
    mcfg_info.b.clic = 1;
#else
    mcfg_info.d = __RV_CSR_READ(CSR_MCFG_INFO);
#endif

    if (0 == mcfg_info.b.clic)
    {
        printf("ECLIC is not present, will not run this example!\r\n");
        return 0;
    }

    printf("ThreadX execution profile demo (unit: %s), 1 report per second\r\n", PROF_UNIT);
    printf("core clock: %lu Hz, system timer: %lu Hz, tick: %lu Hz\r\n",
           (unsigned long) SystemCoreClock, (unsigned long) SOC_TIMER_FREQ,
           (unsigned long) TX_TIMER_TICKS_PER_SECOND);
    tx_kernel_enter();
    return 0;
}
