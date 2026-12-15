From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export IndexProof.
Import ListNotations.
Set Implicit Arguments.

Module IndexCost.
Import Feedback Messages MessageLower IndexData IndexLaw IndexLower IndexMachine IndexProof.
Definition cost n b (d:bool) := if d then Nat.max (2*b) (S n) else 2.
Definition count n b (d:bool) := if d then n+4 else n+b+2.
Theorem memory_ok n b d : 0<n -> private_bound (law n b) (build n b d) (cost n b d).
Proof.
  intro Hn;apply numbered. intros t z Ht Hz. destruct (invariant d Hn Ht) as [u [E [Hm _]]].
  rewrite Hz in E. injection E as <-. rewrite Hm.
  pose proof (stage_ok d Hn (shape Hn Ht)) as Hs. unfold phase_at.
  destruct (phase n b d (main t)),d;cbn [valid_stage store cost] in *;lia.
Qed.
Theorem channel_ok n b d :
   length (formats (build n b d) read) = read_reply n b d /\
   length (formats (build n b d) mode) = mode_reply b d.
Proof.
  split.
  - change (length (nodup Nat.eq_dec (tokens (choose (seq 0 (read_reply n b d))))) = read_reply n b d).
    rewrite tokens_choose,nodup_fixed_point,length_seq;auto using seq_NoDup.
  - change (length (nodup Nat.eq_dec (tokens (choose (seq 0 (mode_reply b d))))) = mode_reply b d).
    rewrite tokens_choose,nodup_fixed_point,length_seq;auto using seq_NoDup.
Qed.
Definition locals n b d : list (thread (interface n b d)) :=
  let s := interface n b d in
  ready 0 (run_main n d) s :: ready 0 Halt s ::
  (map (fun v => ready 0 (finish_at v) s) (seq 0 n) ++
   map (fun j => ready 0 (read_at n d j) s) (seq 0 (mode_reply b d)) ++
   if d then [(Some read, translate s 0 (read_at n d 0))] else []).
Lemma locals_ok n b d t : 0<n -> prefix n b t -> In (branch_at n b d t) (locals n b d).
Proof.
  intros Hn H. unfold locals. destruct H; [now left| | | |now right;left].
  - right;right. apply in_or_app;right;apply in_or_app;left.
    apply in_map_iff;exists (send_index b d i);split;[reflexivity|].
    apply in_seq. destruct d;[cbn;lia|split;[lia|exact (proj2 (range b H))]].
  - right;right;apply in_or_app. destruct d.
    + right;apply in_or_app;right;now left.
    + left;apply in_map_iff;exists (answer n b i x);split;[reflexivity|].
      apply in_seq;split;[lia|now apply answer_bound].
  - right;right;apply in_or_app;left.
    apply in_map_iff;exists (answer n b i x);split;[reflexivity|].
    apply in_seq;split;[lia|now apply answer_bound].
Qed.
Theorem local_ok n b d : 0<n ->
  local_bound (law n b) (build n b d) 0 (count n b d) /\
  local_bound (law n b) (build n b d) 1 2.
Proof.
  intro Hn. split.
  - exists (locals n b d). split.
    + unfold locals. cbn [length]. rewrite !length_app,!length_map,!length_seq.
      destruct d;cbn [length count mode_reply];lia.
    + intros t z Ht Hz. destruct (invariant d Hn Ht) as [u [E [_ [H0 _]]]].
      rewrite Hz in E. injection E as <-. rewrite H0. apply locals_ok;[assumption|now apply shape].
  - exists [peer (interface n b d) true;peer (interface n b d) false]. split;[reflexivity|].
    intros t z Ht Hz; destruct (invariant d Hn Ht) as [u [E [_ [_ H1]]]].
    rewrite Hz in E;injection E as <-. rewrite H1. destruct (live t);[now left|now right;left].
Qed.
Theorem tight n b : 2<n -> 0<b ->
  (forall g r, correct (law n b) g -> private_bound (law n b) g 2 -> message_bound g read r ->
     waiting (api g) read = false /\ block n b <= r) /\
  (exists g, valid (law n b) g /\ private_bound (law n b) g 2 /\
     message_bound g read (block n b) /\ message_bound g mode b /\
     local_bound (law n b) g 0 (n+b+2) /\ local_bound (law n b) g 1 2).
Proof.
  intros Hn Hb. assert (Hpos : 0<n) by lia. split.
  - intros g r H Hm Hr. destruct (waiting (api g) read) eqn:Hd.
    + pose proof (late Hpos H Hb Hd Hm);lia.
    + split;[reflexivity|]. pose proof (compressed Hpos H Hb Hd Hm Hr) as Hp.
      unfold width in Hp;cbn [Nat.pow] in Hp. nia.
  - exists (build n b false). split;[now apply correct_device|].
    split;[exact (memory_ok b false Hpos)|].
    destruct (channel_ok n b false) as [E F]. unfold message_bound. rewrite E,F.
    split;[reflexivity|]. split;[reflexivity|exact (local_ok b false Hpos)].
Qed.
End IndexCost.
