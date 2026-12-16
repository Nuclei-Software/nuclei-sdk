.. _changelog:

Changelog
=========

V1.0.0-dev
----------

This is release version of ``1.0.0`` of Nuclei SDK, which is still under development.

* SoC

  - Add new SoC feature header file ``socfeature.h`` to each SoC (``evalsoc``, ``gd32vf103``, ``gd32vw55x``), companion of ``cpufeature.h``, and include it in the SoC ``<Device>.h`` before ``nmsis_core.h`` (see the :ref:`design_soc_evalsoc_socfeature` section).
  - Add ``CFG_SOC_CLUSTERID_OFS`` macro in ``socfeature.h`` to describe the mhartid CSR layout (lower ``CFG_SOC_CLUSTERID_OFS`` bits = local hart id, upper bits = cluster id), default value is 8 which is compatible with the previous ``mhartid bit[7:0]`` layout, and it can be overridden via ``-DCFG_SOC_CLUSTERID_OFS=<value>``.
  - Replace the hardcoded ``mhartid bit 0-7`` based local hart id extraction in ``system_evalsoc.c``, GCC/IAR startup files and ``evalsoc.h`` to use the ``CFG_SOC_CLUSTERID_OFS`` derived macros.
  - Clarify the ``BOOT_HARTID``/``HARTID_OFS`` semantics in ``evalsoc.h``/``build.mk``: ``BOOT_HARTID`` is the local hart id of the boot hart (compared against ``__get_local_hart_id()``), ``HARTID_OFS`` sets the hart index offset used only for per-hart resource addressing.
  - Increase ``SYSTEM_CORE_INTNUM`` from 16 to 19 in ``system_evalsoc.c`` to support nuclei custom core interrupts (InterCore/L2Cache/BusError).
  - Add nuclei custom core interrupt definitions in ``evalsoc.h``: ``InterCore_IRQn`` (16, CIDU Inter-processor interrupt), ``L2Cache_IRQn`` (17, L2 Cache Bus/ECC Error interrupt), ``BusError_IRQn`` (18, Core Bus error interrupt).
  - Reuse EvalSoC PLIC presence for MMU/TLB detection and extend ``ECC_EN`` to configure TLB ECC enable, checking, and exceptions.
  - Enable L2 ECC, ECC checking, and ECC exceptions during EvalSoC L2 initialization when ``ECC_EN=1``.
  - Fix EvalSoC UART output in ``CODESIZE=1`` SMP configurations by initializing shared CPU-region, clock, and UART state only on the boot hart.
  - Warn when ``CFG_IREGION_BASE_ADDR`` is defined as ``0`` and document the required compiler option.
  - Fix EvalSoC UART stop-bit and FIFO watermark configuration to update the intended control-register fields.
  - Reorder ``_premain_init()`` cache initialization in ``system_evalsoc.c``: L2 Cache and SMP/IOCP EN are now initialized before L1 I/D Cache to ensure correct SMP coherency setup sequence.
  - Synchronize the harts before they run from ``.text`` in ``__sync_harts()``, using one CLINT MSIP bit per hart driven by the boot hart. A non boot hart skips ``__init_common``, so it must not run from ``.text`` before the boot hart copied ``.text``/``.data`` and zeroed ``.bss``. The function lives in ``.init``, executed in place from ROM, so it is safe before the copy. Once the copies are done the boot hart sets the MSIP bit of every peer and carries on, and each peer spins on its own bit and clears it. The boot hart never waits for a peer, so a slow peer does not delay it and no timeout is needed, a late peer still finds its bit set, and ``SMP_CPU_CNT`` larger than the real hart count leaves an unconsumed bit instead of hanging the boot hart. This works in the flash/flashxip download modes and under ``qemu -icount``, which time slices the harts by instruction count. The per hart MSIP is addressed with the hart index instead of the local hart id. Note that the CLINT MSIP model in Nuclei qemu 2025.10 is broken, a MSIP write by one hart is not reliably seen by another hart polling it, so the SMP examples hang there with the peers stuck in ``__sync_harts()``; they boot fine on Nuclei qemu 2026.10 and later. See :ref:`design_soc_evalsoc_startup_smp`.
  - Pin ``_start`` to the reset vector with a dedicated ``.text.init.startup`` section: the whole ``startup_evalsoc.S`` is assembled into that section and the five evalsoc GCC linker scripts place it with ``KEEP`` ahead of ``*(.text.init)``, so the reset entry no longer depends on the object order on the link command line. Previously any other object landing in ``.text.init`` could sort ahead of the startup, which is what broke ``application/baremetal/benchmark/dhrystone`` in ``DOWNLOAD=flash`` mode: it builds with ``-flto``, so the 2 byte ``__sync_harts()`` of ``system_evalsoc.c`` (an empty ``ret`` when ``SMP_CPU_CNT`` is not set) was placed at the ROM base and the core jumped to ``0`` on reset. IAR is unaffected, it places the startup with ``.cstartup``/``.mintvec``. See :ref:`design_soc_evalsoc_startup`.
  - Configure prefetch levels before enabling EvalSoC prefetch in ``system_evalsoc.c``.
  - Add Smrnmi/Smdbltrp (resumable NMI and M-mode double trap) support to ``evalsoc``, gated by the new ``XLCFG_DBLTRP``/``CFG_HAS_ISA_DBLTRP``/``__DBLTRP_PRESENT`` macros: ``RNMI_Init()`` clears ``mmisc_ctl.NMI_CAUSE_FFF`` so ``CSR_MNVEC`` becomes writable, enables ``mmisc_ctl.RNMI_DBTR_EN``, installs a per-hart RNMI stack into ``CSR_MNSCRATCH`` and the ``rnmi_entry`` handler into ``CSR_MNVEC``, then clears ``mstatus.MDT`` and sets ``mnstatus.NMIE``; ``menvcfg.DTE`` is enabled for Ssdbltrp when the running CPU reports it.
  - Add the ``rnmi_entry`` (GCC and IAR) RNMI/double trap entry in ``intexc_evalsoc.S``. The GPR context is always saved in software, because the ECLIC hardware auto context save (``ECLIC_HWCTX=1``) only applies to the mtvec path and an RNMI is taken through ``CSR_MNVEC``.
  - Add ``DoubleTrap_EXCn`` (16) to the ``EXCn`` enum in ``evalsoc.h``.
  - Update correct gd32vw55x SVD file.
  - Fix SMP non-boot harts terminating the simulation when returning from ``smp_main()``:
    ``_postmain_fini()`` in ``system_evalsoc.c`` now parks non-boot harts in ``WFI`` so only
    the boot hart calls ``simulation_exit()``. Previously every hart called it, so on QEMU
    MTTCG a non-boot hart could exit the simulation before the boot hart printed its output
    (seen as empty/garbled output and a timeout in ``application/baremetal/demo_cidu`` when
    ``-icount`` is not passed).

* NMSIS

  - Add ``IINFO_EnableCCShort()`` and ``IINFO_DisableCCShort()`` APIs in ``core_feature_iinfo.h`` to enable or disable cluster cache short access.
  - Parameterize the mhartid/shartid cluster id bit offset in ``core_feature_base.h`` with ``CFG_SOC_CLUSTERID_OFS`` (default 8): ``__get_cluster_id()/__get_cluster_id_s()`` returns ``mhartid >> CFG_SOC_CLUSTERID_OFS``, ``__get_hart_index()/__get_hart_index_s()`` returns ``(mhartid & CFG_SOC_LOCAL_HARTID_MASK) - __HARTID_OFFSET``, ``__get_hart_id()/__get_hart_id_s()`` still returns the full mhartid/shartid, and add new ``__get_local_hart_id()/__get_local_hart_id_s()`` API returning the local hart id inside the cluster (the value ``BOOT_HARTID`` compares against).
  - Clarify the hart related concept (full hart id / cluster id / local hart id / hart index) in the header comments, and document that the CIDU/SMPCC ``core_id``/``client_id``, the PLIC context ID mapping and the ``SysTimer_GetHartID()``/``PLIC_GetHartID()`` macros are all based on the **hart index**, not the full mhartid.
  - Fix ``ECC_ERR_MSK_Type`` reserved field width in ``core_feature_smpcc.h``: change ``_reserved:29`` to ``_reserved:30`` so the bitfields cover all 32 bits and bit 31 is not left as an undefined padding hole.
  - Fix cluster cache flush and flush/invalidate APIs to write ``CC_xCMD`` commands directly without clearing IRQ status, and document that ``CMD`` and IRQ status-clear fields must not both be nonzero.
  - Add nuclei custom core interrupt number definitions in ``riscv_encoding.h``: ``IRQ_CCICI`` (16, CIDU Inter-processor interrupt), ``IRQ_CCERR`` (17, L2C interrupt), ``IRQ_BWEI`` (18, Bus error interrupt).
  - Correct performance monitor event definitions in ``nmsis_bench.h``: move ``ICACHE_PREFETCH_MISS`` from Type 3 idx 9 to correct position Type 1 idx 6 per ISA manual errata, and add VPU commit event definitions (Type 2, idx 4-7).
  - Add Smrnmi/Smdbltrp (resumable NMI and double trap) support: the ``CSR_MNSCRATCH``/``CSR_MNEPC``/``CSR_MNCAUSE``/``CSR_MNSTATUS`` CSRs, the ``MSTATUS_MDT``/``MSTATUSH_MDT``/``SSTATUS_SDT`` bits, the ``MENVCFG_DTE``/``MENVCFGH_DTE`` bits and the ``CAUSE_DOUBLE_TRAP``/``DOUBLE_TRAP_FAULT`` cause code in ``riscv_encoding.h``; the ``__get_MDT()``/``__set_MDT()``/``__clear_MDT()``, ``__get_SDT()``/``__set_SDT()``/``__clear_SDT()``, ``__get_DTE()``/``__set_DTE()``/``__clear_DTE()``, ``__get_MNSCRATCH()``/``__set_MNSCRATCH()``, ``__get_MNEPC()``/``__set_MNEPC()``, ``__get_MNCAUSE()``/``__set_MNCAUSE()``, ``__get_MNSTATUS()``/``__set_MNSTATUS()`` and ``__get_NMIE()``/``__set_NMIE()`` accessors plus the ``CSR_MNSTATUS_Type``/``CSR_MNCAUSE_Type`` unions in ``core_feature_base.h``; ``__set_nmi_entry()``/``__get_nmi_entry()`` in ``core_feature_base.h``; and the ``IINFO_IsSmrnmiSupported()``/``IINFO_IsSmdbltrpSupported()``/``IINFO_IsSsdbltrpSupported()`` probes in ``core_feature_iinfo.h``.
  - Extend the ``isa_support1`` IINFO field in ``core_feature_iinfo.h`` with ``rva23``, ``zibi``, ``zfinx``, ``zdinx``, ``zhinx``, ``zba_zbb_zbs`` and ``zbc``.
  - Move ``__get_nmi_entry()``/``__set_nmi_entry()`` from ``core_feature_eclic.h`` to ``core_feature_base.h``, so ``demo_dbltrp`` builds with ``XLCFG_ECLIC=0``.

* Components

  - Enhance ``Components/profiling/README.md`` to add a FAQ entry explaining how to interpret common gprof/gcov error messages, covering the two main categories: heap memory (HEAP) insufficient leading to ``malloc`` failures, and file/IO failures due to semihosting or filesystem issues, with remediation steps for each.
  - Add error pattern detection to ``Components/profiling/parse.py`` so that it scans the profiling log for common gprof/gcov error keywords and prints corresponding diagnostic hints before parsing, helping users quickly identify heap-insufficient or file-IO problems.

* OS

  - Fix RT-Thread ``EXECUTE_HARTID`` in ``cpuport.c``: it is the hart index of the hart which runs the RTOS instance (used by the S-mode non-SSTC timer APIs), now calculated as ``BOOT_HARTID - __HARTID_OFFSET`` instead of feeding ``BOOT_HARTID`` (the local hart id) directly to the timer APIs which expect the hart index; when ``__HARTID_OFFSET`` is undefined it falls back to ``BOOT_HARTID``.
  - Mask the ``mhartid`` value with ``CFG_SOC_LOCAL_HARTID_MASK`` (from each SoC's ``socfeature.h``) in FreeRTOS GCC/IAR ``portasm.S`` and ThreadX SMP GCC/IAR ``context.S``/``interrupt.S`` before using it as the per-core array index or the per-core stack offset, so that the SMP OS ports work correctly in a multiple cluster SoC where the mhartid also contains the cluster id bits.
  - Update the FreeRTOS ``port.c`` SMP boot hart checks to compare against the local hart id (``__get_local_hart_id()``) instead of the hart index (``__get_hart_index()``), since ``BOOT_HARTID`` is the local hart id.
  - Fix a multi-core deadlock in the ThreadX SMP port for Nuclei RISC-V CPU. When a thread on a
    secondary core entered the sleep/suspend flow, the generic ThreadX SMP layer released the
    interrupt posture (``TX_RESTORE``) before calling ``_tx_thread_system_return``, keeping the
    SMP protection held with interrupts enabled. The port then cleared ``_tx_thread_preempt_disable``
    before releasing ``_tx_thread_smp_protection``. An IRQ landing in this window could trigger
    scheduling from the IRQ exit path (``_tx_thread_irq_exit_schedule_check``) while the core still
    held the SMP protection: the core found no ready thread and spun forever in the scheduler, while
    other cores spun forever waiting for the SMP protection, hanging the whole system. Now the
    ``_tx_thread_preempt_disable = 0`` clearing is moved into ``_tx_thread_smp_force_unprotect`` right
    after interrupts are disabled (aligned with the ARM SMP port behavior), so no IRQ can trigger
    scheduling in that window. This issue was reported by a customer who also provided the patch;
    we reproduced the deadlock and verified the patch on N900FD and NX900FD SMPx4, and confirmed
    the full ThreadX regression suite still passes.
  - Use 32-bit ``LONG``/``ULONG`` (``int``/``unsigned int``) on both the uniprocessor and SMP ThreadX Nuclei ports for RV32 and RV64,
    matching the upstream ThreadX ABI (``eclipse-threadx/threadx#520``, upstream fix ``#534``); the RV64 ports previously used ``long``,
    so the control block layouts, the queue message sizes and the binary API did not match, and every place which assumed ``ULONG`` was
    pointer sized (``TX_THREAD`` field offsets, module and queue arithmetic) is adjusted, while ``ALIGN_TYPE`` and pointers stay XLEN wide.
  - Adapt the ThreadX regression suites (``regression_up`` and ``regression_smp``) to the 32-bit ``ULONG``: add ``threadx_test_port.h``
    (from the upstream ``test/tx/regression``) and use its ``TX_TEST_BYTE_POOL_*``/``TX_TEST_BLOCK_POOL_*``/``TX_TEST_POINTER_WORD``
    macros in the cases, so the memory pool overhead and the pointer storage match a 64-bit ``ALIGN_TYPE``/pointer with 32-bit ``ULONG``.
  - Select the SMP module manager port sources when ``THREADX_MODULE=1`` and ``SMP > 1``, so ``txm_module_manager_thread_stack_build()``
    initialises the ``tx_thread_smp_core_control`` field, which does not exist in the uniprocessor ``TX_THREAD``; without it the SMP build
    compiled the uniprocessor sources and left the SMP fields of the module threads uninitialised.
  - Park module threads instead of returning into the poison frame. On the SMP kernel the module suspend is dispatched through the ECALL
    trap context and ``_tx_thread_system_suspend()`` can return instead of switching away, so ``_txm_module_thread_shell_entry()`` now
    suspends the thread itself instead of falling through to the return of its shell entry frame.
  - Fix the ThreadX UP ports (GCC and IAR) to always store ``mepc`` in the context frame pushed on the thread stack: the store sat
    after the "``_tx_thread_current_ptr`` is null" branch, while the restore path consumes slot 0 unconditionally as the return PC, so an interrupt
    taken before the first dispatch could ``mret`` to a stale value. ``mepc`` is now stored right after ``mstatus``, before the branch;
    the SMP ports already did this.
  - Save and restore the FP and vector register files in the ThreadX Nuclei ports (UP and SMP, GCC and IAR) when ``mstatus.FS``/
    ``mstatus.VS`` reports dirty state, mirroring the FreeRTOS Nuclei port. The context frame pushed on the interrupted thread stack keeps
    ``mepc``/``ra``/``x5``-``x31``/``mstatus`` (``portCONTEXT_SIZE``) and optionally appends a vector block (``v0``-``v31`` plus
    ``vstart``/``vtype``/``vl``/``vcsr``, ``32 * vlenb + 6 * REGBYTES``) and an FP block (``f0``-``f31`` plus ``fcsr``,
    ``32 * FPREGBYTES + 4 * REGBYTES``, 16-byte aligned), so a thread which never touched FP or vector pays nothing.
  - Add the ThreadX execution profile kit to both the UP and SMP Nuclei ports, enabled by
    ``THREADX_EXECUTION_PROFILE=1``: the UP build uses ``TX_EXECUTION_PROFILE_ENABLE`` with
    the 64-bit per-hart cycle counter, the SMP build uses ``TX_ENABLE_EXECUTION_CHANGE_NOTIFY``
    with the global ``mtime`` counter and per-core arrays, and the ISR/thread switch hooks are
    added to the GCC and IAR assembly and to ``port.c`` for both flavours.
  - Add a ``threadx_execution_profile`` checkbox to ``OS/ThreadX/npk.yml`` so Nuclei Studio
    projects pick up the matching kit source and define, and document the ``build.mk`` switch
    in the port headers; the hooks compile to nothing when the kit is disabled.
  - Fix the ThreadX UP port to clear ``_tx_thread_current_ptr`` while the core waits in the
    idle WFI loop, saving and restoring the time slice around it: the execution profile kit
    distinguishes idle from a running thread by this pointer, so a tick taken during idle
    previously discarded the accumulated idle time and ``accounted`` only reached about 97%.

* Application

  - Use ``aligned_alloc()`` with CCache-size alignment for CLM memory in ``demo_ecc``
    and fix ECC recovery and cleanup.
  - Disable CCache ECC checking during CLM initialization in ``demo_ecc`` and re-enable it
    before ECC error-injection tests.
  - Disable prefetch and CCache short access in ``demo_ecc`` to prevent spurious ECC errors.
  - Update ``helloworld`` (``Cluster/Hart`` display), ``smphello``, ``demo_smpcc`` and the
    ``smp_main()`` of the FreeRTOS/ThreadX ``smpdemo`` to use the new ``__get_local_hart_id()``
    NMSIS API for the boot hart gate (compared against ``BOOT_HARTID``) or the local hart display,
    replacing the previous ``__get_hart_id()``/``__get_hart_index()`` usage; ``demo_cidu`` also uses
    ``__get_local_hart_id()`` for its boot hart gate and CIDU core id (an SMP demo, so local hart id
    equals the hart index). Note: the ``smpdemo`` debug ``printf`` still prints the full
    ``__get_hart_id()`` value for identification.
  - Update the FreeRTOS ``demo``/``smpdemo`` license header to the correct MIT license.
  - Rewrite the ``smphello`` spinlock to poll with a plain load before attempting the atomic
    access, following the FreeRTOS SMP port: the spin path no longer issues ``lr.w``/``sc.w`` on
    every retry, so N harts spinning do not fight over the cache line, and the backoff loop is no
    longer needed. ``spinlock_unlock()`` now issues a release fence and ``spinlock_lock()`` an
    acquire fence, the previous version had no barrier at all. ``amoswap.w`` is the default atomic
    primitive, the ``SPINLOCK_CAS`` switch keeps the ``lr.w``/``sc.w`` variant for comparison.
  - Fix ``demo_cidu`` SMP startup: add release/acquire fences around the ``boothart_ready`` flag so
    the ECLIC, UART and CIDU setup done by the boot hart is visible to the peers that start using
    them right after.
  - Add ``demo_dbltrp`` application to demonstrate the Smrnmi/Smdbltrp M-mode double trap:
    it triggers a real double trap (a trap taken while ``mstatus.MDT`` is already 1) and
    recovers through the RNMI handler, see :ref:`design_app_demo_dbltrp`.
  - Add ``demo_dbltrp`` to the ``application.json`` and ``fpgaci`` CI configurations.
  - Change ``demo_vnice`` masked vadd policy from ``ma`` to ``mu`` so masked-off elements keep
    old values, since the RTL now forces 1s for them under ``ma``.
  - Do not drop to S-mode on Nuclei 100 series CPU: ``demo_smode_clint``, ``demo_smode_eclic``,
    ``demo_smode_plic``, ``demo_sstc``, ``exception_smode`` and the RT-Thread ``demo_smode`` now print a
    message and exit instead, since the 100 series does not support S-mode; ``demo_eclic_stress``
    keeps running its M-mode part and skips the S-mode part, and ``demo_pmp`` verifies the M-mode
    side of the PMP entries, a non-locked entry does not restrict M-mode accesses.
  - Add ``test/threadx/context_fp_rvv`` to check that FP and vector registers are preserved
    across ThreadX thread switches and interrupts: each case fills the FP/vector registers with
    a thread-specific pattern, yields or takes an interrupt, then verifies the pattern, with
    UP and SMP configurations and a repeatable ``ITER`` soak setting.
  - Add the ``test/threadx/execution_profile`` example for the ThreadX execution profile kit:
    it prints per-thread, ISR, idle and accounted time each second, uses mcycle on UP and mtime
    on SMP, and documents that the SMP getters are per-core arrays whose percentages are summed,
    so values above 100% are expected on multi-core builds.
  - Add the ``test/threadx/demo_module`` ThreadX module manager demo: the manager loads, starts,
    stops, unloads and reloads a module image placed at ``0xA0400000``, with configuration-tagged
    module artefacts and Nuclei Studio launch files for debugging both manager and module.
  - Fix the parallel ``test/threadx/demo_module/module_sample`` build: ``objcopy --dump-section``
    rewrites its input ELF in place when no output file is given, which races with the ``objdump``
    run of the parallel ``dasm`` goal under ``make -j`` and intermittently fails with a
    truncated ELF or ``file format not recognized``; pass a scratch output file so the real
    ELF is only read.

* Build System

  - Add the ``O`` variable to build into a dedicated output directory: without ``O`` the final targets are generated in the current directory and the objects are grouped into ``_obj_sdk``/``_obj_app``, with ``O=build`` everything is generated under that directory, which allows several configurations of an application to be built side by side. See :ref:`develop_buildsystem_var_o` and :ref:`develop_buildsystem_build_output`.
  - Keep the assembly objects ahead of the C/C++ ones on the link command line: the ``O`` rework grouped the objects by local/SDK instead, so an assembly startup could end up behind a C object, and ``ld`` lays out ``*(.text.init)`` in command line order, which moved the reset entry ``_start`` away from the beginning of ``.init``.
  - Record the effective build configuration into a ``.buildconfig`` fingerprint in the output directory before compiling. When the configuration changed since the last build into the output directory, make now stops with an error listing the changed variables instead of silently linking objects generated with different configurations. See :ref:`develop_buildsystem_build_output`.
  - Add the ``REUSE`` variable: with ``REUSE=1``, the tracked configuration options which are not passed on the command line are recalled from the ``.buildconfig`` fingerprint of the output directory, so ``make O=build REUSE=1 clean / all / upload`` reuse the configuration of a previous build without re-passing its variables. ``clean`` keeps the fingerprint when ``REUSE=1`` is given, so the clean step does not lose the saved configuration; use ``rebuild`` to change it. See :ref:`develop_buildsystem_var_reuse`.
  - Add the ``rebuild`` target (``make clean all`` in one step) to clean and rebuild with the new configuration after a configuration change, it is exempt from the configuration change detection.
  - Track more options which change the generated objects or targets in the configuration fingerprint: ``NOGC``, ``STACKSZ`` and ``HEAPSZ``, plus a new ``EXTRA_BUILD_CONFIG_VARS`` hook which lets SoC/RTOS/toolchain ``build.mk`` files extend the tracked options (used by evalsoc for ``SYSCLK``/``HARTID_OFS``/``CODESIZE``/``ECLIC_HWCTX``).
  - Upgrade note: directories built with an older Nuclei SDK have no ``.buildconfig`` fingerprint, so the first ``make`` after upgrading may stop once and ask for a ``make rebuild`` (or ``make clean``); see the upgrade note in :ref:`develop_buildsystem_build_output`.
  - Print a hint after a successful build listing the commands which can be run next (``upload``/``debug``/``run_qemu``/``run_xlmodel``/``size``/``help``), echoing the make variables passed on the command line so the suggested commands keep the same configuration; the ``bin`` and ``dasm`` targets now print the files they generate, and the ``info`` target reports ``OUTDIR``.
  - Add the ``version`` target to display the Nuclei SDK/NMSIS versions, the git version of the SDK checkout (when it is a git checkout) and the toolchain/qemu/openocd versions, print the same SDK/git/NMSIS versions in the build hint, and accept ``rebuild``/``version`` when make is invoked from the SDK root Makefile. See :ref:`develop_buildsystem_make_targets`.
  - Add the ``PFL`` variable to configure EvalSoC IREGION data-prefetch levels.
  - Update the build system document (and ``SoC/evalsoc/build.mk`` comments) for the clarified
    ``BOOT_HARTID`` (local hart id) / ``HARTID_OFS`` (hart index offset) semantics, see the SoC
    section above.
  - Make the QEMU ``ICOUNT_OPT`` default depend on ``SMP``: uniprocessor builds keep ``shift=0``,
    while SMP builds (``SMP > 1``) default to no ``-icount`` because ``shift=0`` stalls SMP guests;
    an explicit ``ICOUNT_OPT`` is always honored. Move the ``ICOUNT_OPT`` default and the
    ``-icount`` QEMU option assembly from ``Build/Makefile.base``/``Build/Makefile.conf`` into
    ``SoC/evalsoc/qemu.mk`` next to the other evalsoc QEMU options, and change the Nuclei Studio
    board option ``icount_opt`` default to ``auto`` with the same UP/SMP behavior (empty disables
    it, other explicit values override it).

* Tools

  - Rework ``tools/scripts/nsdk_cli/httpserver.py`` into a documentation preview server: render
    Markdown, reStructuredText, CSV and plain text files as HTML with syntax highlighting, add a
    port registry so each directory keeps its port, and improve the directory listing. ``?raw=1``
    still returns the original file.
  - Add ``mdit-py-plugins`` and ``pygments`` to ``tools/scripts/requirements.txt``.
  - Enlarge the simulated ILM to 256KB in the ``run_sanity_check``/``run_datalma_inilm`` CI jobs, which load ``.data`` into ILM.
  - Bump the ``sdkbuild`` image to 2026.10 and drop the NFS qemu workaround of ``run_smp_evalsoc``.
  - Bump the Nuclei toolchain and qemu downloaded by the GitHub action workflow to 2026.10.
  - Update the GitHub action workflow to ``actions/checkout@v7``, ``actions/cache@v6`` and ``actions/upload-artifact@v7`` for the Node.js 24 runtime.
  - Add ``test/threadx/run_qemu_matrix.sh`` and ``test/threadx/run_board_matrix.sh`` to run the
    ThreadX examples over the RV32/RV64, UP/SMP and profiling matrix on QEMU or on real boards,
    with runboard-based board claim/flash/serial handling, per-case logs and a report recording
    the exact make command, tool paths and output excerpt.
  - Rework ``tools/scripts/nsdk_cli/configs/threadx_regression.json`` into a hardware configuration
    paired with ``application.json`` that selects and checks the supported ThreadX QEMU matrix
    combinations: RV32/RV64 on ``n900fd``/``nx900fd``, UP and SMP=2/4/8 as supported by each app,
    execution profile off/on, ``context_fp_rvv`` with its per-architecture vector extension and
    ``ITER=200``, ``regression_smp`` with SMP=4, DDR, and configurable timeouts per app. Add the
    ``run_threadx`` CI job in the build stage to run this matrix, and remove the ThreadX tests
    from the generic ``test.json`` and ``smp_application.json`` suites while keeping their checks
    in ``application.json``.
  - Allow a hardware configuration to replace the ``appdirs``/``appdirs_ignore`` lists of the
    application configuration in ``nsdk_bench.py``, and support app-level
    ``run_config.qemu.extra_opt`` in ``nsdk_builder.py`` for extra QEMU options. Use it in
    ``application.json`` for ``test/threadx/demo_module/module_manager`` to set its QEMU timeout
    and load the module sample at ``0xA0400000`` with ``-device loader``.
  - In the ``nsdk_cli`` QEMU runner, when ``ICOUNT_OPT`` is not explicitly present in the build
    configuration, omit ``-icount`` for SMP runs (``SMP > 1``) instead of passing the default
    ``-icount shift=0``, which stalls SMP guests. Uniprocessor runs keep the ``shift=0`` default,
    and an explicit ``ICOUNT_OPT`` (including ``shift=0`` or an empty value) is always honoured.
  - Fix ``tools/scripts/misc/check_xlcz.sh`` so the ``sdk_check_xlcz`` CI job detects failures
    again: parse the ``.dasm`` file from the ``Generated:`` line printed by the ``dasm`` target
    instead of the old ``>`` redirection text, quote the file checks, report the saved build output
    on real build errors and exit non-zero, and return from the application directory when skipping
    a build that cannot link ``-lnmsis``.

V0.9.0
------

.. note::

    - **Behavior change / bugfix**: AMO intrinsic APIs in ``NMSIS/Core/Include/core_feature_base.h``
      (``__AMOADD_*``, ``__AMOAND_*``, ``__AMOOR_*``, ``__AMOXOR_*``, ``__AMOMAX*_*``,
      ``__AMOMIN*_*``) now return the **original memory value** to match the RISC-V AMO
      instruction semantics. **Previous SDK releases returned the updated memory value via an
      extra non-atomic load**, which could produce incorrect results in concurrent use cases.
      **Users relying on the old return value behavior need to update their code accordingly.**
    - Please use ``Nuclei Studio 2025.10`` with v0.9.0 and later version.
    - **Nuclei N100 series with ECLIC configured** are supported, see :ref:`N100 support limitation <n100_support_limitation>`
    - ECLIC v2 hardware feature is supported, only can run on Nuclei RISC-V CPU with ECLIC v2, see :ref:`design_soc_evalsoc_eclicv2`

This is release version of ``0.9.0`` of Nuclei SDK.

* NMSIS

  - **ATTENTION**: Fix AMO intrinsic APIs in ``core_feature_base.h`` to return the
    **original memory value** according to RISC-V AMO instruction semantics, and update
    related AMO API comments. This is a **bugfix** and an **API behavior change** for users
    that previously depended on the returned updated value.
  - Change ``core_feature_pmp.h`` to support more PMP entries, changed from 16 to 64 now
  - Enable __LD/__SD macro when Zilsd extension present for rv32 in ``core_feature_base.h``
  - Add comments for updating ECLIC threshold MTH setting recommendations in ``core_feature_eclic.h``
  - Add ECLICv2 related CSR and bit macros in ``riscv_encoding.h`` to support ECLICv2 hardware context auto-save feature
  - Add ECLICv2 shadow register level APIs ``ECLIC_SetShadowLevel`` and ``ECLIC_GetShadowLevel`` in ``core_feature_eclic.h``
  - Add ECLICv2 s-mode shadow register level APIs ``ECLIC_SetShadowLevel_S`` and ``ECLIC_GetShadowLevel_S`` for TEE in ``core_feature_eclic.h``
  - Add ECLICv2 shadow register level register APIs ``ECLIC_SetShadowLevelReg``/``ECLIC_GetShadowLevelReg`` and ``ECLIC_SetShadowLevelReg_S``/``ECLIC_GetShadowLevelReg_S`` in ``core_feature_eclic.h``
  - Add new S-mode ECLIC interrupt pending control APIs ``ECLIC_SetPendingIRQ_S``, ``ECLIC_GetPendingIRQ_S`` and ``ECLIC_ClearPendingIRQ_S`` in ``core_feature_eclic.h``
  - Fix **HDBG** bit position in SysTimer **MTIMECTL** from 4 to 3 in ``core_feature_timer.h``
  - Add **MTIME_SRC** bit position and update SRW control handling in ``core_feature_timer.h``
  - Add new field mapping of ``CSR_MTLBCFGINFO_Type`` CSR structure in ``core_feature_base.h``
  - Introduced ``rv_counter_t`` type to support n100 time/cycle/instret counter since it is only 24 bit but other cpu is 64 bit
  - Update ``core_feature_timer.h``, ``core_feature_base.h`` and ``nmsis_bench.h`` for n100 cpu
  - Add RISC-V fence barrier before CSR read such as ``cycle/instret/time/hpmcounter`` to ensure ordering with prior memory/IO operations in ``core_feature_base.h``
  - Relocate fence-related definitions to a more logical position in the header file ``core_feature_base.h``
  - Add new APIs to maintain Cluster Cache coherency in ``core_feature_cache.h``
  - Add ``core_feature_smpcc.h`` to support SMP and Cluster Cache Related operations.
  - Correct the L2 cache read/write hit event definitions in ``nmsis_bench.h`` to match the true hardware behavior.
  - Update ``CSR_MSUBM_Type`` structure in ``core_feature_base.h`` with detailed sub-mode descriptions and new ``gpridx``/``pgpridx`` fields
  - Add new ``CSR_MMISC_CTL1_Type`` union in ``core_feature_base.h`` to support FP16 mode and VLSU features
  - Update ``CSR_MMISCCTRL_Type`` structure in ``core_feature_base.h`` with ``lsu_allow_diff_en`` and ``hw_auto_context`` fields
  - Update ``CSR_MILMCTL_Type`` structure in ``core_feature_base.h`` with ``dis_lsu_ilm`` field
  - Update ``CSR_MECC_CTL_Type`` structure in ``core_feature_base.h`` with ``io_prot_chk_en`` field and 64-bit support
  - Add new CSR bit field definitions for ``MSUBM``/``SSUBM`` in ``riscv_encoding.h``
  - Update ``CSR_MDLMCTL_Type`` structure in ``core_feature_base.h`` with ``dlm_va_en`` and ``dis_lsu_dlm`` field
  - Add bit mask of ``CSR_MCACHE_CTL`` and ``CSR_MECC_CODE`` in ``riscv_encoding.h``
  - Add ``core_feature_ecc.h`` and update ``core_feature_smpcc.h`` to support ECC related operations.
  - Add SSUBM CSR handling for ECLIC v2 to enable proper S-Mode vector interrupt nesting with ``SAVE_SSUBM_VAR()`` and
    ``RESTORE_SSUBM_VAR()`` macros in ``core_feature_eclic.h``
  - Extend ``CSR_MCFG_INFO`` bit definitions with new feature flags including ``ZC_XLCZ_EXT``, ``SEC_MODE``, ``ETRACE``,
    ``SAFETY_MECHANISM``, ``VNICE``, ``XLCZ``, ``ZILSD``, and ``SSTC`` in ``riscv_encoding.h``
  - Add ``CSR_PUSHXSUBM`` macro definition in ``riscv_encoding.h`` for ECLICv2 SUBM register handling in interrupt context
  - Add ``core_feature_iinfo.h`` to support IREGION INFO related operations.
  - Rename ``__TEE_PRESENT`` to ``__SMODE_PRESENT`` in ``core_feature_eclic.h`` and ``core_feature_timer.h`` to better reflect S-Mode support without implying TEE functionality
  - Update ECLIC API comments in ``core_feature_eclic.h`` to refer to S-Mode instead of TEE
  - Add missing FCSR(Floating-Point Control and Status Register) save/restore functionality to FPU context handling macros ``SAVE_FPU_CONTEXT`` and ``RESTORE_FPU_CONTEXT`` in ``core_feature_fpu.h``
  - Add ``i_share_dlm`` bit field to ``CSR_MICFGINFO_Type`` structure in ``core_feature_base.h`` and display this information in the cpuinfo application.
  - Sync NMSIS 1.5.0 Core/DSP/NN header files, ``build.mk``, ``npk.yml`` and prebuilt DSP and NN libraries; for changes related to DSP/NN libraries, please refer to the NMSIS changelog.
  - Bump NMSIS version from 1.5.0 to 1.6.0
  - Add RVV vector sub-type macros (``RISCV_MATH_VECTOR_ZVE32X``, ``ZVE32F``, ``ZVE64X``, ``ZVE64F``, ``ZVE64D``, ``ZVFH``) in ``riscv_math_types.h``, ``riscv_nn_math_types.h`` and ``riscv_math_types_f16.h`` for fine-grained RVV feature gating
  - Replace generic ``RISCV_MATH_VECTOR`` guard with specific ZVE sub-type macros across DSP and NN headers for correct conditional compilation
  - Fix ``riscv_nnsupportfunctions.h`` requantize RVV guard from ``RISCV_MATH_VECTOR`` to ``RISCV_MATH_VECTOR_ZVE32X``
  - Fix DSP intrinsic documentation errors in ``core_feature_dsp.h``
  - Sync NMSIS 1.6.0 DSP and NN prebuilt libraries
  - Update ``IINFO_Type`` in ``core_feature_iinfo.h``. Add ``mpfctl``, ``etrace_info``, precise ECC and mem_crc related registers.
  - Add new api ``__s_switch_mode`` to switch from S-mode to U-mode
  - Update ``core_feature_cache.h`` to clear pending Cluster Cache pending status before issuing ``MFlushCCache``, ``SFlushCCache`` and ``UFlushCCache``.
  - Update ``core_feature_ecc.h`` to trigger DCache ECC injection with a real load access instead of cache line lock operations.
  - Extend ``core_feature_iinfo.h`` with precise ECC injection capability detection, and helper APIs to configure precise ECC injection address and cache way.
  - Extend ``core_feature_smpcc.h`` with additional Cluster Cache register definitions, and precise ECC injection support for CCache tag/data RAM and CLM error injection flows.
  - Fix spelling: ``Maintainence`` -> ``Maintenance`` in CCM description in ``core_feature_ecc.h``
  - Simplify ``ECC_IsTLBSupportECC()`` to check only TLB ECC register field instead of requiring PLIC presence in ``core_feature_ecc.h``
  - Fix wrong MACRO ``ECC_ERROR_RAMID_MASK_DLM`` -> ``ECC_ERROR_RAMID_MASK_TLB`` in TLB single-bit and double-bit error detection in ``core_feature_ecc.h``
  - Fix spelling: ``suppported`` -> ``supported`` in XOR error injection check in ``core_feature_ecc.h``
  - Fix ``__CTZ`` to correctly handle ``data==0`` by returning ``__RISCV_XLEN`` in ``core_compatiable.h``
  - Fix typos in mstatus/sstatus comment: ``accesse`` -> ``access``, ``privilede`` -> ``privilege`` in ``core_feature_base.h``
  - Fix typos in MNSTATUS comment: ``fisrt`` -> ``first``, ``nestting`` -> ``nesting`` in ``core_feature_base.h``
  - Fix ``ssnpm`` comment: ``Smnpm`` -> ``Ssnpm`` in ``core_feature_iinfo.h``
  - Fix ``DisableSUCCM`` SMPCC register clear logic in ``core_feature_cache.h``
  - Add ``__ECLIC_VER`` macro defaulting to 1 for ECLIC versioning in ``core_feature_eclic.h``
  - Add detailed PLIC memory map documentation with context ID mapping in ``core_feature_plic.h``
  - Fix ``PLIC_SetThreshold`` convenience macro signature (remove unused ``source`` param) in ``core_feature_plic.h``
  - Fix ``PLIC_CompleteContextInterrupt`` doxygen param description in ``core_feature_plic.h``
  - Fix indentation in ``nmsis_core.h`` for spmp include
  - Add comments for the SysTimer CLINT MSIP/SSIP register base macros in ``core_feature_timer.h`` to document that they access the ACLINT MSWI device's ``MSIP*`` registers and the ACLINT SSWI device's ``SETSSIP*`` registers (one per HART)
  - Update ``SysTimer_ClearHartSWIRQ_S`` in ``core_feature_timer.h`` to also clear the ``SSIP`` bit in the ``mip``/``sip`` CSR, so that the supervisor mode software interrupt pending can be cleared in both ECLIC (auto-clear after taken, write is a no-op) and PLIC (software must clear ``SSIP``) interrupt modes

* Application

  - Update ``demo_eclic_stress`` application to use ``__SMODE_PRESENT`` instead of ``__TEE_PRESENT`` and update npk.yml to remove TEE requirement
  - Update ``demo_smode_eclic`` application to use ``__SMODE_PRESENT`` instead of ``__TEE_PRESENT`` and add ``XLCFG_SMODE`` configuration variable
  - Update ``demo_sstc`` application to use ``__SMODE_PRESENT`` instead of ``__TEE_PRESENT`` and remove TEE requirement
  - Add comments in ``demo_eclic_stress`` to document that ``__INTERRUPT`` vector interrupts save RVV context on the background stack, not on the separated interrupt stack, and increase ``SMODE_STACK_SIZE`` from 10240 to 20480 to accommodate RVV vector register saving overhead
  - Add comments in ``demo_sstc`` to document RVV vector interrupt stack behavior and increase ``SMODE_STACK_SIZE`` from 2048 to 20480 to accommodate RVV vector register saving overhead
  - Add comments in ``demo_smode_eclic`` to document RVV vector interrupt stack behavior and increase ``SMODE_STACK_SIZE`` from 2048 to 20480 to accommodate RVV vector register saving overhead
  - Update ``demo_smode_plic`` application to add ``XLCFG_PLIC`` configuration variable
  - Update ``demo_plic`` application to add ``XLCFG_PLIC`` configuration variable
  - Update ``demo_cidu`` application to add ``XLCFG_CIDU`` configuration variable
  - Update ``demo_smpu`` application to remove ``__TEE_PRESENT`` dependency and update error messages to reflect S-Mode requirement
  - Update ``demo_smode`` RT-Thread application to use ``__SMODE_PRESENT`` instead of ``__TEE_PRESENT`` and add ``XLCFG_SMODE`` configuration variable
  - Add new application :ref:`design_app_demo_eclic_stress` to stress test ECLIC interrupt handling in both M-Mode and S-Mode with vector and non-vector interrupts, nesting, tail-chaining, and M-S mode interactions
  - Add new application :ref:`design_app_demo_eclic_umode` to show how to use U-Mode with ECLIC running in M-Mode
  - For FreeRTOS demo/smpdemo, now default use MSTATUS.MIE to do interrupt masking since default ``configMAX_SYSCALL_INTERRUPT_PRIORITY`` set to 255
  - Update ``cpuinfo`` to display additional CPU features, including prefetch capabilities, hardware performance configirations, supported ISAs, and more. See :ref:`design_app_cpuinfo`.
  - Add ``get_basic_cpuinfo`` in ``cpuinfo`` to get basic CPU information in a single string.
  - Add ``CHK_MODE`` makefile variable to select different check mode for ``demo_pmp`` and ``demo_spmu`` applications.
  - Fix FreeRTOS SMP ``smpdemo`` via ``configIDLE_SHOULD_YIELD`` should set to ``0`` when no idle priority(0) application
    task in main.c to avoid idle task trigger task switch frequently via ``taskYIELD()``, when freertos smp run on more than 2 COREs, it will
    make CORE 0 not able to acquire lock with interrupt disabled, since other COREs are acquire and release locks, then CORE
    0 timer tick will not be able to be active since interrupt is disabled, then higher priority tasks in other COREs will
    not able to be wake up even time delay reached, so to fix this issue, we need to set ``configIDLE_SHOULD_YIELD`` to ``0``.
    To stay lowpower, we also enable ``configUSE_PASSIVE_IDLE_HOOK`` and ``configUSE_IDLE_HOOK`` to ``1`` and in hook code,
    we let it execute ``wfi``.
  - Change FreeRTOS SMP ``smpdemo`` task delay time from 500 to 15 ms to make it possible to let different tasks run on different CORE.
  - Add ThreadX SMP ``smpdemo`` application to demostrate ThreadX SMP kernel feature on Nuclei RISC-V CPU.
  - Add a prebuilt IAR project for ThreadX SMP ``smpdemo`` application.
  - Optimize benchmark cases and cpuinfo case for n100 cpu with eclic.
  - Add :ref:`design_app_demo_smpcc` to demonstrate SMP Cluster Cache feature on Nuclei RISC-V CPU.
  - Probe and show vlenb in ``cpuinfo`` application.
  - Add :ref:`design_app_demo_ecc` to demonstrate ECC error injection feature on Nuclei RISC-V CPU.
  - Disable ECLIC v2 hardware context auto save/restore feature in ``demo_clint_timer``, ``demo_plic``, ``demo_smode_clint`` and ``demo_smode_plic`` applications when using CLINT/PLIC interrupt modes to ensure proper interrupt handling
  - Add :ref:`design_app_demo_smode_clint` to demonstrate timer interrupt handling in S-Mode with CLINT interrupt mode.
  - Update :ref:`design_app_demo_profiling` to demonstrate the usage of ``APPDIRS`` variable for application-specific compilation flags.
  - Update :ref:`design_app_demo_profiling` documentation to include command-line usage instructions for profiling and code coverage, GCC version compatibility notes, and recommended lcov-based workflow.
  - Update :ref:`design_app_demo_profiling` Makefile to add local documentation reference comments pointing to ``doc/source/design/app.rst#demo_profiling`` and ``Components/profiling/README.md``
  - Fix documentation to correctly state that Nuclei Studio IDE supports both GCC and LLVM/Clang gcov format coverage visualization
  - Remove ``nuclei_cache`` npk configuration from ``demo_cache``, ``demo_cidu``, ``demo_ecc``, ``demo_pma``, ``demo_smpcc``, and ``smphello`` applications ``npk.yml`` since it is now deprecated
  - Add ``get_cpu_feature`` in ``cpuinfo`` to list CPU features for the future hardware ci testing.
  - Add register type definitions of ``mpfctl``, ``etrace_info``, precise ECC related registers and show these information in ``cpuinfo``
  - Refactor demo_pmp to run all the occasions at one time with no-locking entry which could be modified when ecall to M-mode
  - Add :ref:`design_app_exception_mmode`, :ref:`design_app_exception_smode`, :ref:`design_app_exception_umode` to show how to register exception handler and delegate exception to S-mode
  - Add new application :ref:`design_app_demo_backtrace` to demonstrate RISC-V frame pointer based stack backtrace via exception handler with detailed frame information and addr2line hints
  - Add eclic presence runtime check to RTOS demo: freertos/rtthread/threadx/ucosii
  - Update ``demo_ecc`` to use precise ECC injection when supported, and add CLM ECC single-bit and double-bit injection demos.
  - Fix ``cpuinfo`` MainTLB reporting for both register mappings to display sets separately and calculate total entries as sets multiplied by ways.

* Build System

  - Add ``XLCFG_SMODE``, ``XLCFG_PLIC``, ``XLCFG_CIDU``, and ``XLCFG_SMPU`` configuration variables to various application Makefiles to indicate required CPU extensions
  - Update ``npk.yml`` files to use ``-DXLCFG_SMODE=1`` instead of ``-DCFG_HAS_TEE`` for S-Mode applications
  - Introduce a new generic function mechanism in ``cpuconfig.mk`` for defining XLCFG variables with automatic dependency management, improving the modularity and maintainability of CPU feature configurations
  - Fix Zc extension detection: change from matching ``zc`` prefix to explicitly checking for ``zcmp`` and ``zcmt`` separately when removing ``c`` from base ARCH string in ``SoC/evalsoc/build.mk`` and ``SoC/evalsoc/npk.yml``
  - Update compiler flags ``-fomit-frame-pointer -fno-shrink-wrap-separate`` to only apply for ``zcmp`` extension, required for generating Zc push/pop instructions in ``toolchain/nuclei_gnu.mk`` and ``SoC/evalsoc/npk.yml``

* OS

  - Bugfix for FreeRTOS/UCOSII/RT-Thread/ThreadX task stack sp alignment to match 16 bytes
    alignment requirement, see https://github.com/riscv-non-isa/riscv-elf-psabi-doc/blob/301374e92976e298e676e7129a6212926b2299ce/riscv-cc.adoc?plain=1#L245-L259
  - Bugfix and optimize FreeRTOS SMP spinlock implementation
  - Bugfix for FreeRTOS interrupt masking related API implementation when using ECLIC MTH, when set MTH, we need to disable interrupt and then set MTH,
    and then do fence, then enable interrupt
  - Add new interrupt masking feature for FreeRTOS porting, when ``configMAX_SYSCALL_INTERRUPT_PRIORITY >= 255``, it will use ``MSTATUS.MIE`` to do interrupt masking
  - Bugfix for UCOSII interrupt masking related API implementation, now optimize the implementation to use ``MSTATUS.MIE`` only to do interrupt masking
  - Bugfix for ThreadX idle task emulation in ``eclic_msip_handler`` task switch function, both ``mcause`` and ``msubm`` need to be saved and restored correctly.
  - Mention about other RTOSs Nuclei supported, but not in Nuclei SDK, see :ref:`design_rtos_others`
  - Add support for **ThreadX SMP** kernel support for both Nuclei RISC-V RV32 and RV64 CPU with ECLIC feature enabled.
  - Fix issue where ``tx_thread_run_count`` was not incremented during task switches and initial task creation in the ThreadX kernel.
  - Add ECLICv2 hardware context auto-save support for all RTOS including FreeRTOS, RT-Thread, ThreadX and UCOSII when ``ECLIC_HWCTX=1`` and ``XLCFG_ECLIC=2``
  - Fix FreeRTOS task switch ``xPortTaskSwitch`` function, interrupt should be disabled during task switch
  - Fix FreeRTOS timer setup ``vPortSetupTimerInterrupt`` call location in ``xPortStartScheduler`` function to ensure proper initialization order
  - Update RT-Thread interrupt handling to support ECLICv2 SUBM register handling with ``CSR_PUSHXSUBM`` when ``CFG_HAS_ECLICV2`` is defined
  - Rename ``__TEE_PRESENT`` to ``__SMODE_PRESENT`` in RT-Thread S-Mode implementation to accurately reflect S-Mode support without implying TEE functionality
  - Fix FreeRTOS tickless sleep implementation by moving ``__disable_irq()`` call to proper location in ``vPortSuppressTicksAndSleep`` function to ensure correct interrupt handling during sleep mode
  - Fix FreeRTOS port macro interrupt masking implementation in ``portmacro.h`` to ensure pending interrupts are properly handled after enabling interrupts, preventing assertion failures from executing code before interrupt response
  - Fix RT-Thread and UCOSII interrupt masking implementation in ``cpuport.c`` and ``os_cpu_port.h`` to add memory barriers after CSR operations, ensuring pending interrupts are properly handled after enabling interrupts
  - Fix FreeRTOS tickless sleep mode by removing unnecessary ``__FENCE_I()`` call in ``vPortSuppressTicksAndSleep`` function to avoid i-cache misses and reduce interrupt latency. The ``__RWMB()`` memory barrier is sufficient for proper interrupt enable propagation
  - Fix FreeRTOS tickless sleep elapsed time calculation in ``vPortSuppressTicksAndSleep`` function by changing ``>`` to ``>=`` comparison, which prevents bogus tick count when WFI wakes up but MTIME has not yet incremented, avoiding incorrect system tick advancement
  - Upgrade FreeRTOS to v11.2.0 and update porting layer to match new API requirements (critical nesting macros and recursive lock functions now accept core ID parameter for SMP systems)
  - Fix ThreadX ``tx_port.h`` interrupt disable/restore macros (``TX_DISABLE``/``TX_RESTORE``) by adding ``volatile`` keyword and ``memory`` clobber to inline assembly to prevent compiler reordering and ensure proper memory barrier semantics
  - Add memory barriers to ThreadX UP and SMP ports after interrupt control operations (such as ``__enable_irq()`` and ``CSR_MSTATUS`` access) to ensure proper synchronization and prevent potential compiler/CPU reordering issues
  - Fix ThreadX UP port context switch and IRQ scheduling in ``OS/ThreadX/ports/nuclei`` by swapping to the interrupt stack before ``PortThreadSwitch()``, restoring from ``_tx_thread_current_ptr``, tracking ``_tx_thread_system_state`` in ``irq_entry``, and adding IRQ-exit reschedule checks
  - Fix ThreadX SMP port ``PortThreadSwitch`` function by adding memory barriers (``__RWMB()``) around ECLIC IRQ priority changes and stack pointer swaps to ensure proper ordering of memory operations on Nuclei 1000 series out-of-order processors, preventing potential race conditions in multi-core task switching
  - Fix ThreadX SMP port time-slice processing to run on every tick interrupt, enable trap SP swap setup for the primary hart when ECLICv2 is present, and correct a ``==`` typo in the SMP force-unprotect path ``_tx_thread_smp_force_unprotect``
  - Fix ThreadX SMP port by introducing ``_tx_find_ready_thread`` for shared ready-thread selection in GCC/IAR startup and ``PortThreadSwitch``, using ``tx_thread_smp_core_control`` as the ready-thread claim flag
  - Fix ThreadX Nuclei port interrupt control and task switch ordering in ``port.c`` by preserving the previous ``MSTATUS.MIE`` state and adding ``__RWMB()`` barriers after interrupt priority restore and software interrupt clear
  - Replace the ThreadX SMP protection spinlock with a FIFO ticket lock in ``OS/ThreadX/ports_smp/nuclei/port.c`` and ``tx_port.h`` to improve fairness across CPUs and prevent slower harts from being starved by tight lock retry loops such as repeated ``tx_thread_identify()`` calls

* Build System

  - Add new ``APPDIRS`` variable to apply application-specific compilation flags only to specified source directories. When defined, ``APP_XXXFLAGS`` and ``APP_COMMON_FLAGS`` are applied only to source code in ``APPDIRS`` directories, enabling fine-grained control for profiling, coverage, and other app-specific optimizations. See :ref:`develop_buildsystem_var_appdirs` for details.
  - Add new ``n300e`` CPU core support in build system and npk.yml for evalsoc
  - Add ``-isystem=/include/libncrt`` for nuclei llvm toolchain when using libncrt_xxx library, but ``-isystem=`` feature is not
    the same as gcc, see report here https://github.com/llvm/llvm-project/pull/82084#discussion_r2387373311, so when you use libncrt library with llvm toolchain, the header file could be wrongly included using newlib ones
  - Recommend ``-fno-strict-aliasing`` as common compiler options should be passed, see :ref:`develop_buildsystem_var_common_flags`
  - Must pass ``-fomit-frame-pointer`` when using ``Zc`` extension to generate push/pop instructions, see https://github.com/riscvarchive/riscv-code-size-reduction/issues/194
  - Toolchain Terapines ZCC support is updated to match latest ZCC 4.1.7 release which is integrated with Nuclei Studio 2025.10
  - Nuclei **N100 series** CPU Core with **ECLIC** configured are supported, see :ref:`N100 support limitation <n100_support_limitation>`
  - Refactor evalsoc build system by splitting ``build.mk`` into modularized makefiles (``build.mk``, ``cpuconfig.mk``, ``qemu.mk``, ``xlmodel.mk``) for better maintainability, see :ref:`design_soc_evalsoc_build_modularization` for details
  - ``XLCFG_xxx`` for evalsoc will not be effective when ``cpufeature.mk`` are generated by ``nuclei_gen``, this is mainly used internally to quickly enable/disable certain cpu feature via make options
  - Refactor ``cpuconfig.mk`` to use a generic function mechanism for defining ``XLCFG_xxx`` variables with dependency support, allowing better management of CPU feature configurations and their interdependencies
  - Reorder include statements in ``Build/Makefile.conf`` to ensure proper variable dependency resolution between ``Makefile.soc`` and ``NMSIS/build.mk``, fixing issues with ``LDLIBS := -lm`` assignments
  - Add ``simulation.mk`` to evalsoc build system to support RTL simulation related make options, including a new ``SIMULATION_BSSZERO`` make variable to control whether BSS section is zeroed during startup.
  - Introduce new :ref:`develop_buildsystem_var_icount_opt` make variable in ``Makefile.base`` to provide flexible QEMU instruction count timing emulation control

* SoC

  - Implement ``__libc_init_array`` and ``__libc_fini_array`` in ``stubs.c`` for ``libncrt`` to support C++ constructors and GCOV coverage initialization
  - Only enable/disable L2 cache enable bit during pre-main initialization
  - Limit sPMP/sMPU entry numbers to 16 event PMP entries are 64 for evalsoc to match Nuclei CPU design
  - Optimize SMP bringup process, boot hart should wait for other harts software pending bit be set, mainly to be suitable
    for Nuclei Qemu 2025.10, the other harts run slow than main harts
  - Enable nuclei cpu model debug configuration generation using npk, which require Nuclei Studio and Model 2025.10 version, currently only non-smp debug is supported by Nuclei CPU Model
  - Enable ``IC_CANCEL_EN`` in mcache_ctl when I-Cache present by default to prevent I-cache pipeline stalls on branch misprediction
  - Optimize evalsoc startup code for n100 cpu since n100 dont have many cpu features, so many initialization can be simplified
  - Add ``__CPU_PA_SIZE`` macro to identify the Physical Address size (PASIZE).
  - Add ECLICv2 support with hardware context auto-save feature in evalsoc, including conditional compilation guards and ECLIC version definitions
  - Add ``XLCFG_ECLIC=2`` support in evalsoc to enable ECLICv2 configuration, see :ref:`design_soc_evalsoc_eclicv2`
  - Add ``nuclei_eclic`` configuration option in ``npk.yml`` to select ECLIC version (v1/v2) with conditional compilation flags for ECLICv2 features
  - Add ``XLCFG_ECC`` support in evalsoc to support different ECC error injection mode, see :ref:`design_soc_evalsoc_ecc`
  - Add ECLICv2 support in evalsoc interrupt context save/restore for S-Mode SUBM register handling when ``CFG_HAS_ECLICV2`` is defined in ``cpufeature.h``
  - Use ``IINFO_EnablePrefetchOverall()`` to enable prefetch overall by default in evalsoc.
  - Add ``__UMODE_PRESENT`` macro definition in ``evalsoc.h`` to indicate U-Mode support availability when ``PMP`` present
  - Update conditional compilation in ``system_evalsoc.h`` and ``startup_evalsoc.c`` to use ``__SMODE_PRESENT`` instead of ``__TEE_PRESENT``
  - Update ECLIC interrupt initialization comments in ``system_evalsoc.c`` to refer to S-Mode instead of TEE
  - Update CSR checking logic in ``system_evalsoc.c`` to check supervisor mode implementation via ``CSR_MISA`` instead of relying on TEE presence
  - Enhance evalsoc build system modularization with improved flexibility and reduced customer porting effort, see :ref:`design_soc_evalsoc_build_modularization` for details
  - Add ``eclic_hwctx`` hidden configuration option in evalsoc Common ``npk.yml`` to control ECLIC v2 hardware context auto-save/restore feature with conditional compilation flag ``ECLIC_HW_CTX_AUTO``
  - Update ``cpufeature.h`` to use a more systematic approach for defining CPU features based on ``XLCFG_xxx`` variables, with clear distinction between features enabled by default versus those disabled by default
  - Enable L2 Cache for evalsoc when L2 Cache present by default now, previous it is only enabled when ``SMP >= 2``
  - The ``nuclei_cache`` configuration option in ``SoC/evalsoc/Common/npk.yml`` is removed and will no longer be effective. L1/L2 Cache will be enabled by default when present, and CCM feature by default not present. To force enable CCM for evalsoc with non-nuclei_gen generated cpufeature.h, pass macro ``-DXLCFG_CCM=1`` in your compiler options.
  - Remove ``RUNMODE_IC_EN``, ``RUNMODE_DC_EN``, and ``RUNMODE_CCM_EN`` build configurations that were previously tied to ``nuclei_cache`` selections in ``SoC/evalsoc/Common/npk.yml``
  - Add conditional BSS initialization in ``startup_evalsoc.S`` based on ``CFG_SIMULATION_BSSZERO`` C macro to allow skipping BSS initialization during simulation
  - Add new ``get_system_clock()`` function in ``system_evalsoc.c`` to improve system clock frequency determination by checking performance counters(mcycle) availability, and update ``_premain_init()`` to use this new function
  - Add ``icount_opt`` configuration option in ``SoC/evalsoc/Board/nuclei_fpga_eval/npk.yml`` to support QEMU instruction count timing emulation with flexible shift options
  - Add fallback to ``CLINT_Interrupt_Init()`` in ``Interrupt_Init`` function when neither ECLIC nor PLIC is present in evalsoc
  - Add S-mode trap vector base address (``stvec``) initialization in ``ECLIC_Interrupt_Init()`` when ``__SMODE_PRESENT`` is defined to properly set up S-mode exception entry point
  - Update ``Exception_DumpFrame`` function signature in ``gd32vf103`` and ``gd32vw55x`` SoC to add ``mode`` parameter for indicating the privilege mode context, aligning with the ``evalsoc`` implementation
  - Rename ``msubm`` field to ``subm`` in ``EXC_Frame`` structure across ``evalsoc``, ``gd32vf103`` and ``gd32vw55x`` SoC to better reflect it represents SUBM CSR for both machine and supervisor modes
  - Update ``Exception_DumpFrame`` in ``evalsoc`` to always dump ``subm`` CSR regardless of privilege mode and simplify N100 IRQC detection logic
  - Update comments in ``EXC_Frame`` structure across all SoC implementations to indicate ``cause``, ``epc`` and ``subm`` fields apply to both machine/supervisor modes
  - Remove ``-fomit-frame-pointer -fno-shrink-wrap-separate`` flags for Zc extension from gd32vf103 and gd32vw55x SoC npk.yml files, these flags are now only applied in evalsoc

* Documentation

  - Update :ref:`design_rtos` to document common interrupt assignment for all RTOS ports (SysTimer for tick, SysTimer Software Interrupt for task switch) and memory barrier usage in RTOS ports
  - Fix typo ``reuqests`` to ``requires`` in ``app.rst``
  - Update ``rtos.rst`` to mention about recent bugfix for RTOS porting, and other RTOSes supported but not in Nuclei SDK
  - Update the expected output of ``cpuinfo`` in ``app.rst``
  - Update documentation about n100 with eclic is now supported in Nuclei SDK
  - Add ``demo_smpcc`` and ``demo_ecc`` application documentation in ``app.rst``
  - Update :ref:`design_app_demo_profiling` documentation in ``app.rst`` with detailed GCC and LLVM/Clang toolchain-specific instructions for profiling and coverage analysis, and command-line workflows using ``lcov``
  - Clarify :ref:`develop_buildsystem_var_stacksz` and :ref:`develop_buildsystem_var_heapsz` documentation in ``buildsystem.rst`` to explain the default ``evalsoc`` stack/heap layout, per-hart SMP stack reservation, and that ``HEAPSZ`` only controls the minimum linker reservation while the effective runtime heap is bounded by ``__heap_start`` and ``__heap_end``
  - Add warning note in :ref:`develop_buildsystem_var_semihost` about heap and stack collision risk when using semihosting with ``malloc``, due to newlib semihost ``_sbrk`` implementation assumes unlimited heap size
  - Update evalsoc.svd with more IREGION registers information, including IINFO, ECLIC, SMP, PLIC, Timer, and CIDU.

* Test

  - Update ``test/core/test_atomic.c`` to match the corrected AMO intrinsic semantics:
    the AMO API return value is now checked against the **original memory value**, and the
    **final memory content** is checked separately against the expected post-AMO result.
  - Add ThreadX UP and SMP regression test suites (``regression_up`` and ``regression_smp``) under
    ``test/threadx/`` to verify ThreadX kernel APIs, scheduling, and multi-core SMP synchronization on Nuclei RISC-V CPUs.

* Tools

  - Support conditional QEMU instruction count timing emulation option in ``nsdk_cli`` tools. If
    ``ICOUNT_OPT`` is set to empty in the build configuration, the ``-icount shift=0`` option
    will not be passed to QEMU.
  - Add ThreadX regression test configurations in ``nsdk_cli`` tools to automate executing the regression
    test suites.
  - Add ``SDK_APPDIRS_IGNORE`` environment variable support in ``nsdk_cli`` tools to specify
    ignored application directories via environment variable, merged with ``appdirs_ignore``
    from JSON config as a union.
  - Add ``demo_eclic_umode`` nsdk_cli run configuration for daily ci running
  - Support ``matrix`` field in ``appcfg`` or ``hwcfg`` for ``nsdk_bench.py``
  - Add a new utility script, ``gen_config.py``, to automate the generation of ``build_configs`` sections in nsdk_cli config file.
    This tool accelerates the development of test suites by producing diverse configuration sets. As an initial implementation,
    the ``build_configs`` section in ``nuclei_fpga_eval_ci_*zxinx*.json`` have been migrated to be generated by this script.
  - Add missing ``demo_profiling`` pass checker in nsdk cli configuration files
  - Add more ci jobs to cover zfinx/zdinx/zcmt usage and optimize ci jobs without download apt/pip package since bumped sdkbuild to 2025.10
  - ``nsdk_runcpu.py`` cpu json configuration now can add ``appdirs_ignore`` key to specified cases to be ignored, mainly introduced for n100 cpu, since many cases could not run on n100
  - Add n100 cpu nsdk_cli configurations for qemu and fpga benchmark
  - Add new ci configuration for ``demo_smpcc`` and ``demo_ecc`` daily ci running
  - Add ``check_cppbuild.sh`` to check the C++ compatibility of NMSIS Core header files and add the corresponding ci job.
  - Update test validation strings in application config files, replacing specific error messages like ``[ERROR]__TEE_PRESENT`` with generic ``must be defined`` strings for better consistency.
  - Move and enhance ``update_list_items`` function in ``nsdk_utils.py`` to merge unique elements from one list to another, and update ``dict_merge`` to handle merging of lists by combining unique elements using this function.
  - Remove ``appdirs_ignore`` key from ``finalruncfg`` in ``merge_app_hw_config`` function when the list is empty.
  - Add ``demo_backtrace`` to nsdk_cli CI test configurations for both baremetal and FPGA CI test suites
  - Enhance ``nsdk_cli`` tool result checking mechanism to support customizable validation steps and multi-line output verification.
  - Fix ``nsdk_bench.py`` and ``nsdk_execute.py`` to use ``dict_merge`` instead of ``dict.update`` for merging ``checks`` and ``run_config`` configuration, enabling case-level timeout without losing nested settings.
  - Fix resource leak, missing imports, unbound variables and mutable default arguments in nsdk_cli scripts.
  - Set hardware timeout to 360 seconds for ``whetstone`` and ``whetstone_v1.2`` benchmark tests in nsdk_cli configuration files to avoid timeout issues on hardware CI

* Components

  - Support ``libncrt`` library for profiling component by replacing POSIX I/O with ANSI C I/O, which also fixed header file conflict issues when using ``libncrt`` library such as ``STDCLIB=libncrt_small``
  - Add LLVM/Clang ``-coverage`` option support in ``gcov.c`` with comprehensive Doxygen-style documentation
  - Fix printf format specifiers in ``gcov.c`` and ``gprof.c`` for better portability
  - Enhance profiling component documentation with GCC/LLVM toolchain support matrix, usage guide and result analysis examples
  - Enhance ``Components/profiling/README.md`` with integration reminders and FAQ entries for common profiling/coverage issues, including limiting ``-pg``/``-coverage`` to target application sources, heap sizing considerations, standalone component reuse, console dump parsing via ``parse.py``, and troubleshooting dump corruption or ``_mcleanup: tos overflow`` errors
  - Improve profiling component ``_mcount`` function documentation in ``Components/profiling/gprof.c`` with detailed RISC-V calling convention explanation and LLVM bug workaround (https://github.com/llvm/llvm-project/issues/121103)

V0.8.1
------

This is release version of ``0.8.1`` of Nuclei SDK.

* Application

  - Remove ``-ffast-math`` for clang based toolchain since it is deprecated
  - Update ``demo_cache`` optimization level to ``-O2`` and update its doc
  - Fix ``demo_stack_check`` via modify evalsoc correct max exception number ``MAX_SYSTEM_EXCEPTION_NUM``
  - Fix freertos demo case build fail when SMP=2 passed
  - Fix CIDU/Vector/SMP information display in ``cpuinfo`` application

* NMSIS

  - Replace ``__ASSEMBLY__`` with ``__ASSEMBLER__`` to match with gcc predefined asm macro
  - Optimize ``__STATIC_FORCEINLINE`` to ``__STATIC_INLINE`` in NMSIS Core header files to avoid un-necessary inline to save code size
  - Bump NMSIS version to 1.4.1

* SoC

  - Update evalsoc linker script files to support RT-Thread v5.x
  - Update SConscript to support RT-Thread v5.x
  - Fix zcmt jvt section alignment and section name in evalsoc linker script files
  - Fix evalsoc stubs.c compile fail in RT-Thread
  - Fix evalsoc linker options in RT-Thread SConscript to fix link issue
  - Fix instruction fetch not updated via fence.i after text section copied to cached area when program run in flash download mode
  - Fix ``MAX_SYSTEM_EXCEPTION_NUM`` for evalsoc, it should be 26 not 19, which will fix ``demo_stack_check`` case

* OS

  - Add ilde task support in ThreadX when no thread is available, by default threadx dont have a idle task
  - Set threadx ``ra`` with proper routine when thread terminated

* Components

  - Fix profiling component to support gcc 14.x

* Tools

  - Update ``demo_pma`` case nsdk_cli checker to match its design
  - Add filter configuration feature in nsdk_cli tools, you can filter certain arches which you dont want to run via ``SDK_IGNORED_EXTS`` environment variable
  - Add filter configuration feature in nsdk_cli tools, you can allow only arches supported to run via ``SDK_SUPPORT_ARCH`` environment variable
  - Add full_norvv cpu json, and make it as default cpu configurations used by fpga benchmark

* Documentation

  - Fix build system :ref:`develop_buildsystem_var_core` support table format error

* Build System

  - Update to support Zcc version 4.1.2 and above as well as the new C library configuration


V0.8.0
------

.. note::

    - Please use ``Nuclei Studio 2025.02`` with v0.8.0 and later version.
    - Two new benchmark cases ``dhrystone_v2.2`` and ``whetstone_v1.2`` are added in this release.
    - In Nuclei Studio IDE, if you are importing this Nuclei SDK 0.8.0 as a NPK package, you will be able to see following versions in new project wizard:

      - **Dhrystone Benchmark, Version 2.1**: located in ``application/baremetal/benchmark/dhrystone``, previous existed version
      - **Whetstone Benchmark, Roy Longbottom Version**: located in ``application/baremetal/benchmark/whetstone``, previous existed version
      - **Dhrystone Benchmark, Version 2.2**: located in ``application/baremetal/benchmark/dhrystone_v2.2``, **new** introduced version
      - **Whetstone Benchmark, Netlib Version 1.2**: located in ``application/baremetal/benchmark/whetstone_v1.2``, **new** introduced version

This is release version ``0.8.0`` of Nuclei SDK.

* NMSIS

  - Fix wrong macro ``PLIC_GetThreshold`` & ``PLIC_GetThreshold_S`` implementation for ``core_feature_plic.h``
  - Add ``MTIME_SRW_CTRL`` bitfields in **SysTimer_Type** structure for ``core_feature_timer.h``
  - Optimize ECLIC API for better code performance in ``core_feature_eclic.h``
  - Add SSTC support in ``core_feature_timer.h``, a new macro called ``__SSTC_PRESENT`` is added
  - Update and add more CSR Union types
  - Add more CSR macros such shartid csr, worldguard csrs, and related csr bitfield macro
  - Add the ``BENCH_XLEN_MODE`` macro to enable more accurate cycle and HPM counter measurements for **RV32**,
    when ``BENCH_XLEN_MODE`` is enabled, the cycle/instret/time/hpm_counter will be 32 bits for rv32 and 64 bits for rv64.
  - Fix return type error of ``__get_hpm_counter``
  - Add new APIs to read ``cycle/instret/time/hpm_counter`` with ``XLEN`` bits:

    - ``unsigned long __read_cycle_csr()``
    - ``unsigned long __read_instret_csr()``
    - ``unsigned long __read_time_csr()``
    - ``unsigned long __read_hpm_counter(unsigned long idx)``
  - Fix ``__clear_core_irq_pending`` and ``__clear_core_irq_pending_s`` implementation in ``core_feature_base.h``
  - Fix ``__enable_sw_irq_s`` implementation in ``core_feature_base.h``
  - Add PMA(Physical Memory Attribute) APIs for managing attribute type(Device/Non-Cacheable/Cacheable) of memory regions when **__PMA_PRESENT=1**
  - Fix and update HPM v1 event macro due to Nuclei ISA documentation update in ``nmsis_bench.h``
  - Add new PMU v1 and v2 event macros in ``nmsis_bench.h``
  - Add ``flushpipe`` and ``fence`` in each ccm operation API in ``core_feature_cache.h``
  - Use ``1UL`` instead of ``1`` in NMSIS/Core header files to avoid left shift overflow issue

* Application

  - Add more application code compile check message for better example requirement explanation
  - Add :ref:`design_app_demo_sstc` to show how to SSTC(S-Mode timer interrupt extension)
  - Add :ref:`design_app_rtthread_demo_smode` to show how to run rt_thread in S-Mode, it will require TEE and PMP extension
  - Remove ``demo_spmp`` application due to hw ``sPMP`` upgraded to ``sMPU`` and no longer supported,
  - please use :ref:`design_app_demo_smpu` now.
  - Add ``-fno-tree-tail-merge`` compiler option for threadx RTOS example compiling, which is required for correct
  - compiling
  - Fix :ref:`design_app_demo_vnice` insufficient mask length when vlen > 128
  - Add more documentation for :ref:`design_app_demo_dsp` example
  - Optimize :ref:`design_app_smphello` spinlock usage and update doc for it
  - Optimize :ref:`design_app_demo_profiling` example execution speed on hw from about 5min to 30s by decease the loop count
  - Update :ref:`design_app_freertos_demo` example to use ``configTICK_TYPE_WIDTH_IN_BITS`` instead of ``configUSE_16_BIT_TICKS``
  - Add :ref:`design_app_demo_pma` case to show how to use PMA related API in ``core_feature_pma.h``
  - Add :ref:`design_app_demo_smode_plic` to show how to use PLIC in S-Mode, it will require PLIC and PMP extension
  - Increase freertos timer stack size from ``256`` to ``512`` due to timer task still generate vector instruction even with :ref:`AUTOVEC=0 <develop_buildsystem_var_autovec>`
  - Add two new benchmark cases :ref:`design_app_dhrystone_v2.2` and :ref:`design_app_whetstone_v1.2` which are the ones used in linux benchmark
  - Update Terapines ZCC dhrystone and coremark options for ZCC v4.0.0 and give better code size
  - ``-Ofast`` is deprecated in clang, use ``-O3 -ffast-math``

* SoC

  - Add more documentation about IAR compiler support and porting notes, especially the vector table alignment with the ``MTVT`` CSR.
  - Add ``nx1000/nx1000f/nx1000fd/ux1000/ux1000f/ux1000fd`` in supported CPU :ref:`develop_buildsystem_var_core` list
  - Only enable i/d cache when ecc not present in evalsoc startup asm code to avoid x-state propagation during rtl simulation
  - Fix ``#endif`` not placed correctly when XLCFG_TEE=1 and CODESIZE=1 in system_evalsoc.c
  - Only initialize ECLIC SMode related registers when TEE really present for evalsoc
  - Place default vector entry for vector_table_s when SSTC present for evalsoc
  - Add ``#define _DEFAULT_SOURCE`` in all SoC's newlibc stub implementation to use BSD Standard API when compiler c standard is not gnu c standard ``-std=gnu23``,
    such as ``-std=c23``, to fix compiler error ``error: implicit declaration of function 'TIMEVAL_TO_TIMESPEC' [-Wimplicit-function-declaration]``
  - Add ``__SMODE_PRESENT`` macro in ``evalsoc.h`` to represent s-mode present or not
  - Add support for smode clint and plic support for evalsoc
  - Add a README.md to introduce evalsoc reference implementation of NMSIS Device Templates in ``SoC/evalsoc/README.md``

* RTOS

  - Add S-Mode RT-Thread support which rely on TEE feature, SSTC feature is preferred
  - Update FreeRTOS port to use ``configTICK_TYPE_WIDTH_IN_BITS`` instead of ``configUSE_16_BIT_TICKS``
  - Cherry-pick a FreeRTOS incorrect error checking of prvCreateIdleTasks fix, see https://github.com/FreeRTOS/FreeRTOS-Kernel/commit/a49c35b5dc0f1f521eef3ef993d401af7f26f439
  - Add ThreadX module support for both RISC-V 32 and 64 bit
  - Add FreeRTOS lazy fp/vector registers save and restore support

* Build System

  - Add **COMPILE_PREFIX** support for :ref:`develop_buildsystem_var_toolchain` ``nuclei_llvm``, now both ``nuclei_llvm`` and ``nuclei_gnu`` support this variable, you can change it like this ``COMPILE_PREFIX=/path/to/newgcc/bin/riscv64-unknown-elf-`` when do make command
  - Add :ref:`develop_buildsystem_var_autovec` make variable, when **AUTOVEC=0**, it will disable auto vectorization as much as possible, this is useful for some application which require no auto vectorization
  - Add ``GDB_UPLOAD_EXTRA_CMDS`` make variable to execute extra commands after upload elf file to target
  - Add ``run_xlmodel`` make target for evalsoc to run Nuclei Near Cycle Model Simulation

* Tools

  - Add exclusive lock when program fpga for ``nsdk_cli`` tools
  - Update ``hpm_parse.py`` to match hpm v1 and v2 update

* Misc

  - Attach url of supply doc about debug with multiple FTDI devices in FAQ section

V0.7.1
------

This is release version ``0.7.1`` of Nuclei SDK.

* NMSIS

  - Fix Cache CCM related API compile fail using c++ compiler
  - **mfp16mode** csr is renamed to **mmisc_ctl1** due to hw changes
  - Update prebuilt NMSIS DSP/NN library to release 1.3.1

* SoC

  - Only call ``EnableSUCCM`` in ``_premain_init`` process when CCM present and S/U mode present defined in auto generated cpufeature.h

* Misc

  - Fix various typos found in source code and doc
  - Recommend evalsoc user to run :ref:`design_app_cpuinfo` to check cpu features it present
  - If you want to do openocd rtos aware debug, you need to follow note in commit b7ed34e96
  - Evalsoc uart eclic irq maybe not working due to different cpu configuration

V0.7.0
------

This is release version ``0.7.0`` of Nuclei SDK.


* Application

  - Add ``demo_plic`` case to show how to use PLIC related API in PLIC interrupt mode.
  - Add ``demo_clint_timer`` case to show how to use systimer in CLINT interrupt mode not ECLIC interrupt mode.
  - Update ``demo_pmp`` case to make it suitable for when PMP not present.
  - Change download mode from ``ddr`` to ``sram`` for smp and cache cases to be suitable for some custom soc sdk.

* NMSIS

  - Add more ECC related macros for ``milm_ctl/mdlm_ctl/mcache_ctl`` csr
  - Add more PLIC interrupt API in ``core_feature_plic.h``
  - Add more interrupt related API when in plic interrupt mode, see changes in ``core_feature_base.h``
  - Bump NMSIS version to 1.3.0 with updated NMSIS Core/DSP/NN header files and prebuilt library

* SoC

  - Add **Terapines ZCC NPK** support, require Nuclei Studio >= 2024.06
  - Merge newlib stub code from many files into one file called ``stubs.c`` for all SoC supported in Nuclei SDK
  - Enable I/D cache for evalsoc before data/bss initialization steps using ``cpufeature.h`` for faster data initialization
  - gd32vf103 default CORE name changed from ``n205`` to ``n203`` which are the same in software
  - gd32vw55x default CORE name changed from ``n307fd`` to ``n300fd`` which are the same in software
  - evalsoc default CORE name changed from ``n307fd`` to ``n300fd`` which are the same in software
  - Add plic interrupt and exception related handling code for evalsoc
  - Fix BPU is not enabled during startup for startup code for IAR compiler, which will increase performance of 600/900/1000 series a lot

* Build System

  - Introduce ``XLCFG_xxx`` make variable for evalsoc which is only internally used by Nuclei to overwrite default cpufeature.h macro definition, which will be useful for some applications such as demo_cidu, demo_cache, demo_spmp, demo_smpu and demo_smode_eclic
  - Introduce ``ECC_EN`` make variable for evalsoc which is only internally used by Nuclei to control whether ECC check is enabled or disabled.
  - Add core ``n200e/n202/n202e`` and remove ``n205/n205e/n305/n307/n307fd`` which can be replaced by ``n203/n203e/n300/n300f/n300fd``
  - Prebuilt IAR projects and workbench are updated due to evalsoc support changes for plic and clint interrupt modes.
  - Add ``SYSCLK`` make variable for manually set default SYSTEM_CLOCK macro in evalsoc, it is useful for ``CODESIZE=1`` case
  - Add ``QEMU_MC_EXTOPT`` make variable to pass extra Nuclei Qemu ``-M`` machine options for evalsoc.
  - Add ``QEMU_CPU_EXTOPT`` make variable to pass extra Nuclei Qemu ``-cpu`` cpu options for evalsoc.

V0.6.0
------

This is release version ``0.6.0`` of Nuclei SDK.

.. note::

   - Please use  **Nuclei Studio 2024.06** with this Nuclei SDK 0.6.0.
   - There are many changes in this release, so we decide to name it as 0.6.0, not 0.5.1
   - This version introduced **ThreadX and FreeRTOS-SMP support** for Nuclei RISC-V Processors.
   - This version introduced a ``profiling`` middleware and an example to show code coverage and profiling technology
     using gcov and gprof in **Nuclei Studio 2024.06**.
   - We introduced support for **Nuclei 100 series RISC-V CPU**, but in seperated Nuclei SDK branches called **master_n100** or **develop_n100**, see https://doc.nucleisys.com/nuclei_n100_sdk
   - This version introduced support for gd32vw55x chip and Nuclei DLink Board.
   - Better **Terapines ZCC** toolchain integrated in Nuclei SDK and Nuclei Studio, try ZStudio Lite version here https://www.terapines.com/products/
   - Better **IAR Workbench** support in Nuclei SDK, with Baremetal SMP and FreeRTOS SMP supported.

* Application

  - Add ThreadX RTOS example to show how to use ThreadX in SDK.
  - Add Nuclei 1000 series benchmark flags for benchmark examples.
  - Add ``demo_vnice`` example to show how to use Nuclei Vector NICE feature.
  - Add ``demo_profiling`` example to how to use gprof and gcov in Nuclei Studio.
  - Add ``smphello``, ``demo_cidu`` baremetal SMP examples in IAR workbench.
  - Add FreeRTOS ``smpdemo`` example to show how to use SMP version of FreeRTOS.
  - Optimize and fix ``cpuinfo`` example for better cpu feature dection.
  - Optimize benchmark gcc13 flags to provide better performance.
  - Fix wrong ipc calculating for benchmark examples.
  - Reset mcycle and minstret when read cycle or instret in benchmark examples.
  - Fix dhrystone strcmp_xlcz.S removed by make clean in windows.
  - Update benchmark flags for benchmark examples when compiled with Terapines ZCC Toolchain.
  - Fix ``lowpower`` example no need to use ``newlib_full`` library.

* NMSIS

  - Update many CSR structure defined in ``core_feature_base.h`` such as ``CSR_MCFGINFO_Type``, ``CSR_MDLMCTL_Type`` and ``CSR_MCACHECTL_Type`` etc.
  - Add ``__set_rv_cycle`` and ``__set_rv_instret`` API to set cycle and instret csr registers.
  - Add ``CSR_MTLBCFGINFO_Type`` CSR structure in ``core_feature_base.h``.
  - Fix protection type error in PMP/sPMP API.
  - Fix wrong CLIC_CLICINFO_VER_Msk and CLIC_CLICINFO_NUM_Msk macro value in ``core_feature_eclic.h``
  - Add ``__ROR64`` in ``core_compatiable.h``.
  - Add and update DSP intrinsic APIs in ``core_feature_dsp.h``.
  - Add and update Nuclei customized CSRs in ``riscv_encoding.h``.
  - Sync NMSIS DSP/NN library 1.2.1

* SoC

  - Redesign ``evalsoc`` reference SoC support software for better evalsoc and nuclei cpu support, see :ref:`design_soc_evalsoc_usage`
  - Remove ``-msave-restore`` in npk.yml to fix dhrystone benchmark value is low in Nuclei Studio issue.
  - No need to get system clock using ``get_cpu_freq`` for gd32vf103.
  - In npk.yml, when pass ``-isystem=`` should be changed to ``-isystem =`` as a workaround for Nuclei Studio to pass correct system include header.
  - Update standard c library and arch ext prompt for soc npk.yml for better hints.
  - Add ``gd32vf103c_dlink`` board support for Nuclei DLink development.
  - Fix non-ABS relocation R_RISCV_JAL against symbol '_start' fail for nuclei_llvm toolchain
  - Add Nuclei ``ux1000fd`` support in both NPK and Makefile based Build System.
  - Add support for **gd32vw55x** SoC which is Gigadevice new Nuclei RISC-V N300 Processor based WiFi MCU.
  - Add **SPLITMODE** support for **evalsoc** when evaluate NA class Core.
  - Allow custom linker script if npk variable ``linker_script`` is not empty.
  - Explicit declare asm function in gcc asm code if that part of code is a function, which is required by ``gprof`` plugin in Nuclei Studio.
  - Clear zc bit for non zc elf in mmsic_ctl csr for cases when cpu is not reset but zc bit is set before.
  - Only print CSR value when CSR is present during ``__premain_init`` for **evalsoc**.
  - Fix undefined symbol when link cpp for clang ``__eh_frame_start/__eh_frame_hdr_start/__eh_frame_end/__eh_frame_hdr_end``
  - Add **LDSPEC_EN**, **L2_EN** and **BPU_EN** for evalsoc in Makefile based build system to control
    load speculative, L2 cache and BPU enable or disable, which is only internally used.
  - Move eclic and interrupt and exception initialization from startup asm code into premain c code for evalsoc.
  - Optimize cpu startup when ECLIC not present it will not be initialized, which is helpful for CPU without ECLIC unit.
  - evalsoc ``SystemIRegionInfo`` variable is removed now, if you want to access to the base address of cpu internal device, you can use ``*_BASEADDR``,
    such as ``__CIDU_BASEADDR``.
  - Introduce an IAR startup asm code called ``IAR/startup.S`` for evalsoc to support SMP boot, and for SMP stack setup,
    different IAR linker script is required, see the iar linker script provided in ``smphello`` or ``freertos/smpdemo``.

* Build System

  - Now disassemble elf will show no alias instructions
  - Add ``u600*/u900*/ux1000fd`` into support CORE list
  - Update and optimize toolchain support for Terapines ZCC Toolchain, which can provide better performance
  - In ``Build/toolchain/nuclei_gnu.mk``, ``-mmemcpy-strategy=scalar`` option is replaced by ``-mstringop-strategy=scalar`` in official gcc 14, see
    https://gcc.gnu.org/git/?p=gcc.git;a=commit;h=4ae5a7336ac8e1ba57ee1e885b5b76ed86cdbfd5

* RTOS

  - Bump FreeRTOS Kernel to V11.1.0
  - Bump RTThread Nano to V3.1.5
  - Introduce FreeRTOS SMP support for Nuclei RISC-V CPU
  - Introduce Eclipse ThreadX v6.4.1 Support for Nuclei RISC-V CPU

* Misc

  - Add ``Zc/Zicond`` and ``1000`` series support in SDK CLI script used internally
  - Optimize gitlab ci jobs to speedup job execution time and better merge request pipeline check


V0.5.0
------

This is release version ``0.5.0`` of Nuclei SDK, please use it with `Nuclei Studio 2023.10`_ release.

.. note::

   - This 0.5.0 version is a big change version for Nuclei SDK, it now support `Nuclei Toolchain 2023.10`_,
     which have gnu toolchain and llvm toolchain in it, gcc version increased to gcc 13, and clang version
     used is clang 17. It will no longer support old gcc 10 version, since gcc and clang ``-march`` option
     changed a lot, such as b extension changed to ``_zba_zbb_zbc_zbs``.
   - This version also introduced other compiler support such as terapines zcc and IAR compiler.
     For terapines zcc compiler, please visit https://www.terapines.com/ to contact them for toolchain evaluation, pass ``TOOLCHAIN=terapines`` during make to select terapines zcc compiler.
     For IAR compiler, please visit https://www.iar.com/riscv for IAR workbench evaluation, we provided iar projects to take a try with it.
   - This version introduced libncrt v3.0.0 support, which split libncrt library into three parts, you need to take care when using newer toolchain.
   - This version removed demosoc support, please use evalsoc instead.
   - This version introduced qemu 8.0 support, old qemu will not be supported.
   - This version introduced Nuclei Studio 2023.10 support which introduced llvm toolchain support via npk, so it can only works with 2023.10 or later version.
   - This version required a lot of new npk features introduced in `Nuclei Studio 2023.10`_, so it can only be imported as npk package in `Nuclei Studio 2023.10`_ or later version.

* Application

  - Add cpuinfo case to dump nuclei cpu feature
  - Add stack check demo to demostrate nuclei stack check feature
  - Add support for gcc13/clang17/terapines/iar compiler
  - Fix missing break in ``__set_hpm_event`` function, take care if you are using this API.
  - For different compiler option support, we introduced ``toolchain_$(TOOLCHAIN).mk`` file to place toolchain specified options, see benchmark examples' Makefile
  - Optimize demo_cidu smp case
  - Optimize application code and makefile when port for clang, terapines zcc and iar compiler
  - Change :ref:`develop_buildsystem_var_archext` makefile comment for demo_dsp when using gcc 13
  - Auto choose proper CPU_SERIES and proper optimization flags for benchmark cases
  - Optimize whetstone cost to decrease execution time for better ci testing in qemu and fpga
  - Add Zc and Xxlcz extension optimization for coremark and dhrystone cases
  - Do specical adaption for demo_pmp/demo_spmp for iar compiler which require customized iar linker icf for this cases
  - Optimize benchmark flags when using gcc 13

* NMSIS

  - Add bench reset/sample/stop/stat and get usecyc/sumcyc/lpcnt APIs in NMSIS Core
  - Add more CSRs such as Zc/Stack Check in riscv_encoding.h
  - Rename NMSIS DSP/NN library name to match gcc 13 changes, eg. ``b -> zba_zbb_zbc_zbs``, so the library name changed a lot
  - Add IAR compiler support in NMSIS Core
  - No more bitmanip extension intrinsic header ``<rvintrin.h>`` for gcc13
  - Fix ``__RV_CLAMP`` macro and add ``__MACHINE/SUPERVISOR/USER_INTERRUPT`` macros
  - Add ``__get_hart_index`` and ``SysTimer_GetHartID`` and modify ``__get_hart_id`` API
  - In <Device.h>, we introduced ``__HARTID_OFFSET`` and ``__SYSTIMER_HARTID`` macro to represent timer hart index relation with cpu hartid for AMP SoC
  - Update NMSIS Core/DSP/NN header files to `NMSIS 1.2.0`_
  - Update NMSIS DSP/NN prebuilt library to v1.2.0, and added F16 prebuilt library

* SOC

  - **CAUTION**: Demosoc support is removed since evalsoc is the successor, please use **evalsoc** now.
  - Set **RUNMODE_CCM_EN** macro when **CCM_EN** make variable passed and allow ``__CCM_PRESENT`` overwrite by **RUNMODE_CCM_EN** macro
  - Enable ``__CIDU_PRESENT`` macro passed via compiler option
  - Update cpu startup asm code to fix clang compile issue such as STB_WEAK warning and non-ABS relocation error
  - Update cpu startup asm code to support zcmt jump table
  - Update gnu linker files to support zcmt extension
  - Update gnu linker files to fix 2 byte gap issue, and align section to 8bytes and reorg sections
  - Update openocd configuration files to support openocd new version
  - Make ``metal_tty_putc/getc`` with ``__USED`` attribute to avoid ``-flto`` build and link fail
  - Add startup and exception code and iar linker icf files for IAR compiler support
  - Add new macros ``__HARTID_OFFSET`` and ``__SYSTIMER_HARTID`` in evalsoc.h
  - Add **HARTID_OFFSET** make variable to control hartid offset for evalsoc
  - Boot hartid check no longer only compare lower 8bits for evalsoc
  - Currently IAR compiler support is only for single core support, smp support is not yet ready and need to use in IAR workbench
  - Update Nuclei Studio NPK files to support both gcc and llvm toolchain support, this require `Nuclei Studio 2023.10`_, which is incompatiable with previous IDE version.

* Build System

  - Fix semihost not working when link with semihost library
  - Add support for gcc 13, clang 17, terapines zcc toolchain using :ref:`develop_buildsystem_var_toolchain` make variable, eg. ``TOOLCHAIN=nuclei_gnu`` for gnu gcc toolchain, ``TOOLCHAIN=nuclei_llvm`` for llvm toolchain, ``TOOLCHAIN=terapines`` for terapines zcc toolchain
  - Add support for libncrt v3.0.0, which spilt libncrt into 3 parts, the c library part, fileops part, and heapops part, so :ref:`develop_buildsystem_var_ncrtheap` and :ref:`develop_buildsystem_var_ncrtio` makefile variable are added to support new version of libncrt, about upgrading libncrt, please check :ref:`develop_buildsystem_var_stdclib`
  - To support both gcc, clang, zcc, now we no longer use ``--specs=nano.specs`` like ``--specs=`` gcc only options, since clang don't support it, we directly link the required libraries according to the library type you want to use in Makefile, group all the required libraries using ``--start-group archives --end-group`` of linker option, see https://sourceware.org/binutils/docs/ld/Options.html, but when using Nuclei Studio, the Eclipse CDT based IDE didn't provided a good way to do library group, here is an issue tracking it, see https://github.com/eclipse-embed-cdt/eclipse-plugins/issues/592

    - And also now we defaultly enabled ``-nodefaultlibs`` option to not use any standard system libraries when linking, so we need to specify the system libraries we want to use during linking, which is the best way to support both gcc and clang toolchain.

  - When using libncrt library, this is no need to link with other libgcc library, c library or math library, such as gcc libgcc library(``-lgcc``), newlib c library(``-lc/-lc_nano``) and math library(``-lm``), the c and math features are also provided in libncrt library
  - When using Nuclei Studio with imported Nuclei SDK NPK package, you might meet with undefined reference issue during link
  - The use of :ref:`develop_buildsystem_var_archext` is changed for new toolchain, eg. you can't pass ``ARCH_EXT=bp`` to represent b/p extension, instead you need to pass ``ARCH_EXT=_zba_zbb_zbc_zbs_xxldspn1x``
  - Show CC/CXX/GDB when make showflags
  - Add u900 series cores support
  - No longer support gd32vf103 soc run on qemu
  - Add extra ``-fomit-frame-pointer -fno-shrink-wrap-separate`` options for Zc extension to enable zcmp instruction generation
  - Extra **CPU_SERIES** macro is passed such (200/300/600/900) during compiling for benchmark examples
  - When you want to select different nmsis library arch, please use :ref:`develop_buildsystem_var_nmsis_lib_arch` make variable, see demo_dsp as example

* Tools

  - A lot of changes mainly in nsdk cli configs have been made to remove support of demosoc, and change it to evalsoc
  - A lot of changes mainly in nsdk cli configs have been made to support newer :ref:`develop_buildsystem_var_archext` variable format
  - Add llvm ci related nsdk cli config files
  - Add Zc/Xxlcz fpga benchmark config files
  - Support qemu 8.0 in nsdk cli tools
  - Update configurations due to application adding and updating

* RTOS

  - Add freertos/ucosii/rtthread porting code for IAR compiler
  - Enable vector when startup new task for rtos for possible execute rvv related instruction exception

* Misc

  - Change gitlab ci to use `Nuclei Toolchain 2023.10`_
  - Add IAR workbench workspace and projects for evalsoc, so user can quickly evaluate IAR support in IAR workbench

V0.4.1
------

This is release version ``0.4.1`` of Nuclei SDK.

* Application

  - Add demo_cidu to demo cidu feature of Nuclei RISC-V Processor
  - Add demo_cache to demo ccm feature of Nuclei RISC-V Processor
  - Optimize demo_nice for rv64
  - Fix compile error when -Werror=shadow
  - Update helloworld and smphello due to mhartid changes

* NMSIS

  - Bump NMSIS to 1.1.1 release version, NMSIS DSP/NN prebuilt libraries are built with 1.1.1 release.
  - Add CIDU support via core_feature_cidu.h, and ``__CIDU_PRESENT`` macro is required in ``<Device>.h`` to represent CIDU present or not
  - Add macros of HPM m/s/u event enable, events type, events idx
  - Fix define error of HPM_INIT macro
  - Due to mhartid csr update for nuclei subsystem reference design, two new API added called ``__get_hart_id`` and ``__get_cluster_id``

    - mhartid csr is now used to present cluster id and hart id for nuclei subsystem reference design
    - bit 0-7 is used for hart id in current cluster
    - bit 8-15 is used for cluster id of current cluster
    - for normal nuclei riscv cpu design, the mhartid csr is used as usual, but in NMSIS Core, we only take
      lower 8bits in use cases like systimer, startup code to support nuclei subsystem

* Build System

  - Add semihost support in build system via SEMIHOST make variable, if SEMIHOST=1, will link semihost library, currently only works with newlibc library, not working with libncrt
  - Add support for compile cpp files with suffix like .cc or .CC
  - Remove ``--specs=nosys.specs`` compile options used during compiling, since we have implement almost all necessary newlibc stub functions, no need to link the nosys version, which will throw warning of link with empty newlibc stub functions.

* SoC

  - Fix missing definition of BOOT_HARTID in ``startup_demosoc.S``
  - Update demosoc and evalsoc interrupt id and handler definition for CIDU changes
  - Add ``__CIDU_PRESENT`` macro to control CIDU present or not in ``demosoc.h`` and ``evalsoc.h`` which is the ``<Device>.h``
  - Add uart status get and clear api for evalsoc and demosoc, which is used by cidu demo
  - Add semihost support for all SoCs, currently only works with newlib, ``SEMIHOST=1`` control semihost support
  - Update openocd configuration file to support semihosting feature
  - Add extra run/restart command for openocd debug configuration in smp debug in npk for Nuclei Studio
  - Update smp/boot flow to match mhartid csr update
  - **BOOT_HARTID** is the choosen boot hart id in current cluster, not the full mhartid register value, for example, it the mhartid csr register is 0x0101, and the **BOOT_HARTID** should be set to 1, if you want hart 1 to be boot hart
  - Update and add more newlib stub functions in demosoc/evalsoc/gd32vf103 SoC's newlibc stub implementation, since we are no longer compile with ``--specs=nosys.specs``

* CI

  - Add demo_cidu and demo_cache in ci configuration files, but expect it to run fail when run in qemu
  - Don't check certificate when download tool

* Tools

  - Modify openocd configuration file in nsdk_utils.oy support win32 now
  - Add new feature to generate cpu json when knowing cpu arch in nsdk_runcpu.py script
  - Add runresult_diff.py script to compare the difference of two runresult.xlsx.csvtable.json files, useful when
    do benchmark difference check
  - Add ``--uniqueid <id>`` option for nsdk cli tools

V0.4.0
------

This is release version ``0.4.0`` of Nuclei SDK.

* Application

  - Add :ref:`design_app_demo_pmp` application to demostrate pmp feature.
  - Add :ref:`design_app_demo_spmp` application to demostrate smode pmp feature, spmp is present when TEE feature is enabled.
  - Add :ref:`design_app_demo_smode_eclic` application to demonstrate ECLIC interrupt with TEE feature of Nuclei Processor.
  - Changed ``test/core`` test case due to ``EXC_Frame_Type`` struct member name changes.
  - Fix XS bit set bug in demo_nice application.
  - Add return value in smphello application.

* NMSIS

  - Add ``__CTZ`` count trailing zero API in core_compatiable.h
  - Add ``__switch_mode`` switch risc-v privilege mode API in core_feature_base.h
  - Add ``__enable_irq_s``, ``__disable_irq_s`` smode irq control(on/off) API in core_feature_base.h
  - Add ``__set_medeleg`` exception delegation API in core_feature_base.h
  - Update and add smode eclic related API in core_feature_eclic.h only present when **TEE_PRESENT=1**
  - Optimize APIs of PMP and add ``__set_PMPENTRYx`` and ``__get_PMPENTRYx`` API for easily PMP configuration in core_feature_pmp.h
  - Add spmp related APIs for smode pmp hardware feature when **__SPMP_PRESENT=1**
  - Add per-hart related APIs for systimer such as ``SysTimer_SetHartCompareValue``, ``SysTimer_SetHartSWIRQ`` and etc in core_feature_timer.h, this is mainly needed when configure timer in smode per hart
  - Add TEE related csr macros in riscv_encoding.h
  - Add iregion offset macros and N3/VP mask in riscv_encoding.h and use it in demosoc/evalsoc implementation.
  - Add ``ICachePresent/DCachePresent`` API
  - Don't sub extra cost for BENCH_xxx API
  - Update NMSIS Core/DSP/NN and prebuilt library to version 1.1.0

* Build System

  - Add ``intexc_<Device>_s.S`` asm file into compiling for evalsoc and demosoc
  - Show ``ARCH_EXT`` information when run make info
  - Don't specify elf filename when run gdb, only specify it when do load to avoid some gdb internal error
  - Add ``BOOT_HARTID`` and ``JTAGSN`` support, which need to be done in SoC support code and build system

* SoC

  - Add smode interrupt and exception handling framework for evalsoc and demosoc, for details see code changes.

    - A new section called ``.vector_s`` is added(required in linker script) to store smode vector table which is initialized in ``system_<Device>.c``
    - A new ``intexc_<Device>_s.S`` asm source file is added to handle s-mode interrupt and exception
    - A default smode exception register and handling framework is added in ``system_<Device>.c``
    - **API Changes**: ``Exception_DumpFrame`` parameters changed to add mode passing in ``system_<Device>.c/h``
    - **API Changes**: ``EXC_Frame_Type`` struct member mcause/mepc changed to cause/epc in ``system_<Device>.c/h``

  - Print ``\0`` instead of ``\r`` when do simulation exit for better integration in Nuclei Studio QEMU simulation.
  - Add ``clock`` stub function for libncrt library in demosoc/evalsoc/gd32vf103 SoC support software.
  - Add ``sram`` download mode for evalsoc/demosoc, for details directly check the linker script
  - Change default ``__ICACHE_PRESENT/__DCACHE_PRESENT`` to 1 for evalsoc/demosoc, when evalsoc/demosoc startup, it will
    enable i/d cache if it really present.
  - Update openocd configuration files to remove deprecated command which might not be support in future
  - Merge smp and single core openocd config into one configuration for evalsoc and demosoc
  - Add **BOOT_HARTID** support for evalsoc and demosoc, which is used to specify the boot hartid, used together with **SMP**
    can support SMP or AMP run mode
  - Add **JTAGSN** support to specify a unified hummingbird jtag debugger via ``adapter serial``
  - For AMP support, we can work together with Nuclei Linux SDK, see https://github.com/Nuclei-Software/nsdk_ampdemo
  - Add NPK support for SMP/AMP working mode, and sram download mode

* CI

  - Start to use Nuclei QEMU/Toolchain/OpenOCD 2022.12 in daily ci for gitlab runner

* Tools

  - Add ``httpserver.py`` tool to create a http server on selected folder, good to preview built documentation.
  - Fix many issues related to nsdk_cli scripts when integrated using fpga hardware ci flow.
  - Support extra parsing benchmark python script for nsdk_cli tools, see 5f546fa0
  - Add ``nsdk_runcpu.py`` tool to run fpga baremetal benchmark

* Documentation

  - Add ``make preview`` to preview build documentation.

V0.3.9
------

This is release version ``0.3.9`` of Nuclei SDK.

* Application

  - Add ``lowpower`` application to demonstrate low-power feature of Nuclei Processor.
  - Update ``demo_nice`` application due to RTL change in cpu.
  - Change dhrystone compiling options to match better with Nuclei CPU IP.

* NMSIS

  - Update riscv_encoding.h, a lot of changes in the CSRs and macros, VPU are added.
  - Add nmsis_bench.h, this header file will not be included in nmsis_core.h, if you want to
    use it, please directly include in your source code. It is used to help provide NMSIS
    benchmark and high performance monitor macro helpers.
  - Add hpm related API in core_feature_base.h
  - Add enable/disable vector API only when VPU available

* Build System

  - Fix upload program the pc is not set correctly to _start when cpu is reset in flash programming mode.
  - Add run_qemu_debug/run_xlspike_rbb/run_xlspike_openocd make targets

* SoC

  - Add npk support for smp, required to update ide plugin in Nuclei Studio 2022.04. And also a new version
    of qemu is required, if you want to run in qemu.
  - Add ``evalsoc`` in Nuclei SDK, ``evalsoc`` is a new evaluation SoC for Nuclei RISC-V Core, for next generation
    of cpu evaluation with iregion feature support. ``demosoc`` will be deprecated in future, when all our CPU IP
    provide iregion support.
  - **Important**: A lot of changes are made to linker script of SDK.

    - rodata are placed in data section for ilm/flash/ddrdownload mode, but placed in text section for flashxip download mode.
    - For ilm download mode, if you want to make the generated binary smaller, you can change REGION_ALIAS of DATA_LMA from ``ram`` to ``ilm``.
    - Add ``_text_lma/_text/_etext`` to replace ``_ilm_lma/_ilm/_eilm``, and startup code now using new ld symbols.
    - Use REGION_ALIAS to make linker script portable
    - Linker scripts of gd32vf103/evalsoc/demosoc are all changed.
  - FPU state are set to initial state when startup, not previous dirty state.
  - Vector are enabled and set to initial state when startup, when vector are enabled during compiling.
  - For latest version of Nuclei CPU IP, BPU cold init need many cycles, so we placed bpu enable before enter to main.


V0.3.8
------

This is release version ``0.3.8`` of Nuclei SDK.

* Application

  - Add ``smphello`` application to test baremetal smp support, this will do demonstration
    to boot default 2 core and each hart print hello world.


* NMSIS

  - Some macros used in NMSIS need to expose when DSP present
  - nmsis_core.h might be included twice, it might be included by <Device.h> and <riscv_math.h>


* Build

  - Add ``SYSCLK`` and ``CLKSRC`` make variable for gd32vf103 SoC to set system clock in hz and clock source, such as ``SYSCLK=72000000 CLKSRC=hxtal``
  - Exclude source files using ``EXCLUDE_SRCS`` make variable in Makefile
  - ``C_SRCS/ASM_SRCS/CXX_SRCS`` now support wildcard pattern
  - ``USB_DRV_SUPPORT`` in gd32vf103 is removed, new ``USB_DRIVER`` is introduced, ``USB_DRIVER=device/host/both`` to choose device, host or both driver code.
  - ``SMP``, ``HEAPSZ`` and ``STACKSZ`` make variable are introduced to control stack/heap
    size and smp cpu count used in SDK

* SoC

  - Add libncrt 2.0.0 support for demosoc and gd32vf103, libncrt stub functions need to be adapted, see 2e09b6b0 and 2e09b6b0
  - Fix ram size from 20K to 32K for gd32vf103v_eval and gd32vf103v_rvstar
  - Change demosoc eclic/timer baseaddr to support future cpu iregion feature, see eab28320d and 18109d04
  - Adapt system_gd32vf103.c to support control system clock in hz and clock source via macro **SYSTEM_CLOCK** and **CLOCK_USING_IRC8M** or **CLOCK_USING_HXTAL**
  - Merge various changes for gd32vf103 support from ``gsauthof@github``, see PR #37, #38, #40
  - Remove usb config header files and usb config source code for gd32vf103
  - Change gd32vf103 linker scripts to support ``HEAPSZ`` and ``STACKSZ``
  - Change demosoc linker scripts to support ``HEAPSZ``, ``STACKSZ`` and ``SMP``
  - Add baremetal SMP support for demosoc, user can pass ``SMP=2`` to build for 2 smp cpu.

* Tools

  - Record more flags in ``nsdk_report.py`` such as ``NUCLEI_SDK_ROOT``, ``OPENOCD_CFG`` and ``LINKER_SCRIPT``.
  - Fix nsdk_report.py generated runresult.xls file content is not correct when some application failed
  - Add benchmark c standard script in tools/misc/barebench
  - Change to support ``SMP`` variable

* OS

  - RT_HEAP_SIZE defined in cpuport.c is small, need to be 2048 for msh example when RT_USING_HEAP is enabled
  - Application can define RT_HEAP_SIZE in rtconfig.h to change the size

For detailed changes, please check commit histories since 0.3.7 release.


V0.3.7
------

This is release version ``0.3.7`` of Nuclei SDK.

* Application

  - **CAUTION**: Fix benchmark value not correct printed when print without float c library,
    which means the CSV printed value in previous release is not correct, please take care
  - Add **DHRY_MODE** variable to support different dhrystone run options in dhrystone benchmark, ``ground``, ``inline`` and ``best`` are supported

* NMSIS

  - Bump to v1.0.4
  - Add B-extension support for NMSIS
  - Fix various issues reported in github

* Build
  - add ``showflags`` target to show compiling information and flags
  - add ``showtoolver`` target to show tool version used

* SoC

  - Change all un-registered interrupt default handler to ``default_intexc_handler``, which means user need to register
    the interrupt handler using ``ECLIC_SetVector`` before enable it.
  - Add **RUNMODE** support only in ``demosoc``, internal usage
  - Add jlink debug configuration for gd32vf103 soc

* Tools

  - Update ``nsdk_report.py`` script to support generate benchmark run result in excel.
  - Add ``ncycm`` cycle model runner support in ``nsdk_bench.py``
  - Add ``nsdk_runner.py`` script for running directly on different fpga board with feature of programing fpga bitstream using vivado


For detailed changes, please check commit histories since 0.3.6 release.

V0.3.6
------

This is release version ``0.3.6`` of Nuclei SDK.

* Application

  - update coremark benchmark options for n900/nx900, which can provide better score number
  - benchmark value will be print in float even printf with float is not supported in c library
  - baremetal applications will exit with an return value in main

* NMSIS

  - add ``__CCM_PRESENT`` macro in NMSIS-Core, if CCM hardware unit is present in your CPU,
    ``__CCM_PRESENT`` macro need to be set to 1 in ``<Device>.h``
  - Fixed mtvec related api comment in ``core_feature_eclic.h``
  - Add safely write mtime/mtimecmp register for 32bit risc-v processor
  - rearrage #include header files for all NMSIS Core header files
  - removed some not good #pragma gcc diagnostic lines in ``nmsis_gcc.h``

* Build

  - Add experimental ``run_xlspike`` and ``run_qemu`` make target support
  - ``SIMU=xlspike`` or ``SIMU=qemu`` passed in make will auto exit xlspike/qemu if main function returned

* SoC

  - Add xlspike/qemu auto-exit support for gd32vf103 and demosoc, required next version after Nuclei QEMU 2022.01

For detailed changes, please check commit histories since 0.3.5 release.

V0.3.5
------

This is release version ``0.3.5`` of Nuclei SDK.

.. caution::

    - This version introduce a lot of new features, and required Nuclei GNU Toolchain 2022.01
    - If you want to import as NPK zip package into Nuclei Studio, 2022.01 version is required.
    - If you want to have smaller code size for Nuclei RISC-V 32bit processors, please define ``STDCLIB=libncrt_small``
      in your application Makefile, or change **STDCLIB** defined in ``Build/Makefile.base`` to make it available
      globally.


* Application

  - **DSP_ENABLE** and **VECTOR_ENABLE** are deprecated now in demo_dsp application, please use **ARCH_EXT** to replace it.
    ``ARCH_EXT=p`` equal to ``DSP_ENABLE=ON``, ``ARCH_EXT=v`` equal to ``VECTOR_ENABLE=ON``.
  - ``demo_dsp`` application no need to set include and libraries for NMSIS DSP library, just use ``NMSIS_LIB = nmsis_dsp`` to
    select NMSIS DSP library and set include directory.
  - Update coremark compile options for different Nuclei cpu series, currently
    900 series options and 200/300/600 series options are provided, and can be selected by ``CPU_SERIES``.

      - ``CPU_SERIES=900``: the compiler options for Nuclei 900 series will be selected.
      - otherwise, the compiler options for Nuclei 200/300/600 series will be selected, which is by default for 300
  - Fix ``whetstone`` application compiling issue when compiled with v extension present

* SoC

  - Provide correct gd32vf103.svd, the previous one content is messed up.
  - ``putchar/getchar`` newlib stub are required to be implemented for RT-Thread porting
  - Added support for newly introduced nuclei c runtime library(libncrt).
  - Rearrange stub function folder for gd32vf103 and demosoc to support
    different c runtime library.
  - A lot changes happened in link scripts under SoC folder
    - heap section is added for libncrt, size controlled by ``__HEAP_SIZE``
    - heap start and end ld symbols are ``__heap_start`` and ``__heap_end``
    - stub function ``sbrk`` now using new heap start and end ld symbols
    - tdata/tbss section is added for for libncrt, thread local storage supported
  - For **flash** download mode, vector table are now placed in ``.vtable`` section now instead of ``.vtable_ilm``,
    ``VECTOR_TABLE_REMAPPED`` macro is still required in **DOWNLOAD=flash** mode
  - flash program algo used in openocd for demosoc changed to nuspi, see changes in openocd_demosoc.cfg

* NMSIS

  - Update NMSIS Core/DSP/NN to version 1.0.3, see `NMSIS 1.0.3 Changelog`_
  - Update prebuilt NMSIS DSP/NN library to version 1.0.3 built by risc-v gcc 10.2
  - For NMSIS Core 1.0.3, no need to define ``__RISCV_FEATURE_DSP`` and ``__RISCV_FEATURE_VECTOR``
    for ``riscv_math.h`` now, it is now auto-defined in ``riscv_math_types.h``

* OS

  - Change RT-Thread porting to support libncrt and newlibc, mainly using putchar and getchar

* Build System

  - Introduce :ref:`develop_buildsystem_var_stdclib` makefile variable to support different c library.
  - **NEWLIB** and **PFLOAT** variable is deprecated in this release.
  - Introduce :ref:`develop_buildsystem_var_archext` makefile variable to support b/p/v extension.
  - Only link ``-lstdc++`` library when using **STDCLIB=newlib_xxx**
  - **RISCV_CMODEL** variable is added to choose code model, medlow or medany can be chosen,
    default is ``medlow`` for RV32 otherwise ``medany`` for RV64.
  - **RISCV_TUNE** variable is added to select riscv tune model, for Nuclei CPU, we added ``nuclei-200-series``,
    ``nuclei-300-series``, ``nuclei-600-series`` and ``nuclei-900-series`` in Nuclei RISC-V GNU toolchain >= 2021.12

* Contribution

  - Update contribution guide due to runtime library choices provided now.

* NPK

  - **newlibsel** configuration variable changed to **stdclib**, and is not compatiable.

    - **newlibsel=normal** change to **stdclib=newlib_full**
    - **newlibsel=nano_with_printfloat** changed to **stdclib=newlib_small**
    - **newlibsel=nano** changed to **stdclib=newlib_nano**
    - **stdclib** has more options, please see ``SoC/demosoc/Common/npk.yml``
    - **nuclei_archext** is added as new configuration variable, see ``SoC/demosoc/Common/npk.yml``

* tools

  - generate benchmark values in csv files when running nsdk_bench.py or nsdk_execute.py
  - fix xl_spike processes not really killed in linux environment when running nsdk_bench.py

For detailed changes, please check commit histories since 0.3.4 release.


V0.3.4
------

This is release version ``0.3.4`` of Nuclei SDK.

* CI

    - Fix gitlab ci fail during install required software

* Build System

    - build asm with -x assembler-with-cpp

* Tools

    - Fix ``tools/scripts/nsdk_cli/configs/nuclei_fpga_eval_ci_qemu.json`` description issue for dsp enabled build configs
    - Generate html report when run ``tools/scripts/nsdk_cli/nsdk_bench.py``
    - nsdk_builder.py: modify qemu select cpu args,change ``p`` to ``,ext=p``

* SoC

    - For demosoc, if you choose ilm and ddr download mode, then the data section's LMA is equal to VMA now, and there
      will be no data copy for data section, bss section still need to set to zero.
    - For demosoc, if you choose ilm and ddr download mode, The rodata section are now also placed in data section.

* NPK

    - add ``-x assembler-with-cpp`` in npk.yml for ssp


For detailed changes, please check commit histories since 0.3.3 release.


V0.3.3
------

This is release version ``0.3.3`` of Nuclei SDK.

* NPK

    - Fix NPK issues related to QEMU for demosoc and gd32vf103, and RTOS macro definitions in NPK
    - This SDK release required Nuclei Studio 2021.09-ENG1, 2021.08.18 build version

For detailed changes, please check commit histories since 0.3.2 release.

V0.3.2
------

This is release version ``0.3.2`` of Nuclei SDK.

* Build

    - **Important changes** about build system:

      - The SoC and RTOS related makefiles are moving to its own folder, and controlled By
        **build.mk** inside in in the SoC/<SOC> or OS/<RTOS> folders.
      - Middlware component build system is also available now, you can add you own middleware or library
        into ``Components`` folder, such as ``Components/tjpgd`` or ``Components/fatfs``, and you can include
        this component using make variable ``MIDDLEWARE`` in application Makefile, such as ``MIDDLEWARE := fatfs``,
        or ``MIDDLEWARE := tjpgd fatfs``.
      - Each middleware component folder should create a ``build.mk``, which is used to control
        the component build settings and source code management.
      - An extra ``DOWNLOAD_MODE_STRING`` macro is passed to represent the DOWNLOAD mode string.
      - In ``startup_<Device>.S`` now, we don't use ``DOWNLOAD_MODE`` to handle the vector table location, instead
        we defined a new macro called ``VECTOR_TABLE_REMAPPED`` to stand for whether the vector table's vma != lma.
        If ``VECTOR_TABLE_REMAPPED`` is defined, the vector table is placed in ``.vtable_ilm``, which means the vector
        table is placed in flash and copy to ilm when startup.
    - Change openocd ``--pipe`` option to ``-c "gdb_port pipe; log_output openocd.log"``
    - Remove ``-ex "monitor flash protect 0 0 last off"`` when upload or debug program to avoid error
      when openocd configuration file didn't configure a flash
    - Add ``cleanall`` target in **<NUCLEI_SDK_ROOT>/Makefile**, you can clean all the applications
      defined by ``EXTRA_APP_ROOTDIRS`` variable
    - Fix ``size`` target of build system

* Tools

    - Add ``nsdk_cli`` tools in Nuclei SDK which support run applications

      - **tools/scripts/nsdk_cli/requirements.txt**: python module requirement file
      - **tools/scripts/nsdk_cli/configs**: sample configurations used by scripts below
      - **tools/scripts/nsdk_cli/nsdk_bench.py**: nsdk bench runner script
      - **tools/scripts/nsdk_cli/nsdk_execute.py**: nsdk execute runner script

* SoC

    - Add general bit operations and memory access APIs in ``<Device>.h``, eg. ``_REG32(p, i)``, ``FLIP_BIT(regval, bitofs)``
    - ``DOWNLOAD_MODE_xxx`` macros are now placed in ``<Device>.h``, which is removed from ``riscv_encoding.h``, user can define
      different ``DOWNLOAD_MODE_xxx`` according to its device/board settings.
    - ``DOWNLOAD_MODE_STRING`` are now used to show the download mode string, which should be passed eg. ``-DOWNLOAD_MODE_STRING=\"flash\"``,
      it is used in ``system_<Device>.c``
    - ``DOWNLOAD_MODE_xxx`` now is used in ``startup_<Device>.S`` to control the vector table location,
      instead a new macro called ``VECTOR_TABLE_REMAPPED`` is used, and it should be defined in ``SoC/<SOC>/build.mk``
      if the vector table's LMA and VMA are different.

* NMSIS

    - Bump NMSIS to version 1.0.2

* OS

    - Fix OS task switch bug in RT-Thread

V0.3.1
------

This is official version ``0.3.1`` of Nuclei SDK.

.. caution::

    - We are using ``demosoc`` to represent the Nuclei Evaluation SoC for customer to replace the old name ``hbird``.
    - The ``hbird`` SoC is renamed to ``demosoc``, so the ``SoC/hbird`` folder is renamed to ``SoC/demosoc``,
      and the ``SoC/hbird/Board/hbird_eval`` is renamed to ``SoC/demosoc/Board/nuclei_fpga_eval``.

* SoC

    - board: Add support for TTGO T-Display-GD32, contributed by `tuupola`_
    - Add definitions for the Interface Association Descriptor of USB for GD32VF103, contributed by `michahoiting`_.
    - **IMPORTANT**: ``hbird`` SoC is renamed to ``demosoc``, and ``hbird_eval`` is renamed to ``nuclei_fpga_eval``

      - Please use ``SOC=demosoc BOARD=nuclei_fpga_eval`` to replace ``SOC=hbird BOARD=hbird_eval``
      - The changes are done to not using the name already used in opensource Hummingbird E203 SoC.
      - Now ``demosoc`` is used to represent the Nuclei Demo SoC for evaluation on Nuclei FPGA evaluation Board(MCU200T/DDR200T)

* Documentation

    - Update ``msh`` application documentation
    - Add basic documentation for **TTGO T-Display-GD32**
    - Add Platformio user guide(written in Chinese) link in get started guide contributed by Maker Young

* Application

    - Increase idle and finsh thread stack for RT-Thread, due to stack size is not enough for RISC-V 64bit
    - Set rt-thread example tick hz to 100, and ucosii example tick hz to 50

* Build

    - Format Makefile space to tab
    - Add $(TARGET).dasm into clean targets which are missing before

* Code style

    - Format source files located in application, OS, SoC, test using astyle tool

V0.3.0
------

This is official version ``0.3.0`` of Nuclei SDK.

* SoC

    - Add more newlib stub functions for all SoC support packages
    - Dump extra csr ``mdcause`` in default exception handler for hbird
    - Add Sipeed Longan Nano as new supported board
    - Add **gd32vf103c_longan_nano** board support, contributed by `tuupola`_ and `RomanBuchert`_

* Documentation

    - Add ``demo_nice`` application documentation
    - Add ``msh`` application documentation
    - Update get started guide
    - Add **gd32vf103c_longan_nano** board Documentation
    - Update board documentation structure levels

* Application

    - Cleanup unused comments in dhrystone
    - Add new ``demo_nice`` application to show Nuclei NICE feature
    - Add new ``msh`` application to show RT-Thread MSH shell component usage

* NMSIS

    - Fix typo in CLICINFO_Type._reserved0 bits
    - Fix ``__STRBT``, ``__STRHT``, ``__STRT`` and ``__USAT`` macros

* OS

    - Add ``msh`` component source code into RT-Thread RTOS source code
    - Add ``rt_hw_console_getchar`` implementation

* Build

    - Add ``setup.ps1`` for setting up environment in windows powershell

V0.2.9
------

This is official version ``0.2.9`` of Nuclei SDK.

* SoC

    - Remove ``ftdi_device_desc "Dual RS232-HS"`` line in openocd configuration.

      .. note::

         Newer version of RVSTAR and Hummingbird Debugger have changed the FTDI description
         from "Dual RS232-HS" to "USB <-> JTAG-DEBUGGER", to be back-compatiable with older
         version, we just removed this ``ftdi_device_desc "Dual RS232-HS"`` line.
         If you want to select specified JTAG, you can add this ``ftdi_device_desc`` according
         to your description.

    - Fix typos in **system_<Device>.c**
    - Fix gpio driver implementation bugs of hbird
    - Enable more CSR(micfg_info, mdcfg_info, mcfg_info) show in gdb debug

* Documentation

    - Add more faqs

* Build System

    - Remove unnecessary upload gdb command
    - Remove upload successfully message for ``make upload``


V0.2.8
------

This is the official release version ``0.2.8`` of Nuclei SDK.

* SoC

    - Fixed implementation for ``_read`` newlib stub function, now scanf
      can be used correctly for both gd32vf103 and hbird SoCs.

* Misc

    - Update platformio package json file according to latest platformio requirements


V0.2.7
------

This is the official release version ``0.2.7`` of Nuclei SDK.

* OS

    - Fix OS portable code, configKERNEL_INTERRUPT_PRIORITY should
      set to default 0, not 1. 0 is the lowest abs interrupt level.

* Application

    - Fix configKERNEL_INTERRUPT_PRIORITY in FreeRTOSConfig.h to 0

* NMSIS

    - Change timer abs irq level setting in function SysTick_Config from 1 to 0


V0.2.6
------

This is the official release version ``0.2.6`` of Nuclei SDK.

* Application

    - Fix typo in rtthread demo code
    - Update helloworld application to parse vector extension

* NMSIS

    - Update NMSIS DSP and NN library built using NMSIS commit 3d9d40ff

* Documentation

    - Update quick startup nuclei tool setup section
    - Update build system documentation
    - Fix typo in application documentation

V0.2.5
------

This is the official release version ``0.2.5`` of Nuclei SDK.

This following changes are maded since ``0.2.5-RC1``.

* SoC

  - For **SOC=hbird**, in function ``_premain_init`` of ``system_hbird.c``, cache will be enable in following cases:

    - If ``__ICACHE_PRESENT`` is set to 1 in ``hbird.h``, I-CACHE will be enabled
    - If ``__DCACHE_PRESENT`` is set to 1 in ``hbird.h``, D-CACHE will be enabled

* Documentation

  - Fix several invalid cross reference links

* NMSIS

  - Update and use NMSIS 1.0.1


V0.2.5-RC1
----------

This is release ``0.2.5-RC1`` of Nuclei SDK.

* Documentation

  - Fix invalid links used in this documentation
  - Rename `RVStar` to `RV-STAR` to keep alignment in documentation

* NMSIS

  - Update and use NMSIS 1.0.1-RC1
  - Add NMSIS-DSP and NMSIS-NN library for RISC-V 32bit and 64bit
  - Both RISC-V 32bit and 64bit DSP instructions are supported

* SoC

  - All startup and system init code are adapted to match design changes of NMSIS-1.0.1-RC1

    - `_init` and `_fini` are deprecated for startup code, now please use `_premain_init` and `_postmain_fini` instead
    - Add `DDR` download mode for Hummingbird SoC, which downloaded program into DDR and execute in DDR


V0.2.4
------

This is release ``0.2.4`` of Nuclei SDK.

* Application

  - Upgrade the ``demo_dsp`` application to a more complicated one, and by default,
    ``DSP_ENABLE`` is changed from ``OFF`` to ``ON``, optimization level changed from
    ``O2`` to no optimization.

* SoC

  - Update openocd configuration file for Hummingbird FPGA evaluation board,
    If you want to use ``2-wire`` mode of JTAG, please change ``ftdi_oscan1_mode off``
    in ``openocd_hbird.cfg`` to ``ftdi_oscan1_mode on``.
  - Add ``delay_1ms`` function in all supported SoC platforms
  - Fix bugs found in uart and gpio drivers in hbird SoC
  - Move ``srodata`` after ``sdata`` for ILM linker script
  - Change bool to BOOL to avoid cpp compiling error in gd32vf103
  - Fix ``adc_mode_config`` function in gd32vf103 SoC

* Build System

  - Add **GDB_PORT** variable in build system, which is used to specify the gdb port
    of openocd and gdb when running ``run_openocd`` and ``run_gdb`` targets
  - Add Nuclei N/NX/UX 600 series core configurations into *Makefile.core*
  - Add -lstdc++ library for cpp application
  - Generate hex output for dasm target
  - Optimize Makefile to support MACOS


V0.2.3
------

This is release ``0.2.3`` of Nuclei SDK.

* OS

  - Add **RT-Thread 3.1.3** as a new RTOS service of Nuclei SDK, the kernel source
    code is from RT-Thread Nano project.
  - Update UCOSII source code from version ``V2.91`` to ``V2.93``
  - The source code of UCOSII is fetched from https://github.com/SiliconLabs/uC-OS2/
  - **Warning**: Now for UCOSII application development, the ``app_cfg.h``, ``os_cfg.h``
    and ``app_hooks.c`` are required, which can be also found in
    https://github.com/SiliconLabs/uC-OS2/tree/master/Cfg/Template

* Application

  - Add **RT-Thread** demo application.
  - Don't use the ``get_cpu_freq`` function in application code, which currently is only
    for internal usage, and not all SoC implementations are required to provide this function.
  - Use ``SystemCoreClock`` to get the CPU frequency instead of using ``get_cpu_freq()`` in
    ``whetstone`` application.
  - Update UCOSII applications due to UCOSII version upgrade, and application development
    for UCOSII also required little changes, please refer to :ref:`design_rtos_ucosii`
  - Fix ``time_in_secs`` function error in ``coremark``, and cleanup ``coremark`` application.

* Documentation

  - Add documentation about RT-Thread and its application development.
  - Update documentation about UCOSII and its application development.
  - Update ``coremark`` application documentation.

* Build System

  - Add build system support for RT-Thread support.
  - Build system is updated due to UCOSII version upgrade, the ``OS/UCOSII/cfg`` folder
    no longer existed, so no need to include it.

* SoC

  - Update SoC startup and linkscript files to support RT-Thread

* Misc

  - Add ``SConscript`` file in Nuclei SDK root, this file is used by RT-Thread package.

V0.2.2
------

This is release ``0.2.2`` of Nuclei SDK.

* OS

  - Update UCOSII portable code
  - Now both FreeRTOS and UCOSII are using similar portable code,
    which both use ``SysTimer Interrupt`` and ``SysTimer Software Interrupt``.

* Documentation

  - Update documentation about RTOS

V0.2.1
------

This is release ``0.2.1`` of Nuclei SDK.

* Build System

  - Add extra linker options ``-u _isatty -u _write -u _sbrk -u _read -u _close -u _fstat -u _lseek``
    in Makefile.conf to make sure if you pass extra ``-flto`` compile option, link phase will not fail

* Documentation

  - Add documentation about how to optimize for code size in application development, using ``demo_eclic``
    as example.

* OS

  - Update FreeRTOS to version V10.3.1
  - Update FreeRTOS portable code

* NMSIS

  - Update NMSIS to release ``v1.0.0-beta1``


V0.2.0-alpha
------------

This is release ``0.2.0-alpha`` of Nuclei SDK.

* Documentation

  - Initial verison of Nuclei SDK documentation
  - Update Nuclei-SDK README.md

* Application

  - Add ``demo_eclic`` application
  - Add ``demo_dsp`` application
  - ``timer_test`` application renamed to ``demo_timer``

* Build System

  - Add comments for build System
  - Small bug fixes

* **NMSIS**

  - Change ``NMSIS/Include`` to ``NMSIS/Core/Include``
  - Add ``NMSIS/DSP`` and ``NMSIS/NN`` header files
  - Add **NMSIS-DSP** and **NMSIS-NN** pre-built libraries


V0.1.1
------

This is release ``0.1.1`` of Nuclei SDK.

Here are the main features of this release:

* Support Windows and Linux development in command line using Make

* Support development using PlatformIO, see https://github.com/Nuclei-Software/platform-nuclei

* Support Humming Bird FPGA evaluation Board and GD32VF103 boards

  - The **Humming Bird FPGA evaluation Board** is used to run evaluation FPGA bitstream
    of Nuclei N200, N300, N600 and NX600 processor cores
  - The **GD32VF103 boards** are running using a real MCU from Gigadevice which is using
    Nuclei N200 RISC-V processor core

* Support different download modes flashxip, ilm, flash for our FPGA evaluation board


.. _Nuclei-SDK: https://github.com/Nuclei-Software/nuclei-sdk
.. _tuupola: https://github.com/tuupola
.. _RomanBuchert: https://github.com/RomanBuchert
.. _michahoiting: https://github.com/michahoiting
.. _NMSIS 1.0.3 Changelog: https://doc.nucleisys.com/nmsis/changelog.html#v1-0-3
.. _Nuclei Studio 2023.10: https://github.com/Nuclei-Software/nuclei-studio/releases/tag/2023.10
.. _Nuclei Toolchain 2023.10: https://github.com/riscv-mcu/riscv-gnu-toolchain/releases/tag/nuclei-2023.10
.. _NMSIS 1.2.0: https://github.com/Nuclei-Software/NMSIS/releases/tag/1.2.0
