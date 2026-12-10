# ThreadX module manager demo

ThreadX module manager + loadable module demo: the manager memory-loads the module
image placed at `0xA0400000`, starts it, lets it run, then stops/unloads it and
in-place loads it again.

This directory contains two independent builds:

| directory | contents | output |
|---|---|---|
| `module_manager/` | resident kernel using the ThreadX module manager port | `threadx_module_manager.elf` |
| `module_sample/` | the loadable module, linked at `0xA0400000` | `threadx_module_sample.<CONFIG_TAG>.elf` / `.bin` |

`CONFIG_TAG` is `<RISCV_ARCH>_<RISCV_ABI>_<up|smpN>`, for example
`rv64imafdc_lp64d_up` or `rv32imafdc_ilp32d_smp4`. Every configuration keeps its
own artefacts (objects live in `_obj/<CONFIG_TAG>/`, never inside the shared
`OS/ThreadX` tree); `make bin` additionally publishes the current configuration's
`.bin` under the fixed name `threadx_module_sample.bin`, which is what the manager
and QEMU load.

## Quick start

Run from this directory (`module_manager` paths below assume you are there):

~~~shell
cd test/threadx/demo_module/module_manager

make CORE=nx900fd clean cleanmodule     # clean manager and module sample
make CORE=nx900fd module all            # module sample first, then the manager
make CORE=nx900fd run_qemu              # or run_qemu_debug for a gdb session
~~~

`clean` has to be one of the goals: the SDK refuses to build into an object
directory that was created with a different configuration ("Build configuration
changed since last build"). `module` rebuilds the module sample with the same
`RISCV_ARCH` / `RISCV_ABI` / `SMP` as the manager, so both agree on the ThreadX
control block layout.

Expected output (QEMU, `DOWNLOAD=ddr` is the default for this demo). QEMU runs with
`-icount shift=0`, so allow 10-20 s before the first line shows up, and the
counter values depend on how long it has been running:

~~~text
Memory loaded module executed, thread_6_counter 26!
Hello world from the module manager demo 0, thread_6_counter 0!
Hello world from the module manager demo 1, thread_6_counter 3!
...
~~~

## Configuration

- requires ECLIC, SysTimer and SMP-capable coherency (`XLCFG_SMPCC`);
- `DOWNLOAD=ddr` by default (the manager is memory hungry), pass `DOWNLOAD=ilm`
  only if your layout fits;
- `CORE=nx900fd` (RV64) or `CORE=n900fd` (RV32), `SMP=1/2/4`;
- `make ... help` lists all targets.

## Run every configuration

~~~shell
./test/threadx/run_qemu_matrix.sh --app demo_module
~~~

Builds and runs RV32/RV64 x SMP1/2/4 x execution-profile on/off on QEMU and writes
a report containing the exact make command and an output excerpt for every case.

## Debugging

See [DEBUGGING.md](DEBUGGING.md) for the gdb walkthrough, the `add-symbol-file`
recipe for the loadable module, and the two Nuclei Studio launch configurations
in `module_manager/`.
