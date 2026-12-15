From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export AxiomRun.
Import ListNotations.
Set Implicit Arguments.

Module AxiomSynthesis.
Import Feedback AxiomAPI AxiomRun.
Definition valid A g := correct A g /\ permitted A (waiting (signature_of g)).
Definition exact_wait (g : artifact) (k : delay) :=
  forall o, waiting (signature_of g) o = k o.
Theorem choice_iff A k : permitted A k ->
  (Diagnostics.diagnose A k = None <-> exists g, correct A g /\ exact_wait g k).
Proof.
  intro H. split.
  - intro Hd. exists (install A k). split; [now apply installed|exact (wait_for H)].
  - intros [g [Hg Heq]]. apply necessary,covers_iff in Hg as [Hc _].
    apply Diagnostics.diagnosis_exact. apply (@same_support _ _ _ _ Heq) in Hc.
    exact (control_necessary Hc).
Qed.
Definition rejected A ds := available (Diagnostics.diagnose A (member ds)).
Definition options A := filter (fun ds => negb (rejected A ds)) (subsets (paired A)).
Lemma options_valid A ds : In ds (options A) ->
  permitted A (member ds) /\ Diagnostics.diagnose A (member ds) = None.
Proof.
  intro H. apply filter_In in H as [Hin E]. split.
  - intros o He; apply member_iff in He. exact (subsets_sound _ _ Hin o He).
  - unfold rejected in E. destruct (Diagnostics.diagnose _ _); [discriminate|reflexivity].
Qed.
Theorem options_complete A g : valid A g ->
  exists ds, In ds (options A) /\ exact_wait g (member ds).
Proof.
  intros [H Hp].
  destruct (covers_masks Hp) as [ds [Hd He]].
  assert (Hw : exact_wait g (member ds)) by (intro o; symmetry; apply He).
  assert (Hds : permitted A (member ds)) by (intros o Hx; apply Hp; now rewrite Hw).
  assert (Hdiag : Diagnostics.diagnose A (member ds) = None).
  { apply (choice_iff Hds). exists g; auto. }
  exists ds; split; [|assumption]. apply filter_In; split; [assumption|].
  unfold rejected. now rewrite Hdiag.
Qed.
Definition synthesis A :=
  option_map (fun ds => install A (member ds)) (hd_error (options A)).
Definition witnesses A :=
  map (fun ds => (ds,Diagnostics.diagnose A (member ds))) (subsets (paired A)).
Theorem valid_install A ds : In ds (options A) -> valid A (install A (member ds)).
Proof.
  intro Hin. destruct (options_valid _ _ Hin) as [Hp Hd].
  split; [exact (installed Hp Hd)|].
  change (permitted A (waiting (abi A (member ds)))).
  intros o E; rewrite (wait_for Hp) in E; apply Hp; assumption.
Qed.
Theorem sound A g : synthesis A = Some g -> valid A g.
Proof.
  unfold synthesis. destruct (options A) as [|ds xs] eqn:E; [discriminate|].
  intro H; injection H as <-. apply valid_install. rewrite E. now left.
Qed.
Theorem no_handler A : synthesis A = None <-> ~exists g, valid A g.
Proof.
  split.
  - unfold synthesis. intros H [g Hg].
    destruct (options_complete Hg) as [ds [Hin _]].
    destruct (options A); [contradiction|discriminate].
  - intro H. destruct (synthesis A) as [g|] eqn:E; [|reflexivity].
    exfalso; apply H. exists g; now apply sound.
Qed.
Theorem rejects_all A : synthesis A = None ->
  forall ds, In ds (subsets (paired A)) ->
    exists w, In (ds,Some w) (witnesses A) /\ Diagnostics.bad A (member ds) w.
Proof.
  intros H ds Hds. destruct (Diagnostics.diagnose A (member ds)) as [w|] eqn:E.
  - exists w. split; [|now apply Diagnostics.witness].
    apply in_map_iff. exists ds. now rewrite E.
  - exfalso; apply (proj1 (no_handler A) H). exists (install A (member ds)).
    apply valid_install,filter_In. split; [assumption|]. unfold rejected; now rewrite E.
Qed.
Theorem from_axioms A g : synthesis A = Some g ->
  (forall (S : Type) (pi : policy S) n s,
      launch g pi n s = Raw.reference A pi n s []) /\
  (forall t, (exists (S : Type) (pi : policy S) n s, snd (launch g pi n s) = t) <-> legal A t) /\
  forall t, launch g script (S (length t)) t = (Stopped,t) <-> legal A t.
Proof.
  intro E. destruct (sound _ E) as [H _]. split; [exact (proj2 H)|].
  split; [apply generates|apply replay]; assumption.
Qed.
End AxiomSynthesis.
