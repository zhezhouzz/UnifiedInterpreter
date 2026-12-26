import CoreLanguage.Axiomatic.AVE

namespace RoPE
open CoreTrace

abbrev Lanes (A : Type) := Fin 64 → A
abbrev General.Block (A : Type) := Nat → Lanes A

namespace VectorCall
open General
variable {A : Type} (arith : Arithmetic A) (heads : Nat) (ops : List AVE.Instruction)

def lanes : Arithmetic (Lanes A) where
  neg x j := arith.neg (x j)
  add x y j := arith.add (x j) (y j)
  sub x y j := arith.sub (x j) (y j)
  mul x y j := arith.mul (x j) (y j)
  div x y j := arith.div (x j) (y j)

def layout : AVE.Layout where
  width := 64
  shapes := [(0, [4, 128]), (1, [4, heads, 128])]

def entry (cs x : List (Lanes A)) : AVE.State (Lanes A) where
  buffers := [(0, cs), (1, x)]

-- 循环证书使用的顺序计算。Fine.forward 和 Fine.backward 证明它与实际访存的对应关系。
def execute (cs x : List (Lanes A)) : Option (AVE.State (Lanes A)) :=
  ops.foldlM (AVE.step (lanes arith) (layout heads)) (entry cs x)

def output (cs x : Block A) : Option (List (Lanes A) × List (Nat × Nat)) := do
  let final ← execute arith heads ops ((List.range 8).map cs) ((List.range (8 * heads)).map x)
  return (← final.buffers.lookup 1, final.writes.reverse)

def writeOrder := (List.range (8 * heads)).map (1, ·)

-- 单独检查执行成功、缓冲区长度和写入地址。此处不检查任何元素的值。
def succeeds : Prop :=
  ∀ cs x : Block A,
    (output arith heads ops cs x).map (fun result => (result.1.length, result.2)) =
      some (8 * heads, writeOrder heads)

-- 只在 X 视图内取实际结果。视图之外保留原输入。
def run (success : succeeds arith heads ops) (cs x : Block A) : Block A :=
  let vectors := ((output arith heads ops cs x).get
    (by simpa using congrArg Option.isSome (success cs x))).1
  fun i => if h : i < vectors.length then vectors[i] else x i

theorem run_returns (success : succeeds arith heads ops) (cs x : Block A) :
    let y := run arith heads ops success cs x
    output arith heads ops cs x = some ((List.range (8 * heads)).map y, writeOrder heads) ∧
      ∀ i, 8 * heads ≤ i → y i = x i := by
  obtain ⟨⟨vectors, writes⟩, actual, result⟩ := Option.map_eq_some_iff.mp (success cs x)
  obtain ⟨size, order⟩ := Prod.mk.inj result
  dsimp only at size order
  simp only [run, actual, Option.get_some, Option.some.injEq, Prod.mk.injEq]
  refine ⟨⟨?_, order⟩, ?_⟩
  · apply List.ext_getElem
    · simp [size]
    · intro i hi _
      simp [hi]
  · intro i outside
    exact dif_neg (by omega)

end VectorCall
end RoPE
