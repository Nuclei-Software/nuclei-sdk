ifeq ($(call gt,$(SMP),1),$(false))
C_SRCDIRS += $(NUCLEI_SDK_RTOS)/common/src $(NUCLEI_SDK_RTOS)/ports/nuclei
ASM_SRCDIRS += $(NUCLEI_SDK_RTOS)/ports/nuclei/gcc
INCDIRS += $(NUCLEI_SDK_RTOS)/common/inc $(NUCLEI_SDK_RTOS)/ports/nuclei
else
C_SRCDIRS += $(NUCLEI_SDK_RTOS)/common_smp/src $(NUCLEI_SDK_RTOS)/ports_smp/nuclei
ASM_SRCDIRS += $(NUCLEI_SDK_RTOS)/ports_smp/nuclei/gcc
INCDIRS += $(NUCLEI_SDK_RTOS)/common_smp/inc $(NUCLEI_SDK_RTOS)/ports_smp/nuclei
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
