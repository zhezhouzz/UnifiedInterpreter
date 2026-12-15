From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export IndexLaw.
Import ListNotations.
Set Implicit Arguments.

Module IndexLower.
Import Feedback Messages MessageLower IndexData IndexLaw.

(* 固定状态与可见请求头之后，处理器必须对同一事件给出相同回复。 *)
Definition states g b := nodup Nat.eq_dec
  (map (fun i => memory g (front i)) (seq 0 (2*b))).
Definition packet_for g m x :=
  let obs := observation (current g (front 0)) in
  match control g m obs (ask x) with Some a => snd a | None => 0 end.
Definition signature_at g b x := map (fun m => packet_for g m x) (states g b).
Fixpoint tuples (xs : list nat) k :=
  match k with
  | 0 => [[]]
  | S i => map (fun c => fst c::snd c) (list_prod xs (tuples xs i))
  end.
Lemma tuples_length xs k : length (tuples xs k) = length xs ^ k.
Proof. induction k;[reflexivity|cbn [tuples Nat.pow]; now rewrite length_map,length_prod,IHk]. Qed.
Lemma tuples_cover xs ys : incl ys xs -> In ys (tuples xs (length ys)).
Proof.
  induction ys as [|y ys IH];intro H;[now left|].
  cbn [length tuples]. apply in_map_iff. exists (y,ys). split;[reflexivity|].
  apply in_prod;[apply H;now left|]. apply IH;intros x Hx;apply H;now right.
Qed.
Lemma states_iff g b m : In m (states g b) <-> exists i, i<2*b /\ m = memory g (front i).
Proof.
  unfold states. rewrite nodup_In,in_map_iff. setoid_rewrite in_seq.
  split;intros [i [H E]];exists i;intuition lia.
Qed.
Lemma range_states n b g k : 0<n -> correct (law n b) g -> private_bound (law n b) g k ->
  length (states g b) <= k.
Proof.
  intros Hn H [xs [Hlen Hk]]. eapply Nat.le_trans;[|exact Hlen].
  apply NoDup_incl_length;[apply NoDup_nodup|].
  intros m Hm;apply states_iff in Hm as [i [Hi ->]].
  exact (Hk _ _ (front_ok Hn Hi) (reachable H (front_ok Hn Hi))).
Qed.
Section Family.
Variable n b : nat.
Variable g : device.
Hypothesis Hn : 0<n.
Hypothesis H : correct (law n b) g.
Lemma before_view i j : i<2*b -> j<2*b ->
  observation (current g (front i)) = observation (current g (front j)).
Proof.
  intros Hi Hj. apply same_view. intros [|r].
  - pose proof (width_pos b Hn) as Hx.
    exact (eq_trans (needs H (sent_ok Hn Hi Hx)) (eq_sym (needs H (sent_ok Hn Hj Hx)))).
  - assert (E : forall u, u<2*b -> local g (front u) (S r) = local g [] (S r)).
    { intros u Hu; exact (@change_none _ _ [] (select u) (S r) H (front_ok Hn Hu) ltac:(discriminate)). }
    now rewrite !E by assumption.
Qed.
Lemma sent_view i x j y :
  waiting (api g) read = true -> i<2*b -> x<width n b -> j<2*b -> y<width n b ->
  observation (current g (sent i x)) = observation (current g (sent j y)).
Proof.
  intros Hd Hi Hx Hj Hy. apply same_view. intros [|r].
  - exact (eq_trans (hidden H (sent_ok Hn Hi Hx) Hd) (eq_sym (hidden H (sent_ok Hn Hj Hy) Hd))).
  - assert (E : forall u v, u<2*b -> v<width n b -> local g (sent u v) (S r) = local g [] (S r)).
    { intros u v Hu Hv.
      exact (eq_trans (change_none (S r) H (sent_ok Hn Hu Hv) ltac:(discriminate))
        (@change_none _ _ [] (select u) (S r) H (front_ok Hn Hu) ltac:(discriminate))). }
    now rewrite !E by assumption.
Qed.
Lemma early_head i x :
  waiting (api g) read = false -> i<2*b -> x<width n b ->
  AxiomRun.header (local g (sent i x) 0) = Some (S (S (answer n b i x))).
Proof.
  intros Hd Hi Hx. pose proof (needs H (exit_ok Hn Hi Hx)) as E.
  change (AxiomRun.header (local g (back n b i x) (lane read)) = Some (S (S (answer n b i x)))) in E.
  unfold back,finish_read in E. rewrite (unchanged H (back_ok Hn Hi Hx) Hd) in E. exact E.
Qed.
Lemma value_at i x : i<2*b -> value g (front i) (ask x) = packet_for g (memory g (front i)) x.
Proof.
  intro Hi. unfold value,probe,packet_for,memory. now rewrite (before_view (j:=0) Hi ltac:(lia)).
Qed.
Lemma code_ok x : waiting (api g) read = false -> x<width n b ->
  In (signature_at g b x) (tuples (formats g read) (length (states g b))).
Proof.
  intros Hd Hx. replace (length (states g b)) with (length (signature_at g b x)) by
    (unfold signature_at; apply length_map).
  apply tuples_cover. intros v Hv;apply in_map_iff in Hv as [m [<- Hm]].
  apply states_iff in Hm as [i [Hi ->]]. rewrite <- value_at by assumption.
  exact (early_token H (sent_ok Hn Hi Hx) Hd).
Qed.
Lemma decode i x y : waiting (api g) read = false -> i<2*b -> x<width n b -> y<width n b ->
  signature_at g b x = signature_at g b y -> answer n b i x = answer n b i y.
Proof.
  intros Hd Hi Hx Hy E. assert (Hv : value g (front i) (ask x) = value g (front i) (ask y)).
  { rewrite !value_at by assumption. exact (ext_in_map E _ (proj2 (states_iff _ _ _) (ex_intro _ i (conj Hi eq_refl)))). }
  pose proof (same_step H (sent_ok Hn Hi Hx) (sent_ok Hn Hi Hy) eq_refl Hv) as Hsame.
  pose proof (early_head Hd Hi Hx) as Hl. pose proof (early_head Hd Hi Hy) as Hr.
  change (local g (sent i x) 0 = local g (sent i y) 0) in Hsame. congruence.
Qed.
Theorem encoding : waiting (api g) read = false ->
  width n b <= length (formats g read) ^ length (states g b).
Proof.
  intro Hd. rewrite <- tuples_length, <- (length_seq (width n b) 0) at 1.
  apply (distinguish_length (f:=signature_at g b));[apply seq_NoDup| |].
  - intros x y Hx Hy E. apply in_seq in Hx,Hy.
    apply (@separates n b x y);[assumption|lia|lia|]. intros i Hi; apply decode;auto;lia.
  - intros x Hx;apply in_seq in Hx;apply code_ok;auto;lia.
Qed.
Theorem compressed k r : 0<b -> waiting (api g) read = false ->
  private_bound (law n b) g k -> message_bound g read r -> width n b <= r^k.
Proof.
  intros Hb Hd Hk Hr. pose proof (encoding Hd) as E.
  pose proof (range_states Hn H Hk). unfold message_bound in Hr.
  assert (Hp : 0 < length (formats g read)).
  { pose proof (early_token H (sent_ok Hn (b:=b) (i:=0) ltac:(lia) (width_pos b Hn)) Hd) as Htok.
    destruct (formats g read);[contradiction|cbn [length];lia]. }
  eapply Nat.le_trans;[exact E|]. apply Nat.pow_le_mono; lia.
Qed.
Lemma finish_only i x v : i<2*b -> x<width n b ->
  legal (law n b) (sent i x ++ [finish_read v]) -> v=answer n b i x.
Proof.
  intros Hi Hx Ht. rewrite (snoc _ Hn (sent_ok Hn Hi Hx)) in Ht.
  destruct Ht as [[E _]|Hs];[discriminate|].
  change (step n b [select i;ask x] (finish_read v)) in Hs.
  inversion Hs;reflexivity.
Qed.
Lemma picked v : 0<b -> v<n -> v<width n b /\ answer n b b v = v.
Proof.
  intros Hb Hv. assert (Hle : n <= block n b).
  { replace n with (n^1) at 1 by (now rewrite Nat.pow_1_r).
    unfold block. apply Nat.pow_le_mono_r;lia. }
  split;[unfold width;nia|].
  destruct (bottom (i:=0) Hb) as [Eg Ei]. rewrite Nat.add_0_r in Eg,Ei.
  unfold answer; rewrite Eg,Ei. unfold half. cbn [Nat.eqb digit].
  rewrite (Nat.mod_small v (block n b)) by lia. apply Nat.mod_small;assumption.
Qed.
Theorem late k : 0<b -> waiting (api g) read = true ->
  private_bound (law n b) g k -> n <= k.
Proof.
  intros Hb Hd [xs [Hlen Hk]]. eapply Nat.le_trans;[|exact Hlen]. rewrite <- (length_seq n 0) at 1.
  apply (distinguish_length (f:=fun x => memory g (sent b x))); [apply seq_NoDup| |].
  - intros x y Hx Hy E. apply in_seq in Hx,Hy.
    destruct (picked Hb (proj2 Hx)) as [X Ex],(picked Hb (proj2 Hy)) as [Y Ey].
    assert (Hi:b<2*b) by lia.
    assert (Hprobe : probe (current g (sent b x)) (finish_read x) =
                     probe (current g (sent b y)) (finish_read x)).
    { unfold memory in E. unfold probe. now rewrite E,(sent_view Hd Hi X Hi Y). }
    assert (Ht : available (probe (current g (sent b x)) (finish_read x)) = true).
    { apply (proj2 (menu_test _ H (sent_ok Hn Hi X))).
      pose proof (back_ok Hn Hi X) as Hx'. unfold back in Hx'. now rewrite Ex in Hx'. }
    rewrite Hprobe in Ht. apply (proj1 (menu_test _ H (sent_ok Hn Hi Y))) in Ht.
    exact (eq_trans (finish_only Hi Y Ht) Ey).
  - intros x Hx;apply in_seq in Hx.
    pose proof (sent_ok Hn (i:=b) (b:=b) ltac:(lia) (proj1 (picked Hb (proj2 Hx)))) as Hl.
    exact (Hk _ _ Hl (reachable H Hl)).
Qed.
End Family.
End IndexLower.
