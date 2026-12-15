From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export AxiomColors.
Import ListNotations.
Set Implicit Arguments.

Module Joint.
Import Feedback AxiomAPI AxiomRun AxiomSynthesis Justification AxiomMemory AxiomColors.
Import ColorSearch.
Definition admissible A ps g := faithful A g /\ incl (ports g) ps.
Definition select A ds ps :=
  let g := install A (member ds) in
  Artifact (events g) (description g) (branches g) ps (initial g)
           (fun m e => inspect g (firstn (length (fields A)) m) e).
Definition explore A v k := color k (clauses A v) (Raw.histories A) [].
Definition attempt A ps k ds :=
  let base := select A ds ps in
  option_map (fun xs => build A base (Constraints.read xs)) (explore A (view base) k).
Definition at_budget A ps k := first_some (attempt A ps k) (options A).
Definition minimize A ps :=
  first_some (fun k => option_map (pair k) (at_budget A ps k))
    (seq 1 (length (Raw.histories A))).
Lemma explore_sound A v k xs :
  explore A v k = Some xs -> bounded A k (Constraints.read xs) /\ respects A v (Constraints.read xs).
Proof.
  intro H. destruct k.
  { unfold explore,Raw.histories in H. destruct (Raw.bound A); discriminate. }
  unfold explore in H. apply color_sound in H; [|intros t i E; discriminate].
  destruct H as [Hb H]. split; [|now apply clauses_exact].
  intros t Ht. unfold Constraints.read. destruct (Constraints.find_color _ _) eqn:E; [eauto|lia].
Qed.
Lemma explore_complete A v k c :
  bounded A k c -> respects A v c -> exists xs, explore A v k = Some xs.
Proof.
  intros Hb H. apply (@generic_complete (legal A) k c (clauses A v) (Raw.histories A) [] Hb).
  - now apply clauses_exact.
  - intros d E; apply clauses_exact; exact (@input_range A v c d E H).
  - intros t Ht; now apply Raw.histories_exact.
  - intros t Ht; left; now apply Raw.histories_exact.
  - intros t i E; discriminate.
Qed.
Lemma attempt_sound A ps k ds g : In ds (options A) -> attempt A ps k ds = Some g ->
  admissible A ps g /\ size A g <= k.
Proof.
  intros Hin H. unfold attempt in H; cbv zeta in H.
  apply Diagnostics.some in H as [xs [Ex <-]].
  destruct (explore_sound _ _ _ Ex) as [Hb Hc].
  destruct (installation _ _ Hin) as [[Hg Hp] Hj].
  pose proof (@table_correct A (select A ds ps) _ (AxiomRun.necessary Hg) Hc) as Hs.
  split; [|eapply size_bound; eassumption].
  split; [|apply incl_refl]. split; [|exact Hj].
  split; [eapply AxiomMemory.sufficient; [reflexivity|exact Hs]|exact Hp].
Qed.
Lemma attempt_config A ps k ds g : attempt A ps k ds = Some g ->
  description g = descriptors A (member ds) /\ ports g = ps.
Proof. unfold attempt. destruct (explore _ _ _); [intros E; injection E as <-; auto|discriminate]. Qed.
Lemma attempt_with_timing A ps k h ds :
  In ds (options A) -> exact_wait h (member ds) ->
  admissible A ps h -> size A h <= k ->
  exists g, attempt A ps k ds = Some g.
Proof.
  intros Hd Hw [Hh Hp] Hb.
  pose proof (installation _ _ Hd) as Hgen.
  pose proof (required (proj1 (proj1 Hh))) as Hc.
  assert (Hobs : forall t u, legal A t -> legal A u ->
        view (select A ds ps) t = view (select A ds ps) u -> view h t = view h u).
  { set (aux := select A ds ps).
    assert (Haux : faithful A aux).
    { destruct Hgen as [[Hcorr Hperm] Hj].
      split; [|exact Hj]. split; [|exact Hperm].
      eapply AxiomMemory.sufficient with (m:=image A); [reflexivity|].
      split; [reflexivity|]. split; [exact (AxiomRun.necessary Hcorr)|].
      intros t Ht e. unfold access,aux,select; cbn [inspect].
      rewrite <- (bank_width A t),firstn_app,firstn_all,Nat.sub_diag. cbn [firstn]. rewrite app_nil_r.
      apply transition_exact. }
    apply (@transport A h aux Hh Haux); [|exact Hp].
    intro o. rewrite Hw. symmetry.
    exact (wait_for (proj1 (options_valid A ds Hd)) o). }
  assert (Hok : respects A (view (select A ds ps)) (code A h)).
  { intros t u Ht Hu E V. apply (Hc _ _ Ht Hu E). eauto. }
  assert (Hk : bounded A k (code A h)).
  { intros t Ht. pose proof (code_bound h Ht); lia. }
  destruct (explore_complete Hk Hok) as [xs Hxs].
  eexists. unfold attempt. cbv zeta. rewrite Hxs; reflexivity.
Qed.
Lemma attempt_complete A ps k h :
  admissible A ps h -> size A h <= k ->
  exists ds g, In ds (options A) /\ attempt A ps k ds = Some g.
Proof.
  intros H Hb. destruct (options_complete (proj1 (proj1 H))) as [ds [Hd Hw]].
  destruct (attempt_with_timing Hd Hw H Hb) as [g E]. exists ds,g; auto.
Qed.
Theorem budget_exact A ps k :
  (exists g, at_budget A ps k = Some g) <->
  exists g, admissible A ps g /\ size A g <= k.
Proof.
  unfold at_budget. split.
  - intros [g H]. apply first_some_yes in H as [ds [Hin H]].
    exists g; eapply attempt_sound; eassumption.
  - intros [g [Hg Hk]]. destruct (attempt_complete Hg Hk) as (ds & h & Hin & Eh).
    destruct (first_some _ _) eqn:E; [eauto|].
    apply (first_some_no _ _ E) in Hin. congruence.
Qed.
Theorem optimal A ps k g : minimize A ps = Some (k,g) ->
  admissible A ps g /\ size A g = k /\
  (forall h, admissible A ps h -> k <= size A h) /\
  (forall (S : Type) (pi : policy S) n s, launch g pi n s = Raw.reference A pi n s []) /\
  (forall t, launch g script (S (length t)) t = (Stopped,t) <-> legal A t).
Proof.
  unfold minimize; intro H. apply Semantic.earliest in H as [H Hmin].
  apply first_some_yes in H as [ds [Hd H]].
  destruct (attempt_sound _ _ _ _ Hd H) as [Hg Hle].
  assert (Hopt : forall h, admissible A ps h -> k <= size A h).
  { intros h Hh. destruct (Nat.lt_ge_cases (size A h) k) as [Hl|]; [|assumption].
    destruct (proj2 (budget_exact A ps (size A h)) (ex_intro _ h (conj Hh (Nat.le_refl _)))) as [m Hm].
    rewrite Hmin in Hm; [discriminate|split; [apply limits|assumption]]. }
  pose proof (proj1 (proj1 (proj1 Hg))) as Hcorr.
  split; [exact Hg|]. split; [apply Nat.le_antisymm; auto|]. split; [exact Hopt|].
  split; [exact (proj2 Hcorr)|exact (replay Hcorr)].
Qed.
Theorem completion A ps :
  (exists h, valid A h) <-> exists k g, minimize A ps = Some (k,g).
Proof.
  split.
  - intros [h Hv]. destruct (options_complete Hv) as [ds [Hds _]].
    set (g := install A (member ds)).
    assert (Ha : admissible A ps g).
    { split; [now apply installation|intros x H; contradiction]. }
    destruct (proj2 (budget_exact A ps (size A g)) (ex_intro _ g (conj Ha (Nat.le_refl _))))
      as [u Hu].
    unfold minimize. destruct (first_some _ _) as [[k r]|] eqn:E; [eauto|].
    assert (Hin : In (size A g) (seq 1 (length (Raw.histories A)))).
    { apply in_seq. pose proof (limits A g); lia. }
    apply (first_some_no _ _ E) in Hin.
    change (option_map (pair (size A g)) (at_budget A ps (size A g)) = None) in Hin.
    rewrite Hu in Hin; discriminate.
  - intros [k [g E]]. exists g. apply (proj1 (proj1 (proj1 (optimal _ _ E)))).
Qed.
Theorem infeasible A ps : minimize A ps = None <-> synthesis A = None.
Proof.
  rewrite no_handler,(completion A ps).
  destruct (minimize _ _) as [[k g]|]; [split; [discriminate|intro H; exfalso; apply H; eauto]|].
  split; [intros _ [k [g E]]; discriminate|auto].
Qed.
End Joint.
