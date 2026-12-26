import CoreLanguage.Axiomatic.TraceSemantics

namespace CoreTrace

variable {D : Domains}

def allowed (hw : Hardware D) active state event :=
  queue_law state event ∧ flag_law hw active state event ∧ memory_law hw state event

def checked (hw : Hardware D) (active : List Nat) (state : Observations D) : List (Event D) → Prop
  | [] => True
  | event :: rest =>
    allowed hw active state event ∧ checked hw active (after hw active state event) rest

variable {h : Hardware D} {active : List Nat} {o : Observations D} {t u : List (Event D)}

theorem checked_prefixes (H : checked h active o t) :
    at_prefixes h active o (allowed h active) t := by
  rintro pre e post rfl
  induction pre generalizing o with
  | nil => exact H.1
  | cons a pre ih => exact ih H.2

theorem checked_append (H : checked h active o t) (K : checked h active (history h active o t) u) :
    checked h active o (t ++ u) := by
  induction t generalizing o with
  | nil => exact K
  | cons e t ih => exact ⟨H.1, ih H.2 K⟩

def fragment (hw : Hardware D) active stream start actions (post : Observations D → Prop) :=
  ∃ trace, checked hw active start trace ∧
    (∀ event ∈ trace, owner event = stream) ∧
    issued_by stream trace = actions ∧ post (history hw active start trace)

variable {s : Nat} {xs ys : List (Action D)} {mid post : Observations D → Prop}

theorem fragment_append (H : fragment h active s o xs mid)
    (K : ∀ o', mid o' → fragment h active s o' ys post) :
    fragment h active s o (xs ++ ys) post := by
  obtain ⟨left, leftValid, leftOwners, leftIssued, middle⟩ := H
  obtain ⟨right, rightValid, rightOwners, rightIssued, final⟩ := K _ middle
  refine ⟨left ++ right, checked_append leftValid rightValid, ?_, ?_, ?_⟩
  · intro event member
    exact (List.mem_append.mp member).elim (leftOwners event) (rightOwners event)
  · rw [issued_append, leftIssued, rightIssued]
  · rw [history_append]
    exact final

theorem fragment_weaken (H : fragment h active s o xs mid) (L : ∀ a, mid a → post a) :
    fragment h active s o xs post := by
  obtain ⟨trace, valid, owners, issued, result⟩ := H
  exact ⟨trace, valid, owners, issued, L _ result⟩

theorem fragment_nil (H : post o) : fragment h active s o [] post :=
  ⟨[],True.intro,by simp,rfl,H⟩

theorem fragment_intro (H : checked h active o t) (S : ∀ e ∈ t, owner e = s)
    (P : issued_by s t = xs) (M : post (history h active o t)) :
    fragment h active s o xs post := ⟨t,H,S,P,M⟩

theorem checked_laws (H : checked h active o t) :
    A_sync h active o t ∧ A_memory h active o t ∧ A_data h active o t :=
  by
    have valid := checked_prefixes H
    refine ⟨⟨?_, ?_⟩, ?_⟩
    · exact fun pre event rest eq => (valid pre event rest eq).1
    · exact fun pre event rest eq => (valid pre event rest eq).2.1
    · exact (memory_data_iff _ _ _ _).mp fun pre event rest eq => (valid pre event rest eq).2.2

theorem checked_iff_laws : checked h active o t ↔
    A_sync h active o t ∧ A_memory h active o t ∧ A_data h active o t := by
  refine ⟨checked_laws,?_⟩
  rw [← memory_data_iff]
  induction t generalizing o with
  | nil => exact fun _ => True.intro
  | cons e t ih =>
    rintro ⟨⟨Q,F⟩,M⟩
    refine ⟨⟨Q [] e t rfl,F [] e t rfl,M [] e t rfl⟩,ih ?_⟩
    exact ⟨⟨fun pre i post eq => Q (e::pre) i post (congrArg (e :: ·) eq),
      fun pre i post eq => F (e::pre) i post (congrArg (e :: ·) eq)⟩,
      fun pre i post eq => M (e::pre) i post (congrArg (e :: ·) eq)⟩

end CoreTrace
