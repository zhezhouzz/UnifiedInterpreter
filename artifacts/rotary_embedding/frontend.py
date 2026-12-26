import argparse
from pathlib import Path

from triton._C.libtriton import ir
from triton.backends.compiler import GPUTarget
from triton.language.extra.tla._backend import make_backend
from triton.language.extra.tla.jit import TLASTSource
from tla_kernels._kernels.rope import rotate


def compile_rope(directory: Path, batch: int, tokens: int, heads: int):
    if batch <= 0 or tokens <= 0 or tokens % 4 or not 1 <= heads <= 16:
        raise ValueError("Expected B > 0, S > 0 divisible by 4, 1 <= H <= 16")
    if batch * (tokens // 4) >= 2**31:
        raise ValueError("The loop bound must fit in a signed i32")
    target = GPUTarget("npu", "Ascend950PR_9579", 32)
    source = TLASTSource(
        rotate, {"X": "*fp32", "CS": "*fp32", "OUT": "*fp32"},
        constexprs={"B": batch, "S": tokens, "H": heads},
    )
    backend = make_backend(target)
    options = backend.parse_options(source.parse_options())
    context = ir.context()
    ir.load_dialects(context)
    backend.load_dialects(context)
    stages = {}
    backend.add_stages(stages, options, source.language)
    metadata = {**vars(options), "hash": source.hash(), "target": target}
    module = source.make_ir(target, options, backend.get_codegen_implementation(options),
                            backend.get_module_map(), context)
    module = stages["ttir"](module, metadata)
    if not module.verify():
        raise ValueError("TLA TTIR verification failed")
    directory.mkdir(parents=True, exist_ok=True)
    (directory / "rotate.ttir.mlir").write_text(str(module))
    adapter = stages["ttadapter"](module, metadata)
    (directory / "rotate.ttadapter.mlir").write_text(adapter)
    if metadata["tla_compiler_args"] != ("--disable-auto-inject-block-sync=true",):
        raise ValueError(metadata["tla_compiler_args"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("directory", type=Path)
    parser.add_argument("--batch", type=int, required=True)
    parser.add_argument("--tokens", type=int, required=True)
    parser.add_argument("--heads", type=int, required=True)
    args = parser.parse_args()
    compile_rope(args.directory, args.batch, args.tokens, args.heads)
