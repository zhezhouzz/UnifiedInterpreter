import VectorProof

namespace RoPE.Fine
open CoreTrace Pipeline General SingleStream Completion

variable {A : Type} {b : Body A} {d : Inputs (Block A)}
  {s : State A} {o : Obs (Block A)} {xs : List (Action (Domain A))}
  {goal : Obs (Block A) → Bool}

abbrev Cert (d : Inputs (Block A)) (o : Obs (Block A)) xs goal :=
  Good (engine d) [0] (fill (hw d) 0 o xs) goal

abbrev Sync (d : Inputs (Block A)) (o : Obs (Block A)) (e : Outer A) :=
  queue_law o e ∧ flag_law (hw d) [0] o e

theorem slot_mem (cert : Cert d o xs goal) {p j i delta}
    (valid : Sync d o (.done 0 p j i delta)) :
    Slot.mk 0 p j i ∈ slots (h := hw d) [0] (fill (hw d) 0 o xs) ∧
    eligible d (fill (hw d) 0 o xs) ⟨0,p,j,i⟩ = true := by
  obtain ⟨get,pos⟩ := extend_queue (h := hw d) (s := 0) (xs := xs) valid.1.1 valid.1.2
  refine ⟨(mem_slots _ _ cert.1 _ _ _ _).mpr ((visible_get pos).trans get),?_⟩
  exact (Bool.and_eq_true _ _).mpr ⟨pos,by cases i <;> exact valid.2⟩

-- 检查器在补齐发射的队列上穷举。把检查结果限制回真实前缀。
theorem isolate (cert : Cert d o xs goal) {j op args r w delta}
    (valid : Sync d o (.done 0 Pipe.vec j (.operation op args r w) delta)) :
    j = 0 ∧ (Item.operation op args r w : Item (Domain A)) = vec ∧
    (∃ cs x, o.contents Addr.ubCS = some (buffer cs) ∧ o.contents Addr.ubX = some (buffer x)) ∧
    ∀ p k i patch, Sync d o (.done 0 p k i patch) → p = Pipe.vec ∧ k = 0 := by
  obtain ⟨m,_⟩ := slot_mem cert valid
  have busy : ¬ drained (fill (hw d) 0 o xs) := by
    intro clear
    unfold drained at clear
    simp [slots,clear,visible] at m
  have proof : audit d (fill (hw d) 0 o xs) = true := cert.audit busy
  have atV := List.all_eq_true.mp proof _ m
  simp only [isolated,Bool.and_eq_true,beq_iff_eq,List.isEmpty_iff,List.all_eq_true] at atV
  obtain ⟨⟨⟨⟨⟨⟨pos,rfl⟩,rfl⟩,rfl⟩,rfl⟩,banks⟩,onlyV⟩ := atV
  refine ⟨pos,rfl,?_,?_⟩
  · simp only [fill] at banks
    split at banks
    · exact ⟨_,_,by assumption,by assumption⟩
    · contradiction
  · intro p k i patch other
    obtain ⟨mem,ready⟩ := slot_mem cert other
    have forced := onlyV _ mem
    rw [ready] at forced
    simpa using forced

def front (o : Obs (Block A)) := (o.pending 0 Pipe.vec)[0]? = some vec

theorem front_sync (d : Inputs (Block A)) (ready : front o) :
    Sync d o (.done 0 Pipe.vec 0 vec []) := ⟨⟨ready,rfl⟩,rfl⟩

inductive Sim (b : Body A) (d : Inputs (Block A)) (o : Obs (Block A)) : State A → Prop where
  | idle (q : Origins (Domain A)) (erases : q.Erases o) : Sim b d o { obs := o, origins := q }
  | running {u : State A} {n : Nat} (cs x : Block A)
      (head : VF.head (machine b) u (call n)) (sync : VF.SameSync u.obs o)
      (erases : u.origins.Erases o)
      (hc : o.contents Addr.ubCS = some (buffer cs))
      (hx : o.contents Addr.ubX = some (buffer x))
      (inv : Consistent b d.vf cs x n u)
      (rest : ∀ a, a ≠ Addr.ubX → u.obs.contents a = o.contents a) : Sim b d o u

theorem Sim.erases (sim : Sim b d o s) : s.origins.Erases o := by
  cases sim with
  | idle _ eq | running _ _ _ _ eq => exact eq

theorem front_of_head {n : Nat} (erases : s.origins.Erases o)
    (head : VF.head (machine b) s (call n)) : front o := by
  change (s.origins.pending 0 Pipe.vec)[0]? = some (n,vec) at head
  unfold front
  rw [← erases 0 Pipe.vec,List.getElem?_map,head]
  rfl

theorem Sim.sync (sim : Sim b d o s) : VF.SameSync s.obs o := by
  cases sim with
  | idle => exact ⟨rfl,rfl⟩
  | running _ _ _ eq => exact eq

theorem Sim.inputs (sim : Sim b d o s) (cert : Cert d o xs goal) {n : Nat}
    (ready : VF.head (machine b) s (call n)) :
    ∃ cs x, o.contents Addr.ubCS = some (buffer cs) ∧ o.contents Addr.ubX = some (buffer x) ∧
      Consistent b d.vf cs x n s ∧ ∀ a, a ≠ Addr.ubX → s.obs.contents a = o.contents a := by
  have queue := front_of_head sim.erases ready
  cases sim with
  | idle =>
    obtain ⟨cs,x,hc,hx⟩ := (isolate cert (front_sync d queue)).2.2.1
    exact ⟨cs,x,hc,hx,.initial hc hx,fun _ _ => rfl⟩
  | @running u k cs x first _ _ hc hx inv rest =>
    have eq : k = n := congrArg Prod.fst (Option.some.inj (first.symm.trans ready))
    subst k
    exact ⟨cs,x,hc,hx,inv,rest⟩

abbrev fineHW (d : Inputs (Block A)) := runtime A d.perSeq

theorem Sim.internal (sim : Sim b d o s) (cert : Cert d o xs goal) (ok : Correct b d.vf)
    {c t v} (step : VF.step (machine b) (fineHW d) [0] s (.internal c t v)) :
    Sim b d o (VF.record (machine b) s c t v) := by
  obtain ⟨⟨stream,n⟩,item⟩ := c
  obtain ⟨_,bound,_⟩ := step.1
  obtain ⟨rfl,rfl,_⟩ := resolve_iff.mp bound
  have ready : VF.head (machine b) s (call n) := step.2.1.1
  obtain ⟨cs,x,hc,hx,inv,rest⟩ := sim.inputs cert ready
  obtain ⟨next,unchanged⟩ := inv.advance ok step
  have eq := VF.next_sync (machine b) (fineHW d) [0] s (.internal (call n) t v)
  exact .running cs x ready ⟨eq.pending.trans sim.sync.pending,eq.token.trans sim.sync.token⟩
    sim.erases hc hx next (fun a ne => (unchanged a ne).trans (rest a ne))

theorem Sim.safe (sim : Sim b d o s) (cert : Cert d o xs goal) :
    initialized_reads s.obs ∧ ¬ race s.obs := by
  obtain ⟨init,free⟩ := safety cert
  have pending := sim.sync.pending
  refine ⟨?_,by simpa only [race,opened_access,pending] using free⟩
  intro u p j r w acc a mem
  obtain ⟨z,eq⟩ := init u p j r w (by simpa only [opened_access,pending] using acc) a mem
  cases sim with
  | idle => exact ⟨z,eq⟩
  | running cs x head sync _ hc hx inv rest =>
    by_cases same : a = Addr.ubX
    · subst a
      obtain ⟨y,hy,_⟩ := inv.memory
      exact ⟨_,hy⟩
    · exact ⟨z,(rest a same).trans eq⟩

theorem Sim.end_eq (sim : Sim b d o s) (empty : drained o) : s.obs = o := by
  cases sim with
  | idle => rfl
  | running _ _ head _ erases =>
    have stuck := front_of_head erases head
    simp [front,empty 0 Pipe.vec] at stuck


abbrev issue (a : Action (Domain A)) : Outer A := .issued 0 a
abbrev done (p j : Nat) (i : Item (Domain A)) (delta : Patch (Domain A)) : Outer A :=
  .done 0 p j i delta
abbrev advance (d : Inputs (Block A)) (o : Obs (Block A)) (e : Outer A) := after (hw d) [0] o e
abbrev move (b : Body A) (d : Inputs (Block A)) := VF.next (machine b) (fineHW d) [0]
abbrev legalStep (b : Body A) (d : Inputs (Block A)) := VF.step (machine b) (fineHW d) [0]

theorem issue_step (sim : Sim b d o s) {a} (ok : simple (hw d) 0 a = true) :
    allowed (hw d) [0] o (issue a) ∧ legalStep b d s (.outer (issue a)) ∧
    Sim b d (advance d o (issue a)) (move b d s (.outer (issue a))) := by
  have quiet : ∀ z : Obs (Block A), (advance d z (issue a)).contents = z.contents := by
    intro z; cases a <;> simp [simple] at ok <;> rfl
  have same (z : Obs (Block A)) : after (fineHW d) [0] z (issue a) = advance d z (issue a) := by
    cases a with
    | fence scope => cases scope <;> rfl
    | _ => rfl
  refine ⟨?_,?_,?_⟩
  · cases a <;> simp [simple] at ok <;> exact ⟨trivial,rfl,trivial,trivial⟩
  · cases a <;> simp [simple] at ok <;>
      exact ⟨by intro h; contradiction,⟨trivial,rfl⟩,fun _ => trivial,trivial,fun _ => trivial⟩
  · have origins : (move b d s (.outer (issue a))).origins.Erases (advance d o (issue a)) := by
      rw [← same]
      exact Origins.erases_advance _ (fineHW d) sim.erases [0] (issue a)
    change Sim b d _ { s with
      obs := after (fineHW d) [0] s.obs (issue a)
      origins := s.origins.advance (fineHW d) (issue a) }
    rw [same]
    cases sim with
    | idle => exact .idle _ origins
    | @running u n cs x head eq _ hc hx inv rest =>
      refine .running (n := n) cs x ?_ (VF.after_sync (hw d) [0] eq (issue a)) origins
        (by rw [quiet]; exact hc) (by rw [quiet]; exact hx) ?_ ?_
      · change (s.origins.pending 0 Pipe.vec)[0]? = some (n,vec) at head
        change (s.origins.pending 0 Pipe.vec ++ _)[0]? = some (n,vec)
        rw [List.getElem?_append_left (List.getElem?_eq_some_iff.mp head).1,head]
      · refine ⟨by simp only [quiet]; exact inv.coeff,inv.recorded,inv.changed,?_,inv.others⟩
        simp only [quiet]; exact inv.memory
      · simp only [quiet]; exact rest

variable {p j : Nat} {i : Item (Domain A)} {delta : Patch (Domain A)}

theorem sync_done (sim : Sim b d o s) :
    VF.sync (machine b) (fineHW d) [0] s (.outer (done p j i delta)) ↔
    Sync d o (done p j i delta) := by
  cases i <;> simp only [VF.sync,Sync,queue_law,sim.sync.pending,flag_law,flag_ok,sim.sync.token]
  rfl

theorem idle_of_other (sim : Sim b d o s) (cert : Cert d o xs goal)
    (syn : Sync d o (done p j i delta)) (other : VF.retiring (machine b) (done p j i delta) = false) :
    ∃ q : Origins (Domain A), q.Erases o ∧ s = { obs := o, origins := q } := by
  cases sim with
  | idle q erases => exact ⟨q,erases,rfl⟩
  | running cs x head _ erases =>
    have ready := front_of_head erases head
    obtain ⟨rfl,rfl⟩ := (isolate cert (front_sync d ready)).2.2.2 _ _ _ _ syn
    have eq := Option.some.inj (syn.1.1.symm.trans ready)
    subst i; contradiction

theorem ordinary (cert : Cert d o xs goal) (syn : Sync d o (done p j i delta))
    (other : VF.retiring (machine b) (done p j i delta) = false)
    (q : Origins (Domain A)) (erases : q.Erases o) :
    let u : State A := { obs := o, origins := q }
    (legalStep b d u (.outer (done p j i delta)) ↔ allowed (hw d) [0] o (done p j i delta)) ∧
    Sim b d (advance d o (done p j i delta)) (move b d u (.outer (done p j i delta))) := by
  have mem : memory_law (fineHW d) o (done p j i delta) ↔ memory_law (hw d) o (done p j i delta) := by
    cases i with
    | operation op args r w =>
      obtain ⟨m,_⟩ := slot_mem cert syn
      have busy : ¬ drained (fill (hw d) 0 o xs) := by
        intro clear; unfold drained at clear; simp [slots,clear,visible] at m
      have proof : audit d (fill (hw d) 0 o xs) = true := cert.audit busy
      have atV := List.all_eq_true.mp proof _ m
      cases p with
      | zero =>
        obtain ⟨_,eq,_⟩ := isolate cert syn
        obtain ⟨rfl,rfl,rfl,rfl⟩ := Item.operation.inj eq
        contradiction
      | succ p =>
        have ne : op ≠ Op.rotate := by
          simpa using (Bool.and_eq_true _ _).mp atV |>.1
        match op with
        | 0 | 1 | _+3 => rfl
        | 2 => contradiction
    | _ => rfl
  have eq : after (fineHW d) [0] o (done p j i delta) = advance d o (done p j i delta) := by
    cases i <;> rfl
  dsimp only
  constructor
  · have laws := (sync_done (i := i) (Sim.idle (b := b) (d := d) (o := o) q erases)).mpr syn
    constructor
    · exact fun a => ⟨syn.1,syn.2,mem.mp ⟨a.2.2.1 other,a.2.2.2.2 other⟩⟩
    · exact fun a => ⟨fun t => by rw [other] at t; contradiction,laws,
        fun _ => (mem.mpr a.2.2).1,trivial,fun _ => (mem.mpr a.2.2).2⟩
  · simp only [move,VF.next,other,eq,Bool.false_eq_true,if_false]
    apply Sim.idle
    rw [← eq]
    exact Origins.erases_advance _ _ erases _ _

def patch (y : Block A) : Patch (Domain A) := [(Addr.ubX,buffer y)]

theorem rotate_allowed {cs x : Block A} (head : front o)
    (hc : o.contents Addr.ubCS = some (buffer cs)) (hx : o.contents Addr.ubX = some (buffer x)) :
    allowed (hw d) [0] o (done Pipe.vec 0 vec (patch (d.vf cs x))) := by
  refine ⟨⟨head,rfl⟩,rfl,(effect_iff (engine d) _ _ _ _ _ _).mp ?_⟩
  simp [effect,vec,engine,hc,hx,snapshot,traverse,sample,transfer,patch,buffer,data,
    Addr.ubX,Addr.ubCS,Op.rotate]

theorem retire_eq {y : Block A} (eq : VF.SameSync s.obs o)
    (erases : s.origins.Erases o) {n : Nat} (ready : VF.head (machine b) s (call n))
    (others : Only n s)
    (mem : s.obs.contents = update o.contents Addr.ubX (some (buffer y))) :
    Sim b d (advance d o (done Pipe.vec 0 vec (patch y)))
      (move b d s (.outer (done Pipe.vec 0 vec []))) := by
  have same : after (fineHW d) [0] s.obs (done Pipe.vec 0 vec []) =
      advance d o (done Pipe.vec 0 vec (patch y)) := by
    apply Observations.ext
    · simp only [advance,done,after,eq.pending]
    · exact eq.token
    · exact mem
  have key : s.origins.identify (done Pipe.vec 0 vec []) = some (.done ⟨0,n⟩ Pipe.vec) := by
    change (s.origins.pending 0 Pipe.vec)[0]? = some (n,vec) at ready
    simp [Origins.identify,ready]
  have cleared : (fun id : IssueId => if id = ⟨0,n⟩ then ({} : VF.Frame (Payload A))
      else s.frames id) = fun _ => {} := by
    funext id
    split
    · rfl
    · exact others id (by assumption)
  have ret : VF.retiring (machine b) (done Pipe.vec 0 vec []) = true := rfl
  simp only [move,VF.next,ret,if_true,key,cleared,same]
  apply Sim.idle
  intro u p
  exact Origins.erases_advance _ (fineHW d) erases [0] (done Pipe.vec 0 vec []) u p

theorem forward_done (sim : Sim b d o s) (cert : Cert d o xs goal) (ok : Correct b d.vf)
    (step : legalStep b d s (.outer (done p j i delta))) :
    ∃ out, allowed (hw d) [0] o (done p j i out) ∧
      Sim b d (advance d o (done p j i out)) (move b d s (.outer (done p j i delta))) := by
  have syn := (sync_done sim).mp step.2.1
  cases ret : VF.retiring (machine b) (done p j i delta) with
  | false =>
    obtain ⟨q,erases,rfl⟩ := idle_of_other sim cert syn ret
    have result := ordinary cert syn ret q erases
    exact ⟨delta,result.1.mp step,result.2⟩
  | true =>
    obtain ⟨⟨⟨u,n⟩,item⟩,f,eq,ready,res,_,all⟩ := step.1 ret
    change VF.body (machine b) u item = some f at res
    obtain ⟨rfl,rfl,rfl⟩ := resolve_iff.mp res
    obtain ⟨_,rfl,rfl,rfl,rfl⟩ := CoreTrace.Event.done.inj eq
    have head := front_of_head (n := n) sim.erases ready
    obtain ⟨cs,x,hc,hx,inv,rest⟩ := sim.inputs cert (n := n) ready
    refine ⟨_,rotate_allowed head hc hx,retire_eq sim.sync sim.erases (n := n) ready inv.others ?_⟩
    funext k
    by_cases hk : k = Addr.ubX
    · subst k; exact (inv.finished ok all).trans (by simp [update])
    · exact (rest k hk).trans (by simp [update,hk])

abbrev walk (b : Body A) (d : Inputs (Block A)) := VF.history (machine b) (fineHW d) [0]
abbrev steps (b : Body A) (d : Inputs (Block A)) := VF.Steps (machine b) (fineHW d) [0]

theorem backward_done (sim : Sim b d o s) (cert : Cert d o xs goal) (ok : Correct b d.vf)
    (step : allowed (hw d) [0] o (done p j i delta)) :
    ∃ t, steps b d s t ∧ issued_by 0 (VF.project t) = [] ∧
      (∀ e ∈ VF.project t, owner e = 0) ∧ Sim b d (advance d o (done p j i delta)) (walk b d s t) := by
  have syn : Sync d o (done p j i delta) := ⟨step.1,step.2.1⟩
  cases ret : VF.retiring (machine b) (done p j i delta) with
  | false =>
    obtain ⟨q,erases,rfl⟩ := idle_of_other sim cert syn ret
    have result := ordinary cert syn ret q erases
    exact ⟨[.outer (done p j i delta)],⟨result.1.mpr step,trivial⟩,rfl,
      by simp [VF.project,done,owner],result.2⟩
  | true =>
    have hp : p = Pipe.vec := by
      simp only [VF.retiring,Bool.and_eq_true,beq_iff_eq] at ret
      exact ret.1
    subst p
    cases i <;> try contradiction
    case operation op args r w =>
      obtain ⟨rfl,eq,_⟩ := isolate cert syn
      obtain ⟨rfl,rfl,rfl,rfl⟩ := Item.operation.inj eq
      have head : front o := syn.1.1
      obtain ⟨n,get⟩ := sim.erases.find head
      have ready : VF.head (machine b) s (call n) := get
      obtain ⟨cs,x,hc,hx,inv,rest⟩ := sim.inputs cert ready
      have actual := (effect_iff (engine d) _ _ _ _ _ _).mpr step.2.2
      have expected := (effect_iff (engine d) _ _ _ _ _ _).mpr
        (rotate_allowed (d := d) head hc hx).2.2
      have eq' := Option.some.inj (actual.symm.trans expected)
      subst delta
      obtain ⟨extra,legal,pr,all,orig,others,eqSync,contents⟩ := complete (fineHW d) ok inv ready
      let u := walk b d s extra
      let e := done (A := A) Pipe.vec 0 vec []
      have sync : VF.SameSync u.obs o :=
        ⟨eqSync.pending.trans sim.sync.pending,eqSync.token.trans sim.sync.token⟩
      have frontEnd : VF.head (machine b) u (call n) := by
          unfold VF.head; rw [show u.origins = s.origins from orig]; exact ready
      have allowedEnd : legalStep b d u (.outer e) := by
        refine ⟨fun _ => ⟨call n,function b,rfl,frontEnd,rfl,unique ok,all⟩,
          ⟨⟨?_,rfl⟩,rfl⟩,fun h => by contradiction,trivial,fun h => by contradiction⟩
        rw [sync.pending]; exact head
      refine ⟨extra ++ [.outer e],(VF.steps_append ..).mpr ⟨legal,allowedEnd,trivial⟩,
        by rw [VF.project_append,pr]; rfl,by rw [VF.project_append,pr]; simp [e,VF.project,done,owner],?_⟩
      unfold walk VF.history
      rw [List.foldl_append]
      refine retire_eq (s := u) sync (by rw [show u.origins = s.origins from orig]; exact sim.erases) frontEnd others (contents.trans ?_)
      funext a
      by_cases ha : a = Addr.ubX
      · simp [update,ha]
      · simp [update,ha,rest a ha]

def Owned (t : List (Outer A)) := ∀ e ∈ t, owner e = 0

theorem forward (ok : Correct b d.vf) (t : Trace A) (sim : Sim b d o s)
    (legal : steps b d s t) (own : Owned (VF.project t))
    (quiet : (issued_by 0 (VF.project t) ++ xs).all (simple (hw d) 0) = true)
    (cert : Cert d o (issued_by 0 (VF.project t) ++ xs) goal) :
    ∃ u : List (Outer A), checked (hw d) [0] o u ∧ Owned u ∧
      issued_by 0 u = issued_by 0 (VF.project t) ∧
      Sim b d (history (hw d) [0] o u) (walk b d s t) := by
  induction t generalizing o s with
  | nil => exact ⟨[],trivial,by simp [Owned],rfl,sim⟩
  | cons e t ih =>
    cases e with
    | internal id tag value => exact ih (sim.internal cert ok legal.1) legal.2 own quiet cert
    | outer e =>
      change Owned (e :: VF.project t) at own
      obtain ⟨first,tail⟩ := List.forall_mem_cons.mp own
      cases e with
      | issued sender a =>
        change sender = 0 at first; subst sender
        have issued : issued_by 0 (VF.project (.outer (issue a) :: t)) =
            a :: issued_by 0 (VF.project t) := by simp [VF.project,issue,issued_by]
        rw [issued,List.cons_append] at cert quiet
        simp only [List.all_cons,Bool.and_eq_true] at quiet
        unfold Cert at cert
        rw [fill_cons quiet.1] at cert
        obtain ⟨step,_,same⟩ := issue_step sim quiet.1
        obtain ⟨u,ck,owners,iss,last⟩ := ih same legal.2 tail quiet.2 cert
        refine ⟨issue a :: u,⟨step,ck⟩,List.forall_mem_cons.mpr ⟨rfl,owners⟩,?_,last⟩
        rw [issued]; simp [issue,issued_by] at iss ⊢; exact iss
      | done sender p j i delta =>
        change sender = 0 at first; subst sender
        obtain ⟨out,step,same⟩ := forward_done sim cert ok legal.1
        have sub : Cert d (advance d o (done p j i out)) (issued_by 0 (VF.project t) ++ xs) goal := by
          unfold Cert advance; rw [fill_done step.1]; exact cert.done (extend_done step)
        obtain ⟨u,ck,owners,iss,last⟩ := ih same legal.2 tail quiet sub
        exact ⟨done p j i out :: u,⟨step,ck⟩,List.forall_mem_cons.mpr ⟨rfl,owners⟩,iss,last⟩

theorem backward (ok : Correct b d.vf) (u : List (Outer A)) (sim : Sim b d o s)
    (legal : checked (hw d) [0] o u) (own : Owned u)
    (quiet : (issued_by 0 u).all (simple (hw d) 0) = true)
    (cert : Cert d o (issued_by 0 u) goal) :
    ∃ t : Trace A, steps b d s t ∧ Owned (VF.project t) ∧
      issued_by 0 (VF.project t) = issued_by 0 u ∧
      Sim b d (history (hw d) [0] o u) (walk b d s t) := by
  induction u generalizing o s with
  | nil => exact ⟨[],trivial,by simp [Owned,VF.project],rfl,sim⟩
  | cons e u ih =>
    obtain ⟨first,tail⟩ := List.forall_mem_cons.mp own
    cases e with
    | issued sender a =>
      change sender = 0 at first; subst sender
      have issued : issued_by 0 (issue a :: u) = a :: issued_by 0 u := by simp [issue,issued_by]
      rw [issued] at cert quiet
      simp only [List.all_cons,Bool.and_eq_true] at quiet
      unfold Cert at cert
      rw [fill_cons quiet.1] at cert
      obtain ⟨_,step,same⟩ := issue_step sim quiet.1
      obtain ⟨t,ck,owners,iss,last⟩ := ih same legal.2 tail quiet.2 cert
      refine ⟨.outer (issue a) :: t,⟨step,ck⟩,?_,?_,last⟩
      · change Owned (issue a :: VF.project t)
        exact List.forall_mem_cons.mpr ⟨rfl,owners⟩
      · rw [issued]; simp [VF.project,issue,issued_by] at iss ⊢; exact iss
    | done sender p j i delta =>
      change sender = 0 at first; subst sender
      obtain ⟨pre,step,empty,owned,same⟩ := backward_done sim cert ok legal.1
      have sub : Cert d (advance d o (done p j i delta)) (issued_by 0 u) goal := by
        unfold Cert advance; rw [fill_done legal.1.1]; exact cert.done (extend_done legal.1)
      obtain ⟨t,ck,owners,iss,last⟩ := ih same legal.2 tail quiet sub
      refine ⟨pre ++ t,(VF.steps_append ..).mpr ⟨step,ck⟩,?_,?_,?_⟩
      · rw [VF.project_append]
        exact fun e mem => (List.mem_append.mp mem).elim (owned e) (owners e)
      · rw [VF.project_append,issued_append,empty,List.nil_append]; exact iss
      · unfold walk VF.history; rw [List.foldl_append]; exact last


variable {shape : Shape} {block : Fin shape.grid} {allocator : Allocator (Domain A)} {t : Trace A}

abbrev Legal (b : Body A) (d : Inputs (Block A)) (shape : Shape) (block : Fin shape.grid)
    (allocator : Allocator (Domain A)) :=
  VF.trace_semantics (machine b) (fineHW d) allocator (kernel shape block) env (image d)

abbrev Finished (b : Body A) (d : Inputs (Block A)) (shape : Shape) (block : Fin shape.grid)
    (allocator : Allocator (Domain A)) :=
  VF.terminated (machine b) (fineHW d) allocator (kernel shape block) env (image d)

abbrev last (b : Body A) (d : Inputs (Block A)) (t : Trace A) :=
  (walk b d (VF.start (image d)) t).obs

-- 对任意前缀，队列与同步已允许的普通操作都有具体源数据和已分配的目标。
theorem Sim.dma_prepared (sim : Sim b d o s) (cert : Cert d o xs goal) {op args r w}
    (syn : VF.sync (machine b) (fineHW d) [0] s
      (.outer (done p j (.operation op args r w) []))) (ne : p ≠ Pipe.vec) :
    prepared s.obs op = true := by
  have sync := (sync_done sim).mp syn
  have other : VF.retiring (machine b) (done p j (.operation op args r w) []) = false := by
    simp [VF.retiring,machine,ne]
  obtain ⟨q,_,rfl⟩ := idle_of_other sim cert sync other
  obtain ⟨m,eligibleNow⟩ := slot_mem cert sync
  have busy : ¬ drained (fill (hw d) 0 o xs) := by
    intro empty
    unfold drained at empty
    simp [slots,empty,visible] at m
  have auditNow : audit d (fill (hw d) 0 o xs) = true := cert.audit busy
  have atD := List.all_eq_true.mp auditNow _ m
  cases p with
  | zero => contradiction
  | succ p =>
    simp only [isolated,eligibleNow,Bool.not_true,Bool.false_or,Bool.and_eq_true] at atD
    exact atD.2

structure Verified (b : Body A) (d : Inputs (Block A)) (shape : Shape) (block : Fin shape.grid)
    (allocator : Allocator (Domain A)) (t : Trace A) : Prop where
  safe : initialized_reads (last b d t) ∧ ¬ race (last b d t)
  vfReady : ∀ n, VF.head (machine b) (walk b d (VF.start (image d)) t) (call n) →
    ∃ cs x, Consistent b d.vf cs x n (walk b d (VF.start (image d)) t)
  dmaReady : ∀ p j op args r w, VF.sync (machine b) (fineHW d) [0] (walk b d (VF.start (image d)) t)
    (.outer (done p j (.operation op args r w) [])) → p ≠ Pipe.vec → prepared (last b d t) op = true
  refineTrace : Finished b d shape block allocator t →
    ∃ u, Pipeline.Legal shape d block u ∧ Pipeline.Finished shape d block u ∧ last b d t = lastObs d u
  extend : ∃ rest, Legal b d shape block allocator (t ++ rest) ∧ Finished b d shape block allocator (t ++ rest)

theorem verified (ok : Correct b d.vf) (legal : Legal b d shape block allocator t) :
    Verified b d shape block allocator t := by
  obtain ⟨⟨plans,owners⟩,ck⟩ := (VF.legal_iff ..).mp legal
  have own : Owned (VF.project t) := fun e he => List.mem_singleton.mp (owners e he)
  have bound : is_prefix (issued_by 0 (VF.project t)) (actions (Tile := Block A) (shape.ids block)) := by
    have h : is_prefix (issued_by 0 (VF.project t))
        (control_plan (fineHW d) allocator 0 (cmd shape block) (env 0)).1 := plans _ (.head _)
    rwa [show fineHW d = hardware (Tile := Block A) (dma d.perSeq) from rfl,plan] at h
  obtain ⟨rest,issued⟩ := bound
  have quiet := simple_actions d (shape.ids block)
  have cert : Cert d (initial (image d)) (actions (shape.ids block))
      (post (finalLog d (shape.ids block) [])) := by
    refine ⟨full_covered _ quiet,(shape.ids block).length * 10 + 5,?_⟩
    rw [full]
    exact loop_invariant d _ [] .uninit .uninit
  rw [issued] at quiet cert
  obtain ⟨u,check,owned,iss,sim⟩ := forward ok t (.idle {} (Origins.initial_erases _)) ck own quiet cert
  rw [← iss] at cert quiet
  have preserved : Cert d (lastObs d u) rest (post (finalLog d (shape.ids block) [])) :=
    invariant check owned quiet cert
  refine ⟨sim.safe preserved,?_,fun _ _ _ _ _ _ => sim.dma_prepared preserved,?_,?_⟩
  · intro n head
    obtain ⟨cs,x,_,_,inv,_⟩ := sim.inputs preserved head
    exact ⟨cs,x,inv⟩
  · intro term
    have planEnd : control_plan (fineHW d) allocator 0 (cmd shape block) (env 0) =
        (issued_by 0 (VF.project t),true) := term.1 _ (.head _)
    rw [show fineHW d = hardware (Tile := Block A) (dma d.perSeq) from rfl,plan] at planEnd
    have finished : control_plan (hw d) alloc 0 (cmd shape block) (env 0) =
        (issued_by 0 u,true) := by rw [iss]; exact (plan shape _ _ _).trans planEnd
    have empty : drained (lastObs d u) := by
      intro s p
      change (history (hw d) [0] (initial (image d)) u).pending s p = []
      rw [← sim.sync.pending]
      exact term.2 s p
    refine ⟨u,⟨⟨?_,fun e he => List.mem_singleton.mpr (owned e he)⟩,checked_laws check⟩,
      ⟨?_,empty⟩,sim.end_eq empty⟩
    · intro entry mem; obtain rfl := List.mem_singleton.mp mem
      exact ⟨[],by simp [finished]⟩
    · intro entry mem; obtain rfl := List.mem_singleton.mp mem
      exact finished
  · rw [List.all_append,Bool.and_eq_true] at quiet
    have suffix := fragment_append (emit_rest (o := lastObs d u) quiet.2)
      (fun _ eq => eq.symm ▸ preserved.finish)
    rw [List.append_nil] at suffix
    obtain ⟨extra,valid,others,issuedExtra,empty,_⟩ := suffix
    obtain ⟨more,steps',owned',iss',lastSim⟩ := backward ok extra sim valid others
      (by rw [issuedExtra]; exact quiet.2) (goal := post (finalLog d (shape.ids block) []))
      (by rw [issuedExtra]; exact preserved)
    have finished : control_plan (fineHW d) allocator 0 (cmd shape block) (env 0) =
        (issued_by 0 (VF.project (t ++ more)),true) := by
      rw [show fineHW d = hardware (Tile := Block A) (dma d.perSeq) from rfl,plan,
        VF.project_append,issued_append,iss',issuedExtra,issued]
    refine ⟨more,(VF.legal_iff ..).mpr ⟨⟨?_,?_⟩,(VF.steps_append ..).mpr ⟨ck,steps'⟩⟩,?_,?_⟩
    · intro entry mem; obtain rfl := List.mem_singleton.mp mem
      exact ⟨[],by simp [finished]⟩
    · rw [VF.project_append]
      exact fun e he => List.mem_singleton.mpr ((List.mem_append.mp he).elim (own e) (owned' e))
    · intro entry mem; obtain rfl := List.mem_singleton.mp mem
      exact finished
    · intro s p
      unfold VF.history; rw [List.foldl_append]
      exact (congrFun (congrFun lastSim.sync.pending s) p).trans (empty s p)

theorem progress (ok : Correct b d.vf) (legal : Legal b d shape block allocator t) :
    Finished b d shape block allocator t ∨ ∃ e, Legal b d shape block allocator (t ++ [e]) := by
  obtain ⟨rest,h,endRun⟩ := (verified ok legal).extend
  cases rest with
  | nil => exact .inl (by simpa using endRun)
  | cons e rest =>
    exact .inr ⟨e,VF.prefix_closed _ _ (u := rest) (by simpa using h)⟩

theorem no_deadlock (ok : Correct b d.vf) :
    ¬ VF.deadlocked (machine b) (fineHW d) (kernel shape block) env (image d) t := by
  rintro ⟨⟨a,legal⟩,noEnd,noStep⟩
  rcases progress ok legal with term | ⟨e,step⟩
  · exact noEnd ⟨a,legal,term⟩
  · exact noStep e a step


section Grid
variable {vf : Block A → Block A → Block A} {X CS : Nat → A} {traces : Traces shape A}

abbrev Run (b : Body A) (shape : Shape) (X CS : Nat → A) :=
  execution b shape X CS (kernel shape)

def state (run : VF.GridExecution (Domain A) (Payload A) shape.grid) (t : Traces shape A)
    (i : Fin shape.grid) :=
  (VF.history run.machine run.hw ((run.program i).map Prod.fst) (VF.start run.memory) (t i)).obs

def log (b : Body A) (shape : Shape) (X CS : Nat → A) (t : Traces shape A) (i : Fin shape.grid) :=
  logOf (state (shape := shape) (Run b shape X CS) t i)

def writeCount (b : Body A) (shape : Shape) (X CS : Nat → A) (t : Traces shape A)
    (block : Fin shape.grid) (addr : Nat) :=
  ((log b shape X CS t block).map Prod.fst).count (addr / (4 * shape.H * 128))

def out (b : Body A) (shape : Shape) (X CS : Nat → A) (t : Traces shape A) (addr : Nat) :=
  let size := 4 * shape.H * 128
  let tile := addr / size
  let offset := addr % size
  ((log b shape X CS t (ownerOf shape tile)).lookup tile).map fun value =>
    value (offset / 64) ⟨offset % 64,by omega⟩

theorem grid_can_finish (ok : Correct b vf) (legal : (Run b shape X CS).Launch traces) :
    ∃ rest : Traces shape A,
      (Run b shape X CS).Launch (fun i => traces i ++ rest i) ∧
      (Run b shape X CS).DoneGrid (fun i => traces i ++ rest i) := by
  have ext := fun i => (verified (d := inputs vf shape X CS) (shape := shape) (block := i)
    (allocator := alloc) ok (t := traces i) (legal i)).extend
  exact ⟨fun i => Classical.choose (ext i),fun i => (Classical.choose_spec (ext i)).1,
    fun i => (Classical.choose_spec (ext i)).2⟩

theorem exists_execution (ok : Correct b vf) :
    ∃ t : Traces shape A, (Run b shape X CS).Launch t ∧ (Run b shape X CS).DoneGrid t := by
  have start : (Run b shape X CS).Launch (fun _ => []) := by
    intro i
    exact (VF.legal_iff ..).mpr ⟨⟨fun _ _ => ⟨_,rfl⟩,by simp [VF.project]⟩,trivial⟩
  exact grid_can_finish (shape := shape) (traces := fun _ => []) ok start

theorem prefix_safe (ok : Correct b vf) (legal : (Run b shape X CS).Launch traces) (i : Fin shape.grid) :
    let run := Run b shape X CS
    let o := state (shape := shape) run traces i
    initialized_reads o ∧ ¬ race o ∧
      ¬ VF.deadlocked run.machine run.hw (run.program i) run.env run.memory (traces i) := by
  have safe := (verified (d := inputs vf shape X CS) (shape := shape) (block := i)
    (allocator := alloc) (t := traces i) ok (legal i)).safe
  exact ⟨safe.1,safe.2,no_deadlock (d := inputs vf shape X CS) (shape := shape)
    (block := i) (t := traces i) ok⟩

theorem refine_grid (ok : Correct b vf) (legal : (Run b shape X CS).Launch traces)
    (term : (Run b shape X CS).DoneGrid traces) :
    ∃ u : General.Traces shape A, LegalGrid vf shape X CS u ∧ DoneGrid vf shape X CS u ∧
      out b shape X CS traces = General.out vf shape X CS u ∧
      writeCount b shape X CS traces = General.writeCount vf shape X CS u := by
  have proof := fun i => (verified (d := inputs vf shape X CS) (shape := shape) (block := i)
    (allocator := alloc) (t := traces i) ok (legal i)).refineTrace (term i)
  let u := fun i => Classical.choose (proof i)
  have eq : log b shape X CS traces = General.log vf shape X CS u := by
    funext i
    have obs : state (shape := shape) (Run b shape X CS) traces i =
        lastObs (inputs vf shape X CS) (u i) := (Classical.choose_spec (proof i)).2.2
    unfold log General.log
    rw [obs]
  refine ⟨u,fun i => (Classical.choose_spec (proof i)).1,fun i => (Classical.choose_spec (proof i)).2.1,?_,?_⟩
  · unfold out; rw [eq]; rfl
  · unfold writeCount; rw [eq]; rfl

end Grid

end RoPE.Fine
