import CoreLanguage.Axiomatic.TraceSemantics

/- 一条轨迹含流水线事件和一个 AIV 的向量访存。地址单位由视图指定。 -/
namespace CoreTrace.VF

abbrev Address := Nat × Nat
abbrev Reads (V : Type) := Nat → Option V
abbrev StoreFn (V : Type) := Reads V → Option V
abbrev Samples (V : Type) := Address → Option V

inductive Direction where
  | vst_vld | vld_vst
  deriving DecidableEq

inductive Tag where
  | load (address : Address)
  | store (address : Address)
  | membar (direction : Direction) (ordinal : Nat)
  deriving DecidableEq

-- 屏障记录它之前的访存。后续操作只检查方向指定的依赖。
structure Fence where
  direction : Direction
  before : List Tag
  ordinal : Nat

def Fence.tag (f : Fence) := Tag.membar f.direction f.ordinal

structure Code where
  accesses : List Tag
  fences : List Fence

def Code.tags (c : Code) := c.accesses ++ c.fences.map Fence.tag

def source : Direction → Tag → Bool
  | .vst_vld, .store _ | .vld_vst, .load _ => true
  | _, _ => false

def target : Direction → Tag → Bool
  | .vst_vld, .load _ | .vld_vst, .store _ => true
  | _, _ => false

def ordered (c : Code) (seen : Tag → Prop) (t : Tag) : Prop :=
  ∀ f ∈ c.fences,
    (t = f.tag → ∀ u ∈ f.before, source f.direction u = true → seen u) ∧
    (target f.direction t = true → t ∉ f.before → seen f.tag)

-- 当前接口为每个 AIV 指定一个调用入口。每次调用中每个地址各读、写至多一次。
structure Machine (D : Domains) (V : Type) where
  stream : Nat
  pipe : Nat
  item : Item D
  operation : ∃ op args reads writes, item = .operation op args reads writes
  code : Code
  read : Memory D → Address → Option V
  write : Memory D → Address → V → Option (Memory D)
  value : Samples V → Address → Option V

inductive Event (D : Domains) (V : Type) where
  | outer (event : CoreTrace.Event D)
  | internal (callId : Nat) (tag : Tag) (value : Option V)

structure State (D : Domains) (V : Type) where
  obs : Observations D
  epoch : Nat := 0
  seen : Tag → Prop := fun _ => False
  samples : Samples V := fun _ => none

variable {D : Domains} {V : Type} (m : Machine D V) (h : Hardware D) (active : List Nat)

def project (t : List (Event D V)) : List (CoreTrace.Event D) :=
  t.filterMap fun e => match e with
    | .outer x => some x
    | .internal .. => none

@[simp] theorem project_append (t u : List (Event D V)) :
    project (t ++ u) = project t ++ project u := List.filterMap_append

def retiring : CoreTrace.Event D → Bool
  | .done s p _ (.operation ..) _ => s == m.stream && p == m.pipe
  | _ => false

def head (o : Observations D) := (o.pending m.stream m.pipe)[0]? = some m.item

def record (s : State D V) (tag : Tag) (v : Option V) : State D V :=
  { s with
    seen := fun u => u = tag ∨ s.seen u
    samples := match tag with
      | .load a => fun b => if b = a then v else s.samples b
      | _ => s.samples
    obs := match tag, v with
      | .store a, some value =>
        { s.obs with contents := (m.write s.obs.contents a value).getD s.obs.contents }
      | _, _ => s.obs }

def next (s : State D V) : Event D V → State D V
  | .outer e =>
    let obs := after h active s.obs e
    if retiring m e then { obs, epoch := s.epoch + 1 } else { s with obs }
  | .internal _ tag value => record m s tag value

def history (s : State D V) (t : List (Event D V)) := t.foldl (next m h active) s

def control (s : State D V) : Event D V → Prop
  | .outer e => retiring m e = true →
      e = .done m.stream m.pipe 0 m.item [] ∧ ∀ t ∈ m.code.tags, s.seen t
  | .internal id t _ => id = s.epoch ∧ t ∈ m.code.tags ∧ ¬ s.seen t

def sync (s : State D V) : Event D V → Prop
  | .outer e => queue_law s.obs e ∧ flag_law h active s.obs e
  | .internal _ t _ => head m s.obs ∧ ordered m.code s.seen t

def access (s : State D V) : Event D V → Prop
  | .outer e => retiring m e = false → access_law h s.obs e
  | .internal _ (.load a) v => v.isSome = true ∧ m.read s.obs.contents a = v
  | .internal _ (.store a) v => ∃ x, v = some x ∧ (m.write s.obs.contents a x).isSome = true
  | .internal _ (.membar ..) v => v = none

def data (s : State D V) : Event D V → Prop
  | .outer e => retiring m e = false → data_law h s.obs e
  | .internal _ (.store a) v => m.value s.samples a = v
  | _ => True

abbrev Rule (D : Domains) (V : Type) := State D V → Event D V → Prop
def throughout (test : Rule D V) (s : State D V) : List (Event D V) → Prop
  | [] => True
  | e :: t => test s e ∧ throughout test (next m h active s e) t

def step (s : State D V) (e : Event D V) :=
  control m s e ∧ sync m h active s e ∧ access m h s e ∧ data m h s e

abbrev Steps := throughout m h active (step m h active)
abbrev A_sync := throughout m h active (sync m h active)
abbrev A_memory := throughout m h active (access m h)
abbrev A_data := throughout m h active (data m h)
def A_control (alloc : Allocator D) (program : Program D) (env : Nat → Environment D)
    (s : State D V) (t : List (Event D V)) :=
  candidate h alloc program env (project t) ∧ m.code.tags.Nodup ∧
    throughout m h active (control m) s t

def start (memory : Memory D) : State D V := { obs := initial memory }

def trace_semantics (alloc : Allocator D) (program : Program D) (env : Nat → Environment D)
    (memory : Memory D) (t : List (Event D V)) :=
  let streams := program.map Prod.fst
  let s : State D V := start memory
  A_control m h streams alloc program env s t ∧ A_sync m h streams s t ∧
  A_memory m h streams s t ∧ A_data m h streams s t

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
      A_memory m h active s t ∧ A_data m h active s t := by
  induction t generalizing s with
  | nil => simp [Steps, A_sync, A_memory, A_data, throughout]
  | cons e t ih =>
    unfold Steps A_sync A_memory A_data at *
    simp only [throughout, ih, step]
    grind

theorem legal_iff {a p env mem t} :
    trace_semantics m h a p env mem t ↔ candidate h a p env (project t) ∧ m.code.tags.Nodup ∧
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
  obtain ⟨⟨plans,owners⟩,unique,first,_⟩ := legal
  refine (legal_iff ..).mpr ⟨⟨?_,fun e he => owners e (List.mem_append_left _ he)⟩,unique,first⟩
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
  | outer e => simp only [next]; split <;> exact ⟨rfl,rfl⟩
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

end CoreTrace.VF
