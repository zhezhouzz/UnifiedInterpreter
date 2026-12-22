import CoreLanguage.Axiomatic.Completion

namespace CoreTrace.SingleStream
open Completion

variable {D : Domains} (h : Hardware D) (s : Nat)

-- 只提前发射不修改令牌和内存的动作。实际轨迹仍允许任意发射与完成交错。
def simple : Action D → Bool
  | .submit p _ | .fence (.pipe p) => (h.data_pipes s).contains p
  | .fence .all | .control => true
  | _ => false

def fill (o : Observations D) (xs : List (Action D)) : Observations D :=
  { o with pending := fun u p => o.pending u p ++ xs.flatMap (fun a => arrival h s a u p) }

variable {h s} {xs : List (Action D)} {o : Observations D}

@[simp] theorem fill_nil : fill h s o [] = o := by simp [fill]

theorem fill_cons {a : Action D} (ok : simple h s a = true) :
    fill h s o (a :: xs) = fill h s (after h [s] o (.issued s a)) xs := by
  cases a <;> simp [simple] at ok <;> simp [fill,after] <;> rfl

theorem full_covered (m : Memory D) (ok : xs.all (simple h s) = true) :
    covered (h := h) [s] (fill h s (initial m) xs) := by
  intro u p ne
  simp [fill,initial,List.flatMap_eq_nil_iff] at ne
  obtain ⟨a,ma,nonempty⟩ := ne
  have valid := List.all_eq_true.mp ok a ma
  cases a with
  | fence b => cases b <;> simp [arrival,barriers] at nonempty
               all_goals simp [simple] at valid; simp_all
  | submit r i =>
    simp [arrival] at nonempty
    simp [simple] at valid
    simp [nonempty.1,nonempty.2,valid]
  | _ => simp [arrival] at nonempty

theorem extend_queue {u p j i}
    (m : (o.pending u p)[j]? = some i) (pos : position_ok (o.pending u p) j i = true) :
    ((fill h s o xs).pending u p)[j]? = some i ∧
      position_ok ((fill h s o xs).pending u p) j i = true := by
  have lt := (List.getElem?_eq_some_iff.mp m).1
  refine ⟨by simpa only [fill,List.getElem?_append_left lt],?_⟩
  cases i <;> simpa only [fill,position_ok,List.take_append_of_le_length (Nat.le_of_lt lt)]
    using pos

theorem fill_done {u p j i d} (law : queue_law o (.done u p j i d)) :
    fill h s (after h [s] o (.done u p j i d)) xs =
    after h [s] (fill h s o xs) (.done u p j i d) := by
  have lt := (List.getElem?_eq_some_iff.mp law.1).1
  apply Observations.ext
  · funext v q
    simp only [fill,after,Bool.and_eq_true,beq_iff_eq]
    split
    · rename_i eq
      obtain ⟨rfl,rfl⟩ := eq
      simp [remove_at,List.take_append_of_le_length (Nat.le_of_lt lt),
        List.drop_append_of_le_length lt]
    · rfl
  · rfl
  · rfl

theorem extend_done {u p j i d} (a : allowed h [s] o (.done u p j i d)) :
    allowed h [s] (fill h s o xs) (.done u p j i d) := by
  refine ⟨extend_queue a.1.1 a.1.2,?_,?_⟩
  · cases i <;> exact a.2.1
  · cases i <;> exact a.2.2

theorem extend_access {u p j r w} (a : opened_access o u p j r w) :
    opened_access (fill h s o xs) u p j r w := by
  obtain ⟨f,args,m,pos⟩ := a
  exact ⟨f,args,extend_queue m pos⟩

variable {c : Calculator h} {post : Observations D → Bool}

theorem safety (g : Good c [s] (fill h s o xs) post) : initialized_reads o ∧ ¬ race o := by
  refine ⟨fun u p j r w acc => g.safety.1 u p j r w (extend_access acc),?_⟩
  rintro ⟨u,p,j,v,q,k,r,w,r',w',a,ne,l,b,conflict⟩
  exact g.safety.2 ⟨u,p,j,v,q,k,r,w,r',w',a,ne,extend_access l,extend_access b,conflict⟩

theorem emit_rest (ok : xs.all (simple h s) = true) :
    fragment h [s] s o xs (fun a => a = fill h s o xs) := by
  induction xs generalizing o with
  | nil => exact fragment_nil (by simp)
  | cons a xs ih =>
    simp only [List.all_cons,Bool.and_eq_true] at ok
    obtain ⟨t,ck,owners,iss,fin⟩ := ih (o := after h [s] o (.issued s a)) ok.2
    have legal : allowed h [s] o (.issued s a) := by
      have quiet := ok.1
      cases a <;> simp [simple] at quiet <;> exact ⟨True.intro,rfl,True.intro⟩
    refine ⟨.issued s a :: t,⟨legal,ck⟩,List.forall_mem_cons.mpr ⟨rfl,owners⟩,?_,?_⟩
    · simp [issued_by] at iss ⊢
      exact iss
    · rw [fill_cons ok.1]
      exact fin

theorem invariant {t : List (Event D)} (ck : checked h [s] o t)
    (owners : ∀ e ∈ t, owner e = s)
    (ok : (issued_by s t ++ xs).all (simple h s) = true)
    (g : Good c [s] (fill h s o (issued_by s t ++ xs)) post) :
    Good c [s] (fill h s (history h [s] o t) xs) post := by
  induction t generalizing o with
  | nil => exact g
  | cons e t ih =>
    obtain ⟨own,tail⟩ := List.forall_mem_cons.mp owners
    cases e with
    | issued u a =>
      change u = s at own
      subst u
      have eq : issued_by s (.issued s a :: t) = a :: issued_by s t := by simp [issued_by]
      rw [eq,List.cons_append] at ok g
      simp only [List.all_cons,Bool.and_eq_true] at ok
      rw [fill_cons ok.1] at g
      exact ih ck.2 tail ok.2 g
    | done u p j i d =>
      apply ih ck.2 tail ok
      rw [fill_done ck.1.1]
      exact g.done (extend_done ck.1)

variable {cmd : Command D} {alloc : Allocator D} {env : Nat → Environment D}
  {m : Memory D} {t : List (Event D)}

structure Verified (h : Hardware D) (alloc : Allocator D) (P : Program D)
    (env : Nat → Environment D) (m : Memory D) (t : List (Event D))
    (post : Observations D → Bool) : Prop where
  initialized : initialized_reads (history h (P.map Prod.fst) (initial m) t)
  exclusive : ¬ race (history h (P.map Prod.fst) (initial m) t)
  result : terminated h alloc P env m t →
    post (history h (P.map Prod.fst) (initial m) t) = true
  extend : ∃ u, trace_semantics h alloc P env m (t ++ u) ∧ terminated h alloc P env m (t ++ u)

theorem verify (engine : Calculator h) (n : Nat)
    (plan : control_plan h alloc s cmd (env s) = (xs,true))
    (ok : xs.all (simple h s) = true)
    (cert : check engine [s] post n (fill h s (initial m) xs) = true)
    (legal : trace_semantics h alloc [(s,cmd)] env m t) :
    Verified h alloc [(s,cmd)] env m t post := by
  have ck : checked h [s] (initial m) t := checked_iff_laws.mpr legal.2
  have own : ∀ e ∈ t, owner e = s := fun e me =>
    List.mem_singleton.mp (legal.1.2 e me)
  have cap : is_prefix (issued_by s t) xs := by
    have hpre : is_prefix (issued_by s t) (control_plan h alloc s cmd (env s)).1 :=
      legal.1.1 (s,cmd) (.head _)
    rwa [plan] at hpre
  obtain ⟨rest,rfl⟩ := cap
  have g := invariant (c := engine) ck own ok ⟨full_covered m ok,n,cert⟩
  have safeNow := safety g
  refine ⟨safeNow.1,safeNow.2,?_,?_⟩
  · intro term
    have fin : control_plan h alloc s cmd (env s) = (issued_by s t,true) :=
      term.1 _ (.head _)
    have eq : rest = [] := by simpa using (Prod.mk.inj (plan.symm.trans fin)).1
    rw [eq,fill_nil] at g
    exact g.result term.2
  · rw [List.all_append,Bool.and_eq_true] at ok
    have quiet := ok.2
    have suffix := fragment_append (emit_rest (o := history h [s] (initial m) t) quiet)
      (fun a eq => eq.symm ▸ g.finish)
    rw [List.append_nil] at suffix
    obtain ⟨u,cku,ownu,issu,emp,_⟩ := suffix
    have issued : control_plan h alloc s cmd (env s) = (issued_by s (t ++ u),true) := by
      rw [issued_append,issu,plan]
    refine ⟨u,⟨⟨?_,?_⟩,checked_laws (checked_append ck cku)⟩,?_,?_⟩
    · intro sc mem
      obtain rfl := List.mem_singleton.mp mem
      exact ⟨[],by simp [issued]⟩
    · intro e me
      exact List.mem_singleton.mpr ((List.mem_append.mp me).elim (own e) (ownu e))
    · intro sc mem
      obtain rfl := List.mem_singleton.mp mem
      exact issued
    · rw [history_append]
      exact emp

theorem Verified.progress {P : Program D} (v : Verified h alloc P env m t post) :
    terminated h alloc P env m t ∨ ∃ e, trace_semantics h alloc P env m (t ++ [e]) := by
  obtain ⟨u,ok,fin⟩ := v.extend
  cases u with
  | nil => exact .inl (by simpa using fin)
  | cons e u =>
    exact .inr ⟨e,trace_prefix_closed (u := u) (by simpa using ok)⟩

end CoreTrace.SingleStream
