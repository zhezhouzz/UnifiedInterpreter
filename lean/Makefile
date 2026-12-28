# 从仓库根目录执行 make -f lean/Makefile。
LEAN ?= lean
BUILD ?= _build/lean
AX := CoreLanguage/Axiomatic
OUT := $(BUILD)/$(AX)
export LEAN_PATH := $(abspath $(BUILD))
export TMPDIR := $(abspath $(BUILD))/tmp
export TEMP := $(TMPDIR)
export TMP := $(TMPDIR)

.PHONY: all library tests dirs
all: library tests
library: $(OUT)/SingleStream.olean $(OUT)/AVESerial.olean $(OUT)/AVEEvents.olean
tests: $(OUT)/OriginExamples.olean $(OUT)/VFExamples.olean

dirs:
	mkdir -p $(TMPDIR) $(OUT)

$(OUT)/%.olean: lean/$(AX)/%.lean lean/Makefile | dirs
	$(LEAN) -R lean -o $@ $<

$(OUT)/Events.olean: $(OUT)/Syntax.olean
$(OUT)/History.olean: $(OUT)/Events.olean
$(OUT)/Synchronization.olean $(OUT)/Memory.olean: $(OUT)/History.olean
$(OUT)/DataFlow.olean: $(OUT)/Memory.olean
$(OUT)/TraceSemantics.olean: $(OUT)/Synchronization.olean $(OUT)/DataFlow.olean
$(OUT)/SerializedTrace.olean: $(OUT)/TraceSemantics.olean
$(OUT)/Completion.olean: $(OUT)/SerializedTrace.olean
$(OUT)/SingleStream.olean: $(OUT)/Completion.olean
$(OUT)/Serial.olean: $(OUT)/SerializedTrace.olean
$(OUT)/AVE.olean: $(OUT)/Syntax.olean $(OUT)/Arithmetic.olean
$(OUT)/AVESerial.olean: $(OUT)/AVE.olean $(OUT)/Serial.olean
$(OUT)/Origins.olean: $(OUT)/Synchronization.olean
$(OUT)/VF.olean: $(OUT)/TraceSemantics.olean $(OUT)/Origins.olean
$(OUT)/AVEEvents.olean: $(OUT)/AVE.olean $(OUT)/VF.olean
$(OUT)/ResourceExamples.olean: $(OUT)/SerializedTrace.olean
$(OUT)/OriginExamples.olean: $(OUT)/ResourceExamples.olean $(OUT)/Origins.olean
$(OUT)/VFExamples.olean: $(OUT)/ResourceExamples.olean $(OUT)/AVEEvents.olean
