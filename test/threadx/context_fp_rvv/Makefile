TARGET = context_fp_rvv
RTOS = ThreadX

# REQUIRE: ECLIC, SYSTIMER
XLCFG_SYSTIMER :=
XLCFG_ECLIC :=

# The main/stack of the application itself; the test threads use their own
# static stacks.
STACKSZ ?= 16K

# Number of check iterations, override with ITER=<n> (e.g. ITER=100 for a
# quick smoke run, ITER=6000 for a long soak).
ITER ?= 1000

# TX_INCLUDE_USER_DEFINE_FILE pulls in tx_user.h, which enables
# TX_TIMER_PROCESS_IN_ISR so that the test can check the interrupt path.
# -mno-autovec-rvv: keep GCC from vectorizing the kernel C code, see README.
COMMON_FLAGS := -O2 -mno-autovec-rvv -DTX_INCLUDE_USER_DEFINE_FILE \
                -DTEST_ITERATIONS=$(ITER)

# -fno-tree-tail-merge option is required with >O1 for ThreadX source code correct compiling for gcc
# eg. OS/ThreadX/common/src/tx_mutex_delete.c
COMMON_FLAGS += -fno-tree-tail-merge

-include toolchain_$(TOOLCHAIN).mk

NUCLEI_SDK_ROOT = ../../..

SRCDIRS = .
INCDIRS = .

include $(NUCLEI_SDK_ROOT)/Build/Makefile.base
