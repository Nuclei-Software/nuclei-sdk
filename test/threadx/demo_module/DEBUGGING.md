# Debugging the module manager demo

Two binaries are involved, and the module one moves at runtime, so gdb needs an
extra step:

| binary | file |
|---|---|
| module manager (resident kernel) | `threadx_module_manager.elf` |
| loadable module | `threadx_module_sample.<CONFIG_TAG>.elf` |

Paths below are relative to the SDK root unless a shell block says otherwise; the
`make` targets are run from `test/threadx/demo_module/module_manager`.

## Build layout

- objects live in `module_sample/_obj/<CONFIG_TAG>/`, never in the shared
  `OS/ThreadX` tree;
- `.elf` / `.bin` are configuration tagged, `make bin` also publishes the fixed
  name `threadx_module_sample.bin` that the manager and QEMU load;
- `make clean` removes `_obj/`, all tagged artefacts and the published `.bin`;
- `make -C ../module_sample info` prints the exact names of the current build:

~~~text
Current Configuration: RISCV_ARCH=rv64imafdc RISCV_ABI=lp64d SMP=1 OBJDIR=_obj/rv64imafdc_lp64d_up ELF=threadx_module_sample.rv64imafdc_lp64d_up.elf
~~~

## Build

~~~shell
cd test/threadx/demo_module/module_manager
make CORE=nx900fd clean cleanmodule     # manager + module sample
make CORE=nx900fd module all            # module sample first, then the manager
~~~

## Start QEMU and wait for gdb

~~~shell
make CORE=nx900fd run_qemu_debug
"Run program threadx_module_manager.elf on qemu-system-riscv64, and waiting for gdb connection on port 3333"
"Then you can open a new terminal in the same directory and run make target: run_gdb to connect to this gdb connection"
qemu-system-riscv64 -M nuclei_evalsoc,download=ddr -cpu nuclei-nx900fd,ext= -device loader,file=../module_sample/threadx_module_sample.bin,addr=0xA0400000 -smp 1 -icount shift=0 -nodefaults -nographic -serial stdio -kernel threadx_module_manager.elf -S -gdb tcp::3333
GDB Server listening on: 'tcp::3333'...
~~~

## Load the module symbols

The manager copies the module to a fresh instance at runtime, so its symbols have
to be loaded at the runtime base. `.text` does **not** start at
`txm_module_instance_code_start`: `.preamble` comes first, so the `.text` address is

~~~text
txm_module_instance_code_start + (.text VMA - .preamble VMA)
~~~

`0x80` in the current RV64 build - check it for your own build:

~~~shell
riscv64-unknown-elf-objdump -h threadx_module_sample.<CONFIG_TAG>.elf | grep -E '.preamble|.text'
~~~

Inside gdb, the expression form avoids copying numbers by hand:

~~~shell
add-symbol-file test/threadx/demo_module/module_sample/threadx_module_sample.rv64imafdc_lp64d_up.elf \
    -s .text (my_module.txm_module_instance_code_start + 0x80) \
    -s .bss  my_module.txm_module_instance_module_data_base_address
~~~

From the `module_manager` directory (where `make run_gdb` starts gdb) the same is:

~~~shell
add-symbol-file ../module_sample/threadx_module_sample.rv64imafdc_lp64d_up.elf \
    -s .text (my_module.txm_module_instance_code_start + 0x80) \
    -s .bss  my_module.txm_module_instance_module_data_base_address
~~~

## Full gdb session

The transcript below was captured from a `CORE=nx900fd` (RV64, UP) build. The
addresses are only valid for that exact build, the commands are not.

~~~shell
(gdb) target remote :3333

(gdb) b sample_threadx_module_manager.c:109
Breakpoint 1 at 0xa0000700: file sample_threadx_module_manager.c, line 109.
(gdb) c
Breakpoint 1, module_manager_entry (thread_input=<optimized out>) at sample_threadx_module_manager.c:109
109         txm_module_manager_external_memory_enable(&my_module, (void *) 0xA0500000, 128, ...);

# runtime bases of the loaded module
(gdb) p /x my_module.txm_module_instance_code_start
$1 = 0xa8002ff8
(gdb) p /x my_module.txm_module_instance_module_data_base_address
$2 = 0xa8005480

(gdb) del
(gdb) add-symbol-file ../module_sample/threadx_module_sample.rv64imafdc_lp64d_up.elf \
        -s .text 0xa8003078 -s .bss 0xa8005480
add symbol table from file "../module_sample/threadx_module_sample.rv64imafdc_lp64d_up.elf" at
        .text_addr = 0xa8003078
        .bss_addr = 0xa8005480

(gdb) b _txm_module_thread_shell_entry
Breakpoint 2 at 0xa8004048: file ../../../../OS/ThreadX/ports/nuclei/module_lib/src/txm_module_thread_shell_entry.c, line 156.
(gdb) c
Breakpoint 2, _txm_module_thread_shell_entry (thread_ptr=0xa8016470, thread_info=...) at ../../../../OS/ThreadX/ports/nuclei/module_lib/src/txm_module_thread_shell_entry.c:156
156     {
~~~

Cross-check of those numbers for this build:

~~~text
objdump -h : .preamble VMA 0xa0400000 (0x80 bytes), .text VMA 0xa0400080
nm          : _txm_module_thread_shell_entry = 0xa0401050
runtime     : 0xa8002ff8 + 0x1050 = 0xa8004048   (matches the breakpoint above)
~~~

## Nuclei Studio

Two launch configurations are provided in `module_manager/`:

- [nsdk_threadx_module_manager.launch](module_manager/nsdk_threadx_module_manager.launch) - manager ELF,
- [nsdk_threadx_module_sample.launch](module_manager/nsdk_threadx_module_sample.launch) - module ELF.
  Its `PROGRAM_NAME` points at the `rv64imafdc_lp64d_up` build; change it when you
  debug another configuration.

Start QEMU with `make CORE=nx900fd run_qemu_debug` first (the launches connect to
`localhost:3333`), then attach with either configuration.

## Notes

- the module is loaded from the fixed-name `.bin` at `0xA0400000`; rebuilding the
  module for another configuration requires the manager to use the same
  `RISCV_ARCH` / `RISCV_ABI` / `SMP` (the `module` target does that);
- a `march` / `mabi` mismatch between manager and module shows up as an `MCAUSE`
  trap right after the banner, with `MEPC` inside the data area;
- the shared memory window used by the demo is at `0xA0500000` (128 bytes).
