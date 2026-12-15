From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Echo Eager Private.
Import ListNotations.
Set Implicit Arguments.

Module Tradeoff.
Import Echo.
Definition closed_bit := Count (phase root true).
Definition observations n :=
  Cell closed_bit :: Head (At root) :: map (fun v => Head (At (child v))) (seq 0 n).
Definition solution n : choice := (eager (spec n) source,observations n).
Definition design n := build (solution n).
Definition shape_key t := (meaning closed_bit t,position (after source t 0)).
Definition event_in n e : In e (alphabet (spec n)) -> In (owner e) (sites (spec n)).
Proof. intro H. apply nodup_In. now apply in_map. Qed.
Lemma child_feature n v : v<n -> In (Head (At (child v))) (observations n).
Proof. intro H. right; right. apply in_map_iff; exists v; split; [reflexivity|apply in_seq; lia]. Qed.
Lemma closed_feature n : 0<n -> In closed_bit (fields (spec n)).
Proof.
  intro Hn. unfold fields. apply nodup_In,in_flat_map.
  exists (finish_call 0); split; [apply letters; exists 0; auto|].
  apply in_flat_map. exists (fresh (finish_call 0)). split; now left.
Qed.
Lemma feature_candidate n : 0<n -> within (observations n) (basis (spec n)).
Proof.
  intro Hn. split.
  - constructor.
    + intros [H|Hin]; [discriminate|]. apply in_map_iff in Hin as [v [E _]]. discriminate.
    + constructor.
      * intro H. apply in_map_iff in H as [v [E _]]. discriminate.
      * apply distinguish_map; [apply seq_NoDup|]. intros x y _ _ E. now injection E.
  - intros f [<-|[<-|H]]; unfold basis.
    + apply in_or_app; left. apply in_map. now apply closed_feature.
    + apply in_or_app; right. apply in_or_app; left. apply in_map_iff. exists root.
      split; [reflexivity|]. apply (event_in n (call 0)),letters. exists 0; auto.
    + apply in_map_iff in H as [v [<- Hv]]. apply in_seq in Hv.
      apply in_or_app; right. apply in_or_app; left. apply in_map_iff. exists (child v).
      split; [reflexivity|]. apply (event_in n (ack v)),letters. exists v; split; [lia|auto].
Qed.
Lemma locations n t i : shape n t -> position (after source t 0) = Some i ->
  In (Head (At (Slot 0 i))) (observations n).
Proof.
  intros H E; destruct H.
  - change (Some 0 = Some i) in E. injection E as <-. right; now left.
  - change (Some (S v) = Some i) in E. injection E as <-. now apply child_feature.
  - change (Some (S v) = Some i) in E. injection E as <-. now apply child_feature.
  - discriminate.
Qed.
Lemma decisions n t u :
  denotes (spec n) source t -> denotes (spec n) source u ->
  observation (design n) source t = observation (design n) source u ->
  shape_key t = shape_key u.
Proof.
  intros Ht Hu Ho. pose proof (fun t H => eager_local [] (A:=spec n) (p:=source) (t:=t) H) as Htot.
  assert (H : delivers_all (spec n) source (base (eager (spec n) source))).
  { intros v Hv. destruct (Htot v Hv) as [fs [Hfs _]]. now exists fs. }
  apply (observation_exact (observations n) H Ht Hu) in Ho. unfold shape_key. f_equal.
  - exact (Ho _ (or_introl eq_refl)).
  - assert (Hhead : forall i, In (Head (At (Slot 0 i))) (observations n) ->
       bit (active (position (after source t 0)) i) = bit (active (position (after source u 0)) i)).
    { intros i Hin. specialize (Ho _ Hin).
      rewrite (eager_feature _ Ht),(eager_feature _ Hu) in Ho. exact Ho. }
    destruct (position (after source t 0)) as [i|] eqn:Et.
    + specialize (Hhead i (locations (proj1 (shape_exact _ _) Ht) Et)).
      destruct (position (after source u 0)) as [j|].
      * cbn [active] in Hhead. rewrite Nat.eqb_refl in Hhead.
        destruct (Nat.eqb_spec j i); [congruence|discriminate].
      * cbn [active] in Hhead. rewrite Nat.eqb_refl in Hhead. discriminate.
    + destruct (position (after source u 0)) as [j|] eqn:Eu; [|reflexivity].
      specialize (Hhead j (locations (proj1 (shape_exact _ _) Hu) Eu)).
      cbn [active] in Hhead. rewrite Nat.eqb_refl in Hhead. discriminate.
Qed.
Lemma end_blocked n v e : v<n -> answer (spec n) source (design n) (finished_trace v) e = None.
Proof.
  intro Hv; unfold answer. destruct (admitted _ _ _ _) eqn:Ha; [|reflexivity].
  apply (admitted_exact _ (accept_final Hv)) in Ha. apply shape_exact in Ha.
  assert (H : forall t, shape n t -> length t <= 3).
  { intros t H; destruct H; cbn; lia. }
  specialize (H _ Ha). cbn in H. lia.
Qed.
Theorem split_feasible n : feasible (spec n) source (design n).
Proof.
  split.
  - intros t H. destruct (eager_local (observations n) H) as [fs [Hfs _]]. now exists fs.
  - intros t u Ht Hu Ho e. pose proof (decisions Ht Hu Ho) as Hk.
    apply shape_exact in Ht,Hu. destruct Ht,Hu;
      cbn [shape_key after source branches sent after_call finished_trace received
           local_events filter starts_on call finish_call ack issue done finish owner root child
           site lane negb andb fold_left resume payload position nth Nat.eqb closed_bit
           meaning phase matches same List.length] in Hk; try discriminate; try reflexivity.
    all: try (injection Hk as ->; reflexivity).
    now rewrite !end_blocked.
Qed.
Lemma single_cell n : cells (design n) = [closed_bit].
Proof.
  unfold design,build,solution,observations. cbn [fst snd assemble cells flat_map use_cell app].
  f_equal. generalize (seq 0 n) as xs. intros xs. induction xs; auto.
Qed.
Lemma boolean_state n t : denotes (spec n) source t ->
  storage (design n) t = [0] \/ storage (design n) t = [1].
Proof.
  intros H. unfold storage; rewrite single_cell. apply shape_exact in H.
  destruct H; [left|left|right|right]; reflexivity.
Qed.
Theorem split_tight n : 0<n ->
  length (private_range (design n) sent (seq 0 n)) = 1 /\
  length (head_range (design n) source sent (seq 0 n)) = n /\
  length (tokens (form (types (design n) root))) = n.
Proof.
  intro Hn. destruct (proj1 (controller_exact _ _ _) (split_feasible n)) as [f Hf].
  assert (Hp : length (private_range (design n) sent (seq 0 n)) = 1).
  { apply Nat.le_antisymm.
    - apply (NoDup_incl_length (l':=[[0]]) (NoDup_nodup _ _)).
      intros x H. apply nodup_In in H. apply in_map_iff in H as [v [<- _]].
      unfold storage; rewrite single_cell. now left.
    - assert (Hin : In (storage (design n) (sent 0)) (private_range (design n) sent (seq 0 n))).
      { apply nodup_In,in_map_iff. exists 0; split; [reflexivity|apply in_seq; lia]. }
      destruct (private_range _ _ _); [contradiction|cbn; lia]. }
  split; [exact Hp|]. split.
  - apply Nat.le_antisymm.
    + unfold head_range. apply Nat.le_trans with
        (m:=length (map (fun v => visible (design n) source (sent v)) (seq 0 n))).
      * apply NoDup_incl_length; [apply NoDup_nodup|intros x H; now apply nodup_In in H].
      * rewrite length_map,length_seq; auto.
    + pose proof (product_bound Hf (separates n) (seq_NoDup _ _)) as H.
      rewrite length_seq,Hp,Nat.mul_1_l in H. exact H.
  - apply Nat.le_antisymm.
    + unfold types,design,build,solution,eager. cbn [fst snd methods assemble].
      rewrite eager_table,lookup_map.
      * cbn [eager_descriptor form]. rewrite tokens_choose.
        rewrite <- (length_seq n 0) at 2. apply NoDup_incl_length; [apply values_unique|].
        intros v H. apply values_exact in H as [t Ht].
        apply denotes_snoc in Ht as [_ [[Hi _] _]].
        apply letters in Hi as [w [Hw [E|[E|E]]]]; try discriminate.
        injection E as ->. apply in_seq; lia.
      * apply (event_in n (call 0)),letters. exists 0; auto.
    + pose proof (reply_state_bound Hf (separates n) (seq_NoDup _ _)) as H.
      change (length (private_range (design n) (after_call root) (seq 0 n)) = 1) in Hp.
      rewrite length_seq,Hp,Nat.mul_1_l in H. exact H.
Qed.

Lemma eager_candidate n : 0<n -> candidate (spec n) source (solution n).
Proof. intro H; split; [apply eager_in|now apply feature_candidate]. Qed.
Lemma eager_two n : cardinal (spec n) source (solution n) <= 2.
Proof.
  unfold cardinal. apply (NoDup_incl_length (l':=[[0];[1]]) (NoDup_nodup _ _)).
  intros m H. apply states_exact in H as [t [Ht <-]].
  destruct (boolean_state Ht) as [E|E]; [left|right; left]; now symmetry.
Qed.
Lemma eager_faithful n see :
  exists f, faithful (spec n) source see (design n) f.
Proof.
  destruct (proj1 (controller_exact _ _ _) (split_feasible n)) as [f Hf].
  exists f. apply faithful_iff. split; [exact Hf|]. apply cursor_sees_all,eager_observes.
Qed.
Lemma paired_root n : 0<n -> has_end (spec n) root = true.
Proof.
  intro H; apply existsb_exists. exists (finish_call 0).
  split; [apply letters; exists 0; auto|reflexivity].
Qed.
Lemma paired_boundary n os a :
  0<n -> describes (spec n) source os a -> In root os ->
  boundary (lookup (api a) root) <> Atomic.
Proof.
  intros Hn Hd. induction Hd; [contradiction|].
  cbn [extend_plan api lookup]. destruct (slot_dec o root) as [->|Hne].
  - rewrite (paired_root Hn) in H1. cbn [boundary]. intuition congruence.
  - intros [E|Hin]; [contradiction|auto].
Qed.
Lemma root_timing n z : 0<n -> candidate (spec n) source z ->
  boundary (types (build z) root) <> Atomic.
Proof.
  destruct z as [a xs]. intros Hn [Ha _].
  assert (Hroot : In root (sites (spec n))) by
    (apply (event_in n (call 0)),letters; exists 0; auto).
  cbn [fst] in Ha. destruct Ha as [<-|Hin].
  - change (boundary (interface (spec n) source root) <> Atomic).
    unfold sites in Hroot. apply nodup_In in Hroot. rewrite interface_exact by assumption.
    cbn [canonical boundary]. now rewrite (waiting_is_safe Hn).
  - apply designs_exact in Hin. apply (paired_boundary Hn Hin Hroot).
Qed.
Lemma two_stages n l f : 0<n -> realizes (spec n) source l f ->
  boundary (types l root) <> Await ->
  2 <= length (states (spec n) source l).
Proof.
  intros Hn Hr Hearly. destruct (realizes_feasible Hr) as [Htot Hc].
  pose proof (accept_call (v:=0) Hn) as Hs. pose proof (accept_completion (v:=0) Hn) as Hd.
  destruct (Htot _ Hs) as [fs Hfs].
  assert (Hready : exists b, fs 0 = Ready b).
  { change (commit (start (types l) source) (issue root (recode (renaming l) (call 0))) = Some fs) in Hfs.
    apply delivered in Hfs as [Hfs _].
    cbn [start source branches nth translate issue finish deliver react owner lane root payload] in Hfs.
    change (Slot 0 0) with root in Hfs. rewrite (proj2 (same_spec _ _) eq_refl) in Hfs.
    destruct (encode _ _) eqn:E; [|discriminate]. destruct (boundary (types l root)) eqn:Ek;
     [| |contradiction]; injection Hfs as E'; eauto. }
  destruct Hready as [b Hb].
  assert (Hgs : local l source (received 0) = Some (replace fs 0 (Ready b))).
  { change (received 0) with (sent 0 ++ [finish_call 0]). rewrite local_snoc,Hfs.
    change (commit fs (finish_call 0) = Some (replace fs 0 (Ready b))).
    unfold commit. cbn [finish_call done owner root lane].
    now rewrite Hb. }
  assert (Hneq : storage l (sent 0) <> storage l (received 0)).
  { intro Eq. assert (Ho : observation l source (sent 0) = observation l source (received 0)).
    { unfold observation. rewrite Hfs,Hgs. cbn [option_map]. unfold key. rewrite Eq.
      f_equal; f_equal.
      assert (Hsame : forall j, fs j = replace fs 0 (Ready b) j).
      { intros j. unfold replace. destruct (Nat.eqb_spec 0 j) as [<-|]; auto. }
      apply map_ext. intros [j|o]; cbn [inspect]; now rewrite <- Hsame. }
    specialize (Hc _ _ Hs Hd Ho (finish_call 0)). unfold answer in Hc.
    rewrite (proj2 (admitted_exact (finish_call 0) Hs) Hd) in Hc.
    destruct (admitted _ _ _ _) eqn:E; [|discriminate].
    apply (admitted_exact _ Hd) in E. apply denotes_snoc in E as [_ [[_ [H _]] _]].
    apply H; right; now left. }
  apply (NoDup_incl_length (l:=[storage l (sent 0); storage l (received 0)])).
  - repeat constructor; cbn; intuition congruence.
  - intros m [<-|[<-|[]]]; apply states_exact; eauto.
Qed.
Theorem separation n see : 2<n ->
  let z := cheapest (spec n) source see in
  let l := build z in
  mode (spec n) source root = Await /\
  boundary (types l root) = Split /\
  cardinal (spec n) source z = 2 /\
  (forall l' f, realizes (spec n) source l' f -> boundary (types l' root) = Await ->
     n <= length (states (spec n) source l')).
Proof.
  intro Hn. assert (Hpos : 0<n) by lia.
  set (z := cheapest (spec n) source see).
  pose proof (state_minimal (spec n) source see) as [[Hr Hobs] [Hopt Hpi]].
  destruct (eager_faithful n see) as [f Hf].
  assert (Hub : cardinal (spec n) source z <= 2).
  { eapply Nat.le_trans; [apply (Hopt _ f (eager_candidate Hpos) Hf)|apply eager_two]. }
  assert (Hlb : forall l' g, realizes (spec n) source l' g -> boundary (types l' root) = Await ->
     n <= length (states (spec n) source l')).
  { intros l' g Hg Hw. eapply Nat.le_trans; [exact (hidden_bound Hg Hw)|].
    eapply private_at_least; [exact Hg|exact (proj1 (separates n))]. }
  assert (Hsplit : boundary (types (build z) root) <> Await).
  { intro Hw. specialize (Hlb _ _ Hr Hw). change (n <= cardinal (spec n) source z) in Hlb. lia. }
  split; [now apply waiting_is_safe|]. split.
  - pose proof (root_timing Hpos (proj1 (cheapest_valid (spec n) source see))) as Hno.
    change (boundary (types (build z) root) <> Atomic) in Hno.
    now destruct (boundary (types (build z) root)).
  - split; [apply Nat.le_antisymm; [assumption|eapply two_stages; eassumption]|exact Hlb].
Qed.
End Tradeoff.
