From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Controller.
Import ListNotations.
Set Implicit Arguments.

Record plan := Plan { api : table; routing : list (event * nat) }.
Inductive feature := Cell (q : query) | Head (x : port).
Definition port_dec (x y : port) : {x=y}+{x<>y}.
Proof. decide equality; first [apply Nat.eq_dec | apply slot_dec]. Defined.
Definition feature_dec (x y : feature) : {x=y}+{x<>y}.
Proof. decide equality; first [apply query_dec | apply port_dec]. Defined.
Definition use_cell (x : feature) := match x with Cell q => [q] | _ => [] end.
Definition use_port (x : feature) := match x with Head w => [w] | _ => [] end.
Definition assemble a xs :=
  Layout (flat_map use_cell xs) (flat_map use_port xs) (api a) (routing a).
Definition base a := assemble a [].
Definition read_feature p a t f :=
  match f with
  | Cell q => meaning q t
  | Head x => match local (base a) p t with None => 0 | Some fs => inspect fs x end
  end.
Definition agrees p a xs t u :=
  forall f, In f xs -> read_feature p a t f = read_feature p a u f.
Lemma in_cells a xs q : In q (cells (assemble a xs)) <-> In (Cell q) xs.
Proof.
  cbn [assemble cells]. rewrite in_flat_map. split.
  - intros [[q'|y] [Hin H]]; [destruct H as [->|[]]; assumption|contradiction].
  - intro H. exists (Cell q); split; [assumption|now left].
Qed.
Lemma in_ports a xs x : In x (ports (assemble a xs)) <-> In (Head x) xs.
Proof.
  cbn [assemble ports]. rewrite in_flat_map. split.
  - intros [[q|y] [Hin H]]; [contradiction|destruct H as [->|[]]; assumption].
  - intro H. exists (Head x); split; [assumption|now left].
Qed.
Lemma split_bank (m n x y : bank) :
  length m = length n -> (m ++ x = n ++ y <-> m = n /\ x = y).
Proof.
  revert n. induction m; intros [|b n] H; cbn in *; try discriminate; [tauto|].
  specialize (IHm n ltac:(lia)). split.
  - intro E; injection E as -> E. apply IHm in E as [-> ->]. auto.
  - intros [E ->]; now injection E as -> ->.
Qed.
Lemma storage_exact a xs t u :
  storage (assemble a xs) t = storage (assemble a xs) u <->
  forall q, In (Cell q) xs -> meaning q t = meaning q u.
Proof.
  unfold storage,snapshot. rewrite map_ext_in_iff. now setoid_rewrite in_cells.
Qed.
Lemma observation_exact A p a xs t u : delivers_all A p (base a) ->
  denotes A p t -> denotes A p u ->
  (observation (assemble a xs) p t = observation (assemble a xs) p u <-> agrees p a xs t u).
Proof.
  intros Htot Ht Hu. destruct (Htot _ Ht) as [fs Hf]. destruct (Htot _ Hu) as [gs Hg].
  unfold observation.
  change (local (base a) p t) with (local (assemble a xs) p t) in Hf.
  change (local (base a) p u) with (local (assemble a xs) p u) in Hg.
  rewrite Hf,Hg. cbn [option_map].
  assert (inj : forall m n : bank, Some m = Some n <-> m=n) by (intros; intuition congruence).
  rewrite inj. unfold key.
  rewrite split_bank by (unfold storage,snapshot; now rewrite !length_map).
  rewrite storage_exact.
  change (local (assemble a xs) p t) with (local (base a) p t) in Hf.
  change (local (assemble a xs) p u) with (local (base a) p u) in Hg.
  split.
  - intros [Hc Hp] [q|x] Hin; cbn [read_feature]; [now apply Hc|].
    rewrite Hf,Hg. apply (ext_in_map Hp). now apply in_ports.
  - intro H; split.
    + intros q Hin. apply (H (Cell q) Hin).
    + apply map_ext_in. intros x Hin. apply in_ports in Hin. specialize (H _ Hin).
      cbn [read_feature] in H. now rewrite Hf,Hg in H.
Qed.

(* 选择额外的寄存器会增加后继约束。已有的冲突只能通过增加区分当前历史的观察来消解。 *)
Lemma answer_weaken A p a xs ys t u e : incl xs ys ->
  answer A p (assemble a ys) t e = answer A p (assemble a ys) u e ->
  answer A p (assemble a xs) t e = answer A p (assemble a xs) u e.
Proof.
  intros Hin. unfold answer. destruct (admitted A p t e), (admitted A p u e);
    try discriminate; try reflexivity.
  intro E; injection E as E. f_equal. apply storage_exact.
  intros q Hq. apply (proj1 (storage_exact a ys _ _) E). now apply Hin.
Qed.
Definition separates p a t u f := negb (Nat.eqb (read_feature p a t f) (read_feature p a u f)).
Definition distinct xs f := if in_dec feature_dec f xs then false else true.
Definition repairs p a xs w pool :=
  match w with
  | Lost _ => []
  | Clash t u _ => filter (fun f => distinct xs f && separates p a t u f) pool
  end.
Lemma repair_member p a xs w pool f : In f (repairs p a xs w pool) ->
  In f pool /\ ~In f xs.
Proof.
  destruct w; [contradiction|]. intros H. apply filter_In in H as [Hin Hf].
  apply andb_true_iff in Hf as [Hf _]. unfold distinct in Hf.
  destruct (in_dec feature_dec f xs); [discriminate|auto].
Qed.
Theorem repair_necessary A p a xs ys w pool :
  incl xs ys -> incl ys pool -> refutes A p (assemble a xs) w ->
  feasible A p (assemble a ys) ->
  exists f, In f (repairs p a xs w pool) /\ In f ys.
Proof.
  intros Hxy Hyp Hbad [Htot Hc]. change (delivers_all A p (base a)) in Htot.
  destruct w as [t|t u e].
  - destruct Hbad as [Ht Hlost]. change (local (base a) p t = None) in Hlost.
    destruct (Htot _ Ht); congruence.
  - destruct Hbad as (Ht & Hu & Ho & Hne).
    apply (observation_exact xs Htot Ht Hu) in Ho.
    destruct (find (separates p a t u) ys) as [f|] eqn:Hsep.
    + apply find_some in Hsep as [Hin Hsep].
      exists f; split; [|assumption]. apply filter_In. split; [auto|].
      rewrite Hsep,andb_true_r. unfold distinct.
      destruct (in_dec feature_dec f xs) as [Hf|]; [|reflexivity].
      unfold separates in Hsep. rewrite (Ho f Hf),Nat.eqb_refl in Hsep. discriminate.
    + exfalso. apply Hne. apply (answer_weaken _ _ _ _ _ _ Hxy).
      apply Hc; auto. apply (observation_exact ys Htot Ht Hu).
      intros f Hin. apply (find_none _ _ Hsep) in Hin. unfold separates in Hin.
      now rewrite negb_false_iff,Nat.eqb_eq in Hin.
Qed.
