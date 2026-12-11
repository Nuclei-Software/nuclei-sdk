TARGET = threadx_execution_profile
RTOS = ThreadX

# REQUIRE: ECLIC, SYSTIMER, SMPCC
#
# This example runs on both flavours of the kernel:
#
#   uniprocessor    make ... CORE=n300fd
#   SMP             make ... CORE=nx600fd SMP=2
#                   make ... CORE=nx600fd SMP=4
#
# The application adapts itself: the time source and the getters come from the
# kit (mcycle / single value on UP, mtime / per-core array on SMP) and smp_main
# brings the secondary cores into the kernel, see the comment at the top of
# main.c.
#
# DOWNLOAD must be sram (default) or ddr.  The SMP kernel plus the per-core
# interrupt stacks and the three thread stacks do not fit into the ILM layout,
# so DOWNLOAD=ilm is only supported by the uniprocessor build.
XLCFG_SYSTIMER := 1
XLCFG_ECLIC := 1
XLCFG_SMPCC := 1

DOWNLOAD ?= sram

# Build ThreadX with the execution profile kit (see OS/ThreadX/utility/execution_profile_kit).
# The per-thread and per-ISR cycle accounting is always on for this example.
THREADX_EXECUTION_PROFILE := 1

# define TX_INCLUDE_USER_DEFINE_FILE to include user defines in tx_user.h
COMMON_FLAGS := -O2 -DTX_INCLUDE_USER_DEFINE_FILE

# -fno-tree-tail-merge option is required with >O1 for ThreadX source code correct compiling for gcc
# eg. OS/ThreadX/common/src/tx_mutex_delete.c
-include toolchain_$(TOOLCHAIN).mk

NUCLEI_SDK_ROOT = ../../..

SRCDIRS = .
INCDIRS = .

include $(NUCLEI_SDK_ROOT)/Build/Makefile.base
