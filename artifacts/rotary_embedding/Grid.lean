import CoreLanguage.Axiomatic.Events

namespace RoPE
open CoreTrace

structure Shape where
  -- B 是批次数量，S 是每个序列的位置数量，H 是每个位置的头数。
  B : Nat
  S : Nat
  H : Nat
  grid : Nat
  batch_pos : 0 < B
  tokens_pos : 0 < S
  divisible : 4 ∣ S
  heads_pos : 0 < H
  heads_max : H ≤ 16
  grid_pos : 0 < grid

namespace Shape
variable (d : Shape)

def perSeq := d.S / 4
def tiles := d.B * d.perSeq
-- 每个实例从自己的编号开始，按网格大小跨步处理 tile。
def ids (blockId : Nat) := iterations blockId d.tiles d.grid
def work (blockId : Nat) := (d.ids blockId).map Int.toNat

theorem perSeq_pos : 0 < d.perSeq := by
  have := d.tokens_pos
  have := d.divisible
  unfold perSeq
  omega

theorem tiles_pos : 0 < d.tiles := Nat.mul_pos d.batch_pos d.perSeq_pos

-- 从语义中的有符号循环区间直接推导第 k 轮的 tile 编号。
def rounds (blockId : Nat) :=
  (((d.tiles : Int) - blockId + d.grid - 1) / (d.grid : Int)).toNat

theorem round_bound (p k : Nat) :
    k < d.rounds p ↔ p + k * d.grid < d.tiles := by
  have g : 0 < (d.grid : Int) := by exact_mod_cast d.grid_pos
  rw [rounds, Int.lt_toNat, Int.lt_iff_add_one_le, Int.le_ediv_iff_mul_le g,
    Int.add_mul,Int.one_mul,← Int.natCast_mul]
  omega

theorem work_eq (p : Nat) :
    d.work p = (List.range (d.rounds p)).map (fun k => p + k * d.grid) := by
  simp [work,ids,iterations,d.grid_pos,rounds,Function.comp_def,← Int.natCast_mul,← Int.natCast_add]

theorem assigned (p : Fin d.grid) (i : Nat) :
    i ∈ d.work p ↔ i < d.tiles ∧ i % d.grid = p.val := by
  rw [work_eq]
  simp only [List.mem_map,List.mem_range,round_bound]
  constructor
  · rintro ⟨k,bound,rfl⟩
    exact ⟨bound,by rw [Nat.add_mul_mod_self_right,Nat.mod_eq_of_lt p.isLt]⟩
  · rintro ⟨lt,eq⟩
    refine ⟨i / d.grid,?_⟩
    rw [← eq,Nat.mod_add_div']
    exact ⟨lt,rfl⟩

theorem unique (i : Fin d.tiles) : ∃ p : Fin d.grid, i.val ∈ d.work p ∧
    ∀ q : Fin d.grid, i.val ∈ d.work q → q = p := by
  refine ⟨⟨i.val % d.grid,Nat.mod_lt _ d.grid_pos⟩,
    (d.assigned _ _).mpr ⟨i.isLt,rfl⟩,?_⟩
  exact fun q m => Fin.ext ((d.assigned _ _).mp m).2.symm

theorem once (p : Nat) : (d.work p).Nodup := by
  rw [work_eq]
  apply List.pairwise_map.mpr
  apply List.Pairwise.imp _ List.nodup_range
  intro j k ne eq
  exact ne (Nat.eq_of_mul_eq_mul_right d.grid_pos (Nat.add_left_cancel eq))

-- 按 batch 和序列位置计算 tile，不同 batch 复用同一张 CS 表。
def tile (batch : Fin d.B) (position : Fin d.S) :=
  position.val / 4 + batch.val * d.perSeq

theorem tile_bound (b : Fin d.B) (s : Fin d.S) : d.tile b s < d.tiles := by
  have lt : s.val / 4 < d.perSeq := by
    have := d.divisible
    unfold perSeq
    omega
  have bound := Nat.mul_le_mul_right d.perSeq b.isLt
  rw [Nat.succ_mul] at bound
  unfold tile tiles
  omega

theorem cs_tile (b : Fin d.B) (s : Fin d.S) :
    d.tile b s % d.perSeq = s.val / 4 := by
  rw [tile,Nat.add_mul_mod_self_right,Nat.mod_eq_of_lt]
  have := d.divisible
  unfold perSeq
  omega

-- 地址单位为元素。X 和 OUT 共用索引公式，CS 每个 tile 只有四行。
def xAddr (tileId row head column : Nat) :=
  tileId * (4 * d.H * 128) + (row * d.H + head) * 128 + column
def csAddr (tileId row column : Nat) :=
  (tileId % d.perSeq) * 512 + row * 128 + column

theorem split_address (t : Nat) (r : Fin 4) (h : Fin d.H) (j : Fin 128) :
    d.xAddr t r h j / (4*d.H*128) = t ∧
    d.xAddr t r h j % (4*d.H*128) = (r.val*d.H+h.val)*128+j.val := by
  have bound : (r.val*d.H+h.val)*128+j.val < 4*d.H*128 := by
    have row := Nat.mul_le_mul_right d.H r.isLt
    rw [Nat.succ_mul] at row
    omega
  rw [xAddr,Nat.add_assoc,Nat.add_comm (t * _),
    Nat.add_mul_div_right _ _ (Nat.zero_lt_of_lt bound),
    Nat.div_eq_of_lt bound,Nat.zero_add,Nat.add_mul_mod_self_right,Nat.mod_eq_of_lt bound]
  exact ⟨rfl,rfl⟩

theorem disjoint (p q : Fin d.grid) (ne : p ≠ q)
    {t u : Nat} (m : t ∈ d.work p) (n : u ∈ d.work q)
    (r r' : Fin 4) (h h' : Fin d.H) (j j' : Fin 128) :
    d.xAddr t r h j ≠ d.xAddr u r' h' j' := by
  intro eq
  have same : t = u := by
    have both := congrArg (· / (4*d.H*128)) eq
    exact (d.split_address t r h j).1.symm.trans (both.trans (d.split_address u r' h' j').1)
  subst u
  exact ne (Fin.ext (((d.assigned p _).mp m).2.symm.trans ((d.assigned q _).mp n).2))

theorem x_index (b : Fin d.B) (s : Fin d.S) (h : Fin d.H) (j : Nat) :
    d.xAddr (d.tile b s) (s.val % 4) h j =
      ((b.val*d.S+s.val)*d.H+h.val)*128+j := by
  have eq : d.tile b s * 4 + s.val % 4 = b.val*d.S+s.val := by
    rw [tile,Nat.add_mul,Nat.mul_assoc,perSeq,Nat.div_mul_cancel d.divisible]
    omega
  rw [← eq]
  simp only [xAddr,Nat.add_mul,Nat.mul_assoc,Nat.add_assoc]

theorem cs_index (b : Fin d.B) (s : Fin d.S) (j : Nat) :
    d.csAddr (d.tile b s) (s.val % 4) j = s.val*128+j := by
  rw [csAddr,cs_tile]
  omega

theorem size_eq : d.tiles * (4*d.H*128) = d.B*d.S*d.H*128 := by
  rw [tiles,perSeq,← Nat.mul_assoc,← Nat.mul_assoc, Nat.mul_assoc d.B (d.S / 4) 4,
      Nat.div_mul_cancel d.divisible]

theorem flat_bound (i : Nat) :
    i / (4*d.H*128) < d.tiles ↔ i < d.B*d.S*d.H*128 := by
  have pos := d.heads_pos
  rw [Nat.div_lt_iff_lt_mul (by omega : 0 < 4*d.H*128),size_eq]

theorem x_bound (t : Fin d.tiles) (r : Fin 4) (h : Fin d.H) (j : Fin 128) :
    d.xAddr t r h j < d.B*d.S*d.H*128 := by
  rw [← flat_bound,(d.split_address t r h j).1]
  exact t.isLt

theorem cs_bound (t : Nat) (r : Fin 4) (j : Fin 128) :
    d.csAddr t r j < d.S*128 := by
  have := Nat.mod_lt t d.perSeq_pos
  have eq : d.perSeq*4 = d.S := Nat.div_mul_cancel d.divisible
  unfold csAddr
  omega

end Shape
end RoPE
