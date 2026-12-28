# rotary_embedding 的 HIVM 导出与轨迹验证

[参数化验证](#参数化验证) · [验证命令](#验证命令) · [单 tile 回归](#单个-tile-的回归用例) · [环境配置](#环境配置与回归检查) · [内存规则与边界](../../lean/semantics.md#内存)

## 参数化验证

[验证说明](verification.md) 包含 TLA 源码、旋转公式、循环不变式和公理。对[已验证的 19 份投影](report.md#验证范围)，每份固定批次、序列长度和注意力头数，允许任意输入及大于零的网格大小 `G`。Lean 证明所有合法终止轨迹族在精确有理数模型下的输出满足旋转公式。每个实例的 UB 私有，X 和 CS 只读，OUT 根据已证明互不重叠的写入记录合并。数学整数模型要求实际索引运算无溢出。

### 从正确性定理阅读源码

1. [Instance.rotate_correct](Instance.lean) 使用投影的 B、S、H 和任意正的网格大小。结论中的 [Spec](Specification.lean) 只依赖输入、形状、算术和输出读取函数。`InstructionSpec` 保留任意算术模型的指令顺序，`Spec` 在 `Rat` 上给出旋转公式。
2. 两个前提使用同一个 `Instance.run`。[VF.GridExecution.Launch 和 DoneGrid](../../lean/CoreLanguage/Axiomatic/VF.lean#L284-L285) 分别检查[五组公理](../../lean/semantics.md)与终止条件。
3. [Compiled.execution](Compiled.lean) 使用 `lower` 解码的入口和 [Fine.machine](VectorEvents.lean)。每个 block 一条轨迹，VLoad 与 VStore 分别读取和修改事件当时的 UB。[AVE.dependencies 和 AVE.storeFunctions](../../lean/CoreLanguage/Axiomatic/AVEEvents.lean) 对同一份 `vectorOps` 分别提取依赖、生成按 Store 编号索引的求值函数。E1 在每次写入时，只用同次调用已经取得的依赖读值计算该结果。
4. `decoded_control` 检查协议，`event_code` 核对指令编号、地址、屏障和寄存器依赖，`event_values` 核对每个写入函数在部分读记录上的计算。`refines` 联系顺序计算和指令公式。`Fine.refine_grid` 将实际输出和写入次数传给循环证明。

| 模块 | 证明内容 |
| --- | --- |
| [Grid.lean](Grid.lean) | 根据 `iterations` 证明实例分工、地址范围和不同实例的输出地址互不重叠 |
| [Pipeline.lean](Pipeline.lean) | 使用通用规则 `Completion.check_loop` 证明任意轮数下的队列、令牌、UB 内容和写入记录满足循环不变式 |
| [Kernel.lean](Kernel.lean) | 将 `forLoop` 的发射序列与循环不变式联系起来，使用 `SingleStream.verify` 覆盖每个实例内合法的发射与完成交错 |
| [General.lean](General.lean) | 对任意算术模型证明写入唯一性、`InstructionSpec` 和前缀可延伸性，在 `Rat` 上证明 `Spec` |
| [VectorEvents.lean](VectorEvents.lean) | 定义 UB 地址、读写及真实执行，另列逐向量证明目标 |
| [VectorProof.lean](VectorProof.lean) | 证明原地更新前已读取旧值，任意合法的内部执行前缀都可补齐，最终 X 等于顺序计算 |
| [Refinement.lean](Refinement.lean) | `isolate` 从队列证书推出访存隔离，`forward` 和 `backward` 分别证明任意执行的精化和后续执行的存在性 |
| [AccessSafety.lean](AccessSafety.lean) | 以控制、同步和依赖允许的下一次访问为起点，证明 DMA 与 VF 访问的字节范围、权限、有效数据使用和完成可行性 |
| [MemoryExamples.lean](MemoryExamples.lean) | 反例覆盖越界别名、物理域外尝试、掩码、未初始化传播、越权、重复写与缺少同步 |
| [Compiled.lean](Compiled.lean) | 解码控制程序，`values` 证明 [顺序计算](VectorCall.lean) 满足逐向量公式 |
| [Instance.lean](Instance.lean) | 为具体投影证明执行存在、前缀安全、可延伸性、逐元素写入唯一性和两种输出规格 |

### 验证命令

在仓库根目录执行 [Lake 构建和独立检查](../../lean/README.md#检查命令)。Lake 和 VS Code 对 `Instance.lean` 使用 [family.json](family.json)，对应 `B=4、S=2048、H=1` 的实际 HIVM 投影。`make family` 通过 `ROPE_PROJECTION` 指定本次编译生成的文件，检查所选参数的实例。

只检查参数化证明时，在仓库根目录执行

```sh
make -f artifacts/rotary_embedding/Makefile general
LEAN_PATH="$PWD/_build/rope/check/lean" leanchecker -v CoreLanguage.Axiomatic Grid Pipeline Kernel VectorCall Specification General VectorEvents VectorProof Refinement AccessSafety Compiled
```

按下文配置好 `BIN` 和 `TLA_SRC` 后，可为任意符合源程序要求且循环上界可表示为有符号 i32 的形状编译并检查 HIVM。例如

```sh
make -f artifacts/rotary_embedding/Makefile family B=2 S=120 H=8 BUILD=_build/rope/family BIN="$BIN" TLA_SRC="$TLA_SRC"
LEAN_PATH="$PWD/_build/rope/family/lean" leanchecker -v CoreLanguage.Axiomatic Grid Pipeline Kernel VectorCall Specification General VectorEvents VectorProof Refinement AccessSafety Compiled Instance
```

在这个命令中，编译期常量决定了 60 个 tile 和向量函数的指令。运行时网格大小仍为参数。
编译器在 `_build/rope/family/ir/builtin_module_no-symbol-name/0_convert-hivm-to-std.mlir` 导出模块。
投影器检查循环边界、视图、传输模式和偏移表达式。Lean 检查指令及其语义，MLIR 解析、投影和编译器的正确性属于信任前提。

## 单个 tile 的回归用例

[rotate.hivm.mlir](rotate.hivm.mlir) 是 BiShengIR 在 `convert-hivm-to-std` 执行前导出的完整模块。
输入来自 TLA Kernels 的 `src/tla_kernels/_kernels/rope.py` 中的 `@tla.jit rotate`。
[frontend.py](frontend.py) 直接调用 TLA 的 `TLASTSource`、`ttir` 和 `ttadapter` 阶段。
[Makefile](Makefile) 把前端推断出的同步选项传给 `bishengir-compile`，使用
`--only-run-hivm-pipeline`。编译目标为 Ascend950PR_9579，设备配置为 28 个 AIC 和 56 个 AIV。
本例无需 NPU，未生成设备二进制。

| 实参 | 取值 |
| --- | --- |
| 编译期常量 | B=1，S=4，H=1，算子内部固定 D=128，BT=4 |
| 启动配置 | grid=(1,1,1)，block id=0，执行一个 AIV 程序实例 |
| `%arg2` | X，连续 FP32，形状 [1,4,1,128] |
| `%arg3` | CS，连续 FP32，形状 [4,128]，每行前半部分为 cos，后半部分为 sin |
| `%arg4` | OUT，形状和类型与 X 相同 |
| `%arg5` 至 `%arg7` | 三个网格维度，取值均为 1 |

假设 GM 的三个区域分别提供 512 个 FP32 元素，相互独立，X 和 CS 已初始化。
两个 UB 区域分别为 CS 的 [0,2048) 和 X 的 [2048,4096)，单位为字节。
循环起点为 0，终点为 1，步长为 1。两个 GM 输入各搬入一次，X 在 UB 中原地旋转，随后完整写回 OUT。

### 回归用例的证明对象

[mlir_frontend.py](../../scripts/mlir_frontend.py) 通过 `bishengir-opt` 和 xDSL 产生
`mlir-module-1`。[project.py](project.py) 检查控制流、视图、缓冲区、AVE 传输模式和掩码。
[program.json](program.json) 保存循环的三个边界参数、循环之前的指令、循环体、循环之后的指令，以及 50 条向量函数 SSA 指令。

[RoPE.lean](RoPE.lean) 的 `lower` 将入口指令转换为 [Core Language](../../lean/README.md) 的命令树。
`decoded` 检查命令树的结构，`typed_kernel` 证明程序良构。13 条流水线指令加上循环进入和退出时的
两个 `control` 动作，共有 15 次发射。两个控制动作不进入队列，全流水线屏障进入三个队列，共有 15 次完成。
MTE3 到 MTE2、MTE2 到 V 和 V 到 MTE3 分别拥有独立的二值令牌，第一条边使用两次。

单 tile 和参数化实例都使用五个逻辑存储区，GM X、CS、OUT 和 UB X、CS 的编号分别为 0、1、2、3、4。它们与字节地址分开。
VF 记录视图编号和相对元素偏移。视图 0 从 UB 字节 0 起算，视图 1 从字节 2048 起算。每个 FP32 占四字节，每个完整向量占 256 字节。[实际位置](VectorEvents.lean#L44-L83)决定取值和写入，[原视图](AccessSafety.lean#L10-L34)用于判断越界和程序写权限。
单 tile 的 [VF 发射](RoPE.lean#L74-L80)位于流 0，发射序号为 7。16 次 VLoad 和 8 次 VStore 共用该调用身份，按程序出现次序从 0 编至 23。独立向量可以交错执行。
VF 完成时只检查事件是否齐全并释放队列项。MTE3 读取已经更新的 UB，向输出记录追加一个 tile。

| Lean 定理 | 已证明的性质 |
| --- | --- |
| `event_code`、`event_values`、`refines`、`vector_code` | 对应真实访存和顺序计算，UB X 的八个半行各写入一次，最终输出满足逐向量公式 |
| `memory_safe`、`race_free` | 对任意合法前缀，所有已开放的读取都能取得已初始化的值，任意两个已开放操作之间没有访问冲突 |
| `access_safe` | 不预设访问成功。每个候选搬运和 VF 访存都在原对象内且满足程序写权限，有效通道使用已初始化的值 |
| `progress`、`no_deadlock`、`can_finish` | 每条合法前缀都能扩展到终止，尚未终止时存在下一事件，程序不会死锁 |
| `complete_execution`、`witnesses` | 存在满足程序语义的终止轨迹，X 和 CS 两种搬入完成次序都能产生指定输出 |
| `terminal`、`rotate_correct` | 对任意满足 `VF.trace_semantics` 和 `VF.terminated` 的轨迹，三条同步边上的令牌均已消费，GM OUT 满足 `Spec` |

`Spec` 对四行和每个半行内的 64 个位置逐一要求前半部分为 `a*c - b*s`，后半部分为 `b*c + a*s`。
其中 a、b 来自 X 的两半，c、s 来自 CS 的两半。
`General.low_eq_sub` 使用 Lean 标准库证明有理数等式 `b * (-s) + a * c = a * c - b * s`。

[RoPE.v](RoPE.v) 使用 Rocq 的同一套轨迹定义，手工实例化单次循环与同步协议。
`witnesses` 和 `legal_execution` 检查两种搬入完成次序，向量函数作为 `scope` 参数。

这份回归证明针对表中的编译配置和内存布局。VF 内部事件及精化定理在 Lean 中验证。
Rocq 保留原流水线模型。证明范围不含跨证明系统的等价性、FP32 逐位误差或后续设备代码生成。

## 环境配置与回归检查

在 UnifiedInterpreter 仓库根目录运行。Lean 4.30.0 可以单独检查通用模块、回归用例和算子证明。

```sh
make -f artifacts/rotary_embedding/Makefile lean
LEAN_PATH="$PWD/_build/rope/check/lean" leanchecker -v CoreLanguage.Axiomatic Grid Pipeline Kernel VectorCall Specification General VectorEvents VectorProof Refinement AccessSafety Compiled RoPE MemoryExamples
```

同时检查 Rocq 证明需要 Rocq 9.0.0。

```sh
make -f artifacts/rotary_embedding/Makefile proofs
```

重新编译需要 Python 3.11、xDSL 0.74.0、Triton-Ascend 3.6.0+dev20261202
及其附带的 BiShengIR 2.0.0（9af250b1545f，LLVM 19.1.7）。
该版本来自 Triton-Ascend 官方 nightly 软件源，与 TLA Kernels 验证记录中的 BiShengIR 4dae2d0b 有区别。
以下命令在独立的 Python 3.11 环境下运行。将 `TLA_SRC` 指向含有 `tla_kernels` 的目录。

```sh
mkdir -p _build/rope/tmp
export TMPDIR="$PWD/_build/rope/tmp"
python3 -m pip install -r requirements-attention.txt
python3 -m pip install --extra-index-url https://mirrors.huaweicloud.com/ascend/repos/pypi/nightly 'triton-ascend==3.6.0+dev20261202'
BIN=$(python3 -c 'from pathlib import Path; import triton; print(Path(triton.__file__).parent / "backends/ascend/bishengir/bin")')
TLA_SRC=verify_kernel/tla-kernels-main/src
make -f artifacts/rotary_embedding/Makefile all BIN="$BIN" TLA_SRC="$TLA_SRC"
```

`compile` 会重新编译源程序并逐字节比较 IR，`project` 会校验 IR 并重新生成和比较 JSON。
`proofs` 会检查两份证明并显示公理依赖。中间结果在 `_build/rope/check`。
在没有安装设备后端 `bisheng` 的主机上，BiShengIR 会报告找不到设备编译器。
本例检查 HIVM 编译命令的退出状态、导出文件内容以及 MLIR 校验结果。

| 文件 | SHA-256 |
| --- | --- |
| `_kernels/rope.py` | `b5ab0d6f74cf4d49a19e4dcda0b72d2d5c1a3da785fe34416a7ce6ddc7fa9625` |
| Triton-Ascend wheel（CPython 3.11，Linux x86-64） | `d22f68cd80d101a416c9e7a2d6a10708ed76316f95e3078abe6b2f5fc720eaff` |
| `bishengir-compile` | `62223dffc446be6c5244859ad0366db90fb1f6c63a5817c78cf1671f66a8ff34` |
| `rotate.hivm.mlir` | `64cc5e12f4895852e47350a3f70cc6e6996c162c117d008703bf17d3a4542189` |
| `program.json` | `f14e3fa2d82ca25784bd2f14edfd88233c5a8fc5e349b913d042782c7c73ea37` |
