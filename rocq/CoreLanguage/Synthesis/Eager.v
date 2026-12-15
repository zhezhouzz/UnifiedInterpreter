From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Information.
Import ListNotations.
Set Implicit Arguments.

(* 为所有有完成字母的位置保留提前恢复的选择。该方案始终属于联合搜索空间。 *)
Definition eager_descriptor A p o :=
  Desc (choose (values A p o)) (if has_end A o then Split else Atomic).
Fixpoint eager_with A p os : plan :=
  match os with
  | [] => Plan [] []
  | o::rest => let vs := values A p o in
               extend_plan o vs vs (boundary (eager_descriptor A p o)) (eager_with A p rest)
  end.
Definition eager A p := eager_with A p (sites A).
Theorem eager_in A p : In (eager A p) (plans A p).
Proof.
  right. apply designs_exact. unfold eager. generalize (sites A) as os.
  intro os. induction os as [|o os IH]; [constructor|].
  apply PCons; [reflexivity|apply incl_refl| |assumption].
  unfold eager_descriptor. destruct (has_end A o); auto.
Qed.
Lemma values_unique A p o : NoDup (values A p o).
Proof. apply NoDup_nodup. Qed.
Lemma eager_table A p os :
  api (eager_with A p os) = map (fun o => (o,eager_descriptor A p o)) os.
Proof.
  induction os; [reflexivity|].
  cbn [eager_with extend_plan api map]. rewrite nodup_fixed_point by apply values_unique.
  now rewrite IHos.
Qed.
Lemma route_identity o vs zs e : recode zs e = payload e ->
  recode (routes o vs vs ++ zs) e = payload e.
Proof.
  intro H. induction vs as [|v vs IH]; [assumption|].
  cbn [routes map List.combine app recode]. destruct (event_dec (issue o v) e) as [<-|]; auto.
Qed.
Theorem eager_transparent A p xs e : route (assemble (eager A p) xs) e = e.
Proof.
  destruct e as [o [] v]; [reflexivity|].
  unfold route,eager. cbn [finish owner assemble renaming]. generalize (sites A) as os.
  intro os. assert (H : forall e, recode (routing (eager_with A p os)) e = payload e).
  { intros e. induction os; [reflexivity|]. apply route_identity; assumption. }
  now rewrite H.
Qed.
Theorem eager_open A p xs o : boundary (types (assemble (eager A p) xs) o) <> Await.
Proof.
  unfold types,eager. cbn [methods assemble]. rewrite eager_table. generalize (sites A) as os.
  intros os; induction os as [|x os IH]; [discriminate|].
  cbn [map lookup]. destruct (slot_dec x o); [|assumption].
  cbn [eager_descriptor boundary]. destruct (has_end A x); discriminate.
Qed.
Lemma eager_valid A p xs : valid A p (types (assemble (eager A p) xs)).
Proof.
  split; [|intros o t e H Ho; apply eager_open].
  intros o v H. unfold types,eager. cbn [assemble methods]. rewrite eager_table,lookup_map.
  - apply choose_covers. now apply values_exact.
  - apply nodup_In. destruct H as [t H]. eapply owner_in with (f:=false); [exact H|].
    rewrite map_app. apply in_or_app; right; now left.
Qed.
Lemma eager_local A p xs t :
  denotes A p t -> exists fs, local (assemble (eager A p) xs) p t = Some fs /\
    synchronized p (types (assemble (eager A p) xs)) t fs.
Proof.
  induction t using rev_ind; intro Ht.
  - eexists; split; [reflexivity|apply start_valid].
  - pose proof Ht as H. apply denotes_snoc in H as [H _].
    destruct (IHt H) as (fs & Hfs & Hsync).
    destruct (commit_ok x (eager_valid A p xs) Hsync Ht) as (fs' & Hc & Hs).
    exists fs'; split; [|exact Hs]. rewrite local_snoc,Hfs. cbn [advance].
    unfold send. now rewrite eager_transparent.
Qed.
Lemma eager_feature A p t o : denotes A p t ->
  read_feature p (eager A p) t (Head (At o)) =
    bit (active (position (after p t (lane o))) (site o)).
Proof.
  intro H. destruct (eager_local [] H) as (fs & Hfs & Hs). unfold read_feature,base.
  rewrite Hfs. cbn [inspect]. destruct (Hs (lane o)) as [|a k H1 H2].
  - now rewrite translate_head.
  - exfalso; exact (eager_open A p [] a H2).
Qed.
Lemma eager_observes A p : matches_control A p precise_cursor (eager A p).
Proof.
  intros t _ j _. unfold base.
  rewrite (map_ext _ (fun x => x) (eager_transparent A p [])),map_id. reflexivity.
Qed.
Lemma cursor_sees_all A p a : matches_control A p precise_cursor a ->
  forall see, matches_control A p see a.
Proof.
  intros H see t Ht j Hj. specialize (H _ Ht j Hj).
  destruct (position _), (position _); cbn [precise_cursor] in H; congruence.
Qed.
