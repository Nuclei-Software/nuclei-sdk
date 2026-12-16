# NOTE: options control how to run qemu
## QEMU/XLSPIKE options
ifeq ($(XLCFG_PLIC),1)
QEMU_ELF_OPT := -bios
else
QEMU_ELF_OPT := -kernel
endif

ifneq ($(CPU_CNT),)
QEMU_OPT += -smp $(CPU_CNT)
endif
## xlspike is only valid for nuclei demosoc/evalsoc
ifneq ($(CPU_CNT),)
XLSPIKE_OPT += -p$(CPU_CNT)
endif

# Handle QEMU Emulation
# - QEMU_MC_EXTOPT is used to pass extra options to qemu -M machine options for evalsoc,
#   please dont pass any extra , to this make variable, you can pass such
#   as QEMU_MC_EXTOPT=debug=1 but not pass QEMU_MC_EXTOPT=,debug=1
# - QEMU_CPU_EXTOPT is used to pass extra options to qemu -cpu cpu options for evalsoc,
#   please dont pass any extra , to this make variable, you can pass such
#   as QEMU_CPU_EXTOPT=vlen=512 but not pass QEMU_CPU_EXTOPT=,vlen=512
QEMU_MACHINE ?= nuclei_evalsoc,download=$(DOWNLOAD)
# You can pass customized soc configuration here
ifneq ($(QEMU_SOCCFG),)
QEMU_MACHINE := $(QEMU_MACHINE),soc-cfg=$(NUCLEI_SDK_SOC)/$(QEMU_SOCCFG)
endif
ifneq ($(QEMU_MC_EXTOPT),)
QEMU_MACHINE := $(QEMU_MACHINE),$(QEMU_MC_EXTOPT)
endif

QEMU_ARCHEXT ?= ${ARCH_EXT}
QEMU_CPU ?= nuclei-$(CORE),ext=$(QEMU_ARCHEXT)
ifneq ($(QEMU_CPU_EXTOPT),)
QEMU_CPU := $(QEMU_CPU),$(QEMU_CPU_EXTOPT)
endif

ifneq ($(SEMIHOST),)
QEMU_OPT += -semihosting
endif

## ICOUNT_OPT: QEMU instruction count option for timing emulation
## Default: shift=0 (each virtual instruction = 1 host clock cycle) for
##          uniprocessor builds; empty (no -icount) when SMP > 1 is defined,
##          because shift=0 stalls SMP guests on QEMU
## An explicit ICOUNT_OPT value always overrides the default, even for SMP
## Examples: ICOUNT_OPT=shift=1 for slower timing, ICOUNT_OPT="" to disable icount
## See https://www.qemu.org/docs/master/system/invocation.html
ICOUNT_OPT ?= $(if $(filter-out 1,$(strip $(SMP))),,shift=0)

# Add QEMU icount option for timing emulation
ifneq ($(ICOUNT_OPT),)
QEMU_OPT += -icount $(ICOUNT_OPT)
endif
