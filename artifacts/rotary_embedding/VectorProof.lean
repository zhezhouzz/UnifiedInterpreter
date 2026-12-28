import VectorEvents

namespace RoPE.Fine
open CoreTrace Pipeline General

variable {A : Type} {b : Body A} {vf : Block A → Block A → Block A}
  {cs x : Block A} {s : State A}

-- 用实际发射序号 n 选择当前调用。其余调用的状态在单流程序中始终为空。
variable {n : Nat}
abbrev frame (s : State A) (n : Nat) := s.frames ⟨0,n⟩

def original (h : Nat) (cs x : Block A) (j : Nat) :=
  let a := label h j
  known (if a.1 = 0 then cs a.2 else x a.2)

def Only (n : Nat) (s : State A) := ∀ id, id ≠ (⟨0,n⟩ : IssueId) → s.frames id = {}

structure Consistent (b : Body A) (vf : Block A → Block A → Block A)
    (cs x : Block A) (n : Nat) (s : State A) : Prop where
  coeff : s.obs.contents Addr.ubCS = some (buffer cs)
  recorded : ∀ p ∈ loads b.heads, (frame s n).seen p.1 →
    (frame s n).reads p.1 = some (original b.heads cs x p.1)
  changed : ∀ i, (frame s n).seen (writeId b.heads i) →
    (frame s n).seen (xId b.heads i) ∧ i < 8*b.heads
  memory : ∃ y, s.obs.contents Addr.ubX = some (buffer y) ∧ ∀ i,
    ((frame s n).seen (writeId b.heads i) → y i = vf cs x i) ∧
    (¬ (frame s n).seen (writeId b.heads i) → y i = x i)
  others : Only n s

theorem Consistent.initial {o : Obs (Block A)} {q : Origins (Domain A)}
    (hc : o.contents Addr.ubCS = some (buffer cs)) (hx : o.contents Addr.ubX = some (buffer x)) :
    Consistent b vf cs x n { obs := o, origins := q } :=
  ⟨hc,fun _ _ h => False.elim h,fun _ h => False.elim h,⟨x,hx,fun _ => ⟨False.elim,fun _ => rfl⟩⟩,
    fun _ _ => rfl⟩

theorem slot_cs (h : Nat) {i : Nat} (hi : i < 8) :
    slot h (ubSpan h (0,i*64) false) = some (Addr.ubCS,i) := by
  simp [slot,ubSpan,ubView,Location.Span.start]
  refine ⟨by omega,?_⟩
  split <;> simp <;> omega

theorem slot_x {h i : Nat} (hi : i < 8*h) (w : Bool) :
    slot h (ubSpan h (1,i*64) w) = some (Addr.ubX,i) := by
  simp [slot,ubSpan,ubView,Location.Span.start]
  refine ⟨by omega,?_⟩
  split <;> simp <;> omega

theorem commit_x (ok : Correct b vf) {i : Nat} (hi : i < 8*b.heads)
    {mem : Memory (Domain A)} {y : Block A} (eq : mem Addr.ubX = some (buffer y)) (v : Lanes A) :
    (function b).commit mem (writeId b.heads i) (1,i*64) (known v) =
      some (update mem Addr.ubX (some (buffer (update y i v)))) := by
  rw [VF.Function.commit,code_eq ok]
  change write b.heads mem none (1,i*64) (known v) = _
  simp [write,slot_x hi,eq,replace,known,buffer,data]

theorem Consistent.read_old (inv : Consistent b vf cs x n s) (ok : Correct b vf)
    {p : Nat × VF.Address} (valid : p ∈ loads b.heads) (fresh : ¬ (frame s n).seen p.1) :
    read b.heads s.obs.contents p.2 = some (original b.heads cs x p.1) := by
  simp only [loads,List.mem_append,List.mem_map] at valid
  rcases valid with ⟨i,hi,rfl⟩ | ⟨i,hi,rfl⟩
  · simp [read,slot_cs _ (List.mem_range.mp hi),inv.coeff,original,buffer,data,cellValues,parts]
    rfl
  · obtain ⟨y,eq,atIndex⟩ := inv.memory
    have same := (atIndex i).2 (fun w => fresh (inv.changed i w).1)
    simp [read,slot_x (List.mem_range.mp hi),eq,original,buffer,data,same,label_x ok.positive,
      cellValues,parts]
    rfl

theorem write_ne_load {p : Nat × VF.Address} (pos : 0 < h) (hp : p ∈ loads h) (k : Nat) :
    writeId h k ≠ p.1 := by
  intro same
  have bad := congrArg (label h) same
  simp only [loads,List.mem_append,List.mem_map] at hp
  rcases hp with ⟨_,_,rfl⟩|⟨_,_,rfl⟩ <;>
    simp [label_write pos,label_x pos] at bad

theorem source_load (ok : Correct b vf) {i a : Nat} (hi : i < 8*b.heads)
    (dep : (function b).code.depends a (writeId b.heads i)) :
    ∃ p ∈ loads b.heads, p.1 = a := by
  have row : i / 2 / b.heads < 4 := (Nat.div_lt_iff_lt_mul ok.positive).mpr (by omega)
  rcases (dependency_iff ok hi _).mp dep with rfl|rfl|rfl|rfl
  · exact ⟨_,List.mem_append_right _ (List.mem_map.mpr ⟨2*(i/2),List.mem_range.mpr (by omega),rfl⟩),rfl⟩
  · exact ⟨_,List.mem_append_right _ (List.mem_map.mpr ⟨2*(i/2)+1,List.mem_range.mpr (by omega),rfl⟩),rfl⟩
  · exact ⟨_,List.mem_append_left _ (List.mem_map.mpr ⟨2*(i/2/b.heads),List.mem_range.mpr (by omega),rfl⟩),rfl⟩
  · exact ⟨_,List.mem_append_left _ (List.mem_map.mpr ⟨2*(i/2/b.heads)+1,List.mem_range.mpr (by omega),rfl⟩),rfl⟩

-- D1 给出四个已发生的读取，内存不变式确定每个编号的旧值。直接求本次写入。
theorem Consistent.correct_store (inv : Consistent b vf cs x n s) (ok : Correct b vf)
    {i : Nat} (bound : i < 8*b.heads)
    (dep : ∀ j, (function b).code.depends j (writeId b.heads i) → (frame s n).seen j) :
    (frame s n).seen (xId b.heads i) ∧
    (function b).evalStore (writeId b.heads i) (frame s n).reads = some (known (vf cs x i)) := by
  let lo := 2 * (i / 2)
  let c := 2 * (i / 2 / b.heads)
  let r := fun j => if j ∈ sources b.heads i then (frame s n).reads j else none
  have old (j : Nat) (d : (function b).code.depends j (writeId b.heads i)) :
      r j = some (original b.heads cs x j) := by
    obtain ⟨p,hp,rfl⟩ := source_load ok bound d
    have present : p.1 ∈ sources b.heads i := by
      obtain ⟨_,_,eq,mem⟩ := d
      rw [code_eq ok,pattern,lookup_writes _ ok.positive bound] at eq
      rw [(Prod.mk.inj (Option.some.inj eq)).2]
      exact mem
    exact (if_pos present).trans (inv.recorded p hp (dep _ d))
  have xl := (dependency_iff ok bound (xId b.heads lo)).mpr (.inl rfl)
  have xh := (dependency_iff ok bound (xId b.heads (lo+1))).mpr (.inr (.inl rfl))
  have co := (dependency_iff ok bound (csId b.heads c)).mpr (.inr (.inr (.inl rfl)))
  have si := (dependency_iff ok bound (csId b.heads (c+1))).mpr (.inr (.inr (.inr rfl)))
  constructor
  · rcases show i = lo ∨ i = lo + 1 by unfold lo; omega with eq|eq
    · rw [eq]; exact dep _ xl
    · rw [eq]; exact dep _ xh
  · rw [store_value ok _ bound,ok.inside _ _ i bound]
    change rowFunction b i r = _
    unfold lo c at *
    by_cases even : i % 2 == 0 <;>
      simp [rowFunction,even,AVE.onReads,old _ xl,old _ xh,old _ co,old _ si,original,
        label_x ok.positive,tracked,VectorCall.lanes] <;> funext lane <;> simp [vectorResult,even,known,liftOp]

theorem frame_record (s : State A) (n : Nat) (t v) :
    frame (VF.record (machine b) s (call n) t v) n = (frame s n).record t v := by
  simp [VF.record,frame,call]

theorem Consistent.advance (inv : Consistent b vf cs x n s) (ok : Correct b vf)
    {t v} {hw : Hardware (Domain A)} {active}
    (valid : VF.step (machine b) hw active s (.internal (call n) t v)) :
    Consistent b vf cs x n (VF.record (machine b) s (call n) t v) ∧
      ∀ a, a ≠ Addr.ubX → (VF.record (machine b) s (call n) t v).obs.contents a = s.obs.contents a := by
  obtain ⟨⟨f,bound,_,_,member,fresh⟩,_,access,dep,compute⟩ := valid
  have bind : VF.body (machine b) (call (A := A) n).id.stream (call (A := A) n).item = some (function b) := rfl
  obtain rfl := Option.some.inj (bind.symm.trans bound)
  have other : Only n (VF.record (machine b) s (call n) t v) := by
    intro id ne
    have diff : id ≠ (call (A := A) n).id := ne
    simp only [VF.record,if_neg diff,inv.others id ne]
  rcases (tag_iff ok t).mp member with ⟨p,hp,rfl⟩|⟨i,hi,rfl⟩
  · have eq : read b.heads s.obs.contents p.2 = v := access.2
    rw [inv.read_old ok hp fresh] at eq
    subst v
    have ne := write_ne_load ok.positive hp
    refine ⟨⟨inv.coeff,?_,?_,?_,other⟩,fun _ _ => rfl⟩
    · rw [frame_record]
      intro q hq seen
      by_cases eq : q.1 = p.1
      · simp [VF.Frame.record,update,eq]
      · simpa [VF.Frame.record,update,eq] using inv.recorded q hq (seen.resolve_left eq)
    · simp only [frame_record,VF.Frame.record,VF.Tag.index,ne,false_or]
      exact fun k h => ⟨.inr (inv.changed k h).1,(inv.changed k h).2⟩
    · simp only [frame_record,VF.Frame.record,VF.Tag.index,ne,false_or]
      exact inv.memory
  · obtain ⟨w,rfl,_⟩ := access
    obtain ⟨seen,value⟩ := inv.correct_store ok hi (dep _ bind)
    change (function b).evalStore (writeId b.heads i) (frame s n).reads = some w at compute
    obtain rfl := Option.some.inj (compute.symm.trans value)
    obtain ⟨y,eq,atIndex⟩ := inv.memory
    have updated := commit_x ok hi eq (vf cs x i)
    have same (k : Nat) : writeId b.heads k = writeId b.heads i ↔ k = i :=
      ⟨fun e => by simpa [label_write ok.positive] using congrArg (label b.heads) e,
       fun e => congrArg _ e⟩
    refine ⟨⟨?_,?_,?_,?_,other⟩,?_⟩
    · simp [VF.record,bind,updated,update,Addr.ubCS,Addr.ubX,inv.coeff]
    · rw [frame_record]
      intro p hp seen
      exact inv.recorded p hp (seen.resolve_left (Ne.symm (write_ne_load ok.positive hp i)))
    · simp only [frame_record,VF.Frame.record,VF.Tag.index,same]
      intro k h
      rcases h with rfl|old
      · exact ⟨.inr seen,hi⟩
      · exact ⟨.inr (inv.changed k old).1,(inv.changed k old).2⟩
    · refine ⟨update y i (vf cs x i),by simp [VF.record,bind,updated,update],?_⟩
      intro k
      simp only [frame_record,VF.Frame.record,VF.Tag.index,same]
      by_cases e : k = i
      · subst k; simp [update]
      · simpa [update,e] using atIndex k
    · intro j ne; simp [VF.record,bind,updated,update,ne]

theorem Consistent.finished (inv : Consistent b vf cs x n s) (ok : Correct b vf)
    (all : ∀ t ∈ (function b).code.tags, (frame s n).seen t.index) :
    s.obs.contents Addr.ubX = some (buffer (vf cs x)) := by
  obtain ⟨y,eq,atIndex⟩ := inv.memory
  have same : y = vf cs x := by
    funext i
    by_cases bound : i < 8*b.heads
    · exact (atIndex i).1 (all _ ((tag_iff ok _).mpr (.inr ⟨i,bound,rfl⟩)))
    · rw [ok.outside _ _ _ (by omega)]
      exact (atIndex i).2 (fun w => bound (inv.changed i w).2)
  rw [eq,same]

-- 先补齐读取再补齐写入只是构造终止扩展的一种见证。
variable (h : Hardware (Domain A))

theorem complete_subset (ok : Correct b vf) (ts : List VF.Tag)
    (subset : ∀ t ∈ ts, t ∈ (function b).code.tags)
    (enabled : ∀ (u : State A), Consistent b vf cs x n u →
      (∀ j, (frame s n).seen j → (frame u n).seen j) →
      ∀ t ∈ ts, ¬ (frame u n).seen t.index → ∃ v,
        VF.access (machine b) h u (.internal (call n) t v) ∧
        VF.dep (machine b) u (.internal (call n) t v) ∧
        VF.compute (machine b) h u (.internal (call n) t v))
    (inv : Consistent b vf cs x n s) (head : VF.head (machine b) s (call n)) :
    ∃ extra : Trace A, VF.Steps (machine b) h [0] s extra ∧ VF.project extra = [] ∧
      let u := VF.history (machine b) h [0] s extra
      Consistent b vf cs x n u ∧ (∀ j, (frame s n).seen j → (frame u n).seen j) ∧
      (∀ t ∈ ts, (frame u n).seen t.index) ∧ u.origins = s.origins ∧
      VF.SameSync u.obs s.obs ∧ ∀ a, a ≠ Addr.ubX → u.obs.contents a = s.obs.contents a := by
  induction ts generalizing s with
  | nil => exact ⟨[],trivial,rfl,inv,fun _ h => h,by simp,rfl,⟨rfl,rfl⟩,fun _ _ => rfl⟩
  | cons t ts ih =>
    have sub := fun u (hu : u ∈ ts) => subset u (.tail t hu)
    by_cases seen : (frame s n).seen t.index
    · obtain ⟨extra,steps,pr,good,mono,done,rest⟩ :=
        ih sub (fun u g m x hx => enabled u g m x (.tail t hx)) inv head
      exact ⟨extra,steps,pr,good,mono,List.forall_mem_cons.mpr ⟨mono _ seen,done⟩,rest⟩
    obtain ⟨v,access,data⟩ := enabled s inv (fun _ a => a) t (.head _) seen
    let e : Event A := .internal (call n) t v
    have step : VF.step (machine b) h [0] s e :=
      ⟨⟨function b,rfl,List.mem_of_getElem? head,unique ok,subset t (.head _),seen⟩,
        ⟨head,fun f eq => by
          obtain rfl := (resolve_iff.mp eq).2.2
          simp [VF.ordered,code_eq ok,pattern]⟩,access,data⟩
    obtain ⟨good,mem⟩ := inv.advance ok step
    let next := VF.record (machine b) s (call n) t v
    have eq : VF.SameSync next.obs s.obs := VF.next_sync (machine b) h [0] s e
    have grow (j) (a : (frame s n).seen j) : (frame next n).seen j := by
      unfold next; rw [frame_record]; exact .inr a
    obtain ⟨extra,steps,pr,final,mono,done,origins,sync,last⟩ :=
      ih (s := next) sub (fun u g m x hx => enabled u g (fun k a => m k (grow k a)) x (.tail t hx)) good head
    have now : (frame next n).seen t.index := by unfold next; rw [frame_record]; exact .inl rfl
    exact ⟨e :: extra,⟨step,steps⟩,pr,final,fun k a => mono k (grow k a),
      List.forall_mem_cons.mpr ⟨mono _ now,done⟩,origins,
      ⟨sync.pending.trans eq.pending,sync.token.trans eq.token⟩,
      fun a ha => (last a ha).trans (mem a ha)⟩

theorem complete (ok : Correct b vf) (inv : Consistent b vf cs x n s)
    (head : VF.head (machine b) s (call n)) :
    ∃ extra : Trace A, VF.Steps (machine b) h [0] s extra ∧ VF.project extra = [] ∧
      let u := VF.history (machine b) h [0] s extra
      (∀ t ∈ (function b).code.tags, (frame u n).seen t.index) ∧
      u.origins = s.origins ∧ Only n u ∧ VF.SameSync u.obs s.obs ∧
      u.obs.contents = update s.obs.contents Addr.ubX (some (buffer (vf cs x))) := by
  let reads := (loads b.heads).map (fun p => VF.Tag.load p.1 p.2)
  have sub : ∀ t ∈ reads, t ∈ (function b).code.tags := by
    intro t mem
    obtain ⟨a,ha,rfl⟩ := List.mem_map.mp mem
    exact (tag_iff ok _).mpr (.inl ⟨_,ha,rfl⟩)
  have first := complete_subset (s := s) (n := n) (cs := cs) (x := x) h ok reads sub
  obtain ⟨left,lsteps,lpr,mid,_,loaded,lorig,lsync,lmem⟩ := first (by
    intro u g _ t mem fresh
    obtain ⟨a,ha,rfl⟩ := List.mem_map.mp mem
    exact ⟨some (original b.heads cs x a.1),⟨rfl,g.read_old ok ha fresh⟩,trivial,trivial⟩) inv head
  have second := complete_subset (s := VF.history (machine b) h [0] s left)
    (n := n) (cs := cs) (x := x) h ok (function b).code.tags (fun _ a => a)
  obtain ⟨right,rsteps,rpr,good,_,done,rorig,rsync,rmem⟩ := second (by
    intro u g mono t mem fresh
    have all := fun a (ha : a ∈ loads b.heads) => mono _ (loaded _ (List.mem_map.mpr ⟨a,ha,rfl⟩))
    rcases (tag_iff ok _).mp mem with ⟨a,ha,rfl⟩|⟨i,hi,rfl⟩
    · exact (fresh (all a ha)).elim
    obtain ⟨y,eq,_⟩ := g.memory
    have dep : ∀ j, (function b).code.depends j (writeId b.heads i) → (frame u n).seen j := by
      intro j d
      obtain ⟨p,hp,rfl⟩ := source_load ok hi d
      exact all p hp
    refine ⟨some (known (vf cs x i)),⟨_,rfl,?_⟩,?_,(g.correct_store ok hi dep).2⟩
    · change ((function b).commit _ _ _ _).isSome = true
      rw [commit_x ok hi eq]
      rfl
    · intro f matchBody
      obtain rfl := (resolve_iff.mp matchBody).2.2
      exact dep) mid (by unfold VF.head; rw [lorig]; exact head)
  refine ⟨left ++ right,(VF.steps_append ..).mpr ⟨lsteps,rsteps⟩,by simp [lpr,rpr],?_⟩
  simp only [VF.history,List.foldl_append]
  refine ⟨done,rorig.trans lorig,good.others,⟨rsync.pending.trans lsync.pending,rsync.token.trans lsync.token⟩,?_⟩
  funext a
  by_cases eq : a = Addr.ubX
  · subst a
    exact (good.finished ok done).trans (by simp [update])
  · exact ((rmem a eq).trans (lmem a eq)).trans (by simp [update,eq])

end RoPE.Fine
