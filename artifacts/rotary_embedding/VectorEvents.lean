import General
import CoreLanguage.Axiomatic.AVEEvents

namespace RoPE.Fine
open CoreTrace Pipeline General

abbrev Domain (A : Type) := D (Block A)
abbrev Outer (A : Type) := CoreTrace.Event (Domain A)
-- 外层 Option 表示事件或访问是否存在；内层 none 表示未初始化，不是某个固定数。
abbrev Payload (A : Type) := Lanes (Option A)
abbrev State (A : Type) := VF.State (Domain A) (Payload A)
abbrev Event (A : Type) := VF.Event (Domain A) (Payload A)
abbrev Trace (A : Type) := List (Event A)
abbrev Traces (shape : Shape) (A : Type) := Fin shape.grid → Trace A

variable {A : Type}

structure Body (A : Type) where
  arith : Arithmetic A
  heads : Nat
  ops : List AVE.Instruction
  decoded : (AVE.dependencies (VectorCall.layout heads) ops).isSome = true

def known (v : Lanes A) : Payload A := fun i => some (v i)

def initialized (n : Nat) (v : Payload A) := ∀ i : Fin 64, i.val < n → (v i).isSome = true

-- 这是安全检查用的静态使用范围，未启用的通道不会造成读取错误。
def InitializedUse (b : Body A) (j : Nat) (v : Payload A) :=
  ∃ scan, AVE.sources (VectorCall.layout b.heads) b.ops = some scan ∧
    ∀ n deps, (n,deps) ∈ scan.uses → j ∈ deps → initialized n v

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

def read (h : Nat) (mem : Memory (Domain A)) (a : VF.Address) : Option (Payload A) := do
  let (bank,i) ← slot h (ubSpan h a false)
  cellValues (← mem bank) i

-- 完整覆盖已知向量时保持紧凑表示。其余情况只更新启用的 lane，包括首次写入。
def replace (cell : Cell (Domain A)) (i n : Nat) (v : Payload A) : Option (Cell (Domain A)) := do
  if let buffer x := cell then
    if n = 64 then
      if hv : ∀ l, (v l).isSome = true then
        return buffer (update x i (fun l => (v l).get (hv l)))
  let old ← parts cell
  return data (.pieces (fun k l =>
    if k = i ∧ l.val < n then (v l).map (fun a _ _ => a) else old k l))

def write (h : Nat) (mem : Memory (Domain A)) (limit : Option Nat) (a : VF.Address)
    (v : Payload A) : Option (Memory (Domain A)) := do
  let n := limit.getD 64
  if n = 0 then return mem
  let (bank,i) ← slot h (ubSpan h a true n)
  let cell ← replace (← mem bank) i n v
  return update mem bank (some cell)

def function (b : Body A) : VF.Function (Domain A) (Payload A) where
  code := (AVE.dependencies (VectorCall.layout b.heads) b.ops).get b.decoded
  read := read b.heads
  write := write b.heads
  stores := AVE.storeFunctions (tracked b.arith) (VectorCall.layout b.heads) b.ops (some restrict)

def machine (b : Body A) : VF.Machine (Domain A) (Payload A) where
  pipe _ := Pipe.vec
  resolve
    | 0, Op.rotate, [], [Addr.ubCS,Addr.ubX], [Addr.ubX] => some (function b)
    | _, _, _, _, _ => none

def call (n : Nat) : VF.Call (Domain A) := ⟨⟨0,n⟩,vec⟩

theorem resolve_iff {b : Body A} {u i f} :
    VF.body (machine b) u i = some f ↔ u = 0 ∧ i = vec ∧ f = function b := by
  cases i with
  | operation op args r w =>
    simp only [VF.body,machine,vec,Item.operation.injEq]
    split <;> simp_all [Op.rotate,Addr.ubCS,Addr.ubX] <;> grind
  | _ => simp [VF.body,vec]

def runtime (A : Type) (perSeq : Nat) := hardware (Tile := Block A) (dma perSeq)

def execution (b : Body A) (shape : Shape) (X CS : Nat → A)
    (program : Fin shape.grid → Program (Domain A)) : VF.GridExecution (Domain A) (Payload A) shape.grid where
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

def loads (h : Nat) : List (Nat × VF.Address) :=
  (List.range 8).map (fun i => (csId h i,0,i*64)) ++
    (List.range (8*h)).map (fun i => (xId h i,1,i*64))

def writesFor {V : Type} (h : Nat) (f : Nat → V) :=
  (List.range (8*h)).map (fun i => (writeId h i, f i))

def sources (h i : Nat) :=
  let lo := 2 * (i / 2)
  let c := 2 * (i / 2 / h)
  if i % 2 == 0 then
    [xId h (lo+1),csId h (c+1),xId h lo,csId h c]
  else
    [xId h (lo+1),csId h c,xId h lo,csId h (c+1)]

def pattern (h : Nat) : VF.Code :=
  ⟨loads h, writesFor h (fun i => ((1,i*64),sources h i)), [], [], []⟩

def matchesCode :=
  AVE.dependencies (VectorCall.layout b.heads) b.ops = some (pattern b.heads)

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

def matchesValues :=
  AVE.storeFunctions (tracked b.arith) (VectorCall.layout b.heads) b.ops (some restrict) =
    some (writesFor b.heads (rowFunction b))

structure Correct (vf : Block A → Block A → Block A) : Prop where
  code : matchesCode b
  values : matchesValues b
  positive : 0 < b.heads
  inside : ∀ cs x i, i < 8*b.heads → vf cs x i = vectorResult b.arith b.heads cs x i
  outside : ∀ cs x i, 8*b.heads ≤ i → vf cs x i = x i

variable {b} {vf : Block A → Block A → Block A}

theorem code_eq (ok : Correct b vf) : (function b).code = pattern b.heads :=
  Option.some.inj ((Option.some_get b.decoded).trans ok.code)

theorem unique (ok : Correct b vf) : (function b).code.distinct := by
  have pull (xs : List Nat) (nd : (xs.map (label b.heads)).Nodup) : xs.Nodup := by
    induction xs with
    | nil => simp
    | cons x l ih =>
      simp only [List.map_cons,List.nodup_cons] at nd
      exact List.nodup_cons.mpr ⟨fun m => nd.1 (List.mem_map.mpr ⟨_,m,rfl⟩),ih nd.2⟩
  rw [VF.Code.distinct,code_eq ok]
  apply pull
  simp [VF.Code.tags,VF.Tag.index,pattern,writesFor,loads,List.nodup_append,Function.comp_def,
    label_x ok.positive,label_write ok.positive]
  simp [List.Nodup,List.pairwise_map]
  exact ⟨List.nodup_range,List.nodup_range,by grind⟩

theorem tag_iff (ok : Correct b vf) (t : VF.Tag) :
    t ∈ (function b).code.tags ↔ (∃ p ∈ loads b.heads, t = .load p.1 p.2) ∨
      ∃ i < 8*b.heads, t = .store (writeId b.heads i) (1,i*64) := by
  simp [code_eq ok,VF.Code.tags,pattern,writesFor,Function.comp_def,eq_comm]

theorem lookup_writes {V : Type} (f : Nat → V) {h i : Nat} (pos : 0 < h) (bound : i < 8*h) :
    (writesFor h f).lookup (writeId h i) = some (f i) := by
  have lookup (xs : List Nat) (mem : i ∈ xs) :
      (xs.map (fun j => (writeId h j,f j))).lookup (writeId h i) = some (f i) := by
    induction xs with
    | nil => contradiction
    | cons j xs ih =>
      by_cases eq : writeId h i = writeId h j
      · have same : i = j := by simpa [label_write pos] using congrArg (label h) eq
        subst j; simp
      · simp only [List.map_cons,List.lookup,beq_eq_false_iff_ne.mpr eq]
        exact ih ((List.mem_cons.mp mem).resolve_left (fun e => eq (e ▸ rfl)))
  exact lookup _ (List.mem_range.mpr bound)

theorem dependency_iff (ok : Correct b vf) {i : Nat} (bound : i < 8*b.heads) (a : Nat) :
    (function b).code.depends a (writeId b.heads i) ↔
      let lo := 2 * (i / 2)
      let c := 2 * (i / 2 / b.heads)
      a = xId b.heads lo ∨ a = xId b.heads (lo+1) ∨
      a = csId b.heads c ∨ a = csId b.heads (c+1) := by
  simp only [VF.Code.depends,code_eq ok,pattern,lookup_writes _ ok.positive bound,
    Option.some.injEq,Prod.mk.injEq,sources]
  split <;> simp <;> grind

theorem store_value (ok : Correct b vf) (reads : VF.Reads (Payload A)) {i : Nat}
    (bound : i < 8*b.heads) :
    (function b).evalStore (writeId b.heads i) reads =
      rowFunction b i (fun j => if j ∈ sources b.heads i then reads j else none) := by
  have values : (function b).stores = some (writesFor b.heads (rowFunction b)) := ok.values
  simp [VF.Function.evalStore,code_eq ok,values,pattern,lookup_writes _ ok.positive bound]

end RoPE.Fine
