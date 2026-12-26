import VectorEvents

namespace RoPE.Fine
open CoreTrace Pipeline General

variable {A : Type} {b : Body A} {vf : Block A → Block A → Block A}
  {cs x : Block A} {s : State A}

def original (cs x : Block A) (a : VF.Address) :=
  if a.1 = 0 then cs a.2 else x a.2

-- 未写入的 X 仍为入口值。已写入的向量必定先被读过，寄存器继续保存其旧值。
structure Consistent (b : Body A) (vf : Block A → Block A → Block A)
    (cs x : Block A) (s : State A) : Prop where
  coeff : s.obs.contents Addr.ubCS = some (buffer cs)
  sampled : ∀ a v, s.samples a = some v → s.seen (.load a) ∧ v = original cs x a
  present : ∀ a, s.seen (.load a) → s.samples a = some (original cs x a)
  changed : ∀ i, s.seen (.store (1,i)) → s.seen (.load (1,i)) ∧ i < 8*b.heads
  memory : ∃ y, s.obs.contents Addr.ubX = some (buffer y) ∧
    ∀ i, (s.seen (.store (1,i)) → y i = vf cs x i) ∧ (¬ s.seen (.store (1,i)) → y i = x i)

theorem Consistent.initial {o : Obs (Block A)} {epoch : Nat}
    (hc : o.contents Addr.ubCS = some (buffer cs)) (hx : o.contents Addr.ubX = some (buffer x)) :
    Consistent b vf cs x { obs := o, epoch } :=
  ⟨hc,by simp,by simp,by simp,x,hx,by simp⟩

theorem Consistent.read_old (inv : Consistent b vf cs x s)
    {a : VF.Address} (valid : a ∈ loads b.heads) (fresh : ¬ s.seen (.load a)) :
    read s.obs.contents a = some (original cs x a) := by
  simp only [loads, List.mem_append, List.mem_map] at valid
  rcases valid with ⟨i,_,rfl⟩ | ⟨i,_,rfl⟩
  · simp [read, inv.coeff, original,buffer,data]
  · obtain ⟨y,eq,atIndex⟩ := inv.memory
    have same := (atIndex i).2 (fun w => fresh (inv.changed i w).1)
    simp [read,eq,original,buffer,data,same]

theorem Consistent.correct_store (inv : Consistent b vf cs x s) (ok : Correct b vf)
    {i : Nat} (bound : i < 8*b.heads) {v : Lanes A} (value : formula b s.samples i = some v) :
    s.seen (.load (1,i)) ∧ v = vf cs x i := by
  rw [ok.inside cs x i bound]
  let lo := 2 * (i / 2)
  let c := 2 * (i / 2 / b.heads)
  have both (a : VF.Address) : s.samples a ≠ none →
      s.seen (.load a) ∧ s.samples a = some (original cs x a) := by
    intro ne
    obtain ⟨r,eq⟩ := Option.ne_none_iff_exists'.mp ne
    have seen := (inv.sampled a r eq).1
    exact ⟨seen,inv.present a seen⟩
  have defined : s.samples (1,lo) ≠ none ∧ s.samples (1,lo+1) ≠ none ∧
      s.samples (0,c) ≠ none ∧ s.samples (0,c+1) ≠ none := by
    simp only [formula, ← show lo = 2*(i/2) from rfl, ← show c = 2*(i/2/b.heads) from rfl] at value
    split at value <;> simp [AVE.binary, Option.bind_eq_some_iff,Option.map_eq_some_iff] at value <;> grind
  obtain ⟨xl,l⟩ := both _ defined.1
  obtain ⟨xh,h⟩ := both _ defined.2.1
  have co := (both _ defined.2.2.1).2
  have si := (both _ defined.2.2.2).2
  constructor
  · rcases show i = lo ∨ i = lo + 1 by unfold lo; omega with eq|eq
    · exact eq.symm ▸ xl
    · exact eq.symm ▸ xh
  · unfold lo c at *
    simp only [formula,l,h,co,si] at value
    funext lane
    split at value <;> rename_i par <;> simp [vectorResult,par] <;>
      exact congrFun (Option.some.inj value).symm lane

theorem Consistent.advance (inv : Consistent b vf cs x s) (ok : Correct b vf)
    {id t v} {hw : Hardware (Domain A)} {active}
    (valid : VF.step (machine b) hw active s (.internal id t v)) :
    Consistent b vf cs x (VF.record (machine b) s t v) ∧
      ∀ a, a ≠ Addr.ubX → (VF.record (machine b) s t v).obs.contents a = s.obs.contents a := by
  obtain ⟨⟨_,member,fresh⟩,_,access,dataOK⟩ := valid
  rcases (tag_iff ok t).mp member with ⟨a,ha,rfl⟩|⟨i,hi,rfl⟩
  · have eq := access.2
    change read s.obs.contents a = v at eq
    rw [inv.read_old ha fresh] at eq
    subst v
    refine ⟨⟨inv.coeff,?_,?_,?_,?_⟩,fun _ _ => rfl⟩
    · intro j w
      simp only [VF.record, VF.Tag.load.injEq]
      split
      · rintro h; exact ⟨.inl (by assumption),by grind⟩
      · exact fun h => ⟨.inr (inv.sampled j w h).1,(inv.sampled j w h).2⟩
    · intro j
      simp only [VF.record, VF.Tag.load.injEq]
      split <;> grind [Consistent.present]
    · simp only [VF.record, reduceCtorEq, false_or]
      exact fun i h => ⟨.inr (inv.changed i h).1,(inv.changed i h).2⟩
    · simpa [VF.record] using inv.memory
  · obtain ⟨w,rfl,_⟩ := access
    change (machine b).value s.samples (1,i) = some w at dataOK
    rw [store_value ok _ i hi] at dataOK
    obtain ⟨seen,rfl⟩ := inv.correct_store ok hi dataOK
    obtain ⟨y,eq,atIndex⟩ := inv.memory
    have updated : (machine b).write s.obs.contents (1,i) (vf cs x i) =
        some (update s.obs.contents Addr.ubX (some (buffer (update y i (vf cs x i))))) := by
      simp [machine,write,eq,buffer,data,guard]
    simp only [VF.record,updated,Option.getD_some]
    refine ⟨⟨inv.coeff,fun a z h => ⟨.inr (inv.sampled a z h).1,(inv.sampled a z h).2⟩,
      ?_,?_,update y i (vf cs x i),by simp [update],?_⟩,?_⟩
    · intro a h; exact inv.present a (h.resolve_left (by simp))
    · intro j h
      rcases h with eq'|old
      · have : j = i := by simpa using eq'
        subst j; exact ⟨.inr seen,hi⟩
      · exact ⟨.inr (inv.changed j old).1,(inv.changed j old).2⟩
    · intro j
      by_cases same : j = i
      · subst j; simp [update]
      · simpa [update,same] using atIndex j
    · intro j ne; simp [update,ne]

theorem Consistent.finished (inv : Consistent b vf cs x s) (ok : Correct b vf)
    (all : ∀ t ∈ (machine b).code.tags, s.seen t) :
    s.obs.contents Addr.ubX = some (buffer (vf cs x)) := by
  obtain ⟨y,eq,atIndex⟩ := inv.memory
  have same : y = vf cs x := by
    funext i
    by_cases bound : i < 8*b.heads
    · exact (atIndex i).1 (all _ ((tag_iff ok _).mpr (.inr ⟨i,bound,rfl⟩)))
    · rw [ok.outside _ _ _ (by omega)]
      exact (atIndex i).2 (fun w => bound (inv.changed i w).2)
  rw [eq,same]

theorem Consistent.ready (inv : Consistent b vf cs x s) (ok : Correct b vf)
    (loaded : ∀ a ∈ loads b.heads, s.seen (.load a)) (i : Nat) (hi : i < 8*b.heads) :
    formula b s.samples i = some (vf cs x i) := by
  let lo := 2 * (i / 2)
  let c := 2 * (i / 2 / b.heads)
  have row : i / 2 / b.heads < 4 := (Nat.div_lt_iff_lt_mul ok.positive).mpr (by omega)
  have lx (j : Nat) (lt : j < 8*b.heads) : s.samples (1,j) = some (x j) :=
    inv.present _ (loaded _ (by simp [loads,lt]))
  have lc (j : Nat) (lt : j < 8) : s.samples (0,j) = some (cs j) :=
    inv.present _ (loaded _ (by simp [loads,lt]))
  have l := lx lo (by unfold lo; omega)
  have h := lx (lo+1) (by unfold lo; omega)
  have co := lc c (by unfold c; omega)
  have si := lc (c+1) (by unfold c; omega)
  unfold lo c at *
  rw [ok.inside _ _ i hi]
  simp only [formula,l,h,co,si]
  split <;> rename_i par <;> apply congrArg some <;> funext lane <;>
    simp [vectorResult,par] <;> rfl

-- 对任意已执行的子集，先补齐缺少的读取，再补齐写入。这只是一个延伸见证。
variable (h : Hardware (Domain A))

theorem complete_subset (ok : Correct b vf) (ts : List VF.Tag)
    (subset : ∀ t ∈ ts, t ∈ (machine b).code.tags)
    (enabled : ∀ (u : State A), Consistent b vf cs x u → (∀ t, s.seen t → u.seen t) →
      ∀ t ∈ ts, ¬ u.seen t → ∃ v, VF.access (machine b) h u (.internal u.epoch t v) ∧
        VF.data (machine b) h u (.internal u.epoch t v))
    (inv : Consistent b vf cs x s) (head : VF.head (machine b) s.obs) :
    ∃ extra : Trace A, VF.Steps (machine b) h [0] s extra ∧ VF.project extra = [] ∧
      let u := VF.history (machine b) h [0] s extra
      Consistent b vf cs x u ∧ (∀ t, s.seen t → u.seen t) ∧ (∀ t ∈ ts, u.seen t) ∧
      VF.SameSync u.obs s.obs ∧ ∀ a, a ≠ Addr.ubX → u.obs.contents a = s.obs.contents a := by
  induction ts generalizing s with
  | nil => exact ⟨[],trivial,rfl,inv,fun _ h => h,by simp,⟨rfl,rfl⟩,fun _ _ => rfl⟩
  | cons t ts ih =>
    have sub := fun u (hu : u ∈ ts) => subset u (.tail t hu)
    by_cases seen : s.seen t
    · obtain ⟨extra,steps,pr,good,mono,done,sync,mem⟩ :=
        ih sub (fun u g m x hx => enabled u g m x (.tail t hx)) inv head
      exact ⟨extra,steps,pr,good,mono,List.forall_mem_cons.mpr ⟨mono t seen,done⟩,sync,mem⟩
    obtain ⟨v,access,data⟩ := enabled s inv (fun _ a => a) t (.head _) seen
    let e : Event A := .internal s.epoch t v
    have step : VF.step (machine b) h [0] s e :=
      ⟨⟨rfl,subset t (.head _),seen⟩,⟨head,by simp [VF.ordered,code_eq ok]⟩,access,data⟩
    obtain ⟨good,mem⟩ := inv.advance ok step
    have eq : VF.SameSync (VF.record (machine b) s t v).obs s.obs :=
      VF.next_sync (machine b) h [0] s e
    have guard : VF.head (machine b) (VF.record (machine b) s t v).obs := by
      unfold VF.head; rw [eq.pending]; exact head
    obtain ⟨extra,steps,pr,final,mono,done,sync,last⟩ :=
      ih (s := VF.record (machine b) s t v) sub
        (fun u g m x hx => enabled u g (fun k a => m k (.inr a)) x (.tail t hx)) good guard
    exact ⟨e :: extra,⟨step,steps⟩,pr,final,fun k a => mono k (.inr a),
      List.forall_mem_cons.mpr ⟨mono t (.inl rfl),done⟩,
      ⟨sync.pending.trans eq.pending,sync.token.trans eq.token⟩,
      fun a ha => (last a ha).trans (mem a ha)⟩

theorem complete (ok : Correct b vf) (inv : Consistent b vf cs x s)
    (head : VF.head (machine b) s.obs) :
    ∃ extra : Trace A, VF.Steps (machine b) h [0] s extra ∧ VF.project extra = [] ∧
      let u := VF.history (machine b) h [0] s extra
      (∀ t ∈ (machine b).code.tags, u.seen t) ∧ VF.SameSync u.obs s.obs ∧
      u.obs.contents = update s.obs.contents Addr.ubX (some (buffer (vf cs x))) := by
  let reads := (loads b.heads).map VF.Tag.load
  have sub : ∀ t ∈ reads, t ∈ (machine b).code.tags := by
    intro t mem
    obtain ⟨a,ha,rfl⟩ := List.mem_map.mp mem
    exact (tag_iff ok _).mpr (.inl ⟨_,ha,rfl⟩)
  have first := complete_subset (s := s) (cs := cs) (x := x) h ok reads sub
  obtain ⟨left,lsteps,lpr,mid,_,loaded,lsync,lmem⟩ := first (by
    intro u g _ t mem fresh
    obtain ⟨a,ha,rfl⟩ := List.mem_map.mp mem
    exact ⟨some (original cs x a),⟨rfl,g.read_old ha fresh⟩,trivial⟩) inv head
  have second := complete_subset (s := VF.history (machine b) h [0] s left)
    (cs := cs) (x := x) h ok (machine b).code.tags (fun _ a => a)
  obtain ⟨right,rsteps,rpr,good,_,done,rsync,rmem⟩ := second (by
    intro u g mono t mem fresh
    have all := fun a (ha : a ∈ loads b.heads) => mono _ (loaded _ (List.mem_map.mpr ⟨a,ha,rfl⟩))
    rcases (tag_iff ok _).mp mem with ⟨a,ha,rfl⟩|⟨i,hi,rfl⟩
    · exact (fresh (all a ha)).elim
    obtain ⟨y,eq,_⟩ := g.memory
    refine ⟨some (vf cs x i),⟨_,rfl,?_⟩,(store_value ok _ _ hi).trans (g.ready ok all _ hi)⟩
    simp [machine,write,guard,eq,buffer,data]) mid (by unfold VF.head; rw [lsync.pending]; exact head)
  refine ⟨left ++ right,(VF.steps_append ..).mpr ⟨lsteps,rsteps⟩,by simp [lpr,rpr],?_⟩
  simp only [VF.history,List.foldl_append]
  refine ⟨done,⟨rsync.pending.trans lsync.pending,rsync.token.trans lsync.token⟩,?_⟩
  funext a
  by_cases eq : a = Addr.ubX
  · subst a
    exact (good.finished ok done).trans (by simp [update])
  · exact ((rmem a eq).trans (lmem a eq)).trans (by simp [update,eq])

end RoPE.Fine
