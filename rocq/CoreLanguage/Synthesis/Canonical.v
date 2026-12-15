From Stdlib Require Import List Bool PeanoNat.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Optimize.
Import ListNotations.
Set Implicit Arguments.

Definition sites A := nodup slot_dec (map owner (alphabet A)).
Definition basis A :=
  map Cell (fields A) ++ map (fun o => Head (At o)) (sites A) ++
    map (fun j => Head (Busy j)) (nodup Nat.eq_dec (map lane (sites A))).
Definition direct A p := Plan (derive A p) [].
Definition full A p := assemble (direct A p) (nodup feature_dec (basis A)).
Lemma full_local A p t : denotes A p t ->
  exists fs, local (full A p) p t = Some fs /\ synchronized p (interface A p) t fs.
Proof.
  induction t using rev_ind; intro Ht.
  - exists (start (interface A p) p); split; [reflexivity|apply start_valid].
  - pose proof Ht as H. apply denotes_snoc in H as [H _].
    destruct (IHt H) as (fs & Hfs & Hsync).
    destruct (commit_ok x (derived_valid A p) Hsync Ht) as (fs' & Hc & Hs).
    exists fs'; split; [|exact Hs].
    rewrite local_snoc,Hfs. cbn [advance]. unfold send.
    replace (route (full A p) x) with x by (destruct x as [a [] v]; reflexivity).
    exact Hc.
Qed.
Lemma full_cells A p q : In q (cells (full A p)) <-> In q (fields A).
Proof.
  unfold full. rewrite in_cells,nodup_In. unfold basis.
  rewrite !in_app_iff, !in_map_iff. split.
  - intros [[q' [E Hin]]|[[o [E _]]|[j [E _]]]]; congruence.
  - intro H; left. exists q; auto.
Qed.
Lemma full_ports A p o : In o (map owner (alphabet A)) -> In (At o) (ports (full A p)).
Proof.
  intro Hin. unfold full. rewrite in_ports,nodup_In. unfold basis.
  apply in_or_app; right. apply in_or_app; left. apply in_map_iff.
  exists o; split; [reflexivity|now apply nodup_In].
Qed.
Theorem full_feasible A p : feasible A p (full A p).
Proof.
  split.
  - intros t Ht. destruct (full_local Ht) as [fs [Hfs _]]. eauto.
  - intros t u Ht Hu Ho e. destruct (full_local Ht) as (fs & Hf & Hs).
    destruct (full_local Hu) as (gs & Hg & Hs').
    unfold observation in Ho. rewrite Hf,Hg in Ho. injection Ho as Ho.
    unfold key in Ho.
    apply split_bank in Ho as [Hm Hp]; [|unfold storage,snapshot; now rewrite !length_map].
    assert (Himage : forall t u, image A t = image A u <->
          storage (full A p) t = storage (full A p) u).
    { intros x y. unfold image,storage,snapshot. rewrite !map_ext_in_iff.
      now setoid_rewrite full_cells. }
    destruct (in_dec event_dec e (alphabet A)) as [He|He]; [|now rewrite !outside].
    assert (Hsub : submitted fs e = submitted gs e).
    { pose proof (ext_in_map Hp _ (full_ports A p (owner e) (in_map _ _ _ He))) as Hbit.
      assert (Hinj : forall x y, bit x = bit y -> x=y) by (intros [] []; cbn; congruence).
      unfold submitted. f_equal. now apply Hinj. }
    pose proof (probe_exact e (derived_valid A p) Hs Ht) as H1.
    pose proof (probe_exact e (derived_valid A p) Hs' Hu) as H2.
    change (@submitted (interface A p) fs e = @submitted (interface A p) gs e) in Hsub.
    unfold probe in H1,H2. rewrite Hsub,(proj2 (Himage t u) Hm),H2 in H1.
    unfold answer. destruct (admitted A p u e), (admitted A p t e);
       try discriminate; [|reflexivity].
    injection H1 as H. f_equal. apply Himage; symmetry; assumption.
Qed.
