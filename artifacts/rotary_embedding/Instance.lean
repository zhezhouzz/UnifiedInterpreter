import Compiled
import AccessSafety

namespace RoPE.Instance
open CoreTrace Compiled General

open Lean Elab Term in
elab "importFamily" : term => do
  -- Lake 和编辑器检查随仓库提供的实例，Makefile 检查本次编译生成的投影。
  let src ← if rope.useBundledProjection.get (← getOptions) then
    pure (include_str "family.json")
  else do
    let some filename ← IO.getEnv "ROPE_PROJECTION" | throwError "Missing ROPE_PROJECTION"
    IO.FS.readFile filename
  let .ok json := Json.parse src | throwError "Invalid JSON"
  let .ok (program : Projection) := fromJson? json | throwError "Invalid RoPE projection"
  let [batch, tokens, heads] := program.1.1 | throwError "Expected [B,S,H]"
  unless batch > 0 && tokens > 0 && tokens % 4 == 0 && heads > 0 && heads ≤ 16 do
    throwError "Invalid RoPE shape"
  return toExpr program

def projection : Projection := importFamily
def dimensions := projection.1.1
def control := projection.1.2
def vectorOps := projection.2
def heads := dimensions[2]

set_option maxRecDepth 16000
set_option maxHeartbeats 16000000

-- 从本次 HIVM 投影读取 B、S、H，网格大小可以取任意正整数。
def compiledShape (grid : {g : Nat // 0 < g}) : Shape where
  B := dimensions[0]
  S := dimensions[1]
  H := heads
  grid := grid.val
  batch_pos := by decide +kernel
  tokens_pos := by decide +kernel
  divisible := by decide +kernel
  heads_pos := by decide +kernel
  heads_max := by decide +kernel
  grid_pos := grid.property

variable {A : Type} (arith : Arithmetic A) (grid : {g : Nat // 0 < g}) (X CS : Nat → A)

theorem lower_success {Tile : Type} : decodes (Tile := Tile) (compiledShape grid) control := by
  intro block
  checkReduction

theorem vector_success : VectorCall.succeeds arith heads vectorOps := by
  intro cs x
  checkReduction

def body : Fine.Body A := ⟨arith, heads, vectorOps, by checkReduction⟩

def run := Compiled.execution (body arith) (compiledShape grid) X CS (lower_success grid)

def vf := VectorCall.run arith heads vectorOps (vector_success arith)

theorem vf_returns (cs x : Block A) :
    VectorCall.output arith heads vectorOps cs x =
      some ((List.range (8 * heads)).map (vf arith cs x), VectorCall.writeOrder heads) ∧
    ∀ i, 8 * heads ≤ i → vf arith cs x i = x i :=
  VectorCall.run_returns _ _ _ _ _ _

-- 以下证明将实际执行和协议、旋转公式联系起来。
theorem decoded_control : control = protocol := by checkReduction

theorem checked : computes arith heads vectorOps := by
  intro cs x
  checkReduction

theorem event_code : Fine.matchesCode (body arith) := by unfold Fine.matchesCode; checkReduction

theorem event_values : Fine.matchesValues (body arith) := by
  unfold Fine.matchesValues
  checkReduction

theorem refines : Fine.Correct (body arith) (vf arith) :=
  ⟨event_code arith,event_values arith,by change 0 < heads; decide +kernel,
    values _ _ (vector_success arith) (checked arith),
    fun cs x => (vf_returns arith cs x).2⟩

theorem run_eq : run arith grid X CS = Fine.Run (body arith) (compiledShape grid) X CS :=
  Compiled.execution_eq _ _ _ _ (lower_success grid) decoded_control

theorem exists_execution :
    ∃ traces : Fine.Traces (compiledShape grid) A,
      (run arith grid X CS).Launch traces ∧ (run arith grid X CS).DoneGrid traces := by
  rw [run_eq]
  exact Fine.exists_execution (refines arith)

theorem grid_can_finish {traces : Fine.Traces (compiledShape grid) A}
    (legal : (run arith grid X CS).Launch traces) :
    ∃ rest : Fine.Traces (compiledShape grid) A,
      (run arith grid X CS).Launch (fun i => traces i ++ rest i) ∧
      (run arith grid X CS).DoneGrid (fun i => traces i ++ rest i) := by
  rw [run_eq] at legal ⊢
  exact Fine.grid_can_finish (refines arith) legal

theorem prefix_safe {traces : Fine.Traces (compiledShape grid) A}
    (legal : (run arith grid X CS).Launch traces) (block : Fin grid.val) :
    let exec := run arith grid X CS
    let state := Fine.state (shape := compiledShape grid) exec traces block
    initialized_reads state ∧ ¬ race state ∧
      ¬ VF.deadlocked exec.machine exec.hw (exec.program block) exec.env exec.memory (traces block) := by
  rw [run_eq] at legal ⊢
  exact Fine.prefix_safe (refines arith) legal block

theorem access_safe {traces : Fine.Traces (compiledShape grid) A}
    (legal : (run arith grid X CS).Launch traces) (block : Fin grid.val) :
    let exec := run arith grid X CS
    Fine.AccessSafe (body arith) (compiledShape grid)
      (VF.history exec.machine exec.hw [0] (VF.start exec.memory) (traces block)) := by
  rw [run_eq] at legal ⊢
  exact Fine.grid_access_safe (refines arith) legal block

theorem element_once {traces : Fine.Traces (compiledShape grid) A}
    (legal : (run arith grid X CS).Launch traces) (done : (run arith grid X CS).DoneGrid traces)
    (addr : Fin ((compiledShape grid).B * (compiledShape grid).S * heads * 128)) :
    let count := Fine.writeCount (body arith) (compiledShape grid) X CS traces
    ∃ owner, count owner addr = 1 ∧ ∀ other, other ≠ owner → count other addr = 0 := by
  rw [run_eq] at legal done
  obtain ⟨u,valid,term,_,count⟩ := Fine.refine_grid (refines arith) legal done
  rw [count]
  exact General.element_once (vf arith) (compiledShape grid) X CS valid term addr

theorem instruction_correct {traces : Fine.Traces (compiledShape grid) A}
    (legal : (run arith grid X CS).Launch traces)
    (done : (run arith grid X CS).DoneGrid traces) :
    InstructionSpec arith (compiledShape grid) X CS
      (Fine.out (body arith) (compiledShape grid) X CS traces) := by
  rw [run_eq] at legal done
  obtain ⟨u,valid,term,outEq,_⟩ := Fine.refine_grid (refines arith) legal done
  rw [outEq]
  exact General.instruction_correct _ _ _ _ _ (refines arith).inside valid term

open Arithmetic in
theorem rotate_correct (X CS : Nat → Rat) {traces : Fine.Traces (compiledShape grid) Rat}
    (legal : (run rational grid X CS).Launch traces)
    (done : (run rational grid X CS).DoneGrid traces) :
    Spec rational (compiledShape grid) X CS
      (Fine.out (body rational) (compiledShape grid) X CS traces) :=
  instruction_implies_spec _ _ _ (instruction_correct rational grid X CS legal done)

#print axioms checked
#print axioms event_code
#print axioms event_values
#print axioms refines
#print axioms lower_success
#print axioms vector_success
#print axioms prefix_safe
#print axioms access_safe
#print axioms element_once
#print axioms grid_can_finish
#print axioms vf_returns
#print axioms instruction_correct
#print axioms rotate_correct
#print axioms exists_execution

end RoPE.Instance
