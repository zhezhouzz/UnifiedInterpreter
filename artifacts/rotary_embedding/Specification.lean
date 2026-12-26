import Grid
import CoreLanguage.Axiomatic.Arithmetic

namespace RoPE.General
open CoreTrace

-- OUT 按元素地址读取。缺失的输出不能满足任何一个等式。
variable {A : Type} (arith : Arithmetic A) (shape : Shape) (X CS : Nat → A)

def Spec (out : Nat → Option A) : Prop :=
  ∀ (batch : Fin shape.B) (position : Fin shape.S) (head : Fin shape.H) (lane : Fin 64),
    let base := ((batch.val * shape.S + position.val) * shape.H + head.val) * 128
    let low := X (base + lane.val)
    let high := X (base + (lane.val + 64))
    let cosine := CS (position.val * 128 + lane.val)
    let sine := CS (position.val * 128 + (lane.val + 64))
    out (base + lane.val) =
      some (arith.sub (arith.mul low cosine) (arith.mul high sine)) ∧
    out (base + (lane.val + 64)) =
      some (arith.add (arith.mul high cosine) (arith.mul low sine))

-- 保留 vneg、vmul、vmula 的运算次序，适用于任意算术模型。
def InstructionSpec (out : Nat → Option A) : Prop :=
  ∀ (batch : Fin shape.B) (position : Fin shape.S) (head : Fin shape.H) (lane : Fin 64),
    let base := ((batch.val * shape.S + position.val) * shape.H + head.val) * 128
    let low := X (base + lane.val)
    let high := X (base + (lane.val + 64))
    let cosine := CS (position.val * 128 + lane.val)
    let sine := CS (position.val * 128 + (lane.val + 64))
    out (base + lane.val) =
      some (arith.add (arith.mul high (arith.neg sine)) (arith.mul low cosine)) ∧
    out (base + (lane.val + 64)) =
      some (arith.add (arith.mul high cosine) (arith.mul low sine))

theorem low_eq_sub (low high cosine sine : Rat) :
    high * (-sine) + low * cosine = low * cosine - high * sine := by
  rw [Rat.mul_neg, Rat.add_comm, Rat.sub_eq_add_neg]

open Arithmetic in
theorem instruction_implies_spec (X CS : Nat → Rat) {out : Nat → Option Rat}
    (result : InstructionSpec rational shape X CS out) : Spec rational shape X CS out := by
  intro batch position head lane
  have pair := result batch position head lane
  exact ⟨pair.1.trans (congrArg some (low_eq_sub _ _ _ _)), pair.2⟩

end RoPE.General
