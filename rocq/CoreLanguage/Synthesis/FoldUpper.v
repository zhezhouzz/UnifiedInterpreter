From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export FoldLower.
Import ListNotations.
Set Implicit Arguments.

Module FoldUpper.
Import Echo FoldLaw Feedback AxiomAPI AxiomRun AxiomSynthesis Justification AxiomMemory
       ResourceSearch FoldHeads FoldLower.

Definition columns p := map (fun v => At (child v)) (seq 0 p).
Definition eager_state p s :=
  match s with
  | Start => 0
  | End => 1
  | Waiting v => 2*(S v-p)
  | Using v => 2*(S v-p)+1
  end.
Definition delayed_state n s :=
  match s with
  | Start | End => n
  | Waiting v | Using v => v
  end.
Definition wires n (b : bool) p :=
  if b then match p with 0 => [] | S _ => [Busy 0] end
  else columns (Nat.min p n).
Definition assign n (b : bool) p :=
  if b && negb (p =? 0) then delayed_state n else eager_state (if b then 0 else p).
Definition need n (b : bool) p :=
  if b && negb (p =? 0) then n+1 else 2*(n - if b then 0 else p)+2.
Lemma assign_bound n b p s : bounded_stage n s -> assign n b p s < need n b p.
Proof.
  unfold need,assign. destruct b,p,s; cbn [bounded_stage delayed_state eager_state Nat.eqb negb andb];
   intro H; lia.
Qed.
Lemma detected p s r : observe_stage false (columns p) s = observe_stage false (columns p) r ->
  forall i, i<p -> signal (visible false s) (At (child i)) = signal (visible false r) (At (child i)).
Proof.
  intros E i Hi.
  assert (Hin : In (At (child i)) (columns p)).
  { apply in_map_iff. exists i; split; [reflexivity|apply in_seq;lia]. }
  pose proof (ext_in_map E _ Hin) as H. unfold bit in H. destruct (signal _ _),(signal _ _);
   congruence.
Qed.
Lemma eager_unique n p s r :
  eager_state p s = eager_state p r ->
  observe_stage false (columns (Nat.min p n)) s = observe_stage false (columns (Nat.min p n)) r ->
  bounded_stage n s -> bounded_stage n r -> s=r.
Proof.
  intros E V Hs Hr. pose proof (@detected _ _ _ V) as H.
  destruct s,r; cbn [bounded_stage] in Hs,Hr; cbn [eager_state] in E;
    try reflexivity; try lia.
  all: cbn [visible signal child active lane site] in H.
  all: try (destruct (Nat.eq_dec v v0) as [->|Hne]; [reflexivity|]).
  all: specialize (H v ltac:(lia)).
  all: cbn [Nat.eqb] in H; rewrite Nat.eqb_refl in H; try discriminate.
  all: symmetry in H; apply Nat.eqb_eq in H; now subst.
Qed.
Lemma delayed_unique n s r :
  delayed_state n s = delayed_state n r ->
  observe_stage true [Busy 0] s = observe_stage true [Busy 0] r ->
  bounded_stage n s -> bounded_stage n r -> s=r.
Proof.
  intros E V Hs Hr. destruct s,r; cbn [bounded_stage] in Hs,Hr; cbn [delayed_state] in E;
    try reflexivity; try discriminate; try lia; f_equal; lia.
Qed.
Lemma assign_unique n b p s r :
  bounded_stage n s -> bounded_stage n r ->
  assign n b p s = assign n b p r ->
  observe_stage b (wires n b p) s = observe_stage b (wires n b p) r -> s=r.
Proof.
  intros Hs Hr E V. destruct b,p.
  - exact (@eager_unique n 0 s r E eq_refl Hs Hr).
  - exact (@delayed_unique n s r E V Hs Hr).
  - exact (@eager_unique n 0 s r E V Hs Hr).
  - exact (@eager_unique n (S p) s r E V Hs Hr).
Qed.
Definition base n b p :=
  let g := install (law n) (later b) in
  Artifact (events g) (description g) (branches g) (wires n b p) (initial g)
    (fun m e => inspect g (firstn (length (fields (law n))) m) e).
Definition color n b p t := assign n b p (phase_of n t).
Definition machine n b p := AxiomColors.build (law n) (base n b p) (color n b p).
Lemma standard n b p : 0<n ->
  faithful (law n) (base n b p) /\ exact_wait (base n b p) (later b).
Proof.
  intro Hn. pose proof (legal_time b Hn) as Hperm.
  assert (Hw : exact_wait (base n b p) (later b)) by (intro o; exact (wait_for Hperm o)).
  assert (Hdiag : Diagnostics.diagnose (law n) (later b) = None).
  { apply Diagnostics.diagnosis_exact. exact (control_necessary (@supported n b)). }
  pose proof (installed Hperm Hdiag) as Hg.
  split; [|exact Hw]. split.
  - split.
    + eapply AxiomMemory.sufficient with (m:=image (law n)); [reflexivity|].
      split; [reflexivity|]. split; [exact (AxiomRun.necessary Hg)|].
      intros t Ht e. unfold access,base; cbn [inspect].
      rewrite <- (bank_width (law n) t),firstn_app,firstn_all,Nat.sub_diag.
      cbn [firstn]. rewrite app_nil_r. apply transition_exact.
    + intros o H. rewrite Hw in H. auto.
  - apply (@justified_change _ _ _ _ (fun o => eq_sym (Hw o))).
    apply generated. now apply Diagnostics.diagnosis_exact in Hdiag.
Qed.
Lemma compatible n b p : 0<n ->
  AxiomColors.respects (law n) (view (base n b p)) (color n b p).
Proof.
  intros Hn t u Ht Hu E V. destruct (standard b p Hn) as [Hf Hw].
  rewrite (view_exact Hn Hf Hw Ht),(view_exact Hn Hf Hw Hu) in V.
  assert (Ep : phase_of n t = phase_of n u).
  { exact (@assign_unique n b p _ _ (stage_bound Ht) (stage_bound Hu) E V). }
  split.
  - apply filter_ext; intro e.
    assert (H : Raw.permit (law n) t e = true <-> Raw.permit (law n) u e = true).
    { rewrite (Raw.permit_exact _ Ht),(Raw.permit_exact _ Hu).
      split; intro H; [exact (proj1 (@same_extension n t u e Ht Hu Ep H))|
        exact (proj1 (@same_extension n u t e Hu Ht (eq_sym Ep) H))]. }
    destruct (Raw.permit _ t _),(Raw.permit _ u _); intuition discriminate.
  - intros e Hin. apply (Raw.menu_exact _ Ht) in Hin. unfold color.
    now rewrite (proj2 (@same_extension n t u e Ht Hu Ep Hin)).
Qed.
Lemma wires_valid n b p : 0<n -> incl (wires n b p) (pool (law n)).
Proof.
  intros Hn o Ho. apply in_or_app. destruct b.
  - right. destruct p; [contradiction|]. destruct Ho as [<-|[]]. apply in_map.
    apply nodup_In,in_map_iff. exists (call 0). split; [reflexivity|apply letters;left;exists 0; auto].
    split; [lia|reflexivity].
  - left. apply in_map_iff in Ho as [v [<- Hv]]. apply in_seq in Hv.
    apply in_map,nodup_In. apply in_map_iff. exists (ack v).
    split; [reflexivity|apply letters; right; right;exists v;split;[lia|reflexivity]].
Qed.
Theorem achieves n b p : 0<n ->
  let g := machine n b p in
  Joint.admissible (law n) (pool (law n)) g /\
  exact_wait g (later b) /\ size (law n) g <= need n b p /\ footprint g <= p.
Proof.
  intro Hn. destruct (standard b p Hn) as [Hf Hw].
  pose proof (@AxiomColors.table_correct (law n) (base n b p) (color n b p)
      (AxiomRun.necessary (proj1 (proj1 Hf))) (compatible b p Hn)) as Hsim.
  split.
  - split; [|exact (wires_valid b p Hn)]. split; [|exact (proj2 Hf)].
    split; [eapply AxiomMemory.sufficient; [reflexivity|exact Hsim]|exact (proj2 (proj1 Hf))].
  - split; [exact Hw|]. split.
    + eapply AxiomColors.size_bound; [exact Hsim|].
      intros t Ht. apply assign_bound,stage_bound,Ht.
    + unfold footprint. apply Nat.le_trans with (m:=length (wires n b p)).
      * apply NoDup_incl_length; [apply NoDup_nodup|]. intros x Hx; now apply nodup_In in Hx.
      * destruct b,p; cbn [wires length]; try lia.
        all: unfold columns; rewrite length_map,length_seq; lia.
Qed.
End FoldUpper.
