import CoreLanguage.Axiomatic.TraceSemantics

import CoreLanguage.Axiomatic.Origins

/- 每个 block 一条轨迹。每条 AIV 执行流有一条 VF 队列，可以调用不同的函数。 -/
namespace CoreTrace.VF

-- 视图编号和相对于视图起点的元素偏移。实际位置由绑定的内存布局计算。
abbrev Address := Nat × Nat
abbrev Reads (V : Type) := Nat → Option V
abbrev StoreFn (V : Type) := Reads V → Option V

inductive Direction where
  | vst_vld | vld_vst
  deriving DecidableEq

-- j 按程序实例化顺序编号。地址和方向是要与程序核对的属性。
inductive Tag where
  | load (j : Nat) (address : Address)
  | store (j : Nat) (address : Address)
  | membar (j : Nat) (direction : Direction)
  deriving DecidableEq

def Tag.index : Tag → Nat
  | .load j _ | .store j _ | .membar j _ => j

structure Fence where
  index : Nat
  direction : Direction
  before : List Tag

def Fence.tag (f : Fence) := Tag.membar f.index f.direction

structure Code where
  loads : List (Nat × Address)
  stores : List (Nat × Address × List Nat)
  fences : List Fence
  limits : List (Nat × Nat) := [] -- 非 ALL 的 Store 记录有效前缀长度
  outside : List Nat := [] -- 原始多维索引越界，仅供安全检查

def Code.tags (c : Code) :=
  c.loads.map (fun p => Tag.load p.1 p.2) ++
  c.stores.map (fun p => Tag.store p.1 p.2.1) ++ c.fences.map Fence.tag

def Code.distinct (c : Code) := (c.tags.map Tag.index).Nodup

-- 依赖的两端均为指令编号。地址相同不产生也不合并寄存器依赖。
def Code.depends (c : Code) (src dst : Nat) :=
  ∃ a sources, c.stores.lookup dst = some (a,sources) ∧ src ∈ sources

def source : Direction → Tag → Bool
  | .vst_vld, .store .. | .vld_vst, .load .. => true
  | _, _ => false

def target : Direction → Tag → Bool
  | .vst_vld, .load .. | .vld_vst, .store .. => true
  | _, _ => false

def ordered (c : Code) (seen : Nat → Prop) (t : Tag) : Prop :=
  ∀ f ∈ c.fences,
    (t = f.tag → ∀ u ∈ f.before, source f.direction u = true → seen u.index) ∧
    (target f.direction t = true → t ∉ f.before → seen f.index)

-- 已绑定实参的 VF。普通操作不产生 Function。
structure Function (D : Domains) (V : Type) where
  code : Code
  read : Memory D → Address → Option V
  write : Memory D → Option Nat → Address → V → Option (Memory D)
  stores : Option (List (Nat × StoreFn V))

def Function.commit (f : Function D V) (mem : Memory D) (j : Nat) (a : Address) (v : V) :=
  f.write mem (f.code.limits.lookup j) a v

-- 只向目标 Store 提供其 SSA 来源的实际读值。缺失的记录仍为 none。
def Function.evalStore (f : Function D V) (dst : Nat) (reads : Reads V) : Option V := do
  let (_,deps) ← f.code.stores.lookup dst
  let evaluate ← (← f.stores).lookup dst
  evaluate (fun src => if src ∈ deps then reads src else none)

theorem Function.evalStore_congr (f : Function D V) {dst : Nat} {r r' : Reads V}
    (same : ∀ j, f.code.depends j dst → r j = r' j) :
    f.evalStore dst r = f.evalStore dst r' := by
  unfold evalStore
  cases eq : f.code.stores.lookup dst with
  | none => rfl
  | some p =>
    have restricted : (fun j => if j ∈ p.2 then r j else none) =
        (fun j => if j ∈ p.2 then r' j else none) := by
      funext j
      split
      · exact same j ⟨p.1,p.2,eq,by assumption⟩
      · rfl
    simp only [Option.bind_eq_bind,Option.bind_some,restricted]

structure Machine (D : Domains) (V : Type) where
  pipe : Nat → Nat
  resolve (stream opcode : Nat) (args : List (Value D)) (reads writes : List Nat) :
    Option (Function D V)

structure Call (D : Domains) where
  id : IssueId
  item : Item D

inductive Event (D : Domains) (V : Type) where
  | outer (event : CoreTrace.Event D)
  | internal (call : Call D) (tag : Tag) (value : Option V)

structure Frame (V : Type) where
  seen : Nat → Prop := fun _ => False
  reads : Reads V := fun _ => none

structure State (D : Domains) (V : Type) where
  obs : Observations D
  origins : Origins D := {}
  frames : IssueId → Frame V := fun _ => {}

variable {D : Domains} {V : Type} (m : Machine D V) (h : Hardware D) (active : List Nat)

def project (t : List (Event D V)) : List (CoreTrace.Event D) :=
  t.filterMap fun e => match e with
    | .outer x => some x
    | .internal .. => none

@[simp] theorem project_append (t u : List (Event D V)) :
    project (t ++ u) = project t ++ project u := List.filterMap_append

def identify (s : State D V) : Event D V → Option EventId
  | .outer e => s.origins.identify e
  | .internal c t _ => some (.internal c.id t.index)

def body (stream : Nat) : Item D → Option (Function D V)
  | .operation op args r w => m.resolve stream op args r w
  | _ => none

def retiring : CoreTrace.Event D → Bool
  | .done u p _ i _ => p == m.pipe u && (body m u i).isSome
  | _ => false

def head (s : State D V) (c : Call D) :=
  (s.origins.pending c.id.stream (m.pipe c.id.stream))[0]? = some (c.id.ordinal,c.item)

def pending (s : State D V) (c : Call D) :=
  (c.id.ordinal,c.item) ∈ s.origins.pending c.id.stream (m.pipe c.id.stream)

def Frame.record (r : Frame V) (t : Tag) (v : Option V) : Frame V where
  seen k := k = t.index ∨ r.seen k
  reads := match t with
    | .load j _ => update r.reads j v
    | _ => r.reads

def record (s : State D V) (c : Call D) (t : Tag) (v : Option V) : State D V :=
  { s with
    frames := fun id => if id = c.id then (s.frames id).record t v else s.frames id
    obs := match t, v with
      | .store j a, some value =>
        { s.obs with contents := fun addr => do
            let f ← body m c.id.stream c.item
            let mem ← f.commit s.obs.contents j a value
            mem addr }
      | _, _ => s.obs }

def next (s : State D V) : Event D V → State D V
  | .outer e =>
    { obs := after h active s.obs e
      origins := s.origins.advance h e
      frames := if retiring m e then
        match s.origins.identify e with
        | some (.done retired _) => fun id => if id = retired then {} else s.frames id
        | _ => s.frames
      else s.frames }
  | .internal c tag value => record m s c tag value

def history (s : State D V) (t : List (Event D V)) := t.foldl (next m h active) s

-- C2–C4。C2 核对发射来源和调用条目，S5 进一步要求它位于队首。
def control (s : State D V) : Event D V → Prop
  | .outer e => retiring m e = true →
      ∃ c f, e = .done c.id.stream (m.pipe c.id.stream) 0 c.item [] ∧
        head m s c ∧ body m c.id.stream c.item = some f ∧ f.code.distinct ∧
        ∀ t ∈ f.code.tags, (s.frames c.id).seen t.index
  | .internal c t _ =>
      ∃ f, body m c.id.stream c.item = some f ∧ pending m s c ∧ f.code.distinct ∧
        t ∈ f.code.tags ∧ ¬ (s.frames c.id).seen t.index

-- S1–S4 不变。S5 只允许当前队首调用执行。S6 在本次调用内检查方向。
def sync (s : State D V) : Event D V → Prop
  | .outer e => queue_law s.obs e ∧ flag_law h active s.obs e
  | .internal c t _ => head m s c ∧
      ∀ f, body m c.id.stream c.item = some f → ordered f.code (s.frames c.id).seen t

def access (s : State D V) : Event D V → Prop
  | .outer e => retiring m e = false → access_law h s.obs e
  | .internal c (.load _ a) v => v.isSome = true ∧
      (body m c.id.stream c.item).bind (fun f => f.read s.obs.contents a) = v
  | .internal c (.store j a) v => ∃ x, v = some x ∧
      ((body m c.id.stream c.item).bind (fun f => f.commit s.obs.contents j a x)).isSome = true
  | .internal _ (.membar ..) v => v = none

theorem store_effect {s : State D V} {c j a x} {f : Function D V}
    (bound : body m c.id.stream c.item = some f)
    (ok : access m h s (.internal c (.store j a) (some x))) :
    f.commit s.obs.contents j a x = some (record m s c (.store j a) (some x)).obs.contents := by
  obtain ⟨_,eq,success⟩ := ok
  cases eq
  rw [bound] at success
  obtain ⟨mem,written⟩ := Option.isSome_iff_exists.mp success
  change f.commit _ _ _ _ = some mem at written
  simp [record,bound,written]

-- D1 与 E1 均按发射身份隔离。D1 保留全部 SSA 来源，不查看向量值。
def dep (s : State D V) : Event D V → Prop
  | .internal c (.store dst _) _ =>
      ∀ f, body m c.id.stream c.item = some f →
        ∀ src, f.code.depends src dst → (s.frames c.id).seen src
  | _ => True

-- E1 在写入点只求该次 Store。无法解析、缺少读值或没有写入载荷都不能通过。
def compute (s : State D V) : Event D V → Prop
  | .outer e => retiring m e = false → data_law h s.obs e
  | .internal c (.store j _) (some w) =>
      (body m c.id.stream c.item).bind (fun f => f.evalStore j (s.frames c.id).reads) = some w
  | .internal _ (.store ..) none => False
  | .internal .. => True

-- 可达尝试不要求 M 或 E 成功。占位的载荷不参与控制、同步或依赖判断。
def Attempt (s : State D V) (e : Event D V) :=
  control m s e ∧ sync m h active s e ∧ dep m s e

abbrev Rule (D : Domains) (V : Type) := State D V → Event D V → Prop
def throughout (test : Rule D V) (s : State D V) : List (Event D V) → Prop
  | [] => True
  | e :: t => test s e ∧ throughout test (next m h active s e) t

def step (s : State D V) (e : Event D V) :=
  control m s e ∧ sync m h active s e ∧ access m h s e ∧ dep m s e ∧ compute m h s e

abbrev Steps := throughout m h active (step m h active)
abbrev A_sync := throughout m h active (sync m h active)
abbrev A_memory := throughout m h active (access m h)
abbrev A_dep := throughout m h active (dep m)
abbrev A_compute := throughout m h active (compute m h)
def A_control (alloc : Allocator D) (program : Program D) (env : Nat → Environment D)
    (s : State D V) (t : List (Event D V)) :=
  candidate h alloc program env (project t) ∧
    throughout m h active (control m) s t

def start (memory : Memory D) : State D V := { obs := initial memory }

theorem history_origins (mem : Memory D) (t : List (Event D V)) :
    (history m h active (start mem) t).origins = Origins.replay h (project t) := by
  suffices ∀ s : State D V, (history m h active s t).origins =
      (project t).foldl (fun q e => q.advance h e) s.origins from this (start mem)
  induction t with
  | nil => exact fun _ => rfl
  | cons e t ih =>
    intro s
    cases e with
    | outer e => exact ih (next m h active s (.outer e))
    | internal c t v => exact ih (next m h active s (.internal c t v))

def trace_semantics (alloc : Allocator D) (program : Program D) (env : Nat → Environment D)
    (memory : Memory D) (t : List (Event D V)) :=
  let streams := program.map Prod.fst
  let s : State D V := start memory
  A_control m h streams alloc program env s t ∧ A_sync m h streams s t ∧
  A_memory m h streams s t ∧ A_dep m h streams s t ∧ A_compute m h streams s t

def terminated (alloc : Allocator D) (program : Program D) (env : Nat → Environment D)
    (memory : Memory D) (t : List (Event D V)) :=
  controls_finished h alloc program env (project t) ∧
  ∀ u p, (history m h (program.map Prod.fst) (start memory) t).obs.pending u p = []

def program_semantics (params : Nat → Context) (program : Program D) (env : Nat → Environment D)
    (memory : Memory D) (t : List (Event D V)) :=
  well_formed h params program ∧
  (∀ u k, u ∈ program.map Prod.fst → (env u k).map category_of = params u k) ∧
  ∃ a, trace_semantics m h a program env memory t

structure GridExecution (D : Domains) (V : Type) (size : Nat) extends CoreTrace.GridExecution D size where
  machine : Machine D V

namespace GridExecution
variable {size : Nat} (run : GridExecution D V size) (traces : Fin size → List (Event D V))
def Launch := ∀ i, trace_semantics run.machine run.hw run.alloc (run.program i) run.env run.memory (traces i)
def DoneGrid := ∀ i, terminated run.machine run.hw run.alloc (run.program i) run.env run.memory (traces i)
end GridExecution

theorem steps_iff (s : State D V) (t : List (Event D V)) :
    Steps m h active s t ↔ throughout m h active (control m) s t ∧ A_sync m h active s t ∧
      A_memory m h active s t ∧ A_dep m h active s t ∧ A_compute m h active s t := by
  induction t generalizing s with
  | nil => simp [Steps, A_sync, A_memory, A_dep, A_compute, throughout]
  | cons e t ih =>
    unfold Steps A_sync A_memory A_dep A_compute at *
    simp only [throughout, ih, step]
    grind

theorem legal_iff {a p env mem t} :
    trace_semantics m h a p env mem t ↔ candidate h a p env (project t) ∧
      Steps m h (p.map Prod.fst) (start mem) t := by
  rw [steps_iff]
  simp only [trace_semantics, A_control, and_assoc]

theorem steps_append {s : State D V} {t u : List (Event D V)} :
    Steps m h active s (t ++ u) ↔ Steps m h active s t ∧ Steps m h active (history m h active s t) u := by
  induction t generalizing s with
  | nil => exact ⟨fun x => ⟨trivial,x⟩,And.right⟩
  | cons e t ih =>
    change (_ ∧ Steps m h active _ (t ++ u)) ↔ (_ ∧ Steps m h active _ t) ∧ _
    rw [ih, and_assoc]
    rfl

theorem prefix_closed {a p env mem t u}
    (legal : trace_semantics m h a p env mem (t ++ u)) :
    trace_semantics m h a p env mem t := by
  rw [legal_iff,project_append,steps_append] at legal
  obtain ⟨⟨plans,owners⟩,first,_⟩ := legal
  refine (legal_iff ..).mpr ⟨⟨?_,fun e he => owners e (List.mem_append_left _ he)⟩,first⟩
  intro entry member
  obtain ⟨rest,eq⟩ := plans entry member
  exact ⟨issued_by entry.1 (project u) ++ rest,by rw [eq,issued_append,List.append_assoc]⟩

def deadlocked (program : Program D) (env : Nat → Environment D) (mem : Memory D)
    (t : List (Event D V)) :=
  (∃ a, trace_semantics m h a program env mem t) ∧
  ¬ (∃ a, trace_semantics m h a program env mem t ∧ terminated m h a program env mem t) ∧
  ∀ e a, ¬ trace_semantics m h a program env mem (t ++ [e])

-- 投影只保留发射与完成。任意前缀的令牌和所有 pending 队列均保持一致。
structure SameSync (o p : Observations D) : Prop where
  pending : o.pending = p.pending
  token : o.token = p.token

theorem after_sync {o p : Observations D} (eq : SameSync o p) (e : CoreTrace.Event D) :
    SameSync (after h active o e) (after h active p e) := by
  cases o; cases p
  cases eq with
  | mk queues tokens => simp only at queues tokens; subst_vars; exact ⟨rfl,rfl⟩

theorem next_sync (s : State D V) (e : Event D V) :
    SameSync (next m h active s e).obs (CoreTrace.history h active s.obs (project [e])) := by
  cases e with
  | outer e => exact ⟨rfl,rfl⟩
  | internal _ tag value => cases tag <;> cases value <;> exact ⟨rfl,rfl⟩

theorem history_sync (s : State D V) (t : List (Event D V)) :
    SameSync (history m h active s t).obs (CoreTrace.history h active s.obs (project t)) := by
  induction t generalizing s with
  | nil => exact ⟨rfl,rfl⟩
  | cons e t ih =>
    have one := next_sync m h active s e
    have eq := ih (next m h active s e)
    rw [show e :: t = [e] ++ t from rfl, project_append, history_append]
    have liftSync (u : List (CoreTrace.Event D)) {a b : Observations D} (ab : SameSync a b) :
        SameSync (CoreTrace.history h active a u) (CoreTrace.history h active b u) := by
      induction u generalizing a b with
      | nil => exact ab
      | cons x xs rec => exact rec (after_sync h active ab x)
    have both := liftSync (project t) one
    exact ⟨eq.pending.trans both.pending, eq.token.trans both.token⟩

theorem sync_projection (s : State D V) (t : List (Event D V)) (valid : A_sync m h active s t) :
    CoreTrace.A_sync h active s.obs (project t) := by
  have liftPrefix (u : List (Event D V)) (pre : List (CoreTrace.Event D)) (e : CoreTrace.Event D)
      (rest : List (CoreTrace.Event D)) (eq : project u = pre ++ e :: rest) :
      ∃ a b, u = a ++ .outer e :: b ∧ project a = pre := by
    induction u generalizing pre with
    | nil => simp [project] at eq
    | cons x xs ih =>
      cases x with
      | internal id k v =>
        obtain ⟨a,b,ha,hp⟩ := ih pre eq
        exact ⟨.internal id k v :: a,b,congrArg (_ :: ·) ha,hp⟩
      | outer y =>
        cases pre with
        | nil => exact ⟨[],xs,by rw [(List.cons.inj eq).1]; rfl,rfl⟩
        | cons z zs =>
          obtain ⟨a,b,ha,hp⟩ := ih zs (List.cons.inj eq).2
          exact ⟨.outer y :: a,b,congrArg (_ :: ·) ha,congrArg (y :: ·) hp |>.trans
            (congrArg (· :: zs) (List.cons.inj eq).1)⟩
  have both : at_prefixes h active s.obs (fun o e => queue_law o e ∧ flag_law h active o e) (project t) := by
    intro pre e rest eq
    obtain ⟨a,b,ha,rfl⟩ := liftPrefix t pre e rest eq
    subst t
    have atEvent : sync m h active (history m h active s a) (.outer e) := by
      clear eq
      induction a generalizing s with
      | nil => exact valid.1
      | cons x a ih => exact ih _ valid.2
    have same := history_sync m h active s a
    change queue_law _ e ∧ flag_law _ _ _ e at atEvent
    cases e with
    | issued _ act => cases act <;> simpa only [queue_law,flag_law,flag_ok,same.token] using atEvent
    | done _ _ _ item _ =>
      cases item <;> simpa only [queue_law,flag_law,flag_ok,same.token,same.pending] using atEvent
  exact ⟨fun a e b eq => (both a e b eq).1,fun a e b eq => (both a e b eq).2⟩

-- 直接在含内部事件的轨迹上恢复来源。内部事件不占用发射序号。
theorem history_erases (mem : Memory D) (t : List (Event D V)) :
    let s := history m h active (start mem) t
    s.origins.Erases s.obs := by
  intro s u p
  unfold s
  rw [history_origins,(history_sync m h active (start mem) t).pending]
  exact Origins.erase h active mem (project t) u p

theorem issue_id (mem : Memory D) (t : List (Event D V)) (u : Nat) (a : Action D) :
    identify (history m h active (start mem) t) (.outer (.issued u a)) =
      some (.issue ⟨u,(issued_by u (project t)).length⟩) := by
  simp [identify,history_origins,Origins.identify,Origins.count_issued]

theorem done_source (mem : Memory D) (t : List (Event D V)) {u p j i patch}
    (ok : sync m h active (history m h active (start mem) t) (.outer (.done u p j i patch))) :
    ∃ n a, identify (history m h active (start mem) t) (.outer (.done u p j i patch)) =
      some (.done ⟨u,n⟩ p) ∧ (issued_by u (project t))[n]? = some a ∧ i ∈ arrival h u a u p := by
  simp only [identify,history_origins]
  apply Origins.match_done h active mem (project t)
  have law := ok.1
  simp only [queue_law,(history_sync m h active (start mem) t).pending] at law
  exact law

theorem internal_source (mem : Memory D) (t : List (Event D V)) {c tag v}
    (ok : control m (history m h active (start mem) t) (.internal c tag v)) :
    (issued_by c.id.stream (project t))[c.id.ordinal]? =
      some (.submit (m.pipe c.id.stream) c.item) := by
  obtain ⟨f,bound,member,_⟩ := ok
  unfold pending at member
  rw [history_origins] at member
  obtain ⟨a,get,arr⟩ := Origins.source h (project t) _ _ _ _ member
  cases a with
  | submit p i =>
    simp [arrival] at arr
    rw [arr.1,arr.2]
    exact get
  | fence =>
    simp [arrival] at arr
    rw [arr.2] at bound
    contradiction
  | _ => simp [arrival] at arr

end CoreTrace.VF
