# PLDI 独立评审建议的 Related Work 文献

评审对象为 *Deriving an Effect-Handler Interpreter from Trace Axioms for Asynchronous Pipelines*。截至 2026 年 12 月 1 日，评审建议在当前稿件中讨论 31 篇工作，其中 18 篇待补、13 篇已有。下列顺序体现与论文贡献的关系。

## 与核心论证直接比较的 8 篇，均待补

| 论文 | 需要说明的技术关系 |
|---|---|
| 1. Dvir, Kammar, Lahav & Plotkin. *Two-sorted algebraic decompositions of Brookes’s shared-state denotational semantics*. FoSSaCS 2025. [原文](https://doi.org/10.1007/978-3-031-90897-2_18) | §5.2 的 reify 把单条状态对迹表示为代数效应项，再对迹集合取可数并。命题 23 和定理 24 说明其与迹闭包、自由模型的关系。本文从源程序和迹公理构造按请求逐步执行的解释器，保留未完成操作的身份。 |
| 2. Godbole, Manerkar & Seshia. *Automated Conversion of Axiomatic to Operational Models: Theory and Practice*. FMCAD 2022. [原文](https://people.eecs.berkeley.edu/~sseshia/pubdir/ax2op-fmcad22.pdf) | 对受限 µspec 公理生成有限状态操作模型。应比较 refinability、extensibility 和固定重排界限下的 t-completeness。本文的重放预算衡量解释器步数，两种界限约束不同的对象。 |
| 3. Chappe, Henrio & Zakowski. *Monadic Interpreters for Concurrent Memory Models: Executable Semantics of a Concurrent Subset of LLVM IR*. CPP 2025. [原文](https://cambium.inria.fr/~yzakowsk/papers/micro-threads.pdf) | 已用 Choice Trees、线程交错和分层 handlers 实现并发 LLVM 语义，并提取 OCaml 解释器。应比较语义的起点、可用动作如何确定，以及本文连接独立迹公理和 handler 的两个对应结果。 |
| 4. Bansal et al. *Modular GPU Programming with Typed Perspectives*. PLDI 2026. [原文](https://manya-bansal.github.io/prism.pdf) | Prism 的核心语言 Bundl 在操作语义中使用 handlers 表示延迟的异步计算，并使用信号量同步。其 perspective 类型安全与本文的有限前缀等价各自约束哪些行为，应当明确。 |
| 5. Ahman & Pretnar. *Asynchronous Effects*. POPL 2021. [原文](https://doi.org/10.1145/3434305) | 把异步操作分解为发出 signal 和接收 interrupt，使用 promise 和 await 组织结果处理。可据此比较本文发出请求、使用句柄、完成请求三个时刻及其控制归属。 |
| 6. An, Wang & Qian. *AccelSync: Verifying Synchronization Coverage in Accelerator Pipeline Programs*. arXiv，2026 年 5 月。 [原文](https://arxiv.org/abs/2605.07881) | 在参数化硬件模型上检查跨执行单元、同一缓冲区的写读是否受 happens-before 保护，覆盖 Ascend 910B2 与 Cambricon MLU370。适合用同一个缓冲区复用案例比较同步覆盖检查、合法前缀生成与具体读取值。 |
| 7. Ambal et al. *Semantics of Remote Direct Memory Access: Operational and Declarative Models of RDMA on TSO Architectures*. OOPSLA 2024. [原文](https://doi.org/10.1145/3689781) | 直接比较异步请求的排队、传播和完成通知。文中机械化了两个操作模型间的等价，另以书面证明确立声明模型与简化操作模型的对应。 |
| 8. Foster, Hur & Woodcock. *Formally Verified Simulations of State-Rich Processes Using Interaction Trees in Isabelle/HOL*. CONCUR 2021. [原文](https://doi.org/10.4230/LIPIcs.CONCUR.2021.20) | 将可执行交互进程与 CSP 的 failures-divergences 语义联系起来。可解释为何本文还须保留调度器收到的候选顺序和可用性，才能得到具体策略下的函数等价。 |

## 可合并讨论的 10 篇，均待补

| 论文 | 与现稿哪一处有关 |
|---|---|
| 9. Brookes. *Full Abstraction for a Shared-Variable Parallel Language*. Information and Computation, 1996. [原文](https://doi.org/10.1006/inco.1996.0056) | Dvir 等分解的迹模型及其 stuttering、mumbling 闭包。本文精确保留发出和完成事件。 |
| 10. Abadi & Plotkin. *A Model of Cooperative Threads*. POPL 2009. [原文](https://doi.org/10.1145/1480881.1480887) | 连接协作线程的迹语义与代数结构。其 async、yield 可与分支返回之后仍可完成的请求比较。 |
| 11. Chappe et al. *Choice Trees: Representing Nondeterministic, Recursive, and Impure Programs in Coq*. POPL 2023，期刊扩展版 JFP 2025。 [会议原文](https://doi.org/10.1145/3571254) | 区分可见事件与内部非确定选择，为 CPP 2025 的解释器提供基础。两个版本合计一项工作。 |
| 12. Donaldson, Kroening & Rümmer. *Automatic Analysis of DMA Races Using Model Checking and k-Induction*. Formal Methods in System Design, 2011. [作者原文](https://www.kroening.com/papers/fmsd2011-cellmc.pdf) | 已验证异步 DMA、等待与双缓冲中的竞态。可比较全程序无竞态结论与本文的具体执行前缀。 |
| 13. Sung et al. *A Barrier-Free Synchronization Algorithm for Multi-Engine AI Accelerators*. 2026 年 8 月公开，CGO 2027 待刊。 [作者原文](https://arxiv.org/abs/2608.13757) | Trainium 多引擎通过指令完成计数与动态等待阈值实现循环内同步，给出 Lean 互模拟证明。适合比较完成身份、跨引擎依赖和循环复用。 |
| 14. Chen et al. *Tawa: Automatic Warp Specialization for Modern GPUs with Asynchronous References*. CGO 2026. [作者原文](https://www.csl.cornell.edu/~zhiruz/pdfs/tawa-cgo2026.pdf) | 用异步引用的 acquire/release 管理多缓冲。可说明实现缓冲区交接时需要追踪的阶段与所有者。 |
| 15. Yadav, Garland, Aiken & Bauer. *Task-Based Tensor Computations on Modern GPUs*. PLDI 2025. [原文](https://doi.org/10.1145/3729262) | Cypress 将张量任务映射到含异步传输与计算的 Hopper 内核。可与 Tawa 一起交代双缓冲案例的编译背景。 |
| 16. L. Koska, T. Koska & B. Koska. *Formalizing PTX in Lean to Prove GPU Kernel Correctness*. arXiv，2026 年 11 月 3 日。 [作者原文](https://arxiv.org/abs/2611.04447) | 用 PTX 形式化语义证明含异步操作的内核性质，包含 GEMM、FlashAttention。可比较针对完整执行的程序性质与针对有限前缀的解释器对应。 |
| 17. Wu et al. *SentryWard: Formal Verification of Warp-Specialized GPU Kernels*. arXiv，2026 年 11 月 25 日。 [作者原文](https://arxiv.org/abs/2611.33817) | 修订时可补充的同期工作，公开时间晚于本届投稿截止。把 Weft 的同步分析扩展到带在途事务的 mbarrier，构造跨调度保持的 happens-before 图以检查资源复用。 |
| 18. Chalupa et al. *Data-Centric Dynamic Partial Order Reduction*. POPL 2018. [原文](https://doi.org/10.1145/3158119) | 以 reads-from 等价划分执行探索空间。与 Wolff 等的模糊测试及本文的读取来源见证放在一起，可以区分约简、引导测试与回放三种用途。 |

## 现稿应保留的 13 篇

| 论文 | 现稿中的比较重点 |
|---|---|
| 19. Nienhuis, Memarian & Sewell. *An Operational Semantics for C/C++11 Concurrency*. OOPSLA 2016. [原文](https://doi.org/10.1145/2983990.2983997) | 声明式公理与增量操作模型的机械化对应。 |
| 20. Sharma, Bauer & Aiken. *Verification of Producer-Consumer Synchronization in GPU Programs*. PLDI 2015. [原文](https://doi.org/10.1145/2737924.2737962) | Weft 对可复用屏障轮次的推断及其生产者、消费者同步保证。 |
| 21. Ager et al. *A Functional Correspondence between Evaluators and Abstract Machines*. PPDP 2003. [原文](https://doi.org/10.1145/888251.888254) | 从求值器转换出抽象机器的函数对应，比较两种推导的起点。 |
| 22. Danvy & Nielsen. *Refocusing in Reduction Semantics*. BRICS RS-04-26, 2004. [原文](https://tidsskrift.dk/brics/article/view/21851) | 合并上下文填充与分解。本文还要保留决定动态操作身份的程序路径。 |
| 23. Plotkin & Pretnar. *Handlers of Algebraic Effects*. ESOP 2009. [原文](https://doi.org/10.1007/978-3-642-00590-9_7) | handler 对代数操作及续延的解释。 |
| 24. Xia et al. *Interaction Trees: Representing Recursive and Impure Programs in Coq*. POPL 2020. [原文](https://doi.org/10.1145/3371119) | 用有类型的事件与回复表示交互计算，并解释这些事件。 |
| 25. Sivaramakrishnan et al. *Retrofitting Effect Handlers onto OCaml*. PLDI 2021. [原文](https://doi.org/10.1145/3453483.3454039) | OCaml 一次性续延，以及检查请求是否可执行与实际恢复续延之间的区别。 |
| 26. Mathur, Pavlogiannis & Viswanathan. *Optimal Prediction of Synchronization-Preserving Races*. POPL 2021. [原文](https://doi.org/10.1145/3434317) | 寻找保持同步顺序的竞态见证与回放给定见证各自承担的证明义务。 |
| 27. Wolff et al. *Greybox Fuzzing for Concurrency Testing*. ASPLOS 2024. [原文](https://doi.org/10.1145/3620665.3640389) | 用读写来源引导测试。本文可通过写操作身份区分载荷相同的不同缓冲轮次。 |
| 28. Ang & Mathur. *Predictive Monitoring with Strong Trace Prefixes*. CAV 2024. [原文](https://doi.org/10.1007/978-3-031-65630-9_9) | strong trace prefix 允许特定的删除和重排，本文定理讨论有序记录序列的普通前缀。 |
| 29. Farzan & Mathur. *Coarser Equivalences for Causal Concurrency*. POPL 2024. [原文](https://doi.org/10.1145/3632873) | 成组交换事件时，须额外检查是否保留本文信号发出时捕获的依赖。 |
| 30. Ang & Mathur. *Predictive Monitoring against Pattern Regular Languages*. POPL 2024. [原文](https://doi.org/10.1145/3632915) | 在合法重排中寻找满足模式的执行，与验证指定脚本合法性的关系。 |
| 31. Svyatlovskiy, Mermelstein & Lahav. *Compositional Semantics for Shared-Variable Concurrency*. PLDI 2024. [原文](https://doi.org/10.1145/3656399) | 其充分性与完全抽象结果涉及观察与程序上下文。本文固定一个程序，逐一对应其合法前缀。 |
