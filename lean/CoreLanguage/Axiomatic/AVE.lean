import CoreLanguage.Axiomatic.Syntax
import CoreLanguage.Axiomatic.Arithmetic

namespace CoreTrace.AVE

-- 指令名和 SSA 编号列表。向量值的类型由调用方指定，顺序参考解释器只处理 ALL。
abbrev Instruction := String × List Nat

structure Layout where
  -- 单次读写的元素数量，以及各缓冲区编号对应的形状。
  width : Nat
  shapes : List (Nat × List Nat)

structure State (α : Type) where
  indices : List (Nat × Nat) := []
  masks : List Nat := []
  regs : List (Nat × α) := []
  buffers : List (Nat × List α)
  writes : List (Nat × Nat) := []

variable {α : Type}

-- 解码保留行主序元素偏移和各维是否越界。形状与坐标的秩不匹配才无法定位。
def offset (width rowOffset : Nat) : List Nat → List Nat → Option (Nat × Bool)
  | [size], [index] => some (rowOffset * size + index, decide (index + width ≤ size))
  | size :: shape, index :: indices => do
    let (start, valid) ← offset width (rowOffset * size + index) shape indices
    return (start, decide (index < size) && valid)
  | _, _ => none

def locate (layout : Layout) (state : State α) (bufferId : Nat) (indexIds : List Nat)
    (count : Nat) : Option (Nat × Bool) := do
  let shape ← layout.shapes.lookup bufferId
  let coordinates ← traverse (fun id => state.indices.lookup id) indexIds
  offset count 0 shape coordinates

-- 列表形式的顺序参考计算只支持视图内完整向量。事件解码直接使用 locate。
def address (layout : Layout) (state : State α) (bufferId : Nat) (indexIds : List Nat) :
    Option Nat := do
  let (start, valid) ← locate layout state bufferId indexIds layout.width
  guard (valid && layout.width > 0 && start % layout.width == 0)
  return start / layout.width

/-- 新定义写入列表头部。每次使用读取当前状态中最近一次定义的寄存器值。 -/
def registerValue (state : State α) (id : Nat) := state.regs.lookup id

def defineRegister (state : State α) (dst : Nat) (value : α) :=
  { state with regs := (dst, value) :: state.regs }

theorem register_use (state : State α) (dst id : Nat) (value : α) :
    registerValue (defineRegister state dst value) id =
      if id = dst then some value else registerValue state id := by
  by_cases same : id = dst <;> simp [registerValue, defineRegister, List.lookup, same]
  rw [show (id == dst) = false by simp [same]]

-- 共享 SSA 操作数、掩码和定义位置。寄存器中可以保存数值或来源 Load 的指令编号集合。
structure RegisterOps (α : Type) where
  neg : α → α
  mul : α → α → α
  add : α → α → α

def numerical (arith : Arithmetic α) : RegisterOps α :=
  ⟨arith.neg, arith.mul, arith.add⟩

def registerStep (ops : RegisterOps α) (state : State α) (op : Instruction) :
    Option (State α) := do
  let put := defineRegister state
  let reg := registerValue state
  match op with
  | ("arith.constant", [dst, value]) =>
    return { state with indices := (dst, value) :: state.indices }
  | ("ave.hir.pge", [dst]) =>
    return { state with masks := dst :: state.masks }
  | ("ave.hir.vneg", [dst, src, mask]) =>
    guard (state.masks.contains mask)
    return put dst (ops.neg (← reg src))
  | ("ave.hir.vmul", [dst, left, right, mask]) =>
    guard (state.masks.contains mask)
    return put dst (ops.mul (← reg left) (← reg right))
  | ("ave.hir.vmula", [dst, acc, left, right, mask]) =>
    guard (state.masks.contains mask)
    return put dst (ops.add (← reg acc) (ops.mul (← reg left) (← reg right)))
  | _ => none

def step (arith : Arithmetic α) (layout : Layout) (state : State α) (op : Instruction) :
    Option (State α) := do
  match op with
  | ("ave.hir.vload", dst :: bufferId :: indices) =>
    let data ← state.buffers.lookup bufferId
    let vector ← address layout state bufferId indices
    return defineRegister state dst (← data[vector]?)
  | ("ave.hir.masked_store", bufferId :: args) =>
    let src :: mask :: reversedIndices := args.reverse | none
    guard (state.masks.contains mask)
    let vector ← address layout state bufferId reversedIndices.reverse
    let data ← state.buffers.lookup bufferId
    guard (vector < data.length)
    let updated := data.set vector (← registerValue state src)
    return { state with
      buffers := (bufferId, updated) :: state.buffers
      writes := (bufferId, vector) :: state.writes }
  | _ => registerStep (numerical arith) state op

end CoreTrace.AVE
