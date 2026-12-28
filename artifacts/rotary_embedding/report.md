# rotary_embedding 算子形式化验证报告

[范围](#验证范围) · [编译](#hivm-ir-的生成) · [性质](#已证明的性质) · [假设](#公理与假设) · [程序](#验证的源程序)

## 验证范围

Lean 已验证以下 19 组参数对应的 HIVM IR。

| 批次大小 `B` | 序列长度 `S` | 注意力头数 `H` |
| ---: | ---: | --- |
| 1 | 4 | 1、16 |
| 2 | 120 | 8 |
| 4 | 2048 | 1 至 16 的全部整数 |

- **固定参数**包括每轮处理的序列位置数 `BT=4`、每个注意力头的维度 `D=128` 和数据类型 FP32。
- **一维启动网格大小** `G`（源码中的 `tl.num_programs(0)`）可取任意正整数。
- **输入值**在 Lean 中可取任意有理数。`X` 和 `OUT` 的形状为 `[B,S,H,128]`，余弦和正弦表 `CS` 的形状为 `[S,128]`。

## HIVM IR 的生成

使用 Ascend 标准工具链（Triton-Ascend 和 BiShengIR）编译文末的 `rotate`。[编译命令](Makefile#L29-L37) 指定 `--target=Ascend950PR_9579` 和 `--only-run-hivm-pipeline`，通过 `--mlir-print-ir-before=convert-hivm-to-std` 导出 HIVM IR。

## 已证明的性质

**旋转位置编码的功能正确性。** 对任意批次、序列位置 $r$ 和注意力头，令 $x,y$ 为输入向量的第 $j$ 和第 $j+64$ 个分量，$c=CS[r,j]$，$s=CS[r,j+64]$，其中 $0\le j<64$。对各实例内任意合法的指令发射与完成顺序，终止时的[输出](Specification.lean#L10-L20)均满足

$$
(\mathrm{OUT}_j,\mathrm{OUT}_{j+64})=(xc-ys,\;yc+xs).
$$

两个输出位置相隔 64 个分量。前半输出为 x 乘余弦减去 y 乘正弦，后半输出为 y 乘余弦加上 x 乘正弦。这是精确有理数下的结果。

- **内存安全。** [访问安全定理](Instance.lean#L110-L117)覆盖合法前缀中可尝试的搬运和向量访存。它们能完成，访问未越出原视图，写入符合程序权限，使用的数据已初始化。
- **写入与并发安全。** 每个输出元素恰好写入一次。不同实例的输出地址互不重叠，各实例内部无数据竞争。
- **执行进展。** 无死锁，任意合法执行前缀都可以继续执行至终止。

## 公理与假设

- **轨迹公理。** [五组公理](../../lean/semantics.md) 分别约束控制流、同步、内存、寄存器依赖和计算。每次向量写入生效前必须取得它依赖的读值，写入值由同次调用已记录的依赖读取按实际指令计算。缺值或结果不符时，写入不能发生。Lean 已证明删除内部事件后仍满足原流水线同步公理，并单独证明 RoPE 的实际写入与顺序计算结果一致。
- **执行假设。** `X`、`CS`、`OUT` 互不重叠，输入已初始化且只读。每个 block 拥有私有缓冲区（UB）和一条轨迹，按地址合并输出记录。每次向量访问处理 64 个元素，DMA 按整块完成建模。
- **算术模型。** [精确有理数运算](../../lean/CoreLanguage/Axiomatic/Arithmetic.lean) 用于解释数据元素。Lean 已证明 $y(-s)+xc=xc-ys$。即后半分量乘负正弦再加前半分量乘余弦，等于前半分量乘余弦减去后半分量乘正弦。假设计算原语符合模型，索引和地址运算无溢出。证明未覆盖 FP32 舍入误差和特殊值。
- **Lean 基础公理。** 命题外延性（`propext`）、选择公理（`Classical.choice`）和商类型相等性（`Quot.sound`）。

验证依赖 MLIR 解析和 HIVM 到 Lean 的转换正确。证明范围限于上述 19 组 HIVM IR 的轨迹模型，未覆盖编译器本身、设备二进制或共享物理内存上的全局交错执行。

## 验证的源程序

源文件为 TLA Kernels 的 `tla_kernels/_kernels/rope.py`。

```python
import triton.language as tl
import triton.language.extra.tla as tla


@tla.jit
def rotate(X, CS, OUT, B: tla.constexpr, S: tla.constexpr, H: tla.constexpr):
    BT: tla.constexpr = 4
    D: tla.constexpr = 128
    tiles_per_sequence: tla.constexpr = S // BT
    x_ub = tla.alloc((BT, H, D), tla.float32, space="ub")
    cs_ub = tla.alloc((BT, D), tla.float32, space="ub")
    for tile in tla.range(tla.program_id(0), B * tiles_per_sequence, tl.num_programs(0)):
        x_offset = tla.cast(tile, tla.int64) * BT * H * D
        cs_offset = tla.cast(tile % tiles_per_sequence, tla.int64) * BT * D
        tla.load_gm_to_ub(tla.view(X + x_offset, (BT, H, D)), x_ub)
        tla.load_gm_to_ub(tla.view(CS + cs_offset, (BT, D)), cs_ub)
        with tla.scope.simd():
            for row in tla.static_range(BT):
                cos = tla.simd.vlds(cs_ub[row, 0], dist="NORM")
                sin = tla.simd.vlds(cs_ub[row, 64], dist="NORM")
                for head in tla.static_range(H):
                    lo = tla.simd.vlds(x_ub[row, head, 0], dist="NORM")
                    hi = tla.simd.vlds(x_ub[row, head, 64], dist="NORM")
                    lo_rotated = tla.simd.vmula(tla.simd.vmul(hi, tla.simd.vneg(sin)), lo, cos)
                    hi_rotated = tla.simd.vmula(tla.simd.vmul(hi, cos), lo, sin)
                    tla.simd.vsts(x_ub[row, head, 0], lo_rotated, dist="NORM_B32")
                    tla.simd.vsts(x_ub[row, head, 64], hi_rotated, dist="NORM_B32")
        tla.store_ub_to_gm(x_ub, tla.view(OUT + x_offset, (BT, H, D)))
```
