From Stdlib Require Import List Bool PeanoNat Lia Permutation.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export FoldUpper.
Import ListNotations.
Set Implicit Arguments.

Module FoldCost.
Import Echo FoldLaw Feedback AxiomAPI AxiomRun AxiomSynthesis Justification AxiomMemory
       ResourceSearch FoldHeads FoldLower FoldUpper.

Definition replies_needed n (b : bool) := if b then n else 2*n.
Definition total n b := replies_needed n b + n.
Lemma root_values n b v :
  In v (replies (law n) (later b) root) <-> v < replies_needed n b.
Proof.
  rewrite replies_exact. split.
  - intros (t & e & H & E & F & <-).
    apply extend in H. destruct H; destruct b; try discriminate; [assumption|now apply range_group].
  - destruct b; cbn [replies_needed]; intro H.
    + exists (sent v),(finish_call v). split; [|auto].
      rewrite <- (small H) at 2. apply back_ok; lia.
    + exists [],(call v). split; [now apply head_ok|auto].
Qed.
Lemma child_values n b v x : v<n ->
  (In x (replies (law n) (later b) (child v)) <-> x = 0).
Proof.
  intro Hv. rewrite replies_exact. split.
  - intros (t & e & H & E & F & <-).
    apply extend in H. destruct H; try discriminate. reflexivity.
  - intros ->. exists (back n v),(ack v).
    split; [|auto]. rewrite <- (small Hv) at 2. apply exit_ok; lia.
Qed.
Lemma all_sites n : 0<n ->
  Permutation (sites (law n)) (root::map child (seq 0 n)).
Proof.
  intro Hn. apply NoDup_Permutation; [apply NoDup_nodup| |].
  - constructor.
    + intro Hin. apply in_map_iff in Hin as [x [H _]]; discriminate.
    + apply distinguish_map; [apply seq_NoDup|intros x y _ _ H;now injection H].
  - intros o. unfold sites. rewrite nodup_In,in_map_iff. split.
    + intros [e [<- He]]. apply letters in He as [(x & _ & ->)|[(v & _ & ->)|(v & Hv & ->)]];
       [now left|now left|right;change (In (child v) (map child (seq 0 n))); apply in_map,in_seq;lia].
    + intros [<-|Hin].
      * exists (call 0). split; [reflexivity|apply letters;left;exists 0; split;[lia|reflexivity]].
      * apply in_map_iff in Hin as [v [<- Hv]]. apply in_seq in Hv.
        exists (ack v). split; [reflexivity|apply letters; right;right; exists v; split;[lia|reflexivity]].
Qed.
Lemma sum_perm (xs ys : list nat) : Permutation xs ys -> list_sum xs = list_sum ys.
Proof.
  intro H. induction H; unfold list_sum in *; cbn [fold_right]; lia.
Qed.
Lemma root_count n b :
  length (replies (law n) (later b) root) = replies_needed n b.
Proof.
  rewrite <- (length_seq (replies_needed n b) 0) at 1.
  apply Permutation_length,NoDup_Permutation.
  - apply NoDup_nodup.
  - apply seq_NoDup.
  - intros v. rewrite root_values,in_seq;lia.
Qed.
Lemma child_count n b v : v<n ->
  length (replies (law n) (later b) (child v)) = 1.
Proof.
  intro Hv. change (length (replies (law n) (later b) (child v)) = length [0]).
  apply Permutation_length,NoDup_Permutation.
  - apply NoDup_nodup.
  - repeat constructor; auto.
  - intros x. rewrite (child_values b x Hv). cbn. intuition congruence.
Qed.
Lemma total_cost n b : 0<n ->
  list_sum (map (fun o => length (replies (law n) (later b) o)) (sites (law n))) = total n b.
Proof.
  intro Hn. rewrite (sum_perm (Permutation_map _ (all_sites Hn))).
  change (length (replies (law n) (later b) root) +
    list_sum (map (fun o => length (replies (law n) (later b) o)) (map child (seq 0 n))) = total n b).
  unfold total. rewrite root_count,map_map. f_equal.
  replace (list_sum (map (fun x => length (replies (law n) (later b) (child x))) (seq 0 n)) = n)
    with (list_sum (map (fun x => length (replies (law n) (later b) (child x))) (seq 0 n)) =
          length (seq 0 n)) by now rewrite length_seq.
  assert (E : forall x, In x (seq 0 n) -> x<n) by (intros x H; apply in_seq in H; lia).
  revert E. generalize (seq 0 n) as xs. intro xs. induction xs as [|v xs IH]; [reflexivity|].
  intro Hin.
  change (length (replies (law n) (later b) (child v)) +
   list_sum (map (fun x => length (replies (law n) (later b) (child x))) xs) = S (length xs)).
  rewrite (child_count b (Hin v (or_introl eq_refl))),IH; [lia|intros;apply Hin; now right].
Qed.
Lemma necessary n b g : 0<n -> valid (law n) g -> exact_wait g (later b) ->
  total n b <= traffic (law n) g.
Proof.
  intros Hn Hvalid Hw. unfold traffic. rewrite <- (total_cost b Hn).
  assert (H : forall o, incl (replies (law n) (later b) o) (tokens_at g o)).
  { intros o v Hv. apply nodup_In, (values_necessary (AxiomRun.necessary (proj1 Hvalid))).
    apply replies_exact in Hv as (t & e & H & E & F & V).
    apply replies_exact. exists t,e;unfold feedback in *; now rewrite Hw. }
  generalize (sites (law n)) as xs. intro xs. induction xs; [reflexivity|].
  cbn [map list_sum]. apply Nat.add_le_mono; [|assumption].
  apply NoDup_incl_length; [apply NoDup_nodup|apply H].
Qed.
Lemma exact n b p : 0<n -> traffic (law n) (machine n b p) = total n b.
Proof.
  intro Hn. unfold traffic. rewrite <- (total_cost b Hn).
  f_equal. apply map_ext_in. intros o Ho.
  change (length (nodup Nat.eq_dec (tokens (form (abi (law n) (later b) o)))) =
          length (replies (law n) (later b) o)).
  rewrite format_exact by assumption. f_equal. apply nodup_fixed_point,NoDup_nodup.
Qed.
End FoldCost.
