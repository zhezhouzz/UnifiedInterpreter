import AccessSafety

/- 模型回归。使用实例的解码、实际队列、UB、读值和写入规则，不声称这些是硬件结果。 -/
namespace RoPE.MemoryExamples
open CoreTrace Fine

set_option maxRecDepth 4096
set_option maxHeartbeats 2000000

-- 不同原对象的两个跨度按字节相交。相邻位置和掩码关闭的尾部不算冲突。
theorem conflicts_by_byte :
    let r := ubSpan 1 (0,512) false 64 false
    let w := ubSpan 1 (1,0) true 16
    r.Conflicts w ∧ ¬ w.Covers .ub 2112 ∧ ¬ w.Covers .gm 2048 := by
  refine ⟨⟨.inr rfl,.ub,2048,⟨rfl,0,by decide,by decide,by decide⟩,
    rfl,0,by decide,by decide,by decide⟩,?_,?_⟩
  · rintro ⟨_,i,lt,_,bound⟩
    change i < 16 at lt
    change 2112 < 2048 + i*4 + 4 at bound
    omega
  · intro cover
    have h : Location.Space.gm = .ub := cover.1
    contradiction

-- 对任意旧内容和算术元素类型验证槽内更新，不局限于例子里的 VL16。
theorem lane_effect {A : Type} (cell : Cell (Domain A)) (i n k : Nat) (v : Payload A)
    {old : Pipeline.Parts (General.Block A)} (present : Pipeline.parts cell = some old) :
    (Fine.replace cell i n v).bind (fun updated => cellValues updated k) =
      some (fun l => if k = i ∧ l.val < n then v l else (old k l).map (fun t => t k l)) := by
  have pieces : cellValues (Pipeline.data (.pieces (fun a l =>
        if a = i ∧ l.val < n then (v l).map (fun x _ _ => x) else old a l))) k =
      some (fun l => if k = i ∧ l.val < n then v l else (old k l).map (fun t => t k l)) := by
    apply congrArg some
    funext l
    by_cases enabled : k = i ∧ l.val < n <;> simp [enabled]
    cases v l <;> rfl
  unfold Fine.replace
  split
  · split
    · split
      · rename_i _ _ eq _
        cases present
        apply congrArg some
        funext l
        have active := l.isLt
        by_cases same : k = i <;> simp [same,active,eq,update]
      · rw [present]; exact pieces
    · rw [present]; exact pieces
  · rw [present]; exact pieces

end RoPE.MemoryExamples
