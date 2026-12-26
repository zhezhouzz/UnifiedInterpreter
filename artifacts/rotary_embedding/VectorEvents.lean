import General
import CoreLanguage.Axiomatic.AVEEvents

namespace RoPE.Fine
open CoreTrace Pipeline General

abbrev Domain (A : Type) := D (Block A)
abbrev Outer (A : Type) := CoreTrace.Event (Domain A)
abbrev State (A : Type) := VF.State (Domain A) (Lanes A)
abbrev Event (A : Type) := VF.Event (Domain A) (Lanes A)
abbrev Trace (A : Type) := List (Event A)
abbrev Traces (shape : Shape) (A : Type) := Fin shape.grid → Trace A

variable {A : Type}

def scan (arith : Arithmetic A) (heads : Nat) :=
  AVE.effects (VectorCall.lanes arith) (VectorCall.layout heads)

structure Body (A : Type) where
  arith : Arithmetic A
  heads : Nat
  ops : List AVE.Instruction
  decoded : (scan arith heads ops (fun _ => none)).isSome = true

def read (mem : Memory (Domain A)) (a : VF.Address) : Option (Lanes A) := do
  let bank ← match a.1 with
    | 0 => some Addr.ubCS
    | 1 => some Addr.ubX
    | _ => none
  let some (buffer values) := mem bank | none
  return values a.2

def write (mem : Memory (Domain A)) (a : VF.Address) (v : Lanes A) : Option (Memory (Domain A)) := do
  guard (a.1 == 1)
  let some (buffer values) := mem Addr.ubX | none
  return update mem Addr.ubX (some (buffer (update values a.2 v)))

def machine (b : Body A) : VF.Machine (Domain A) (Lanes A) where
  stream := 0
  pipe := Pipe.vec
  item := vec
  operation := ⟨_,_,_,_,rfl⟩
  code := ((scan b.arith b.heads b.ops (fun _ => none)).get b.decoded).code
  read := read
  write := write
  value samples addr := do
    let effects ← scan b.arith b.heads b.ops samples
    let value ← effects.stores.lookup addr
    value

def runtime (A : Type) (perSeq : Nat) := hardware (Tile := Block A) (dma perSeq)

def execution (b : Body A) (shape : Shape) (X CS : Nat → A)
    (program : Fin shape.grid → Program (Domain A)) : VF.GridExecution (Domain A) (Lanes A) shape.grid where
  machine := machine b
  hw := runtime A shape.perSeq
  alloc := alloc
  program := program
  env := env
  memory := memory (xTile shape X) (csTile CS) [] .uninit .uninit

-- 以下结构只用于证明。每次调用可按任意满足寄存器依赖的次序完成访存。
variable (b : Body A)

def loads (heads : Nat) : List VF.Address :=
  (List.range 8).map (0, ·) ++ (List.range (8 * heads)).map (1, ·)

def tags (heads : Nat) : List VF.Tag :=
  (loads heads).map VF.Tag.load ++ (List.range (8 * heads)).map (fun i => .store (1,i))

def formula (samples : VF.Samples (Lanes A)) (i : Nat) : Option (Lanes A) :=
  let a := VectorCall.lanes b.arith
  let lo := 2 * (i / 2)
  let c := 2 * (i / 2 / b.heads)
  let mul := AVE.binary a.mul
  let add := AVE.binary a.add
  if i % 2 == 0 then
    add (mul (samples (1,lo+1)) ((samples (0,c+1)).map a.neg))
        (mul (samples (1,lo)) (samples (0,c)))
  else
    add (mul (samples (1,lo+1)) (samples (0,c)))
        (mul (samples (1,lo)) (samples (0,c+1)))

def pattern (samples : VF.Samples (Lanes A)) : AVE.Effects (Lanes A) :=
  ⟨loads b.heads, (List.range (8*b.heads)).map (fun i => ((1,i),formula b samples i)), []⟩

def matchesCode := ∀ samples, scan b.arith b.heads b.ops samples = some (pattern b samples)

structure Correct (vf : Block A → Block A → Block A) : Prop where
  code : matchesCode b
  positive : 0 < b.heads
  inside : ∀ cs x i, i < 8*b.heads → vf cs x i = vectorResult b.arith b.heads cs x i
  outside : ∀ cs x i, 8*b.heads ≤ i → vf cs x i = x i

variable {b} {vf : Block A → Block A → Block A}

theorem code_eq (ok : Correct b vf) :
    (machine b).code = ⟨tags b.heads, []⟩ := by
  simp [machine, ok.code _, pattern, AVE.Effects.code, tags, Function.comp_def]

theorem unique (ok : Correct b vf) : (machine b).code.tags.Nodup := by
  rw [code_eq ok]
  simp [VF.Code.tags,tags,loads,List.nodup_append,Function.comp_def]
  refine ⟨?_,⟨?_,?_⟩,by grind⟩
  all_goals simp [List.Nodup, List.pairwise_map]; exact List.nodup_range

theorem tag_iff (ok : Correct b vf) (t : VF.Tag) :
    t ∈ (machine b).code.tags ↔ (∃ a ∈ loads b.heads, t = .load a) ∨
      ∃ i < 8*b.heads, t = .store (1,i) := by
  simp only [code_eq ok,VF.Code.tags,tags,List.map_nil,List.append_nil,List.mem_append,
    List.mem_map,List.mem_range,eq_comm]

theorem store_value (ok : Correct b vf) (samples : VF.Samples (Lanes A)) (i : Nat)
    (bound : i < 8*b.heads) :
    (machine b).value samples (1,i) = formula b samples i := by
  have lookup (xs : List Nat) (mem : i ∈ xs) :
      (xs.map (fun j => ((1,j),formula b samples j))).lookup (1,i) = some (formula b samples i) := by
    induction xs with
    | nil => contradiction
    | cons j xs ih =>
      by_cases eq : i = j
      · subst j; simp
      · have ne : ((1,i) == ((1,j) : VF.Address)) = false := by simp [eq]
        simp only [List.map_cons,List.lookup,ne]
        exact ih ((List.mem_cons.mp mem).resolve_left eq)
  simp [machine, ok.code _, pattern, lookup _ (List.mem_range.mpr bound)]

end RoPE.Fine
