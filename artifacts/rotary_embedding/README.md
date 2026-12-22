# rotary_embedding 的 HIVM 导出与轨迹验证

## 编译实例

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

## 证明对象

[mlir_frontend.py](../../scripts/mlir_frontend.py) 通过 `bishengir-opt` 和 xDSL 产生
`mlir-module-1`。[project.py](project.py) 检查控制流、视图、缓冲区、AVE 传输模式和掩码。
[program.json](program.json) 保存循环的三个边界参数、循环之前的指令、循环体、循环之后的指令，以及 50 条向量函数 SSA 指令。

[RoPE.lean](RoPE.lean) 的 `lower` 将入口指令转换为 [Core Language](../../lean/README.md) 的命令树。
`decoded` 检查命令树的结构，`typed_kernel` 证明程序良构。13 条流水线指令加上循环进入和退出时的
两个 `control` 动作，共有 15 次发射。两个控制动作不进入队列，全流水线屏障进入三个队列，共有 15 次完成。
MTE3 到 MTE2、MTE2 到 V 和 V 到 MTE3 分别拥有独立的二值令牌，第一条边使用两次。

外层轨迹把 GM X、CS、OUT 和 UB X、CS 分别映射到地址 0、1、2、3、4。每个单元包含八个向量。
`memory_law` 在完成时读取输入快照，调用 `Hardware.evaluate` 并检查写入地址。
向量调用的 `transfer` 要求存在合法且终止的 [AVE 内部轨迹](../../lean/CoreLanguage/Axiomatic/AVE.lean)。
每条 SSA 指令发射一次、完成一次，指令效果由 [Serial.lean](../../lean/CoreLanguage/Axiomatic/Serial.lean)
中的通用轨迹公理约束。`Serial.call_iff` 允许 Lean 内核通过计算验证这条轨迹。

| Lean 定理 | 已证明的性质 |
| --- | --- |
| `vector_trace`、`vector_unique` | 内部轨迹存在，任何满足顺序调用约束的轨迹都按顺序写入 UB X 的八个半行各一次，并产生同一组表达式 |
| `memory_safe`、`race_free` | 对任意合法前缀，所有已开放的读取都能取得已初始化的值，任意两个已开放操作之间没有访问冲突 |
| `progress`、`no_deadlock`、`can_finish` | 每条合法前缀都能扩展到终止，尚未终止时存在下一事件，程序不会死锁 |
| `complete_execution`、`witnesses` | 存在满足程序语义的终止轨迹，X 和 CS 两种搬入完成次序都能产生指定输出 |
| `terminal`、`rotate_correct` | 对任意满足 `trace_semantics` 和 `terminated` 的轨迹，三条同步边上的令牌均已消费，GM OUT 满足 `Spec` |

`Spec` 对四行和每个半行内的 64 个位置逐一要求前半部分为 `a*c - b*s`，后半部分为 `b*c + a*s`。
其中 a、b 来自 X 的两半，c、s 来自 CS 的两半。符号表达式解释到满足乘法与取负关系、加法交换律、
减法定义的任意数值类型。证明假设计算原语语义正确，忽略浮点误差。

[RoPE.v](RoPE.v) 使用 Rocq 的同一套轨迹定义，手工实例化单次循环与同步协议。
`witnesses` 和 `legal_execution` 检查两种搬入完成次序，向量函数作为 `scope` 参数。

证明针对这里的编译配置和内存布局。MLIR 解析、Python 投影、外层将向量函数视为一次原子完成、
Lean 与 Rocq 定义之间的对应关系仍需信任。证明范围不含其他启动配置、FP32 逐位误差或后续设备代码生成。

## 复现

在 UnifiedInterpreter 仓库根目录运行。Lean 4.30.0 可以单独检查通用模块、回归用例和算子证明。

```sh
make -f artifacts/rotary_embedding/Makefile lean
LEAN_PATH="$PWD/_build/rope/check/lean" leanchecker -v CoreLanguage.Axiomatic RoPE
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
make -f artifacts/rotary_embedding/Makefile all BIN="$BIN" TLA_SRC=verify_kernel/tla-kernels-main/src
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
