import CoreLanguage.Axiomatic.TraceSemantics

namespace CoreTrace

variable {D : Domains}

def allowed (h : Hardware D) active o e :=
  queue_law o e ∧ flag_law h active o e ∧ memory_law h o e

def checked (h : Hardware D) (active : List Nat) (o : Observations D) : List (Event D) → Prop
  | [] => True
  | e :: rest => allowed h active o e ∧ checked h active (after h active o e) rest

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

def fragment (h : Hardware D) active s o acts (post : Observations D → Prop) :=
  ∃ t, checked h active o t ∧ (∀ e ∈ t, owner e = s) ∧
    issued_by s t = acts ∧ post (history h active o t)

variable {s : Nat} {xs ys : List (Action D)} {mid post : Observations D → Prop}

theorem fragment_append (H : fragment h active s o xs mid)
    (K : ∀ o', mid o' → fragment h active s o' ys post) :
    fragment h active s o (xs ++ ys) post := by
  obtain ⟨t,T,S,P,M⟩ := H
  obtain ⟨u,J,U,V,W⟩ := K _ M
  refine ⟨t ++ u,checked_append T J,?_,by rw [issued_append,P,V],by rw [history_append]; exact W⟩
  intro e he
  exact (List.mem_append.mp he).elim (S e) (U e)

theorem fragment_weaken (H : fragment h active s o xs mid) (L : ∀ a, mid a → post a) :
    fragment h active s o xs post := by
  obtain ⟨t,T,S,P,M⟩ := H
  exact ⟨t,T,S,P,L _ M⟩

theorem fragment_nil (H : post o) : fragment h active s o [] post :=
  ⟨[],True.intro,by simp,rfl,H⟩

theorem fragment_intro (H : checked h active o t) (S : ∀ e ∈ t, owner e = s)
    (P : issued_by s t = xs) (M : post (history h active o t)) :
    fragment h active s o xs post := ⟨t,H,S,P,M⟩

theorem checked_laws (H : checked h active o t) :
    A_sync h active o t ∧ at_prefixes h active o (memory_law h) t :=
  ⟨⟨fun a e b eq => (checked_prefixes H a e b eq).1,
    fun a e b eq => (checked_prefixes H a e b eq).2.1⟩,
    fun a e b eq => (checked_prefixes H a e b eq).2.2⟩

theorem checked_iff_laws : checked h active o t ↔
    A_sync h active o t ∧ at_prefixes h active o (memory_law h) t := by
  refine ⟨checked_laws,?_⟩
  induction t generalizing o with
  | nil => exact fun _ => True.intro
  | cons e t ih =>
    rintro ⟨⟨Q,F⟩,M⟩
    refine ⟨⟨Q [] e t rfl,F [] e t rfl,M [] e t rfl⟩,ih ?_⟩
    exact ⟨⟨fun pre i post eq => Q (e::pre) i post (congrArg (e :: ·) eq),
      fun pre i post eq => F (e::pre) i post (congrArg (e :: ·) eq)⟩,
      fun pre i post eq => M (e::pre) i post (congrArg (e :: ·) eq)⟩

end CoreTrace
