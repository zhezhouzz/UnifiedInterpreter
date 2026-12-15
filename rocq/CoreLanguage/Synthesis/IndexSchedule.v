From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export IndexLocal TagBoundary.
Import ListNotations.
Set Implicit Arguments.

Module IndexSchedule.
Import Messages IndexData IndexLaw TagBoundary.

(* 调度标签可在一次执行中复用。读取发起时，选择数达到整个向量的大小。 *)
Definition code e := payload e.
Lemma large n b : 2<n -> 0<b -> 2*b<=width n b /\ n<=width n b.
Proof.
  intros Hn Hb. assert (H : 2*b<=block n b /\ n<=block n b).
  { unfold block. induction b as [|b IH];[lia|].
    destruct b;[rewrite Nat.pow_1_r;lia|]. specialize (IH ltac:(lia)).
    rewrite Nat.pow_succ_r';nia. }
  unfold width;nia.
Qed.
Lemma stable n b : 2<n -> 0<b -> SchedulerTags.static (law n b) (width n b) code.
Proof.
  intros Hn Hb. destruct (large Hn Hb) as [Ha Hw].
  assert (Hp:0<n) by lia. split.
  - intros e [t Ht]. apply legal_snoc in Ht as [_ [H _]].
    apply members in H as [->|[(i & Hi & ->)|[(x & Hx & ->)|[(v & Hv & ->)|(v & Hv & ->)]]]];
      cbn [code select ask tick finish_read use done issue payload];lia.
  - intros t e a [He [Hu E]] F. pose proof (proj1 (proj1 (legal_snoc _ _ _) He)) as Ht.
    rewrite (snoc _ Hp Ht) in He. rewrite (snoc _ Hp Ht) in Hu.
    destruct He as [[-> _]|Se],Hu as [[-> _]|Sa];[reflexivity| | |].
    + destruct Sa;discriminate.
    + destruct Se;discriminate.
    + remember (main t) as xs eqn:Ex. destruct Se;inversion Sa;try reflexivity.
      all: subst a; cbn [code select ask issue payload] in F;congruence.
Qed.
Theorem boundary n b : 2<n -> 0<b -> capacity (law n b)=width n b.
Proof.
  intros Hn Hb. apply Nat.le_antisymm;[exact (compatible (stable Hn Hb))|].
  assert (Hp:0<n) by lia.
  assert (Hi : 0<2*b) by lia.
  eapply Nat.le_trans;[|exact (capacity_ok (BeginAt 0) (front_ok Hp Hi))].
  unfold group_size. rewrite <- (length_seq (width n b) 0) at 1.
  eapply (distinguish_length (f:=ask));[apply seq_NoDup| |].
  - intros x y _ _ H. now injection H.
  - intros x Hx. apply in_seq in Hx. apply (candidates _ _ (front_ok Hp Hi)).
    split;[exact (sent_ok Hp Hi (proj2 Hx))|reflexivity].
Qed.
Theorem static_exact n b k : 2<n -> 0<b ->
  (exists c, SchedulerTags.static (law n b) k c) <-> width n b<=k.
Proof.
  intros Hn Hb. split.
  - intros [c H]. now rewrite <- (boundary Hn Hb);apply (compatible H).
  - intro H. destruct (stable Hn Hb) as [L E]. exists code. split;[|assumption].
    intros e Ht;exact (Nat.lt_le_trans _ _ _ (L e Ht) H).
Qed.
End IndexSchedule.
