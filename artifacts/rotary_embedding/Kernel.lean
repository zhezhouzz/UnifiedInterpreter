import Grid
import Pipeline

namespace RoPE
open CoreTrace SingleStream

-- 通用程序传递 tile 编号，单个 tile 的程序通过固定地址读取数据。
def loopBody {domains : Domains} (tileArgs : List (Operand domains)) : Command domains :=
  let signal := fun mode source target =>
    @Command.sync domains mode source (.data target) (.literal (.event 0))
  Command.sequence [
    signal .localWait Pipe.mte3 Pipe.mte2,
    Command.issue Pipe.mte2 Op.loadX tileArgs,
    Command.issue Pipe.mte2 Op.loadCS tileArgs,
    signal .localSet Pipe.mte2 Pipe.vec,
    signal .localWait Pipe.mte2 Pipe.vec,
    Command.issue Pipe.vec Op.rotate [],
    signal .localSet Pipe.vec Pipe.mte3,
    signal .localWait Pipe.vec Pipe.mte3,
    Command.issue Pipe.mte3 Op.store tileArgs,
    signal .localSet Pipe.mte3 Pipe.mte2
  ] .end

namespace Pipeline
variable {Tile : Type} (shape : Shape) (inputs : Inputs Tile)

def sync (mode : Signal) (source target : Nat) :=
  @Command.sync (rotaryDomains Tile) mode source (.data target) (.literal (.event 0))

def body : Command (rotaryDomains Tile) := loopBody [.var 0]

def exitLoop : Command (rotaryDomains Tile) :=
  Command.sequence [sync .localWait Pipe.mte3 Pipe.mte2, Command.barrier .all] (.ret [])

def lit (value : Nat) : Operand (rotaryDomains Tile) := .literal (.int value)

def cmd (blockId : Fin shape.grid) : Command (rotaryDomains Tile) :=
  let loop := Command.forLoop 0 (lit blockId) (lit shape.tiles) (lit shape.grid) body exitLoop
  sync .localSet Pipe.mte3 Pipe.mte2 loop

def kernel (blockId : Fin shape.grid) : Program (rotaryDomains Tile) := [(0, cmd shape blockId)]
def env : Nat → Environment (rotaryDomains Tile) := fun _ _ => none
def params : Nat → Context := fun _ _ => none
def alloc : Allocator (rotaryDomains Tile) := fun _ _ => none
def lastObs (trace : List (Event (rotaryDomains Tile))) :=
  history (hw inputs) [0] (initial (image inputs)) trace

theorem validHardware (compute : Nat → List (Value (D Tile)) → Patch (D Tile) → Option (Patch (D Tile))) :
    ValidHardware (hardware compute) := by
  constructor
  · intro stream
    change [Pipe.mte2, Pipe.vec, Pipe.mte3].Nodup
    decide
  · simp [hardware]
    grind
  · simp [hardware]
  · simp [hardware]
  · simp [hardware]
  · simp [hardware]
  · intro stream pipe opcode args reads writes found
    change footprint opcode = some (reads, writes) at found
    match opcode with
    | 0 | 1 | 2 | 3 =>
      simp [footprint] at found
      obtain ⟨rfl, rfl⟩ := found
      simp [hardware] <;> decide
    | _+4 => contradiction

theorem valid : ValidHardware (hw inputs) := validHardware _

theorem typed_kernel (blockId : Fin shape.grid) :
    well_formed (hw inputs) params (kernel shape blockId) := by
  refine ⟨valid inputs, by simp [kernel], by simp [kernel, hw,hardware], ?_⟩
  simp [kernel, cmd, body, loopBody, Command.sequence, exitLoop, lit, sync,
    typed, typeof, category_of, endpoints_ok, hw, hardware, params, traverse, update]

-- 与 stream_plan 使用相同的循环规则。变量 0 保存本轮 tile 编号。
section Planning
variable (compute : Nat → List (Value (D Tile)) → Patch (D Tile) → Option (Patch (D Tile)))
def sequencePlan (allocator : Allocator (rotaryDomains Tile)) (tileIds : List Int) :=
  let run := stream_plan (hardware compute) allocator 0
  let iteration := fun tile rest fresh =>
    let bodyEnv := update (env 0) 0 (some (.int tile))
    emit .control (run body bodyEnv rest fresh)
  let exit := fun fresh => emit .control (run exitLoop (env 0) (fun _ => finish) fresh)
  tileIds.foldr iteration exit 0

theorem sequence_eq (allocator : Allocator (rotaryDomains Tile)) (tileIds : List Int) :
    sequencePlan compute allocator tileIds =
      (tileIds.flatMap turn ++ [.control, .submit Pipe.mte2 (take Pipe.mte3), .fence .all], true) := by
  induction tileIds with
  | nil => rfl
  | cons tile rest ih =>
    change (turn tile ++ (sequencePlan compute allocator rest).1, (sequencePlan compute allocator rest).2) = _
    rw [ih, List.flatMap_cons, List.append_assoc]

theorem plan (blockId : Fin shape.grid) (allocator : Allocator (rotaryDomains Tile)) :
    control_plan (hardware compute) allocator 0 (cmd shape blockId) (env 0) =
      (actions (shape.ids blockId), true) := by
  have nonzero : ((shape.grid : Int) == 0) = false := by
    have := shape.grid_pos
    simp
    omega
  change emit (.submit Pipe.mte3 (put Pipe.mte2))
    (if (shape.grid : Int) == 0 then stop else sequencePlan compute allocator (shape.ids blockId)) = _
  rw [nonzero, sequence_eq]
  rfl
end Planning

theorem simple_actions (ids : List Int) :
    (actions ids).all (simple (hw inputs) 0) = true := by
  have rounds : (ids.flatMap turn).all (simple (hw inputs) 0) = true := by
    induction ids with
    | nil => rfl
    | cons i ids ih =>
      rw [List.flatMap_cons,List.all_append,ih]
      rfl
  simp only [actions, List.all_cons, List.all_append, rounds]
  rfl

def Legal (blockId : Fin shape.grid) (trace : List (Event (rotaryDomains Tile))) :=
  trace_semantics (hw inputs) alloc (kernel shape blockId) env (image inputs) trace

def Finished (blockId : Fin shape.grid) (trace : List (Event (rotaryDomains Tile))) :=
  terminated (hw inputs) alloc (kernel shape blockId) env (image inputs) trace

-- 每轮完成十个条目，循环外还有两次同步和三个屏障条目。
theorem verified (blockId : Fin shape.grid) {allocator : Allocator (rotaryDomains Tile)} {trace}
    (legal : trace_semantics (hw inputs) allocator (kernel shape blockId) env (image inputs) trace) :
    Verified (hw inputs) allocator (kernel shape blockId) env (image inputs) trace
      (post (finalLog inputs (shape.ids blockId) [])) := by
  refine verify (engine inputs) ((shape.ids blockId).length * 10 + 5)
    (plan shape (transfer inputs) blockId allocator) (simple_actions inputs _) ?_ legal
  rw [full]
  exact loop_invariant inputs _ [] .uninit .uninit

theorem no_deadlock (blockId : Fin shape.grid) (trace : List (Event (rotaryDomains Tile))) :
    ¬ deadlocked (hw inputs) (kernel shape blockId) env (image inputs) trace := by
  rintro ⟨⟨allocator, legal⟩, noEnd, noStep⟩
  rcases (verified shape inputs blockId legal).progress with done | ⟨event, step⟩
  · exact noEnd ⟨allocator, legal, done⟩
  · exact noStep event allocator step

theorem start (blockId : Fin shape.grid) : Legal shape inputs blockId [] := by
  refine ⟨⟨?_,by simp⟩,checked_laws (t := []) True.intro⟩
  exact fun sc _ => ⟨_,rfl⟩

theorem writes (blockId : Fin shape.grid) {trace}
    (legal : Legal shape inputs blockId trace) (term : Finished shape inputs blockId trace) :
    (lastObs inputs trace).contents Addr.output =
      some (output ((shape.work blockId).map inputs.result).reverse) := by
  have done := (verified shape inputs blockId legal).result term
  have logMatches := (Bool.and_eq_true _ _ |>.mp done).2
  simpa [matchesLog, finalLog, Shape.work, Function.comp_def] using logMatches

end Pipeline
end RoPE
