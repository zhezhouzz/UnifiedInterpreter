# Core Language 的公理化轨迹语义

**内部审查材料，尚未对外发送。** [工程师审查稿](semantics-questions.md)从实际指令和候选执行出发，可直接[按编号反馈](semantics-questions.md#回复方式)。[数学语义与问题索引](semantics.md#8-依据与待华为确认的问题)将 15 条规则对应到 Lean 和详细问题。下文保留代码阅读顺序、寄存器保序提问和[检查命令](#检查命令)。

**目录**　[从定理阅读规则](#从算子定理阅读轨迹规则) · [寄存器依赖问题](#待华为确认的-vf-寄存器依赖内部草稿) · [Rocq 对应关系](#rocq-与-lean-的对应关系) · [扩展与定理](#轨迹扩展和验证定理) · [检查命令](#检查命令)

## 从算子定理阅读轨迹规则

本阶段目标是把 trace semantics 表述得简明、可逐条检查。[内部语义说明](semantics.md) 按 C1–C4、S1–S6、M1–M3、D1 和 E1 列出数学约束、示例、依据和待确认问题。按以下顺序核对 Lean 实现。

1. 从 [Instance.rotate_correct](../artifacts/rotary_embedding/Instance.lean#L139-L144) 查看 [Spec](../artifacts/rotary_embedding/Specification.lean) 和 [run](../artifacts/rotary_embedding/Instance.lean#L54-L57)。每个 block 使用一条独立轨迹，流水线事件和 VF 内部事件可以交错。
2. [Launch 和 DoneGrid](CoreLanguage/Axiomatic/VF.lean#L284-L285) 共用解码程序、硬件和初始内存。前者要求合法，后者要求控制序列结束且队列清空。
3. [VF.trace_semantics](CoreLanguage/Axiomatic/VF.lean#L237-L266) 合取控制流 `A_control`、同步 `A_sync`、内存 `A_memory`、寄存器依赖 `A_dep` 和计算 `A_compute`。[逐事件规则](CoreLanguage/Axiomatic/VF.lean#L175-L223) 使用事件发生前的状态。
4. [Fine.machine](../artifacts/rotary_embedding/VectorEvents.lean#L85-L95) 对同一份实际指令调用 [AVE.dependencies 和 AVE.storeFunctions](CoreLanguage/Axiomatic/AVEEvents.lean#L72-L93)。前者提取寄存器依赖，后者按实际 SSA 为每个 Store 生成求值函数，使用 [VectorCall.lanes](../artifacts/rotary_embedding/VectorCall.lean#L13-L22) 将 [Arithmetic](CoreLanguage/Axiomatic/Arithmetic.lean#L5-L19) 逐通道应用到具体向量。
5. [Consistent.correct_store](../artifacts/rotary_embedding/VectorProof.lean#L89-L120) 证明原地写入使用旧值。[Fine.refine_grid](../artifacts/rotary_embedding/Refinement.lean#L596) 把结果和写入次数传给循环证明。单 tile 回归从 [RoPE.rotate_correct](../artifacts/rotary_embedding/RoPE.lean#L266) 进入。
6. [Instance.access_safe](../artifacts/rotary_embedding/Instance.lean#L110-L117) 单独证明下一次可尝试的访存有定义，原对象范围、写权限和有效通道均满足要求。对照 [MemoryExamples](../artifacts/rotary_embedding/MemoryExamples.lean) 中合法但不安全、以及能尝试却无法完成的例子。

[Origins](CoreLanguage/Axiomatic/Origins.lean) 以流号和本流发射序号标识一次发射。完成时用队列当前位置查回原编号，`PIPE_ALL` 的各管道完成共享发射编号。
[VF.identify](CoreLanguage/Axiomatic/VF.lean#L127-L130) 还区分同一次 VF 内按程序顺序编号的访存和屏障。[来源定理](CoreLanguage/Axiomatic/VF.lean#L399-L439)证明擦除编号可恢复原队列，并将完成、内部事件追溯到实际发射。

`VF.project` 删除内部事件，保持发射、完成及其相对次序。`VF.history_sync` 证明每个前缀的 pending 队列和令牌保持一致。
`VF.sync_projection` 将投影中的每个事件定位到原轨迹前缀，推出原 `CoreTrace.A_sync`。数据精化由算子单独证明。

普通流水线的 [History](CoreLanguage/Axiomatic/History.lean) 从 `initial` 逐事件应用 `after`，得到前缀对应的 `Observations`。
`read_at` 按该状态读取地址，`inputs_at_completion` 把这些读数与实际求值联系起来。
采样保留未初始化标记。`initialized_reads` 检查逻辑单元，[AccessSafe](../artifacts/rotary_embedding/AccessSafety.lean) 另查字节地址、每个实际使用通道的初始化和写权限。`memory_law` 合并单个事件的访问和求值条件，
`operation_iff` 和 `memory_data_iff` 给出展开后的等价式。判定器与规则的等价性见 `checked_iff_laws`。

## 待华为确认的 VF 寄存器依赖（内部草稿）

[D1 详细审查](semantics-questions.md#d1-寄存器数据依赖的顺序保证)给出第一行的计算图、缺少正弦读值时的候选执行，以及直接复制时顺序与数值的区别。

针对 Ascend950PR_9579 上同一次 SIMD VF 调用，考虑编译后实际保留的寄存器定义与使用关系（def-use）。
L 表示从 UB 取得向量值的事件，W 表示向量写入 UB 生效的事件。
顺序约束 $L <_\tau W$ 表示取值先于写入生效，允许两条指令的执行区间重叠。

在没有显式 VF 内存屏障时，请逐项确认硬件提供的保证。

1. **直接依赖**。Store 直接使用 Load 产生的向量作为写入数据，是否保证 $L <_\tau W$？
   即直接复制时，是否必须先从 UB 取到原值，写入才能生效？
2. **传递依赖**。写入数据经一条或多条寄存器运算依赖该向量，是否仍保证 $L <_\tau W$？
   即中间经过计算时，是否仍能保证原始向量已取到才写回结果？
3. **保证的含义**。上述两种情况能否保证 UB 取值与写入生效的先后顺序，还是仅保证写入值正确？
4. **地址范围**。对直接和传递依赖，同址原地覆盖和读写不同地址时是否都成立？各有什么前提？

[RoPE 第一行 low 的 HIVM 指令](../artifacts/rotary_embedding/rotate.hivm.mlir#L9-L19) 提供两个传递依赖案例，写入目标均为 X 的前 64 个元素。

| 读取的向量 | 写入数据经过的运算 | UB 地址关系 |
| --- | --- | --- |
| X 前半行的旧值 x | VMula 使用 x 和余弦值，结果写回 low | 同址覆盖 x |
| CS 后半行的正弦值 s | VNeg 取负，VMul 乘以 X 后半行，再由 VMula 累加，结果写回 low | 从 CS 读取，向 X 写入，地址不同 |

**当前模型如何约束就绪性**

[D1](CoreLanguage/Axiomatic/VF.lean#L211-L215) 要求 Store 发生前，本次调用的全部依赖读取都已发生。
[E1](CoreLanguage/Axiomatic/VF.lean#L218-L223) 用[该 Store 的求值函数](CoreLanguage/Axiomatic/VF.lean#L74-L93)检查写值。只取本次调用中已记录的依赖 Load，按指令编号区分同址读取。缺少依赖时 E1 自身也拒绝逆序，[无关读取](CoreLanguage/Axiomatic/VFExamples.lean#L395-L406)可稍后发生。另见[逆序和错误值示例](CoreLanguage/Axiomatic/VFExamples.lean#L280-L321)。

**官方依据与边界**

华为[《Ascend C 算子开发指南》](https://www.hiascend.com/doc_center/source/zh/CANNCommunityEdition/900beta2/opdevg/Ascendcopdevg/CANN%E7%A4%BE%E5%8C%BA%E7%89%88%209.0.0-beta2%20Ascend%20C%E7%AE%97%E5%AD%90%E5%BC%80%E5%8F%91%E6%8C%87%E5%8D%97%2001.pdf#page=65)（CANN 社区版 9.0.0-beta2）“流水线同步控制”中的“读写（寄存器保序）”示例展示了同址 Load 和 Store 使用同一寄存器的情况。
该示例未明确上述传递依赖及异址场景的 UB 生效顺序。这里的结论限于 Lean 模型，未进行真机验证。

## Rocq 与 Lean 的对应关系

通用定义位于 `CoreTrace` 命名空间。类型名称使用 Lean 的首字母大写形式，谓词和定理沿用 Rocq 的名称。

| Rocq 源文件 | Lean 源文件 | 定义和证明 |
| --- | --- | --- |
| [Syntax.v](../rocq/CoreLanguage/Axiomatic/Syntax.v) | [Syntax.lean](CoreLanguage/Axiomatic/Syntax.lean) | 值域、操作数、九种命令、内存、硬件参数、硬件约束、类型检查和程序良构性 |
| [Events.v](../rocq/CoreLanguage/Axiomatic/Events.v) | [Events.lean](CoreLanguage/Axiomatic/Events.lean) | 队列项、发射与完成事件、局部环境、动态分配、分支和循环的控制序列、候选轨迹 |
| [TraceSemantics.v](../rocq/CoreLanguage/Axiomatic/TraceSemantics.v) | [TraceSemantics.lean](CoreLanguage/Axiomatic/TraceSemantics.lean) | 汇总各项规则，定义程序语义、终止、死锁和竞争，证明前缀封闭性与本地通知定理 |
| [SerializedTrace.v](../rocq/CoreLanguage/Axiomatic/SerializedTrace.v) | [SerializedTrace.lean](CoreLanguage/Axiomatic/SerializedTrace.lean) | 逐事件检查、轨迹片段及拼接定理，`checked_iff_laws` 证明逐事件检查与前缀公理等价 |

`program_semantics` 还要求程序良构、参数类型一致，并量化分配函数。可对照[规则边界与错误程序示例](semantics.md#哪些错误会被规则排除)检查哪些性质需要另证。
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
  逐通道取负、乘法、乘加和掩码写入。顺序参考计算要求向量在列表范围内。
  [AVEEvents](CoreLanguage/Axiomatic/AVEEvents.lean) 的实际事件保留超出原对象的元素偏移，支持前缀掩码。[内存规则](semantics.md#内存)解释物理位置和通道状态。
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
[OriginExamples.lean](CoreLanguage/Axiomatic/OriginExamples.lean) 检查相同 DMA 两种完成次序、下标移动、只发射的动作及多管道屏障。
[VFExamples.lean](CoreLanguage/Axiomatic/VFExamples.lean) 检查等待和管道屏障、提前通知、重复或伪造访问、
调用编号、屏障方向和缺失、写后读、乘零依赖、逆序读写、错误写值、无关读取推迟、同址多次读写、不同 VF 与同管道普通操作、多流隔离以及独立 DMA 在 VF 期间完成的完整轨迹。
[rotary_embedding](../artifacts/rotary_embedding/verification.md) 使用循环归纳证明任意合法形状和网格上的旋转公式，
并用实际编译器导出的向量指令检查每个具体形状。

## 检查命令

用 VS Code 打开 `UnifiedInterpreter` 仓库根目录。Lean 4 扩展通过 [lean-toolchain](../lean-toolchain) 选择 Lean 4.30.0，通过 [lakefile.toml](../lakefile.toml) 解析 `CoreLanguage` 和算子模块。若配置变更前已打开文件，执行命令面板中的 `Lean 4: Server: Restart Server`。

在仓库根目录执行以下命令，检查通用语义和旋转位置编码示例。Lake 将编译产物放在 `.lake/build`。

```sh
lake build --wfail
LEAN_NUM_THREADS=1 lake env leanchecker -v CoreLanguage.Axiomatic Grid Pipeline Kernel VectorCall Specification General VectorEvents VectorProof Refinement AccessSafety Compiled Instance RoPE MemoryExamples
```

只使用 Makefile 检查通用模块时，编译产物位于 `_build/lean`。

```sh
make -f lean/Makefile
LEAN_PATH="$PWD/_build/lean" leanchecker -v CoreLanguage.Axiomatic
```
