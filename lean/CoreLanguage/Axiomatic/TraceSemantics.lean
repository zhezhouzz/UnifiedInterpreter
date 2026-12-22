import CoreLanguage.Axiomatic.Events

namespace CoreTrace

structure Key where
  is_block : Bool
  receiver : Nat
  source : Nat
  target : Endpoint
  flag : Nat
  deriving DecidableEq

variable {D : Domains}

def addressed (h : Hardware D) (active : List Nat) (s : Nat) (cross : Bool)
    (p : Nat) (q : Endpoint) (e : Nat) :=
  (if cross then active.filter (fun t => h.block_edge s p t q) else [s]).map
    fun t => Key.mk cross t p q e

def barriers (h : Hardware D) (s : Nat) : Barrier → List Nat
  | .pipe p => [p]
  | .all => h.data_pipes s

def open_item : Item D → Bool
  | .waitItem .. | .barItem => false
  | _ => true

def remove_at {α : Type} (j : Nat) (xs : List α) := xs.take j ++ xs.drop (j+1)

def commit (m : Memory D) (writes : Patch D) :=
  writes.foldl (fun mem av => update mem av.1 (some av.2)) m

def sample (m : Memory D) (loc : Nat) := (m loc).map (loc, ·)

@[ext] structure Observations (D : Domains) where
  pending : Nat → Nat → List (Item D)
  token : Key → Bool
  contents : Memory D

def initial (m : Memory D) : Observations D := ⟨fun _ _ => [], fun _ => false, m⟩

def arrival (h : Hardware D) (u : Nat) (a : Action D) (s p : Nat) : List (Item D) :=
  match a with
  | .submit r i => if s == u && p == r then [i] else []
  | .fence b => if s == u && (barriers h u b).contains p then [.barItem] else []
  | _ => []

def bits (h : Hardware D) (active : List Nat) (token : Key → Bool)
    (e : Event D) (k : Key) : Bool :=
  match e with
  | .issued s (.scalarWait p f) => if k = ⟨true,s,p,.scalarEnd,f⟩ then false else token k
  | .done s p _ (.setItem cross q f) _ =>
    if k ∈ addressed h active s cross p q f then true else token k
  | .done s q _ (.waitItem cross p f) _ =>
    if k = ⟨cross,s,p,.data q,f⟩ then false else token k
  | _ => token k

def after (h : Hardware D) (active : List Nat) (o : Observations D) (e : Event D) :
    Observations D where
  pending s p := match e with
    | .issued u a => o.pending s p ++ arrival h u a s p
    | .done u r j _ _ =>
      if s == u && p == r then remove_at j (o.pending s p) else o.pending s p
  token := bits h active o.token e
  contents := match e with
    | .issued _ (.reserve _ _ ls _) => commit o.contents (ls.map (·, .uninit))
    | .done _ _ _ _ writes => commit o.contents writes
    | _ => o.contents

def history (h : Hardware D) (active : List Nat) (o : Observations D) (t : List (Event D)) :=
  t.foldl (after h active) o

theorem history_append (h : Hardware D) active o t u :
    history h active o (t ++ u) = history h active (history h active o t) u :=
  List.foldl_append

def position_ok (q : List (Item D)) (j : Nat) : Item D → Bool
  | .setItem .. | .barItem => j == 0
  | _ => (q.take j).all open_item

def queue_law (o : Observations D) : Event D → Prop
  | .done s p j i _ => (o.pending s p)[j]? = some i ∧ position_ok (o.pending s p) j i = true
  | _ => True

def flag_ok (h : Hardware D) (active : List Nat) (o : Observations D) : Event D → Bool
  | .issued s (.scalarWait p f) => o.token ⟨true,s,p,.scalarEnd,f⟩
  | .done s p _ (.setItem cross q f) _ =>
    (addressed h active s cross p q f).all fun k => !(o.token k)
  | .done s q _ (.waitItem cross p f) _ => o.token ⟨cross,s,p,.data q,f⟩
  | _ => true

def flag_law (h : Hardware D) active o e := flag_ok h active o e = true

def memory_law (h : Hardware D) (o : Observations D) : Event D → Prop
  | .issued s (.reserve space dims ls v) => h.allocation s space dims ls v ∧
    ∀ a ∈ ls, o.contents a = none
  | .done s p _ (.operation f args r w) delta =>
    (∀ a ∈ r ++ w, h.accessible s a ∧ ∃ v, o.contents a = some v) ∧
    (delta.map Prod.fst).Nodup ∧ (∀ a ∈ delta.map Prod.fst, a ∈ w) ∧
    ∃ inputs, traverse (sample o.contents) r = some inputs ∧ h.evaluate s p f args inputs delta
  | .done _ _ _ _ delta => delta = []
  | _ => True

def at_prefixes (h : Hardware D) active o (test : Observations D → Event D → Prop) t :=
  ∀ pre e post, t = pre ++ e :: post → test (history h active o pre) e

def A_sync (h : Hardware D) active o t :=
  at_prefixes h active o queue_law t ∧ at_prefixes h active o (flag_law h active) t

def trace_semantics (h : Hardware D) alloc (P : Program D) env m t :=
  let streams := P.map Prod.fst
  candidate h alloc P env t ∧ A_sync h streams (initial m) t ∧
    at_prefixes h streams (initial m) (memory_law h) t

def program_semantics (h : Hardware D) (params : Nat → Context) (P : Program D)
    (env : Nat → Environment D) m t :=
  well_formed h params P ∧
  (∀ s x, s ∈ P.map Prod.fst → (env s x).map category_of = params s x) ∧
  ∃ alloc, trace_semantics h alloc P env m t

def controls_finished (h : Hardware D) alloc (P : Program D) (env : Nat → Environment D) t :=
  ∀ sc ∈ P, control_plan h alloc sc.1 sc.2 (env sc.1) = (issued_by sc.1 t, true)

def terminated (h : Hardware D) alloc P env m t :=
  controls_finished h alloc P env t ∧
    ∀ s p, (history h (P.map Prod.fst) (initial m) t).pending s p = []

def deadlocked (h : Hardware D) P env m t :=
  (∃ alloc, trace_semantics h alloc P env m t) ∧
  ¬ (∃ alloc, trace_semantics h alloc P env m t ∧ terminated h alloc P env m t) ∧
  ∀ e alloc, ¬ trace_semantics h alloc P env m (t ++ [e])

def opened_access (o : Observations D) s p j r w :=
  ∃ f args, (o.pending s p)[j]? = some (.operation f args r w) ∧
    ((o.pending s p).take j).all open_item = true

def race (o : Observations D) :=
  ∃ s p j u q k r w r' w' a, (s,p,j) ≠ (u,q,k) ∧
    opened_access o s p j r w ∧ opened_access o u q k r' w' ∧
    ((a ∈ w ∧ a ∈ r' ++ w') ∨ (a ∈ r ∧ a ∈ w'))

theorem prefixes_append {h : Hardware D} {streams o test t u}
    (H : at_prefixes h streams o test (t ++ u)) : at_prefixes h streams o test t := by
  rintro pre e post rfl
  apply H pre e (post ++ u)
  simp

theorem trace_prefix_closed {h : Hardware D} {a P env m t u}
    (H : trace_semantics h a P env m (t ++ u)) : trace_semantics h a P env m t := by
  obtain ⟨⟨C,owners⟩,⟨Q,F⟩,M⟩ := H
  refine ⟨⟨?_,fun e he => owners e (List.mem_append_left _ he)⟩,
    ⟨prefixes_append Q,prefixes_append F⟩,prefixes_append M⟩
  intro sc hs
  obtain ⟨rest,eq⟩ := C sc hs
  exact ⟨issued_by sc.1 u ++ rest, by rw [eq, issued_append, List.append_assoc]⟩

theorem local_notification_origin (h : Hardware D) (streams : List Nat) (s p q f : Nat)
    (o : Observations D) (t : List (Event D))
    (B : o.token ⟨false,s,p,.data q,f⟩ = false)
    (T : (history h streams o t).token ⟨false,s,p,.data q,f⟩ = true) :
    ∃ j delta, Event.done s p j (.setItem false (.data q) f) delta ∈ t := by
  induction t generalizing o with
  | nil => simp [history,B] at T
  | cons e rest ih =>
    cases E : (after h streams o e).token ⟨false,s,p,.data q,f⟩ with
    | false =>
      obtain ⟨j,d,m⟩ := ih _ E T
      exact ⟨j,d,.tail _ m⟩
    | true =>
      cases e with
      | issued u a => cases a <;> simp [after,bits,B] at E
      | done u r j it delta =>
        cases it with
        | setItem cross dst flag =>
          cases cross <;> simp [after,bits,B,addressed] at E
          obtain ⟨rfl,rfl,rfl,rfl⟩ := E
          exact ⟨j,delta,.head _⟩
        | _ => simp [after,bits,B] at E

theorem local_wait_requires_new_set (h : Hardware D) active o s p q f j k dw dw' pre middle post
    (F : at_prefixes h active o (flag_law h active)
      (pre ++ Event.done s q j (.waitItem false p f) dw :: middle ++
        Event.done s q k (.waitItem false p f) dw' :: post)) :
    ∃ n delta, Event.done s p n (.setItem false (.data q) f) delta ∈ middle := by
  specialize F (pre ++ Event.done s q j (.waitItem false p f) dw :: middle)
    (.done s q k (.waitItem false p f) dw') post rfl
  rw [history_append] at F
  apply local_notification_origin h active s p q f
    (after h active (history h active o pre) (.done s q j (.waitItem false p f) dw)) middle _ F
  simp [after,bits]

end CoreTrace
