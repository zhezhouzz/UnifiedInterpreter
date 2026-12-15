From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export IndexMachine.
Import ListNotations.
Set Implicit Arguments.

Module IndexProof.
Import Feedback Messages IndexData IndexLaw IndexMachine.

Lemma call_ok (s:signature) j i k x y :
  waiting s (Slot j i) = false -> covers (form (s (Slot j i))) y ->
  advance (ready j (Invoke i k) s) (packet (issue (Slot j i) x) y) =
    Some (ready j (k y) s).
Proof.
  intros Hd Hv. unfold advance,ready,gate,agrees,feedback,requires,update.
  cbn [issue packet owner finish lane site payload negb andb orb]. rewrite Hd,translate_head.
  cbn [position active Bool.eqb]. rewrite Nat.eqb_refl.
  pose proof (@can_respond s (Invoke i k) j (issue (Slot j i) y) eq_refl eq_refl Hv) as E.
  cbn [issue payload] in E. rewrite E.
  reflexivity.
Qed.
Lemma covers_num x n : x<n -> covers (choose (seq 0 n)) x.
Proof. intros H. apply choose_covers,in_seq;lia. Qed.
Lemma branch_step n b d t e : 0<n -> step n b t e ->
  let a := tell n b d (phase n b d t) e in
  fst a = store n d (phase n b d (t++[e])) /\
  advance (branch_at n b d t) (packet e (snd a)) = Some (branch_at n b d (t++[e])).
Proof.
  intros Hn H. destruct H;cbv zeta;split;try reflexivity.
  - change (advance (ready 0 (Invoke 0 (read_at n d)) (interface n b d))
        (packet (issue (Slot 0 0) i) (send_index b d i)) =
        Some (ready 0 (read_at n d (send_index b d i)) (interface n b d))).
    apply call_ok;[reflexivity|]. apply covers_num. destruct d;[cbn;lia|exact (proj2 (range b H))].
  - now destruct d.
  - destruct d;[reflexivity|].
    apply (@call_ok (interface n b false) 0 1
      (fun m => finish_at (digit n (offset b i) m)) x (half n b (group b i) x));[reflexivity|].
    apply covers_num. exact (half_bound b (group b i) Hn H0).
  - destruct d;[|reflexivity].
    set (s := interface n b true). set (v := answer n b i x).
    set (c := read_at n true 0).
    pose proof (@can_respond s c 0 (done read v) eq_refl eq_refl
      (covers_num (answer_bound b i x Hn))) as E.
    change (option_map (pair (@None slot)) (resume_request (translate s 0 c) v) =
        Some (ready 0 (finish_at v) s)).
    cbn [done payload] in E. now rewrite E.
  - apply (@call_ok (interface n b d) 0 (S (S (answer n b i x))) (fun _=>Halt) 0 0);reflexivity.
Qed.
Lemma peer_step n b d :
   advance (peer (interface n b d) true) (packet tick 0) = Some (peer (interface n b d) false).
Proof. reflexivity. Qed.
Lemma tick_step n b d t z : matches_state n b d t z -> live t = true ->
  exists w, send z tick (fst z,0) = Some w /\ matches_state n b d (t++[tick]) w.
Proof.
  intros [Em [Ec Ep]] El. rewrite El in Ep. unfold send,commit.
  change (exists w,
    option_map (pair (fst z)) (option_map (replace (snd z) 1)
      (advance (snd z 1) (packet tick 0))) = Some w /\ matches_state n b d (t++[tick]) w).
  rewrite Ep. change (advance (peer (interface n b d) true) (packet tick 0))
    with (Some (peer (interface n b d) false)).
  eexists;split;[reflexivity|]. unfold matches_state,phase_at.
  rewrite after_main,live_tick. split;[exact Em|]. split;[exact Ec|reflexivity].
Qed.
Lemma main_step n b d t z e : 0<n -> matches_state n b d t z -> step n b (main t) e ->
  exists w, send z e (tell n b d (phase_at n b d t) e) = Some w /\
     matches_state n b d (t++[e]) w.
Proof.
  intros Hn [Em [Ec Ep]] Hs. destruct (branch_step d Hn Hs) as [Ha Eb].
  pose proof (main_event Hs) as Hl. cbn [matches] in Hl;apply Nat.eqb_eq in Hl.
  unfold send,commit. cbv zeta. change (lane (owner (packet e (snd (tell n b d (phase_at n b d t) e)))))
    with (lane (owner e)). rewrite Hl,Ec.
  change (advance (branch_at n b d (main t)) (packet e (snd (tell n b d (phase_at n b d t) e))))
    with (advance (branch_at n b d (main t)) (packet e (snd (tell n b d (phase n b d (main t)) e)))).
  rewrite Eb. eexists;split;[reflexivity|]. unfold matches_state,phase_at.
  rewrite after_main,(live_main t e (main_event Hs)),(main_event Hs). split;[exact Ha|].
  split;[reflexivity|exact Ep].
Qed.
Lemma action n b d t z e :
  0<n -> legal (law n b) t -> matches_state n b d t z ->
  (match probe z e with
  | None => ~ legal (law n b) (t++[e])
  | Some a => legal (law n b) (t++[e]) /\ exists w, send z e a = Some w /\
       matches_state n b d (t++[e]) w
  end).
Proof.
  intros Hn Ht Hz. destruct (see_state Hn Ht Hz) as [Ep Es].
  change (match (if in_dec event_dec e (alphabet (law n b))
                 then decide n b d (fst z) (observation z) e else None) with
  | None => ~ legal (law n b) (t++[e])
  | Some a => legal (law n b) (t++[e]) /\ exists w, send z e a = Some w /\
       matches_state n b d (t++[e]) w
  end).
  destruct (in_dec _ _ _) as [Hin|Hout].
  2:{ intro H;apply legal_snoc in H as [_ [He _]];contradiction. }
  unfold decide,flag. destruct (event_dec e tick) as [->|Hne].
  - rewrite Ep. destruct (live t) eqn:E.
    + split;[rewrite (snoc _ Hn Ht);auto|now apply tick_step].
    + intro H. rewrite (snoc _ Hn Ht) in H. destruct H as [[_ Hv]|Hs];[congruence|].
      pose proof (main_event Hs);discriminate.
  - rewrite Es. unfold phase_at. destruct (permitted _ _) eqn:Eq.
    + apply (proj1 (permitted_spec d (shape Hn Ht) Hin)) in Eq.
      split;[rewrite (snoc _ Hn Ht);auto|now apply main_step].
    + intro H. rewrite (snoc _ Hn Ht) in H. destruct H as [[He _]|Hs];[congruence|].
      rewrite (proj2 (permitted_spec d (shape Hn Ht) Hin) Hs) in Eq;discriminate.
Qed.
Lemma invariant n b d t : 0<n -> legal (law n b) t ->
  exists z, at_word (build n b d) t = Some z /\ matches_state n b d t z.
Proof.
  intro Hn. induction t using rev_ind; intro Ht.
  - exists (begin_at (build n b d));split;[reflexivity|repeat split;reflexivity].
  - pose proof (proj1 (proj1 (legal_snoc _ _ _) Ht)) as Hu.
    destruct (IHt Hu) as [z [Hz Hs]]. pose proof (action x Hn Hu Hs) as E.
    rewrite Messages.snoc,Hz. unfold follow,move. destruct (probe z x);[tauto|contradiction].
Qed.
Theorem correct_device n b d : 0<n -> valid (law n b) (build n b d).
Proof.
  intro Hn. split;[|now apply typed]. apply sufficient;[reflexivity|].
  intros t Ht z Hz e. destruct (invariant d Hn Ht) as [w [E Hw]].
  rewrite Hz in E. injection E as <-. pose proof (action e Hn Ht Hw) as H.
  destruct (probe z e);[destruct H as [Hl [y [Hy _]]];eauto|assumption].
Qed.
End IndexProof.
