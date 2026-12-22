import CoreLanguage.Axiomatic.Serial

namespace CoreTrace.AVE

-- 每个向量值描述任意一个通道。此处的指令均逐通道计算，掩码为 ALL。
abbrev Instruction := String × List Nat

structure Layout where
  width : Nat
  shapes : List (Nat × List Nat)

structure State (α : Type) where
  indices : List (Nat × Nat) := []
  masks : List Nat := []
  regs : List (Nat × α) := []
  buffers : List (Nat × List α)
  writes : List (Nat × Nat) := []

variable {α : Type} [Neg α] [Mul α] [Add α]

-- 按行主序计算连续视图的偏移，检查每个维度和末尾向量的范围。
def offset (width acc : Nat) : List Nat → List Nat → Option Nat
  | [d], [i] => if i + width ≤ d then some (acc*d + i) else none
  | d::ds, i::is => if i < d then offset width (acc*d+i) ds is else none
  | _, _ => none

def address (l : Layout) (m : State α) (buf : Nat) (ids : List Nat) : Option Nat := do
  let shape ← l.shapes.lookup buf
  let coords ← traverse (fun id => m.indices.lookup id) ids
  let k ← offset l.width 0 shape coords
  guard (l.width > 0 && k % l.width == 0)
  return k / l.width

def step (l : Layout) (m : State α) (op : Instruction) : Option (State α) := do
  let put := fun dst v => { m with regs := (dst,v) :: m.regs }
  match op with
  | ("arith.constant", [dst,n]) => return { m with indices := (dst,n) :: m.indices }
  | ("ave.hir.pge", [dst]) => return { m with masks := dst :: m.masks }
  | ("ave.hir.vload", dst::buf::ids) =>
    let data ← m.buffers.lookup buf
    return put dst (← data[← address l m buf ids]?)
  | ("ave.hir.vneg", [dst,a,p]) =>
    guard (m.masks.contains p)
    return put dst (-(← m.regs.lookup a))
  | ("ave.hir.vmul", [dst,a,b,p]) =>
    guard (m.masks.contains p)
    return put dst ((← m.regs.lookup a) * (← m.regs.lookup b))
  | ("ave.hir.vmula", [dst,a,b,c,p]) =>
    guard (m.masks.contains p)
    return put dst ((← m.regs.lookup a) + (← m.regs.lookup b) * (← m.regs.lookup c))
  | ("ave.hir.masked_store", buf::args) =>
    let src::p::revIds := args.reverse | none
    guard (m.masks.contains p)
    let i ← address l m buf revIds.reverse
    let data ← m.buffers.lookup buf
    guard (i < data.length)
    let updated := data.set i (← m.regs.lookup src)
    return { m with buffers := (buf,updated) :: m.buffers, writes := (buf,i) :: m.writes }
  | _ => none

def call (l : Layout) (ops : List Instruction) (a b : State α) :=
  Serial.call (step l) ops a b

theorem call_iff (l : Layout) (ops : List Instruction) (a b : State α) :
    call l ops a b ↔ ops.foldlM (step l) a = some b := Serial.call_iff _ _ _ _

end CoreTrace.AVE
