From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export FoldLaw.
Import ListNotations.
Set Implicit Arguments.

Module FoldHeads.
Import Echo FoldLaw Feedback AxiomAPI AxiomRun AxiomSynthesis Justification.

Definition later (b : bool) (o : slot) := if slot_dec o root then b else false.
Lemma root_time b : later b root = b.
Proof. reflexivity. Qed.
Lemma child_time b v : later b (child v) = false.
Proof. reflexivity. Qed.
Lemma paired_root n : 0<n -> In root (paired (law n)).
Proof.
  intro H. apply filter_In. split.
  - eapply event_site with (e:=call 0) (t:=[]). apply head_ok; lia.
  - apply existsb_exists. exists (finish_call 0). split; [apply letters; right;left; eauto|reflexivity].
Qed.
Lemma legal_time n b : 0<n -> permitted (law n) (later b).
Proof.
  intros Hn o H. unfold later in H. destruct (slot_dec o root) as [->|]; [apply paired_root; auto|discriminate].
Qed.
Lemma any_time n g : valid (law n) g ->
  exact_wait g (later (waiting (signature_of g) root)).
Proof.
  intros [_ Hp] o. unfold later. destruct (slot_dec o root) as [->|Hne]; [reflexivity|].
  apply not_true_iff_false. intro H. apply Hp in H. apply filter_In in H as [_ H].
  apply existsb_exists in H as [e [He E]]. apply Past.matches_phase in E.
  apply letters in He as [(x & _ & ->)|[(v & _ & ->)|(v & _ & ->)]]; try discriminate.
  injection E as E. apply Hne. now symmetry.
Qed.
(* 见证程序只用于证明。编译器以公理为唯一输入，独立生成分支。 *)
Definition model n (b : bool) : program :=
  fun j => match j with
  | 0 => Invoke 0 (fun x => Invoke (S (if b then x else group n x)) (fun _ => Halt))
  | S _ => Halt
  end.
Lemma supported n b : supports (law n) (later b) (model n b).
Proof.
  intros t e H. apply extend in H. destruct H; destruct b; split;
    try reflexivity; intros E; reflexivity || discriminate.
Qed.
Lemma model_justified n b : 0<n -> justified (law n) (later b) (model n b).
Proof.
  intros Hn t Ht [|j] i E; apply shape_exact in Ht; destruct Ht; destruct b;
    try discriminate; apply LocalCode.requests_exact.
  - injection E as <-. exists [],(call 0). split; [apply head_ok; lia|auto].
  - injection E as <-. exists [],(call 0). split; [apply head_ok; lia|auto].
  - injection E as <-. exists [],(call 0). split; [apply head_ok; lia|auto].
  - injection E as <-. exists (back n x),(ack (group n x)). split; [now apply exit_ok|auto].
  - injection E as <-. exists (back n x),(ack (group n x)). split; [now apply exit_ok|auto].
  - injection E as <-. exists (back n x),(ack (group n x)). split; [now apply exit_ok|auto].
Qed.
Definition visible (b : bool) (s : stage) :=
  match s with
  | Start => Some 0
  | Waiting v => if b then None else Some (S v)
  | Using v => Some (S v)
  | End => None
  end.
Definition signal (h : option nat) p :=
  match p with
  | Busy 0 => available h
  | At (Slot 0 i) => active h i
  | _ => false
  end.
Definition observe_stage b ps s := map (fun p => bit (signal (visible b s) p)) ps.
Lemma canonical_header n b d : (forall o, waiting d o = later b o) ->
  forall t j, legal (law n) t ->
    header (frame d (model n b) t j) =
     match j with 0 => visible b (phase_of n t) | S _ => None end.
Proof.
  intros H t j Ht. unfold header,frame,body. cbn [fst snd].
  rewrite (@same_held _ _ H),translate_head,(@equivalent_received _ _ H).
  apply shape_exact in Ht. destruct Ht; destruct b,j; reflexivity.
Qed.
Lemma head_exact n g b : 0<n -> faithful (law n) g ->
  exact_wait g (later b) -> forall t j, legal (law n) t ->
  header (frame (signature_of g) (AxiomRun.branches g) t j) =
    match j with 0 => visible b (phase_of n t) | S _ => None end.
Proof.
  intros Hn [[Hg _] Hj] Hw t j Ht.
  apply necessary,covers_iff in Hg as [Hg _].
  assert (E : forall o, later b o = waiting (signature_of g) o) by (intro; symmetry; apply Hw).
  pose proof (@same_support _ _ _ _ E (@supported n b)) as Hs.
  pose proof (@justified_change _ _ _ _ E (model_justified b Hn)) as Hj'.
  rewrite (same_header Hg Hs Hj Hj' (fun _ => eq_refl) _ Ht).
  exact (@canonical_header n b (signature_of g) Hw t j Ht).
Qed.
Theorem view_exact n g b : 0<n -> faithful (law n) g -> exact_wait g (later b) ->
  forall t, legal (law n) t -> view g t = observe_stage b (AxiomRun.ports g) (phase_of n t).
Proof.
  intros Hn Hf Hb t Ht. unfold view,visibility,observe,observe_stage. apply map_ext.
  intros [[|j]|[[|j] i]]; cbn [measure lane site]; rewrite (head_exact Hn Hf Hb _ Ht); reflexivity.
Qed.
End FoldHeads.
