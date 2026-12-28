import CoreLanguage.Axiomatic.VF
import CoreLanguage.Axiomatic.AVE

namespace CoreTrace.AVE
open VF

-- 每个寄存器存储具体数值或尚未就绪。算术只在所有操作数就绪后给出值。
variable {V : Type}

def binary (f : V → V → V) (a b : Option V) : Option V := do
  return f (← a) (← b)

def partialArithmetic (arith : Arithmetic V) : Arithmetic (Option V) where
  neg := Option.map arith.neg
  add := binary arith.add
  sub := binary arith.sub
  mul := binary arith.mul
  div := binary arith.div

structure Effects (V : Type) where
  reads : List Address
  stores : List (Address × Option V)
  fences : List Fence

-- 分组仅用于枚举。屏障已保存原指令位置之前的所有访存。
def Effects.code (e : Effects V) : Code :=
  let loads := e.reads.map Tag.load
  let stores := e.stores.map (fun p => Tag.store p.1)
  ⟨loads ++ stores, e.fences⟩

structure Scan (V : Type) where
  registers : State (Option V) := { buffers := [] }
  loads : List Address := []
  stores : List (Address × Option V) := []
  fences : List Fence := []

def scan (arith : Arithmetic V) (layout : Layout) (samples : Samples V)
    (s : Scan V) (op : Instruction) : Option (Scan V) := do
  let regs := s.registers
  match op with
  | ("ave.hir.vload", dst :: bank :: ids) =>
    let addr := (bank, ← address layout regs bank ids)
    return { s with loads := addr :: s.loads,
                    registers := defineRegister regs dst (samples addr) }
  | ("ave.hir.masked_store", bank :: args) =>
    let src :: mask :: indices := args.reverse | none
    guard (regs.masks.contains mask)
    let addr := (bank, ← address layout regs bank indices.reverse)
    return { s with stores := (addr, ← registerValue regs src) :: s.stores }
  | ("ave.hir.membar", [mode]) =>
    let direction ← match mode with
      | 1 => some Direction.vst_vld
      | 2 => some Direction.vld_vst
      | _ => none
    let before := s.loads.map Tag.load ++ s.stores.map (fun p => Tag.store p.1)
    return { s with fences := ⟨direction,before,s.fences.length⟩ :: s.fences }
  | _ => return { s with registers := ← step (partialArithmetic arith) layout regs op }

def effects (arith : Arithmetic V) (layout : Layout) (ops : List Instruction)
    (samples : Samples V) : Option (Effects V) := do
  let final ← ops.foldlM (scan arith layout samples) {}
  let (first,rest) := final.loads.reverse.partition (·.1 == 0)
  return ⟨first ++ rest, final.stores.reverse, final.fences.reverse⟩

-- 将实际算术提升到部分读记录。只有选中的 Store 会调用它所用的寄存器函数。
def onReads (arith : Arithmetic V) : RegisterOps (StoreFn V) where
  neg x r := (x r).map arith.neg
  mul x y r := do return arith.mul (← x r) (← y r)
  add x y r := do return arith.add (← x r) (← y r)

end CoreTrace.AVE
