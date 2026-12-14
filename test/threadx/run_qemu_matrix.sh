#!/usr/bin/env bash
# USAGE-BEGIN
#
# ThreadX QEMU regression matrix.
#
# Runs every ThreadX example and test app on QEMU, with the execution profile kit
# enabled and disabled, over RV32/RV64 and UP / SMP=2 / SMP=4 (SMP=8 where the
# app supports it), and writes a report that records the exact make command of
# each case.
#
# Location independent: the SDK root is derived from this script, the report is
# written to the directory the script is started from (override with --out).
# The toolchain and QEMU are NOT hard coded: they are taken from PATH, from a
# file sourced with --env, or from extra PATH entries given with --add-path.
#
# Usage:
#
#   ./run_qemu_matrix.sh                           # full matrix, report in run/qemu/<ts>
#   ./run_qemu_matrix.sh --app smpdemo             # one app
#   ./run_qemu_matrix.sh --out /tmp/run1           # explicit output directory
#   ./run_qemu_matrix.sh --env /path/to/env.sh     # source a toolchain env file
#   ./run_qemu_matrix.sh --add-path /opt/gcc/bin   # prepend to PATH
#   ./run_qemu_matrix.sh --report-only             # re-render report.md only
#   ./run_qemu_matrix.sh --rebuild-from-logs       # re-judge the saved logs
#   ./run_qemu_matrix.sh --resume --app demo       # append to an existing report
#
#   --app <name>           only this application
#   -o, --out <dir>        report directory (default: run/qemu/<timestamp>)
#   --env <file>           source this file before running (toolchain paths)
#   --add-path <dir>       prepend a directory to PATH
#   --report-only          re-render report.md from report.tsv
#   --rebuild-from-logs    re-judge the saved logs, then render the report
#   --resume               append the cases to an existing report
#   -h, --help             show this help
#
#   Exit status: 0 every case passed, 1 at least one failed, 2 usage/environment error.
# USAGE-END
set -u

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$SCRIPT_DIR/../.." && pwd)

OUT=""
ONLY=""
ENV_FILE=""
ADD_PATH=""
RESUME=0
REPORT_ONLY=0
REBUILD=0
STAMP=$(date +%Y%m%d_%H%M%S)

usage() {
    # The help text is the USAGE-BEGIN / USAGE-END block of this file header, so
    # growing it can neither leak code into the output nor be cut by a fixed
    # line range.  Without the markers fall back to the whole leading comment.
    if grep -q '^# USAGE-BEGIN$' "$0"; then
        sed -n '/^# USAGE-BEGIN$/,/^# USAGE-END$/p' "$0" | sed -e '1d;$d' -e 's/^# \{0,1\}//' | sed -e '/./,$!d'
    else
        sed -n '1,/^[^#]/p' "$0" | sed -e '$d' -e 's/^# \{0,1\}//'
    fi
}

while [ $# -gt 0 ]; do
    case "$1" in
        --app) ONLY="$2"; shift 2 ;;
        --out|-o) OUT="$2"; shift 2 ;;
        --env) ENV_FILE="$2"; shift 2 ;;
        --add-path) ADD_PATH="$2"; shift 2 ;;
        --report-only) REPORT_ONLY=1; shift ;;
        --rebuild-from-logs) REBUILD=1; shift ;;
        --resume) RESUME=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
done

if [ -n "$ENV_FILE" ]; then
    if [ ! -f "$ENV_FILE" ]; then echo "error: env file not found: $ENV_FILE" >&2; exit 2; fi
    # shellcheck disable=SC1090
    . "$ENV_FILE"
fi
if [ -n "$ADD_PATH" ]; then PATH="$ADD_PATH:$PATH"; fi
export PATH

if [ -z "$OUT" ]; then
    if [ "$REPORT_ONLY" -eq 1 ] || [ "$REBUILD" -eq 1 ]; then
        # reuse the newest run under run/qemu unless --out is given
        OUT=$(ls -1d "$SCRIPT_DIR/run/qemu"/*/ 2>/dev/null | sort | tail -1)
        OUT=${OUT%/}
        if [ -z "$OUT" ]; then
            echo "error: no previous run under $SCRIPT_DIR/run/qemu, pass --out" >&2
            exit 2
        fi
    else
        OUT="$SCRIPT_DIR/run/qemu/$(date +%Y%m%d_%H%M%S)"
    fi
fi
mkdir -p "$OUT/logs" || { echo "error: cannot create $OUT/logs" >&2; exit 2; }
# print the report location so a timestamped default is never a surprise
echo "report directory: $OUT"
REPORT_MD="$OUT/report.md"
REPORT_TSV="$OUT/report.tsv"
LOGDIR="$OUT/logs"

real_path() { if [ -n "${1:-}" ]; then readlink -f "$1" 2>/dev/null || echo "$1"; fi; }

CC_BIN=$(command -v riscv64-unknown-elf-gcc || true)
QEMU32=$(command -v qemu-system-riscv32 || true)
QEMU64=$(command -v qemu-system-riscv64 || true)
CC_REAL=$(real_path "${CC_BIN:-}")
QEMU32_REAL=$(real_path "${QEMU32:-}")
QEMU64_REAL=$(real_path "${QEMU64:-}")
CC_VER=$([ -n "$CC_BIN" ] && "$CC_BIN" --version 2>/dev/null | head -n1 || true)
CC_VERBOSE=$([ -n "$CC_BIN" ] && { "$CC_BIN" -v 2>&1 || true; } | grep -m1 -E "gcc version|clang version" || true)
QEMU32_VER=$([ -n "$QEMU32" ] && "$QEMU32" --version 2>/dev/null | head -n1 || true)
QEMU64_VER=$([ -n "$QEMU64" ] && "$QEMU64" --version 2>/dev/null | head -n1 || true)

echo "ThreadX QEMU matrix"
echo "  sdk root : $ROOT"
echo "  output   : $OUT"
echo "  compiler : ${CC_BIN:-<not found>}"
echo "  qemu     : ${QEMU32:-<not found>} / ${QEMU64:-<not found>}"
if [ "$REPORT_ONLY" = "0" ] && [ "$REBUILD" = "0" ]; then
    if [ -z "$CC_BIN" ] || [ -z "$QEMU32" ] || [ -z "$QEMU64" ]; then
        echo "error: riscv64-unknown-elf-gcc and qemu-system-riscv32/64 must be on PATH." >&2
        echo "       Set PATH before running, or pass --env <file> / --add-path <dirs>." >&2
        exit 2
    fi
fi

SOC=${SOC:-evalsoc}
BOARD=${BOARD:-nuclei_fpga_eval}
SIMU=qemu
STDLIB=${STDLIB:-newlib_small}
CORE32=${CORE32:-n900fd}
CORE64=${CORE64:-nx900fd}
DOWNLOAD=${DOWNLOAD:-ddr}

META="$OUT/meta.env"
if [ "$REPORT_ONLY" = "0" ] && [ "$REBUILD" = "0" ]; then
    {
        printf 'META_ROOT=%q\n' "$ROOT"
        printf 'META_CWD=%q\n' "$PWD"
        printf 'META_CC=%q\n' "$CC_BIN"
        printf 'META_QEMU32=%q\n' "$QEMU32"
        printf 'META_QEMU64=%q\n' "$QEMU64"
        printf 'META_CC_REAL=%q\n' "$CC_REAL"
        printf 'META_QEMU32_REAL=%q\n' "$QEMU32_REAL"
        printf 'META_QEMU64_REAL=%q\n' "$QEMU64_REAL"
        printf 'META_CC_VER=%q\n' "$CC_VER"
        printf 'META_CC_VERBOSE=%q\n' "$CC_VERBOSE"
        printf 'META_QEMU32_VER=%q\n' "$QEMU32_VER"
        printf 'META_QEMU64_VER=%q\n' "$QEMU64_VER"
    } > "$META"
elif [ -f "$META" ]; then
    # shellcheck disable=SC1090
    . "$META"
fi

[ "$RESUME" = "1" ] || [ "$REPORT_ONLY" = "1" ] || [ "$REBUILD" = "1" ] || : > "$REPORT_TSV"

BAD_RE="MCAUSE|MEPC|MTVAL|mcause|mepc|exception|illegal instruction|abort|panic|assert|ERROR"
TAB=$(printf "\t")

cases_for() {
    local app="$1" x s p
    case "$app" in
    demo)
        for x in 32 64; do for p in 0 1; do echo "1 $p $x -"; done; done ;;
    smpdemo)
        for x in 32 64; do for s in 2 4; do for p in 0 1; do echo "$s $p $x -"; done; done; done ;;
    execution_profile)
        for x in 32 64; do for s in 1 2 4; do echo "$s 1 $x -"; done; done ;;
    regression_up)
        for x in 32 64; do for p in 0 1; do echo "1 $p $x -"; done; done ;;
    regression_smp)
        for x in 32 64; do for p in 0 1; do echo "4 $p $x -"; done; done ;;
    context_fp_rvv)
        for p in 0 1; do
            echo "1 $p 32 ARCH_EXT=_zve32f_zvl128b ITER=200"
            echo "4 $p 32 ARCH_EXT=_zve32f_zvl128b ITER=200"
            echo "8 $p 32 ARCH_EXT=_zve32f_zvl128b ITER=200"
            echo "1 $p 64 ARCH_EXT=v_zvl512b ITER=200"
            echo "4 $p 64 ARCH_EXT=v_zvl512b ITER=200"
            echo "8 $p 64 ARCH_EXT=v_zvl512b ITER=200"
        done ;;
    demo_module)
        for x in 32 64; do for s in 1 2 4; do for p in 0 1; do echo "$s $p $x -"; done; done; done ;;
    esac
}

app_dir() {
    case "$1" in
    demo|smpdemo) echo "application/threadx/$1" ;;
    execution_profile|regression_up|regression_smp|context_fp_rvv) echo "test/threadx/$1" ;;
    demo_module) echo "test/threadx/demo_module/module_manager" ;;
    esac
}

# Minimum run time (seconds) after the success marker is seen.  Apps that print
# forever get a short but useful window, suites that end with a summary do not
# need any extra time.
app_min_run() {
    case "$1" in
    regression_up|regression_smp|context_fp_rvv) echo 0 ;;
    *) echo ${MINRUN:-12} ;;
    esac
}

app_tmo() {
    case "$1" in
    regression_up) echo 900 ;;
    regression_smp) echo 1200 ;;
    demo_module) echo 180 ;;
    context_fp_rvv) echo 240 ;;
    *) echo 120 ;;
    esac
}

app_expected() {
    case "$1" in
    regression_up) echo 94 ;;
    regression_smp) echo 107 ;;
    *) echo 0 ;;
    esac
}

app_done_pattern() {
    case "$1" in
    regression_up|regression_smp) echo "Test Summary" ;;
    context_fp_rvv) echo "PASS" ;;
    demo_module) echo "Hello world from the module manager demo" ;;
    execution_profile) echo "accounted" ;;
    demo) echo "is running" ;;
    smpdemo) echo "SMP Linux Demonstration" ;;
    *) echo "NO_SUCH_MARKER" ;;
    esac
}

app_check() {
    local app="$1" text="$2" exp passed failed errors summary
    case "$app" in
    regression_up|regression_smp)
        summary=$(printf "%s" "$text" | grep -m1 "Test Summary" || true)
        [ -n "$summary" ] || { echo "no Test Summary"; return; }
        exp=$(app_expected "$app")
        passed=$(printf "%s" "$summary" | sed -n "s/.*Tests Passed: *\([0-9]*\).*/\1/p")
        failed=$(printf "%s" "$summary" | sed -n "s/.*Tests Failed: *\([0-9]*\).*/\1/p")
        errors=$(printf "%s" "$summary" | sed -n "s/.*System Errors: *\([0-9]*\).*/\1/p")
        if [ "${failed:-1}" = "0" ] && [ "${errors:-1}" = "0" ] && [ "${passed:-0}" -ge "$exp" ]; then
            echo "ok passed=$passed failed=$failed errors=$errors";
        else
            echo "passed=$passed failed=$failed errors=$errors (expect >=$exp/0/0)";
        fi ;;
    context_fp_rvv)
        printf "%s" "$text" | grep -q "PASS" && echo "ok" || echo "no PASS" ;;
    demo_module)
        if printf "%s" "$text" | grep -q "Hello world from the module manager demo" && printf "%s" "$text" | grep -q "Memory loaded module executed"; then
            echo "ok"; else echo "module markers missing"; fi ;;
    execution_profile)
        if printf "%s" "$text" | grep -q "execution profile"; then
            echo "ok $(printf "%s" "$text" | grep -m1 -o "accounted [0-9.]*%")";
        else echo "no execution profile output"; fi ;;
    demo)
        printf "%s" "$text" | grep -q "is running" && echo "ok" || echo "demo marker missing" ;;
    smpdemo)
        printf "%s" "$text" | grep -q "SMP Linux Demonstration" && echo "ok" || echo "smpdemo marker missing" ;;
    *) echo "ok" ;;
    esac
}

# Build a short excerpt from the run log: the first two lines (which binary and
# qemu command line were used) plus the tail of the output, where the steady
# state behaviour is visible.  For the execution profile demo the last complete
# report block is used instead.
make_excerpt() {
    local log="$1" out="$2" app="$3" total start end
    total=$(tr -d "\r" < "$log" | grep -c "" || true)
    : > "$out"
    {
        tr -d "\r" < "$log" | grep -m1 "Run program" || true
        tr -d "\r" < "$log" | grep -m1 "^qemu-system-riscv" || true
    } >> "$out"
    if [ "$app" = "execution_profile" ]; then
        start=$(tr -d "\r" < "$log" | grep -n "counters: w1" | tail -n1 | cut -d: -f1)
        if [ -n "${start:-}" ]; then
            start=$((start - 6))
            [ "$start" -lt 1 ] && start=1
            echo "... (last complete report block) ..." >> "$out"
            end=$((start + 6))
            tr -d "\r" < "$log" | sed -n "${start},${end}p" >> "$out"
            return
        fi
    fi
    if [ "$total" -gt 18 ]; then echo "... (output continues, see log) ..." >> "$out"; fi
    tr -d "\r" < "$log" | grep -vE "^(make\[|make:|timeout:|riscv64-unknown-elf|-{3,})" | tail -n 12 >> "$out"
}

cleanup_qemu() {
    local elf="$1"
    [ -n "$elf" ] || return 0
    pkill -f "qemu-system-riscv.*$elf" 2>/dev/null || true
}


run_case() {
    local app="$1" smp="$2" prof="$3" xlen="$4" extra="$5"
    local core smpopt profopt reldir dir t0 t1 dur rc text note check tmo elf done_pat runpid waited
    local mkargs build_cmd run_cmd config prebuild="." minrun
    if [ "$xlen" = "32" ]; then core="$CORE32"; else core="$CORE64"; fi
    if [ "$smp" = "1" ]; then smpopt=""; else smpopt="SMP=$smp"; fi
    if [ "$prof" = "1" ]; then profopt="THREADX_EXECUTION_PROFILE=1"; else profopt="THREADX_EXECUTION_PROFILE=0"; fi
    [ "$extra" = "-" ] && extra=""
    tmo=$(app_tmo "$app")
    minrun=$(app_min_run "$app")
    reldir=$(app_dir "$app")
    dir="$ROOT/$reldir"
    mkargs="SOC=$SOC BOARD=$BOARD DOWNLOAD=$DOWNLOAD SIMU=$SIMU STDCLIB=$STDLIB CORE=$core"
    [ -n "$smpopt" ] && mkargs="$mkargs $smpopt"
    mkargs="$mkargs $profopt"
    [ -n "$extra" ] && mkargs="$mkargs $extra"
    build_cmd="make -C $reldir $mkargs clean all"
    run_cmd="make -C $reldir $mkargs run_qemu ICOUNT_OPT="
    config="CORE=$core SMP=$smp PROF=$prof DL=$DOWNLOAD ${extra:--}"
    t0=$(date +%s)
    make -C "$dir" $mkargs clean all > "$LOGDIR/${app}_rv${xlen}_smp${smp}_prof${prof}.build.log" 2>&1 < /dev/null
    rc=$?
    t1=$(date +%s); dur=$((t1 - t0))
    if [ $rc -ne 0 ]; then
        note=$(grep -m1 -E "error:|Error [0-9]|\*\*\* " "$LOGDIR/${app}_rv${xlen}_smp${smp}_prof${prof}.build.log" | cut -c1-160)
        printf "%s\t%s\t%s\t%s\tFAIL\t-\t%s\tbuild failed: %s\t%s\t%s\t%s\t%s\n" \
            "$app" "$xlen" "$smp" "$prof" "$dur" "$note" "$config" "$build_cmd" "$run_cmd" "$prebuild" >> "$REPORT_TSV"
        echo "    [FAIL] build failed: $note"
        return
    fi
    done_pat=$(app_done_pattern "$app")
    timeout -k 5 "$tmo" make -C "$dir" $mkargs run_qemu ICOUNT_OPT= > "$LOGDIR/${app}_rv${xlen}_smp${smp}_prof${prof}.run.log" 2>&1 < /dev/null &
    runpid=$!
    waited=0
    while [ $waited -lt "$tmo" ]; do
        sleep 1
        waited=$((waited + 1))
        if grep -qE "$done_pat" "$LOGDIR/${app}_rv${xlen}_smp${smp}_prof${prof}.run.log" 2>/dev/null; then
            [ "$waited" -ge "$minrun" ] && break
        fi
        if grep -qE "$BAD_RE" "$LOGDIR/${app}_rv${xlen}_smp${smp}_prof${prof}.run.log" 2>/dev/null; then break; fi
    done
    kill $runpid 2>/dev/null || true
    wait $runpid 2>/dev/null || true
    t1=$(date +%s); dur=$((t1 - t0))
    text=$(tr -d "\000" < "$LOGDIR/${app}_rv${xlen}_smp${smp}_prof${prof}.run.log")
    elf=$(printf "%s" "$text" | grep -m1 -o "[A-Za-z0-9_]*\.elf" || true)
    cleanup_qemu "$elf"
    EXCERPT_LOG="$LOGDIR/${app}_rv${xlen}_smp${smp}_prof${prof}.excerpt.txt"
    RUN_LOG="$LOGDIR/${app}_rv${xlen}_smp${smp}_prof${prof}.run.log"
    make_excerpt "$RUN_LOG" "$EXCERPT_LOG" "$app"
    check=$(app_check "$app" "$text")
    if [ "${check%% *}" = "ok" ] && ! printf "%s" "$text" | grep -qE "$BAD_RE"; then
        printf "%s\t%s\t%s\t%s\tOK\tPASS\t%s\t%s\t%s\t%s\t%s\t%s\n" \
            "$app" "$xlen" "$smp" "$prof" "$dur" "${check#ok }" "$config" "$build_cmd" "$run_cmd" "$prebuild" >> "$REPORT_TSV"
        echo "    [PASS] ${dur}s ${check#ok }"
    else
        if printf "%s" "$text" | grep -qE "$BAD_RE"; then
            note="fault: $(printf "%s" "$text" | grep -m1 -oE "$BAD_RE")"
        else note="$check"; fi
        printf "%s\t%s\t%s\t%s\tOK\tFAIL\t%s\t%s\t%s\t%s\t%s\t%s\n" \
            "$app" "$xlen" "$smp" "$prof" "$dur" "$note" "$config" "$build_cmd" "$run_cmd" "$prebuild" >> "$REPORT_TSV"
        echo "    [FAIL] ${dur}s $note"
    fi
}

APPS="demo execution_profile smpdemo regression_up regression_smp context_fp_rvv demo_module"

if [ "$REPORT_ONLY" = "1" ] || [ "$REBUILD" = "1" ]; then
    echo "reusing $REPORT_TSV"
else
    total=0
    for app in $APPS; do [ -n "$ONLY" ] && [ "$ONLY" != "$app" ] && continue; total=$((total + $(cases_for "$app" | wc -l))); done
    idx=0
    for app in $APPS; do
        [ -n "$ONLY" ] && [ "$ONLY" != "$app" ] && continue
        while read -r smp prof xlen extra; do
            [ -z "${smp:-}" ] && continue
            idx=$((idx + 1))
            printf "==> [%d/%d] %s RV%s SMP=%s PROF=%s %s\n" "$idx" "$total" "$app" "$xlen" "$smp" "$prof" "$extra"
            run_case "$app" "$smp" "$prof" "$xlen" "$extra"
        done < <(cases_for "$app")
    done
fi

PASS_N=$(cut -f6 "$REPORT_TSV" 2>/dev/null | grep -c "^PASS$" || true)
FAIL_BUILD=$(cut -f5 "$REPORT_TSV" 2>/dev/null | grep -c "^FAIL$" || true)
FAIL_RUN=$(cut -f6 "$REPORT_TSV" 2>/dev/null | grep -c "^FAIL$" || true)
FAIL_N=$((FAIL_BUILD + FAIL_RUN))
SKIP_N=$(cut -f5 "$REPORT_TSV" 2>/dev/null | grep -c "^SKIP$" || true)
if [ "$FAIL_N" -eq 0 ] && [ "$PASS_N" -gt 0 ]; then RESULT=PASS; else RESULT=FAIL; fi

{
    echo "# ThreadX QEMU matrix ($STAMP)"
    echo
    echo "- Result: **$RESULT** (passed $PASS_N, failed $FAIL_N, skipped $SKIP_N)"
    echo "- SDK root: ${META_ROOT:-$ROOT}"
    echo "- Invoked from: ${META_CWD:-$PWD}"
    echo "- Logs: $LOGDIR"
    echo
    echo "## Tools"
    echo
    echo "| tool | path | real path | version |"
    echo "|---|---|---|---|"
    printf "| gcc | %s | %s | %s |\n" "${META_CC:-$CC_BIN}" "${META_CC_REAL:-$CC_REAL}" "${META_CC_VERBOSE:-$CC_VERBOSE}"
    printf "| qemu-system-riscv32 | %s | %s | %s |\n" "${META_QEMU32:-$QEMU32}" "${META_QEMU32_REAL:-$QEMU32_REAL}" "${META_QEMU32_VER:-$QEMU32_VER}"
    printf "| qemu-system-riscv64 | %s | %s | %s |\n" "${META_QEMU64:-$QEMU64}" "${META_QEMU64_REAL:-$QEMU64_REAL}" "${META_QEMU64_VER:-$QEMU64_VER}"
    echo
    echo "| # | app | xlen | smp | prof | config | build | run | time | note | log |"
    echo "|---|---|---|---|---|---|---|---|---|---|---|"
    n=0
    while IFS="$TAB" read -r a x s p b r d note cfg bcmd rcmd pcmd; do
        [ -z "${a:-}" ] && continue
        n=$((n + 1))
        printf "| %d | %s | RV%s | %s | %s | %s | %s | %s | %ss | %s | [log](logs/%s_rv%s_smp%s_prof%s.run.log) |\n" \
            "$n" "$a" "$x" "$s" "$p" "$cfg" "$b" "$r" "$d" "$note" "$a" "$x" "$s" "$p"
    done < "$REPORT_TSV"
    echo
    echo "## Cases"
    echo
    n=0
    while IFS="$TAB" read -r a x s p b r d note cfg bcmd rcmd pcmd; do
        [ -z "${a:-}" ] && continue
        n=$((n + 1))
        echo "### $n. $a RV$x SMP=$s profile=$p"
        echo
        echo "- config: \`$cfg\`"
        echo "- result: build=$b run=$r (${d}s) $note"
        echo "- log: [logs/${a}_rv${x}_smp${s}_prof${p}.run.log](logs/${a}_rv${x}_smp${s}_prof${p}.run.log) | [build log](logs/${a}_rv${x}_smp${s}_prof${p}.build.log) | [excerpt](logs/${a}_rv${x}_smp${s}_prof${p}.excerpt.txt)"
        echo
        echo "\`\`\`bash"
        [ -n "${pcmd:-}" ] && [ "$pcmd" != "." ] && echo "# module sample first: $pcmd"
        echo "$bcmd"
        echo "$rcmd"
        echo "\`\`\`"
        echo
        ex="$LOGDIR/${a}_rv${x}_smp${s}_prof${p}.excerpt.txt"
        if [ -s "$ex" ]; then
            echo "output excerpt:"
            echo
            echo "\`\`\`text"
            cat "$ex"
            echo "\`\`\`"
            echo
        fi
    done < "$REPORT_TSV"
} > "$REPORT_MD"

echo
printf "RESULT: %s  (passed %s, failed %s, skipped %s)\n" "$RESULT" "$PASS_N" "$FAIL_N" "$SKIP_N"
echo "report: $REPORT_MD"
if [ "$RESULT" = "PASS" ]; then exit 0; else exit 1; fi
