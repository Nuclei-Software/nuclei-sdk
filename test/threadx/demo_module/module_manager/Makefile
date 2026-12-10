TARGET = threadx_module_manager
RTOS = ThreadX
THREADX_MODULE := 1

# define TX_INCLUDE_USER_DEFINE_FILE to include user defines in tx_user.h
# -fno-tree-tree-merge is required for optimize level > O1
# OS/ThreadX/common/src/tx_mutex_delete.c code compiled is not correct
# -mno-autovec-rvv keeps GCC from vectorizing the kernel C code: on a
# V-capable core the generated vid.v / vse32.v trap when the thread
# runs with MSTATUS.VS = Off (see issue #607 context).
COMMON_FLAGS := -O2 -fno-tree-tail-merge -mno-autovec-rvv -DTX_INCLUDE_USER_DEFINE_FILE

# The module manager is memory hungry (module_ram/object_memory), which does not
# fit in the 128K evalsoc SRAM layout; default to DDR and allow override.
DOWNLOAD ?= ddr

CORE ?= n900fd

QEMU_OPT += -device loader,file=../module_sample/threadx_module_sample.bin,addr=0xA0400000

GDB_UPLOAD_EXTRA_CMDS += -ex "restore ../module_sample/threadx_module_sample.bin binary 0xA0400000"

NUCLEI_SDK_ROOT = ../../../..

SRCDIRS = .
INCDIRS = .

include $(NUCLEI_SDK_ROOT)/Build/Makefile.base

$(TARGET).elf: module

cleanall: clean cleanmodule

buildall: all

cleanmodule:
	make -C ../module_sample RISCV_ARCH=$(RISCV_ARCH) RISCV_ABI=$(RISCV_ABI) SMP=$(SMP) clean

module:
	make -C ../module_sample RISCV_ARCH=$(RISCV_ARCH) RISCV_ABI=$(RISCV_ABI) SMP=$(SMP) dasm bin

.PHONY: cleanmodule module cleanall buildall
