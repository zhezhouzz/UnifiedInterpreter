import Kernel
import Specification
import VectorCall

namespace RoPE.General
open CoreTrace Pipeline

abbrev Traces (shape : Shape) (Scalar : Type) :=
  (blockId : Fin shape.grid) → List (Event (rotaryDomains (Block Scalar)))

variable {A : Type} (vf : Block A → Block A → Block A) (shape : Shape) (X CS : Nat → A)

def xTile (tile : Nat) : Block A := fun vector lane =>
  X (tile * (4 * shape.H * 128) + vector * 64 + lane.val)
def csTile (tile : Nat) : Block A := fun vector lane => CS (tile * 512 + vector * 64 + lane.val)

def inputs : Inputs (Block A) where
  x := xTile shape X
  cs := csTile CS
  perSeq := shape.perSeq
  vf := vf

def execution (program : Fin shape.grid → Program (rotaryDomains (Block A))) :
    GridExecution (rotaryDomains (Block A)) shape.grid where
  hw := hw (inputs vf shape X CS)
  alloc := alloc
  program := program
  env := env
  memory := image (inputs vf shape X CS)

-- 循环引理使用统一的控制结构。Compiled.lower_protocol 证明实际程序具有该结构。
def LegalGrid := (execution vf shape X CS (kernel shape)).Launch
def DoneGrid := (execution vf shape X CS (kernel shape)).DoneGrid

section Output

-- 各实例的 UB 私有，X 和 CS 只读。共享输出以带 tile 编号的写入记录合并。
def logOf (state : Obs (Block A)) : Log (Block A) :=
  match state.contents Addr.output with
  | some (output writes) => writes
  | _ => []

def log (traces : Traces shape A) (blockId : Fin shape.grid) : Log (Block A) :=
  logOf (lastObs (inputs vf shape X CS) (traces blockId))

def ownerOf (tile : Nat) : Fin shape.grid := ⟨tile % shape.grid, Nat.mod_lt _ shape.grid_pos⟩

def writeCount (traces : Traces shape A) (block : Fin shape.grid) (addr : Nat) :=
  let tile := addr / (4 * shape.H * 128)
  ((log vf shape X CS traces block).map Prod.fst).count tile

def readTile (traces : Traces shape A) (tile : Nat) :=
  (log vf shape X CS traces (ownerOf shape tile)).lookup tile

def out (traces : Traces shape A) (address : Nat) :=
  let tileSize := 4 * shape.H * 128
  let offset := address % tileSize
  (readTile vf shape X CS traces (address / tileSize)).map fun tile =>
    tile (offset / 64) ⟨offset % 64, by omega⟩

end Output

theorem grid_can_finish {traces : Traces shape A} (legal : LegalGrid vf shape X CS traces) :
    ∃ rest : Traces shape A,
      LegalGrid vf shape X CS (fun block => traces block ++ rest block) ∧
      DoneGrid vf shape X CS (fun block => traces block ++ rest block) := by
  have extend := fun block => (verified shape (inputs vf shape X CS) block (legal block)).extend
  exact ⟨fun block => Classical.choose (extend block),
    fun block => (Classical.choose_spec (extend block)).1,
    fun block => (Classical.choose_spec (extend block)).2⟩

theorem exists_execution :
    ∃ traces : Traces shape A,
      LegalGrid vf shape X CS traces ∧ DoneGrid vf shape X CS traces := by
  exact grid_can_finish vf shape X CS (traces := fun _ => []) (start shape (inputs vf shape X CS))

theorem prefix_safe {traces : Traces shape A} (legal : LegalGrid vf shape X CS traces)
    (block : Fin shape.grid) :
    let data := inputs vf shape X CS
    let state := lastObs data (traces block)
    initialized_reads state ∧ ¬ race state ∧
    ¬ deadlocked (hw data) (kernel shape block) env (image data) (traces block) := by
  have proof := verified shape (inputs vf shape X CS) block (legal block)
  exact ⟨proof.initialized, proof.exclusive, no_deadlock shape _ block _⟩

variable {traces : Traces shape A}

theorem log_eq (legal : LegalGrid vf shape X CS traces) (done : DoneGrid vf shape X CS traces)
    (block : Fin shape.grid) :
    log vf shape X CS traces block =
      ((shape.work block).map (inputs vf shape X CS).result).reverse := by
  unfold log logOf
  rw [writes shape _ block (legal block) (done block)]

theorem write_ids (legal : LegalGrid vf shape X CS traces) (done : DoneGrid vf shape X CS traces)
    (block : Fin shape.grid) :
    (log vf shape X CS traces block).map Prod.fst = (shape.work block).reverse := by
  rw [log_eq vf shape X CS legal done block]
  simp [Function.comp_def,Inputs.result]

theorem exactly_once (legal : LegalGrid vf shape X CS traces) (done : DoneGrid vf shape X CS traces)
    (tile : Fin shape.tiles) (block : Fin shape.grid) :
    ((log vf shape X CS traces block).map Prod.fst).count tile.val =
      if tile.val % shape.grid = block.val then 1 else 0 := by
  rw [write_ids vf shape X CS legal done block, List.count_reverse, (shape.once block).count]
  simp [shape.assigned, tile.isLt]

theorem element_once (legal : LegalGrid vf shape X CS traces) (done : DoneGrid vf shape X CS traces)
    (addr : Fin (shape.B * shape.S * shape.H * 128)) :
    ∃ owner : Fin shape.grid, writeCount vf shape X CS traces owner addr = 1 ∧
      ∀ other : Fin shape.grid, other ≠ owner → writeCount vf shape X CS traces other addr = 0 := by
  let tile : Fin shape.tiles := ⟨addr.val / (4 * shape.H * 128), (shape.flat_bound _).mpr addr.isLt⟩
  refine ⟨ownerOf shape tile, ?_, ?_⟩
  · exact (exactly_once vf shape X CS legal done tile _).trans (if_pos rfl)
  · intro other distinct
    exact (exactly_once vf shape X CS legal done tile other).trans
      (if_neg (fun eq => distinct (Fin.ext eq.symm)))

private theorem lookup_result {Tile : Type} (data : Inputs Tile) (ids : List Nat) (tile : Nat)
    (member : tile ∈ ids) : (ids.map data.result).lookup tile = some (data.result tile).2 := by
  induction ids with
  | nil => contradiction
  | cons first tail ih =>
    by_cases eq : tile = first
    · subst first
      simp [Inputs.result]
    · have hit := ih ((List.mem_cons.mp member).resolve_left eq)
      simp only [List.map_cons, List.lookup, Inputs.result, show (tile == first) = false by simp [eq]]
      exact hit

theorem tile_value (legal : LegalGrid vf shape X CS traces) (done : DoneGrid vf shape X CS traces)
    (tile : Nat) (bound : tile < shape.tiles) :
    readTile vf shape X CS traces tile = some ((inputs vf shape X CS).result tile).2 := by
  rw [readTile, log_eq vf shape X CS legal done, ← List.map_reverse]
  apply lookup_result
  exact List.mem_reverse.mpr ((shape.assigned _ _).mpr ⟨bound, rfl⟩)

theorem out_index (batch : Fin shape.B) (position : Fin shape.S) (head : Fin shape.H)
    (col : Nat) (lt : col < 128) :
    out vf shape X CS traces
      (((batch.val * shape.S + position.val) * shape.H + head.val) * 128 + col) =
    (readTile vf shape X CS traces (shape.tile batch position)).map fun tile =>
      tile (2 * (position.val % 4 * shape.H + head.val) + col / 64) ⟨col % 64, by omega⟩ := by
  obtain ⟨tile, offset⟩ := shape.split_address (shape.tile batch position)
    ⟨position.val % 4, by omega⟩ head ⟨col, lt⟩
  dsimp only at tile offset
  rw [← shape.x_index batch position head]
  dsimp only [out]
  simp only [tile,offset]
  congr 1
  funext v
  congr 1
  · omega
  · apply Fin.ext
    dsimp
    omega

-- 逐向量的证明目标。执行器只读取实际指令和 UB。
def vectorResult (arith : Arithmetic A) (heads : Nat) (cs x : Block A) (i : Nat) : Lanes A :=
  fun j =>
    let low := 2 * (i / 2)
    let cosine := 2 * (i / 2 / heads)
    if i % 2 == 0 then
      arith.add (arith.mul (x (low+1) j) (arith.neg (cs (cosine+1) j))) (arith.mul (x low j) (cs cosine j))
    else
      arith.add (arith.mul (x (low+1) j) (cs cosine j)) (arith.mul (x low j) (cs (cosine+1) j))

theorem instruction_correct (arith : Arithmetic A)
    (values : ∀ cs x i, i < 8 * shape.H → vf cs x i = vectorResult arith shape.H cs x i)
    (legal : LegalGrid vf shape X CS traces) (done : DoneGrid vf shape X CS traces) :
    InstructionSpec arith shape X CS (out vf shape X CS traces) := by
  intro batch position head lane
  let row := position.val % 4
  let pair := row * shape.H + head.val
  let tile := shape.tile batch position
  let data := inputs vf shape X CS
  have value := tile_value vf shape X CS legal done tile (shape.tile_bound batch position)
  have x_at (half : Nat) :
      data.x tile (2 * pair + half) lane =
        X (((batch.val * shape.S + position.val) * shape.H + head.val) * 128 +
          (lane.val + half * 64)) := by
    rw [← shape.x_index batch position head]
    unfold Shape.xAddr
    change X (tile * (4 * shape.H * 128) + (2 * pair + half) * 64 + lane.val) =
      X (tile * (4 * shape.H * 128) + pair * 128 + (lane.val + half * 64))
    congr 1
    omega
  have cs_at (half : Nat) :
      data.cs (tile % data.perSeq) (2 * row + half) lane =
        CS (position.val * 128 + (lane.val + half * 64)) := by
    rw [← shape.cs_index batch position]
    unfold Shape.csAddr
    change CS (tile % shape.perSeq * 512 + (2 * row + half) * 64 + lane.val) =
      CS (tile % shape.perSeq * 512 + row * 128 + (lane.val + half * 64))
    congr 1
    omega
  have pairRow : pair / shape.H = row := by
    rw [show pair = head.val + shape.H * row by simp [pair, Nat.mul_comm, Nat.add_comm],
      Nat.add_mul_div_left _ _ shape.heads_pos, Nat.div_eq_of_lt head.isLt, Nat.zero_add]
  have bound : 2 * pair + 1 < 8 * shape.H := by
    have rowBound : row + 1 ≤ 4 := by unfold row; omega
    have mul := Nat.mul_le_mul_right shape.H rowBound
    rw [Nat.succ_mul] at mul
    unfold pair
    omega
  dsimp only
  rw [out_index vf shape X CS batch position head lane.val (by omega),
      out_index vf shape X CS batch position head (lane.val + 64) (by omega)]
  have lane0 : (⟨lane.val % 64, by omega⟩ : Fin 64) = lane := by ext; simp
  have lane1 : (⟨(lane.val + 64) % 64, by omega⟩ : Fin 64) = lane := by ext; simp
  simp only [show shape.tile batch position = tile from rfl, value, Option.map_some, Option.some.injEq,
    show lane.val / 64 = 0 by omega, show (lane.val + 64) / 64 = 1 by omega, lane0, lane1, Nat.add_zero]
  let result := vf (data.cs (tile % data.perSeq)) (data.x tile)
  change result (2 * pair) lane = _ ∧ result (2 * pair + 1) lane = _
  unfold result
  rw [values _ _ _ (Nat.lt_of_succ_lt bound), values _ _ _ bound]
  have lower := x_at 0
  have cosine := cs_at 0
  simp only [Nat.add_zero, Nat.zero_mul] at lower cosine
  simp only [vectorResult, show 2 * pair / 2 = pair by omega,
    show (2 * pair + 1) / 2 = pair by omega, pairRow, show 2 * pair % 2 = 0 by omega,
    show (2 * pair + 1) % 2 = 1 by omega, lower, cosine, x_at, cs_at, Nat.one_mul]
  exact ⟨rfl,rfl⟩

open Arithmetic in
theorem rotate_correct (vf : Block Rat → Block Rat → Block Rat) (shape : Shape) (X CS : Nat → Rat)
    {traces : Traces shape Rat}
    (values : ∀ cs x i, i < 8 * shape.H → vf cs x i = vectorResult rational shape.H cs x i)
    (legal : LegalGrid vf shape X CS traces) (done : DoneGrid vf shape X CS traces) :
    Spec rational shape X CS (out vf shape X CS traces) :=
  instruction_implies_spec shape X CS (instruction_correct vf shape X CS rational values legal done)

#print axioms rotate_correct
#print axioms instruction_correct
#print axioms exactly_once
#print axioms element_once
#print axioms grid_can_finish
#print axioms prefix_safe

end RoPE.General
