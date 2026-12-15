From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export MessageCheck FoldFrontier.
Import ListNotations.
Set Implicit Arguments.

Module IndexData.
(* 输入由两个等长的 n 进制向量组成。每个模式选出一个坐标。 *)
Definition block n b := n^b.
Definition width n b := block n b * block n b.
Definition group b i := if i <? b then 0 else 1.
Definition offset b i := FoldLaw.group b i.
Definition half n b m x := if m =? 0 then x / block n b else x mod block n b.
Fixpoint digit n i x :=
  match i with 0 => x mod n | S j => digit n j (x/n) end.
Definition answer n b i x := digit n (offset b i) (half n b (group b i) x).
Lemma block_pos n b : 0<n -> 0<block n b.
Proof. unfold block. intros H. induction b;cbn [Nat.pow];nia. Qed.
Lemma width_pos n b : 0<n -> 0<width n b.
Proof. intro H;unfold width;pose proof (block_pos b H);nia. Qed.
Lemma top b i : i<b -> group b i = 0 /\ offset b i = i.
Proof. intro H. unfold group,offset. rewrite (proj2 (Nat.ltb_lt _ _) H). auto using FoldLaw.small. Qed.
Lemma bottom b i : i<b -> group b (b+i) = 1 /\ offset b (b+i) = i.
Proof.
  intro H. unfold group,offset,FoldLaw.group.
  rewrite (proj2 (Nat.ltb_ge (b+i) b) ltac:(lia)). split;lia.
Qed.
Lemma range b i : i<2*b -> group b i < 2 /\ offset b i < b.
Proof.
  intros H;split;[unfold group;destruct (_ <? _); lia|now apply FoldLaw.range_group].
Qed.
Lemma half_bound n b m x : 0<n -> x<width n b -> half n b m x < block n b.
Proof.
  intros H Hx. pose proof (block_pos b H). unfold half. destruct (m =? 0).
  - apply Nat.Div0.div_lt_upper_bound;[exact Hx].
  - apply Nat.mod_upper_bound;lia.
Qed.
Lemma digit_bound n i x : 0<n -> digit n i x<n.
Proof.
  intro H. induction i as [|i IH] in x |- *; cbn [digit];[apply Nat.mod_upper_bound;lia|auto].
Qed.
Lemma answer_bound n b i x : 0<n -> answer n b i x < n.
Proof. apply digit_bound. Qed.
Lemma components n a b : 0<n -> a/n=b/n -> a mod n=b mod n -> a=b.
Proof.
  intros H Hd Hr. pose proof (Nat.div_mod a n ltac:(lia)).
  pose proof (Nat.div_mod b n ltac:(lia)) as H2. congruence.
Qed.
Lemma digits_unique n b x y : 0<n -> x < block n b -> y < block n b ->
  (forall j, j<b -> digit n j x = digit n j y) -> x=y.
Proof.
  unfold block. intros H. induction b as [|b IH] in x,y |- *;cbn [Nat.pow];[lia|].
  intros Hx Hy He. apply (@components n);[lia| |exact (He 0 ltac:(lia))].
  apply IH; [apply Nat.Div0.div_lt_upper_bound;lia|apply Nat.Div0.div_lt_upper_bound;lia|].
  intros j Hj;exact (He (S j) ltac:(lia)).
Qed.
Theorem separates n b x y : 0<n -> x<width n b -> y<width n b ->
  (forall i, i<2*b -> answer n b i x = answer n b i y) -> x=y.
Proof.
  intros H Hx Hy He. apply (@components (block n b));[now apply block_pos| |].
  - apply (@digits_unique n b _ _ H (half_bound b 0 H Hx) (half_bound b 0 H Hy)).
    intros j Hj. specialize (He j ltac:(lia)). unfold answer in He.
    destruct (top Hj) as [E F]. now rewrite E,F in He.
  - apply (@digits_unique n b _ _ H (half_bound b 1 H Hx) (half_bound b 1 H Hy)).
    intros j Hj. specialize (He (b+j) ltac:(lia)). unfold answer in He.
    destruct (bottom Hj) as [E F]. now rewrite E,F in He.
Qed.
End IndexData.
