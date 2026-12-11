#set page(width: 16in, height: 9in, margin: 0pt)
#set text(font: ("New Computer Modern", "Noto Sans CJK SC"), size: 24pt, fill: rgb("#171717"))
#set par(leading: 0.52em)
#set list(spacing: 0.48em)
#set document(title: "UnifiedInterpreter 项目周报 · 2026-12-11")

#let panel(body) = block(width: 100%, fill: rgb("#EDEFF9"), inset: 16pt, radius: 5pt)[#body]
#let columns(left, right) = grid(columns: (6.95in, 6.95in), gutter: 0.45in, panel(left), panel(right))
#let slide(title, body) = {
  block(width: 100%, height: 8.9in, breakable: false)[
    #place(top + left, dx: 0.07in, dy: 0.07in, rect(width: 15.86in, height: 0.625in, fill: rgb("#CF0000")))
    #place(top + left, dx: 0.806in, dy: 0.95in, text(size: 34pt, weight: "bold")[#title])
    #place(top + left, dx: 0.806in, dy: 1.88in, block(width: 14.35in)[#body])
    #place(bottom + right, dx: -0.65in, dy: -0.2in, text(size: 17pt)[#context counter(page).display()])
  ]
  pagebreak(weak: true)
}

#let review-columns(first, second, third) = grid(
  columns: (1fr, 1fr, 1fr),
  gutter: 0.30in,
  panel(first),
  panel(second),
  panel(third),
)

#slide([Interpreter 与 Scheduler 的结构], [
  #panel[
    Interpreter 接收 HFusion 或 HIVM 的 AST 和启动配置，向 Scheduler 申请一条 trace，再按返回的事件顺序执行。
  ]
  #v(0.24in)
  #columns([
    *Interpreter · H1–H5*
    #v(0.15in)
    - H1 记录指令位置，H2 确定执行流所在的硬件核心。
    - H3 执行计算，H4 处理带类型的访存。
    - H5 管理异步任务、flag 和 barrier。
  ], [
    *Scheduler*
    #v(0.15in)
    - 竞争分析从 IR 中定位冲突访问，并构造可重放的事件序列。
    - 调度枚举使用 Interpreter 提供的可执行动作，交付历史由 SQLite 保存。
  ])
  #v(0.24in)
  Interpreter 已向华为交付。
])

#slide([华为难题揭榜预答辩 · 已通过], [
  #panel[
    *验证结果*　覆盖 *170 份 IR* · 检出 *74 / 74 份缺陷 IR* · 取证耗时中位数 *0.97 秒* \
    #text(size: 21pt)[固定输入下，检出数据竞争 62 份、同步死锁 9 份、无效访存 3 份。]
  ]
  #v(0.24in)
  #set text(size: 21pt)
  #review-columns([
    *实测覆盖与环境*
    #v(0.15in)
    - 85 组 HFusion / HIVM 用例，含 2500 行以上的工业算子，覆盖 Ascend 910B1 / 950。
    - 覆盖 FlashAttention、GQA 稀疏 Attention 和 CV / VV 融合算子，涉及多缓冲及流水线同步。
    - Ubuntu 24.04 x86_64 CPU 离线验证。
  ], [
    *技术诉求与实测结果*
    #v(0.15in)
    - HFusion、HIVM 可在 CPU 上解释执行。评审材料同时展示了 Triton 原生与亲和链路的验证结果。
    - 单份取证耗时 0.47–17.06 秒，输出源码位置和可回放轨迹用于辅助定界。典型 CV 精度问题的业务定位目标为 ≤ 8 小时。
  ], [
    *交付成果与合作计划*
    #v(0.15in)
    - 已交付离线解释器、回归用例和复现手册，支持常规算子的 CPU 离线解释执行。
    - 2026 年 12 月拟立项，将 IR 验证接入 CV 精度定位流程，并用于检测 Agent 生成算子中的缺陷。
  ])
])

#slide([华为初审反馈与技术回应], [
  #panel[内部预审整体反馈积极，初步认为方案可行。]
  #v(0.16in)
  #set text(size: 20pt)
  #set par(leading: 0.40em, spacing: 0.45em)
  #set list(spacing: 0.35em)
  #review-columns([
    *验证能力与可扩展性*
    #v(0.10in)
    *初审反馈*
    - SMT 求解的复杂度如何？
    - 大规模 Shape 下，现有方法能处理哪些情况？
    - 循环上界未知时，现有方法能分析哪些情况？
    - 如何评估误报（False Positive）和漏报（False Negative）？
    #v(0.10in)
    *技术回应* \
    用真实 Benchmark 评估开销和覆盖能力。模型正确时预期无误报，测试仍可能漏报，可用启发式搜索优先检查更可能出错的 Trace。
  ], [
    *解释器正确性与可信性*
    #v(0.10in)
    *初审反馈*
    - 如何验证解释器本身的实现正确？
    - 如何核实解释结果与真实硬件的执行行为一致？
    - 解释执行和测试是否可能遗漏潜在错误？
    #v(0.10in)
    *技术回应* \
    针对关键 Op 开展差分测试，比对真实硬件结果。若有 RTL 或正式语义规范，可探索形式化验证。
  ], [
    *MLIR 集成与 IR 语义建模*
    #v(0.10in)
    *初审反馈*
    - 是否需要引入 OCaml 等较重的依赖？
    - 能否用 C++ 实现 MLIR 原生集成，并以 Pass 或 Hook 接入？
    - 如何处理不同编译阶段的 IR 语义差异？
    - Op 的 Attribute 改变语义时，解释器如何区分？
    #v(0.10in)
    *技术回应* \
    考虑用 C++ 显式管理 Handler，经 MLIR Pass 或 Hook 接入。按实际语义区分 Op。
  ])
])
