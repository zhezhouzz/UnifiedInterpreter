import Compiled
import AccessSafety

namespace RoPE
open CoreTrace
open General (Block)
open Arithmetic

abbrev Instructions := List (String × List String)
abbrev Projection := (List Nat × Instructions × Instructions × Instructions) × List AVE.Instruction

open Lean Elab Term in
elab "importRope" : term => do
  let src := include_str "program.json"
  let .ok json := Json.parse src | throwError "Invalid JSON"
  let .ok (p : Projection) := fromJson? json | throwError "Invalid RoPE projection"
  return toExpr p

def program : Projection := importRope

-- 单个 tile 的回归使用独立的 program.json，每个向量保存 64 个实际数值。
abbrev Blocks := List (Lanes Rat)
abbrev singleTileDomains := Fine.Domain Rat
abbrev D := singleTileDomains

def input (x : Block Rat) := (List.range 8).map x

theorem address_bounds (r : Fin 4) (half : Fin 2) (j : Fin 64) :
    let k := (2*r.val + half.val)*64 + j.val
    k = 128*r.val + 64*half.val + j.val ∧ k < 512 ∧
    4*k + 4 ≤ 2048 ∧ 2048 + 4*k + 4 ≤ 4096 := by
  dsimp
  omega

def shape : Shape := ⟨1,4,1,1,by decide,by decide,by decide,by decide,by decide,by decide⟩
def block : Fin shape.grid := ⟨0,by decide⟩

def body : Fine.Body Rat := ⟨rational,1,program.2,by checkReduction⟩
def machine := Fine.machine body
def hw := Fine.runtime Rat 1
def env := @Pipeline.env (Block Rat)
def params := Pipeline.params
def alloc := @Pipeline.alloc (Block Rat)

-- 固定的循环边界仍取自 program.json。搬运指令使用循环变量作为 tile 编号。
def lower : Option (Command D) := do
  let (bounds, before, inside, afterLoop) := program.1
  let [lo, hi, stride] := bounds | none
  let iteration ← inside.foldrM Compiled.decode .end
  let tail ← afterLoop.foldrM Compiled.decode (.ret [])
  before.foldrM Compiled.decode (.forLoop 0 (Pipeline.lit lo) (Pipeline.lit hi)
    (Pipeline.lit stride) iteration tail)

theorem launch : lower.isSome = true := by decide +kernel
def cmd := lower.get launch
def kernel : Program D := [(0, cmd)]
theorem decoded : cmd = Pipeline.cmd shape block := by checkReduction
theorem valid : ValidHardware hw := Pipeline.validHardware _

theorem typed_kernel : well_formed hw params kernel := by
  refine ⟨valid,by simp [kernel],by simp [kernel,hw,Fine.runtime,Pipeline.hardware],?_⟩
  simp [kernel,decoded,Pipeline.cmd,Pipeline.body,loopBody,Command.sequence,Pipeline.sync,
    Pipeline.exitLoop,typed,typeof,category_of,endpoints_ok,Pipeline.lit,params,Pipeline.params,
    hw,Fine.runtime,Pipeline.hardware,traverse,update]

def acts := (control_plan hw alloc 0 cmd (env 0)).1

theorem plan (allocator : Allocator D) :
    control_plan hw allocator 0 cmd (env 0) = (acts, true) := by
  unfold acts
  rw [decoded]
  rfl

theorem count : acts.length = 15 := by decide +kernel
theorem issue_ordinals :
    acts[3]? = some (.submit Pipe.mte2 (Pipeline.loadX 0)) ∧
    acts[4]? = some (.submit Pipe.mte2 (Pipeline.loadCS 0)) ∧
    acts[7]? = some (.submit Pipe.vec Pipeline.vec) ∧
    acts[14]? = some (.fence .all) := ⟨rfl,rfl,rfl,rfl⟩

theorem quiet : acts.all (SingleStream.simple hw 0) = true := by decide +kernel

-- 独立的顺序计算用于核对指令公式、写入次序和视图范围。
def vector := VectorCall.execute rational 1 program.2
def observe (final : AVE.State (Lanes Rat)) :=
  (final.buffers.lookup 1, final.writes.reverse)

theorem vector_success {A : Type} (arith : Arithmetic A) :
    VectorCall.succeeds arith 1 program.2 := by
  intro cs x
  checkReduction

def vf := VectorCall.run rational 1 program.2 (vector_success rational)

variable (x cs : Block Rat)

def image := Pipeline.memory (fun _ => x) (fun _ => cs) [] .uninit .uninit
def result := (List.range 8).map (General.vectorResult rational 1 cs x)

set_option maxHeartbeats 4000000 in
theorem vector_code : (vector (input cs) (input x)).map observe =
    some (some (result x cs),(List.range 8).map (1,·)) := by checkReduction

theorem vector_unique {final} (actual : vector (input cs) (input x) = some final) :
    observe final = (some (result x cs),(List.range 8).map (1,·)) := by
  simpa only [actual,Option.map_some,Option.some.injEq] using vector_code x cs

theorem event_code : Fine.matchesCode body := by unfold Fine.matchesCode; checkReduction

theorem event_values : Fine.matchesValues body := by unfold Fine.matchesValues; checkReduction

theorem refines : Fine.Correct body vf := by
  have computation : Compiled.computes rational 1 program.2 := by intro c y; checkReduction
  exact ⟨event_code,event_values,by decide +kernel,Compiled.values _ _ (vector_success rational) computation,
    fun c y => (VectorCall.run_returns _ _ _ (vector_success rational) c y).2⟩

def summary : Pipeline.Inputs (Block Rat) := ⟨fun _ => x,fun _ => cs,vf,1⟩

def output (o : Observations D) : Option Blocks :=
  ((General.logOf o).lookup 0).map input

def edges := [(Pipe.mte3, Pipe.mte2), (Pipe.mte2, Pipe.vec), (Pipe.vec, Pipe.mte3)]
abbrev lastObs (t : Fine.Trace Rat) := (VF.history machine hw [0] (VF.start (image x cs)) t).obs

variable {allocator : Allocator D} {trace : Fine.Trace Rat}

abbrev Legal (a : Allocator D) := VF.trace_semantics machine hw a kernel env (image x cs)
abbrev Finished (a : Allocator D) := VF.terminated machine hw a kernel env (image x cs)

theorem verified (legal : Legal x cs allocator trace) :
    Fine.Verified body (summary x cs) shape block allocator trace :=
  Fine.verified refines legal

theorem memory_safe (legal : Legal x cs allocator trace) :
    initialized_reads (lastObs x cs trace) := (verified x cs legal).safe.1

theorem access_safe (legal : Legal x cs allocator trace) :
    Fine.AccessSafe body shape (VF.history machine hw [0] (VF.start (image x cs)) trace) :=
  Fine.access_safe (d := summary x cs) (block := block) (a := allocator) (t := trace) refines legal rfl

theorem race_free (legal : Legal x cs allocator trace) :
    ¬ race (lastObs x cs trace) := (verified x cs legal).safe.2

theorem progress (legal : Legal x cs allocator trace) :
    Finished x cs allocator trace ∨ ∃ e, Legal x cs allocator (trace ++ [e]) :=
  Fine.progress (d := summary x cs) (shape := shape) (block := block) (allocator := allocator)
    (t := trace) refines legal

theorem no_deadlock (t : Fine.Trace Rat) :
    ¬ VF.deadlocked machine hw kernel env (image x cs) t :=
  Fine.no_deadlock (d := summary x cs) (shape := shape) (block := block) (t := t) refines

theorem can_finish (legal : Legal x cs allocator trace) :
    ∃ rest, Legal x cs allocator (trace ++ rest) ∧ Finished x cs allocator (trace ++ rest) :=
  (verified x cs legal).extend

theorem complete_execution :
    ∃ t, VF.program_semantics machine hw params kernel env (image x cs) t ∧
      Legal x cs alloc t ∧ Finished x cs alloc t := by
  have start : Legal x cs alloc [] :=
    (VF.legal_iff ..).mpr ⟨⟨fun _ _ => ⟨_,rfl⟩,by simp [VF.project]⟩,trivial⟩
  obtain ⟨u,legal,term⟩ := can_finish x cs start
  exact ⟨u,⟨typed_kernel,fun _ _ _ => rfl,alloc,legal⟩,legal,term⟩

theorem terminal (legal : Legal x cs allocator trace) (term : Finished x cs allocator trace) :
    output (lastObs x cs trace) = some (result x cs) ∧
    ∀ edge ∈ edges, (lastObs x cs trace).token ⟨false, 0, edge.1, .data edge.2, 0⟩ = false := by
  obtain ⟨u,h,finish,eq⟩ := (verified x cs legal).refineTrace term
  change lastObs x cs trace = _ at eq
  rw [eq]
  constructor
  · have log := Pipeline.writes shape (summary x cs) block h finish
    unfold output General.logOf
    rw [log]
    change some (input (vf cs x)) = some (result x cs)
    apply congrArg some
    unfold input result
    exact List.map_congr_left (fun i hi => refines.inside cs x i (List.mem_range.mp hi))
  · have clear := (Pipeline.verified shape (summary x cs) block h).result finish
    simp only [Pipeline.post,Bool.and_eq_true,Bool.not_eq_true'] at clear
    simp only [edges,List.forall_mem_cons,List.not_mem_nil,false_implies,implies_true,and_true]
    exact ⟨clear.1.1.1, clear.1.1.2, clear.1.2⟩

-- 两次搬入可以按任意次序完成。position 使用该事件之前的队列下标。
def loadPrefix (csFirst : Bool) : Fine.Trace Rat :=
  let put := Pipeline.put (Tile := Block Rat) Pipe.mte2
  let take := Pipeline.take (Tile := Block Rat) Pipe.mte3
  let loadX := Pipeline.loadX (Tile := Block Rat) 0
  let loadCS := Pipeline.loadCS (Tile := Block Rat) 0
  let finishX := Event.done 0 Pipe.mte2 0 loadX [(Addr.ubX, Pipeline.buffer x)]
  let finishCS := fun pos => Event.done 0 Pipe.mte2 pos loadCS [(Addr.ubCS, Pipeline.buffer cs)]
  (([.issued 0 (.submit Pipe.mte3 put),
    .done 0 Pipe.mte3 0 put [],
    .issued 0 .control,
    .issued 0 (.submit Pipe.mte2 take),
    .done 0 Pipe.mte2 0 take [],
    .issued 0 (.submit Pipe.mte2 loadX),
    .issued 0 (.submit Pipe.mte2 loadCS)] : List (Event D)) ++
    (if csFirst then [finishCS 1, finishX] else [finishX, finishCS 0])).map VF.Event.outer

def dmaEngine : Calculator hw where
  access _ addr := decide (addr < 5)
  compute _ _ := Pipeline.dma 1
  access_iff _ _ := decide_eq_true_iff
  compute_iff _ _ _ _ _ _ := Iff.rfl

private theorem memory_law_eq (o : Observations D) (e : Event D) :
    memory_law hw o e ↔ access_law hw o e ∧ data_law hw o e := Iff.rfl

theorem load_legal (reverse : Bool) : Legal x cs alloc (loadPrefix x cs reverse) := by
  refine (VF.legal_iff ..).mpr ⟨⟨?_,?_⟩,?_⟩
  · intro sc mem
    obtain rfl := List.mem_singleton.mp mem
    exact ⟨acts.drop 5,by cases reverse <;> rfl⟩
  · cases reverse <;> simp [loadPrefix,kernel,owner,VF.project]
  · cases reverse <;> simp only [loadPrefix,Bool.false_eq_true,if_false,if_true,
      List.cons_append,List.nil_append,List.map_cons,List.map_nil,VF.Steps,VF.throughout,VF.step,
      VF.control,VF.sync,VF.access,VF.dep,VF.compute,VF.retiring,VF.body,Pipeline.loadX,Pipeline.loadCS,
      Pipeline.put,Pipeline.take,Pipe.mte2,Pipe.mte3,Pipe.vec,machine,Fine.machine,
      Bool.false_and, Nat.reduceBEq, Bool.false_eq_true,false_implies,
      true_implies, true_and,← memory_law_eq,← Completion.effect_iff dmaEngine]
    all_goals repeat' first
      | apply And.intro
      | exact True.intro
      | rfl

theorem witnesses (reverse : Bool) :
    ∃ u, let t := loadPrefix x cs reverse ++ u
         VF.program_semantics machine hw params kernel env (image x cs) t ∧
         Finished x cs alloc t ∧ output (lastObs x cs t) = some (result x cs) := by
  obtain ⟨u,legal,term⟩ := can_finish x cs (load_legal x cs reverse)
  exact ⟨u,⟨typed_kernel,fun _ _ _ => rfl,alloc,legal⟩,term,(terminal x cs legal term).1⟩

section Values
variable {A : Type} (arith : Arithmetic A)

abbrev Tile (A : Type) := Nat → Fin 64 → A

def interpret (out : Option Blocks) (block : Nat) (lane : Fin 64) : Option Rat :=
  (out.bind (fun v => v[block]?)).map (· lane)

def Spec (x cs : Tile A) (out : Tile (Option A)) : Prop :=
  ∀ (row : Fin 4) (lane : Fin 64),
    let index := 2 * row.val
    let low := x index lane
    let high := x (index + 1) lane
    let cosine := cs index lane
    let sine := cs (index + 1) lane
    out index lane = some (arith.sub (arith.mul low cosine) (arith.mul high sine)) ∧
    out (index + 1) lane = some (arith.add (arith.mul high cosine) (arith.mul low sine))

theorem result_spec :
    Spec rational x cs (interpret (some (result x cs))) := by
  intro row lane
  have low : 2 * row.val < 8 := by omega
  have high : 2 * row.val + 1 < 8 := by omega
  simp [interpret,result,low,high,General.vectorResult,
    show (2 * row.val + 1) / 2 = row.val by omega,
    show (2 * row.val + 1) % 2 = 1 by omega, rational,General.low_eq_sub]

theorem vector_correct {final} (actual : vector (input cs) (input x) = some final) :
    Spec rational x cs (interpret (observe final).1) := by
  rw [vector_unique x cs actual]
  exact result_spec x cs

theorem rotate_correct (legal : Legal x cs allocator trace)
    (term : Finished x cs allocator trace) :
    Spec rational x cs (interpret (output (lastObs x cs trace))) := by
  rw [(terminal x cs legal term).1]
  exact result_spec x cs

end Values

#print axioms typed_kernel
#print axioms address_bounds
#print axioms vector_success
#print axioms vector_code
#print axioms vector_correct
#print axioms event_code
#print axioms event_values
#print axioms witnesses
#print axioms memory_safe
#print axioms access_safe
#print axioms race_free
#print axioms no_deadlock
#print axioms can_finish
#print axioms complete_execution
#print axioms rotate_correct

end RoPE
