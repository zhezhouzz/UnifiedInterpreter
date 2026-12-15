From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Guarded CoreProjection.
Import ListNotations.
Set Implicit Arguments.

Module RankedNetwork.
Definition local_nodes xs j := filter (fun x => Nat.eqb (lane (name x)) j) xs.
Definition marker x := issue (name x) 0.
Definition markers xs j := map marker (local_nodes xs j).
Definition index xs o := rank (issue o 0) (markers xs (lane o)).
Definition numbered xs o : rule :=
  (phase o false,Eq (count_of (opened (Lane (lane o)))) (Lit (index xs o))).
Definition law xs :=
  Theory (alphabet (protocol xs)) (laws (protocol xs) ++ map (fun x => numbered xs (name x)) xs).
Lemma marker_exists xs o : In o (map name xs) ->
  nth_error (markers xs (lane o)) (index xs o) = Some (issue o 0).
Proof.
  intro H. apply rank_ok. apply in_map_iff in H as [x [<- Hx]].
  apply in_map_iff. exists x. split; [reflexivity|apply filter_In; now rewrite Nat.eqb_refl].
Qed.
Lemma marker_lane xs j e : In e (markers xs j) ->
  lane (owner e) = j /\ e = issue (owner e) 0 /\ In (owner e) (map name xs).
Proof.
  intros H. apply in_map_iff in H as [x [<- Hx]]. apply filter_In in Hx as [Hx H].
  apply Nat.eqb_eq in H. split; [assumption|]. split; [reflexivity|exact (in_map name _ _ Hx)].
Qed.
Lemma unique xs j : NoDup (map name xs) -> NoDup (markers xs j).
Proof.
  induction xs as [|x xs IH];[constructor|]. intro H. apply NoDup_cons_iff in H as [Hout H].
  unfold markers,local_nodes in *. cbn [filter]. destruct (Nat.eqb _ _);[|auto].
  constructor;[|now apply IH]. intro Hin. exact (Hout (proj2 (proj2 (marker_lane xs j _ Hin)))).
Qed.
Lemma ordered ns t :
  position (fold_left (fun c e => resume c (payload e)) t (sequence_of ns)) =
  option_map (fun e => site (owner e)) (nth_error (map marker ns) (length t)).
Proof.
  revert ns. induction t as [|e t IH]; intros [|x ns]; try reflexivity.
  - specialize (IH []). destruct (length t);exact IH.
  - exact (IH ns).
Qed.
Lemma slot_from_alphabet xs e : In e (alphabet (law xs)) -> In (owner e) (map name xs).
Proof.
  intros H. apply in_flat_map in H as [x [Hx He]]. apply in_map_iff;exists x;split;[|assumption].
  unfold signature_of in He. destruct (job x);cbn [In] in He;
    destruct He as [<-|He];try reflexivity;intuition (subst;reflexivity).
Qed.
Lemma permit_index xs e t :
  NoDup (map name xs) -> In e (alphabet (law xs)) -> finish e = false ->
  (permitted (network xs) t e = true <->
   length (local_events (lane (owner e)) t) = index xs (owner e)).
Proof.
  intros Hnd Hin He. pose proof (marker_exists _ _ (slot_from_alphabet xs _ Hin)) as Hr.
  unfold permitted,at_site,after,network. rewrite He,ordered.
  cbn [orb]. fold (local_nodes xs (lane (owner e))). fold (markers xs (lane (owner e))).
  split;[|intro E; rewrite E,Hr;cbn [option_map owner issue];apply Nat.eqb_refl].
  destruct (nth_error (markers xs (lane (owner e))) (length (local_events (lane (owner e)) t)))
    as [a|] eqn:Ha;[|discriminate]. cbn [option_map].
  intro E; apply Nat.eqb_eq in E.
  destruct (marker_lane _ _ _ (nth_error_In _ _ Ha)) as [Hj [Eq _]].
  assert (Hsame : owner a = owner e) by (destruct (owner a),(owner e); cbn in *; congruence).
  rewrite Hsame in Eq. apply (proj1 (NoDup_nth_error _) (unique xs (lane (owner e)) Hnd)).
  - apply nth_error_Some; rewrite Ha; discriminate.
  - now rewrite Ha,Hr,Eq.
Qed.
Lemma count_local t j :
  meaning (Count (opened (Lane j))) t = length (local_events j t).
Proof.
  cbn [meaning]. unfold local_events. f_equal;apply filter_ext;intro e.
  cbn [opened matches starts_on]. unfold starts_on. apply andb_comm.
Qed.
Lemma rule_exact xs t e : In e (alphabet (law xs)) ->
  ((forall r, In r (map (fun x => numbered xs (name x)) xs) -> applies t e r) <->
    (finish e = false -> length (local_events (lane (owner e)) t) = index xs (owner e))).
Proof.
  intro Hin. split.
  - intros H He. pose proof (slot_from_alphabet _ _ Hin) as Hname.
    apply in_map_iff in Hname as [x [Ex Hx]].
    specialize (H _ (in_map (fun y => numbered xs (name y)) _ _ Hx)).
    unfold applies,numbered in H. cbn [fst snd] in H. rewrite Ex,matches_phase in H.
    specialize (H ltac:(unfold point;now rewrite He)).
    unfold count_of in H. cbn [holds eval] in H. now rewrite count_local,Nat.eqb_eq in H.
  - intros H r Hr. apply in_map_iff in Hr as [x [<- _]]. unfold applies,numbered;cbn [fst snd].
    rewrite matches_phase. intro E. injection E as <- He. unfold count_of. cbn [holds eval].
    rewrite count_local,Nat.eqb_eq. now apply H.
Qed.
Lemma allowance xs t e : NoDup (map name xs) ->
  (allowed (law xs) t e <-> allowed (protocol xs) t e /\ permitted (network xs) t e = true).
Proof.
  intro Hnd. destruct (in_dec event_dec e (alphabet (law xs))) as [Hin|Hout].
  - assert (Hr : (forall r, In r (map (fun x => numbered xs (name x)) xs) -> applies t e r)
           <-> permitted (network xs) t e = true).
    { rewrite rule_exact by assumption. destruct (finish e) eqn:He.
      - unfold permitted;rewrite He; intuition discriminate.
      - rewrite permit_index by auto. tauto. }
    unfold allowed;cbn [law alphabet laws]. split.
    + intros [Hi [Hf [Hp H]]]. split.
      * repeat split;auto. intros r Hr'. apply H,in_or_app;auto.
      * apply Hr;intros r Hr'. apply H,in_or_app;auto.
    + intros [[Hi [Hf [Hp H]]] Hperm]. repeat split; auto.
      intros r Hr'. apply in_app_or in Hr' as [H'|H']; [now apply H|now apply Hr].
  - split; [intros [Hi _]|intros [[Hi _] _]];contradiction.
Qed.
Theorem equivalent xs t : NoDup (map name xs) ->
  (legal (law xs) t <-> denotes (protocol xs) (network xs) t).
Proof.
  intro H. induction t using rev_ind.
  - split;auto using empty_legal,denotes_nil.
  - now rewrite legal_snoc,denotes_snoc,allowance,IHt.
Qed.
Lemma rank_unique xs a b : In a (map name xs) -> In b (map name xs) ->
  lane a = lane b -> index xs a = index xs b -> a = b.
Proof.
  intros Ha Hb Hj E. pose proof (marker_exists _ _ Ha) as H.
  rewrite Hj,E,marker_exists in H by assumption. now injection H.
Qed.
Lemma inferred_rank xs k e : In e (alphabet (law xs)) -> finish e = false ->
  In (LocalGuard.Number,index xs (owner e)) (LocalGuard.inferred (law xs) k e).
Proof.
  intros Hin He. pose proof (slot_from_alphabet xs _ Hin) as Hname.
  apply in_map_iff in Hname as [x [Ex Hx]].
  set (r := numbered xs (owner e)).
  apply in_flat_map. exists (snd r). split.
  - right. apply in_or_app;right. apply in_map. apply filter_In. split.
    + apply in_or_app;right;apply in_map_iff;exists x;unfold r;now rewrite Ex.
    + unfold r,numbered;cbn [fst]; apply matches_phase. unfold point;now rewrite He.
  - assert (Ec : LocalGuard.covers_events (law xs) (opened (Lane (lane (owner e))))
                   (starts_on (lane (owner e))) = true).
    { apply forallb_forall; intros a Ha; apply Bool.eqb_true_iff.
      unfold opened,starts_on;cbn [matches];apply andb_comm. }
    unfold r,numbered,count_of;cbn [snd LocalGuard.observation LocalGuard.identify].
    rewrite Ec. now left.
Qed.
Lemma guard_row xs k a :
  In a (LocalGuard.source (law xs) k) ->
  In (LocalGuard.location a) (map name xs) /\
  In (LocalGuard.Number,index xs (LocalGuard.location a)) (LocalGuard.conditions a).
Proof.
  intros H. apply in_map_iff in H as [e [<- He]]. apply filter_In in He as [Hin Ef].
  apply negb_true_iff in Ef. split;[exact (slot_from_alphabet _ _ Hin)|now apply inferred_rank].
Qed.
Theorem certified xs k : LocalGuard.certify (LocalGuard.source (law xs) k) = true.
Proof.
  apply forallb_forall. intros a Ha;apply forallb_forall;intros b Hb.
  destruct (guard_row xs k _ Ha) as [Ha' Hra],(guard_row xs k _ Hb) as [Hb' Hrb].
  unfold LocalGuard.compatible. rewrite !orb_true_iff,negb_true_iff,Nat.eqb_neq,same_spec.
  destruct (Nat.eq_dec (lane (LocalGuard.location a)) (lane (LocalGuard.location b))) as [Ej|E];[|auto].
  destruct (slot_dec (LocalGuard.location a) (LocalGuard.location b)) as [E|En];[auto|].
  right; apply existsb_exists;eexists;split;[exact Hra|].
  apply existsb_exists;eexists;split;[exact Hrb|].
  unfold LocalGuard.distinct;cbn [fst snd]. apply negb_true_iff,Nat.eqb_neq.
  intro E;apply En. exact (rank_unique _ _ _ Ha' Hb' Ej E).
Qed.
Definition machine xs := Guarded.generate (law xs) (StaticFeedback.choice (law xs)).
Theorem total xs : Guarded.compile (law xs) = Some (machine xs).
Proof. unfold Guarded.compile;now rewrite certified. Qed.
Theorem replay xs t : NoDup (map name xs) ->
  (AxiomRun.launch (machine xs) script (S (length t)) t = (Stopped,t) <-> network_language xs t).
Proof.
  intro H. rewrite (proj2 (Guarded.exact _ (total xs)) t),equivalent,network_exact by assumption.
  reflexivity.
Qed.
Lemma permission xs t : NoDup (map name xs) -> legal (law xs) t -> forall e,
  Raw.permit (law xs) t e = admitted (protocol xs) (network xs) t e.
Proof.
  intros H Ht e. pose proof (proj1 (equivalent xs t H) Ht) as Hd.
  assert (E : Raw.permit (law xs) t e = true <-> admitted (protocol xs) (network xs) t e = true)
    by (now rewrite (Raw.permit_exact e Ht),(admitted_exact e Hd),equivalent).
  now destruct (Raw.permit _ _ _),(admitted _ _ _ _); intuition discriminate.
Qed.
Theorem same_policy {X} xs (pi : policy X) n s : NoDup (map name xs) ->
  AxiomRun.launch (machine xs) pi n s = streaming (protocol xs) (network xs) pi n s.
Proof.
  intro H. rewrite (proj1 (Guarded.exact _ (total xs)) X pi n s),streaming_exact.
  generalize (empty_legal (law xs)). generalize (@nil event). revert s.
  induction n;intros s t Ht;[reflexivity|].
  assert (Em : Raw.menu (law xs) t = menu (protocol xs) (network xs) t).
  { unfold Raw.menu,menu. apply filter_ext. exact (permission H Ht). }
  cbn [Raw.reference reference]. rewrite Em. destruct (pi s _) as [| |e u];try reflexivity.
  rewrite <- (permission H Ht e). destruct (Raw.permit _ _ _) eqn:E;[|reflexivity].
  f_equal; apply IHn. now apply (Raw.permit_exact e Ht).
Qed.
Corollary projected n xs : Projection.checked_graph n = Some xs ->
  forall t, AxiomRun.launch (machine (map snd xs)) script (S (length t)) t = (Stopped,t)
          <-> network_language (map snd xs) t.
Proof. intros H t. apply replay. exact (proj2 (Projection.checked_unique n H)). Qed.
End RankedNetwork.
