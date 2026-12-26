import argparse
import json
import sys


def check(ok, detail):
    if not ok:
        raise ValueError(detail)


def block(node):
    [region] = node["regions"]
    [body] = region
    return body["arguments"], body["body"]


def vector_body(fn, x_type):
    args, ops = block(fn)
    check(args == [[0, CS], [1, x_type]], args)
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


CS = "memref<4x128xf32, #hivm.address_space<ub>>"
GM = "memref<?xf32, #hivm.address_space<gm>>"


def schedule(fn, batch, tokens, heads, x_type):
    args, outer = block(fn)
    check(fn["decoded"]["hacc.entry"] and fn["decoded"]["parallel_mode"] == "simd", fn["decoded"])
    check(args[2:] == [[2, GM], [3, GM], [4, GM], [5, "i32"], [6, "i32"], [7, "i32"]], args)
    # 保留运行时 block 和 grid，检查循环和地址表达式中的符号依赖。
    per_seq = tokens // 4
    total = batch * per_seq
    values = {5: "grid"}
    buffers = {}
    ub = {(2048, x_type): "x", (0, CS): "cs"}
    x_offset = ("mul", "tile", 512 * heads)
    cs_offset = 0 if per_seq == 1 else ("mul", ("rem", "tile", per_seq), 512)
    gm = {2: ("X", x_offset), 3: ("CS", cs_offset), 4: ("OUT", x_offset)}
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
                check(ty == "i64", op)
                values[dst] = "block"
            elif name in {"arith.trunci", "arith.extsi", "arith.index_cast"}:
                [src] = a
                if name == "arith.trunci":
                    check(values[src] == "block" and ty == "i32", op)
                elif name == "arith.extsi":
                    check(ty == "i64", op)
                else:
                    check(ty == "index", op)
                values[dst] = values[src]
            elif name == "arith.remsi":
                left, right = a
                check(ty == "i32", op)
                values[dst] = ("rem", values[left], values[right])
            elif name == "arith.muli":
                left, right = a
                check(ty == "i64", op)
                values[dst] = ("mul", values[left], values[right])
            elif name == "hivm.hir.pointer_cast":
                [address] = a
                buffers[dst] = ub[values[address], ty]
            elif name == "memref.reinterpret_cast":
                base, offset = a
                buf, expected = gm[base]
                check(values[offset] == expected and d["static_offsets"] == [-(2**63)], op)
                shape = ([4, 128], [128, 1]) if buf == "CS" else ([4, heads, 128], [128*heads, 128, 1])
                check((d["static_sizes"], d["static_strides"]) == shape, op)
                buffers[dst] = buf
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
    check(iv_type == "i32" and bounds == [("rem", "block", "grid"), total, "grid"], loop)
    check(not loop["results"], loop)
    check(body[-1]["opcode"] == "scf.yield" and outer[-1]["opcode"] == "func.return", loop)
    values[iv] = "tile"
    inside = list(visit(body))
    after = list(visit(outer[index + 1:]))
    return [before, [inside, after]]


def project(module, batch, tokens, heads, fixture):
    check(batch > 0 and tokens > 0 and tokens % 4 == 0 and 1 <= heads <= 16, (batch, tokens, heads))
    total = batch * (tokens // 4)
    check(total < 2**31, total)
    check(module["format"] == "mlir-module-1", module["format"])
    attrs = module["attributes"]
    check(attrs["hacc.mode"] == '"tla"' and attrs["hivm.module_core_type"] == "#hivm.module_core_type<AIV>", attrs)
    check(attrs["hacc.target"] == '#hacc.target<"Ascend950PR_9579">', attrs)
    functions = module["functions"]
    check(set(functions) == {"rotate", "rotate_scope_0"}, list(functions))
    x_type = f"memref<4x{heads}x128xf32, #hivm.address_space<ub>>"
    control = schedule(functions["rotate"], batch, tokens, heads, x_type)
    descriptor = [batch, tokens, heads]
    if fixture:
        check(descriptor == [1, 4, 1], descriptor)
        descriptor = [0, total, 1]
    return [[descriptor, control], list(vector_body(functions["rotate_scope_0"], x_type))]


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--batch", type=int, required=True)
    parser.add_argument("--tokens", type=int, required=True)
    parser.add_argument("--heads", type=int, required=True)
    parser.add_argument("--fixture", action="store_true", help="Reproduce the single-tile program.json")
    args = parser.parse_args()
    print(json.dumps(project(json.load(sys.stdin), **vars(args)), separators=(",", ":")))
