# 从仓库根目录调用。所有中间结果放入 _build。
EX := artifacts/rotary_embedding
BUILD ?= _build/rope/check
TLA_SRC ?= verify_kernel/tla-kernels-main/src
PYTHON ?= python3
LEAN ?= lean
ROCQ ?= rocq
BIN ?= $(dir $(shell command -v bishengir-opt))
RQ := $(BUILD)/rocq
AX := CoreLanguage/Axiomatic
export TMPDIR := $(abspath $(BUILD))/tmp
export TMP := $(TMPDIR)
export TEMP := $(TMPDIR)
export TRITON_HOME := $(abspath $(BUILD))/triton-home
export PYTHONDONTWRITEBYTECODE := 1

.PHONY: all compile project proofs lean rocq dirs
all: compile project proofs

dirs:
	mkdir -p $(TMPDIR) $(RQ)/$(AX)

compile: dirs
	PYTHONPATH="$(TLA_SRC)" $(PYTHON) $(EX)/frontend.py $(BUILD)
	$(BIN)/bishengir-compile $(BUILD)/rotate.ttadapter.mlir \
	  --target=Ascend950PR_9579 --custom-aic-number=28 --custom-aiv-number=56 \
	  --enable-hfusion-compile=true --enable-triton-kernel-compile=true \
	  --enable-tla-mode=true --disable-auto-inject-block-sync=true \
	  --verify-each --mlir-disable-threading --only-run-hivm-pipeline \
	  --mlir-print-ir-before=convert-hivm-to-std \
	  --mlir-print-ir-tree-dir=$(BUILD)/ir -o $(BUILD)/rotate.lowered.mlir
	cmp $(BUILD)/ir/builtin_module_no-symbol-name/0_convert-hivm-to-std.mlir $(EX)/rotate.hivm.mlir

project: dirs
	$(BIN)/bishengir-opt --verify-each $(EX)/rotate.hivm.mlir -o /dev/null
	$(PYTHON) scripts/mlir_frontend.py rotate.hivm.mlir --bishengir-opt $(BIN)/bishengir-opt \
	  < $(EX)/rotate.hivm.mlir > $(BUILD)/module.json
	$(PYTHON) $(EX)/project.py < $(BUILD)/module.json > $(BUILD)/program.json
	cmp $(BUILD)/program.json $(EX)/program.json

proofs: lean rocq

lean: dirs
	$(MAKE) -f lean/Makefile BUILD=$(BUILD)/lean LEAN="$(LEAN)" all
	LEAN_PATH="$(abspath $(BUILD))/lean" $(LEAN) -R $(EX) -o $(BUILD)/lean/RoPE.olean $(EX)/RoPE.lean

rocq: dirs
	for f in Syntax Events TraceSemantics SerializedTrace; do \
	  $(ROCQ) compile -Q $(RQ) UnifiedInterpreter -o $(RQ)/$(AX)/$$f.vo rocq/$(AX)/$$f.v || exit 1; \
	done
	$(ROCQ) compile -Q $(RQ) UnifiedInterpreter -o $(RQ)/RoPE.vo $(EX)/RoPE.v
