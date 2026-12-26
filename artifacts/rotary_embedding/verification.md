# rotary_embedding 的 Lean 验证

## 算子做了什么

`rotary_embedding` 用旋转位置编码（RoPE）把序列中的位置信息引入向量。输入 `X` 和输出 `OUT` 的形状为 `[B,S,H,128]`，其中 `B` 表示批次大小，`S` 表示序列长度，`H` 表示注意力头数。同一位置的所有批次和注意力头共享形状为 `[S,128]` 的 `CS` 表。

每个位置的向量分成前后两半。第 0 个分量与第 64 个分量配对，第 1 个与第 65 个配对，依此类推，形成 64 个二维向量。算子从 `CS` 对应行的前 64 列读取余弦值，从后 64 列读取正弦值，分别旋转每一对分量，再把结果写回对应位置。角度由调用方提供的表决定。

例如，某一对分量为 $(3,4)$，对应的余弦值为 0、正弦值为 1，旋转角度就是 $90^\circ$，输出为 $(-4,3)$。

## 验证的源程序

源程序来自 TLA Kernels 的 `tla_kernels/_kernels/rope.py`。按照 `tla_kernels/_ops/rope.py` 的输入约束，[Shape](Grid.lean) 要求 $B>0$、$S>0$、$4\mid S$、$1\le H\le16$。源程序规定每轮处理 4 个位置，每个头有 128 个分量。Lean 允许任意正的一维网格大小 $G$，包括调用方实际使用的 $\min(\text{向量核心数},B\cdot S/4)$。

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

## HIVM IR 的生成

给定编译期参数 `B`、`S`、`H`，使用Ascend 标准工具链（Triton-Ascend 和 BiShengIR）编译 `rotate`。[编译命令](Makefile#L29-L37) 指定 `--target=Ascend950PR_9579` 和 `--only-run-hivm-pipeline`，通过 `--mlir-print-ir-before=convert-hivm-to-std` 导出用于验证的 HIVM IR。

## 循环如何验证

[stream_plan](../../lean/CoreLanguage/Axiomatic/Events.lean) 用 `iterations` 和 `foldr` 定义有限循环的发射序列。[Pipeline.plan](Kernel.lean) 和 [Shape.work_eq](Grid.lean) 从该定义推出程序实例 $p$ 按顺序处理 $t=p+kG<B(S/4)$ 的所有 tile。每个 tile 属于唯一的实例 $p=t\bmod G$，对应表中的第 $t\bmod(S/4)$ 个 tile。

[check_loop](../../lean/CoreLanguage/Axiomatic/Completion.lean) 对剩余迭代列表归纳。[loop_invariant](Pipeline.lean) 允许任意历史写入记录 $L$ 和两个 UB 缓冲区的任意旧内容。设剩余列表为 $I$，单轮结果为 $R(t)$，则终止时从新到旧的写入记录为

$$
\operatorname{reverse}(\operatorname{map}(R,I))\mathbin{+\!+}L.
$$

普通一轮的两种搬入完成次序都产生同一条新记录。归纳步骤把该记录加入 $L$，对剩余列表使用归纳假设。空循环和最后一轮分别检查退出等待与屏障。$10|I|+5$ 是流水线完成事件数。每轮另有 $8+8H$ 次向量读取和 $8H$ 次向量写入。

## 向量函数与流水线

[Instance.run](Instance.lean) 使用 `lower` 解码出的入口和 [Fine.machine](VectorEvents.lean)。每条内部事件包含动态调用编号、访存或屏障标签和可选向量值。第 $i$ 个 CS、X 向量分别位于 UB 字节偏移 $256i$、$2048+256i$，每次访问 64 个 FP32 元素。VLoad 读取事件前的 UB。VStore 在该事件处更新一个向量。只有全部事件完成后才能移除队列中的调用条目。

[VF.sync_projection](../../lean/CoreLanguage/Axiomatic/VF.lean) 证明删除内部事件后，原有的队列和令牌公理成立。投影保留 VF 完成事件的空写入记录。输出正确性另由以下证明建立。

1. [Pipeline.audit](Pipeline.lean) 检查循环证书中的每个非终止状态。[Fine.isolate](Refinement.lean) 将检查结果传回实际前缀，证明 VF 可执行时，两个缓冲区已初始化，其他条目不能完成。其他指令仍可发射。
2. [Consistent.advance](VectorProof.lean) 证明每次写入都依赖对应 X 向量的旧值。已读取的数据保留在调用内，已写入的向量满足指令公式，未写入的向量仍为入口值。`Consistent.finished` 证明整个 X 缓冲区在完成时等于顺序计算结果。
3. [Fine.forward 和 Fine.backward](Refinement.lean) 分别将合法前缀对应到循环证书轨迹，并把后续执行展开为可继续的细化轨迹。`Fine.refine_grid` 证明终止时的输出和写入次数一致。

## 算术模型

[Arithmetic α](../../lean/CoreLanguage/Axiomatic/Arithmetic.lean) 给出元素类型 `α` 上的 `neg`、`add`、`sub`、`mul` 和 `div` 五个函数。它只包含运算定义。地址和向量编号使用 `Nat`，循环区间使用 `Int`。

[AVE.scan](../../lean/CoreLanguage/Axiomatic/AVEEvents.lean) 根据实际指令、布局和本次调用已经取得的读值求出寄存器值。尚未完成的读取用 `none` 表示，依赖它的写入无法执行。每个向量有 64 个通道，逐通道使用同一个算术模型。独立访存无需按源码全序完成。

`event_code` 核对任意部分采样下的访存和算术。`vector_success`、`vf_returns` 和 `checked` 验证 [VectorCall.execute](VectorCall.lean) 的顺序计算、写入次序和视图外不变性。`refines` 联系两者，`decoded_control` 将入口与循环证明使用的同步协议联系起来。

设 $x,y$ 为输入向量的两个分量，$c,u$ 为对应的余弦和正弦值。

- 对任意 `arith`，`Instance.instruction_correct` 证明两个结果依次为 $y(-u)+xc$ 和 $yc+xu$。其中每次取负、乘法和加法都调用同一个模型。
- 对 `Arithmetic.rational`，`General.low_eq_sub` 用 `Rat.mul_neg`、`Rat.add_comm` 和 `Rat.sub_eq_add_neg` 证明 $y(-u)+xc=xc-yu$。由此得到 `Instance.rotate_correct`。

`Arithmetic.natural` 使用自然数运算，取负定义为 `0 - x`，结果恒为零。因此自然数模型可以检查指令求值次序，无法表示示例中的 $-4$。

## 验证的性质

**功能正确性**由 [Instance.rotate_correct](Instance.lean) 给出。[General.rotate_correct](General.lean) 对任意合法形状把向量结果推导到整个网格。每份编译投影给定 B、S、H，网格大小可以取任意正整数。对于任意有理数输入和任意合法且终止的轨迹族，取任意 $b<B$、$s<S$、$h<H$、$j<64$。令 $x=X[b,s,h,j]$、$y=X[b,s,h,j+64]$、$c=CS[s,j]$、$u=CS[s,j+64]$，则

$$
\begin{aligned}
OUT[b,s,h,j] &= x c - y u, \\
OUT[b,s,h,j+64] &= y c + x u.
\end{aligned}
$$

| 其他已证明的性质 | Lean 定理 |
| --- | --- |
| X、OUT 和 CS 地址在范围内，不同实例的输出地址互不重叠 | `Shape.x_bound`、`Shape.cs_bound`、`Shape.disjoint` |
| 每个 tile 和每个 OUT 元素都恰好写入一次 | `Fine.refine_grid`、`General.exactly_once`、`Instance.element_once` |
| 各实例合法前缀读取已初始化、无竞争、无死锁，任意合法轨迹族可延伸至终止 | `Instance.prefix_safe`、`Instance.grid_can_finish` |
| 通过检查的编译结果存在终止执行，所有合法终止执行均满足旋转公式 | `Instance.exists_execution`、`Instance.rotate_correct` |

## 用到的公理与假设

**轨迹公理。** [轨迹语义](../../lean/CoreLanguage/Axiomatic/VF.lean) 由四项约束组成。`A_control` 通过 `candidate` 约束发射顺序，并检查每次调用的内部事件归属、唯一性和完成条件。

- `A_sync` 使用原 `queue_law` 和 `flag_law`。内部访问要求调用处于队首。VST_VLD 等待先前写入并约束后续读取。RoPE 投影中没有内部屏障。
- `A_memory` 检查普通操作的地址与写入范围，并按内部事件发生的时刻读写 UB。
- `A_data` 对普通操作使用 `Hardware.evaluate`，对 VStore 检查来自已完成读取的实际计算结果。

**执行假设。** X、CS 和 OUT 的内存区域互不重叠，X 和 CS 已初始化。每个 block 使用一条轨迹，UB 私有，输入只读，按地址合并输出记录。DMA 在完成事件中读取和写入整块数据。VF 使用连续对齐的完整向量，同次调用中每个逻辑地址各读、写至多一次。

**验证边界。** 假定计算原语符合所选模型，实际设备上的索引、循环递增和地址计算均无溢出。精确有理数模型未覆盖 FP32 舍入误差和特殊值。源程序编译、MLIR 解析、Python 投影和硬件对上述内存模型的实现仍需信任。证明没有覆盖设备二进制或多实例在共享物理内存上的全局交错语义。

**Lean 基础公理。** `#print axioms RoPE.General.rotate_correct` 和 `#print axioms RoPE.Instance.rotate_correct` 列出 `propext`（命题外延性）、`Classical.choice`（选择公理）和 `Quot.sound`（商类型的相等性）。轨迹规则在 Lean 中定义为谓词。[Instance.rotate_correct](Instance.lean) 使用投影给定的形状，调用者提供正的网格大小、输入和轨迹，并证明轨迹合法且终止。
