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
library: $(OUT)/SingleStream.olean $(OUT)/AVE.olean
tests: $(OUT)/ResourceExamples.olean

dirs:
	mkdir -p $(TMPDIR) $(OUT)

$(OUT)/%.olean: lean/$(AX)/%.lean lean/Makefile | dirs
	$(LEAN) -R lean -o $@ $<

$(OUT)/Events.olean: $(OUT)/Syntax.olean
$(OUT)/TraceSemantics.olean: $(OUT)/Events.olean
$(OUT)/SerializedTrace.olean: $(OUT)/TraceSemantics.olean
$(OUT)/Completion.olean: $(OUT)/SerializedTrace.olean
$(OUT)/SingleStream.olean: $(OUT)/Completion.olean
$(OUT)/Serial.olean: $(OUT)/SerializedTrace.olean
$(OUT)/AVE.olean: $(OUT)/Serial.olean
$(OUT)/ResourceExamples.olean: $(OUT)/SerializedTrace.olean
