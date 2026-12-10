ifeq ($(call gt,$(SMP),1),$(false))
C_SRCDIRS += $(NUCLEI_SDK_RTOS)/common/src $(NUCLEI_SDK_RTOS)/ports/nuclei
ASM_SRCDIRS += $(NUCLEI_SDK_RTOS)/ports/nuclei/gcc
INCDIRS += $(NUCLEI_SDK_RTOS)/common/inc $(NUCLEI_SDK_RTOS)/ports/nuclei
else
C_SRCDIRS += $(NUCLEI_SDK_RTOS)/common_smp/src $(NUCLEI_SDK_RTOS)/ports_smp/nuclei
ASM_SRCDIRS += $(NUCLEI_SDK_RTOS)/ports_smp/nuclei/gcc
INCDIRS += $(NUCLEI_SDK_RTOS)/common_smp/inc $(NUCLEI_SDK_RTOS)/ports_smp/nuclei
endif

# ThreadX execution profile kit: per-thread and per-ISR cycle accounting.
# UP   : TX_EXECUTION_PROFILE_ENABLE (kit stores the times in TX_THREAD fields)
# SMP  : TX_ENABLE_EXECUTION_CHANGE_NOTIFY (kit extends TX_THREAD_EXTENSION_3)
ifeq ($(THREADX_EXECUTION_PROFILE),1)
ifeq ($(call gt,$(SMP),1),$(false))
C_SRCDIRS += $(NUCLEI_SDK_RTOS)/utility/execution_profile_kit
INCDIRS   += $(NUCLEI_SDK_RTOS)/utility/execution_profile_kit
COMMON_FLAGS += -DTX_EXECUTION_PROFILE_ENABLE
else
C_SRCDIRS += $(NUCLEI_SDK_RTOS)/utility/execution_profile_kit/smp_version
INCDIRS   += $(NUCLEI_SDK_RTOS)/utility/execution_profile_kit/smp_version
COMMON_FLAGS += -DTX_ENABLE_EXECUTION_CHANGE_NOTIFY
endif
endif

ifeq ($(THREADX_MODULE),1)
# Select the module manager port sources matching the SMP/UP configuration.
ifeq ($(call gt,$(SMP),1),$(false))
C_SRCDIRS += $(NUCLEI_SDK_RTOS)/common_modules/module_manager/src $(NUCLEI_SDK_RTOS)/ports/nuclei/module_manager/src
else
C_SRCDIRS += $(NUCLEI_SDK_RTOS)/common_modules/module_manager/src $(NUCLEI_SDK_RTOS)/ports_smp/nuclei/module_manager/src
endif
INCDIRS += $(NUCLEI_SDK_RTOS)/common_modules/module_manager/inc $(NUCLEI_SDK_RTOS)/common_modules/inc
endif
