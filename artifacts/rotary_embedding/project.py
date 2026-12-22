import json
import sys


def check(ok, detail):
    if not ok:
        raise ValueError(detail)


def block(node):
    [region] = node["regions"]
    [body] = region
    return body["arguments"], body["body"]


def vector_body(fn):
    args, ops = block(fn)
    check(args == [[0, CS], [1, X]], args)
    check(ops[-1]["opcode"] == "func.return", ops[-1])
    patterns = {
        "ave.hir.pge": "#ave.pge_pattern<ALL>",
        "ave.hir.vload": "#ave.load_dist<NORM>",
        "ave.hir.masked_store": "#ave.store_dist<NORM_B32>",
    }
    for op in ops[:-1]:
        name = op["opcode"]
        data = op["decoded"]
        check(not op["regions"], op)
        if name in patterns:
            check(data["pattern"] == patterns[name], op)
        if name == "ave.hir.masked_store":
            check(not op["results"], op)
            yield [name, op["operands"]]
            continue
        [[dst, ty]] = op["results"]
        if name == "arith.constant":
            check(ty == "index" and data["value"] >= 0, op)
            yield [name, [dst, data["value"]]]
        else:
            check(name in patterns or name in {"ave.hir.vneg", "ave.hir.vmul", "ave.hir.vmula"}, op)
            check(ty == ("vector<64xi1>" if name == "ave.hir.pge" else "vector<64xf32>"), op)
            yield [name, [dst, *op["operands"]]]


X = "memref<4x1x128xf32, #hivm.address_space<ub>>"
CS = "memref<4x128xf32, #hivm.address_space<ub>>"
GM = "memref<?xf32, #hivm.address_space<gm>>"


def schedule(fn):
    args, outer = block(fn)
    check(fn["decoded"]["hacc.entry"] and fn["decoded"]["parallel_mode"] == "simd", fn["decoded"])
    check(args[2:] == [[2, GM], [3, GM], [4, GM], [5, "i32"], [6, "i32"], [7, "i32"]], args)
    # 固定 grid=(1,1,1) 和 block 0，求出循环范围与所有 GM 偏移。
    values = {5: 1, 6: 1, 7: 1}
    buffers = {2: "X", 3: "CS", 4: "OUT"}
    ub = {(2048, X): "x", (0, CS): "cs"}
    pipes = {f"#hivm.pipe<PIPE_{p}>": p for p in ("V", "MTE2", "MTE3")}
    producing = {
        "arith.constant", "arith.extsi", "arith.index_cast", "arith.muli", "arith.remsi",
        "arith.trunci", "hivm.hir.get_block_idx", "hivm.hir.pointer_cast", "memref.reinterpret_cast",
    }

    def visit(ops):
        for op in ops:
            name, a, d = op["opcode"], op["operands"], op["decoded"]
            check(not op["regions"], op)
            if name in producing:
                [[dst, ty]] = op["results"]
            else:
                check(not op["results"], op)
            if name == "arith.constant":
                values[dst] = d["value"]
            elif name == "hivm.hir.get_block_idx":
                values[dst] = 0
            elif name in {"arith.trunci", "arith.extsi", "arith.index_cast"}:
                check(values[a[0]] == 0, op)
                values[dst] = 0
            elif name == "arith.remsi":
                check([values[i] for i in a] == [0, 1], op)
                values[dst] = 0
            elif name == "arith.muli":
                check([values[i] for i in a] == [0, 512], op)
                values[dst] = 0
            elif name == "hivm.hir.pointer_cast":
                [address] = a
                buffers[dst] = ub[values[address], ty]
            elif name == "memref.reinterpret_cast":
                base, offset = a
                check(base in {2, 3, 4}, op)
                check(values[offset] == 0 and d["static_offsets"] == [-(2**63)], op)
                shape = ([4, 128], [128, 1]) if buffers[base] == "CS" else ([4, 1, 128], [128, 128, 1])
                check((d["static_sizes"], d["static_strides"]) == shape, op)
                buffers[dst] = buffers[base]
            elif name in {"hivm.hir.set_flag", "hivm.hir.wait_flag"}:
                check(not a and d["static_event_id"] == "#hivm.event<EVENT_ID0>", op)
                yield [name, [pipes[d["set_pipe"]], pipes[d["wait_pipe"]]]]
            elif name in {"hivm.hir.load", "hivm.hir.store"}:
                yield [name, [buffers[i] for i in a]]
            elif name == "func.call":
                check(d["callee"] == "@rotate_scope_0" and d["hivm.vector_function"], op)
                yield [name, [buffers[i] for i in a]]
            elif name == "hivm.hir.pipe_barrier":
                check(d["pipe"] == "#hivm.pipe<PIPE_ALL>", op)
                yield [name, []]
            else:
                check(name in {"scf.yield", "func.return"} and not a, op)

    [index] = [i for i, op in enumerate(outer) if op["opcode"] == "scf.for"]
    before = list(visit(outer[:index]))
    loop = outer[index]
    [[iv, iv_type]], body = block(loop)
    bounds = [values[i] for i in loop["operands"]]
    check(iv_type == "i32" and bounds == [0, 1, 1] and not loop["results"], loop)
    check(body[-1]["opcode"] == "scf.yield" and outer[-1]["opcode"] == "func.return", loop)
    values[iv] = bounds[0]
    inside = list(visit(body))
    after = list(visit(outer[index + 1:]))
    return [bounds, [before, [inside, after]]]


def project(module):
    check(module["format"] == "mlir-module-1", module["format"])
    attrs = module["attributes"]
    check(attrs["hacc.mode"] == '"tla"' and attrs["hivm.module_core_type"] == "#hivm.module_core_type<AIV>", attrs)
    check(attrs["hacc.target"] == '#hacc.target<"Ascend950PR_9579">', attrs)
    functions = module["functions"]
    check(set(functions) == {"rotate", "rotate_scope_0"}, list(functions))
    return [schedule(functions["rotate"]), list(vector_body(functions["rotate_scope_0"]))]


if __name__ == "__main__":
    print(json.dumps(project(json.load(sys.stdin)), separators=(",", ":")))
