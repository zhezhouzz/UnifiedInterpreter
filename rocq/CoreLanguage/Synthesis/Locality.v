From Stdlib Require Import List Bool PeanoNat.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Layout.
Import ListNotations.
Set Implicit Arguments.

Definition solo l p j t :=
  fold_left (advance (fun f e => deliver f (route l e))) t
    (Some (start (types l) p j)).
Lemma solo_snoc l p j t e : solo l p j (t ++ [e]) =
  advance (fun f e => deliver f (route l e)) (solo l p j t) e.
Proof. unfold solo. now rewrite fold_left_app. Qed.
Lemma route_lane l e : lane (owner (route l e)) = lane (owner e).
Proof. destruct e as [o [] v]; reflexivity. Qed.
Lemma project_local l p t fs : local l p t = Some fs ->
  forall j, solo l p j (history j t) = Some (fs j).
Proof.
  revert fs; induction t using rev_ind; intros fs Hl j.
  - injection Hl as <-. reflexivity.
  - rewrite local_snoc in Hl. destruct (local l p t) as [gs|] eqn:Hg; [|discriminate].
    cbn [advance] in Hl. unfold send in Hl. apply delivered in Hl as [Hd Ho].
    rewrite route_lane in Hd,Ho. rewrite history_snoc. cbn [history filter].
    unfold on_lane. destruct (Nat.eqb_spec (lane (owner x)) j) as [<-|Hj].
    + rewrite solo_snoc,(IHt _ eq_refl). exact Hd.
    + rewrite app_nil_r,Ho by assumption. apply IHt; reflexivity.
Qed.
Lemma combine_local l p t : (forall j, exists f, solo l p j (history j t) = Some f) ->
  exists fs, local l p t = Some fs.
Proof.
  induction t using rev_ind; intros Hall; [eexists; reflexivity|].
  assert (Hpre : forall j, exists f, solo l p j (history j t) = Some f).
  { intros j. destruct (Hall j) as [f Hf]. rewrite history_snoc in Hf.
    cbn [history filter] in Hf. destruct (on_lane j x).
    - rewrite solo_snoc in Hf. destruct (solo _ _ _ _); [eauto|discriminate].
    - rewrite app_nil_r in Hf. eauto. }
  destruct (IHt Hpre) as [fs Hfs]. rewrite local_snoc,Hfs.
  destruct (Hall (lane (owner x))) as [f Hf].
  rewrite history_snoc in Hf. cbn [history filter] in Hf.
  unfold on_lane in Hf. rewrite Nat.eqb_refl, solo_snoc,(project_local _ _ _ Hfs) in Hf.
  cbn [advance] in Hf. cbn [advance]. unfold send,commit.
  rewrite route_lane, Hf. eexists. reflexivity.
Qed.
Theorem local_invariant A p qs t u l :
  denotes A p t -> denotes A p u -> equivalent A qs t u ->
  forall fs, local l p t = Some fs ->
    exists gs, local l p u = Some gs /\ forall j, fs j = gs j.
Proof.
  intros Ht Hu E fs Hf. pose proof (same_history Ht Hu E) as H.
  assert (Hall : forall j, exists f, solo l p j (history j u) = Some f).
  { intros j. rewrite <- H. exists (fs j). now apply project_local. }
  destruct (combine_local _ _ _ Hall) as [gs Hg]. exists gs; split; [assumption|].
  intros j. pose proof (project_local _ _ _ Hf j) as Ef.
  rewrite H,(project_local _ _ _ Hg) in Ef. now injection Ef.
Qed.
Theorem observation_invariant A p l t u :
  denotes A p t -> denotes A p u -> equivalent A (cells l) t u ->
  observation l p t = observation l p u.
Proof.
  intros Ht Hu E. unfold observation.
  destruct (local l p t) as [fs|] eqn:Hf.
  - destruct (local_invariant l Ht Hu E Hf) as (gs & Hg & Heq).
    rewrite Hg. cbn [option_map]. unfold key,storage. rewrite (same_storage E).
    f_equal; f_equal. apply map_ext. intros [j|o]; cbn [inspect]; now rewrite Heq.
  - destruct (local l p u) as [gs|] eqn:Hg; [|reflexivity].
    destruct (local_invariant l Hu Ht (eq_sym E) Hg) as (fs & H & _). congruence.
Qed.
Theorem answer_invariant A p l t u e :
  denotes A p t -> denotes A p u -> equivalent A (cells l) t u ->
  answer A p l t e = answer A p l u e.
Proof.
  intros Ht Hu E. unfold answer,storage.
  now rewrite (same_permission Ht Hu E),(same_storage (equivalent_step e E)).
Qed.
