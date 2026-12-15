From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Flags.
Import ListNotations.
Set Implicit Arguments.

(* 每次通知具有独立的标识 stamp。消费动作携带该标识，数据可以相同。
   Before 在发送时保存该发送的序号。 *)
Definition tagged p id := Both p (Carries id).
Definition fifo_rules put pop bound ids : list rule :=
  (put, Le (Plus (count_of put) (Lit 1)) (Plus (count_of pop) (Lit bound))) ::
  map (fun id =>
     (tagged pop id,
      And (occurs (tagged put id))
          (Eq (Get (Before (tagged put id) (Count put))) (count_of pop)))) ids.
Definition stream p t := map payload (filter (matches p) t).
Definition fifo put pop bound t :=
  forall u e v, t = u ++ e :: v ->
    (matches put e = true -> length (stream put u) < length (stream pop u) + bound) /\
    (matches pop e = true -> nth_error (stream put u) (length (stream pop u)) = Some (payload e)).
Lemma stream_length p t : length (stream p t) = meaning (Count p) t.
Proof. apply length_map. Qed.
Lemma stream_app p t u : stream p (t++u) = stream p t ++ stream p u.
Proof. unfold stream. now rewrite filter_app,map_app. Qed.
Lemma cut_history p t u :
  cut p t = Some u -> exists e v, t = u ++ e :: v /\ matches p e = true.
Proof.
  revert u. induction t using rev_ind; [discriminate|].
  intro u; rewrite cut_snoc. destruct (matches p x) eqn:H.
  - intro E; injection E as <-. exists x,[]; auto.
  - intro E. apply IHt in E as (e & v & -> & He). exists e,(v++[x]).
    now rewrite <- app_assoc.
Qed.
Lemma cut_absent p t : cut p t = None <-> filter (matches p) t = [].
Proof.
  induction t using rev_ind; [split; reflexivity|].
  rewrite cut_snoc,filter_app. cbn [filter].
  destruct (matches p x); [|now rewrite app_nil_r].
  split; [discriminate|intros H; apply app_eq_nil in H as [_ H]; discriminate].
Qed.
Lemma positive_count p t :
  1 <= meaning (Count p) t <-> exists u, cut p t = Some u.
Proof.
  destruct (cut p t) eqn:E.
  - split; [eauto|]. intro. cbn [meaning].
    destruct (filter _ _) eqn:Ef; [apply cut_absent in Ef; congruence|cbn; lia].
  - apply cut_absent in E. cbn [meaning]. rewrite E. cbn. split; [lia|intros [u H]; discriminate].
Qed.
Lemma tag_cut p t id : In id (stream p t) ->
  exists u, cut (tagged p id) t = Some u.
Proof.
  intro Hin. apply in_map_iff in Hin as [e [<- He]].
  destruct (cut _ _) eqn:E; [eauto|]. apply cut_absent in E.
  apply filter_In in He as [He Hm].
  assert (H : In e (filter (matches (tagged p (payload e))) t)).
  { apply filter_In; split; [assumption|]. unfold tagged; cbn [matches].
    now rewrite Nat.eqb_refl,Hm. }
  rewrite E in H; contradiction.
Qed.
Lemma tag_index p t id u : cut (tagged p id) t = Some u ->
  nth_error (stream p t) (meaning (Count p) u) = Some id.
Proof.
  intro H; apply cut_history in H as (e & v & -> & H).
  unfold tagged in H. cbn [matches] in H. rewrite andb_true_iff,Nat.eqb_eq in H.
  destruct H as [Hm <-]. rewrite stream_app, <- stream_length, nth_error_app2 by lia.
  rewrite Nat.sub_diag. unfold stream; cbn [filter]. now rewrite Hm.
Qed.
Theorem ordinal_lookup p t id n : NoDup (stream p t) ->
  (1 <= meaning (Count (tagged p id)) t /\
   meaning (Before (tagged p id) (Count p)) t = n <->
   nth_error (stream p t) n = Some id).
Proof.
  intro Hnd. rewrite positive_count. split.
  - intros [[u Hu] E]. subst n. cbn [meaning]. rewrite Hu. now apply tag_index.
  - intro H. destruct (tag_cut p t id (nth_error_In _ _ H)) as [u Hu].
    split; [now exists u|]. cbn [meaning]. rewrite Hu.
    change (meaning (Count p) u = n). apply (proj1 (NoDup_nth_error _) Hnd).
    + apply nth_error_Some. rewrite (tag_index _ _ _ Hu). discriminate.
    + now rewrite (tag_index _ _ _ Hu),H.
Qed.
Theorem fifo_exact put pop bound ids t :
  NoDup (stream put t) -> incl (stream pop t) ids ->
  (respects (fifo_rules put pop bound ids) t <-> fifo put pop bound t).
Proof.
  intros Hnd Hids. split.
  - intros H u e v E. specialize (H _ _ _ E). split.
    + intros He. specialize (H _ (or_introl eq_refl) He).
      cbn [snd holds count_of eval] in H. apply Nat.leb_le in H.
      rewrite !stream_length. lia.
    + intros He. assert (Hi : In (payload e) ids).
      { apply Hids. rewrite E,stream_app. apply in_or_app; right.
        unfold stream. cbn [filter]. rewrite He. now left. }
      specialize (H _ (or_intror (in_map _ _ _ Hi))).
      assert (Hm : matches (tagged pop (payload e)) e = true)
        by (unfold tagged; cbn [matches]; now rewrite He,Nat.eqb_refl).
      specialize (H Hm). cbn [snd holds count_of occurs eval] in H.
      rewrite andb_true_iff,Nat.leb_le,Nat.eqb_eq in H.
      rewrite stream_length. apply ordinal_lookup; [|assumption].
      rewrite E,stream_app in Hnd. now apply NoDup_app_remove_r in Hnd.
  - intros H u e v E r [<-|Hin].
    + intro He. specialize (H _ _ _ E). specialize (proj1 H He) as Hl.
      rewrite !stream_length in Hl. cbn [snd holds count_of eval]. apply Nat.leb_le; lia.
    + apply in_map_iff in Hin as [id [<- _]]. intro He. cbn [fst tagged matches] in He.
      rewrite andb_true_iff,Nat.eqb_eq in He. destruct He as [Hm <-].
      specialize (H _ _ _ E). specialize (proj2 H Hm) as Hl. rewrite stream_length in Hl.
      cbn [snd holds count_of occurs eval]. rewrite andb_true_iff,Nat.leb_le,Nat.eqb_eq.
      apply ordinal_lookup; [|assumption]. rewrite E,stream_app in Hnd.
      now apply NoDup_app_remove_r in Hnd.
Qed.
