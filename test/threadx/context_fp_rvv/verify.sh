#!/usr/bin/env bash

# ThreadX FP / vector context port verification.
#
# For every configuration below the script runs
#   make clean -> make all -> make run_qemu
# and classifies the result from the console output:
#   [PASS]       the final "context_fp_rvv result: PASS (pass N, fail 0, ...)" line
#   [FAIL]       the final line says FAIL, or a register mismatch / trap showed up
#   [TIMEOUT]    no final line before the per-configuration timeout
#   [BUILD-FAIL] the make step itself failed
#
# The default configurations cover both RV32 and RV64, UP and SMP=8, with a
# small and a large vector length:
#   n900fd  + _zve32f_zvl128b            (RV32, vlenb = 16)
#   n900fd  + _zve32f_zvl128b  SMP=8
#   nx900fd + v_zvl512b                  (RV64, vlenb = 64)
#   nx900fd + v_zvl512b        SMP=8
#
# Usage:
#   ./verify.sh                              # all default configurations
#   ./verify.sh -q                           # quick smoke, 100 iterations
#   ITER=200 ./verify.sh                     # custom iteration count
#   TIMEOUT=1800 ./verify.sh                 # per-configuration timeout, seconds
#   CONFIGS="CORE=nx900fd ARCH_EXT=v_zvl512b SMP=8" ./verify.sh
#
# Environment:
#   ITER          iterations per configuration, passed to make as ITER=<n>
#                 (default: the Makefile value, 1000)
#   TIMEOUT       per-configuration run timeout in seconds (default: 900)
#   CONFIGS       newline separated make arguments, replaces the default list
#   LOG_DIR       explicit log directory (default: logs/verify_<timestamp>)
#   KEEP_LOGS     1 also keeps the build log of a passing run (default: 0,
#                 the console output of every run is always kept)
#
# The toolchain and QEMU must be in PATH, for example run
#   source setup.sh    (from the SDK root)

set -u

TEST_DIR=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
SDK_ROOT=$(cd "${TEST_DIR}/../../.." && pwd)

ITER=${ITER:-}
TIMEOUT=${TIMEOUT:-900}
KEEP_LOGS=${KEEP_LOGS:-0}

while [ $# -gt 0 ]; do
    case "$1" in
        -q|--quick) [ -z "${ITER}" ] && ITER=100; shift ;;
        -h|--help) sed -n "2,44p" "$0"; exit 0 ;;
        *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
done

configs=()
if [ -z "${CONFIGS:-}" ]; then
    configs+=("CORE=n900fd ARCH_EXT=_zve32f_zvl128b")
    configs+=("CORE=n900fd ARCH_EXT=_zve32f_zvl128b SMP=8")
    configs+=("CORE=nx900fd ARCH_EXT=v_zvl512b")
    configs+=("CORE=nx900fd ARCH_EXT=v_zvl512b SMP=8")
else
    while IFS= read -r line; do
        [ -n "${line}" ] && configs+=("${line}")
    done <<< "${CONFIGS}"
fi

BASE_ARGS=(SOC=evalsoc BOARD=nuclei_fpga_eval DOWNLOAD=ddr TOOLCHAIN=nuclei_gnu
           STDCLIB=newlib_small SIMU=qemu)

if [ -n "${ITER}" ]; then
    BASE_ARGS+=("ITER=${ITER}")
fi

if [ -z "${LOG_DIR:-}" ]; then
    LOG_DIR="${TEST_DIR}/logs/verify_$(date +%Y%m%d_%H%M%S)"
fi
mkdir -p "${LOG_DIR}"

summary_file="${LOG_DIR}/summary.log"
: > "${summary_file}"

pass=0
fail=0
failed_configs=()

log()
{
    printf "%s\n" "$*" | tee -a "${summary_file}"
}

describe()
{
    local core arch smp
    core=$(printf "%s\n" "$1" | tr " " "\n" | sed -n "s/^CORE=//p")
    arch=$(printf "%s\n" "$1" | tr " " "\n" | sed -n "s/^ARCH_EXT=//p")
    smp=$(printf "%s\n" "$1" | tr " " "\n" | sed -n "s/^SMP=//p")
    printf "CORE=%s ARCH_EXT=%s SMP=%s" "${core}" "${arch:--}" "${smp:-1 (UP)}"
}

run_config()
{
    local cfg="$1"
    local tag build_log run_log result_line banner start end pid waited limit
    local -a cfg_args

    tag=$(printf "%s" "${cfg}" | tr " =" "__")
    build_log="${LOG_DIR}/${tag}.build.log"
    run_log="${LOG_DIR}/${tag}.console.log"

    read -r -a cfg_args <<< "${cfg}"

    log ""
    log "=================================================================="
    log " $(describe "${cfg}")"
    log "=================================================================="

    if ! timeout 600 make -C "${TEST_DIR}" "${BASE_ARGS[@]}" "${cfg_args[@]}" clean all \
            > "${build_log}" 2>&1 < /dev/null; then
        log "  [BUILD-FAIL] see ${build_log}"
        sed "s/^/    /" "${build_log}" | tail -n 8 | tee -a "${summary_file}"
        fail=$((fail + 1))
        failed_configs+=("${cfg}  (build)")
        return
    fi

    # The test parks in a sleep loop after printing its verdict so that the
    # same image also works on a board; stop the emulator as soon as that
    # line is out instead of waiting for the whole timeout.
    start=$(date +%s)
    : > "${run_log}.raw"
    setsid make -C "${TEST_DIR}" "${BASE_ARGS[@]}" "${cfg_args[@]}" run_qemu \
        > "${run_log}.raw" 2>&1 < /dev/null &
    pid=$!
    waited=0
    limit=$((TIMEOUT * 2))
    while kill -0 "${pid}" 2>/dev/null; do
        if [ -f "${run_log}.raw" ]; then
            tr -d "\000" < "${run_log}.raw" > "${run_log}" 2>/dev/null
            grep -aq "TEST_DONE" "${run_log}" && break
        fi
        sleep 0.5
        waited=$((waited + 1))
        [ "${waited}" -ge "${limit}" ] && break
    done
    end=$(date +%s)
    kill -TERM "-${pid}" 2>/dev/null
    wait "${pid}" 2>/dev/null
    if [ -f "${run_log}.raw" ]; then
        tr -d "\000" < "${run_log}.raw" > "${run_log}" 2>/dev/null
        rm -f "${run_log}.raw"
    fi

    banner=$(grep -a "vlenb =" "${run_log}" | tail -n 1)
    if [ -n "${banner}" ]; then
        log "  ${banner}"
    fi

    result_line=$(grep -a "context_fp_rvv result" "${run_log}" | tail -n 1)

    if [ -z "${result_line}" ]; then
        if grep -aqE "MCAUSE|MEPC|MTVAL|illegal instruction" "${run_log}"; then
            log "  [FAIL] trap before the final result"
            grep -aE "MCAUSE|MEPC|MTVAL" "${run_log}" | head -n 3 |
                sed "s/^/    /" | tee -a "${summary_file}"
            failed_configs+=("${cfg}  (trap)")
        else
            log "  [TIMEOUT] no result within ${TIMEOUT}s"
            failed_configs+=("${cfg}  (timeout)")
        fi
        fail=$((fail + 1))
        return
    fi

    log "  ${result_line}"

    # The full console output stays on disk for every run: it is the evidence
    # that the reported counters really came from this configuration.
    if printf "%s" "${result_line}" | grep -q "result: PASS"; then
        log "  [PASS] $((end - start))s"
        pass=$((pass + 1))
        if [ "${KEEP_LOGS}" != "1" ]; then
            rm -f "${build_log}"
        fi
    else
        grep -aE "FAIL|first (FP|vector) diff" "${run_log}" | head -n 4 |
            sed "s/^/    /" | tee -a "${summary_file}"
        log "  [FAIL] $((end - start))s"
        fail=$((fail + 1))
        failed_configs+=("${cfg}")
    fi

    log "  console: ${run_log}"
}

log "ThreadX FP / vector context verification"
log "  sdk     : ${SDK_ROOT}"
log "  test    : ${TEST_DIR}"
log "  cc      : $(command -v riscv64-unknown-elf-gcc || echo "<not in PATH>")"
log "  qemu    : $(command -v qemu-system-riscv64 || echo "<not in PATH>")"
log "  iter    : ${ITER:-<makefile default>}"
log "  timeout : ${TIMEOUT}s per configuration"
log "  logs    : ${LOG_DIR}"

# Wipe stale objects once: switching configuration without a clean silently
# reuses objects built for the previous one.
find "${TEST_DIR}" -maxdepth 1 \( -name "*.o" -o -name "*.o.d" -o -name "*.elf" \
     -o -name "*.map" -o -name "*.dasm" -o -name "*.dump" -o -name "*.hex" \
     -o -name "*.bin" \) -delete 2>/dev/null
rm -rf "${TEST_DIR}/_obj_app" "${TEST_DIR}/_obj_sdk"

for cfg in "${configs[@]}"; do
    run_config "${cfg}"
done

log ""
log "=================================================================="
log " Summary: ${pass} passed, ${fail} failed"
if [ "${fail}" -ne 0 ]; then
    log " Failed configurations:"
    printf "  - %s\n" "${failed_configs[@]}" | tee -a "${summary_file}"
fi
log " Logs: ${LOG_DIR}"
log "=================================================================="

[ "${fail}" -eq 0 ]
