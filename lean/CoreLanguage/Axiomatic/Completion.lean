import CoreLanguage.Axiomatic.SerializedTrace

namespace CoreTrace

variable {D : Domains} {h : Hardware D}

-- 关系形式的原语语义可由确定性函数实现时，可以枚举所有合法完成事件。
structure Calculator (h : Hardware D) where
  access : Nat → Nat → Bool
  compute : Nat → Nat → Nat → List (Value D) → Patch D → Option (Patch D)
  access_iff : ∀ s a, access s a = true ↔ h.accessible s a
  compute_iff : ∀ s p f args inputs delta,
    compute s p f args inputs = some delta ↔ h.evaluate s p f args inputs delta

def initialized_reads (o : Observations D) :=
  ∀ s p j r w, opened_access o s p j r w → ∀ a ∈ r, ∃ v, o.contents a = some (.stored v)

namespace Completion

variable (c : Calculator h) (active : List Nat) (o : Observations D)

def effect (s p : Nat) : Item D → Option (Patch D)
  | .operation f args r w =>
    if (r ++ w).all (fun a => c.access s a && (o.contents a).isSome) then
      ((traverse (sample o.contents) r).bind (c.compute s p f args)).filter fun delta =>
        let addrs := delta.map Prod.fst
        decide addrs.Nodup && addrs.all w.contains
    else none
  | _ => some []

theorem effect_iff (s p j : Nat) (i : Item D) (delta : Patch D) :
    effect c o s p i = some delta ↔ memory_law h o (.done s p j i delta) := by
  cases i with
  | operation f args r w =>
    rw [effect,memory_law]
    split
    · rename_i ok
      simp only [List.all_eq_true,Bool.and_eq_true,c.access_iff,Option.isSome_iff_exists] at ok
      rw [Option.filter_eq_some_iff, Option.bind_eq_some_iff, Bool.and_eq_true, List.all_eq_true]
      simp only [decide_eq_true_eq, c.compute_iff]
      constructor
      · rintro ⟨ev,nd,sub⟩
        exact ⟨ok,nd,fun a ha => List.contains_iff_mem.mp (sub a ha),ev⟩
      · rintro ⟨_,nd,sub,ev⟩
        exact ⟨ev,nd,fun a ha => List.contains_iff_mem.mpr (sub a ha)⟩
    · rename_i no
      simp only [List.all_eq_true,Bool.and_eq_true,c.access_iff,Option.isSome_iff_exists] at no
      exact ⟨by intro eq; contradiction, fun bad => False.elim (no bad.1)⟩
  | _ => simp [effect,memory_law,eq_comm]

structure Slot (D : Domains) where
  s : Nat
  p : Nat
  j : Nat
  i : Item D

def slots :=
  active.flatMap fun s => (h.data_pipes s).flatMap fun p =>
    (o.pending s p).zipIdx.map fun a => Slot.mk s p a.2 a.1

-- 所有非空队列均属于列举的流和管道。
def covered := ∀ s p, o.pending s p ≠ [] → s ∈ active ∧ p ∈ h.data_pipes s

theorem mem_slots (cov : covered (h := h) active o) (s p j : Nat) (i : Item D) :
    Slot.mk s p j i ∈ slots (h := h) active o ↔ (o.pending s p)[j]? = some i := by
  simp [slots,List.mem_flatMap,List.mem_map, List.mk_mem_zipIdx_iff_getElem?]
  constructor
  · rintro ⟨_,_,_,_,_,_,m,rfl,rfl,rfl,rfl⟩
    exact m
  · intro eq
    obtain ⟨hs,hp⟩ := cov s p (by intro e; simp [e] at eq)
    exact ⟨s,hs,p,hp,i,j,eq,rfl,rfl,rfl,rfl⟩

def choice (x : Slot D) : Option (Event D) :=
  let e := Event.done x.s x.p x.j x.i
  if position_ok (o.pending x.s x.p) x.j x.i && flag_ok h active o (e []) then
    (effect c o x.s x.p x.i).map e
  else none

def choices := (slots (h := h) active o).filterMap (choice c active o)

theorem choices_iff (cov : covered (h := h) active o) (s p j : Nat) (i : Item D) (d : Patch D) :
    Event.done s p j i d ∈ choices c active o ↔ allowed h active o (.done s p j i d) := by
  have flags : ∀ s p j (i : Item D), flag_ok h active o (.done s p j i []) =
      flag_ok h active o (.done s p j i d) := by intros s p j i; cases i <;> rfl
  simp only [choices, List.mem_filterMap, choice]
  constructor
  · rintro ⟨⟨u,q,k,it⟩,m,eq⟩
    split at eq
    case isFalse => contradiction
    rename_i g
    obtain ⟨_,eff,eq⟩ := Option.map_eq_some_iff.mp eq
    cases eq
    simp only [Bool.and_eq_true,flags] at g
    exact ⟨⟨(mem_slots active o cov _ _ _ _).mp m,g.1⟩,g.2,(effect_iff c o _ _ _ _ _).mp eff⟩
  · rintro ⟨⟨m,pos⟩,fl,mem⟩
    refine ⟨⟨s,p,j,i⟩,(mem_slots active o cov _ _ _ _).mpr m,?_⟩
    simp [pos,flags,show flag_ok h active o (.done s p j i d) = true from fl,
      (effect_iff c o _ _ _ _ _).mpr mem]

structure Access where
  id : Nat × Nat × Nat
  reads : List Nat
  writes : List Nat

def accesses := (slots (h := h) active o).filterMap fun x =>
  match x.i with
  | .operation _ _ r w =>
    if ((o.pending x.s x.p).take x.j).all open_item then
      some (Access.mk (x.s,x.p,x.j) r w) else none
  | _ => none

def safe :=
  let ops := accesses (h := h) active o
  ops.all fun a =>
    (a.reads.all fun loc => match o.contents loc with
      | some (.stored _) => true
      | _ => false) &&
    ops.all fun b => a.id == b.id ||
      a.writes.all fun loc => !(b.reads ++ b.writes).contains loc

theorem safe_sound (cov : covered (h := h) active o) (ok : safe (h := h) active o = true) :
    initialized_reads o ∧ ¬ race o := by
  have mem : ∀ s p j r w, opened_access o s p j r w →
      Access.mk (s,p,j) r w ∈ accesses (h := h) active o := by
    rintro s p j r w ⟨f,args,m,op⟩
    apply List.mem_filterMap.mpr
    exact ⟨⟨s,p,j,.operation f args r w⟩,(mem_slots active o cov _ _ _ _).mpr m,by simp [op]⟩
  simp only [safe,List.all_eq_true,Bool.and_eq_true,Bool.or_eq_true,beq_iff_eq,
    Bool.not_eq_true',Bool.eq_false_iff] at ok
  constructor
  · intro s p j r w acc a ha
    have rd := (ok _ (mem _ _ _ _ _ acc)).1 a ha
    split at rd
    · exact ⟨_,by assumption⟩
    · contradiction
  · rintro ⟨s,p,j,u,q,k,r,w,r',w',a,ne,left,right,conflict⟩
    have l := mem _ _ _ _ _ left
    have r := mem _ _ _ _ _ right
    rcases conflict with ⟨hw,hw'⟩ | ⟨hr,hw'⟩
    · exact ((ok _ l).2 _ r |>.resolve_left ne) a hw (List.contains_iff_mem.mpr hw')
    · exact ((ok _ r).2 _ l |>.resolve_left (Ne.symm ne)) a hw'
        (List.contains_iff_mem.mpr (List.mem_append_left _ hr))

def drained (o : Observations D) := ∀ s p, o.pending s p = []

variable (post : Observations D → Bool)

-- 深度只控制证书的计算。深度耗尽时必须检查所有队列均已清空。
def check : Nat → Observations D → Bool
  | 0, a => (slots (h := h) active a).isEmpty && post a
  | n+1, a =>
    let es := choices c active a
    safe (h := h) active a && !es.isEmpty &&
      es.all fun e => check n (after h active a e)

def Good := covered (h := h) active o ∧ ∃ n, check c active post n o = true

variable {c active o post}

theorem empty_drained (cov : covered (h := h) active o)
    (emp : slots (h := h) active o = []) : drained o := by
  intro s p
  cases e : o.pending s p with
  | nil => rfl
  | cons i rest =>
    have := (mem_slots active o cov s p 0 i).mpr (by simp [e])
    simp [emp] at this

theorem covered_done (cov : covered (h := h) active o) (s p j i d) :
    covered (h := h) active (after h active o (.done s p j i d)) := by
  intro u q nonempty
  apply cov
  intro eq
  simp [after,eq,remove_at] at nonempty

theorem Good.safety (g : Good c active o post) : initialized_reads o ∧ ¬ race o := by
  obtain ⟨cov,n,ok⟩ := g
  apply safe_sound active o cov
  cases n with
  | zero =>
    simp only [check,Bool.and_eq_true,List.isEmpty_iff] at ok
    simp [safe,accesses,ok.1]
  | succ n =>
    simp only [check,Bool.and_eq_true] at ok
    exact ok.1.1

theorem Good.done (g : Good c active o post) {s p j i d}
    (a : allowed h active o (.done s p j i d)) :
    Good c active (after h active o (.done s p j i d)) post := by
  obtain ⟨cov,n,ok⟩ := g
  have m := (choices_iff c active o cov _ _ _ _ _).mpr a
  cases n with
  | zero =>
    simp only [check,Bool.and_eq_true,List.isEmpty_iff] at ok
    simp [choices,ok.1] at m
  | succ n =>
    simp only [check,Bool.and_eq_true,List.all_eq_true] at ok
    exact ⟨covered_done cov _ _ _ _ _,n,ok.2 _ m⟩

theorem Good.result (g : Good c active o post) (emp : drained o) : post o = true := by
  obtain ⟨_,n,ok⟩ := g
  cases n with
  | zero => exact (Bool.and_eq_true _ _ |>.mp ok).2
  | succ n =>
    unfold drained at emp
    simp [check,choices,slots,emp] at ok

theorem Good.finish {s : Nat} (g : Good c [s] o post) :
    fragment h [s] s o [] (fun a => drained a ∧ post a = true) := by
  obtain ⟨cov,n,ok⟩ := g
  induction n generalizing o with
  | zero =>
    simp only [check,Bool.and_eq_true,List.isEmpty_iff] at ok
    exact fragment_nil ⟨empty_drained cov ok.1,ok.2⟩
  | succ n ih =>
    have ne : choices c [s] o ≠ [] := by intro eq; simp [check,eq] at ok
    obtain ⟨e,m⟩ := List.exists_mem_of_ne_nil _ ne
    simp only [check,Bool.and_eq_true,List.all_eq_true] at ok
    have sub := ok.2 e m
    cases e with
    | issued u a =>
      obtain ⟨x,_,eq⟩ := List.mem_filterMap.mp m
      simp only [choice] at eq
      split at eq <;> simp at eq
    | done u p j i d =>
      have a := (choices_iff c [s] o cov u p j i d).mp m
      have own : u = s := List.mem_singleton.mp (cov u p (by
        have pos := a.1.1
        intro eq
        simp [eq] at pos)).1
      obtain ⟨t,ck,owners,iss,done⟩ := ih (covered_done cov _ _ _ _ _) sub
      refine ⟨.done u p j i d :: t,⟨a,ck⟩,?_,iss,done⟩
      exact List.forall_mem_cons.mpr ⟨own,owners⟩

end Completion
end CoreTrace
