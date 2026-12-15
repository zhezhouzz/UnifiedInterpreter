From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Constraints.
Import ListNotations.
Set Implicit Arguments.

Module Symmetry.
Import Coloring Constraints.
(* 只有已经使用过的编号和一个新编号值得尝试。 *)
Fixpoint height (xs : assignment) :=
  match xs with
  | [] => 0
  | (_,i)::us => Nat.max (S i) (height us)
  end.
Definition palette k xs := seq 0 (Nat.min k (S (height xs))).
Lemma height_bounds xs t i : find_color xs t = Some i -> i < height xs.
Proof.
  induction xs as [|[u j] us IH]; [discriminate|]. cbn [find_color height].
  destruct (word_dec t u) as [E|H]; intro Hi; [injection Hi as ->; lia|apply IH in Hi; lia].
Qed.
Definition swap i j x := if x =? i then j else if x =? j then i else x.
Lemma involution i j x : swap i j (swap i j x) = x.
Proof.
  unfold swap. destruct (Nat.eqb_spec x i) as [->|Hi].
  - destruct (Nat.eqb_spec j i); [congruence|now rewrite Nat.eqb_refl].
  - destruct (Nat.eqb_spec x j) as [->|Hj]; [now rewrite Nat.eqb_refl|].
    now rewrite (proj2 (Nat.eqb_neq _ _) Hi),(proj2 (Nat.eqb_neq _ _) Hj).
Qed.
Lemma bijective i j x y : swap i j x = swap i j y <-> x=y.
Proof.
  split; [|congruence]. intros E. apply (f_equal (swap i j)) in E. now rewrite !involution in E.
Qed.
Lemma invariant c d i j rs :
  (forall t, d t = swap i j (c t)) -> satisfies c rs -> satisfies d rs.
Proof.
  intros H Hc r Hr E. unfold entails in *. rewrite !H,bijective in E.
  specialize (Hc r Hr E). destruct (target r) as [[a b]|]; [now rewrite !H, Hc|assumption].
Qed.
Lemma palette_bound k xs i : In i (palette k xs) -> i<k.
Proof. intro H; apply in_seq in H; lia. Qed.
Lemma available (ok : word -> Prop) k (c : memory) rs xs t :
  (forall u, ok u -> c u < k) -> satisfies c rs ->
  (forall d, (forall u, ok u -> c u = d u) -> satisfies d rs) ->
  extends c xs -> ok t ->
  exists d : memory,
    (forall u, ok u -> d u < k) /\ satisfies d rs /\ extends d xs /\
    In (d t) (palette k xs) /\
    (forall z, (forall u, ok u -> d u = z u) -> satisfies z rs).
Proof.
  intros Hb Hc Hinput Hext Ht. pose proof (Hb t Ht) as Hk.
  destruct (Nat.le_gt_cases (c t) (height xs)) as [Hle|Hgt].
  - exists c. split; [assumption|]. split; [assumption|]. split; [assumption|].
    split; [apply in_seq; lia|assumption].
  - exists (fun u => swap (height xs) (c t) (c u)).
    split.
    + intros u Hu. specialize (Hb u Hu). unfold swap.
      destruct (Nat.eqb (c u) (height xs)),(Nat.eqb (c u) (c t));lia.
    + split; [eapply invariant; [reflexivity|exact Hc]|].
      split.
      * intros u i Hi. rewrite (Hext _ _ Hi).
        pose proof (height_bounds _ _ Hi). unfold swap.
        destruct (Nat.eqb_spec i (height xs)), (Nat.eqb_spec i (c t));lia.
      * split.
        -- apply in_seq. unfold swap.
           rewrite Nat.eqb_refl. destruct (Nat.eqb_spec (c t) (height xs)); lia.
        -- intros z Hz. apply (@invariant (fun u => swap (height xs) (c t) (z u))
              z (height xs) (c t) rs).
           ++ intro u. now rewrite involution.
           ++ apply Hinput. intros u Hu. now rewrite <- (Hz u Hu),involution.
Qed.
End Symmetry.
