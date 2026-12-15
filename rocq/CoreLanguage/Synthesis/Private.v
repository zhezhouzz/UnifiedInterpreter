From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Information.
Import ListNotations.
Set Implicit Arguments.

(* 计算可达私有状态数。搜索仅使用有限查询基，但不预先固定寄存器之间的相关性。 *)
Definition states A p l := nodup bank_dec (map (storage l) (sample A p l)).
Definition cardinal A p z := length (states A p (build z)).
Lemma states_exact A p l m :
  In m (states A p l) <-> exists t, denotes A p t /\ storage l t = m.
Proof.
  unfold states. rewrite nodup_In,in_map_iff. split.
  - intros [t [<- H]]. exists t; split; [apply (reachable_sound _ _ _ _ H)|reflexivity].
  - intros [t [Ht <-]]. destruct (reachable_covers (cells l) Ht) as (u & Hu & E).
    exists u; split; [symmetry; exact (same_storage E)|exact Hu].
Qed.
Lemma restore_subset a xs ys : incl xs ys ->
  exists decode : bank -> bank, forall u,
    decode (storage (assemble a ys) u) = storage (assemble a xs) u.
Proof.
  intros Hin. set (large := cells (assemble a ys)).
  exists (fun m => map (fun q => nth (offset large q) m 0) (cells (assemble a xs))).
  intros u. unfold storage at 2. unfold snapshot. apply map_ext_in.
  intros q Hq. apply in_cells in Hq. specialize (Hin _ Hq).
  assert (Hq' : In q large) by (apply in_cells; assumption).
  pose proof (fetch_exact _ _ u Hq') as H. unfold fetch in H.
  now apply nth_error_nth with (d:=0) in H.
Qed.
Theorem cardinal_monotone A p a xs ys :
  incl xs ys -> cardinal A p (a,xs) <= cardinal A p (a,ys).
Proof.
  intro Hin. destruct (restore_subset a Hin) as [decode H].
  unfold cardinal. rewrite <- (length_map decode (states A p (build (a,ys)))).
  apply NoDup_incl_length; [apply NoDup_nodup|].
  intros m Hm. apply states_exact in Hm as [t [Ht <-]].
  apply in_map_iff. exists (storage (build (a,ys)) t). split; [apply H|].
  apply states_exact; eauto.
Qed.
Fixpoint fewest (metric : choice -> nat) b xs :=
  match xs with
  | [] => b
  | x :: rest => fewest metric (if metric x <? metric b then x else b) rest
  end.
Lemma fewest_exact metric b xs :
  In (fewest metric b xs) (b::xs) /\
  forall y, In y (b::xs) -> metric (fewest metric b xs) <= metric y.
Proof.
  revert b. induction xs as [|x xs IH]; intros b; cbn [fewest].
  - split; [now left|intros y [<-|[]]; auto].
  - destruct (Nat.ltb_spec (metric x) (metric b)).
    + destruct (IH x) as [Hin Hle]. split; [now right|]. intros y [<-|Hy]; [|auto].
      specialize (Hle x (or_introl eq_refl)). lia.
    + destruct (IH b) as [Hin Hle]. split; [destruct Hin; cbn; auto|].
      intros y [<-|[<-|Hy]]; [apply Hle; now left| |apply Hle; now right].
      specialize (Hle b (or_introl eq_refl)). lia.
Qed.
Definition cheapest A p see :=
  fewest (cardinal A p) (initial_choice A p) (restricted A p see).
Definition economical A p see :=
  let l := build (cheapest A p see) in
  Artifact (alphabet A) l (storage l []) (synthesize A p l).
Theorem cheapest_valid A p see :
  let z := cheapest A p see in
  candidate A p z /\ feasible A p (build z) /\ matches_control A p see (fst z).
Proof.
  unfold cheapest. generalize (proj1 (fewest_exact (cardinal A p) (initial_choice A p)
                                                   (restricted A p see))).
  generalize (fewest (cardinal A p) (initial_choice A p) (restricted A p see)) as z.
  intros z [<-|Hin].
  - split; [|split; [apply full_feasible|apply direct_conforms]].
    split; [now left|split; [apply NoDup_nodup|intros f Hf; now apply nodup_In in Hf]].
  - apply in_flat_map in Hin as [a [Ha H]]. apply in_map_iff in H as [xs [<- Hxs]].
    apply filter_In in Ha as [Ha Hc]. apply conforms_exact in Hc.
    apply frontier_sound in Hxs as [Hw Hf]. split; [split; assumption|auto].
Qed.
Theorem fewest_optimal A p see z f :
  candidate A p z -> faithful A p see (build z) f ->
  cardinal A p (cheapest A p see) <= cardinal A p z.
Proof.
  destruct z as [a ys]. cbn [build]. intros [Ha Hw] H.
  apply faithful_iff in H as [Hr Hc]. apply realizes_feasible in Hr.
  destruct (frontier_covers Hw Hr) as (xs & Hin & Hsub).
  assert (Hspace : In (a,xs) (restricted A p see)).
  { apply in_flat_map; exists a. split; [apply filter_In; now rewrite conforms_exact|now apply in_map]. }
  eapply Nat.le_trans; [apply (proj2 (fewest_exact _ _ _)); right; exact Hspace|].
  now apply cardinal_monotone.
Qed.
Theorem state_minimal A p see :
  let g := economical A p see in
  faithful A p see (config g) (decide g) /\
  (forall z f, candidate A p z -> faithful A p see (build z) f ->
    cardinal A p (cheapest A p see) <= cardinal A p z) /\
  (forall (S : Type) (pi : policy S) n s, launch g p pi n s = reference A p pi n s []).
Proof.
  destruct (cheapest_valid A p see) as [_ [[Htot Hc] Ho]].
  split.
  - apply faithful_iff; split; [|exact Ho]. apply implementation_sufficient;
      [exact Htot|now apply consistent_implements].
  - split; [apply fewest_optimal|intros; eapply interpret_exact;
      [exact Htot|now apply consistent_implements|apply denotes_nil|reflexivity]].
Qed.
Theorem private_at_least A p l f ts xs :
  realizes A p l f -> (forall x : nat, In x xs -> denotes A p (ts x)) ->
  length (private_range l ts xs) <= length (states A p l).
Proof.
  intros _ H. apply NoDup_incl_length; [apply NoDup_nodup|].
  intros m Hm. apply nodup_In in Hm. apply in_map_iff in Hm as [x [<- Hx]].
  apply states_exact. exists (ts x); auto.
Qed.
