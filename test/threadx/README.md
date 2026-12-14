# ThreadX tests

> **Internal use only.**  These tests and runners are for Nuclei internal
> validation and depend on internal infrastructure: the `runboard` board
> service (`/home/hqfang/runocd-agentcap/runboard`), the bitstream pool under
> `/home/xl_ci/bit_outside/cpu`, the shared board hosts and the internal
> toolchain layout under `/home/share/devtools`.  They are not part of the
> published SDK and will not work outside this network.

QEMU and board level tests for the Nuclei ThreadX port (`OS/ThreadX`).

## Test applications

| path | what it is |
|---|---|
| `regression_up/` | UP regression suite: 94 cases linked into one ELF |
| `regression_smp/` | SMP regression suite: 107 cases, only valid with `SMP=4` |
| `context_fp_rvv/` | FP + vector context switch test (register pattern round trip) |
| `execution_profile/` | execution profile kit demo: per-thread / ISR / idle cycles |
| `demo_module/` | ThreadX module manager + loadable module demo, see its own README |

## Runners

| script | purpose |
|---|---|
| `run_qemu_matrix.sh` | every app on QEMU: RV32/RV64 x UP/SMP=2/4 x profile on/off (50 cases) |
| `run_board_matrix.sh` | every app on real boards: bit matrix, multiple boards, serial judging |
| `board_report.py` | renders `report.md` for the board runner (also used by `--report-only`) |
| `board_matrix.txt` | the board matrix consumed by `run_board_matrix.sh` |
| `pj.py` | parse the runboard `--json` output (required by the board runner) |
| `listbits.py` | pretty print `runboard -o find` (used by `--list-bits`) |

Both runners are location independent, never hard code the toolchain, QEMU or
runboard paths, and exit with `0` when everything passed, `1` when a case
failed, `2` on setup errors.  The report is written next to the scripts, under
`run/qemu/<timestamp>` and `run/board/<timestamp>` (override with `--out`);
`run/` is ignored by git.  With `--report-only` and no `--out`, the newest run
under the matching `run/` sub directory is re-rendered.

## Directories

| path | what it is |
|---|---|
| `regression_up/`, `regression_smp/`, `context_fp_rvv/`, `execution_profile/`, `demo_module/` | the test applications, one directory each |
| `run/` | everything the runners produce: `run/qemu/<timestamp>/` and `run/board/<timestamp>/` (each with `report.md`, `report.tsv` and `logs/`), plus `run/archive/` with the results of earlier runs.  Ignored by git, safe to delete |
| `tmp/` | local scratch space for scripts and experiments that are not part of the repository.  Ignored by git, nothing in it is ever committed |

`run/archive/` keeps the reports and logs of earlier runs (`qemu_full*`,
`board_run_*`, the old top level `logs/`, ...) for reference; nothing under
`run/` is committed.

The only scripts in this directory are the two runners and their helpers
(`run_qemu_matrix.sh`, `run_board_matrix.sh`, `board_report.py`,
`board_matrix.txt`, `pj.py`, `listbits.py`) together with this README.
Anything the runners generate goes to `run/`, anything local only goes to
`tmp/`.

## Prerequisites

~~~shell
source /home/share/devtools/env.sh      # toolchain + qemu + openocd in PATH
~~~

or pass `--env <file>` (sourced first) and/or `--add-path <dir>` to the runner.
The board runner additionally needs `runboard` (default
`/home/hqfang/runocd-agentcap/runboard`, override with `$RUNBOARD`).

## Full QEMU matrix

~~~shell
./run_qemu_matrix.sh                       # everything, report in run/qemu/<ts>
./run_qemu_matrix.sh --app demo_module     # one app
./run_qemu_matrix.sh --out /tmp/run1       # explicit output directory
./run_qemu_matrix.sh --env /path/to/env.sh # source a toolchain env first
./run_qemu_matrix.sh --report-only         # re-render report.md from report.tsv
./run_qemu_matrix.sh --rebuild-from-logs   # re-judge the saved logs
./run_qemu_matrix.sh --resume --app demo   # append to an existing report
~~~

About 50 cases, ~70 minutes. Each case is built with `clean all`, run under a
timeout and judged from its serial output.

~~~text
report.md      cases table + Tools table (compiler/QEMU versions and real
               paths), the exact make command per case, a tail excerpt
report.tsv     the same data, tab separated
logs/          <case>.build.log, <case>.run.log, <case>.excerpt.txt
meta.env       tool paths/versions (reused by --report-only)
~~~

## Board matrix (runboard)

~~~shell
./run_board_matrix.sh                            # every row, ~18 min
./run_board_matrix.sh --row D                    # one bit/config row
./run_board_matrix.sh --app regression_smp       # one app, every row using it
./run_board_matrix.sh -b whss7:ext3_vcu118,whss6:3_vcu118
./run_board_matrix.sh --out ./board_run_v6       # report directory
./run_board_matrix.sh --min-run 20               # soak the quick demos (default 10 s)
./run_board_matrix.sh --retry 2 --banner-timeout 15
./run_board_matrix.sh --list-bits "ISA=rv32,ALL=1"
./run_board_matrix.sh --report-only              # re-render report.md only
./run_board_matrix.sh --release -b whss6:3_vcu118
~~~

Boards: `-b host:board[,host:board...]` uses the given boards (one per board
type); without `-b` the script requests one board per type found in the matrix
(`req,<type>#<timeout>`) and stops with a clear message if a board cannot be
obtained. All boards are claimed once for the whole run and released at the end
(`kill` + `free`, also on Ctrl-C).

Per bit: `kill` -> `fpga,<bit> --force` -> `ocdbg --smp auto` -> `waitocd` ->
check the openocd log -> per case: build, `ocdbg,new --smp auto`,
`comshare,new`, upload, wait for the `Nuclei SDK Build Time` banner (10 s,
`--banner-timeout`) and then for the expected marker, check the error patterns.
`ocdbg,new --smp auto` restarts the openocd server before every download, so
hardware breakpoints and state from the previous case cannot leak in, and the
debug server comes up correctly on multi-core bits.  `--retry` (default 3)
re-flashes the bit when openocd or the upload fails.

Quick demos (`demo`, `smpdemo`, `execution_profile`, `demo_module`) are soaked
for `--min-run` seconds after the first marker, so several report blocks /
counter rounds are captured and a late failure is not missed; `--min-run 0`
stops at the first marker. The regressions and `context_fp_rvv` stop at their
summary line. Every phase prints its duration while the run goes on:

~~~text
  flash 51s
[01] A  u900fd    SMP=1  demo
  [demo] build 8s
  [demo] upload 1s
  [demo] run 10s (soak 10s)
    PASS  (flash 51s, build 8s, upload 1s, run 10s)
~~~

### board_matrix.txt

~~~text
#   id | ver | CORE | ARCH_EXT | SMP | DOWNLOAD | bit file name | apps
A | 4.7.4 | u900fd | | | ddr | u900k_smp2_ecc-rv32imafdcb_..._202611042351.bit | demo execution_profile regression_up demo_module
~~~

- `ver` is a signoff version (`4.7.4` -> `<BITROOT>/signoff/*/v4.7.4/`) or a
  sub directory of `<BITROOT>` for a bit outside signoff (`weekly`); the lookup
  must hit exactly one file;
- the bit name is written in full, never a glob: the bitstreams are kept, and a
  fixed name tells exactly which build produced the result;
- a repeated `id` reuses the bit (UP then SMP) without flashing it twice;
- `apps` is the list of test applications for that row, in order;
- an application may carry make overrides as `app:VAR=VAL`, e.g.
  `demo:DOWNLOAD=sram`.  Use it for a single-core only application that runs on
  a multi-core bit: build it **without `SMP=xx`** and put it in SRAM so the other
  cores stay in `wfi`.  Applications that need DDR (module manager places the
  module image at `0xA0400000`) or do not fit in SRAM (the regressions are
  already at the limit) keep `ddr`.

Current rows: A/B u900 (RV32 UP/SMP=2), C/D ux600 (RV64 UP/SMP=4), E nx900
RV64 UP + `zve32f`, F ux600 RV64 SMP=2 + `zve64d`, G n900 RV32 + `zve32f`,
H xinyuan RV32 SMP=4 (`SMP=4` regression). 27 cases, 6 flashes, ~18 minutes.

### board report

~~~text
report.md      header (result, matrix, bit baseline, boards, logs), Tools table
               (gcc/runboard/openocd versions and real paths), cases table
               (config, flash/build/upload/run, result, note, log link) and a
               section per case with the exact make commands, all log links and
               a serial excerpt trimmed at the Nuclei SDK banner
report.tsv     the same data, tab separated
logs/          <case>.{build,upload,serial}.log, <case>.config.txt,
               flash_<bit>.log, ocd_<bit>.log
~~~

## Running a single test by hand

QEMU does not exit on its own, so wrap manual runs in `timeout` (the runners do
that already).

~~~shell
# UP regression, 94 cases
cd regression_up
make SOC=evalsoc BOARD=nuclei_fpga_eval DOWNLOAD=ddr CORE=nx900fd \
     SIMU=qemu STDCLIB=newlib_small clean all
timeout 300 make SOC=evalsoc BOARD=nuclei_fpga_eval DOWNLOAD=ddr CORE=nx900fd \
     SIMU=qemu STDCLIB=newlib_small run_qemu

# SMP regression, 107 cases, SMP=4 only
cd regression_smp
make SOC=evalsoc BOARD=nuclei_fpga_eval DOWNLOAD=ddr CORE=nx900fd SMP=4 \
     SIMU=qemu STDCLIB=newlib_small clean all
timeout 900 make ... run_qemu        # expect 'Tests Passed: 107  Tests Failed: 0'

# FP/vector context test, ITER controls the number of iterations
cd context_fp_rvv
make SOC=evalsoc BOARD=nuclei_fpga_eval DOWNLOAD=ddr CORE=nx900fd \
     ARCH_EXT=_zve32f_zvl128b ITER=1000 SIMU=qemu STDCLIB=newlib_small clean all
timeout 120 make ... run_qemu        # expect 'result: PASS'

# execution profile demo (prints one report per second)
cd execution_profile
make SOC=evalsoc BOARD=nuclei_fpga_eval DOWNLOAD=ddr CORE=nx900fd \
     SIMU=qemu STDCLIB=newlib_small clean all
timeout 60 make ... run_qemu         # expect '[execution profile] ... accounted ~100%'
~~~

On a board use `make ... upload GDBREMOTE=<host>:<port>` with the openocd gdb
port (`runboard -b <board> -o ocdbg` prints it).

## Notes

- switching configuration (RV32/RV64, UP/SMP, another core) requires `clean`;
  the SDK refuses to build into an object directory created with another
  configuration: `make ... clean all` or add `clean` to the goal list;
- the module demo tags its artefacts per configuration, see
  `demo_module/README.md`;
- rows E and G (`na900b*`/`nx900*` v128p1) do not implement `vid.v`, so only
  vector aware applications are listed there: the GCC auto vectorizer emits
  `vid.v` in copy loops and the core traps on it;
- `regression_smp` normally takes ~50 s on the board; it has been seen hanging
  once at `Thread Suspend Terminate Test` (RV64 SMP=4, evidence kept locally),
  so the runner gives it 600 s and keeps going;
- when adding a test, add it to both runners (`cases_for`/`app_dir` for QEMU,
  the row `apps` column for the board) so the reports cover it.
