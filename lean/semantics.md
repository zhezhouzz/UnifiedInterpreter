# HIVM 单条轨迹语义（内部审查稿）

每个逻辑 block 使用一条轨迹。向量函数（VF）逐次读写 UB，寄存器依赖决定哪些读必须先发生，指令计算决定写入什么值。
本文给出定义，配套的[工程师审查稿](semantics-questions.md)给出具体执行、问题和回复方式。两份材料均为内部草稿，尚未对外发送。
先看程序和事件如何生成候选轨迹，再看五组规则如何判断它能否发生。验证时还要检查每个可达前缀能尝试的访问，包括无法完成的访问。越界、未初始化数据的使用、写权限违规与竞争均单独检查。

**目录**　[1 范围](#1-范围) · [2 程序与参数](#2-程序与参数) · [3 事件与粒度](#3-事件与粒度) · [4 基础关系与历史](#4-基础关系与历史) · [5 五组公理](#5-五组公理) · [M1–M3](#内存) · [6 前缀、终止与死锁](#6-前缀终止与死锁) · [安全检查](#哪些错误会被规则排除) · [7 RoPE](#7-rope-实例) · [8 依据与待确认问题](#8-依据与待华为确认的问题)

## 1. 范围

目标是让硬件和编译器工程师逐条检查 [Lean 中的语义](CoreLanguage/Axiomatic/VF.lean#L261-L266)。
输入是面向 Ascend950PR_9579、在 `convert-hivm-to-std` 前导出的 [HIVM](../artifacts/rotary_embedding/rotate.hivm.mlir) 的[结构化投影](../artifacts/rotary_embedding/project.py)。
目前覆盖 RoPE 使用的流水线与 AVE 指令子集，另有方向性屏障示例。每个 block 的 UB 私有，GM 输入只读，输出按互不重叠的地址合并。

下文的“必须”均指模型要求。编译产物能说明指令、地址和显式同步的存在。硬件如何实现这些约束仍需确认。
源程序编译、解析和投影正确性、实际索引不溢出属于前提。暂不覆盖跨 block 通信、DMA 分段、设备二进制、缓存协议或 FP32 误差。

## 2. 程序与参数

- [程序 $P$](CoreLanguage/Axiomatic/Syntax.lean#L48-L66) 列出执行流编号 $u$ 和入口命令。命令包括标量计算、分配、异步发射、通知与等待、流水线屏障、分支、循环、退出作用域和返回。环境给出变量值，分配器按流号和分配序号返回地址与视图。
- [硬件接口](CoreLanguage/Axiomatic/Syntax.lean#L76-L99) 指定流水线、同步连接和物理可访问范围。普通操作由 `footprint` 确定逻辑读写范围，由 `evaluate` 关联输入快照和写入列表。
- [VF.Machine](CoreLanguage/Axiomatic/VF.lean#L65-L99) 为每条 AIV 流指定一条 VF 管道。`resolve` 根据流号、操作码、实参和读写范围返回绑定实参的函数，普通操作返回 `none`。RoPE 的 [Fine.machine](../artifacts/rotary_embedding/VectorEvents.lean#L18-L96) 从同一份 AVE 指令得到事件与依赖表 `code`、按 Store 编号索引的求值函数表 `stores`。`read` 和 `write` 实现视图到内存的映射。
- [Arithmetic](CoreLanguage/Axiomatic/Arithmetic.lean) 提供取负、加、减、乘、除，未要求代数定律。RoPE [逐通道应用](../artifacts/rotary_embedding/VectorCall.lean#L13-L22)这些函数。算术模型只解释数值计算。

## 3. 事件与粒度

**候选轨迹** $\tau=[e_0,\ldots,e_{N-1}]$ 按发生次序列出有限个事件，从下标零开始编号。
**事件顺序** $e_i<_\tau e_j\iff i<j$ 表示一个事件在列表中的位置更靠前，它的取值、写入或其他对应效果就先发生。
下表给出[流水线事件](CoreLanguage/Axiomatic/Events.lean#L4-L20)和 [VF 内部事件](CoreLanguage/Axiomatic/VF.lean#L100-L115)。其中 u 是流号，p 是管道，d 是当前队列下标。

**发射身份** $I=(u,n)$ 表示流 u 中序号为 n 的发射，n 从零开始，等于该流此前全部发射的次数。它与轨迹位置、可变的队列下标、同步令牌的 flag 编号分开。下表将从历史恢复的[身份](CoreLanguage/Axiomatic/Origins.lean#L5-L41)写在下标中，原流水线事件格式不变。

| 事件 | 模型中的发生点 |
| --- | --- |
| 发射 $\mathrm{Issue}_I(a)$ | 流 u 发射动作 a。控制、分配和标量等待也占序号，只有入队的动作才有相应完成事件 |
| 完成 $\mathrm{Done}_{I,p}(d,q,\Delta)$ | 从管道 p 的下标 d 取条目 q 和原发射身份 I，移除该项并提交写入列表 Δ。PIPE_ALL 的各管道完成共享一次发射 |
| VLoad $L_{I,j}(a,v)$ | 调用 I 中编号 j 的读取从 UB 地址 a 取得一个向量 v |
| VStore $W_{I,j}(a,v)$ | 调用 I 中编号 j 的写入使向量 v 中掩码启用的通道在 UB 地址 a 起的对应位置生效 |
| MemBar $F_{I,j}(b)$ | 调用 I 中编号 j、方向 b 的局部屏障生效，无数值载荷 |

**内部事件身份** $(I,j)$ 表示 VF 调用 I 内编号为 j 的访存或屏障。Load、Store、MemBar 按程序中的出现次序从零统一编号。地址（视图编号，相对元素偏移）和屏障方向是指令属性。不同指令可以多次访问同址，编号不规定实际完成顺序。
向量寄存器运算只进入依赖和数值关系。轨迹给出各事件发生点的次序，允许指令执行区间重叠和无关流水线交错。

## 4. 基础关系与历史

1. **控制计划**。[control_plan](CoreLanguage/Axiomatic/Events.lean#L37-L110) 根据环境选择分支，按有限迭代列表展开循环，得到各流的动作列表 $P_u$ 和正常结束标志 $b_u$。发射时求出普通操作的读写地址列表 $R,W$。[投影 $\pi$](CoreLanguage/Axiomatic/VF.lean#L119-L125) 只删除内部事件，其他事件和相对次序不变。
2. **事件前状态** $s_i=\mathrm{history}(s_0,\tau[0:i])$。从给定初始状态依次应用前面所有事件，到当前事件之前停下，得到此刻的队列 $Q_i$、令牌 $T_i$ 和内存 $M_i$。[初始状态](CoreLanguage/Axiomatic/History.lean#L6-L25) 中队列为空、令牌全为假。令牌键包含同步范围、接收流、源管道、目标端点和 flag 编号。本地通知的接收流即发送流，跨流通知按硬件连接选择活跃接收流。[after](CoreLanguage/Axiomatic/History.lean#L27-L75) 处理入队、移除、令牌和写入。内存区分未分配、已分配未初始化和已有值。
3. **队列来源**。[Origins.advance](CoreLanguage/Axiomatic/Origins.lean#L25-L41) 按原来的入队和移除规则维护带序号的队列 $\widehat Q_i$。每项附上发射序号，去掉序号即得原队列。[来源证明](CoreLanguage/Axiomatic/VF.lean#L399-L439)将合法完成和内部事件追溯到实际发射。例如同一流连续提交两次相同 DMA，若前一项先完成，后一项下标从 1 变为 0，仍对应第二次提交。`Slot.j` 和 [Access.id](CoreLanguage/Axiomatic/Completion.lean#L136-L148) 中的位置仅在当前状态下使用。
4. **动态调用**。[VF.history](CoreLanguage/Axiomatic/VF.lean#L145-L173) 为每个调用 I 分别记录已发生编号集 $S_i(I)$ 和按 Load 编号保存的实际读值。$E_I$ 是该调用要求的全部内部编号组成的集合，$t_I(j)$ 是解码得到的对应标签。VF 完成只清除该调用的记录，保留内存更新和其他调用的记录。
5. **直接寄存器依赖** $i\to_{\mathrm{reg}}j\iff\mathrm{Defs}(i)\cap\mathrm{Uses}(j)\ne\varnothing$。在同次调用实际保留的向量数据 SSA 指令中，只要后一条指令使用前一条指令定义的向量值，二者之间就有一条直接依赖边。只追踪写入数据的来源。

$$
\mathrm{regdep}_{P_I}=(\to_{\mathrm{reg}})^+\cap(E_L\times E_W).
$$

在调用 I 实际执行的函数体中，沿直接依赖边走一步或多步，只保留起点是 Load、终点是 Store 的路径的两端。两个集合分别列出该调用中的各次读和写。这样既保留直接复制，也保留经多条算术指令传递的依赖。该关系只描述程序结构。D1 显式约束事件顺序，E1 按这些来源选取实际输入。

[AVE.scan](CoreLanguage/Axiomatic/AVEEvents.lean#L23-L93) 和 [registerStep](CoreLanguage/Axiomatic/AVE.lean#L57-L83) 按 SSA 定义顺序解析同一组操作数。下表给出来源集 $D$ 和成功求值时的寄存器值 $\rho$。ℓ、j 分别是读、写的指令编号，a、b 为地址，r、x、y、z 为寄存器。对目标写入事件 e，$R_e$ 只含该写入可用的实际读值，定义见 E1。

| 指令与结果 | `dependencies` 传播的来源 | `storeFunctions` 对目标写入所需指令的求值 |
| --- | --- | --- |
| $r=\mathrm{VLoad}(a)$，VLoad 从地址 a 读入 r | $D(r)=\{L_\ell\}$，唯一来源是编号 ℓ 的这次读取 | $R_e(\ell)=\mathrm{some}(\rho(r))$，从记录中取编号 ℓ 已读到的向量作为 r 的值 |
| $r=\mathrm{VNeg}(x)$，VNeg 对 x 取负 | $D(r)=D(x)$，保留 x 的全部来源 | $\rho(r)=-\rho(x)$，将取负结果放入 r |
| $r=\mathrm{VMul}(x,y)$，VMul 将 x 与 y 相乘 | $D(r)=D(x)\cup D(y)$，合并两个乘数的来源 | $\rho(r)=\rho(x)\rho(y)$，将逐通道乘积放入 r |
| $r=\mathrm{VMula}(z,x,y)$，VMula 以 z 为累加器做乘加 | $D(r)=D(z)\cup D(x)\cup D(y)$，累加器和两个乘数都贡献来源 | $\rho(r)=\rho(z)+\rho(x)\rho(y)$，把乘积加到 z 上得到 r |
| $\mathrm{VStore}(b,x)$，VStore 把 x 写到地址 b | $D(W_j)=D(x)$，编号 j 的写入继承 x 的所有来源 | $\mathrm{Eval}_{P,A}(e,R_e)=\mathrm{some}(\rho(x))$，写入事件 e 的计算结果就是源寄存器 x 的值 |

[Code.depends](CoreLanguage/Axiomatic/VF.lean#L34-L50) 查询 $L_\ell\in D(W_j)$，即编号 ℓ 的读取是否为编号 j 的写入提供数据。索引、ALL 掩码及布局决定访问是否有效。无有效定义、地址越界或不支持的指令会使解码或计算失败。

## 5. 五组公理

[顶层定义](CoreLanguage/Axiomatic/VF.lean#L234-L266) 在每个事件发生前检查相应规则，省略固定的硬件、环境、分配器、算术模型和初始状态参数。

$$
\mathrm{Legal}(P,\tau)\iff
A_{\mathrm{control}}\land A_{\mathrm{sync}}\land A_{\mathrm{memory}}\land A_{\mathrm{dep}}\land A_{\mathrm{compute}}.
$$

对给定程序和候选轨迹，合法当且仅当以下五项同时成立。事件来自程序，流水线和屏障允许这种次序，访存有模型内的效果且反映当时状态，写入前已取得依赖读值，读写数值满足实际指令方程。合法性允许执行停在中途。

各行链接指向 Lean 的定义。示例只说明该条约束。第 7 节给出编译器证据，第 8 节按编号说明硬件依据与疑问。

### 控制流

| 规则 | 适用条件和约束 | 行为示例 |
| --- | --- | --- |
| [C1 发射顺序](CoreLanguage/Axiomatic/Events.lean#L110-L130) | $\mathrm{Issued}_u(\pi(\tau))\preceq P_u$。对每条流，取投影中的发射动作，必须从头逐项匹配该流的计划 | 允许停在循环中间，禁止跳过 Wait 的发射 |
| [C2 事件归属](CoreLanguage/Axiomatic/VF.lean#L176-L183) | [外部事件属于程序中的流](CoreLanguage/Axiomatic/Events.lean#L124-L130)。内部事件要求 $(n,q)\in\widehat Q_i(u,p_V(u))\land t=t_I(j)$，即流 u 的 VF 管道中仍有这次发射的条目 q，且事件标签与该条目解析出的函数、编号和属性相符 | 禁止借用上一轮 Load 或伪造地址 |
| [C3 事件唯一性](CoreLanguage/Axiomatic/VF.lean#L176-L183) | 函数内编号无重复，发生前 $j\notin S_i(I)$，即本次调用尚未执行该编号。普通完成由 S1 移除对应队列项 | 允许[同址两次读写](CoreLanguage/Axiomatic/VFExamples.lean#L335-L451)，禁止重复同一 Load |
| [C4 调用完成](CoreLanguage/Axiomatic/VF.lean#L176-L180) | $\mathrm{Retiring}_i\Rightarrow(e_i=\mathrm{Done}_{I,p_V(u)}(0,q,[])\land E_I\subseteq S_i(I))$。若在该流的 VF 管道上[完成已解析的 VF](CoreLanguage/Axiomatic/VF.lean#L131-L144)，必须匹配队首调用，编号表无重复，全部内部事件已发生，附加写入为空 | 少一次 Store 或屏障都不能完成。同管道普通操作仍检查 M 和 E |

### 同步

| 规则 | 适用条件和约束 | 行为示例 |
| --- | --- | --- |
| [S1 队列位置](CoreLanguage/Axiomatic/Synchronization.lean#L7-L21) | 对 Done，$Q_i(u,p)[d]=q$，即完成条目必须位于该流该管道的指定位置。Set 和管道屏障要求 $d=0$，即只能完成队首。其余条目前方不得有 Wait 或管道屏障。完成后移除该项 | X、CS 两次搬入可逆序完成，禁止越过未完成的 Wait |
| [S2 SetFlag](CoreLanguage/Axiomatic/Synchronization.lean#L27-L38) | 源管道队首 Set 完成时，对[所有接收键](CoreLanguage/Axiomatic/History.lean#L42-L58)要求 $T_i(a)=0\land T_{i+1}(a)=1$。每个键原来必须没有令牌，发送后各有一枚 | 前面的 DMA 未完成或旧令牌尚未消费时不能发送 |
| [S3 WaitFlag](CoreLanguage/Axiomatic/Synchronization.lean#L27-L38) | 目标管道 Wait 完成要求 $T_i(a)=1\land T_{i+1}(a)=0$，即对应令牌已到达，消费后清空。标量等待在发射时检查并消费。S1、S5 阻止后续完成和 VF 访存越过等待 | 可先发射 Wait 和调用。未消费 MTE2 到 V 的令牌时不能执行 VLoad |
| [S4 管道屏障](CoreLanguage/Axiomatic/History.lean#L27-L40) | 对指定管道或该流的每条数据管道追加屏障项。$\mathrm{Done}_{\mathrm{before}}<_\tau\mathrm{Done}_{\mathrm{bar}}<_\tau\mathrm{Done}_{\mathrm{after}}$。同管道前项先完成，屏障才能完成，之后才允许后项完成 | RoPE 的 PIPE_ALL 在三条管道中各产生一项，允许分开完成 |
| [S5 VF 串行](CoreLanguage/Axiomatic/VF.lean#L186-L189) | $\widehat Q_i(u,p_V(u))[0]=(n,q)$。每次内部事件发生时，指定队列的队首必须匹配本次调用的序号和条目。结合 C2–C4，同一 AIV 的下一调用需等本次完成才能执行内部事件 | 下次调用可以先入队，不能提前读 UB。[无关 DMA 可以交错](CoreLanguage/Axiomatic/VFExamples.lean#L245-L279) |
| [S6 VF 方向性屏障](CoreLanguage/Axiomatic/VF.lean#L51-L63) | 对屏障 F，$B_F\subseteq S_i(I)$ 表示它生效前，程序中位于它之前的源类访问均已发生。对其后的目标类访问，$j_F\in S_i(I)$ 表示它们发生前本次调用中该编号的屏障必须已生效。VST_VLD 的源、目标为写、读，VLD_VST 相反 | VST_VLD 约束先写后读。反向屏障不提供这条边，二者均不消费 PIPE_V 令牌 |

### 内存

| 规则 | 适用条件和约束 | 行为示例 |
| --- | --- | --- |
| [M1 实际位置](CoreLanguage/Axiomatic/Memory.lean#L7-L55) | 根据操作、动态实参和布局算出实际位置。保留原视图、各维下标检查结果和写权限供验证使用 | CS 越界可能落在 X 上，不能按视图名排除别名 |
| [M2 读取值](CoreLanguage/Axiomatic/VF.lean#L191-L197) | 每个读取位置取得事件前该处的内容和有效性 | 未初始化的通道可被读入，用于有效计算时需报告 |
| [M3 写入效果](CoreLanguage/Axiomatic/VF.lean#L199-L208) | 写集合内更新数值及有效性，其他位置保持原样 | 同址可先后写多次，掩码关闭的通道不更新 |

**M1 如何定位一次访问？**

$$
\mathrm{Access}(e)=\mathrm{Footprint}(\mathrm{origin}(e),\mathrm{env}(e)).
$$

对一次访存 e，先找到发射它的动态操作或所属 VF 调用，再用当次操作数、指令编号、布局和掩码计算访问的空间、起点、元素宽度、个数、步幅与读写方向。这个式子概括已有的两条实现路径。

- [DMA](../artifacts/rotary_embedding/Pipeline.lean#L86-L128) 发射时确定逻辑存储区。[dmaSpans](../artifacts/rotary_embedding/AccessSafety.lean#L82-L103) 使用同一个 tile 下标，还原连续 GM、UB 源和目标。X 与 OUT 每块有 512 乘头数个 FP32 元素，CS 有 512 个。投影器核对[大小、步幅和偏移](../artifacts/rotary_embedding/project.py#L99-L108)。输出日志是记录写入的辅助数据，追加日志不代表设备读取 OUT。 GM 基址只是为不重叠张量分配的模型坐标，实际执行仍按逻辑存储区和 tile 寻址。未解释越过 GM 原对象后可能出现的物理别名。
- [AVE.locate](CoreLanguage/Axiomatic/AVE.lean#L23-L36) 按行主序计算偏移，同时保留各维是否越界。[ubSpan 和 slot](../artifacts/rotary_embedding/VectorEvents.lean#L44-L66) 加上视图基址，再用绝对位置选择 UB 中的内容。指令的视图名只决定起算点和安全检查所用的原对象。

$$
\operatorname{Loc}(e,i)=(\mathrm{UB}, b+4i,4),\qquad 0\le i<64.
$$

对起始字节为 b 的连续 FP32 向量，通道下标从 0 到 63。第 i 个通道从 b 加四倍下标处开始，占四字节。VLoad 读取全部 64 个通道，VStore 只更新掩码启用的通道。

普通分配要满足分配器规则，地址原先未分配。已完成的普通访问须在硬件接口的可访问域内且单元已经分配。此 VF 实例只解释整个向量槽在所建模 UB 中且起点按 256 字节对齐的非空访问。域外尝试仍能定位，模型不指定异常或返回值。这里的对齐是解释器支持范围。

**M2 哪一次写入提供读值？**

$$
\mathrm{ReadValue}(e,a)=M_{<e}(a).
$$

读取事件 e 取得它发生之前位置 a 的内容。有先前写入时取最后一次覆盖该位置的写入，否则取初始内容。VLoad 在自身事件取值，[普通快照](CoreLanguage/Axiomatic/Memory.lean#L59-L76)在 Done 前一次取得全部源数据。这里用轨迹顺序恢复来源，不另选一次写入。

内存外层区分未分配和已分配。已分配的通道可有确定数值，也可只有未初始化标记。[Payload 和 Represents](../artifacts/rotary_embedding/VectorEvents.lean#L8-L43) 中的标记没有指定数值，两次读取都带标记也不能推得两次具体数值相同。已读取但无有效数值的通道和 E1 缺少整次读取记录是两种情况。

**M3 哪些位置改变？**

$$
M_{i+1}(a)=
\begin{cases}
\Delta_i(a) & a\in W(e_i),\\
M_i(a) & a\notin W(e_i).
\end{cases}
$$

对第 i 个写入事件，实际写集合内的每个位置取该次写入携带的内容和有效性。集合外的每个位置保留此前内容。E1 确定值。[VF 写入](../artifacts/rotary_embedding/VectorEvents.lean#L68-L89)允许已分配区域首次写入、重复覆盖和原地更新。无效结果覆盖已知值后仍标为无效，掩码关闭的通道保留原状态。 [lane_effect](../artifacts/rotary_embedding/MemoryExamples.lean#L324-L347) 对任意元素类型、旧内容和前缀掩码证明了这条逐通道更新规则。

DMA 在 Done 时[一次提交](CoreLanguage/Axiomatic/History.lean#L60-L75)。普通操作的单个 patch 只能含声明范围内互异的逻辑地址，非操作完成的 patch 为空。同一 patch 内重叠写入缺少仲裁依据，暂不解释，不能依列表次序猜测结果。这不限制不同事件先后写同一位置。

### D1 寄存器依赖顺序

[VF.dep](CoreLanguage/Axiomatic/VF.lean#L211-L215) 对每次调用中已发生的 Store 检查依赖顺序。

$$
(L_\ell,W_j)\in\mathrm{regdep}_{P_I}\ \land\ W_{I,j}\in\tau
\quad\Longrightarrow\quad L_{I,\ell}<_\tau W_{I,j}.
$$

在调用 I 中，只要编号 j 的写入已经生效，为它提供数据的每个 Load 都必须先从 UB 取得数据。即使地址相同，也不能用其他读替代编号 ℓ 的读。依赖由程序确定，是否已经读取由轨迹前缀确定。允许指令执行区间重叠，无须等生产者退出流水线才发射消费者。
直接、传递、同址、异址的依赖一律保留。[乘零示例](CoreLanguage/Axiomatic/VFExamples.lean#L586-L601)中，即使一个乘数已读到零，D1 仍要求两个来源都先读，E1 也需要两个具体操作数。D1 不给无依赖的访问增加顺序。

### E1 指令计算

普通操作完成时，[data_law](CoreLanguage/Axiomatic/DataFlow.lean#L6-L11) 要求 $\mathrm{snapshot}(M_i,R)=\mathrm{some}(V)$，即按读地址列表成功取得完成前的快照。还要求 $\mathrm{evaluate}(u,p,op,args,V,\Delta)$，即这条指令用给定参数及同一快照求值，必须能产生实际写入列表。例如搬出时，DMA 复制完成前 UB X 的内容。即使其中仍是上一轮的数据，单凭这条规则也不能发现选错了 tile。

对每个已发生的 VStore 事件 e，$\mathrm{origin}(e)$ 表示它所属的动态调用，$\mathrm{Deps}(e)$ 是该写入沿 SSA 追溯到的 Load 编号集合。用 $\tau_{<e}$ 表示 e 之前的轨迹。按[调用与读取编号](CoreLanguage/Axiomatic/VF.lean#L145-L173)定义输入。

$$
R_e(\ell)=
\begin{cases}
\mathrm{some}(\mathrm{val}_{\tau}(l)) &
\ell\in\mathrm{Deps}(e),\quad l=L_{\mathrm{origin}(e),\ell}\in\tau_{<e},\\
\mathrm{none} & \text{otherwise}.
\end{cases}
$$

若编号 ℓ 属于该写入的依赖，且同次调用中的这次 Load 已在写入前发生，就取它当时记录的向量。其他编号或尚未发生的读取均无值。同址读取分开记录，求值不重读 UB。向量内部逐通道计算，某个启用通道的任一操作数带有未初始化标记时，结果通道也携带该标记。未启用的算术通道没有可用结果。

$$
\forall e\in\mathrm{VStore}(\tau),\qquad
\mathrm{Eval}_{P,A}(e,R_e)=\mathrm{some}(\mathrm{val}_{\tau}(e)).
$$

对轨迹中的每次向量写入，用实际程序 P 和算术模型 A 在上述读记录上求值，必须成功且结果等于事件携带的写入向量。[VF.compute](CoreLanguage/Axiomatic/VF.lean#L218-L223) 逐次检查这条等式。缺少写入载荷或无法解析函数时，检查也失败。[evalStore](CoreLanguage/Axiomatic/VF.lean#L74-L93) 只调用目标编号的求值函数。静态解码检查整段指令，数值运算只沿该写入的寄存器来源展开。所需操作数缺失即求值失败，[无关 Load 未发生](CoreLanguage/Axiomatic/VFExamples.lean#L395-L406)不妨碍写入。

[直接复制示例](CoreLanguage/Axiomatic/VFExamples.lean#L280-L321)中，先写 9 再读 9 可满足控制、同步、内存和终止条件。D1 因顺序错误拒绝，E1 单独检查也因写入当时缺值拒绝，后续读取不能补救。先读 9 再写 8 则满足 D1，但违反 E1。

## 6. 前缀、终止与死锁

- [prefix_closed](CoreLanguage/Axiomatic/VF.lean#L313-L321) 证明 $\mathrm{Legal}(P,\tau\mathbin{+\!\!+}\sigma)\Rightarrow\mathrm{Legal}(P,\tau)$。任意合法轨迹去掉一段后缀，剩下的前缀仍合法，即使 VF 只执行了一部分。
- [terminated](CoreLanguage/Axiomatic/VF.lean#L268-L271) 要求各流 $b_u=\mathrm{true}$，即控制计划能正常结束，还要全部计划动作均已发射且所有队列为空。一般定义不要求令牌全空。[Launch 和 DoneGrid](CoreLanguage/Axiomatic/VF.lean#L284-L285) 分别对网格的每个 block 检查合法性和终止性，共用程序、硬件、分配器、环境和初始内存。
- [deadlocked](CoreLanguage/Axiomatic/VF.lean#L323-L327) 表示存在使当前前缀合法的分配器，无分配器使其合法且终止，也不存在可合法追加的单个事件。前缀封闭性本身不保证能继续执行。
- [history_sync 和 sync_projection](CoreLanguage/Axiomatic/VF.lean#L330-L396) 证明每个前缀投影后的队列、令牌保持一致，故 $A_{\mathrm{sync}}(\tau)\Rightarrow\mathrm{CoreTrace.A\_sync}(\pi(\tau))$。只要原轨迹遵守同步约束，删除 VF 内部事件后仍满足原流水线的队列和令牌规则。投影删除了向量写入，不能据此推出内存或输出相同。

### 哪些错误会被规则排除？

第 5 节各条规则均未要求输出满足旋转公式、全程无竞争、每个输出只写一次或执行必然终止。它们描述模型允许的执行。下表说明检查边界，尤其是哪些错误不会产生合法事件。

| 规则 | 源码核查与验证边界 |
| --- | --- |
| C1 | [stream_plan](CoreLanguage/Axiomatic/Events.lean#L45-L108) 允许只发射计划前缀。操作数或 footprint 求取失败会截断计划，仍可有合法前缀，但不能正常终止。须另查解码与执行存在性。 |
| C2 | [body、pending](CoreLanguage/Axiomatic/VF.lean#L131-L144) 和标签匹配排除错调用、伪造地址。程序本身选错了有效地址仍可执行。需核对投影和 VF 识别范围。 |
| C3 | 每个内部编号最多发生一次。两个不同编号仍可同址写，不能由此推出 OUT 元素恰写一次。 |
| C4 | 仅在 VF 完成时要求事件齐全、附加写入为空。遗漏事件会阻止完成，不排除停滞前缀。 |
| S1 | 按当前队列位置匹配，允许两次独立搬入逆序完成，不检查地址冲突。 |
| S2 | 队首 Set 检查接收令牌为空。跨流接收集若为空，逐项检查会通过，需另查[同步端点](CoreLanguage/Axiomatic/Syntax.lean#L146-L156)是否有效。RoPE 只用本地令牌。 |
| S3 | Wait 检查并消耗令牌，不能证明生产者写入了正确数据。令牌不到时仍可有等待中的前缀。 |
| S4 | PIPE_ALL 按管道分别完成。若设备要求全局同时放行，模型可能多允许执行。 |
| S5 | 队首限制排除同流两个 VF 的内部执行重叠。若设备允许重叠，需复核隔离证明，不能直接推广到多流。 |
| S6 | 屏障只约束同次调用内指定方向，不检查地址冲突或自动补屏障。RoPE 无此类内部屏障。 |
| M1 | 已解码的越界下标保留实际地址。未分配、域外或当前实例无法解释的尝试可检查，但没有成功的内存事件。秩、操作码或布局无法解码时要在投影入口报告。 |
| M2 | 即使 UB 没有初始化，读取也可以发生。对每个实际使用通道另查有效性。 |
| M3 | 物理上有写入效果的程序越权写可执行，独立检查会拒绝。例如 VF 改写 CS。单一 patch 的重复目标是表示限制。 |
| D1 | 顺序来自实际 SSA 来源，排除依赖逆序，不检查算法选对了哪些输入。硬件保序范围待确认。 |
| E1 普通操作 | [dma](../artifacts/rotary_embedding/Pipeline.lean#L105-L124) 按参数和完成前的快照搬运。类型或缓冲区不匹配会阻止完成。整块采样与写入可能排除分段可见的行为。 |
| E1 VF | [实际指令](../artifacts/rotary_embedding/VectorEvents.lean#L85-L95)决定写值。程序若误用加数，模型仍按错误程序求值，由独立规格发现偏差。 |

**如何避免只检查成功的访问？** [VF.Attempt](CoreLanguage/Axiomatic/VF.lean#L225-L227) 对合法前缀的下一次 VF 访问只检查控制、同步和 D1，尚不要求 M 或 E 成功。普通 DMA 从队列位置、令牌和[发射来源](../artifacts/rotary_embedding/AccessSafety.lean#L124-L154)确定可尝试操作。分别证明这些访问有合法范围、写权限、有效操作数和实际可行的下一步。

$$
\mathrm{InBounds}(e)\iff |\mathrm{Bytes}(e)|=0\ \lor
\bigl(\mathrm{IndicesOK}(e)\land
\forall a\in\mathrm{Bytes}(e).\ a\in\mathrm{View}(e)\bigr).
$$

没有启用通道时不访问任何字节，边界检查直接通过。否则须满足原视图的各维下标约束，且触及的每个字节都在原视图允许的区域内。[Span.within](CoreLanguage/Axiomatic/Memory.lean#L37-L55) 证明非负步幅下检查末端足以覆盖全部字节。写权限另按操作对该视图的授权判断。MTE2 可以填充 CS，VF 只能读 CS。

**两个能区分合法与安全的例子。** [无同步示例](../artifacts/rotary_embedding/MemoryExamples.lean)中，旧 UB 为 3，GM 为 7。先读或先搬完可分别读到 3 或 7，两条轨迹均合法，但队列有竞争。恢复通知和等待后，提前读与等待后仍读 3 均不合法。另一个例子从已分配但未初始化的 UB 搬出，DMA 可以完成，输出仍保留无效标记。 非完整搬出的有效性记录在 `Bank.partialOutput` 中。[logOf](../artifacts/rotary_embedding/General.lean#L38-L41) 只提取完整输出日志，不能用它诊断缺失或无效的写入。

**需要另查的前提。** [Launch](CoreLanguage/Axiomatic/VF.lean#L273-L285) 逐 block 检查轨迹，未包含 `program_semantics` 的良构性和参数类型检查。单 tile 有[良构性证明](../artifacts/rotary_embedding/RoPE.lean#L58-L64)。参数化入口使用[投影检查](../artifacts/rotary_embedding/project.py#L50-L135)、[固定循环和操作解码](../artifacts/rotary_embedding/Compiled.lean#L39-L67)及[五个逻辑存储区](../artifacts/rotary_embedding/Pipeline.lean#L74-L97)。扩展到其他程序时需核对这些映射，尤其是 tile 偏移、别名和实际地址范围。通用接口允许实例提供读写与计算函数。这里的严格缺值行为来自 [AVE.onReads](CoreLanguage/Axiomatic/AVEEvents.lean#L83-L93)，更换原语时须重新检查。

**安全性与写入次数。** [initialized_reads](CoreLanguage/Axiomatic/Completion.lean#L17-L20) 和 [race](CoreLanguage/Axiomatic/TraceSemantics.lean#L63-L73) 检查队列中前方没有等待或管道屏障的操作，依据声明的逻辑读写范围。逻辑单元中已存有部分数据不等于所有通道都有效。一般程序的字节冲突可用 [Span.Conflicts](CoreLanguage/Axiomatic/Memory.lean#L33-L46) 描述，现有无竞争定理没有推广到任意别名布局。[循环证书的隔离检查](../artifacts/rotary_embedding/Pipeline.lean#L153-L189)仅用于证明。另由 [AccessSafe](../artifacts/rotary_embedding/AccessSafety.lean#L185-L222) 检查可达尝试的字节范围、通道使用和权限。[out](../artifacts/rotary_embedding/Refinement.lean#L559-L568) 按预定 block 读取结果，单查它可能漏掉其他 block 的重复写入。[element_once](../artifacts/rotary_embedding/Instance.lean#L118-L126) 另查所有 block 的实际搬出记录。物理越界、竞争或异常不能单凭成功访存的轨迹排除。

## 7. RoPE 实例

**分工和内存。** [参数化入口](../artifacts/rotary_embedding/Instance.lean#L22-L57) 读取投影给定的批次、序列长度和头数。$B,S>0,\ 4\mid S,\ 1\le H\le16$ 表示批次和序列长度均为正，序列长度能被 4 整除，头数从 1 到 16。任意正网格 G 中，$t=p+nG<B(S/4)$ 表示逻辑 block p 从同号 tile 开始，每轮跳过一个网格步长，直到达到总 tile 数。每轮处理 4 个位置，$t\bmod(S/4)$ 是当前 tile 在本条序列内的编号，选取 CS 的对应块。X 与 OUT 使用全局 tile 编号。三个 GM 区域互不重叠，输入已初始化。

**一次执行。** [单 tile HIVM](../artifacts/rotary_embedding/rotate.hivm.mlir#L62-L87) 使用 $B=1,S=4,H=1$，即一个批次、四个位置、每个位置一个头。回归取 $G=1$，即仅启动一个 block。CS 的 UB 字节区间为 $[0,2048)$，占字节 0 至 2047。X 的区间为 $[2048,4096)$，占字节 2048 至 4095。每向量 64 个 FP32 元素。 每次完整向量访问占 256 字节。

**同址不等于同一对象。** [实际基址和调用顺序](../artifacts/rotary_embedding/rotate.hivm.mlir#L65-L79)给出 CS 在前、X 在后。[alias_read](../artifacts/rotary_embedding/MemoryExamples.lean#L44-L69) 刻意将一次 CS 读取的行下标改为 4。它从 CS 起点偏移 2048 字节，和正常读取 X 首向量一样，读取字节 2048 至 2303。两条 Load 都读到 X 的值，只有 CS 那次违反原对象边界。再将行下标改为 8，起点已到字节 4096。[beyond](../artifacts/rotary_embedding/MemoryExamples.lean#L77-L103) 证明前缀合法、尝试可达、没有可返回的模型值且安全检查失败。这些是针对布局构造的反例，正常编译产物没有这样的下标。

**通道使用。** 本地编译器测试 `bishengir/test/bishengir-compile/affinity-explicit-ave.mlir` 第 60–101 行分配 64 元素，只搬入 16 个，再整向量读取并按 VL16 做减法、指数运算和写回。[Lean 示例](../artifacts/rotary_embedding/MemoryExamples.lean#L105-L171) 从相同的初始化分布开始，用已支持的乘法验证规则。只用前 16 个通道时检查通过。若乘法使用全部 64 个，即使最后只写 16 个，[InitializedUse](../artifacts/rotary_embedding/VectorEvents.lean#L26-L35) 也会发现错误。若全部写回，后 48 个仍然无效。这里没有编译或验证该测试程序。

**正常执行顺序。**

1. 循环前 MTE3 向 MTE2 发送初始令牌。MTE2 等待后搬入 X 和 CS，[两种完成次序](../artifacts/rotary_embedding/RoPE.lean#L185-L233)均可行。两次搬入完成后才能发出 MTE2 到 V 的令牌。
2. V 等待后执行 VF。[单 tile 的发射序号](../artifacts/rotary_embedding/RoPE.lean#L74-L80)中，X、CS 搬入分别为 3、4，VF 为 7，PIPE_ALL 为 14。流 0 的这次 VF 有 16 次 Load、8 次 Store，无内部 MemBar。首行内部编号 0–5 依次对应 c、s、x、y、low、high。每次 Store 独立更新 X。最后一次内部事件之后 VF 才能完成。
3. V 通知 MTE3。MTE3 等待后把整个 X 搬出至 OUT，再通知 MTE2 可复用 UB。循环退出时消费最后一枚令牌，完成 PIPE_ALL。此例共 15 次发射、15 次流水线完成、24 次内部事件。

**依赖和数值。** [第一行实际 SSA](../artifacts/rotary_embedding/rotate.hivm.mlir#L9-L20) 读入 X 的前半行 x、后半行 y，以及 CS 的余弦 c、正弦 s。写回 low 时，x 经 VMula 同址覆盖，s 经 VNeg、VMul、VMula 从 CS 传到 X。两条都是传递依赖。[dependency_iff](../artifacts/rotary_embedding/VectorEvents.lean#L242-L253) 给出每对输出的全部八条边。

$$
\{L_x,L_y,L_c,L_s\}\times\{W_{\mathrm{low}},W_{\mathrm{high}}\}\subseteq <_\tau .
$$

第一行的 x、y、c、s 四个读取都必须先于 low 写入，也都必须先于 high 写入，其他行不增加这两个写入的依赖。四次读取齐全且其他条件满足后，两次写入顺序可互换，本行可在其他行读完前写回 UB。

E1 按指令逐通道得到 $(y(-s)+xc,\;yc+xs)$。第一项用后半行乘取负后的正弦，再加前半行乘余弦。第二项用后半行乘余弦，再加前半行乘正弦。
[通用指令规格与精确有理数规格](../artifacts/rotary_embedding/Instance.lean#L128-L144) 分开证明。精确有理数下可改写为 $(xc-ys,\;yc+xs)$，即前半行乘余弦后减去后半行乘正弦，后半行的计算不变。例如输入两分量为 3 和 4，余弦为 0、正弦为 1 时，前半输出为负四，后半输出为三。

**证明路径。** [isolate](../artifacts/rotary_embedding/Refinement.lean#L25-L39) 由该程序的同步协议推出 VF 执行时两块 UB 已初始化，其他队列项无法完成。[read_old 和 correct_store](../artifacts/rotary_embedding/VectorProof.lean#L57-L120) 由 D1 和内存不变式得到原始读值与求值结果。[advance](../artifacts/rotary_embedding/VectorProof.lean#L153-L168) 用 E1 证明实际写值等于该结果。[refine_grid](../artifacts/rotary_embedding/Refinement.lean#L596) 将输出与写入次数联系到[循环归纳](../artifacts/rotary_embedding/Pipeline.lean#L426)。顺序计算用于证明。运行时只依赖实际指令解码与事件规则。

[实例定理](../artifacts/rotary_embedding/Instance.lean#L87-L144) 还证明存在终止执行、合法前缀可延伸至终止、读取已初始化、无竞争、无死锁、每个输出元素恰写一次。已检查的 [19 份编译配置](../artifacts/rotary_embedding/report.md#验证范围)中，批次 1、序列长 4 时分别检查 1 和 16 个头，批次 2、序列长 120 时检查 8 个头，批次 4、序列长 2048 时逐个检查 1 到 16 个头。每份均量化任意输入和正网格。其他编译产物需要另行检查投影。存在终止扩展不保证设备的每次调度都会终止。

## 8. 依据与待华为确认的问题

**官方材料。** 《Ascend C 算子开发指南》（CANN 社区版 9.0.0-beta2）“流水线同步控制”中的“读写（寄存器保序）”示例涉及同址读写使用同一寄存器。该示例不足以确立完整 D1。详见[指南原文链接与四项提问](README.md#待华为确认的-vf-寄存器依赖内部草稿)。

**编译器证据。** 第 7 节的 HIVM 可核对 C1–C4 对应的调用与指令、S2–S4 的同步方向和屏障、M1 的布局、D1 与 E1 的操作数。IR 没有给出实际完成时刻。S6 的方向差异由 [Lean 示例](CoreLanguage/Axiomatic/VFExamples.lean#L130-L172) 检查，RoPE 的[投影器](../artifacts/rotary_embedding/project.py#L20-L44)仅接受本例无内部屏障的指令子集。

**方法参考。** 根据本次审查提供的 NVlabs/NVLitmus 材料，`src/tests/unit_tests/ptx_frontend_unit_tests/test_virtual_address_analysis.cpp:108` 的 `out-of-bounds accesses are left to the solver` 定义了两个初值为零的四字节对象 x 和 y。先向 x 写 1，再分别读 y 和 x 起点加四字节处。后一地址越过 x，却可能正好是 y 的首地址。`src/ptx/model.cpp` 的 `resolveVirtualLocation` 无法静态解析该偏移时，保留两次读取之间双向的 `same_va` 候选，同时排除正常 x、y 同址。该工具用 `rf` 约束同址、同宽、同值，另查 `racy`。这里仅借鉴实际地址与对象边界分开检查的做法，不引入 PTX 的读值关系、初值约定或访问宽度限制。这个测试不能确定昇腾越界会完成还是会异常。

**建模假设。** 以下问题针对 Ascend950PR_9579。尚未进行真机验证。点击规则编号可直达[详细审查稿](semantics-questions.md)中的定义、具体候选执行和问题，按[回复方式](semantics-questions.md#回复方式)逐项反馈。

| 规则 | 需要确认的硬件或编译器行为 |
| --- | --- |
| [C1](semantics-questions.md#c1-发射顺序)、[C2](semantics-questions.md#c2-事件归属) | 发射动作可否重排？后续 lowering 是否保留动态调用边界？ |
| [C3](semantics-questions.md#c3-事件唯一性)、[C4](semantics-questions.md#c4-调用完成条件) | 合并、删除或拆分访存后，何时仍对应一次逻辑访问？如何判定调用完成？ |
| [S1](semantics-questions.md#s1-队列与同管道完成顺序) | 同一管道允许哪些乱序完成？两次独立搬入能否交换次序？ |
| [S2](semantics-questions.md#s2-发送令牌)、[S3](semantics-questions.md#s3-消费令牌与后续执行) | Set 等到哪一步？哪些写入对接收方可见？Wait 阻止哪些执行阶段？ |
| [S4](semantics-questions.md#s4-管道屏障)、[S5](semantics-questions.md#s5-同一-aiv-的-vf-串行) | PIPE_ALL 能否按各管道独立完成建模？同一 AIV 的 VF 串行保证覆盖哪些阶段？ |
| [S6](semantics-questions.md#s6-vf-内方向性访存屏障) | 局部屏障对哪些地址和访存模式生效？跨 VF 是否另有约束？ |
| [M1](semantics-questions.md#m1-视图地址与访问权限) | 如何区分越过原视图、超出物理域和违反指令对齐要求？权限由谁检查？ |
| [M2](semantics-questions.md#m2-读取值与源快照)、[M3](semantics-questions.md#m3-写入可见性与粒度) | 未初始化通道只读不用时有何限制？DMA 何时取得源值？目标能否分段可见？单次向量访问的原子性粒度是多少？ |
| [D1](semantics-questions.md#d1-寄存器数据依赖的顺序保证) | 无显式 VF 屏障时，是否保证先取得依赖读值、再写入生效？直接与传递、同址与异址是否一致？是否仅保证值正确？ |
| [E1](semantics-questions.md#e1-指令输入与输出) | VMula 是否融合乘加？舍入、异常值和掩码如何影响结果？ |
| [B1–B3 适用边界](semantics-questions.md#7-其他建模边界) | 跨 block 通信、无同步冲突与硬件进展有哪些前提？ |
