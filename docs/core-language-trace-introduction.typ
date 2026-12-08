#set page(width: 16in, height: 9in, margin: 0pt)
#set text(font: ("New Computer Modern", "Noto Sans CJK SC"), size: 25pt, fill: rgb("#171717"))
#set par(leading: 0.55em)
#set list(spacing: 0.55em)
#set document(title: "Core Language: Syntax and Trace Semantics")
#let blue = rgb("#EDEFF9")
#let panel(body) = block(width: 100%, fill: blue, inset: 16pt, radius: 5pt)[#body]
#let slide(title, body) = {
  block(width: 100%, height: 8.9in, breakable: false)[
    #place(top + left, dx: 0.07in, dy: 0.07in, rect(width: 15.86in, height: 0.625in, fill: rgb("#CF0000")))
    #place(top + left, dx: 0.806in, dy: 0.95in, text(size: 34pt, weight: "bold")[#title])
    #place(top + left, dx: 0.806in, dy: 2in, block(width: 14.35in)[#body])
    #place(bottom + right, dx: -0.65in, dy: -0.2in, text(size: 17pt)[#context counter(page).display()])
  ]
  pagebreak(weak: true)
}

#slide([Core Language Syntax], [
  #set text(size: 23pt)
  #panel[
    $ c ::= k ∣ r ∣ b ∣ epsilon ∣ p quad v ::= c ∣ x $
    $ P ::= "run"\{C_1 parallel dots parallel C_n\}, quad n >= 1 $
  ]
  #v(0.12in)
  #grid(columns: (7.35in, 6.55in), gutter: 0.45in,
    [
      $ C ::= & "return"(overline(v)) \
        & ∣ "let" x = v "in" C \
        & ∣ x := "compute"[p](overline(v)); C \
        & ∣ x := "read"[p](v); C \
        & ∣ "write"[p](v_1,v_2); C $
    ],
    [
      $ & ∣ "setflag"[p,q](v); C \
        & ∣ "waitflag"[p,q](v); C \
        & ∣ "lock"(v); C \
        & ∣ "unlock"(v); C \
        & ∣ "if" v "then" \{C_1\} "else" \{C_2\} $
    ],
  )
  #v(0.15in)
  $k,r,b,epsilon$ 分别为 int、float、bool、event_id 常量；$p,q$ 为 pipeline_id。
  $x$ 为变量，$overline(v)$ 为有限操作数序列；$C$ 为命令，$P$ 为程序。
  #v(0.12in)
  语言采用 SSA 形式；read、write 和 compute 均异步执行；pipeline 标注静态确定。
])

#slide([Pipe：硬件执行单元与同步关系], [
  #grid(columns: (6.95in, 6.95in), gutter: 0.45in,
    panel[
      *用 Pipe 抽象执行单元*
      #v(0.2in)
      - compute 的不同运算，以及 read/write，通过 pipe 标注其执行单元。
      - `compute[p]`、`read[p]`、`write[p]` 使用统一的标注形式。
      - 具体硬件单元由配置中的 `unit(p)` 给出。
    ],
    panel[
      *基于 Pipe 的同步原语*
      #v(0.2in)
      - setflag/waitflag 表达源 pipe 与目标 pipe 之间的同步。
      - `setflag[p,q](ε)` 设置从 $p$ 到 $q$ 的同步通知。
      - `waitflag[p,q](ε)` 在 $q$ 等待来自 $p$ 的匹配通知。
      - 通知通过整个三元组 `(p,q,ε)` 匹配。
    ],
  )
])

#slide([Core Language 与 Ascend IR 的联系], [
  #set text(size: 24pt)
  #panel[
    *通过 pipe 抽象 Cube / Vector Core 的执行单元*
    #v(0.12in)
    将 Ascend IR 中分配到 Cube / Vector Core 及其执行单元的操作，
    表示为带 pipeline 标识的 `compute[p]`、`read[p]` 和 `write[p]`。
    具体硬件归属由配置中的 `unit(p)` 给出；多核心配置中的 pipeline 标识同时区分所属核心。
  ]
  #v(0.22in)
  #panel[
    *通过 pipe 表达 setflag / waitflag 同步*
    #v(0.12in)
    Ascend IR 的 `set_flag[set_pipe, wait_pipe, event_id]` 和匹配的 `wait_flag`
    对应 `setflag[p,q](ε)` 与 `waitflag[p,q](ε)`。
    $p$ 是源 pipeline，$q$ 是目标 pipeline，$epsilon$ 区分同一对 pipeline 的同步通知。
  ]
  #v(0.2in)
  核内同步示例：MTE2 完成数据搬运后设置通知，Vector pipeline 等待并消费该通知，随后发起计算。
])

#slide([Trace Semantics], [
  #set text(size: 26pt)
  *Events and traces*
  trace 是 event 的有限序列。interpretation 为每个 event 指定命令位置、event kind 和 payload。
  #v(0.17in)
  *Candidate behaviors*
  从程序生成有限 event set 和 operand-use records。每个 candidate trace 是某个生成的 event set 的 permutation 的有限 prefix。
  #v(0.17in)
  *Allowed behaviors*
  candidate trace 使用同一个 candidate witness 满足 synchronization axioms 和 completed-result value constraint 时，属于程序的 allowed behaviors。
])

#slide([异步操作与结果取值], [
  #set text(size: 26pt)
  - read、write、compute、setflag、waitflag 和 lock 分别具有发起与完成事件。unlock、branch 和 return 各有一个事件。
  - read、write、compute 和 setflag 发起后，当前分支可以继续执行；waitflag 和 lock 完成后，当前分支才能继续执行。
  - 每次使用异步结果分别选择候选值。产生结果的操作已经完成时，使用值必须等于完成结果。
  - compute 在发起时取得输入，其完成结果通过配置中的计算关系与这些输入关联。
  - 有限 trace 可以结束在操作尚未完成的阶段。return 不增加隐式等待。
])

#slide([示例一：显式同步], [
  #grid(columns: (7.4in, 6.5in), gutter: 0.45in,
    panel[
      #set text(size: 25pt)
      ```text
      run {
        x := compute[p](a);
        setflag[p,q](ε);
        waitflag[p,q](ε);
        y := compute[q](x);
        return(y)
      }
      ```
    ],
    [
      *命令名称*
      #v(0.12in)
      $c$：第一次 compute；$f$：setflag。 \
      $w$：waitflag；$u$：第二次 compute。
      #v(0.2in)
      $a$ 是常量操作数；$p$ 和 $q$ 是不同的 pipeline。
      #v(0.2in)
      希望保证：$u$ 使用的输入等于 $c$ 的完成结果。
    ],
  )
  #v(0.22in)
  $s_o$ 和 $d_o$ 分别表示操作 $o$ 的发起和完成事件。
  $<_t$ 表示事件在 trace 中的先后顺序。
])

#slide([示例一：候选执行中的全部事件], [
  #set text(size: 24pt)
  完整展开程序得到以下九个事件。候选 trace 取这些事件的排列及有限前缀；在此阶段尚未施加同步公理。
  #v(0.15in)
  #table(columns: (2.1in, 4.1in, 7.8in), inset: 10pt,
    [*命令*], [*事件*], [*事件携带的信息*],
    [$c$：compute], [$s_c$、$d_c$], [发起：pipeline $p$、输入 $a$；完成：结果 $nu_c$。],
    [$f$：setflag], [$s_f$、$d_f$], [发起：同步键 $(p,q,epsilon)$；完成：设置完成。],
    [$w$：waitflag], [$s_w$、$d_w$], [发起：同步键 $(p,q,epsilon)$；完成：等待完成。],
    [$u$：compute], [$s_u$、$d_u$], [发起：pipeline $q$、实际输入 $v_x$；完成：结果 $nu_u$。],
    [return], [$r$], [返回时实际取得的值 $v_y$。],
  )
  #v(0.12in)
  候选生成还记录 $u$ 对 $x$、return 对 $y$ 的使用。$v_x$ 与 $nu_c$ 的关系由完成后的取值约束决定。
])

#slide([A1：发起先于完成], [
  #set text(size: 23pt)
  #panel[
    *定义*
    #v(0.12in)
    当一个 operation 的 end event 出现在 trace 中时，它的 start event 必须已经出现在更早的位置。
  ]
  #v(0.22in)
  *形式化定义*
  #v(0.12in)
  $ forall o. d_o in "events"(t) ==> (s_o in "events"(t) and s_o <_t d_o) $
  #v(0.18in)
  适用于具有不同发起事件与完成事件的操作。
  #v(0.18in)
  对示例一中已经出现的完成事件，A1 分别给出：
  $ s_c <_t d_c, quad s_f <_t d_f, quad s_w <_t d_w, quad s_u <_t d_u. $
  trace 可以仅包含发起事件；return 仅对应单个事件 $r$。
])

#slide([A2：程序顺序与继续执行条件], [
  #set text(size: 22pt)
  #panel[
    *定义*
    同一个 branch 中，program order 上更早的 command 必须先发起。read、write、compute 和 setflag 发起后即可继续；waitflag 和 lock 完成后才能继续执行后续 command。
  ]
  #v(0.18in)
  *形式化定义*
  $ forall (o,u) in "po"(P). S_t(o) ◁_t S_t(u) and G_t(o) ◁_t S_t(u) $
  $ G_t(o) = cases(S_t(o) & "for read, write, compute, setflag", D_t(o) & "otherwise") $
  #v(0.1in)
  $S_t(o)$ 和 $D_t(o)$ 包含已经出现的发起事件和完成事件。
  $A ◁_t B$ 表示：$B$ 中的每个事件都具有一个来自 $A$ 的更早事件。
  #v(0.1in)
  代入程序顺序 $c,f,w,u,"return"$，得到：
  $ s_c <_t s_f <_t s_w <_t s_u <_t r, quad d_w <_t s_u, quad d_w <_t r. $
])

#slide([A3：源 pipeline 的前序操作完成], [
  #set text(size: 23pt)
  #panel[
    *定义*
    setflag 只有在 source pipeline 上此前发起的所有 operation 均完成后才能完成。该要求也包含其他 branch 向同一个 source pipeline 发起的 operation。
  ]
  #v(0.2in)
  *形式化定义*
  $ forall f,o,p,q. "head"(f) = "setflag"(p,q) and o prec_(p,t) f
    ==> D_t(o) ◁_t D_t(f) $
  #v(0.13in)
  $o prec_(p,t) f$ 表示二者均属于 pipeline $p$，且 $s_o <_t s_f$。
  #v(0.18in)
  A2 给出 $s_c <_t s_f$；$c$ 和 $f$ 均属于源 pipeline $p$。
  因此 $c prec_(p,t) f$，代入 A3 得到 $d_c <_t d_f$。
])

#slide([A4：通知匹配与消费], [
  #set text(size: 23pt)
  #panel[
    *定义*
    对每个由 source pipeline、target pipeline 和 event_id 组成的同步键，set_flag_end 和 wait_flag_end 必须交替出现，并从 set_flag_end 开始。每个 wait_flag_end 消费一个 notification。
  ]
  #v(0.18in)
  *形式化定义*
  $ forall h = (p,q,epsilon). pi_h(t) in "Pref"((⟨S,W⟩)^*) $
  #v(0.15in)
  $pi_h(t)$ 按 trace 顺序仅保留匹配的完成事件。
  $S$ 表示设置完成；$W$ 表示等待完成。
  Pref 表示取有限前缀；星号允许重复配对。
  #v(0.15in)
  示例一的 $f$ 和 $w$ 具有相同同步键 $(p,q,epsilon)$，且仅有这一对通知操作。
  因此 $d_w$ 出现时，A4 要求此前出现 $d_f$，得到 $d_f <_t d_w$。
])

#slide([A5：目标 pipeline 的后续发起], [
  #set text(size: 23pt)
  #panel[
    *定义*
    waitflag 发起后，target pipeline 上按 start order 位于其后的 operation，只有在该 waitflag 完成后才能发起。该要求也包含其他 branch 向同一个 target pipeline 发起的 operation。
  ]
  #v(0.2in)
  *形式化定义*
  $ forall w,u,p,q. "head"(w) = "waitflag"(p,q) and w prec_(q,t) u
    ==> D_t(w) ◁_t S_t(u) $
  #v(0.15in)
  $w prec_(q,t) u$ 表示二者均属于 pipeline $q$，且 $s_w <_t s_u$。
  #v(0.18in)
  A2 给出 $s_w <_t s_u$；$w$ 和 $u$ 均属于目标 pipeline $q$。
  因此 $w prec_(q,t) u$，代入 A5 得到 $d_w <_t s_u$。
  当前示例中 A2 也直接给出该约束；A5 还覆盖其他分支向 $q$ 发起的后续操作。
])

#slide([异步结果完成后的取值约束], [
  #set text(size: 23pt)
  #panel[
    *定义*
    当 read 或 compute 的 end event 先于使用其 result 的 operation 的 start event 时，该次使用必须取得完成的 result。提前使用可以取得任意 candidate value，也可以恰好等于最终 result。
  ]
  #v(0.2in)
  *形式化定义*
  $ forall (u,i,r,v) in U. forall e in S_t(u). forall d in "events"(t). forall nu.
    "Result"_kappa(r,d,nu) and d <_t e ==> v = nu $
  #v(0.14in)
  $U$ 记录每次使用：使用命令 $u$、操作数位置 $i$、产生结果的操作 $r$ 和取值 $v$。
  Result 表示 $d$ 是 $r$ 的 read_end 或 compute_end，且携带结果 $nu$。
  #v(0.15in)
  示例一中，$u$ 的输入使用记录为 $(u,0,c,v_x)$，
  $d_c$ 携带完成结果 $nu_c$。只要能够推出 $d_c <_t s_u$，该约束就要求 $v_x = nu_c$。
])

#slide([示例一：从事件顺序得到取值保证], [
  #set text(size: 23pt)
  考虑任意满足公理、且已经出现 $s_u$ 的候选 trace。
  #v(0.18in)
  #table(columns: (3.1in, 4.2in, 6.7in), inset: 12pt,
    [*使用的公理*], [*推出的顺序*], [*依据*],
    [A2 / A5], [$d_w <_t s_u$], [$u$ 在等待完成后才能发起。],
    [A4], [$d_f <_t d_w$], [等待消费同键的设置通知。],
    [A2、A1、A3], [$d_c <_t d_f$], [$c$ 在 $f$ 前发起；$f$ 完成需等待 $c$ 完成。],
  )
  #v(0.18in)
  #panel[
    $ d_c <_t d_f <_t d_w <_t s_u $
    由 trace 顺序的传递性，$d_c <_t s_u$。
    将 $u$ 的输入使用记录代入取值约束，得到 $v_x = nu_c$。
  ]
  #v(0.15in)
  因此，每次 $u$ 发起时，其输入都等于 $c$ 的完成结果。
])

#slide([示例二：提前使用 compute 结果], [
  #set text(size: 24pt)
  #grid(columns: (7.2in, 6.7in), gutter: 0.45in,
    panel[
      ```text
      run {
        x := compute[p](a);
        y := compute[q](x);
        return(y)
      }
      ```
    ],
    [
      $c$：产生结果的 compute。 \
      $u$：使用结果的 compute。 \
      $r$：return 事件。
      #v(0.18in)
      $p$ 和 $q$ 是不同的 pipeline。两次 compute 均为异步操作。
    ],
  )
  #v(0.2in)
  *同步失败的合法 trace*
  $ s_c quad s_u quad d_u quad d_c quad r $
  该 trace 满足 A1；A2 仅要求 $s_c <_t s_u$。由于 $s_u <_t d_c$，取值约束允许 $u$ 的输入与 $c$ 的完成结果不同。
  #v(0.12in)
  例如，$c$ 的完成结果为 $42$，而 $u$ 发起时取得的输入为 $7$。
  $u$ 的完成结果按照该实际输入计算，程序未能保证 $u$ 使用 $c$ 的完成结果。
])

#slide([示例三：GitCode issue\#920 原例的错误], [
  #set text(size: 22pt)
  #set par(leading: 0.4em)
  #panel[
    *每轮计算的数据依赖*
    #v(0.1in)
    Vector 写 L1 → Cube 读 L1 并执行 `mmad` → fixpipe 写 UB → Vector 读 UB。
  ]
  #v(0.16in)
  Vector 的 L1 写入与 UB 读取属于同一个 work item；Cube 的计算与 fixpipe 属于另一个 work item。
  L1 形成 Vector → Cube 依赖，UB 形成 Cube → Vector 依赖。
  #v(0.16in)
  #table(columns: (3in, 5.5in, 5.5in), inset: 8pt,
    [*skew 阶段安排*], [*Vector work item*], [*Cube work item*],
    [`preload_num`], [`1`：领先一轮], [`0`],
    [UB 结果交接], [读取本轮需要的结果], [本轮结果尚未产出],
  )
  #v(0.16in)
  Vector 因而读取上一轮 UB 内容：预期 $(528,560,592)$，实际 $(0,528,560)$。
  #v(0.13in)
  #text(size: 19pt)[
    修复检测本地 buffer 的跨 work item 依赖环，命中后跳过该循环的 skew pipelining。
    #link("https://gitcode.com/Ascend/AscendNPU-IR/pull/5025")[来源：关联修复 PR !5025 的原例与 IR 对比]
  ]
])

#slide([示例三：Core Lang 如何表示原例], [
  #set text(size: 21pt)
  #set par(leading: 0.4em)
  #table(columns: (4.1in, 5.2in, 4.7in), inset: 8pt,
    [*原例中的对象或行为*], [*Core Lang 中的表示*], [*含义*],
    [相同 TCB ID 的两个 UB alloc], [同一个地址 $b$，初值 $0$], [保留物理 buffer 的共享关系。],
    [Vector 读取、fixpipe 写入], [`read[V](b)`、`write[F](b, y)`], [pipeline 标注区分执行单元；两个分支表示各侧操作。],
    [三轮计算与结果交接], [展开三次 read/write；写入常量 $528,560,592$], [用已知结果代替矩阵计算。],
    [读取早于本轮结果写入], [异步发起/完成事件及其 trace 顺序], [展示读取初值或上一轮结果的执行。],
  )
])

#slide([示例三：UB 交接的 Core Lang 程序], [
  #set text(size: 23pt)
  #grid(columns: (7.4in, 6.5in), gutter: 0.45in,
    panel[
      #set text(size: 22pt)
      ```text
      run {
        r0 := read[V](b);
        r1 := read[V](b);
        r2 := read[V](b);
        return(r0, r1, r2)
      ||
        write[F](b, 528);
        write[F](b, 560);
        write[F](b, 592);
        return()
      }
      ```
    ],
    [
      *命令名称与共享地址*
      #v(0.12in)
      $R_0,R_1,R_2$：三次 read。 \
      $W_0,W_1,W_2$：三次 write。
      #v(0.15in)
      $V$：Vector 侧读取 pipeline。 \
      $F$：Cube 侧 fixpipe 写入 pipeline。
      #v(0.15in)
      同一 TCB ID 的 buffer 映射到共享地址 $b$，初值为 $0$。三个常量代替三轮计算结果。
      #v(0.15in)
      预期返回 $(528,560,592)$。
    ],
  )
  #v(0.13in)
  #text(size: 19pt)[
    #link("https://gitcode.com/Ascend/AscendNPU-IR/issues/920")[来源：AscendNPU-IR #920]
  ]
])

#slide([示例三：候选执行中的全部事件], [
  #set text(size: 21pt)
  #set par(leading: 0.4em)
  三次 read、三次 write 各有发起与完成事件，两个 return 各有一个事件，共十四个事件。
  #v(0.18in)
  #table(columns: (2.5in, 4in, 7.5in), inset: 8pt,
    [*命令*], [*事件*], [*事件携带的信息*],
    [$R_i$，$i=0,1,2$], [$s_(R_i)$、$d_(R_i)$], [发起：pipeline $V$、地址 $b$；完成：读取结果 $nu_i$。],
    [$W_i$，$i=0,1,2$], [$s_(W_i)$、$d_(W_i)$], [发起：pipeline $F$、地址 $b$、写入值 $y_i$；完成：写入完成。],
    [Vector 分支 return], [$rho_V$], [返回使用值 $(v_0,v_1,v_2)$。],
    [Cube 分支 return], [$rho_F$], [返回空序列。],
  )
  #v(0.18in)
  $ (y_0,y_1,y_2) = (528,560,592) $
  #v(0.12in)
  返回值的使用记录为 $(u_V,i,R_i,v_i)$，其中 $u_V$ 是 Vector 分支的 return 命令。
  #v(0.16in)
  为解释数值，本例采用单地址内存解释：write 完成时更新 $b$；read 完成时取得 $b$ 的当前值。
  同步公理单独约束事件顺序。
])

#slide([示例三：读取上一迭代结果的 trace], [
  #set text(size: 21pt)
  #set par(leading: 0.4em)
  #panel[
    $ t = ⟨s_(R_0), d_(R_0), s_(W_0), d_(W_0),
      s_(R_1), d_(R_1), s_(W_1), d_(W_1), $
    $ quad s_(R_2), d_(R_2), s_(W_2), d_(W_2), rho_V, rho_F⟩ $
  ]
  #v(0.18in)
  #table(columns: (3.1in, 3.5in, 7.4in), inset: 8pt,
    [*完成事件*], [*地址 $b$ 的内容*], [*读取结果或更新*],
    [$d_(R_0)$], [$0$], [$nu_0=0$，取得初始值。],
    [$d_(W_0)$], [$528$], [第一轮 Cube 结果写入。],
    [$d_(R_1)$], [$528$], [$nu_1=528$，取得第一轮结果。],
    [$d_(W_1)$], [$560$], [第二轮 Cube 结果写入。],
    [$d_(R_2)$], [$560$], [$nu_2=560$，取得第二轮结果。],
    [$d_(W_2)$], [$592$], [第三轮 Cube 结果写入。],
  )
  #v(0.15in)
  该 trace 展示整体滞后一轮的错误执行；抽象程序还允许其他交错。
])

#slide([示例三：公理允许的顺序与错误取值], [
  #set text(size: 21pt)
  #set par(leading: 0.4em)
  #table(columns: (2.5in, 5.1in, 6.4in), inset: 8pt,
    [*约束*], [*本 trace 中的情况*], [*结论*],
    [A1], [$s_(R_i)<_t d_(R_i)$；$s_(W_i)<_t d_(W_i)$。], [所有异步操作均先发起、后完成。],
    [A2], [两个分支分别按 $0,1,2$ 的顺序发起操作，最后 return。], [保持各分支的程序顺序。],
    [A3–A6], [抽象程序没有 flag 或 lock 操作。], [这些公理没有增加跨分支的完成顺序。],
    [完成后的取值约束], [$d_(R_i)<_t rho_V$，因此 $v_i=nu_i$。], [return 使用三次读取已经完成的结果。],
  )
  #v(0.2in)
  #panel[
    内存解释给出 $(nu_0,nu_1,nu_2)=(0,528,560)$，因此返回 $(0,528,560)$。
    #v(0.12in)
    不能保证原计算需要的 $d_(W_i)<_t s_(R_i)$。
    读取已经完成，但取得了旧的内存内容。
  ]
  #v(0.15in)
  #text(size: 19pt)[
    #920 的 skew 阶段安排使 Vector 领先 Cube 一轮。本例展示对应的错误行为；
    它没有证明原编译产物与该抽象程序的行为集合等价。
  ]
])
