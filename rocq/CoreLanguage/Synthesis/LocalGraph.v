From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export MessageLower.
Import ListNotations.
Set Implicit Arguments.

Module LocalGraph.
Import Feedback Messages MessageLower.

(* 编号 0 表示 Halt。每个节点的目标由已构造的子计算给出。 *)
Record node := Node { where_at:nat; targets:list nat }.
Definition graph := list node.
Definition add (r:node) (tail:list code) :=
  let smaller := rev tail in
  Invoke (where_at r) (fun x=>nth (nth x (targets r) 0) smaller Halt).
Fixpoint pieces (rs:graph) :=
  match rs with
  | [] => [Halt]
  | r::us => let tail:=pieces us in add r tail :: tail
  end.
Definition root rs := hd Halt (pieces rs).
Lemma present rs : In (root rs) (pieces rs).
Proof. destruct rs;now left. Qed.
Lemma halted rs : In Halt (pieces rs).
Proof. induction rs;[now left|now right]. Qed.
Lemma closed rs c v : In c (pieces rs) -> In (resume c v) (pieces rs).
Proof.
  induction rs as [|r us IH].
  - intros [<-|[]];now left.
  - intros [<-|H];[|right;auto]. right. unfold add;cbn [resume].
    destruct (Nat.lt_ge_cases (nth v (targets r) 0) (length (rev (pieces us)))) as [H|H].
    + apply in_rev,nth_In;assumption.
    + rewrite nth_overflow by assumption. apply halted.
Qed.

Definition frames (d:signature) j c : list (thread d) :=
  let f := translate d j c in
  (None,f) :: match position c with
              | None => []
              | Some i => let o := Slot j i in if waiting d o then [(Some o,f)] else []
              end.
Definition all d j rs := flat_map (frames d j) (pieces rs).
Definition cost d j rs := length (all d j rs).
Lemma parked d j c o : lane o=j -> position c=Some (site o) -> waiting d o=true ->
  In (Some o,translate d j c) (frames d j c).
Proof.
  intros <- E F. unfold frames. right;rewrite E. destruct o as [j i];cbn [lane site] in *. rewrite F;now left.
Qed.
Lemma code_in d j rs f : In f (all d j rs) ->
  exists c, In c (pieces rs) /\ snd f=translate d j c.
Proof.
  intros H;apply in_flat_map in H as [c [H F]]. exists c. split;[assumption|].
  destruct F as [<-|F];[reflexivity|].
  destruct (position c) as [i|];[|contradiction]. cbv zeta in F.
  destruct (waiting d (Slot j i));[|contradiction].
  destruct F as [<-|[]];reflexivity.
Qed.
Lemma in_ready d j rs c : In c (pieces rs) -> In (None,translate d j c) (all d j rs).
Proof. intro H;apply in_flat_map. exists c;split;[assumption|now left]. Qed.

Lemma advance_in d j rs f e w : lane (owner e)=j ->
  In f (all d j rs) -> advance f e=Some w -> In w (all d j rs).
Proof.
  intros Hj F. destruct (@code_in d j rs f F) as [c [C E]]. destruct f as [h p];cbn [snd] in E;subst p.
  unfold advance. destruct (_ && _) eqn:G;[|discriminate]. apply andb_true_iff in G as [_ G].
  assert (P : requires (waiting d) e=true -> position c=Some (site (owner e))).
  { intro U. unfold agrees in G. rewrite U,translate_head in G. now apply active_exact in G. }
  destruct (feedback _ _) eqn:Ef.
  - destruct (resume_request _ _) as [br|] eqn:Eb;[|discriminate].
    pose proof (proj2 (@responds d c j e (P (feedback_requires _ _ Ef))
              (eq_sym Hj) (ex_intro _ br Eb))) as U.
    assert (L:update (waiting d) h e=None).
    { unfold update,feedback in *. destruct (finish e),(waiting d (owner e));congruence || discriminate. }
    rewrite Eb in U. injection U as ->. rewrite L. intro E;injection E as <-.
    apply in_ready,closed;assumption.
  - unfold update,feedback in *. destruct (finish e),(waiting d (owner e)) eqn:D;try discriminate.
    + intros E;injection E as <-. assumption.
    + intros E;injection E as <-. apply in_flat_map. exists c. split;[assumption|].
      apply parked;[assumption|apply P;unfold requires;rewrite D,orb_true_r;reflexivity|assumption].
Qed.
Theorem size A g j rs : correct A g -> client g j=root rs ->
  local_bound A g j (cost (api g) j rs).
Proof.
  intros H Hr. exists (all (api g) j rs). split;[reflexivity|].
  intros t z Ht Hz. rewrite (reachable H Ht) in Hz. injection Hz as <-.
  change (In (local g t j) (all (api g) j rs)).
  induction t using rev_ind.
  - change (In (None,translate (api g) j (client g j)) (all (api g) j rs)).
    rewrite Hr. apply in_ready,present.
  - specialize (IHt (proj1 (proj1 (legal_snoc _ _ _) Ht))).
    destruct (Nat.eq_dec j (lane (owner x))) as [->|N].
    + eapply advance_in;[|exact IHt|exact (proj1 (next H Ht))]. reflexivity.
    + rewrite (change_none j H Ht N). assumption.
Qed.
End LocalGraph.
