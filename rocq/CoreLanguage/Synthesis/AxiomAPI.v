From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Diagnostics Canonical.
Import ListNotations.
Set Implicit Arguments.

Module AxiomAPI.
Import Feedback.
(* 没有独立完成事件的位置只能立即回复。其余位置在发起与完成之间选择。 *)
Definition mask := list slot.
Definition member (ds : mask) : delay := fun o => if in_dec slot_dec o ds then true else false.
Definition paired A := filter (has_end A) (sites A).
Definition permitted A (k : delay) :=
  forall o, k o = true -> In o (paired A).
Fixpoint subsets (xs : mask) :=
  match xs with
  | [] => [[]]
  | o::us => let ys := subsets us in ys ++ map (cons o) ys
  end.
Lemma subsets_sound xs ds : In ds (subsets xs) -> incl ds xs.
Proof.
  induction xs as [|o xs IH] in ds |- *; cbn [subsets]; [intros [<-|[]]; apply incl_refl|].
  intros H x Hx. apply in_app_or in H as [H|H].
  - right; apply (IH _ H x Hx).
  - apply in_map_iff in H as [us [<- Hu]]. destruct Hx as [<-|Hx]; [now left|].
    right; apply (IH _ Hu x Hx).
Qed.
Lemma filter_subsets k xs : In (filter k xs) (subsets xs).
Proof.
  induction xs as [|x xs IH]; [now left|]. cbn [subsets filter].
  apply in_or_app. destruct (k x); [right; now apply in_map|auto].
Qed.
Lemma member_iff xs o : member xs o = true <-> In o xs.
Proof. unfold member. destruct (in_dec _ _ _); intuition discriminate. Qed.
Lemma covers_masks A k : permitted A k ->
  exists ds, In ds (subsets (paired A)) /\ forall o, member ds o = k o.
Proof.
  intro H. exists (filter k (paired A)); split; [apply filter_subsets|].
  intro o. assert (E : member (filter k (paired A)) o = true <-> k o = true).
  { rewrite member_iff,filter_In. intuition. }
  destruct (member _ o),(k o); intuition discriminate.
Qed.
Definition matches_phase k o e := same (owner e) o && feedback k e.
Definition replies_from (es : list Raw.edge) k o := nodup Nat.eq_dec
   (map (fun x => payload (snd x))
       (filter (fun x => matches_phase k o (snd x)) es)).
Definition replies A k o := replies_from (Raw.edges A) k o.
Theorem replies_exact A k o v :
  In v (replies A k o) <->
    exists t e, legal A (t++[e]) /\ owner e = o /\ feedback k e = true /\ payload e = v.
Proof.
  unfold replies,replies_from. rewrite nodup_In,in_map_iff. split.
  - intros [[t e] [E H]]. apply filter_In in H as [Ht He]. apply Raw.edges_exact in Ht.
    unfold matches_phase in He. rewrite andb_true_iff,same_spec in He. exists t,e; intuition.
  - intros (t & e & Ht & Ho & He & Hv). exists (t,e). split; [exact Hv|apply filter_In].
    split; [now apply Raw.edges_exact|]. unfold matches_phase; cbn [snd].
    now rewrite andb_true_iff,same_spec.
Qed.
Definition descriptor_for A k o :=
  Desc (choose (replies A k o))
    (if k o then Await else if has_end A o then Split else Atomic).
Definition descriptors A k :=
  let es := Raw.edges A in
  map (fun o => (o, Desc (choose (replies_from es k o))
               (if k o then Await else if has_end A o then Split else Atomic))) (sites A).
Definition abi A k := lookup (descriptors A k).
Lemma descriptor_exact A k o : In o (sites A) -> abi A k o = descriptor_for A k o.
Proof. change (In o (sites A) ->
   lookup (map (fun x => (x,descriptor_for A k x)) (sites A)) o = descriptor_for A k o).
  apply lookup_map. Qed.
Lemma default_lookup xs o : ~In o (map fst xs) -> lookup xs o = Desc Silent Atomic.
Proof.
  induction xs as [|[x d] xs IH]; [reflexivity|].
  cbn [map fst lookup]. intros H. destruct (slot_dec _ _) as [->|].
  - exfalso; apply H; now left.
  - apply IH. intro Hin. apply H; now right.
Qed.
Lemma wait_for A k : permitted A k -> forall o, waiting (abi A k) o = k o.
Proof.
  intros H o. unfold waiting. destruct (in_dec slot_dec o (sites A)) as [Hin|Hout].
  - rewrite descriptor_exact by assumption.
    unfold descriptor_for; cbn [boundary]. now destruct (k o), (has_end A o).
  - assert (E : k o = false) by
      (apply not_true_iff_false; intro E; apply H in E; apply filter_In in E; tauto).
    unfold abi. rewrite default_lookup; [now rewrite E|].
    unfold descriptors. rewrite map_map. cbn [fst]. now rewrite map_id.
Qed.
Lemma event_site A t e : legal A (t++[e]) -> In (owner e) (sites A).
Proof. intro H. apply legal_snoc in H as [_ [Hin _]]. apply nodup_In; now apply in_map. Qed.
Theorem format_exact A k o : In o (sites A) ->
  tokens (form (abi A k o)) = replies A k o.
Proof. intro H; rewrite descriptor_exact by assumption. apply tokens_choose. Qed.
Theorem sufficient A k : permitted A k -> enough A (abi A k).
Proof.
  intros H t e Ht He. unfold feedback in He. rewrite (wait_for H) in He.
  rewrite descriptor_exact by (now apply (event_site t)).
  apply choose_covers,replies_exact; exists t,e; auto.
Qed.
Theorem values_necessary A d p : covers_language A d p ->
  forall o v, In v (replies A (waiting d) o) -> In v (tokens (form (d o))).
Proof.
  intros H o v Hv. apply covers_iff in H as [_ Hc].
  apply replies_exact in Hv as (t & e & Ht & <- & He & <-).
  specialize (Hc _ _ Ht He). destruct (form (d (owner e))); cbn [tokens covers In] in *; intuition.
Qed.

(* 使用逐位置等价，避免函数外延公理。 *)
Lemma equivalent_gate k h : (forall o, k o = h o) ->
  forall t e, gate k (held k t (lane (owner e))) e = gate h (held h t (lane (owner e))) e.
Proof.
  intros H t e. unfold held.
  assert (E : forall j v, fold_left (step_lock k j) t v = fold_left (step_lock h j) t v).
  { induction t as [|x t IH]; intros j v; [reflexivity|]. cbn [fold_left].
    rewrite (IH j). f_equal. unfold step_lock,update. now rewrite H. }
  rewrite E. unfold gate. now rewrite H.
Qed.
Lemma equivalent_received k h : (forall o, k o = h o) ->
  forall t j, received k t j = received h t j.
Proof.
  intros H t j. unfold received. f_equal. apply filter_ext. intro e.
  unfold informs,feedback. now rewrite H.
Qed.
Lemma same_support A k h p : (forall o, k o = h o) ->
  supports A k p -> supports A h p.
Proof.
  intros H S t e Ht. destruct (S _ _ Ht) as [Hg Hc]. split.
  - now rewrite <- (@equivalent_gate k h H).
  - unfold requires,body in *. now rewrite <- (@equivalent_received k h H),<- H.
Qed.
Definition build A k := LocalCode.generate A k.
Theorem implementable A k : permitted A k ->
  (Diagnostics.diagnose A k = None <-> covers_language A (abi A k) (build A k)).
Proof.
  intro H. rewrite Diagnostics.diagnosis_exact,covers_iff. split.
  - intros [Hr Hc]. split; [|now apply sufficient].
    eapply same_support; [intro o; symmetry; apply (wait_for H)|]. now apply LocalCode.suffices.
  - intros [Hs _]. apply (@same_support A _ _ _ (wait_for H)) in Hs. exact (control_necessary Hs).
Qed.
End AxiomAPI.
