import Refinement

namespace RoPE.Fine
open CoreTrace Pipeline General Location

variable {A : Type} {b : Body A} {d : Inputs (Block A)} {s : State A}
  {shape : Shape} {block : Fin shape.grid} {a : Allocator (Domain A)} {t : Trace A}

-- 检查原对象与程序权限，独立于 slot 和实际读写。未对齐等域外尝试也有跨度。
def vectorSpan (b : Body A) (t : VF.Tag) : Option Span :=
  let code := (function b).code
  let valid := !code.outside.contains t.index
  match t with
  | .load _ addr => some (ubSpan b.heads addr false 64 valid)
  | .store j addr => some (ubSpan b.heads addr true ((code.limits.lookup j).getD 64) valid)
  | .membar .. => none

def ValidSpan (p : Span) := p.InBounds ∧ p.Permitted

def UsesInitialized (b : Body A) (s : State A) (c : VF.Call (Domain A)) (j n : Nat) :=
  ∀ src, (function b).code.depends src j →
    ∃ v, (s.frames c.id).reads src = some v ∧ initialized n v

def SafePayload (b : Body A) (tag : VF.Tag) (count : Nat) (v : Payload A) :=
  match tag with
  | .load j _ => InitializedUse b j v
  | .store .. => initialized count v
  | .membar .. => True

def VectorSafe (b : Body A) (h : Hardware (Domain A)) (s : State A) :=
  ∀ c tag, VF.Attempt (machine b) h [0] s (.internal c tag none) →
    ∃ p, vectorSpan b tag = some p ∧ ValidSpan p ∧
      (p.write = true → UsesInitialized b s c tag.index p.count) ∧
      ∃ v, SafePayload b tag p.count v ∧ VF.step (machine b) h [0] s (.internal c tag (some v))

theorem known_valid (v : Lanes A) (n : Nat) : initialized n (known v) := fun _ _ => rfl

theorem known_use (b : Body A) (j : Nat) (v : Lanes A) : InitializedUse b j (known v) := by
  have dec := b.decoded
  cases eq : AVE.sources (VectorCall.layout b.heads) b.ops with
  | none => simp [AVE.dependencies,eq] at dec
  | some scan => exact ⟨scan,eq,fun n _ _ _ => known_valid v n⟩

theorem valid_load (ok : Correct b d.vf) {p : Nat × VF.Address} (hp : p ∈ loads b.heads) :
    vectorSpan b (.load p.1 p.2) = some (ubSpan b.heads p.2 false) ∧
    ValidSpan (ubSpan b.heads p.2 false) := by
  constructor
  · simp [vectorSpan,code_eq ok,pattern]
  · simp only [loads,List.mem_append,List.mem_map,List.mem_range] at hp
    rcases hp with ⟨i,hi,rfl⟩|⟨i,hi,rfl⟩ <;>
      simp [ValidSpan,Span.InBounds,Span.Permitted,ubSpan,ubView] <;> omega

theorem vector_safe (ok : Correct b d.vf) (legal : Legal b d shape block a t) :
    VectorSafe b (fineHW d) (walk b d (VF.start (image d)) t) := by
  let u := walk b d (VF.start (image d)) t
  intro c tag attempt
  obtain ⟨⟨stream,n⟩,item⟩ := c
  obtain ⟨ctl,sync,dep⟩ := attempt
  obtain ⟨f,bound,pending,unique,member,fresh⟩ := ctl
  obtain ⟨rfl,rfl,rfl⟩ := resolve_iff.mp bound
  obtain ⟨cs,x,inv⟩ := (verified ok legal).vfReady n sync.1
  rcases (tag_iff ok tag).mp member with ⟨p,hp,rfl⟩|⟨i,hi,rfl⟩
  · obtain ⟨span,valid⟩ := valid_load ok hp
    exact ⟨_,span,valid,by intro eq; contradiction,_,known_use b _ _,
      ⟨_,bound,pending,unique,member,fresh⟩,sync,⟨rfl,inv.read_old ok hp fresh⟩,dep,trivial⟩
  · let j := writeId b.heads i
    have ready : ∀ src, (function b).code.depends src j → (frame u n).seen src := dep _ bound
    have data := (inv.correct_store ok hi ready).2
    obtain ⟨y,eq,_⟩ := inv.memory
    refine ⟨ubSpan b.heads (1,i*64) true,?_,?_,?_,known (d.vf cs x i),known_valid _ _,
      ⟨_,bound,pending,unique,member,fresh⟩,sync,⟨_,rfl,?_⟩,dep,data⟩
    · simp [vectorSpan,code_eq ok,pattern]
    · simp [ValidSpan,Span.InBounds,Span.Permitted,ubSpan,ubView]; omega
    · intro _ src edge
      obtain ⟨p,hp,rfl⟩ := source_load ok hi edge
      exact ⟨_,inv.recorded p hp (ready _ edge),known_valid _ _⟩
    · change ((function b).commit _ _ _ _).isSome = true
      rw [commit_x ok hi eq]
      rfl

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

-- 用来源序号回到真实发射计划，不假定参数、目的 bank 或 tile 下标正确。
variable {op p j : Nat} {args : List (Value (Domain A))} {r w : List Nat}

def DMAItem (p : Nat) (i : Item (Domain A)) (tile : Int) :=
  (p = Pipe.mte2 ∧ i = loadX tile) ∨ (p = Pipe.mte2 ∧ i = loadCS tile) ∨
    (p = Pipe.mte3 ∧ i = store tile)

theorem dma_origin (legal : Legal b d shape block a t)
    (syn : VF.sync (machine b) (fineHW d) [0] (walk b d (VF.start (image d)) t)
      (.outer (done p j (.operation op args r w) []))) (ne : op ≠ Op.rotate) :
    ∃ tile ∈ shape.ids block, DMAItem p (Item.operation op args r w : Item (Domain A)) tile := by
  obtain ⟨n,act,_,get,arr⟩ := VF.done_source _ _ [0] (image d) t syn
  have plan0 : is_prefix (issued_by 0 (VF.project t))
      (control_plan (fineHW d) a 0 (cmd shape block) (env 0)).1 :=
    ((VF.legal_iff ..).mp legal).1.1 _ (.head _)
  rw [show fineHW d = hardware (Tile := Block A) (dma d.perSeq) from rfl,plan] at plan0
  obtain ⟨rest,pr⟩ := plan0
  dsimp only at pr
  have mem : act ∈ actions (Tile := Block A) (shape.ids block) := by
    rw [pr]
    exact List.mem_append_left _ (List.mem_of_getElem? get)
  cases act with
  | submit dest item =>
    simp [arrival] at arr
    obtain ⟨rfl,rfl⟩ := arr
    simp [actions,put,take,List.mem_flatMap] at mem
    obtain ⟨tile,lt,inside⟩ := mem
    refine ⟨tile,lt,?_⟩
    simp [turn,put,take,vec,ne,DMAItem] at inside ⊢
    exact inside
  | fence => simp [arrival] at arr
  | _ => simp [arrival] at arr

private def dmaCalc (d : Inputs (Block A)) : Calculator (fineHW d) where
  audit _ := true
  access _ addr := decide (addr < 5)
  compute _ _ := dma d.perSeq
  access_iff _ _ := decide_eq_true_iff
  compute_iff _ _ _ _ _ _ := Iff.rfl

-- 每个已获准尝试的搬运在当前状态确实有一次完成，源已初始化，目的已分配。
theorem dma_effect (tile : Int) (kind : DMAItem p (Item.operation op args r w : Item (Domain A)) tile)
    (ready : prepared s.obs op = true)
    (syn : VF.sync (machine b) (fineHW d) [0] s (.outer (done p j (.operation op args r w) []))) :
    ∃ delta, legalStep b d s (.outer (done p j (.operation op args r w) delta)) := by
  have effect : ∃ delta, memory_law (fineHW d) s.obs (done p j (.operation op args r w) delta) := by
    simp only [DMAItem,loadX,loadCS,store,Item.operation.injEq] at kind
    rcases kind with ⟨rfl,rfl,rfl,rfl,rfl⟩|⟨rfl,rfl,rfl,rfl,rfl⟩|⟨rfl,rfl,rfl,rfl,rfl⟩
    all_goals
      simp only [prepared] at ready
      split at ready
      · simp only [← Completion.effect_iff (dmaCalc d),← Option.isSome_iff_exists]
        simp only [Completion.effect,dmaCalc,snapshot,traverse,sample]
        simp_all [Addr.ubX,Addr.ubCS,Addr.inputX,Addr.inputCS,Addr.output,dma]
      · contradiction
  obtain ⟨delta,access,compute⟩ := effect
  refine ⟨delta,?_,?_,fun _ => access,trivial,fun _ => compute⟩
  · intro retire
    have ne : p ≠ Pipe.vec := by rcases kind with h|h|h <;> rw [h.1] <;> decide
    simp [VF.retiring,machine,ne] at retire
  · exact syn

def DMASafe (b : Body A) (shape : Shape) (s : State A) :=
  let h := runtime A shape.perSeq
  ∀ p j op args r w, op ≠ Op.rotate →
    VF.sync (machine b) h [0] s (.outer (done p j (.operation op args r w) [])) →
    prepared s.obs op = true ∧
    (∃ tile : Int, args = [.int tile] ∧ 0 ≤ tile ∧ tile.toNat < shape.tiles ∧
      ∃ src dst, dmaSpans shape op tile = some (src,dst) ∧ ValidSpan src ∧ ValidSpan dst) ∧
    ∃ delta, VF.step (machine b) h [0] s (.outer (done p j (.operation op args r w) delta))

def AccessSafe (b : Body A) (shape : Shape) (s : State A) :=
  VectorSafe b (runtime A shape.perSeq) s ∧ DMASafe b shape s

-- 对每个合法前缀量化，既不要求已经终止，也不要求该次访问成功或提供正确结果。
theorem access_safe (ok : Correct b d.vf) (legal : Legal b d shape block a t)
    (stride : d.perSeq = shape.perSeq) :
    AccessSafe b shape (walk b d (VF.start (image d)) t) := by
  unfold AccessSafe DMASafe
  rw [← stride]
  refine ⟨vector_safe ok legal,?_⟩
  intro h pipe pos opcode operands reads writes ne syn
  obtain ⟨tile,mem,kind⟩ := dma_origin legal syn ne
  have nonneg : 0 ≤ tile := by
    obtain ⟨i,_,rfl⟩ := List.mem_map.mp mem
    exact Int.add_nonneg (Int.natCast_nonneg _) (Int.mul_nonneg (Int.natCast_nonneg _) (Int.natCast_nonneg _))
  have bound := ((shape.assigned block tile.toNat).mp (List.mem_map.mpr ⟨tile,mem,rfl⟩)).1
  have np : pipe ≠ Pipe.vec := by rcases kind with h|h|h <;> rw [h.1] <;> decide
  have ready := (verified ok legal).dmaReady _ _ _ _ _ _ syn np
  refine ⟨ready,⟨tile,?_,nonneg,bound,valid_dma bound ?_⟩,dma_effect tile kind ready syn⟩
  all_goals simp [DMAItem,loadX,loadCS,store] at kind; grind

theorem grid_access_safe {vf : Block A → Block A → Block A} {X CS : Nat → A}
    {traces : Traces shape A} (ok : Correct b vf)
    (legal : (Run b shape X CS).Launch traces) (i : Fin shape.grid) :
    AccessSafe b shape (VF.history (machine b) (runtime A shape.perSeq) [0]
      (VF.start (Run b shape X CS).memory) (traces i)) :=
  access_safe (d := inputs vf shape X CS) (block := i) (a := alloc)
    (t := traces i) ok (legal i) rfl

end RoPE.Fine
