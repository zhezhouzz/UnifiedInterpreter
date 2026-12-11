#set page(paper: "a4", margin: 22mm, numbering: "1")
#set text(font: ("New Computer Modern", "Noto Sans CJK SC"), size: 12pt)
#set par(leading: 0.65em, spacing: 0.8em)
#set heading(numbering: none)
#set document(title: "UnifiedInterpreter 项目周报讲稿 · 2026-12-11")

= 第 1 页　Interpreter 与 Scheduler 的结构（约 60 秒）

HFusion 和 HIVM 的 MLIR 解析后使用同一套 AST。启动配置指定入口、参数、初始内存和执行流。Interpreter 将 AST、IR 层和启动配置交给 Scheduler，申请一条 trace，也就是按顺序排列的执行事件，再按这条 trace 执行指令。

Interpreter 的 H1 记录指令位置，H2 确定执行流所在的硬件核心，H3 执行计算，H4 处理带类型的访存，H5 管理异步任务、flag 和 barrier。Scheduler 可以定位冲突访问、构造可重放的事件序列，也可以枚举 Interpreter 给出的可执行动作。已交付的调度记录保存在 SQLite 中。我们已经向华为交付了 Interpreter。

#pagebreak()
= 第 2 页　华为难题揭榜预答辩 · 已通过（约 90 秒）

本周我们通过了华为难题揭榜预答辩。固定输入的离线测试覆盖 85 组用例，每组包含一份 HFusion 和一份 HIVM，共 170 份 IR。测试检出了全部 74 份已知缺陷 IR，其中 62 份出现数据竞争，9 份出现同步死锁，3 份出现无效访存。

测试在 Ubuntu 24.04 的 x86_64 CPU 环境离线运行，涵盖 Ascend 910B1 和 950 的样例，包括 FlashAttention、GQA 稀疏 Attention 和典型 CV、VV 融合算子，也涉及多缓冲和流水线同步。评审材料同时展示了 Triton 原生与亲和编译链路的验证结果。

单份取证耗时在 0.47 到 17.06 秒之间，中位数是 0.97 秒。工具输出问题所在的 IR 位置和可回放轨迹，帮助业务团队定界。典型 CV 精度问题的业务定位目标是八小时以内，完整流程还需要在实际业务中核验。

目前已交付离线解释器、回归用例和复现手册。后续拟将 IR 验证接入 CV 精度定位流程，并用于检查 Agent 生成的算子。

#pagebreak()
= 第 3 页　华为初审反馈与技术回应（约 150 秒）

专家首先关注 SMT 求解的复杂度，以及大 Shape、循环上界未知时，现有方法可以分析哪些情况。我们建议选取真实的大规模 Benchmark，测量求解开销和检测覆盖情况。语义模型正确是预期没有误报的前提。发现误报时，可以用触发误报的用例检查和修正模型。解释执行和测试能够检查的 Trace 有限，因此仍可能漏报。已有的启发式设计可以优先搜索更可能触发错误的 Trace，其效果需要结合 Benchmark 评估。

关于解释器正确性，专家希望知道怎样验证实现，以及怎样确认它和真实硬件的行为一致。可以通过差分测试比较同一用例在不同实现中的执行结果。对于重点 Op，还可以专门编写测试程序，用相同输入在解释器和真实硬件上分别运行，再比对结果。如果能获得 RTL 或正式的硬件语义规范，可以进一步探索形式化验证。

在 MLIR 接入方面，专家希望减少 OCaml 依赖。现有解释器使用的 OCaml 特性较少，可以考虑用 C++ 实现核心逻辑，在实现中显式管理 Effect Handler。讨论中也提出，可以通过 MLIR 原生 Pass 或 Hook 将验证接入编译流程。

专家还问如何处理跨阶段语义的细微差异。解释器按实际语义区分 Op。Attribute 改变语义时，要分别处理相应的取值。跨阶段的同名 Op 如果语义不同，也应分别建模。语义相近的操作可以共用参数化模型，具体的跨阶段差异可以参考编译器的 Lowering 实现。

后续工作包括大规模 Benchmark 评估、解释器正确性验证，以及 MLIR 原生集成。
