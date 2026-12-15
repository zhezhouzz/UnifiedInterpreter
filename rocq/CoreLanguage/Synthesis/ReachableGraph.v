From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export LocalGraph.
Import ListNotations.
Set Implicit Arguments.

Module ReachableGraph.
Import Feedback Messages MessageLower LocalGraph.

(* 0 表示终止。图中的编号从末尾开始，以保留子图共享。 *)
Definition at_node rs q := nth q (rev (pieces rs)) Halt.
Definition jump r q x :=
  let v:=nth x (targets r) 0 in if v <? q then v else 0.
Definition delta (rs:graph) q x :=
  match q with 0=>0 | S i=>
    match nth_error (rev rs) i with Some r=>jump r q x | None=>0 end
  end.
Lemma size_of rs : length (rev (pieces rs))=S (length rs).
Proof.
  rewrite length_rev. induction rs;[reflexivity|cbn [pieces length];now rewrite IHrs].
Qed.
Lemma zero rs : at_node rs 0=Halt.
Proof.
  induction rs as [|r rs IH];[reflexivity|]. unfold at_node;cbn [pieces rev].
  rewrite app_nth1;[exact IH|rewrite size_of;lia].
Qed.
Lemma end_node rs : at_node rs (length rs)=root rs.
Proof.
  unfold at_node. pose proof (size_of rs) as L. rewrite length_rev in L.
  rewrite rev_nth by lia. rewrite L,Nat.sub_diag. now destruct rs.
Qed.
Lemma position_at r rs q : q<=length rs -> at_node (r::rs) q=at_node rs q.
Proof.
  intro H. unfold at_node;cbn [pieces rev]. rewrite app_nth1;[reflexivity|rewrite size_of;lia].
Qed.
Lemma next_node rs q x : q<=length rs ->
  delta rs q x<=q /\ resume (at_node rs q) x=at_node rs (delta rs q x).
Proof.
  induction rs as [|r rs IH] in q |- *;intro H.
  - assert (q=0) by (cbn in H;lia). subst q. split;reflexivity.
  - destruct q as [|q];[rewrite zero;cbn [delta];rewrite zero;split;reflexivity|].
    cbn [length] in H. destruct (Nat.eq_dec q (length rs)) as [->|N].
    + assert (J:delta (r::rs) (S (length rs)) x=jump r (S (length rs)) x).
      { cbn [delta rev]. rewrite nth_error_app2,length_rev by (rewrite length_rev;lia).
        now rewrite Nat.sub_diag. }
      rewrite J. replace (S (length rs)) with (length (r::rs)) at 3 by reflexivity.
      rewrite end_node. change (root (r::rs)) with (add r (pieces rs)).
      unfold add,jump. cbn [resume]. destruct (Nat.ltb_spec (nth x (targets r) 0) (S (length rs))).
      * split;[lia|]. rewrite position_at by lia. reflexivity.
      * split;[lia|]. rewrite nth_overflow by (rewrite size_of;lia). symmetry;apply zero.
    + assert (J:delta (r::rs) (S q) x=delta rs (S q) x).
      { cbn [delta rev]. now rewrite nth_error_app1 by (rewrite length_rev;lia). }
      specialize (IH (S q) ltac:(lia)) as [L E]. rewrite J,!position_at by lia. auto.
Qed.

Definition key := (option slot*nat)%type.
Definition key_dec (x y:key) : {x=y}+{x<>y}.
Proof. decide equality;[apply Nat.eq_dec|decide equality;apply slot_dec]. Defined.
Definition step g j rs (t:word) e (a:key) : key :=
  let k:=waiting (api g) in
  if lane (owner e) =? j then
    (update k (fst a) e,
      if feedback k e then delta rs (snd a) (value g t e) else snd a)
  else a.
Fixpoint walk g j rs (t:word) : key :=
  match t with
  | [] => (None,length rs)
  | e::xs => step g j rs (rev xs) e (walk g j rs xs)
  end.
Definition state_at g j rs t := walk g j rs (rev t).
Definition interpret d j rs (a:key) : thread d :=
  (fst a,translate d j (at_node rs (snd a))).
Lemma at_edge g j rs t e :
  state_at g j rs (t++[e])=step g j rs t e (state_at g j rs t).
Proof. unfold state_at. rewrite rev_app_distr. cbn [rev app walk]. now rewrite rev_involutive. Qed.
Lemma aligned A g j rs : correct A g -> client g j=root rs ->
  forall t, legal A t ->
  snd (state_at g j rs t)<=length rs /\
  local g t j=interpret (api g) j rs (state_at g j rs t).
Proof.
  intros H Hr. induction t using rev_ind;intro Ht.
  - change (length rs<=length rs /\
            (None,translate (api g) j (client g j)) =
            (@None slot,translate (api g) j (at_node rs (length rs)))).
    now rewrite end_node,Hr.
  - specialize (IHt (proj1 (proj1 (legal_snoc _ _ _) Ht))) as [L E].
    rewrite at_edge. unfold step. destruct (Nat.eqb_spec (lane (owner x)) j) as [<-|N].
    2:{ rewrite (change_none _ H Ht (not_eq_sym N));auto. }
    pose proof (proj1 (next H Ht)) as F. rewrite E in F.
    unfold advance,interpret in F. destruct (_ && _) eqn:G;[|discriminate].
    apply andb_true_iff in G as [_ G].
    unfold packet in F,G. unfold feedback,update,agrees,requires in F,G.
    cbn [owner payload finish] in F,G.
    fold (feedback (waiting (api g)) x) in F.
    destruct (feedback _ _) eqn:D; unfold interpret;cbn [fst snd].
    + assert (R:requires (waiting (api g)) (packet x (value g t x))=true).
      { apply feedback_requires;exact D. }
      unfold requires in R;cbn [packet finish owner] in R.
      rewrite R,translate_head in G. apply active_exact in G.
      destruct (resume_request _ _) as [w|] eqn:W;[|discriminate].
      pose proof (proj2 (@responds (api g) (at_node rs (snd (state_at g (lane (owner x)) rs t)))
        (lane (owner x)) (packet x (value g t x)) G eq_refl (ex_intro _ w W))) as Q.
      cbn [packet payload] in Q. rewrite W in Q. injection Q as ->.
      destruct (next_node rs (value g t x) L) as [B C]. rewrite C in F.
      split;[lia|]. now injection F as <-.
    + split;[assumption|]. now injection F as <-.
Qed.
Definition reachable_keys A g j rs :=
  nodup key_dec (map (state_at g j rs) (Raw.histories A)).
Definition cost A g j rs := length (reachable_keys A g j rs).
Theorem size A g j rs : correct A g -> client g j=root rs ->
  local_bound A g j (cost A g j rs).
Proof.
  intros H Hr. exists (map (interpret (api g) j rs) (reachable_keys A g j rs)).
  split;[now rewrite length_map|].
  intros t z Ht Hz. rewrite (reachable H Ht) in Hz. injection Hz as <-.
  change (In (local g t j) (map (interpret (api g) j rs) (reachable_keys A g j rs))).
  rewrite (proj2 (@aligned A g j rs H Hr t Ht)).
  apply in_map. unfold reachable_keys. apply nodup_In,in_map,Raw.histories_exact;assumption.
Qed.
Theorem tighter A g j rs : correct A g -> client g j=root rs ->
  local_bound A g j (Nat.min (cost A g j rs) (LocalGraph.cost (api g) j rs)).
Proof.
  intros H Hr. destruct (Nat.le_ge_cases (cost A g j rs) (LocalGraph.cost (api g) j rs)).
  - rewrite Nat.min_l by assumption. now apply size.
  - rewrite Nat.min_r by assumption. now apply LocalGraph.size.
Qed.
End ReachableGraph.
