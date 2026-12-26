# Core Language 的公理化轨迹语义

## 从算子定理阅读轨迹规则

从 [Instance.rotate_correct](../artifacts/rotary_embedding/Instance.lean) 进入 `run`。
[VF.lean](CoreLanguage/Axiomatic/VF.lean) 中的 `VF.GridExecution.Launch` 和
`DoneGrid` 对同一组独立的实例分别检查 `VF.trace_semantics` 和 `VF.terminated`。
单条轨迹可以停在执行中途。终止要求控制序列完整且所有队列为空。
每个 block 使用一条轨迹。`outer` 保留原流水线事件，`internal` 带有动态调用编号、访存或屏障标签及可选向量值。

| 合取项 | 定义和依赖 |
| --- | --- |
| `A_control` | [Events](CoreLanguage/Axiomatic/Events.lean) 的 `candidate` 检查发射前缀。内部标签必须属于当前调用且只出现一次。所有标签齐全后 VF 才能以空 patch 完成 |
| `A_sync` | [Synchronization](CoreLanguage/Axiomatic/Synchronization.lean) 的 `queue_law`、`flag_law` 检查流水线。内部操作要求调用位于队首，`ordered` 检查方向性屏障 |
| `A_memory` | [Memory](CoreLanguage/Axiomatic/Memory.lean) 的 `access_law` 处理普通事件。VLoad 采样当前地址，VStore 要求写入成功并立即更新共享内存 |
| `A_data` | [DataFlow](CoreLanguage/Axiomatic/DataFlow.lean) 的 `data_law` 处理普通操作。VStore 的值由本次调用已经采样的寄存器输入确定 |

`VF.project` 删除内部事件，保持发射、完成及其相对次序。`VF.history_sync` 证明每个前缀的 pending 队列和令牌保持一致。
`VF.sync_projection` 将投影中的每个事件定位到原轨迹前缀，推出原 `CoreTrace.A_sync`。数据精化由算子单独证明。

[AVEEvents.lean](CoreLanguage/Axiomatic/AVEEvents.lean) 的 `AVE.scan` 用实际地址和已取得的样本计算寄存器值，未就绪的输入沿运算传播。
VST_VLD 要求屏障之前的写入先完成，屏障之后的读取再执行。该屏障不消费 PIPE_V 令牌。
当前接口为一个指定的 AIV 流和向量管道配置一个 VF 入口，队首调用按次序执行。
同一次调用内每个逻辑地址各允许一次加载和一次存储，视图映射由实例提供。
普通 DMA 沿用完成时读取并提交 patch 的粒度。未建模 DMA 拆分、同址多次同向访问或物理设备的缓存协议。

[History](CoreLanguage/Axiomatic/History.lean) 从 `initial` 逐事件应用 `after`，得到前缀对应的 `Observations`。
`read_at` 按该状态读取地址，`inputs_at_completion` 把这些读数与实际求值联系起来。
采样保留未初始化单元，`initialized_reads` 单独表达初始化性质。`memory_law` 合并单个事件的访问和求值条件，
`operation_iff` 和 `memory_data_iff` 给出展开后的等价式。判定器与规则的等价性见 `checked_iff_laws`。

## Rocq 与 Lean 的对应关系

通用定义位于 `CoreTrace` 命名空间。类型名称使用 Lean 的首字母大写形式，谓词和定理沿用 Rocq 的名称。

| Rocq 源文件 | Lean 源文件 | 定义和证明 |
| --- | --- | --- |
| [Syntax.v](../rocq/CoreLanguage/Axiomatic/Syntax.v) | [Syntax.lean](CoreLanguage/Axiomatic/Syntax.lean) | 值域、操作数、九种命令、内存、硬件参数、硬件约束、类型检查和程序良构性 |
| [Events.v](../rocq/CoreLanguage/Axiomatic/Events.v) | [Events.lean](CoreLanguage/Axiomatic/Events.lean) | 队列项、发射与完成事件、局部环境、动态分配、分支和循环的控制序列、候选轨迹 |
| [TraceSemantics.v](../rocq/CoreLanguage/Axiomatic/TraceSemantics.v) | [TraceSemantics.lean](CoreLanguage/Axiomatic/TraceSemantics.lean) | 汇总各项规则，定义程序语义、终止、死锁和竞争，证明前缀封闭性与本地通知定理 |
| [SerializedTrace.v](../rocq/CoreLanguage/Axiomatic/SerializedTrace.v) | [SerializedTrace.lean](CoreLanguage/Axiomatic/SerializedTrace.lean) | 逐事件检查、轨迹片段及拼接定理，`checked_iff_laws` 证明逐事件检查与前缀公理等价 |

`program_semantics` 还要求程序良构、参数类型一致，并量化分配函数。
判断竞争时，`opened_access` 考察所有已经越过等待与屏障的在途操作。

Rocq 的 `Forall` 在 Lean 中写作对列表成员的全称量化，`nth_error` 对应 `xs[j]?`，
`prefix` 对应 `is_prefix`，`key_eq` 由 `Key` 的 `DecidableEq` 实例提供。
两个证明系统分别检查证明项。跨系统语义等价性尚未形式化。

## 轨迹扩展和验证定理

- [Arithmetic.lean](CoreLanguage/Axiomatic/Arithmetic.lean) 中的 `Arithmetic α` 给出元素类型 `α` 上的取负、加、减、乘、除五个函数。模型中没有代数公理。
  `Arithmetic.rational` 使用精确有理数，`Arithmetic.natural` 使用自然数，减法在零处截断。
- [AVE.lean](CoreLanguage/Axiomatic/AVE.lean) 中的 `AVE.step arith layout` 接收算术模型和视图布局，
  根据当前状态及单条向量指令返回 `Option State`。
  `register_use` 证明寄存器读取使用最近一次写入该编号的值。
  `vmula` 按 `arith.add acc (arith.mul left right)` 计算。当前支持索引常量、ALL 掩码、连续向量读取、
  逐通道取负、乘法、乘加和掩码写入。每次访问检查维度范围、向量起点和实际缓冲区范围。
- 可选的 [Serial.lean](CoreLanguage/Axiomatic/Serial.lean) 将顺序调用表示为独立的轨迹。
  `Serial.call` 要求指令投影与程序相同，每次发射紧接着相应的完成事件，并满足通用的
  `trace_semantics` 和 `terminated`。`Serial.call_iff` 证明这种轨迹存在当且仅当 `foldlM` 得到指定结果。
  单独导入 [AVESerial.lean](CoreLanguage/Axiomatic/AVESerial.lean) 可使用 `AVE.call` 和 `AVE.call_iff`。
- [Completion.lean](CoreLanguage/Axiomatic/Completion.lean) 的 `Calculator` 要求提供可访问性和原语计算的判定函数及其等价证明。
  `visible` 将候选范围限制到队列中第一个等待或屏障为止，包含该条目。
  `choices_iff` 证明在所有非空队列都被枚举时，列举的完成事件恰好满足逐事件检查条件。
  `safe_sound` 证明读取已初始化且不存在 `race`。证书深度耗尽时，所有队列必须为空并满足指定后置条件。
  `check_loop` 由空循环、末轮和普通一轮的证明推出任意有限次迭代的结论。参数 `ready` 描述轮首状态，
  `advance` 更新抽象状态，`goal` 描述终止条件。适用于每轮完成次数固定且能恢复轮首不变式的协议。
- [SingleStream.lean](CoreLanguage/Axiomatic/SingleStream.lean) 的 `verify` 适用于单条流且控制序列仅含
  `control`、`submit` 和 `fence` 的程序。补充发射剩余动作只在队列末尾增加元素。
  `fill_done` 证明补充发射与已有合法完成事件可以交换次序，`invariant` 据此覆盖任意合法的发射与完成交错。
  `Verified` 给出读取初始化、无竞争、终止后置条件，以及从当前前缀继续执行到终止的存在性。
  动态分配和标量等待会改变内存或令牌，使用这些动作的程序可以直接使用通用前缀公理、`checked` 和 `fragment`。

[ResourceExamples.lean](CoreLanguage/Axiomatic/ResourceExamples.lean) 检查提前发射等待、错误事件编号引起的死锁、
冲突复制的两种完成次序、屏障、正负步长、提前返回、零步长、分支分配和多接收者广播。
[VFExamples.lean](CoreLanguage/Axiomatic/VFExamples.lean) 检查等待和管道屏障、提前通知、重复或伪造访问、
调用编号、屏障方向和缺失、写后读以及独立 DMA 在 VF 期间完成的完整轨迹。
[rotary_embedding](../artifacts/rotary_embedding/verification.md) 使用循环归纳证明任意合法形状和网格上的旋转公式，
并用实际编译器导出的向量指令检查每个具体形状。

## 检查命令

用 VS Code 打开 `UnifiedInterpreter` 仓库根目录。Lean 4 扩展通过 [lean-toolchain](../lean-toolchain) 选择 Lean 4.30.0，通过 [lakefile.toml](../lakefile.toml) 解析 `CoreLanguage` 和算子模块。若配置变更前已打开文件，执行命令面板中的 `Lean 4: Server: Restart Server`。

在仓库根目录执行以下命令，检查通用语义和旋转位置编码示例。Lake 将编译产物放在 `.lake/build`。

```sh
lake build --wfail
lake env leanchecker -v CoreLanguage.Axiomatic Grid Pipeline Kernel VectorCall Specification General VectorEvents VectorProof Refinement Compiled Instance RoPE
```

只使用 Makefile 检查通用模块时，编译产物位于 `_build/lean`。

```sh
make -f lean/Makefile
LEAN_PATH="$PWD/_build/lean" leanchecker -v CoreLanguage.Axiomatic
```
