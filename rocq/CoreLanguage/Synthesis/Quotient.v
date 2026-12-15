From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Programs.
Import ListNotations.
Set Implicit Arguments.

Definition word := list event.
Definition on_lane j e := Nat.eqb (lane (owner e)) j.
Definition history j t := filter (on_lane j) t.
Definition lanes A := nodup Nat.eq_dec (map (fun e => lane (owner e)) (alphabet A)).
Definition support A qs := fields A ++ flat_map deps qs.
Lemma closed_support A qs : closed (support A qs).
Proof. apply closed_join; [apply closed_fields|apply closed_flat,closed_deps]. Qed.
Definition stamp := (bank * list word)%type.
Definition code_of A qs t : stamp :=
  (snapshot (support A qs) t,map (fun j => history j t) (lanes A)).
Definition stamp_dec (x y : stamp) : {x=y}+{x<>y}.
Proof.
  decide equality; first [apply (list_eq_dec Nat.eq_dec)|
                          apply (list_eq_dec (list_eq_dec event_dec))].
Defined.
Definition equivalent A qs t u := code_of A qs t = code_of A qs u.
Lemma same_registers A qs t u : equivalent A qs t u ->
  snapshot (support A qs) t = snapshot (support A qs) u.
Proof. intros H. apply (f_equal fst H). Qed.
Lemma same_storage A qs t u : equivalent A qs t u -> snapshot qs t = snapshot qs u.
Proof.
  intro H. unfold snapshot. apply map_ext_in. intros q Hq.
  apply (ext_in_map (same_registers H)). apply in_or_app; right.
  apply in_flat_map. exists q; split; [assumption|destruct q; now left].
Qed.
Lemma same_image A qs t u : equivalent A qs t u -> image A t = image A u.
Proof.
  intro H. unfold image,snapshot. apply map_ext_in. intros q Hq.
  apply (ext_in_map (same_registers H)). apply in_or_app; now left.
Qed.
Lemma history_absent A t j :
  legal A t -> ~In j (lanes A) -> history j t = [].
Proof.
  intros [Hin _] Hout. destruct (history j t) as [|e es] eqn:E; [reflexivity|].
  exfalso. apply Hout. assert (H : In e (history j t)) by (rewrite E; now left).
  apply filter_In in H as [He H]. apply Nat.eqb_eq in H. unfold lanes.
  apply nodup_In,in_map_iff. exists e; auto.
Qed.
Lemma same_history A p qs t u : denotes A p t -> denotes A p u ->
  equivalent A qs t u -> forall j, history j t = history j u.
Proof.
  intros [Ht _] [Hu _] H j. destruct (in_dec Nat.eq_dec j (lanes A)) as [Hin|Hout].
  - pose proof (f_equal snd H) as E. cbn [code_of snd] in E. exact (ext_in_map E j Hin).
  - now rewrite (history_absent j Ht Hout),(history_absent j Hu Hout).
Qed.
Lemma member_history t e : In e (history (lane (owner e)) t) <-> In e t.
Proof. unfold history,on_lane. now rewrite filter_In,Nat.eqb_refl; tauto. Qed.
Lemma same_members A p qs t u : denotes A p t -> denotes A p u ->
  equivalent A qs t u -> forall e, In e t <-> In e u.
Proof.
  intros Ht Hu E e. rewrite <- (member_history t e), <- (member_history u e).
  now rewrite (same_history Ht Hu E).
Qed.
Lemma same_points A p qs t u : denotes A p t -> denotes A p u ->
  equivalent A qs t u -> forall x, In x (map point t) <-> In x (map point u).
Proof.
  intros Ht Hu E x. rewrite !in_map_iff. now setoid_rewrite (same_members Ht Hu E).
Qed.
Lemma history_snoc j t e :
  history j (t ++ [e]) = history j t ++ history j [e].
Proof. apply filter_app. Qed.
Lemma local_history j t : local_events j t = local_events j (history j t).
Proof.
  induction t as [|e es IH]; [reflexivity|].
  unfold history at 1. cbn [filter]. destruct (on_lane j e) eqn:E.
  - unfold local_events,history in *. cbn [filter]. now rewrite IH.
  - unfold local_events,history in *. cbn [filter].
    assert (H : starts_on j e = false) by (unfold starts_on; unfold on_lane in E; now rewrite E, andb_false_r).
    now rewrite H.
Qed.
Theorem equivalent_step A qs t u e : equivalent A qs t u ->
  equivalent A qs (t ++ [e]) (u ++ [e]).
Proof.
  intros H. unfold equivalent,code_of; f_equal.
  - pose proof (transfer_exact t e (closed_support A qs)) as E.
    rewrite (same_registers H), transfer_exact in E by apply closed_support.
    now injection E as <-.
  - apply map_ext_in; intros j Hj. rewrite !history_snoc; f_equal.
    pose proof (f_equal snd H) as E. cbn [code_of snd] in E. exact (ext_in_map E j Hj).
Qed.
Theorem same_permission A p qs t u : denotes A p t -> denotes A p u ->
  equivalent A qs t u -> forall e, admitted A p t e = admitted A p u e.
Proof.
  intros Ht Hu H e.
  assert (Hafter : forall j, after p t j = after p u j).
  { intros j. unfold after. rewrite (local_history j t), (local_history j u).
    now rewrite (same_history Ht Hu H). }
  assert (Htr := f_equal (transition (compile A) e) (same_image H)).
  rewrite !transition_exact in Htr. unfold admitted,permitted. rewrite Hafter.
  destruct (enabled _ _ _), (enabled _ _ _); congruence.
Qed.
Corollary same_suffixes A p qs t u : denotes A p t -> denotes A p u ->
  equivalent A qs t u -> forall w, denotes A p (t ++ w) <-> denotes A p (u ++ w).
Proof.
  intros Ht Hu H w. revert t u Ht Hu H; induction w as [|e es IH]; intros t u Ht Hu H.
  - rewrite !app_nil_r; tauto.
  - replace (t ++ e :: es) with ((t ++ [e]) ++ es) by (now rewrite <- app_assoc).
    replace (u ++ e :: es) with ((u ++ [e]) ++ es) by (now rewrite <- app_assoc).
    assert (He : denotes A p (t ++ [e]) <-> denotes A p (u ++ [e])).
    { rewrite <- (admitted_exact e Ht),<- (admitted_exact e Hu), (same_permission Ht Hu H); tauto. }
    split; intro Hw.
    + pose proof (denotes_prefix _ _ Hw) as Hte.
      apply (proj1 (IH _ _ Hte (proj1 He Hte) (equivalent_step e H))); assumption.
    + pose proof (denotes_prefix _ _ Hw) as Hue.
      apply (proj2 (IH _ _ (proj2 He Hue) Hue (equivalent_step e H))); assumption.
Qed.
