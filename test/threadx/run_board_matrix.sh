#!/usr/bin/env bash
# USAGE-BEGIN
#
# ThreadX board regression matrix (runboard based).
#
# Every case is built for a board/bit combination, uploaded over the openocd gdb
# port and judged from the serial output.  All boards needed by the selected
# rows are claimed once for the whole run and released at the end (kill + free).
#
# Flow of one row (one bit and every application built for it):
#
#   claim the board(s) once for the whole run
#        |
#        v
#   +--------------------------------------------------------------+
#   | per bit                                                       |
#   | [1] kill                                                      |
#   | [2] fpga,<bit> --force                              [flash s] |
#   | [3] ocdbg --smp auto -> GDBREMOTE, ocd log                    |
#   | [4] waitocd                                                   |
#   | [5] openocd log + gdb port ok?                  -- no --> [1] |
#   +--------------------------------------------------------------+
#                                 | yes
#                                 v
#   +--------------------------------------------------------------+
#   | per case (every application of this row)                      |
#   | [6] build (clean + make -j all)                     [build s] |
#   | [7] ocdbg,new --smp auto (fresh openocd, breakpoints gone)   |
#   | [8] comshare,new (fresh serial log)                           |
#   | [9] upload GDBREMOTE=<host>:<port>                 [upload s] |
#   | [10] banner within --banner-timeout?           -- no --> FAIL |
#   | [11] marker + no error?                               [run s] |
#   |      quick demos are soaked for --min-run s                   |
#   +--------------------------------------------------------------+
#                | next case -> back to [6]
#                | row done, next row -> back to [1]
#                v
#   release the board(s) (kill + free, also on Ctrl-C)
#
#
# Usage:
#
#   ./run_board_matrix.sh                          # every row of the matrix
#   ./run_board_matrix.sh --row B                  # one row (one bit/config)
#   ./run_board_matrix.sh --app execution_profile  # one app, every row using it
#   ./run_board_matrix.sh -b whss7:ext3_vcu118,whss6:2_vcu118
#   ./run_board_matrix.sh --matrix board_matrix.txt --out ./board_run1
#   ./run_board_matrix.sh --list-bits "ISA=rv64,ALL=1"
#   ./run_board_matrix.sh --min-run 20             # soak the quick demos
#   ./run_board_matrix.sh --report-only            # re-render report.md
#   ./run_board_matrix.sh --release -b <board>     # kill + free the boards
#
#   -b, --board <h:b[,h:b]>  use these boards (default: request by board type)
#       --matrix <file>      matrix file (default: next to the script)
#       --out <dir>          report directory (default: run/board/<timestamp>)
#       --row <id>           only this matrix row
#       --app <name>         only this application
#       --min-run <sec>      soak quick demos after the first marker (default 10,
#                            0 stops at the first marker)
#       --run-timeout <sec>  override the per application marker timeout
#       --banner-timeout <s> wait for the Nuclei SDK banner (default 10)
#       --retry <n>          re-flash retries on openocd/upload failure (default 3)
#       --req-timeout <sec>  board request and waitocd timeout (default 300)
#       --env <file>         source this file before running (toolchain paths)
#       --add-path <dir>     prepend a directory to PATH
#       --list-bits <spec>   runboard -o find,<spec> and exit
#       --report-only        re-render report.md from report.tsv
#       --rebuild-from-logs  alias of --report-only
#       --keep               do not release the boards at the end
#       --release            kill + free the boards and exit
#   -h, --help               show this help
#
#   Exit status: 0 every case passed, 1 at least one failed, 2 setup/board error.
# USAGE-END
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
RB=${RUNBOARD:-/home/hqfang/runocd-agentcap/runboard}
BITROOT=${BITROOT:-/home/xl_ci/bit_outside/cpu}
MATRIX=${MATRIX:-$HERE/board_matrix.txt}
OUT=""
KEEP=0
RELEASE_ONLY=0
REPORT_ONLY=0
REBUILD_FROM_LOGS=0
RETRY=3
BANNER_TIMEOUT=10
REQ_TIMEOUT=300
RUN_TIMEOUT=""
MIN_RUN=${MIN_RUN:-10}
BOARDS_GIVEN=""
ROWS_FILTER=""
APPS_FILTER=""
LIST_BITS=""
ENVF=""
ADDPATH=""
ITER=${ITER:-300}
export ITER

die()  { printf 'ERROR: %s\n' "$*" >&2; exit 2; }
note() { printf '%s\n' "$*"; }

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

# ---------- argument parsing ----------
while [ $# -gt 0 ]; do
    case "$1" in
        -b|--board)     BOARDS_GIVEN=$2; shift 2;;
        --matrix)       MATRIX=$2; shift 2;;
        --out)          OUT=$2; shift 2;;
        --env)          ENVF=$2; shift 2;;
        --add-path)     ADDPATH=$2; shift 2;;
        --retry)        RETRY=$2; shift 2;;
        --banner-timeout) BANNER_TIMEOUT=$2; shift 2;;
        --req-timeout)  REQ_TIMEOUT=$2; shift 2;;
        --row)          ROWS_FILTER=$2; shift 2;;
        --run-timeout)  RUN_TIMEOUT=$2; shift 2;;
        --min-run)      MIN_RUN=$2; shift 2;;
        --app)          APPS_FILTER=$2; shift 2;;
        --list-bits)    LIST_BITS=$2; shift 2;;
        --keep)         KEEP=1; shift;;
        --release)      RELEASE_ONLY=1; shift;;
        --report-only)  REPORT_ONLY=1; shift;;
        --rebuild-from-logs) REBUILD_FROM_LOGS=1; shift;;
        -h|--help)      usage; exit 0;;
        *) die "unknown option $1 (--help for usage)";;
    esac
done

[ -n "${ADDPATH:-}" ] && export PATH="$ADDPATH:$PATH"
if [ -n "${ENVF:-}" ]; then [ -f "$ENVF" ] || die "--env $ENVF not found"; . "$ENVF"; fi

# default output: run/board/<timestamp>; --report-only without --out reuses the
# newest run.  --list-bits and --release never create a report directory.
if [ -z "${LIST_BITS:-}" ] && [ "$RELEASE_ONLY" -eq 0 ]; then
    if [ -z "$OUT" ]; then
        if [ "$REPORT_ONLY" -eq 1 ] || [ "$REBUILD_FROM_LOGS" -eq 1 ]; then
            OUT=$(ls -1d "$HERE/run/board"/*/ 2>/dev/null | sort | tail -1)
            OUT=${OUT%/}
            [ -n "$OUT" ] || die "no previous run under $HERE/run/board, pass --out"
        else
            OUT="$HERE/run/board/$(date +%Y%m%d_%H%M%S)"
        fi
    fi
    mkdir -p "$OUT/logs" || die "cannot create $OUT/logs"
    TSV="$OUT/report.tsv"
    note "report directory: $OUT"
fi

pj() { python3 "$HERE/pj.py" "${1:-}"; }
rb() { "$RB" "$@" --json 2>&1; }

# ---------- matrix ----------
declare -a R_ID=() R_VER=() R_CORE=() R_EXT=() R_SMP=() R_DL=() R_BIT=() R_APPS=()
load_matrix() {
    [ -f "$MATRIX" ] || die "matrix $MATRIX not found"
    local line id ver core ext smp dl bit apps
    while IFS= read -r line; do
        case "$line" in ''|'#'*) continue;; esac
        IFS='|' read -r id ver core ext smp dl bit apps <<< "$line"
        id=$(printf '%s' "$id" | sed 's/^ *//; s/ *$//')
        ver=$(printf '%s' "$ver" | sed 's/^ *//; s/ *$//')
        core=$(printf '%s' "$core" | sed 's/^ *//; s/ *$//')
        ext=$(printf '%s' "$ext" | sed 's/^ *//; s/ *$//')
        smp=$(printf '%s' "$smp" | sed 's/^ *//; s/ *$//')
        dl=$(printf '%s' "$dl" | sed 's/^ *//; s/ *$//')
        bit=$(printf '%s' "$bit" | sed 's/^ *//; s/ *$//')
        apps=$(printf '%s' "$apps" | sed 's/^ *//; s/ *$//')
        [ -n "${apps:-}" ] || continue
        R_ID+=("$id"); R_VER+=("$ver"); R_CORE+=("$core"); R_EXT+=("$ext")
        R_SMP+=("$smp"); R_DL+=("$dl"); R_BIT+=("$bit"); R_APPS+=("$apps")
    done < "$MATRIX"
    [ ${#R_ID[@]} -gt 0 ] || die "matrix $MATRIX is empty"
}

board_type_of_bit() {
    case "$1" in
        *vcu118*) echo vcu118;; *ku060*) echo ku060;; *vu19p*) echo vu19p;;
        *ddr200t*) echo ddr200t;; *) echo unknown;;
    esac
}

# ---------- app metadata ----------
app_dir() {
    case "$1" in
        demo)               echo application/threadx/demo;;
        smpdemo)            echo application/threadx/smpdemo;;
        execution_profile)  echo test/threadx/execution_profile;;
        regression_up)      echo test/threadx/regression_up;;
        regression_smp)     echo test/threadx/regression_smp;;
        context_fp_rvv)     echo test/threadx/context_fp_rvv;;
        demo_module)        echo test/threadx/demo_module/module_manager;;
        *) return 1;;
    esac
}
app_extra() { case "$1" in context_fp_rvv) echo "ITER=$ITER";; *) echo "";; esac; }
app_marker() {
    case "$1" in
        regression_up)      echo 'Tests Passed: +94  +Tests Failed: +0';;
        regression_smp)     echo 'Tests Passed: +107  +Tests Failed: +0';;
        context_fp_rvv)     echo 'result: PASS';;
        execution_profile)  echo '\[execution profile\]';;
        demo)               echo 'thread 6_7 is running';;
        smpdemo)            echo 'ThreadX SMP Linux Demonstration';;
        demo_module)        echo 'Hello world from the module manager demo';;
        *) echo 'Nuclei SDK Build Time';;
    esac
}
app_timeout() {
    case "$1" in
        regression_up)  echo 300;; regression_smp) echo 600;;
        context_fp_rvv) echo 180;; demo_module) echo 120;;
        *) echo 60;;
    esac
}
ERR_RE='MCAUSE|mcause|illegal instruction|panic|assert|ERROR:|Error:'

# ---------- boards ----------
declare -a B_ALL=() B_TYPE=()
CUR_BOARD=""; CUR_GDB=""; CUR_OCDLOG=""; CUR_SLOG=""; FLASH_S=0; BUILD_S=0; UPLOAD_S=0; RUN_S=0

claim_boards() {
    local types=() t b acq i
    if [ -n "$BOARDS_GIVEN" ]; then
        IFS=',' read -r -a B_ALL <<< "$BOARDS_GIVEN"
        for b in "${B_ALL[@]}"; do
            [ -n "$b" ] || continue
            acq=$(rb -b "$b" -o use)
            [ "$(printf '%s' "$acq" | pj ok)" = True ] || die "cannot use specified board $b"
            B_TYPE+=("$(board_type_of_bit "$(printf '%s' "$acq" | pj board)")")
            note "board $b ready"
        done
    else
        for i in "${!R_BIT[@]}"; do
            t=$(board_type_of_bit "${R_BIT[$i]}")
            case " ${types[*]-} " in *" $t "*) ;; *) types+=("$t");; esac
        done
        for t in "${types[@]}"; do
            acq=$(rb -o req,"$t"#"$REQ_TIMEOUT")
            [ "$(printf '%s' "$acq" | pj ok)" = True ] || {
                note "ERROR: cannot request a '$t' board, tests NOT started."
                exit 2
            }
            b=$(printf '%s' "$acq" | pj board_id)
            B_ALL+=("$b"); B_TYPE+=("$t")
            note "board $b claimed ($t)"
        done
    fi
    [ ${#B_ALL[@]} -gt 0 ] || die "no board available"
}

release_boards() {
    local i
    for i in "${!B_ALL[@]}"; do
        rb -b "${B_ALL[$i]}" -o kill >/dev/null 2>&1
        rb -b "${B_ALL[$i]}" -o free >/dev/null 2>&1
        note "board ${B_ALL[$i]} released"
    done
}
cleanup() { if [ "$KEEP" -eq 0 ]; then release_boards; fi; }
trap cleanup EXIT INT TERM

board_for_type() {
    local t=$1 i
    for i in "${!B_ALL[@]}"; do
        [ "${B_TYPE[$i]}" = "$t" ] && { printf '%s' "${B_ALL[$i]}"; return 0; }
    done
    return 1
}

# ---------- bit resolution ----------
declare -A BITPATH=()
resolve_bit() {
    local key="$1|$2" host i found root pat
    if [ -n "${BITPATH[$key]:-}" ]; then printf '%s' "${BITPATH[$key]}"; return 0; fi
    case "$1" in
        [0-9]*) root="$BITROOT/signoff"; pat="*/v$1/*";;
        *)      root="$BITROOT/$1";     pat="*";;
    esac
    for i in "${!B_ALL[@]}"; do
        host=${B_ALL[$i]%%:*}
        found=$(ssh -o BatchMode=yes "$host" "find $root -maxdepth 4 -path '$pat' -name '$2' 2>/dev/null")
        if [ -n "$found" ]; then
            if [ "$(printf '%s\n' "$found" | wc -l)" -ne 1 ]; then
                note "ERROR: bit '$2' v$1 is ambiguous on $host:"; printf '%s\n' "$found" >&2; return 1
            fi
            BITPATH[$key]=$found; printf '%s' "$found"; return 0
        fi
    done
    note "ERROR: bit '$2' (ver $1) not found under $root on the board host(s)"
    return 1
}

serial_read() { ssh -o BatchMode=yes "${CUR_BOARD%%:*}" "tail -c +$(( $1 + 1 )) $2" 2>/dev/null | tr -d '\000'; }
serial_size() { ssh -o BatchMode=yes "${CUR_BOARD%%:*}" "wc -c < $1" 2>/dev/null | tr -d ' '; }

# ---------- one bit ----------
start_bit() {
    local bit=$1 acq ocd t0 logf
    logf="$OUT/logs/flash_$(basename "$bit" .bit).log"
    rb -b "$CUR_BOARD" -o kill >/dev/null 2>&1
    t0=$(date +%s)
    rb -b "$CUR_BOARD" -o fpga,"$bit" --force > "$logf" 2>&1
    FLASH_S=$(( $(date +%s) - t0 ))
    note "  flash ${FLASH_S}s"
    grep -aqE 'successfully|skip programming' "$logf" || return 1
    ocd=$(rb -b "$CUR_BOARD" -o ocdbg --smp auto --yes)
    [ "$(printf '%s' "$ocd" | pj ok)" = True ] || return 1
    CUR_GDB=$(printf '%s' "$ocd" | pj gdbremote)
    CUR_OCDLOG=$(printf '%s' "$ocd" | pj session.log)
    rb -b "$CUR_BOARD" -o waitocd,"$REQ_TIMEOUT" >/dev/null 2>&1 || return 1
    if [ -n "$CUR_OCDLOG" ]; then
        ssh -o BatchMode=yes "${CUR_BOARD%%:*}" "cat $CUR_OCDLOG" > "$OUT/logs/ocd_$(basename "$bit" .bit).log" 2>/dev/null
        if grep -aqE 'Cannot open|no device|Error: |Failed to' "$OUT/logs/ocd_$(basename "$bit" .bit).log"; then return 1; fi
    fi
    return 0
}

run_case() {
    local i=$1 app=$2 app_ov=$3 dir extra opts cid off window banner marker err res limit t1 t2
    local core=${R_CORE[$i]} ext=${R_EXT[$i]} smp=${R_SMP[$i]} dl=${R_DL[$i]}
    local ver=${R_VER[$i]} bit=${R_BIT[$i]}
    dir=$(app_dir "$app") || { note "unknown app $app"; return 1; }
    extra=$(app_extra "$app")
    opts="SOC=evalsoc BOARD=nuclei_fpga_eval DOWNLOAD=$dl CORE=$core TOOLCHAIN=nuclei_gnu STDCLIB=newlib_small"
    [ -n "$ext" ] && opts="$opts ARCH_EXT=$ext"
    [ -n "$smp" ] && opts="$opts SMP=$smp"
    [ -n "$app_ov" ] && opts="$opts $app_ov"
    cid="${R_ID[$i]}_${app}"
    local soak=0
    case "$app" in demo|smpdemo|execution_profile|demo_module) soak=$MIN_RUN;; esac
    local blog="$OUT/logs/$cid.build.log" ulog="$OUT/logs/$cid.upload.log" slog="$OUT/logs/$cid.serial.log"
    { echo "dir=$dir"; echo "make=$opts $extra"; echo "bit=$bit"; echo "board=$CUR_BOARD"; echo "gdb=$CUR_GDB"; } > "$OUT/logs/$cid.config.txt"

    t1=$(date +%s)
    make -C "$ROOT/$dir" $opts $extra clean > "$blog" 2>&1 &&
    make -C "$ROOT/$dir" $opts $extra -j8 all >> "$blog" 2>&1
    BUILD_S=$(( $(date +%s) - t1 ))
    if ! grep -aq 'Build complete' "$blog"; then
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$cid" "${R_ID[$i]}" "$app" "$CUR_BOARD" "$(basename "$bit")" "$ver" "$core" "${ext:--}" "${smp:-1}" "$dl" "$FLASH_S" "$BUILD_S" "-" "-" "FAIL" >> "$TSV"
        note "    BUILD FAILED (see $blog)"; return 1
    fi
    note "  [$app] build ${BUILD_S}s"

    # Restart openocd before every download: hardware breakpoints/watchpoints
    # survive a plain detach, and a failed previous case can leave the session in
    # a bad state.  ocdbg,new stops the old server, waits for the gdb port to
    # close and starts a fresh one, so every case starts from a clean state.
    local ocd
    ocd=$(rb -b "$CUR_BOARD" -o ocdbg,new --smp auto --yes)
    if [ "$(printf '%s' "$ocd" | pj ok)" != True ]; then
        note "    OCDBG,NEW FAILED: $(printf '%s' "$ocd" | pj code)"
        return 2
    fi
    CUR_GDB=$(printf '%s' "$ocd" | pj gdbremote)
    CUR_OCDLOG=$(printf '%s' "$ocd" | pj session.log)
    rb -b "$CUR_BOARD" -o waitocd,"$REQ_TIMEOUT" >/dev/null 2>&1 || {
        note "    waitocd after ocdbg,new failed"; return 2
    }

    local cs
    cs=$(rb -b "$CUR_BOARD" -o comshare,new --yes)
    CUR_SLOG=$(printf '%s' "$cs" | pj serial_log)
    [ -n "$CUR_SLOG" ] || { note "    no serial log"; return 1; }
    sleep 0.3
    off=$(serial_size "$CUR_SLOG"); [ -n "$off" ] || off=0

    t1=$(date +%s)
    make -C "$ROOT/$dir" $opts $extra upload GDBREMOTE="$CUR_GDB" > "$ulog" 2>&1
    local urc=$?
    UPLOAD_S=$(( $(date +%s) - t1 ))
    if [ "$urc" -ne 0 ] || grep -aqiE 'error|failed|exception' "$ulog"; then
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$cid" "${R_ID[$i]}" "$app" "$CUR_BOARD" "$(basename "$bit")" "$ver" "$core" "${ext:--}" "${smp:-1}" "$dl" "$FLASH_S" "$BUILD_S" "$UPLOAD_S" "-" "FAIL" >> "$TSV"
        note "    UPLOAD FAILED (see $ulog)"; return 2
    fi
    note "  [$app] upload ${UPLOAD_S}s"

    t1=$(date +%s); window=""; banner=0; marker=0
    while [ $(( $(date +%s) - t1 )) -lt "$BANNER_TIMEOUT" ]; do
        window=$(serial_read "$off" "$CUR_SLOG")
        if printf '%s' "$window" | grep -q 'Nuclei SDK Build Time'; then banner=1; break; fi
        sleep 0.5
    done
    if [ "$banner" -eq 0 ]; then
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$cid" "${R_ID[$i]}" "$app" "$CUR_BOARD" "$(basename "$bit")" "$ver" "$core" "${ext:--}" "${smp:-1}" "$dl" "$FLASH_S" "$BUILD_S" "$UPLOAD_S" "-" "FAIL" >> "$TSV"
        note "    NO BANNER within ${BANNER_TIMEOUT}s"; return 1
    fi

    limit=$(app_timeout "$app")
    [ -n "$RUN_TIMEOUT" ] && limit=$RUN_TIMEOUT
    t2=$(date +%s)
    while [ $(( $(date +%s) - t2 )) -lt "$limit" ]; do
        window=$(serial_read "$off" "$CUR_SLOG")
        if printf '%s' "$window" | grep -qE "$(app_marker "$app")"; then marker=1; break; fi
        sleep 0.5
    done
    if [ "$marker" -eq 1 ] && [ "$soak" -gt 0 ]; then
        local t3
        t3=$(date +%s)
        while [ $(( $(date +%s) - t3 )) -lt "$soak" ]; do
            sleep 0.5
            window=$(serial_read "$off" "$CUR_SLOG")
        done
    elif [ "$marker" -eq 1 ]; then
        sleep 0.5
        window=$(serial_read "$off" "$CUR_SLOG")
    fi
    RUN_S=$(( $(date +%s) - t2 ))
    note "  [$app] run ${RUN_S}s (soak ${soak}s)"
    printf '%s' "$window" > "$slog"
    err=$(printf '%s' "$window" | grep -aoE "$ERR_RE" | head -1)
    res=FAIL
    if [ "$marker" -eq 1 ] && [ -z "$err" ]; then res=PASS; fi
    [ "$marker" -eq 0 ] && note "    no expected output in ${limit}s"
    if [ -n "$err" ]; then note "    error pattern: $err"; fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$cid" "${R_ID[$i]}" "$app" "$CUR_BOARD" "$(basename "$bit")" "$ver" "$core" "${ext:--}" "${smp:-1}" "$dl" "$FLASH_S" "$BUILD_S" "$UPLOAD_S" "$RUN_S" "$res" >> "$TSV"
    [ "$res" = PASS ]
}

# ---------- report ----------
render_report() {
    local md="$OUT/report.md" gcc
    if [ ! -s "$TSV" ]; then note "no results yet"; return 0; fi
    gcc=$(command -v riscv64-unknown-elf-gcc || true)
    python3 "$HERE/board_report.py" "$TSV" "$(cd "$OUT" && pwd)" "$MATRIX" "${BOARDS_GIVEN:-auto-requested}" "$ROOT" "$RB" "$gcc" > "$md"
    note "report: $md"
}

# ---------- main ----------
if [ -n "$LIST_BITS" ]; then rb -o find,"$LIST_BITS" | python3 "$HERE/listbits.py"; exit 0; fi
if [ "$RELEASE_ONLY" -eq 1 ]; then
    if [ -z "$BOARDS_GIVEN" ]; then die "--release needs -b host:board[,host:board]"; fi
    IFS=',' read -r -a B_ALL <<< "$BOARDS_GIVEN"
    release_boards; exit 0
fi
if [ "$REPORT_ONLY" -eq 1 ] || [ "$REBUILD_FROM_LOGS" -eq 1 ]; then render_report; exit 0; fi

: > "$TSV"

command -v riscv64-unknown-elf-gcc >/dev/null || die "riscv64-unknown-elf-gcc not in PATH (use --env/--add-path)"
[ -x "$RB" ] || die "runboard not found at $RB"
load_matrix
claim_boards

FAILS=0; CASES=0
for i in "${!R_ID[@]}"; do
    row=${R_ID[$i]}
    if [ -n "$ROWS_FILTER" ] && [ "$row" != "$ROWS_FILTER" ]; then continue; fi
    type=$(board_type_of_bit "${R_BIT[$i]}")
    CUR_BOARD=$(board_for_type "$type") || die "no '$type' board for row $row"
    bitpath=$(resolve_bit "${R_VER[$i]}" "${R_BIT[$i]}") || die "cannot resolve bit for row $row"
    note "=== row $row: ${R_CORE[$i]} ${R_EXT[$i]:-} SMP=${R_SMP[$i]:-1} $type"
    note "    bit: $(basename "$bitpath")"
    ok=1
    if [ "$bitpath" != "${LAST_BIT:-}" ]; then
        ok=0
        for try in $(seq 1 "$RETRY"); do
            if start_bit "$bitpath"; then ok=1; LAST_BIT=$bitpath; break; fi
            note "    openocd/flash retry $try/$RETRY"; sleep 3
        done
    else
        note "    same bit as the previous row, keep it flashed"
    fi
    if [ "$ok" -eq 0 ]; then note "row $row SKIPPED: bit/ocd failed"; FAILS=$((FAILS+1)); continue; fi
    for spec in ${R_APPS[$i]}; do
        app=${spec%%:*}
        app_ov=""
        case "$spec" in *:*) app_ov=${spec#*:};; esac
        if [ -n "$APPS_FILTER" ] && [ "$app" != "$APPS_FILTER" ]; then continue; fi
        CASES=$((CASES+1))
        printf '[%02d] %-2s %-9s SMP=%-2s %-18s\n' "$CASES" "$row" "${R_CORE[$i]}" "${R_SMP[$i]:-1}" "$app"
        rc=0; run_case "$i" "$app" "$app_ov" || rc=$?
        TIM="flash ${FLASH_S}s, build ${BUILD_S}s, upload ${UPLOAD_S}s, run ${RUN_S}s"
        if [ "$rc" -eq 0 ]; then
            note "    PASS  (${TIM})"
        else
            note "    FAIL  (${TIM})"; FAILS=$((FAILS+1))
        fi
    done
done

render_report
note ""
note "cases=$CASES failures=$FAILS"
if [ "$FAILS" -eq 0 ]; then note "RESULT: PASS"; exit 0; fi
note "RESULT: FAIL"; exit 1
