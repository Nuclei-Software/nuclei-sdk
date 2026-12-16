TARGET := threadx_module_sample

# Configuration parameters
RISCV_ARCH ?= rv32imafdc
RISCV_ABI ?= ilp32d

# -mno-autovec-rvv require gnu toolchain >= 2026.10
COMMON_FLAGS := -Os -g -fPIC -mno-plt -fno-builtin -mno-autovec-rvv

NUCLEI_SDK_ROOT := ../../../..

THREADX_ROOT := $(NUCLEI_SDK_ROOT)/OS/ThreadX

# SMP: number of cores. Must match the module manager build so that the module
# and the resident kernel agree on the ThreadX control block layouts (TX_THREAD
# is larger in SMP builds).  Empty/1 -> uniprocessor.
SMP ?=
ifneq ($(SMP),)
THREADX_PORT_DIR := $(THREADX_ROOT)/ports_smp/nuclei
THREADX_KERNEL_INC := $(THREADX_ROOT)/common_smp/inc
COMMON_FLAGS += -DSMP_CPU_CNT=$(SMP)
else
THREADX_PORT_DIR := $(THREADX_ROOT)/ports/nuclei
THREADX_KERNEL_INC := $(THREADX_ROOT)/common/inc
endif

SRCDIRS = . $(THREADX_ROOT)/common_modules/module_lib/src $(THREADX_PORT_DIR)/module_lib/src

INCDIRS = . $(THREADX_ROOT)/common_modules/inc $(THREADX_KERNEL_INC) $(THREADX_PORT_DIR)

LINKER_SCRIPT := sample_threadx_module.ld


# Build System Based on Makefile
COMPILE_PREFIX ?= riscv64-unknown-elf-

CC      := $(COMPILE_PREFIX)gcc
CXX     := $(COMPILE_PREFIX)g++
# CC      := $(COMPILE_PREFIX)clang
# CXX     := $(COMPILE_PREFIX)clang++
OBJDUMP := $(COMPILE_PREFIX)objdump
OBJCOPY := $(COMPILE_PREFIX)objcopy
GDB     := $(COMPILE_PREFIX)gdb
AR      := $(COMPILE_PREFIX)ar
SIZE    := $(COMPILE_PREFIX)size
OPENOCD := openocd

RM=rm -rf
RMD=rm -rf
ECHO=echo
CP=cp -rf
MKD=mkdir -p
Q=
PS=/

TRACE_CREATE_DIR    = @$(ECHO) "Creating Directory : " $(@D)
TRACE_COMPILE       = @$(ECHO) "Compiling  : " $<
TRACE_ASSEMBLE      = @$(ECHO) "Assembling : " $<
TRACE_LINK          = @$(ECHO) "Linking    : " $@
TRACE_ARCHIVE       = @$(ECHO) "Archiving  : " $@


MKDEP_OPT = -MMD -MT $@ -MF $@.d
C_INCLUDE_OPT = $(foreach dir,$(sort $(INCDIRS) $(C_INCDIRS)),-I$(dir))
CXX_INCLUDE_OPT = $(foreach dir,$(sort $(INCDIRS) $(CXX_INCDIRS)),-I$(dir))
ASM_INCLUDE_OPT = $(foreach dir,$(sort $(INCDIRS) $(ASM_INCDIRS)),-I$(dir))

COMMON_FLAGS += -march=$(RISCV_ARCH) -mabi=$(RISCV_ABI) -mcmodel=medany -fno-common

CFLAGS += $(COMMON_FLAGS) $(C_INCLUDE_OPT) $(MKDEP_OPT)
CXXFLAGS += $(COMMON_FLAGS) $(CXX_INCLUDE_OPT) $(MKDEP_OPT)
ASMFLAGS += $(COMMON_FLAGS) $(ASM_INCLUDE_OPT) $(MKDEP_OPT)

LIB_OPT = $(addprefix -L, $(sort $(LIBDIRS)))

LDFLAGS += -T $(LINKER_SCRIPT) -e _txm_module_thread_shell_entry -nostartfiles -nodefaultlibs \
	-Wl,-Map=$(TARGET).map $(LIB_OPT) $(LDLIBS)


## Small Functions ##
get_csrcs = $(foreach subdir, $(1), $(wildcard $(subdir)/*.c $(subdir)/*.C))
get_asmsrcs = $(foreach subdir, $(1), $(wildcard $(subdir)/*.s $(subdir)/*.S))
get_cxxsrcs = $(foreach subdir, $(1), $(wildcard $(subdir)/*.cpp $(subdir)/*.CPP))
check_item_exist = $(strip $(if $(filter 1, $(words $(1))),$(filter $(1), $(sort $(2))),))

# Every configuration gets its own elf and .bin; only the .bin is additionally
# published under the fixed name that the module manager loads, so switching
# configurations can never reuse an artefact built for another one.
CONFIG_TAG = $(RISCV_ARCH)_$(RISCV_ABI)_$(if $(SMP),smp$(SMP),up)
TARGET_ELF = $(TARGET).$(CONFIG_TAG).elf
TARGET_BIN = $(TARGET).$(CONFIG_TAG).bin
PUBLISHED_BIN = $(TARGET).bin

ALL_CSRCS = $(sort $(C_SRCS) $(call get_csrcs, $(SRCDIRS) $(C_SRCDIRS)))
ALL_CXXSRCS = $(sort $(CXX_SRCS) $(call get_cxxsrcs, $(SRCDIRS) $(CXX_SRCDIRS)))
ALL_ASMSRCS = $(sort $(ASM_SRCS) $(call get_asmsrcs, $(SRCDIRS) $(ASM_SRCDIRS)))


# Objects are kept out of the source tree, in a directory named after the build
# configuration.  This sample compiles ThreadX module_lib sources that live in the
# shared OS/ThreadX tree; storing their objects next to the sources (the previous
# behaviour) meant an RV64 or SMP build could silently reuse objects produced by an
# earlier RV32 or UP build, and the link then failed with
#   ABI is incompatible with that of the selected emulation
# Keeping one object directory per configuration removes that failure mode and also
# makes parallel builds of different configurations independent.
OBJDIR_ROOT ?= _obj
OBJDIR ?= $(OBJDIR_ROOT)/$(RISCV_ARCH)_$(RISCV_ABI)_$(if $(SMP),smp$(SMP),up)

# ../../../../OS/ThreadX/foo/bar.c -> $(OBJDIR)/OS/ThreadX/foo/bar.c.o
obj_of = $(OBJDIR)/$(patsubst ./%,%,$(subst ../,,$(1))).o

ALL_ASM_OBJS := $(foreach src,$(ALL_ASMSRCS),$(call obj_of,$(src)))
ALL_C_OBJS := $(foreach src,$(ALL_CSRCS),$(call obj_of,$(src)))
ALL_CXX_OBJS := $(foreach src,$(ALL_CXXSRCS),$(call obj_of,$(src)))

ALL_OBJS += $(ALL_ASM_OBJS) $(ALL_C_OBJS) $(ALL_CXX_OBJS)

ALL_DEPS := $(ALL_OBJS:=.d)

# Objects left in the shared ThreadX tree by builds from before the OBJDIR change.
LEGACY_OBJS := $(wildcard $(THREADX_ROOT)/common_modules/module_lib/src/*.o \
                         $(THREADX_ROOT)/common_modules/module_lib/src/*.o.d \
                         $(THREADX_ROOT)/ports*/nuclei/module_lib/src/*.o \
                         $(THREADX_ROOT)/ports*/nuclei/module_lib/src/*.o.d)

CLEAN_OBJS += $(wildcard $(TARGET).*.elf) $(wildcard $(TARGET).*.bin) $(TARGET).bin $(TARGET).map $(TARGET).dasm $(TARGET).dump $(TARGET).hex $(TARGET).verilog tmp_preamble.bin tmp_content.bin openocd.log
REAL_CLEAN_OBJS = $(subst /,$(PS), $(CLEAN_OBJS))

ifeq ($(OS),Windows_NT)
SHELL:=$(ComSpec)
endif

# Default goal, placed before dependency includes
all: info $(TARGET_ELF)

# include dependency files of application
ifneq ($(MAKECMDGOALS),clean)
-include $(ALL_DEPS)
endif

.PHONY: all info help bin dasm upload run_openocd run_gdb clean debug library

info:
	@$(ECHO) Current Configuration: RISCV_ARCH=$(RISCV_ARCH) RISCV_ABI=$(RISCV_ABI) SMP=$(if $(SMP),$(SMP),1) OBJDIR=$(OBJDIR) ELF=$(TARGET_ELF)

$(TARGET_ELF): $(ALL_OBJS)
	$(TRACE_LINK)
	$(Q)$(CC) $(CFLAGS) $(ALL_OBJS) -o $@ $(LDFLAGS)
	$(Q)$(SIZE) $@



# The object path is not just the source path with .o appended (the leading ../
# of the shared ThreadX sources is stripped), so every object gets an explicit
# rule instead of a shared pattern rule.
define compile_asm_rule
$(call obj_of,$(1)): $(1) $$(COMMON_PREREQS)
	@$$(MKD) $$(dir $$@)
	$$(TRACE_ASSEMBLE)
	$$(Q)$$(CC) $$(ASMFLAGS) -c -o $$@ $$<
endef

define compile_c_rule
$(call obj_of,$(1)): $(1) $$(COMMON_PREREQS)
	@$$(MKD) $$(dir $$@)
	$$(TRACE_COMPILE)
	$$(Q)$$(CC) $$(CFLAGS) -c -o $$@ $$<
endef

define compile_cxx_rule
$(call obj_of,$(1)): $(1) $$(COMMON_PREREQS)
	@$$(MKD) $$(dir $$@)
	$$(TRACE_COMPILE)
	$$(Q)$$(CXX) $$(CXXFLAGS) -c -o $$@ $$<
endef

$(foreach src,$(ALL_ASMSRCS),$(eval $(call compile_asm_rule,$(src))))
$(foreach src,$(ALL_CSRCS),$(eval $(call compile_c_rule,$(src))))
$(foreach src,$(ALL_CXXSRCS),$(eval $(call compile_cxx_rule,$(src))))

dasm: $(TARGET_ELF)
	$(OBJDUMP) -S -D $< > $(TARGET).dump
	$(OBJDUMP) -S -d $< > $(TARGET).dasm
	$(OBJCOPY) $< -O ihex $(TARGET).hex

bin: $(TARGET_ELF)
	# objcopy rewrites its input in place when no output file is given, which
	# races with the objdump run of the parallel dasm goal; dump via a scratch
	# output file so the real ELF is only read
	$(OBJCOPY) --dump-section  .preamble=tmp_preamble.bin $< $(OBJDIR)/tmp_preamble.elf
	$(OBJCOPY) -j .text -j .got -j .rodata $< -O binary tmp_content.bin
ifeq ($(OS),Windows_NT)
# Use windows copy to merge two binary
	copy /BY tmp_preamble.bin + tmp_content.bin $(TARGET_BIN)
else
# Use linux cat to merge two binary
	cat tmp_preamble.bin > $(TARGET_BIN)
	cat tmp_content.bin >> $(TARGET_BIN)
endif
	@cp $(TARGET_BIN) $(PUBLISHED_BIN)


clean:
	-@$(ECHO) "Clean all build objects"
	-$(Q)$(RM) -r $(OBJDIR_ROOT)
	-$(Q)$(RM) $(REAL_CLEAN_OBJS) $(LEGACY_OBJS)
