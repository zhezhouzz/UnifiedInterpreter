From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export ResourceSearch Structural.
Import ListNotations.
Set Implicit Arguments.

Module StaticFeedback.
Import Feedback.

Definition protected A (k : delay) :=
  forall t e o, legal A (t++[e]) -> overlap o t e -> k o = false.
Definition choice A := waiting (static_types A).
Theorem safe A : protected A (choice A).
Proof.
  intros t e o H [Ho Hs]. unfold choice,waiting.
  assert (Hin : In o (map owner (alphabet A))).
  { destruct Ho as [Hi _]. apply in_map_iff in Hi as [x [Ex Hx]].
    unfold point in Ex; injection Ex as <- _. apply in_map.
    apply legal_snoc in H as [[Hsub _] _]. now apply Hsub. }
  rewrite static_entry by assumption.
  cbn [structural boundary]. unfold independent_mode.
  destruct (has_end A o); [|reflexivity].
  destruct (forallb _ _) eqn:E; [|reflexivity].
  apply legal_snoc in H as [_ Ha].
  pose proof (proj1 (forallb_forall _ _) E e (proj1 Ha)) as Hbad.
  unfold excludes in Hbad; rewrite Hs in Hbad;cbn [negb orb] in Hbad.
  apply existsb_exists in Hbad as [f [Hreq Hf]].
  apply requirements_exact in Ha. unfold enabled in Ha. destruct (in_dec _ _ _);[|discriminate].
  exfalso. exact (impossible_sound f Ho Hf (proj1 (forallb_forall _ _) Ha _ Hreq)).
Qed.
Lemma allowed_wait A : AxiomAPI.permitted A (choice A).
Proof.
  intros o Hw. unfold choice,waiting in Hw.
  destruct (in_dec slot_dec o (sites A)) as [Hin|Hout].
  - apply filter_In. split;[assumption|].
    rewrite static_entry in Hw by (now apply nodup_In in Hin).
    cbn [structural boundary] in Hw. unfold independent_mode in Hw.
    destruct (has_end _ _); [reflexivity|discriminate].
  - unfold static_types in Hw. rewrite AxiomAPI.default_lookup in Hw; [discriminate|].
    unfold static_api. rewrite map_map. cbn [fst];now rewrite map_id.
Qed.
Lemma held_next k t j e :
  held k (t++[e]) j =
    if Nat.eqb (lane (owner e)) j then update k (held k t j) e else held k t j.
Proof. unfold held. rewrite fold_left_app. reflexivity. Qed.
Lemma opens t e o :
  outstanding o (t++[e]) ->
     (point e=(o,false) \/ outstanding o t) /\ point e<>(o,true).
Proof. unfold outstanding. rewrite map_app,!in_app_iff. cbn. intuition. Qed.
Lemma closed_before A t e : legal A (t++[e]) -> finish e = true -> outstanding (owner e) t.
Proof.
  rewrite legal_snoc. intros [_ [_ [Hf [Hp _]]]] He.
  unfold point in Hf;rewrite He in Hf. split;auto.
Qed.
Arguments closed_before {A t e} _ _.
Lemma at_most_one A k : protected A k -> forall t, legal A t ->
  forall j o, held k t j = Some o <-> lane o = j /\ k o = true /\ outstanding o t.
Proof.
  intro H. induction t using rev_ind; intros Ht j o.
  - split; [discriminate|intros [_ [_ [[] _]]]].
  - assert (Hu : legal A t) by (apply legal_snoc in Ht;tauto).
    rewrite held_next. destruct (Nat.eqb_spec (lane (owner x)) j) as [<-|Hne].
    + destruct x as [r [] v]; cbn [owner finish update].
      * destruct (k r) eqn:Er.
        -- split; [discriminate|]. intros [Ej [E Ho]].
           destruct (opens _ _ Ho) as [[Ex|Hpre] Hneq];[discriminate|].
           assert (Hr : outstanding r t) by (exact (closed_before Ht eq_refl)).
           assert (Eq : Some r = Some o)
             by (rewrite <- (proj2 (IHt Hu (lane r) r) (conj eq_refl (conj Er Hr)));
                 apply IHt;auto).
           injection Eq as ->. exfalso; apply Hneq;reflexivity.
        -- rewrite (IHt Hu). split.
           ++ intros [Ej [E Ho]]. split;[assumption|]. split;[assumption|].
              apply keep_open; [assumption|]. intro Ep. injection Ep as Eq. congruence.
           ++ intros [Ej [E Ho]]. destruct (opens _ _ Ho) as [[Ex|Hpre] _]; [discriminate|auto].
      * split.
        -- destruct (k r) eqn:Er;[intro He;injection He as <-|discriminate].
           split; [reflexivity|]. split;[assumption|]. exact (@new_open A t r v Ht).
        -- intros [Ej [E Ho]]. destruct (opens _ _ Ho) as [[Ex|Hpre] _].
           ++ injection Ex as ->. now rewrite E.
           ++ assert (Hs : starts_on (lane o) (issue r v) = true).
              { unfold starts_on;cbn [issue owner finish negb andb]. rewrite Ej; apply Nat.eqb_refl. }
              specialize (H _ _ _ Ht (conj Hpre Hs));congruence.
    + rewrite (IHt Hu). split.
      * intros [Ej [E Ho]]. split; [assumption|]. split;[assumption|].
        apply keep_open;[assumption|]. unfold point;intros Ep;injection Ep as Eq _; congruence.
      * intros [Ej [E Ho]]. destruct (opens _ _ Ho) as [[Ex|Hpre] _]; [|auto].
        injection Ex as Eq _;congruence.
Qed.
Lemma free_issue A k t e : protected A k -> legal A (t++[e]) -> finish e = false ->
  held k t (lane (owner e)) = None.
Proof.
  intros H Ht He. destruct (held _ _ _) as [o|] eqn:E;[|reflexivity].
  apply (at_most_one H (proj1 (proj1 (legal_snoc _ _ _) Ht))) in E as [Ej [Hw Ho]].
  assert (Hs : starts_on (lane o) e = true) by (unfold starts_on;now rewrite He,Ej,Nat.eqb_refl).
  specialize (H _ _ _ Ht (conj Ho Hs));congruence.
Qed.
Arguments free_issue {A k t e} _ _ _.
Theorem lock_safe A k : protected A k -> ready A k.
Proof.
  intros H t e Ht. unfold gate. destruct (finish e) eqn:He.
  - destruct (k _) eqn:Hw;[|reflexivity].
    pose proof (closed_before Ht He) as Ho.
    assert (E : held k t (lane (owner e)) = Some (owner e)).
    { apply (at_most_one H (proj1 (proj1 (legal_snoc _ _ _) Ht)));auto. }
    rewrite E. now apply same_spec.
  - now rewrite (free_issue H Ht He).
Qed.
Lemma equal_counts A k : protected A k -> forall t, legal A t -> forall j,
  length (received k t j) + bit (available (held k t j)) = length (local_events j t).
Proof.
  intro H. induction t using rev_ind; intros Ht j; [reflexivity|].
  specialize (IHt (proj1 (proj1 (legal_snoc _ _ _) Ht)) j).
  unfold local_events in *. rewrite held_next, LocalCode.received_snoc,filter_app.
  unfold informs,starts_on in *. cbn [filter]. destruct (Nat.eqb_spec (lane (owner x)) j) as [<-|Hne].
  - pose proof (lock_safe H _ _ Ht) as Eg. unfold feedback,gate,update in *.
    destruct (finish x), (k (owner x)), (held k t (lane (owner x))); try discriminate;
      cbn [Bool.eqb andb negb bit available] in *;
      rewrite ?length_app; cbn [length]; lia.
  - rewrite !andb_false_r. cbn [andb]. now rewrite app_nil_r.
Qed.
Lemma stable_while_waiting A k (pos : nat -> list nat -> option nat) : protected A k ->
  (forall t e, legal A (t++[e]) -> finish e = false ->
   pos (lane (owner e)) (received k t (lane (owner e))) = Some (site (owner e))) ->
  forall t, legal A t -> forall j o, held k t j = Some o ->
    pos j (received k t j) = Some (site o).
Proof.
  intros H Hpos. induction t using rev_ind; intros Ht j o He;[discriminate|].
  assert (Hu : legal A t) by (apply legal_snoc in Ht; tauto).
  rewrite held_next in He. rewrite LocalCode.received_snoc. unfold informs.
  destruct (Nat.eqb_spec (lane (owner x)) j) as [<-|Hne]; [|apply IHt;auto].
  unfold update in He. unfold feedback. destruct (finish x) eqn:Ef, (k (owner x)) eqn:E;
    try discriminate; cbn [andb Bool.eqb].
  - now apply IHt.
  - injection He as <-;auto.
Qed.
Theorem unconsumed A k p : protected A k ->
  (forall t e, legal A (t++[e]) -> finish e = false ->
   position (body p k t (lane (owner e))) = Some (site (owner e))) ->
  forall t, legal A t -> forall j o, held k t j = Some o ->
    position (body p k t j) = Some (site o).
Proof.
  exact (@stable_while_waiting A k (fun j xs => position (follow (p j) xs))).
Qed.
Theorem supported A k p : protected A k ->
  (forall t e, legal A (t++[e]) -> finish e = false ->
   position (body p k t (lane (owner e))) = Some (site (owner e))) ->
  supports A k p.
Proof.
  intros H Hp t e He. split;[exact (lock_safe H _ _ He)|].
  unfold requires. destruct (finish e) eqn:E;[|intro;apply Hp;assumption].
  cbn [negb orb]. intro Hw. eapply unconsumed; [exact H|exact Hp|apply legal_snoc in He; tauto|].
  apply (at_most_one H (proj1 (proj1 (legal_snoc _ _ _) He))).
  split; [reflexivity|]. split; [assumption|exact (closed_before He E)].
Qed.
End StaticFeedback.
