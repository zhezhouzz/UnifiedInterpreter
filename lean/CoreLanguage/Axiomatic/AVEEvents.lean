import CoreLanguage.Axiomatic.VF
import CoreLanguage.Axiomatic.AVE

namespace CoreTrace.AVE
open VF

variable {V : Type}

structure Scan (V : Type) where
  registers : State V := { buffers := [] }
  -- 只为会产生内部事件的指令编号。两次扫描均按相同的程序顺序实例化。
  ordinal : Nat := 0
  loads : List (Nat × Address) := []
  stores : List (Nat × Address × V) := []
  fences : List Fence := []
  masks : List (Nat × Nat) := []
  limits : List (Nat × Nat) := []
  outside : List Nat := []
  -- 在来源扫描中保留每个算术和写回使用的通道数及来源，不把它当作顺序条件。
  uses : List (Nat × V) := []

-- 按 SSA 定义顺序解析操作数，Load 的来源或取值函数由指令编号确定。
def scan (ops : RegisterOps V) (layout : Layout) (input : Nat → V)
    (clip : Option (Nat → V → V)) (s : Scan V) (op : Instruction) : Option (Scan V) := do
  let regs := s.registers
  let j := s.ordinal
  match op with
  | ("ave.hir.vload", dst :: bank :: ids) =>
    let (start, valid) ← locate layout regs bank ids layout.width
    return { s with ordinal := j + 1, loads := (j,bank,start) :: s.loads,
                    outside := if valid then s.outside else j :: s.outside,
                    registers := defineRegister regs dst (input j) }
  | ("ave.hir.masked_store", bank :: args) =>
    let src :: mask :: indices := args.reverse | none
    guard (regs.masks.contains mask)
    let limit := s.masks.lookup mask
    let n := limit.getD layout.width
    let (start, valid) ← locate layout regs bank indices.reverse n
    let value ← registerValue regs src
    return { s with ordinal := j + 1, stores := (j,(bank,start),value) :: s.stores,
                    uses := (n,value) :: s.uses,
                    limits := if limit.isSome then (j,n) :: s.limits else s.limits,
                    outside := if valid || n == 0 then s.outside else j :: s.outside }
  -- 扩展的结构化输入 [dst,n] 表示前 n 个 lane 有效。现有 RoPE 投影使用 [dst]。
  | ("ave.hir.pge", [dst,n]) =>
    guard (n ≤ layout.width)
    return { s with masks := (dst,n) :: s.masks, registers := { regs with masks := dst :: regs.masks } }
  | ("ave.hir.membar", [mode]) =>
    let direction ← match mode with
      | 1 => some Direction.vst_vld
      | 2 => some Direction.vld_vst
      | _ => none
    let before := s.loads.map (fun p => Tag.load p.1 p.2) ++
      s.stores.map (fun p => Tag.store p.1 p.2.1)
    return { s with ordinal := j + 1, fences := ⟨j,direction,before⟩ :: s.fences }
  | _ =>
    let next ← registerStep ops regs op
    match op.1, op.2.head?, op.2.getLast? with
    | "ave.hir.vneg", some dst, some mask
    | "ave.hir.vmul", some dst, some mask
    | "ave.hir.vmula", some dst, some mask =>
      let value ← registerValue next dst
      let limit := s.masks.lookup mask
      let recording := { s with uses := (limit.getD layout.width,value) :: s.uses }
      if let some n := limit then
        let restrict ← clip
        return { recording with registers := defineRegister next dst (restrict n value) }
      return { recording with registers := next }
    | _, _, _ => return { s with registers := next }

-- D1 的基础关系。取负保留来源，二元指令合并来源，乘加还包含累加器。
def sources (layout : Layout) (ops : List Instruction) : Option (Scan (List Nat)) :=
  let merge := fun (a b : List Nat) => (a ++ b).eraseDups
  ops.foldlM (scan ⟨id, merge, merge⟩ layout (fun a => [a]) (some fun _ => id)) {}

def dependencies (layout : Layout) (ops : List Instruction) : Option Code := do
  let final ← sources layout ops
  -- 分组仅用于枚举。屏障已保存原指令位置之前的所有访存。
  let (first,rest) := final.loads.reverse.partition (·.2.1 == 0)
  return ⟨first ++ rest, final.stores.reverse, final.fences.reverse, final.limits, final.outside⟩

-- 将实际算术提升到部分读记录。只有选中的 Store 会调用它所用的寄存器函数。
def onReads (arith : Arithmetic V) : RegisterOps (StoreFn V) where
  neg x r := (x r).map arith.neg
  mul x y r := do return arith.mul (← x r) (← y r)
  add x y r := do return arith.add (← x r) (← y r)

-- 静态解码检查整段程序的 SSA、地址和掩码，此时没有读取 UB 或执行数值计算。
def storeFunctions (arith : Arithmetic V) (layout : Layout) (ops : List Instruction)
    (clip : Option (Nat → V → V) := none) : Option (List (Nat × StoreFn V)) := do
  let restrict := clip.map fun mask n (fn : StoreFn V) reads => (fn reads).map (mask n)
  let final ← ops.foldlM (scan (onReads arith) layout (fun j r => r j) restrict) {}
  return final.stores.reverse.map fun p => (p.1,p.2.2)

end CoreTrace.AVE
