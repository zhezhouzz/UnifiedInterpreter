import Lean
import CoreLanguage.Axiomatic.SingleStream

namespace RoPE
open CoreTrace Completion SingleStream

-- 两个 RoPE 程序使用相同的管道编号、操作编号和抽象内存地址。
namespace Pipe
@[match_pattern] abbrev mte2 := 2
@[match_pattern] abbrev vec := 0
@[match_pattern] abbrev mte3 := 3
end Pipe

namespace Op
@[match_pattern] abbrev loadX := 0
@[match_pattern] abbrev loadCS := 1
@[match_pattern] abbrev rotate := 2
@[match_pattern] abbrev store := 3
end Op

namespace Addr
@[match_pattern] abbrev inputX := 0
@[match_pattern] abbrev inputCS := 1
@[match_pattern] abbrev output := 2
@[match_pattern] abbrev ubX := 3
@[match_pattern] abbrev ubCS := 4
end Addr

namespace Pipeline

-- 每条流拥有两块私有 UB。GM 输入按 tile 索引，GM 输出记录实际的写入次序。
abbrev Log (Tile : Type) := List (Nat × Tile)

-- 稀疏表示按向量和 lane 保存最后提供该元素的 tile。none 表示没有有效数值。
abbrev Parts (Tile : Type) := Nat → Fin 64 → Option Tile

inductive Bank (Tile : Type) where
  | source (read : Nat → Tile)
  | buffer (value : Tile)
  | output (writes : Log Tile)
  | pieces (cells : Parts Tile)
  | partialOutput (writes : Log (Parts Tile))

abbrev rotaryDomains (Tile : Type) : Domains where
  float_type := Bank Tile
  view_type := Nat

abbrev D := rotaryDomains
abbrev Obs (Tile : Type) := Observations (rotaryDomains Tile)

variable {Tile : Type}

@[match_pattern] def data (bank : Bank Tile) : Cell (rotaryDomains Tile) :=
  .stored (.float bank)

@[match_pattern] def source (read : Nat → Tile) := data (.source read)
@[match_pattern] def buffer (value : Tile) := data (.buffer value)
@[match_pattern] def output (writes : Log Tile) := data (.output writes)

structure Inputs (Tile : Type) where
  x : Nat → Tile
  cs : Nat → Tile
  vf : Tile → Tile → Tile
  perSeq : Nat

section Model
variable (inputs : Inputs Tile)

def Inputs.result (tileId : Nat) :=
  let cs := inputs.cs (tileId % inputs.perSeq)
  (tileId, inputs.vf cs (inputs.x tileId))

def memory (x cs : Nat → Tile) (writes : Log Tile) (ubX ubCS : Cell (rotaryDomains Tile)) :
    Memory (rotaryDomains Tile)
  | Addr.inputX => some (source x)
  | Addr.inputCS => some (source cs)
  | Addr.output => some (output writes)
  | Addr.ubX => some ubX
  | Addr.ubCS => some ubCS
  | _ => none

abbrev banks := memory inputs.x inputs.cs
def image := banks inputs [] .uninit .uninit

-- store 需要读取之前的写入记录，才能追加本轮输出。
def footprint : Nat → Option (List Nat × List Nat)
  | Op.loadX  => some ([Addr.inputX], [Addr.ubX])
  | Op.loadCS => some ([Addr.inputCS], [Addr.ubCS])
  | Op.rotate => some ([Addr.ubCS, Addr.ubX], [Addr.ubX])
  | Op.store  => some ([Addr.ubX, Addr.output], [Addr.output])
  | _ => none

-- 舍弃初始化信息会掩盖错误。非完整搬出保留每个 lane 的有效性和实际写入次序。
def parts : Cell (D Tile) → Option (Parts Tile)
  | .uninit => some (fun _ _ => none)
  | buffer t => some (fun _ _ => some t)
  | .stored (.float (.pieces f)) => some f
  | _ => none

def logParts : Cell (D Tile) → Option (Log (Parts Tile))
  | output ws => some (ws.map fun p => (p.1, fun _ _ => some p.2))
  | .stored (.float (.partialOutput ws)) => some ws
  | _ => none

-- 搬运和字节范围使用同一个动态 tile 下标。
def dmaIndex (perSeq op : Nat) (tile : Int) :=
  if op = Op.loadCS then tile.toNat % perSeq else tile.toNat

-- 依次匹配操作、参数和按 footprint 顺序读取的内容，返回实际写入。
def dma (perSeq : Nat) : Nat → List (Value (rotaryDomains Tile)) →
    Patch (rotaryDomains Tile) → Option (Patch (rotaryDomains Tile))
  | Op.loadX, [.int tileId], [(Addr.inputX, source x)] =>
    some [(Addr.ubX, buffer (x (dmaIndex perSeq Op.loadX tileId)))]
  | Op.loadCS, [.int tileId], [(Addr.inputCS, source cs)] =>
    some [(Addr.ubCS, buffer (cs (dmaIndex perSeq Op.loadCS tileId)))]
  | Op.loadX, [.int _], [(Addr.inputX, .uninit)] => some [(Addr.ubX, .uninit)]
  | Op.loadCS, [.int _], [(Addr.inputCS, .uninit)] => some [(Addr.ubCS, .uninit)]
  | Op.store, [.int tileId], [(Addr.ubX, buffer result), (Addr.output, output writes)] =>
    some [(Addr.output, output ((dmaIndex perSeq Op.store tileId, result) :: writes))]
  | Op.store, [.int tileId], [(Addr.ubX, src), (Addr.output, dst)] => do
    let payload ← parts src
    let writes ← logParts dst
    return [(Addr.output, data (.partialOutput ((dmaIndex perSeq Op.store tileId, payload) :: writes)))]
  | _, _, _ => none

-- 旧的整块计算仅用于循环证书。
def transfer (op : Nat) (args : List (Value (D Tile))) (values : Patch (D Tile)) :=
  match op, args, values with
  | Op.rotate, [], [(Addr.ubCS, buffer cs), (Addr.ubX, buffer x)] =>
    some [(Addr.ubX, buffer (inputs.vf cs x))]
  | _, _, _ => dma inputs.perSeq op args values

def hardware (compute : Nat → List (Value (D Tile)) → Patch (D Tile) → Option (Patch (D Tile))) :
    Hardware (D Tile) where
  available_stream stream := stream = 0
  data_pipes _ := [Pipe.mte2, Pipe.vec, Pipe.mte3]
  local_edge _ src dst :=
    (src, dst) ∈ [(Pipe.mte3, Pipe.mte2), (Pipe.mte2, Pipe.vec), (Pipe.vec, Pipe.mte3)]
  block_edge _ _ _ _ := false
  has_space _ _ := False
  barrier_allowed _ scope := scope = .all
  accessible _ addr := addr < 5
  scalar_signature _ := none
  issue_signature _ pipe opcode := match pipe, opcode with
    | Pipe.mte2, Op.loadX | Pipe.mte2, Op.loadCS | Pipe.mte3, Op.store => some [.int]
    | Pipe.vec, Op.rotate => some []
    | _,_ => none
  scalar_eval _ _ _ := none
  allocation _ _ _ _ _ := False
  footprint _ _ opcode _ := footprint opcode
  evaluate _ _ opcode args snapshot writes := compute opcode args snapshot = some writes

abbrev hw := hardware (transfer inputs)

def eligible (o : Obs Tile) (slot : Slot (D Tile)) :=
  position_ok (o.pending slot.s slot.p) slot.j slot.i &&
  flag_ok (hw inputs) [0] o (.done slot.s slot.p slot.j slot.i [])

-- 下列检查仅在证明证书中使用。在计算 snapshot 或检查 patch 之前检查每个候选。
def prepared (o : Obs Tile) (op : Nat) : Bool :=
  match op with
  | Op.loadX => match o.contents Addr.inputX with
    | some (source _) => (o.contents Addr.ubX).isSome
    | _ => false
  | Op.loadCS => match o.contents Addr.inputCS with
    | some (source _) => (o.contents Addr.ubCS).isSome
    | _ => false
  | Op.store => match o.contents Addr.ubX, o.contents Addr.output with
    | some (buffer _), some (output _) => true
    | _, _ => false
  | _ => false

-- 穷举证书在每个可达状态检查 V 的队首和其他可完成条目，检查时忽略数据条件。
def isolated (o : Obs Tile) (slot : Slot (D Tile)) : Bool :=
  match slot.p, slot.i with
  | Pipe.vec, .operation op args reads writes =>
    (slot.j == 0 && op == Op.rotate && args.isEmpty &&
      reads == [Addr.ubCS, Addr.ubX] && writes == [Addr.ubX]) &&
      (match o.contents Addr.ubCS, o.contents Addr.ubX with
       | some (buffer _), some (buffer _) => true
       | _, _ => false) &&
      (slots (h := hw inputs) [0] o).all fun other =>
        !eligible inputs o other || (other.p == Pipe.vec && other.j == 0)
  | _, .operation op .. => op != Op.rotate && (!eligible inputs o slot || prepared o op)
  | _, _ => true

def audit (o : Obs Tile) :=
  (slots (h := hw inputs) [0] o).all (isolated inputs o)

def engine : Calculator (hw inputs) where
  audit := audit inputs
  access _ addr := decide (addr < 5)
  compute _ _ := transfer inputs
  access_iff _ _ := decide_eq_true_iff
  compute_iff _ _ _ _ _ _ := Iff.rfl

end Model

section Schedule
variable (inputs : Inputs Tile)

def put (target : Nat) : Item (rotaryDomains Tile) := .setItem false (.data target) 0
def take (sourcePipe : Nat) : Item (rotaryDomains Tile) := .waitItem false sourcePipe 0
def loadX (tileId : Int) : Item (rotaryDomains Tile) :=
  .operation Op.loadX [.int tileId] [Addr.inputX] [Addr.ubX]
def loadCS (tileId : Int) : Item (rotaryDomains Tile) :=
  .operation Op.loadCS [.int tileId] [Addr.inputCS] [Addr.ubCS]
def vec : Item (rotaryDomains Tile) :=
  .operation Op.rotate [] [Addr.ubCS, Addr.ubX] [Addr.ubX]
def store (tileId : Int) : Item (rotaryDomains Tile) :=
  .operation Op.store [.int tileId] [Addr.ubX, Addr.output] [Addr.output]

-- 循环控制发射一次，随后三条管道合计接收十个条目。
def turn (tileId : Int) : List (Action (rotaryDomains Tile)) :=
  [.control,
   .submit Pipe.mte2 (take Pipe.mte3),
   .submit Pipe.mte2 (loadX tileId),
   .submit Pipe.mte2 (loadCS tileId),
   .submit Pipe.mte2 (put Pipe.vec),
   .submit Pipe.vec (take Pipe.mte2),
   .submit Pipe.vec vec,
   .submit Pipe.vec (put Pipe.mte3),
   .submit Pipe.mte3 (take Pipe.vec),
   .submit Pipe.mte3 (store tileId),
   .submit Pipe.mte3 (put Pipe.mte2)]

def actions (tileIds : List Int) : List (Action (rotaryDomains Tile)) :=
  let start := Action.submit Pipe.mte3 (put Pipe.mte2)
  let exitLoop := [Action.control, .submit Pipe.mte2 (take Pipe.mte3), .fence .all]
  start :: (tileIds.flatMap turn ++ exitLoop)

-- 轮首的三个队列。上一轮的写回已经完成，MTE3 尚未归还 UB 令牌。
def loads : List Int → List (Item (rotaryDomains Tile))
  | [] => [take Pipe.mte3, .barItem]
  | tile :: rest => take Pipe.mte3 :: loadX tile :: loadCS tile :: put Pipe.vec :: loads rest

def vectors : List Int → List (Item (rotaryDomains Tile))
  | [] => [.barItem]
  | _ :: rest => take Pipe.mte2 :: vec :: put Pipe.mte3 :: vectors rest

def stores : List Int → List (Item (rotaryDomains Tile))
  | [] => [put Pipe.mte2, .barItem]
  | tile :: rest => put Pipe.mte2 :: take Pipe.vec :: store tile :: stores rest

def ready (remaining : List Int) (writes : Log Tile) (ubX ubCS : Cell (rotaryDomains Tile)) :
    Obs Tile where
  pending stream pipe := match stream, pipe with
    | 0, Pipe.mte2 => loads remaining
    | 0, Pipe.vec => vectors remaining
    | 0, Pipe.mte3 => stores remaining
    | _, _ => []
  token _ := false
  contents := banks inputs writes ubX ubCS

def finalLog (tileIds : List Int) (writes : Log Tile) :=
  (tileIds.map (fun tile => inputs.result tile.toNat)).reverse ++ writes

noncomputable def matchesLog (expected : Log Tile) (cell : Option (Cell (rotaryDomains Tile))) : Bool := by
  classical
  exact decide (cell = some (output expected))

noncomputable def post (expected : Log Tile) (state : Obs Tile) : Bool :=
  let cleared := fun src dst => !state.token ⟨false, 0, src, .data dst, 0⟩
  cleared Pipe.mte3 Pipe.mte2 &&
  cleared Pipe.mte2 Pipe.vec &&
  cleared Pipe.vec Pipe.mte3 &&
  matchesLog expected (state.contents Addr.output)

end Schedule

variable (inputs : Inputs Tile)

abbrev lx (tileId : Int) : Item (rotaryDomains Tile) := loadX tileId
abbrev lc (tileId : Int) : Item (rotaryDomains Tile) := loadCS tileId

theorem full (ids : List Int) :
    fill (hw inputs) 0 (initial (image inputs)) (actions ids) = ready inputs ids [] .uninit .uninit := by
  apply Observations.ext
  · funext stream pipe
    simp only [fill,initial,actions,List.flatMap_cons,List.flatMap_append,List.nil_append,ready]
    induction ids with
    | nil =>
      match stream, pipe with
      | 0,0 | 0,1 | 0,2 | 0,3 | 0,_+4 | _+1,_ => rfl
    | cons i ids ih =>
      match stream, pipe with
      | 0,0 | 0,1 | 0,2 | 0,3 | 0,_+4 | _+1,_ =>
        simp [turn,arrival,barriers,hw,hardware,loads,vectors,stores,Pipe.mte2,Pipe.vec,Pipe.mte3] at ih ⊢
        all_goals first | exact ih | simp_all
  · rfl
  · rfl

-- 两次加载都可以先完成。CS 先完成时，它在 MTE2 队列中的位置为 1。
def cycle (tileId : Int) (writes : Log Tile) (csFirst : Bool) : List (Event (rotaryDomains Tile)) :=
  let x := buffer (inputs.x tileId.toNat)
  let cs := buffer (inputs.cs (tileId.toNat % inputs.perSeq))
  let result := inputs.result tileId.toNat
  let finishX := Event.done 0 Pipe.mte2 0 (loadX tileId) [(Addr.ubX, x)]
  let finishCS := fun pos => Event.done 0 Pipe.mte2 pos (loadCS tileId) [(Addr.ubCS, cs)]
  let loaded := if csFirst then [finishCS 1, finishX] else [finishX, finishCS 0]
  [.done 0 Pipe.mte3 0 (put Pipe.mte2) [],
   .done 0 Pipe.mte2 0 (take Pipe.mte3) []] ++ loaded ++
  [.done 0 Pipe.mte2 0 (put Pipe.vec) [],
   .done 0 Pipe.vec 0 (take Pipe.mte2) [],
   .done 0 Pipe.vec 0 vec [(Addr.ubX, buffer result.2)],
   .done 0 Pipe.vec 0 (put Pipe.mte3) [],
   .done 0 Pipe.mte3 0 (take Pipe.vec) [],
   .done 0 Pipe.mte3 0 (store tileId) [(Addr.output, output (result :: writes))]]

theorem cycle_ready (tile : Int) (remaining : List Int) (writes : Log Tile)
    (ubX ubCS : Cell (rotaryDomains Tile)) (csFirst : Bool) :
    history (hw inputs) [0] (ready inputs (tile :: remaining) writes ubX ubCS)
      (cycle inputs tile writes csFirst) =
    ready inputs remaining (inputs.result tile.toNat :: writes) (buffer (inputs.result tile.toNat).2)
      (buffer (inputs.cs (tile.toNat % inputs.perSeq))) := by
  apply Observations.ext
  · funext stream pipe
    match stream, pipe with
    | 0,0 | 0,1 | 0,2 | 0,3 | 0,_+4 | _+1,_ => cases csFirst <;> rfl
  · funext token
    let signalPair := fun (src dst : Nat) (previous : Bool) =>
      let key := Key.mk false 0 src (.data dst) 0
      if token = key then false else if token ∈ [key] then true else previous
    have cleared (src dst : Nat) : signalPair src dst false = false := by simp [signalPair]
    have allCleared : signalPair Pipe.vec Pipe.mte3
        (signalPair Pipe.mte2 Pipe.vec (signalPair Pipe.mte3 Pipe.mte2 false)) = false := by
      rw [cleared, cleared, cleared]
    cases csFirst <;> exact allCleared
  · funext loc
    match loc with
    | 0 | 1 | 2 | 3 | 4 | _+5 => cases csFirst <;> rfl

abbrev ok (condition : Obs Tile → Bool) (depth : Nat) (state : Obs Tile) :=
  check (engine inputs) [0] condition depth state = true

-- 分别表示有一个、两个、三个可选完成事件时，对所有后继检查同一个后置条件。
private def one (only : Bool) := only && true
private def two (first second : Bool) := first && one second
private def three (first second third : Bool) := first && two second third

-- 检查含自由变量的定义等式。生成的证明项是 Eq.refl，内核会再次检查。
open Lean Elab Tactic Meta in
elab "checkReduction" : tactic => withMainContext do
  let target ← instantiateMVars (← getMainTarget)
  let some (_,lhs,rhs) := target.eq? | throwError "Expected an equality"
  match Kernel.isDefEq (← getEnv) (← getLCtx) lhs rhs with
  | .error ex => throwKernelException ex
  | .ok false => throwError "The two reductions differ"
  | .ok true => pure ()
  (← getMainGoal).assign (← mkEqRefl rhs)
  replaceMainGoal []

set_option maxHeartbeats 4000000
set_option maxRecDepth 2000

theorem cycle_step (tile nextTile : Int) (rest : List Int) (writes : Log Tile)
    (ubX ubCS : Cell (rotaryDomains Tile)) (condition : Obs Tile → Bool) (depth : Nat)
    (next : ok inputs condition depth (ready inputs (nextTile :: rest)
      (inputs.result tile.toNat :: writes) (buffer (inputs.result tile.toNat).2)
      (buffer (inputs.cs (tile.toNat % inputs.perSeq))))) :
    ok inputs condition (depth + 10) (ready inputs (tile :: nextTile :: rest) writes ubX ubCS) := by
  let start := ready inputs (tile :: nextTile :: rest) writes ubX ubCS
  let tailCheck := fun csFirst =>
    let finish := history (hw inputs) [0] start (cycle inputs tile writes csFirst)
    check (engine inputs) [0] condition depth finish
  have pass (csFirst : Bool) : tailCheck csFirst = true := by
    dsimp only [tailCheck, start]
    rw [cycle_ready]
    exact next
  -- 前两个事件各有一种选择，第三个事件决定加载次序，余下七个事件依次完成。
  let branch := fun csFirst => Nat.repeat one 7 (tailCheck csFirst)
  have reduction : check (engine inputs) [0] condition (depth + 10) start =
      one (one (two (branch false) (branch true))) := by
    dsimp only [branch, tailCheck, start]
    checkReduction
  change check (engine inputs) [0] condition (depth + 10) start = true
  rw [reduction]
  simp only [branch, pass]
  rfl

-- 最后一轮中 V 的屏障可以和写回交错。
private def drain (k : Nat) (b : Bool) : Bool :=
  let pair := two (one b) (one b)
  let triple := three pair pair pair
  let short := two pair (one (one b))
  let long := three triple short short
  let rec before : Nat → Bool → Bool
    | 0, t => two t long
    | n+1, t => two (Nat.repeat one (n+1) t) (before n t)
  before k (one short)

def lastRound (b : Bool) :=
  let path := Nat.repeat one 5 (drain 2 b)
  one (one (two path path))

set_option maxHeartbeats 4000000 in
private theorem empty_check (writes : Log Tile) (ubX ubCS : Cell (rotaryDomains Tile)) :
    check (engine inputs) [0] (post writes) 5 (ready inputs [] writes ubX ubCS) =
      drain 0 (matchesLog writes (some (output writes))) := by checkReduction

set_option maxHeartbeats 4000000 in
private theorem last_check (tile : Int) (writes : Log Tile) (ubX ubCS : Cell (rotaryDomains Tile)) :
    let goal := inputs.result tile.toNat :: writes
    check (engine inputs) [0] (post goal) 15 (ready inputs [tile] writes ubX ubCS) =
      lastRound (matchesLog goal (some (output goal))) := by
  dsimp only
  checkReduction

structure RoundState (Tile : Type) where
  acc : Log Tile                     -- 已经写回 GM 的结果
  x : Cell (rotaryDomains Tile)      -- UB 中的 X 或计算结果
  c : Cell (rotaryDomains Tile)      -- UB 中的旋转系数

def advance (state : RoundState Tile) (tile : Int) : RoundState Tile where
  acc := inputs.result tile.toNat :: state.acc
  x := buffer (inputs.result tile.toNat).2
  c := buffer (inputs.cs (tile.toNat % inputs.perSeq))

theorem accumulated (ids : List Int) (state : RoundState Tile) :
    (ids.foldl (advance inputs) state).acc = finalLog inputs ids state.acc := by
  induction ids generalizing state with
  | nil => simp [finalLog]
  | cons i ids ih => rw [List.foldl_cons,ih]; simp [advance,finalLog]

-- 归纳命题对任意历史输出和 UB 旧内容成立，每个 tile 增加十次完成。
theorem loop_invariant (ids : List Int) (writes : Log Tile) (ubX ubCS : Cell (rotaryDomains Tile)) :
    ok inputs (post (finalLog inputs ids writes)) (ids.length * 10 + 5)
      (ready inputs ids writes ubX ubCS) := by
  have reflLog (log : Log Tile) : matchesLog log (some (output log)) = true := by
    simp [matchesLog]
  let initialRound : RoundState Tile := ⟨writes, ubX, ubCS⟩
  let atRound := fun remaining (state : RoundState Tile) =>
    ready inputs remaining state.acc state.x state.c
  rw [← accumulated inputs ids initialRound]
  refine check_loop (engine inputs) [0] atRound (advance inputs) (fun state => post state.acc)
    10 5 ?_ ?_ ?_ ids initialRound
  · intro state
    unfold atRound
    rw [empty_check, reflLog]
    rfl
  · intro tile state
    change check (engine inputs) [0] (post (inputs.result tile.toNat :: state.acc)) 15
      (ready inputs [tile] state.acc state.x state.c) = true
    rw [last_check, reflLog]
    rfl
  · exact fun tile nextTile rest state =>
      cycle_step inputs tile nextTile rest state.acc state.x state.c

end Pipeline
end RoPE
