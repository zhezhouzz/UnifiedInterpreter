import Refinement

namespace RoPE.Fine
open CoreTrace Pipeline General Location

variable {A : Type} {b : Body A} {d : Inputs (Block A)} {s : State A}
  {shape : Shape} {block : Fin shape.grid} {a : Allocator (Domain A)} {t : Trace A}

def ValidSpan (p : Span) := p.InBounds ∧ p.Permitted

-- GM 三个外部张量按不重叠布局编号。UB 与 VF 使用同一视图基址，MTE2 可写 CS。
def gmSpan (base tiles count idx : Nat) (writable write : Bool) : Span :=
  ⟨⟨.gm,base,tiles*(count*4),writable⟩,idx*(count*4),4,count,4,write,true⟩

def dmaSpans (d : Shape) (op : Nat) (tile : Int) : Option (Span × Span) :=
  let n := 512*d.H
  let k := dmaIndex d.perSeq op tile
  let total := d.tiles * (n*4)
  let x := ubView d.H 1
  let cs := { ubView d.H 0 with writable := true }
  match op with
  | Op.loadX => some (gmSpan 0 d.tiles n k false false, ⟨x,0,4,n,4,true,true⟩)
  | Op.loadCS => some (gmSpan total d.perSeq 512 k false false, ⟨cs,0,4,512,4,true,true⟩)
  | Op.store => some (⟨x,0,4,n,4,false,true⟩, gmSpan (total + d.perSeq*2048) d.tiles n k true true)
  | _ => none

-- 对应 General.xTile、csTile 和 out 的线性下标，宽度均为四字节。
theorem gm_lane (base tiles count idx vector : Nat) (lane : Fin 64) (write : Bool) :
    (gmSpan base tiles count idx write write).atLane (vector*64 + lane.val) =
      (.gm,base + (idx*count + vector*64 + lane.val)*4,4) := by
  simp [Span.atLane,Span.start,gmSpan,Nat.add_mul,Nat.mul_assoc,Nat.add_assoc]

theorem x_count (shape : Shape) : 512 * shape.H = 4 * shape.H * 128 := by omega

theorem valid_gm {i n : Nat} (lt : i < n) (base count : Nat) (write : Bool) :
    ValidSpan (gmSpan base n count i write write) := by
  have le := Nat.mul_le_mul_right (count*4) (show i+1 ≤ n from lt)
  rw [Nat.succ_mul] at le
  simp [ValidSpan,gmSpan,Span.InBounds,Span.Permitted]
  omega

theorem valid_dma {op : Nat} {tile : Int} (lt : tile.toNat < shape.tiles)
    (kind : op = Op.loadX ∨ op = Op.loadCS ∨ op = Op.store) :
    ∃ r w, dmaSpans shape op tile = some (r,w) ∧ ValidSpan r ∧ ValidSpan w := by
  rcases kind with rfl|rfl|rfl
  · refine ⟨_,_,rfl,valid_gm lt _ _ _,?_⟩
    simp [ValidSpan,ubView,Span.InBounds,Span.Permitted]; omega
  · refine ⟨_,_,rfl,valid_gm (Nat.mod_lt _ shape.perSeq_pos) _ _ _,?_⟩
    simp [ValidSpan,ubView,Span.InBounds,Span.Permitted]
  · refine ⟨_,_,rfl,?_,valid_gm lt _ _ _⟩
    simp [ValidSpan,ubView,Span.InBounds,Span.Permitted]; omega

end RoPE.Fine
