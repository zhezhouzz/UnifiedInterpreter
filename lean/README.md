# Core Language 的公理化轨迹语义

## Rocq 与 Lean 的对应关系

通用定义位于 `CoreTrace` 命名空间。类型名称使用 Lean 的首字母大写形式，谓词和定理沿用 Rocq 的名称。

| Rocq 源文件 | Lean 源文件 | 定义和证明 |
| --- | --- | --- |
| [Syntax.v](../rocq/CoreLanguage/Axiomatic/Syntax.v) | [Syntax.lean](CoreLanguage/Axiomatic/Syntax.lean) | 值域、操作数、九种命令、内存、硬件参数、硬件约束、类型检查和程序良构性 |
| [Events.v](../rocq/CoreLanguage/Axiomatic/Events.v) | [Events.lean](CoreLanguage/Axiomatic/Events.lean) | 队列项、发射与完成事件、局部环境、动态分配、分支和循环的控制序列、候选轨迹 |
| [TraceSemantics.v](../rocq/CoreLanguage/Axiomatic/TraceSemantics.v) | [TraceSemantics.lean](CoreLanguage/Axiomatic/TraceSemantics.lean) | 队列、令牌和内存投影，逐前缀公理，程序语义、终止、死锁和竞争，前缀封闭性与本地通知定理 |
| [SerializedTrace.v](../rocq/CoreLanguage/Axiomatic/SerializedTrace.v) | [SerializedTrace.lean](CoreLanguage/Axiomatic/SerializedTrace.lean) | 逐事件检查、轨迹片段及拼接定理，`checked_iff_laws` 证明逐事件检查与前缀公理等价 |

`Hardware.evaluate` 是输入快照与写入补丁之间的关系。硬件可以有多条指令流和任意编号的数据管道。
`trace_semantics h alloc P env m t` 要求轨迹的发射投影满足 `candidate`，每个事件在它之前的历史上满足
`queue_law`、`flag_law` 和 `memory_law`。`program_semantics` 还要求程序良构、参数类型一致，并量化分配函数。
判断一个完整执行时，需要同时证明轨迹合法和 `terminated`。判断竞争时，`opened_access` 考察所有已经越过等待与屏障的在途操作。

Rocq 的 `Forall` 在 Lean 中写作对列表成员的全称量化，`nth_error` 对应 `xs[j]?`，
`prefix` 对应 `is_prefix`，`key_eq` 由 `Key` 的 `DecidableEq` 实例提供。
两个证明系统分别检查证明项。跨系统语义等价性尚未形式化。

## 轨迹扩展和验证定理

- [Serial.lean](CoreLanguage/Axiomatic/Serial.lean) 将顺序调用表示为独立的内部轨迹。
  `Serial.call` 要求指令投影与程序相同，每次发射紧接着相应的完成事件，并满足通用的
  `trace_semantics` 和 `terminated`。局部状态保存在该调用的内存单元 0。
  `Serial.call_iff` 证明产生指定结果的内部轨迹存在，当且仅当对指令列表执行 `foldlM` 得到该结果。
- [AVE.lean](CoreLanguage/Axiomatic/AVE.lean) 通过 `Serial.call` 解释连续视图上的向量指令。
  参数包括向量宽度、视图形状和通道数值类型。当前支持索引常量、ALL 掩码、连续向量读取、
  逐通道取负、乘法、乘加和掩码写入。每次访问检查维度范围、向量起点和实际缓冲区范围。
- [Completion.lean](CoreLanguage/Axiomatic/Completion.lean) 的 `Calculator` 要求提供可访问性和原语计算的判定函数及其等价证明。
  `choices_iff` 证明在所有非空队列都被枚举时，列举的完成事件恰好满足三条轨迹公理。
  `safe_sound` 证明读取已初始化且不存在 `race`。证书深度耗尽时，所有队列必须为空并满足指定后置条件。
- [SingleStream.lean](CoreLanguage/Axiomatic/SingleStream.lean) 的 `verify` 适用于单条流且控制序列仅含
  `control`、`submit` 和 `fence` 的程序。补充发射剩余动作只在队列末尾增加元素。
  `fill_done` 证明补充发射与已有合法完成事件可以交换次序，`invariant` 据此覆盖任意合法的发射与完成交错。
  `Verified` 给出读取初始化、无竞争、终止后置条件，以及从当前前缀继续执行到终止的存在性。
  动态分配和标量等待会改变内存或令牌，使用这些动作的程序可以直接使用通用前缀公理、`checked` 和 `fragment`。

[ResourceExamples.lean](CoreLanguage/Axiomatic/ResourceExamples.lean) 检查提前发射等待、错误事件编号引起的死锁、
冲突复制的两种完成次序、屏障、正负步长、提前返回、零步长、分支分配和多接收者广播。
[RoPE.lean](../artifacts/rotary_embedding/RoPE.lean) 给出了从编译器导出结果到算子数学规格的具体实例。

## 检查命令

使用 Lean 4.30.0，在仓库根目录执行以下命令。编译产物位于 `_build/lean`。

```sh
make -f lean/Makefile
LEAN_PATH="$PWD/_build/lean" leanchecker -v CoreLanguage.Axiomatic
```
