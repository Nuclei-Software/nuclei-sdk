# context_fp_rvv

ThreadX Nuclei 端口 FP + 动态 RVV 上下文保存/恢复测试。

## 测什么

线程 A 把整个 FP / vector 寄存器堆写成一套 pattern，主动让出或被抢占，
其余线程把同一批寄存器全部改写成不同的 pattern，A 恢复后逐个比对：
任何一处没保存、没恢复或偏移算错，pattern 都对不上。

| 线程 | 优先级 | 作用 |
|---|---|---|
| A | 5 | 检查者：写 pattern → 让出 → 醒来校验 |
| B | 10 | 覆盖者，SMP 下绑定到核 1（跨核切换） |
| C | 7 | 覆盖者，带 1 tick 时间片（轮转） |
| D | 3 | 覆盖者，优先级高于 A，每次就绪都会抢占 A |

覆盖的切换路径：`eclic_msip_handler` 的保存/恢复（`TX_SAVE_FP_VEC` /
`TX_RESTORE_FP_VEC`）、`_tx_thread_schedule` 的首次恢复、主动让出、被抢占、
时间片轮转、SMP 跨核。

中断/异常入口**不**保存 FP/VEC（方案 A，与 FreeRTOS 端口一致），因此 ISR 不得
使用 f / v 寄存器；本测试的 timer 回调只做计数。

- 切换检查针对 v0-v31 / f0-f31 的数据；vl / vtype / vcsr 是 vector ABI 的
  call-clobbered 状态，跨 C 调用不保证保留，不在这里校验。
- 注意 V ABI 规定 v0-v31 **全部** caller-saved，所以校验必须把「写寄存器 →
  让出 → 读回」放在同一段汇编里，避免中间插入 C 调用。

## 快速验证

```bash
source setup.sh                        # 在 SDK 根目录执行，准备 toolchain + qemu
./verify.sh                            # 默认 4 个配置，每个 1000 轮
./verify.sh -q                         # 冒烟：每个配置 100 轮
ITER=200 ./verify.sh                   # 自定义轮数（也可直接 make ITER=200）
CONFIGS="CORE=nx900fd ARCH_EXT=v_zvl512b SMP=8" ./verify.sh   # 只跑一个配置
```

`verify.sh` 逐配置执行 `make clean all` + `run_qemu`，输出 `[PASS]` / `[FAIL]` /
`[TIMEOUT]` / `[BUILD-FAIL]`，最后给出汇总，失败时返回非 0。

日志在 `logs/verify_<时间戳>/`，每次运行的 qemu 完整输出都保留，作为
「这个 PASS/FAIL 确实来自这个配置」的证据：

| 文件 | 内容 |
|---|---|
| `summary.log` | 汇总：每个配置的 vlenb、结果行、耗时、console 路径 |
| `<配置>.console.log` | qemu 命令行 + 完整串口输出（每轮 iteration、最终 result、TEST_DONE） |
| `<配置>.build.log` | 构建输出，仅失败时保留（`KEEP_LOGS=1` 可保留全部） |

默认覆盖 RV32/RV64 × UP/SMP=8 × 小/大 VLEN：

| 配置 | vlenb |
|---|---|
| `n900fd` + `_zve32f_zvl128b` | 16 |
| `n900fd` + `_zve32f_zvl128b` `SMP=8` | 16 |
| `nx900fd` + `v_zvl512b` | 64 |
| `nx900fd` + `v_zvl512b` `SMP=8` | 64 |

## 手动构建/运行

```bash
# RV32 + RVV（vlenb = 16）
make SOC=evalsoc CORE=n900fd ARCH_EXT=_zve32f_zvl128b clean all
make SOC=evalsoc CORE=n900fd ARCH_EXT=_zve32f_zvl128b run_qemu

# RV64 + RVV（vlenb = 64），SMP=8
make SOC=evalsoc CORE=nx900fd ARCH_EXT=v_zvl512b SMP=8 clean all
make SOC=evalsoc CORE=nx900fd ARCH_EXT=v_zvl512b SMP=8 run_qemu
```

切换 `CORE`/`ARCH_EXT`/`SMP` 之前必须先 `make clean`（见 AGENTS.md 清理纪律）。

## 期望输出

```
ThreadX FP / vector context test, vlenb = 64
iteration 0 done: isr_count = 2
...
==== context_fp_rvv result: PASS (pass 2000, fail 0, isr 2000) ====
TEST_DONE
```

每轮 2 项检查（FP 切换、向量切换），默认 1000 轮 → `pass 2000`；FP-only 配置
（`HAVE_VEC=0`）每轮 1 项。`isr` 只是 timer 回调次数。

## 敏感性

把 `tx_port_fp_vec.h` 恢复路径里的 `FPLOAD` / `vle8.v` 删掉（帧布局不动）后
本测试必定 FAIL（已在 qemu 上验证过），所以 PASS 不是空转。

## 注意

- **线程栈 16 KB**（`main.c` 的 `TEST_STACK_SIZE`）：RV64 + `zvl512b` 时一次
  切换帧约 2.6 KB（VEC `32*vlenb + 32` = 2080 + FP 264 + 整数帧 256 + flags 16），
  4 KB 会不够；
- **中断栈 16 KB**（`Makefile` 的 `STACKSZ`，经 `-Wl,--defsym=__STACK_SIZE=` 生效）：
  SMP=8 + 大 VLEN 时每 hart 一份；
- `-mno-autovec-rvv`：禁止 GCC 自动向量化内核 C 代码。否则 SLP 向量化会在
  `_tx_thread_system_return` / `_tx_thread_system_resume` 里生成 `vid.v`，
  在线程 `MSTATUS.VS=Off` 时触发 illegal instruction，并污染 V 状态；
- `TX_TIMER_PROCESS_IN_ISR`：timer 回调跑在 SysTick 中断上下文，用来确认中断
  路径不碰 f / v；
- `VEC_MAX_VLENB=128`：缓冲区按 `32 * 128` 字节静态分配，运行时 vlenb 超过该值
  会直接报错退出；
- 迭代次数由 `Makefile` 的 `ITER` 控制：`make ITER=200 ...`，默认 1000。
