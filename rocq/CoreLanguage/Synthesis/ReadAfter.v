From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export AxiomSynthesis Protocols.
Import ListNotations.
Set Implicit Arguments.

Module ReadAfter.
Import Feedback AxiomAPI AxiomRun AxiomSynthesis.
(* 分支 0 读取，分支 1 写入。没有写入前为零，写入后为一。
   第一个分支的下一条操作由读取完成时的值决定。 *)
Definition r := Slot 0 0.
Definition w := Slot 1 0.
Definition out v := Slot 0 (S v).
Definition ask := issue r 0.
Definition complete v := done r v.
Definition publish := issue w 1.
Definition use_value v := issue (out v) 0.
Definition read_law v := match_value (Is w) 0 (phase r true) v.
Definition branch_law v : rule :=
  (Is (out v), And (occurs (phase r true)) (Eq (Get (Latest (phase r true) 0)) (Lit v))).
Definition memory := Theory [ask;complete 0;complete 1;publish;use_value 0;use_value 1]
  [read_law 0;read_law 1;branch_law 0;branch_law 1].
Definition before := [ask;complete 0;use_value 0].
Definition between := [ask;publish;complete 1;use_value 1].
Definition after := [ask;complete 0;publish;use_value 0].
Example legal_reads : legal memory before /\ legal memory between /\ legal memory after.
Proof. rewrite <- !Raw.replay_exact; vm_compute; auto. Qed.
Example wrong_read : ~legal memory [ask;publish;complete 0].
Proof. rewrite <- Raw.replay_exact; vm_compute; discriminate. Qed.
Example wrong_use : ~legal memory [ask;complete 0;use_value 1].
Proof. rewrite <- Raw.replay_exact; vm_compute; discriminate. Qed.
Definition waits := member [r].
Definition g := install memory waits.
Example inferred : options memory = [[r]] /\ synthesis memory = Some g.
Proof. vm_compute; auto. Qed.
Example read_signature : boundary (signature_of g r) = Await /\
  varying (form (signature_of g r)) = true /\
  position (body (branches g) waits [ask;complete 0] 0) = Some 1 /\
  position (body (branches g) waits [ask;publish;complete 1] 0) = Some 2.
Proof. vm_compute; repeat split. Qed.
Theorem completion_forced h : valid memory h ->
  boundary (signature_of h r) = Await /\
  In 0 (tokens (form (signature_of h r))) /\ In 1 (tokens (form (signature_of h r))).
Proof.
  intro H. destruct (options_complete H) as [ds [Hin Hw]].
  rewrite (proj1 inferred) in Hin. destruct Hin as [<-|[]].
  pose proof (Hw r) as Er. change (waiting (signature_of h) r = true) in Er.
  split.
  - unfold waiting in Er. destruct (boundary (signature_of h r)); congruence.
  - pose proof (values_necessary (necessary (proj1 H)) r) as Hvals.
    split; apply Hvals,replies_exact.
    + exists [ask],(complete 0). split.
      * rewrite <- Raw.replay_exact; vm_compute; reflexivity.
      * split; [reflexivity|]. split; [unfold feedback; now rewrite Hw|reflexivity].
    + exists [ask;publish],(complete 1). split.
      * rewrite <- Raw.replay_exact; vm_compute; reflexivity.
      * split; [reflexivity|]. split; [unfold feedback; now rewrite Hw|reflexivity].
Qed.
Theorem original_impossible :
  ~exists p, forall t, legal memory t -> follows p t.
Proof.
  intros [p H]. destruct legal_reads as [Hb [Hm _]].
  specialize (H before Hb) as H0. specialize (H between Hm) as H1.
  specialize (H0 [ask;complete 0] (use_value 0) [] eq_refl).
  specialize (H1 [ask;publish;complete 1] (use_value 1) [] eq_refl).
  change (at_site (resume (p 0) 0) 1 = true) in H0.
  change (at_site (resume (p 0) 0) 2 = true) in H1.
  unfold at_site in H0,H1. destruct (position _) as [i|]; [|discriminate].
  apply Nat.eqb_eq in H0,H1. congruence.
Qed.
(* 同一根调用在不同历史下既需要提前发起，又需要按完成值分支。 *)
Definition early := Slot 0 3.
Definition early_call := issue early 0.
Definition split_law : rule :=
  (Is early, And (occurs (phase r false)) (Neg (occurs (phase r true)))).
Definition incompatible :=
  Theory (early_call::alphabet memory) (split_law::laws memory).
Theorem conflict : synthesis incompatible = None /\ ~exists h, valid incompatible h.
Proof. rewrite <- no_handler. vm_compute; auto. Qed.
Example both_witnesses :
  exists t e u a x b,
    In ([],Some (Diagnostics.Ambiguous (t,e) (u,a))) (witnesses incompatible) /\
    In ([r],Some (Diagnostics.BlockedCall (x,b))) (witnesses incompatible).
Proof. vm_compute. eexists; eexists; eexists; eexists; eexists; eexists; split; intuition eauto.
Qed.
End ReadAfter.
