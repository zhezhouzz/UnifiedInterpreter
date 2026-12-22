import Lean
import CoreLanguage.Axiomatic.SingleStream
import CoreLanguage.Axiomatic.AVE

namespace RoPE
open CoreTrace

abbrev Instructions := List (String × List String)
abbrev Projection := (List Nat × Instructions × Instructions × Instructions) × List AVE.Instruction

open Lean Elab Term in
elab "importRope" : term => do
  let src := include_str "program.json"
  let .ok json := Json.parse src | throwError "Invalid JSON"
  let .ok (p : Projection) := fromJson? json | throwError "Invalid RoPE projection"
  return toExpr p

def program : Projection := importRope

-- 每个符号表达式表示半行中任意一个通道的值。
inductive Formula where
  | x (block : Nat)
  | cs (block : Nat)
  | neg (a : Formula)
  | mul (a b : Formula)
  | add (a b : Formula)
  deriving DecidableEq

instance : Neg Formula := ⟨.neg⟩
instance : Add Formula := ⟨.add⟩
instance : Mul Formula := ⟨.mul⟩

abbrev Blocks := List Formula
abbrev D : Domains := ⟨Blocks,Nat⟩

def layout : AVE.Layout := ⟨64,[(0,[4,128]),(1,[4,1,128])]⟩
def input := (List.range 8).map Formula.x
def table := (List.range 8).map Formula.cs
def entry (cs x : Blocks) : AVE.State Formula := { buffers := [(0,cs),(1,x)] }

theorem address_bounds (r : Fin 4) (half : Fin 2) (j : Fin 64) :
    let k := (2*r.val + half.val)*64 + j.val
    k = 128*r.val + 64*half.val + j.val ∧ k < 512 ∧
    4*k + 4 ≤ 2048 ∧ 2048 + 4*k + 4 ≤ 4096 := by
  dsimp
  omega

def low (i : Nat) : Formula :=
  .add (.mul (.x (i+1)) (.neg (.cs (i+1)))) (.mul (.x i) (.cs i))
def high (i : Nat) : Formula :=
  .add (.mul (.x (i+1)) (.cs i)) (.mul (.x i) (.cs (i+1)))
def result := [low 0,high 0,low 2,high 2,low 4,high 4,low 6,high 6]

def vector (cs x : Blocks) :=
  program.2.foldlM (AVE.step layout) (entry cs x)

def observe (m : AVE.State Formula) := (m.buffers.lookup 1, m.writes.reverse)

set_option maxHeartbeats 4000000 in
theorem vector_code : (vector table input).map observe =
    some (some result,(List.range 8).map (1,·)) := by decide +kernel

theorem vector_trace : ∃ final, AVE.call layout program.2 (entry table input) final ∧
    observe final = (some result,(List.range 8).map (1,·)) := by
  obtain ⟨final,run,out⟩ := Option.map_eq_some_iff.mp vector_code
  exact ⟨final,(AVE.call_iff _ _ _ _).mpr run,out⟩

theorem vector_unique {final} (legal : AVE.call layout program.2 (entry table input) final) :
    observe final = (some result,(List.range 8).map (1,·)) := by
  have eq : vector table input = some final := (AVE.call_iff _ _ _ _).mp legal
  simpa only [eq,Option.map_some,Option.some.injEq] using vector_code

def data (v : Blocks) : Cell D := .stored (.float v)

def image : Memory D
  | 0 => some (data input)
  | 1 => some (data table)
  | 2 | 3 | 4 => some .uninit
  | _ => none

def regions : Nat → Option (List Nat × List Nat)
  | 0 => some ([0],[3])
  | 1 => some ([1],[4])
  | 2 => some ([4,3],[3])
  | 3 => some ([3],[2])
  | _ => none

-- 由 memory_law 在完成位置提供输入快照。调用返回时把 UB 的第二个实参写回。
inductive Request where
  | copy (dst : Nat) (v : Blocks)
  | invoke (cs x : Blocks)

def request : Nat → Patch D → Option Request
  | 0, [(0,.stored (.float a))] => some (.copy 3 a)
  | 1, [(1,.stored (.float a))] => some (.copy 4 a)
  | 2, [(4,.stored (.float a)),(3,.stored (.float b))] => some (.invoke a b)
  | 3, [(3,.stored (.float a))] => some (.copy 2 a)
  | _, _ => none

def writeback (m : AVE.State Formula) : Option (Patch D) :=
  (m.buffers.lookup 1).map (fun v => [(3,data v)])

def transfer (delta : Patch D) : Request → Prop
  | .copy dst v => [(dst,data v)] = delta
  | .invoke cs x => ∃ final, AVE.call layout program.2 (entry cs x) final ∧
    writeback final = some delta

def compute : Request → Option (Patch D)
  | .copy dst v => some [(dst,data v)]
  | .invoke cs x => (vector cs x).bind writeback

theorem transfer_iff (req : Request) (delta : Patch D) :
    compute req = some delta ↔ transfer delta req := by
  cases req <;> simp [compute,transfer,Option.bind_eq_some_iff,AVE.call_iff,vector]

def pipes := [2,0,3]
def edges := [(3,2),(2,0),(0,3)]

def hw : Hardware D where
  available_stream s := s = 0
  data_pipes _ := pipes
  local_edge _ p q := (p,q) ∈ edges
  block_edge _ _ _ _ := false
  has_space _ _ := False
  barrier_allowed _ b := b = .all
  accessible _ a := a < 5
  scalar_signature _ := none
  issue_signature _ p f := if [(2,0),(2,1),(0,2),(3,3)].contains (p,f) then some [] else none
  scalar_eval _ _ _ := none
  allocation _ _ _ _ _ := False
  footprint _ _ f _ := regions f
  evaluate _ _ f _ inputs delta := ∃ req, request f inputs = some req ∧ transfer delta req

def engine : Calculator hw where
  access _ a := decide (a < 5)
  compute _ _ f _ inputs := (request f inputs).bind compute
  access_iff _ _ := decide_eq_true_iff
  compute_iff _ _ _ _ _ _ := by simp only [Option.bind_eq_some_iff,transfer_iff,hw]

def pipe : String → Option Nat
  | "MTE2" => some 2
  | "V" => some 0
  | "MTE3" => some 3
  | _ => none

def signal (mode : Signal) (src dst : String) (n : Command D) : Option (Command D) := do
  return .sync mode (← pipe src) (.data (← pipe dst)) (.literal (.event 0)) n

def decode (instr : String × List String) (n : Command D) : Option (Command D) :=
  match instr with
  | ("hivm.hir.load",["X","x"]) => some (.issue 2 0 [] n)
  | ("hivm.hir.load",["CS","cs"]) => some (.issue 2 1 [] n)
  | ("func.call",["cs","x"]) => some (.issue 0 2 [] n)
  | ("hivm.hir.store",["x","OUT"]) => some (.issue 3 3 [] n)
  | ("hivm.hir.set_flag",[src,dst]) => signal .localSet src dst n
  | ("hivm.hir.wait_flag",[src,dst]) => signal .localWait src dst n
  | ("hivm.hir.pipe_barrier",[]) => some (.barrier .all n)
  | _ => none

def lit (i : Nat) : Operand D := .literal (.int i)

def lower : Option (Command D) := do
  let (bounds,before,inside,afterLoop) := program.1
  let [lo,hi,k] := bounds | none
  let body ← inside.foldrM decode .end
  let tail ← afterLoop.foldrM decode (.ret [])
  before.foldrM decode (.forLoop 0 (lit lo) (lit hi) (lit k) body tail)

theorem launch : lower.isSome = true := by decide +kernel
def cmd := lower.get launch
def kernel : Program D := [(0,cmd)]
def env : Nat → Environment D := fun _ _ => none
def params : Nat → Context := fun _ _ => none
def alloc : Allocator D := fun _ _ => none

theorem valid : ValidHardware hw := by
  constructor
  · intro s
    change pipes.Nodup
    decide
  · simp [hw,pipes,edges]
    grind
  · simp [hw]
  · simp [hw]
  · simp [hw]
  · simp [hw]
  · intro s p f vs r w e
    change regions f = some (r,w) at e
    match f with
    | 0 | 1 | 2 | 3 => simp [regions] at e; obtain ⟨rfl,rfl⟩ := e; simp [hw]
    | _+4 => contradiction

def sync (mode : Signal) (p q : Nat) := @Command.sync D mode p (.data q) (.literal (.event 0))

-- 用具体的控制树检查导入结果，包括循环边界和退出后的等待。
theorem decoded : cmd =
    sync .localSet 3 2 (.forLoop 0 (lit 0) (lit 1) (lit 1)
      (sync .localWait 3 2 (.issue 2 0 [] (.issue 2 1 [] (sync .localSet 2 0
        (sync .localWait 2 0 (.issue 0 2 [] (sync .localSet 0 3 (sync .localWait 0 3
          (.issue 3 3 [] (sync .localSet 3 2 .end))))))))))
      (sync .localWait 3 2 (.barrier .all (.ret [])))) := by rfl

theorem typed_kernel : well_formed hw params kernel := by
  refine ⟨valid,by simp [kernel],by simp [kernel,hw],?_⟩
  simp [kernel,decoded,sync,typed,typeof,category_of,endpoints_ok,lit,params,hw,
    pipes,edges,traverse]

def acts := (control_plan hw alloc 0 cmd (env 0)).1

theorem plan (a : Allocator D) : control_plan hw a 0 cmd (env 0) = (acts,true) := by
  unfold acts
  rw [decoded]
  rfl

theorem count : acts.length = 15 := by decide +kernel
theorem quiet : acts.all (SingleStream.simple hw 0) = true := by decide +kernel

def output (o : Observations D) : Option Blocks :=
  match o.contents 2 with
  | some (.stored (.float v)) => some v
  | _ => none

def post (o : Observations D) : Bool :=
  decide (output o = some result) &&
    edges.all fun (p,q) => !o.token ⟨false,0,p,.data q,0⟩

set_option maxHeartbeats 16000000 in
theorem certificate :
    Completion.check engine [0] post 15 (SingleStream.fill hw 0 (initial image) acts) = true := by
  decide +kernel

abbrev lastObs (t : List (Event D)) := history hw [0] (initial image) t

variable {a : Allocator D} {t : List (Event D)}

theorem verified (legal : trace_semantics hw a kernel env image t) :
    SingleStream.Verified hw a kernel env image t post :=
  SingleStream.verify engine 15 (plan a) quiet certificate legal

theorem memory_safe (legal : trace_semantics hw a kernel env image t) :
    initialized_reads (lastObs t) := (verified legal).initialized

theorem race_free (legal : trace_semantics hw a kernel env image t) :
    ¬ race (lastObs t) := (verified legal).exclusive

theorem progress (legal : trace_semantics hw a kernel env image t) :
    terminated hw a kernel env image t ∨
    ∃ e, trace_semantics hw a kernel env image (t ++ [e]) := (verified legal).progress

theorem no_deadlock (t : List (Event D)) : ¬ deadlocked hw kernel env image t := by
  rintro ⟨⟨a,legal⟩,noEnd,noStep⟩
  rcases progress legal with fin | ⟨e,step⟩
  · exact noEnd ⟨a,legal,fin⟩
  · exact noStep e a step

theorem can_finish (legal : trace_semantics hw a kernel env image t) :
    ∃ u, trace_semantics hw a kernel env image (t ++ u) ∧
      terminated hw a kernel env image (t ++ u) := (verified legal).extend

theorem complete_execution :
    ∃ t, program_semantics hw params kernel env image t ∧
      trace_semantics hw alloc kernel env image t ∧ terminated hw alloc kernel env image t := by
  have start : trace_semantics hw alloc kernel env image [] := by
    refine ⟨⟨?_,by simp⟩,checked_laws (t := []) True.intro⟩
    exact fun sc _ => ⟨_,rfl⟩
  obtain ⟨u,legal,term⟩ := can_finish start
  exact ⟨u,⟨typed_kernel,fun _ _ _ => rfl,alloc,legal⟩,legal,term⟩

theorem terminal (legal : trace_semantics hw a kernel env image t)
    (term : terminated hw a kernel env image t) :
    output (lastObs t) = some result ∧
    ∀ edge ∈ edges, (lastObs t).token ⟨false,0,edge.1,.data edge.2,0⟩ = false := by
  have ok : post (lastObs t) = true := (verified legal).result term
  simpa only [post,Bool.and_eq_true,decide_eq_true_eq,List.all_eq_true,Bool.not_eq_true'] using ok

-- 两次搬入可以按任意次序完成。position 使用该事件之前的队列下标。
def loadPrefix (reverse : Bool) : List (Event D) :=
  let put := Item.setItem false (.data 2) 0
  let take := Item.waitItem false 3 0
  let lx := Item.operation 0 [] [0] [3]
  let lc := Item.operation 1 [] [1] [4]
  [.issued 0 (.submit 3 put), .done 0 3 0 put [], .issued 0 .control,
   .issued 0 (.submit 2 take), .done 0 2 0 take [],
   .issued 0 (.submit 2 lx), .issued 0 (.submit 2 lc)] ++
  (if reverse then [.done 0 2 1 lc [(4,data table)],.done 0 2 0 lx [(3,data input)]]
   else [.done 0 2 0 lx [(3,data input)],.done 0 2 0 lc [(4,data table)]])

theorem load_legal (reverse : Bool) :
    trace_semantics hw alloc kernel env image (loadPrefix reverse) := by
  refine ⟨⟨?_,?_⟩,checked_laws ?_⟩
  · intro sc mem
    obtain rfl := List.mem_singleton.mp mem
    exact ⟨acts.drop 5,by cases reverse <;> rfl⟩
  · cases reverse <;> simp [loadPrefix,kernel,owner]
  · cases reverse <;> simp only [loadPrefix,Bool.false_eq_true,if_false,if_true,
      List.cons_append,List.nil_append,checked,allowed,← Completion.effect_iff engine]
    all_goals repeat' first
      | apply And.intro
      | exact True.intro
      | rfl

theorem witnesses (reverse : Bool) :
    ∃ u, let t := loadPrefix reverse ++ u
         program_semantics hw params kernel env image t ∧
         terminated hw alloc kernel env image t ∧ output (lastObs t) = some result := by
  obtain ⟨u,legal,term⟩ := can_finish (load_legal reverse)
  exact ⟨u,⟨typed_kernel,fun _ _ _ => rfl,alloc,legal⟩,term,(terminal legal term).1⟩

section Arithmetic
variable {A : Type} [Mul A] [Add A] [Neg A] [Sub A]

abbrev Tile (A : Type) := Nat → Fin 64 → A

def eval (x cs : Tile A) (j : Fin 64) : Formula → A
  | .x i => x i j
  | .cs i => cs i j
  | .neg u => -(eval x cs j u)
  | .mul u v => eval x cs j u * eval x cs j v
  | .add u v => eval x cs j u + eval x cs j v

def interpret (x cs : Tile A) (out : Option Blocks) (block : Nat) (lane : Fin 64) : Option A :=
  (out.bind (fun v => v[block]?)).map (eval x cs lane)

def Spec (x cs : Tile A) (out : Tile (Option A)) : Prop :=
  ∀ (row : Fin 4) (lane : Fin 64),
    let i := 2 * row.val
    let a := x i lane
    let b := x (i+1) lane
    let c := cs i lane
    let s := cs (i+1) lane
    out i lane = some (a*c - b*s) ∧ out (i+1) lane = some (b*c + a*s)

theorem result_spec (x cs : Tile A)
    (negMul : ∀ u v : A, u * (-v) = -(u*v))
    (comm : ∀ u v : A, u+v = v+u)
    (minus : ∀ u v : A, u-v = u + (-v)) :
    Spec x cs (interpret x cs (some result)) := by
  intro row lane
  have get : ∀ r : Fin 4, result[2*r.val]? = some (low (2*r.val)) ∧
      result[2*r.val+1]? = some (high (2*r.val)) := by decide
  simp only [interpret,Option.bind_some,(get row).1,(get row).2,Option.map_some]
  simp [low,high,eval,negMul,minus]
  rw [comm (-_)]

theorem vector_correct (x cs : Tile A)
    (negMul : ∀ u v : A, u * (-v) = -(u*v))
    (comm : ∀ u v : A, u+v = v+u)
    (minus : ∀ u v : A, u-v = u + (-v))
    {final} (legal : AVE.call layout program.2 (entry table input) final) :
    Spec x cs (interpret x cs (observe final).1) := by
  rw [vector_unique legal]
  exact result_spec x cs negMul comm minus

theorem rotate_correct (x cs : Tile A)
    (negMul : ∀ u v : A, u * (-v) = -(u*v))
    (comm : ∀ u v : A, u+v = v+u)
    (minus : ∀ u v : A, u-v = u + (-v))
    (legal : trace_semantics hw a kernel env image t)
    (term : terminated hw a kernel env image t) :
    Spec x cs (interpret x cs (output (lastObs t))) := by
  rw [(terminal legal term).1]
  exact result_spec x cs negMul comm minus

end Arithmetic

#print axioms typed_kernel
#print axioms address_bounds
#print axioms vector_trace
#print axioms vector_correct
#print axioms witnesses
#print axioms memory_safe
#print axioms race_free
#print axioms no_deadlock
#print axioms can_finish
#print axioms complete_execution
#print axioms rotate_correct

end RoPE
