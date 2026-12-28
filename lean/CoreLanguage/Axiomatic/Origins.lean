import CoreLanguage.Axiomatic.Synchronization

namespace CoreTrace

-- 单个 block 内的发射身份。ordinal 从零开始，计入该流的所有 issued。
structure IssueId where
  stream : Nat
  ordinal : Nat
  deriving DecidableEq, Repr

inductive EventId where
  | issue (id : IssueId)
  | done (id : IssueId) (pipe : Nat)
  | internal (id : IssueId) (instruction : Nat)
  deriving DecidableEq, Repr

-- 来源是从历史派生的索引。队列所属的流已经确定，只需保存序号。
structure Origins (D : Domains) where
  count : Nat → Nat := fun _ => 0
  pending : Nat → Nat → List (Nat × Item D) := fun _ _ => []

namespace Origins
variable {D : Domains} (q : Origins D) (h : Hardware D)

def advance (e : Event D) : Origins D :=
  match e with
  | .issued u a =>
    { count := update q.count u (q.count u + 1)
      pending := fun s p => q.pending s p ++
        (arrival h u a s p).map (fun i => (q.count u, i)) }
  | .done u v j _ _ =>
    { q with pending := fun s p =>
        if s == u && p == v then remove_at j (q.pending s p) else q.pending s p }

def replay (t : List (Event D)) := t.foldl (fun r e => advance r h e) ({} : Origins D)

def identify : Event D → Option EventId
  | .issued s _ => some (.issue ⟨s,q.count s⟩)
  | .done s p j _ _ => (q.pending s p)[j]?.map fun x => .done ⟨s,x.1⟩ p

def Erases (o : Observations D) := ∀ s p, (q.pending s p).map Prod.snd = o.pending s p

theorem initial_erases (m : Memory D) : Erases {} (initial m) := fun _ _ => rfl

theorem erases_advance {o : Observations D} (ok : q.Erases o) (active : List Nat) (e : Event D) :
    (q.advance h e).Erases (after h active o e) := by
  intro s p
  cases e with
  | issued => simp [advance,after,List.map_map,Function.comp_def,ok s p]
  | done =>
    simp only [advance,after]
    split <;> simp [remove_at,ok s p]

theorem replay_append (t : List (Event D)) (e : Event D) :
    replay h (t ++ [e]) = (replay h t).advance h e := by simp [replay]

private theorem byLast {α : Type} {motive : List α → Prop} (t : List α)
    (nil : motive []) (snoc : ∀ t e, motive t → motive (t ++ [e])) : motive t := by
  rw [← List.reverse_reverse t]
  induction t.reverse with
  | nil => exact nil
  | cons e u ih => exact List.reverse_cons ▸ snoc _ e ih

theorem erase (active : List Nat) (m : Memory D) (t : List (Event D)) :
    (replay h t).Erases (history h active (initial m) t) := by
  induction t using byLast with
  | nil => exact initial_erases _
  | snoc t e ih =>
    rw [replay_append,history_append]
    exact erases_advance _ _ ih _ _

theorem count_issued (s : Nat) (t : List (Event D)) :
    (replay h t).count s = (issued_by s t).length := by
  induction t using byLast with
  | nil => rfl
  | snoc t e ih =>
    rw [replay_append,issued_append]
    cases e with
    | issued u a =>
      by_cases same : s = u
      · subst u; simp [advance,update,issued_by] at ih ⊢; exact ih
      · simp [advance,update,same,issued_by] at ih ⊢; exact ih
    | done => simpa [advance,issued_by] using ih

theorem Erases.find {r : Origins D} {o : Observations D} (ok : r.Erases o)
    {s p j : Nat} {i} (found : (o.pending s p)[j]? = some i) :
    ∃ n, (r.pending s p)[j]? = some (n,i) := by
  rw [← ok,List.getElem?_map] at found
  cases e : (r.pending s p)[j]? with
  | none => simp [e] at found
  | some x =>
    have eq : x.2 = i := by simpa [e] using found
    exact ⟨x.1,by rw [← eq]⟩

-- 每个存活条目的序号都指回该流实际发射过的动作。包括一次发射的多管道屏障。
theorem source (t : List (Event D)) (s p n : Nat) (i : Item D)
    (mem : (n,i) ∈ (replay h t).pending s p) :
    ∃ a, (issued_by s t)[n]? = some a ∧ i ∈ arrival h s a s p := by
  induction t using byLast with
  | nil => simp [replay] at mem
  | snoc t e ih =>
    rw [replay_append] at mem
    rw [issued_append]
    have old (m : (n,i) ∈ (replay h t).pending s p) :
        ∃ a, (issued_by s t ++ issued_by s [e])[n]? = some a ∧ i ∈ arrival h s a s p := by
      obtain ⟨a,get,arr⟩ := ih m
      exact ⟨a,by rw [List.getElem?_append_left (List.getElem?_eq_some_iff.mp get).1,get],arr⟩
    cases e with
    | issued u a =>
      rcases List.mem_append.mp mem with m|m
      · exact old m
      obtain ⟨x,hx,eq⟩ := List.mem_map.mp m
      have same : s = u := by
        apply Decidable.byContradiction
        intro ne
        cases a <;> simp [arrival,ne] at hx
      subst u
      cases eq
      exact ⟨a,by rw [count_issued,List.getElem?_append_right (by omega)]; simp [issued_by],hx⟩
    | done =>
      apply old
      simp only [advance] at mem
      split at mem
      · rcases List.mem_append.mp mem with l|r
        · exact List.mem_of_mem_take l
        · exact List.mem_of_mem_drop r
      · exact mem

-- 一个发射序号在每条管道中至多占一个位置。
theorem unique (t : List (Event D)) (s p : Nat) :
    (((replay h t).pending s p).map Prod.fst).Nodup := by
  induction t using byLast with
  | nil => exact List.nodup_nil
  | snoc t e ih =>
    rw [replay_append]
    cases e with
    | issued u a =>
      have fresh : (replay h t).count s ∉ ((replay h t).pending s p).map Prod.fst := by
        rw [count_issued]
        intro mem
        obtain ⟨⟨n,i⟩,hi,eq⟩ := List.mem_map.mp mem
        obtain ⟨_,get,_⟩ := source h t s p n i hi
        change n = _ at eq
        rw [eq,List.getElem?_eq_none (by omega)] at get
        contradiction
      by_cases same : s = u
      · subst u
        cases a <;> simp [advance,arrival,List.nodup_append,ih] <;>
          split <;> simp
        all_goals exact fun _ _ m _ eq => fresh (List.mem_map.mpr ⟨_,m,eq⟩)
      · cases a <;> simp [advance,arrival,same,ih]
    | done u v j i w =>
      simp only [advance]
      split
      · unfold remove_at
        rw [← List.eraseIdx_eq_take_drop_succ]
        exact ((List.eraseIdx_sublist _ _).map _).nodup ih
      · exact ih

theorem match_done (active : List Nat) (m : Memory D) (t : List (Event D))
    {s p j i patch} (law : queue_law (history h active (initial m) t) (.done s p j i patch)) :
    ∃ n a, (replay h t).identify (.done s p j i patch) = some (.done ⟨s,n⟩ p) ∧
      (issued_by s t)[n]? = some a ∧ i ∈ arrival h s a s p := by
  obtain ⟨n,get⟩ := (erase h active m t).find law.1
  obtain ⟨a,src⟩ := source h t s p n i (List.mem_of_getElem? get)
  exact ⟨n,a,by simp [identify,get],src⟩

end Origins
end CoreTrace
