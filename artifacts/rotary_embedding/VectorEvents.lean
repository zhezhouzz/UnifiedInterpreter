import General
import CoreLanguage.Axiomatic.AVEEvents

namespace RoPE.Fine
open CoreTrace Pipeline General

abbrev Domain (A : Type) := D (Block A)
abbrev Outer (A : Type) := CoreTrace.Event (Domain A)
-- 外层 Option 表示事件或访问是否存在；内层 none 表示未初始化，不是某个固定数。
abbrev Payload (A : Type) := Lanes (Option A)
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

def known (v : Lanes A) : Payload A := fun i => some (v i)

def initialized (n : Nat) (v : Payload A) := ∀ i : Fin 64, i.val < n → (v i).isSome = true

-- 未初始化标记对具体数值不作约束。两次独立读取并不共享某个选定的数。
def Represents (v : Payload A) (concrete : Lanes A) :=
  ∀ l a, v l = some a → concrete l = a

def restrict (n : Nat) (v : Payload A) : Payload A := fun i => if i.val < n then v i else none

def liftOp (op : A → A → A) (x y : Option A) : Option A := do return op (← x) (← y)

def tracked (a : Arithmetic A) : Arithmetic (Payload A) :=
  VectorCall.lanes ⟨Option.map a.neg, liftOp a.add, liftOp a.sub, liftOp a.mul, liftOp a.div⟩

-- 视图决定起算地址和程序权限。实际落在哪个物理槽只看绝对地址。
def ubView (h bank : Nat) : Location.View :=
  if bank = 0 then ⟨.ub,0,2048,false⟩ else ⟨.ub,2048,2048*h,true⟩

def ubSpan (h : Nat) (a : VF.Address) (write : Bool) (count : Nat := 64)
    (valid : Bool := true) : Location.Span :=
  ⟨ubView h a.1,4*a.2,4,count,4,write,valid⟩

-- 这个实例只解释 256 字节对齐、不跨槽的访问。超出模型范围仍可检查尝试。
def slot (h : Nat) (p : Location.Span) : Option (Nat × Nat) :=
  if p.start % 256 = 0 ∧ p.count ≤ 64 ∧ p.start < 2048 + 2048*h then
    if p.start < 2048 then some (Addr.ubCS,p.start / 256)
    else some (Addr.ubX,(p.start - 2048) / 256)
  else none

def cellValues (cell : Cell (Domain A)) (i : Nat) : Option (Payload A) := do
  let f ← parts cell
  return fun l => (f i l).map (fun tile => tile i l)

-- 完整覆盖已知向量时保持紧凑表示。其余情况只更新启用的 lane，包括首次写入。
def replace (cell : Cell (Domain A)) (i n : Nat) (v : Payload A) : Option (Cell (Domain A)) := do
  if let buffer x := cell then
    if n = 64 then
      if hv : ∀ l, (v l).isSome = true then
        return buffer (update x i (fun l => (v l).get (hv l)))
  let old ← parts cell
  return data (.pieces (fun k l =>
    if k = i ∧ l.val < n then (v l).map (fun a _ _ => a) else old k l))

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

-- 每行先读两个系数，再为每个 head 读两个向量、写两个向量。
-- 下面的编号公式只用于证明，matchesCode 在实际编译指令上核对它们。
def csId (h i : Nat) := (4*h+2)*(i/2) + i%2
def xId (h i : Nat) := (4*h+2)*(i/2/h) + (4*(i/2%h) + 2 + i%2)
def writeId (h i : Nat) := (4*h+2)*(i/2/h) + (4*(i/2%h) + 4 + i%2)

-- 从程序位置恢复证明中使用的向量下标。类别 0、1、2 分别表示 CS 读、X 读、X 写。
def label (h j : Nat) : Nat × Nat :=
  let row := j / (4*h+2)
  let slot := j % (4*h+2)
  if slot < 2 then (0,2*row + slot)
  else (if (slot-2)%4 < 2 then 1 else 2, 2*(h*row + (slot-2)/4) + slot%2)

@[simp] theorem label_cs (h i : Nat) : label h (csId h i) = (0,i) := by
  have bd : i%2 < 4*h+2 := by omega
  simp only [label,csId,Nat.mul_add_div (by omega : 4*h+2 > 0),Nat.mul_add_mod,
    Nat.div_eq_of_lt bd,Nat.mod_eq_of_lt bd,Nat.add_zero,if_pos (by omega : i%2 < 2)]
  exact Prod.ext rfl (by dsimp; omega)

theorem label_x {h : Nat} (pos : 0 < h) (i : Nat) : label h (xId h i) = (1,i) := by
  have lt := Nat.mod_lt (i/2) pos
  have bd : 4*(i/2%h)+2+i%2 < 4*h+2 := by omega
  have div := Nat.div_add_mod (i/2) h
  simp only [label,xId,Nat.mul_add_div (by omega : 4*h+2 > 0),Nat.mul_add_mod,
    Nat.div_eq_of_lt bd,Nat.mod_eq_of_lt bd,Nat.add_zero]
  split
  · omega
  · exact Prod.ext (by dsimp; split <;> omega) (by dsimp; omega)

theorem label_write {h : Nat} (pos : 0 < h) (i : Nat) : label h (writeId h i) = (2,i) := by
  have lt := Nat.mod_lt (i/2) pos
  have bd : 4*(i/2%h)+4+i%2 < 4*h+2 := by omega
  have div := Nat.div_add_mod (i/2) h
  simp only [label,writeId,Nat.mul_add_div (by omega : 4*h+2 > 0),Nat.mul_add_mod,
    Nat.div_eq_of_lt bd,Nat.mod_eq_of_lt bd,Nat.add_zero]
  split
  · omega
  · exact Prod.ext (by dsimp; split <;> omega) (by dsimp; omega)

def writesFor {V : Type} (h : Nat) (f : Nat → V) :=
  (List.range (8*h)).map (fun i => (writeId h i, f i))

def sources (h i : Nat) :=
  let lo := 2 * (i / 2)
  let c := 2 * (i / 2 / h)
  if i % 2 == 0 then
    [xId h (lo+1),csId h (c+1),xId h lo,csId h c]
  else
    [xId h (lo+1),csId h c,xId h lo,csId h (c+1)]

-- 仅在证明中展开一对输出的四个 SSA 来源。核对的是部分读记录上的函数。
def rowFunction (i : Nat) : VF.StoreFn (Payload A) :=
  let lo := 2 * (i / 2)
  let co := 2 * (i / 2 / b.heads)
  let ops := AVE.onReads (tracked b.arith)
  let x : VF.StoreFn (Payload A) := fun r => r (xId b.heads lo)
  let y : VF.StoreFn (Payload A) := fun r => r (xId b.heads (lo+1))
  let c : VF.StoreFn (Payload A) := fun r => r (csId b.heads co)
  let s : VF.StoreFn (Payload A) := fun r => r (csId b.heads (co+1))
  if i % 2 == 0 then ops.add (ops.mul y (ops.neg s)) (ops.mul x c)
  else ops.add (ops.mul y c) (ops.mul x s)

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
