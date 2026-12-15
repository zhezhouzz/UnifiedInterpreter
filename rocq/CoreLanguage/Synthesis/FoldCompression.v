From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export IndexProof.
Import ListNotations.
Set Implicit Arguments.

Module FoldCompression.
Import Echo FoldLaw Feedback Messages MessageLower.

(* 发起载荷的两个别名只需传递一次完成值。外部事件保留原始载荷。 *)
Definition api_for n : signature := fun o=>
  if slot_dec o root then Desc (choose (seq 0 n)) Split else Desc (Constant 0) Atomic.
Definition after_value v := Invoke (S v) (fun _=>Halt).
Definition body0 := Invoke 0 after_value.
Definition program : Programs.program := fun j=>match j with 0=>body0 | _=>Halt end.
Definition bit_of s :=
  match s with Start | Waiting _ => 0 | _ => 1 end.
Definition decode m h :=
  match h with
  | None => if m=?0 then Start else End
  | Some v => if m=?0 then Waiting v else Using v
  end.
Definition decide n s e :=
  match s with
  | Start => if same (owner e) root && negb (finish e)
             then Some (0,group n (payload e)) else None
  | Waiting v => if event_dec e (finish_call v) then Some (1,0) else None
  | Using v => if event_dec e (ack v) then Some (1,0) else None
  | End => None
  end.
Definition machine n :=
  Device (alphabet (law n)) (api_for n) program (FoldUpper.columns n) 0
   (fun m bits e => if in_dec event_dec e (alphabet (law n))
     then decide n (decode m (IndexMachine.first bits)) e else None).
Definition code_at s :=
  match s with Start=>body0 | End=>Halt | Waiting v | Using v=>after_value v end.
Definition aligned n t (z:state (machine n)) :=
  let s:=phase_of n t in
  fst z=bit_of s /\ snd z 0=IndexMachine.ready 0 (code_at s) (api_for n).
Arguments aligned n t z : clear implicits.
Lemma visible n t z : legal (law n) t -> aligned n t z ->
  decode (fst z) (IndexMachine.first (observation z))=phase_of n t.
Proof.
  intros Ht [Em Ef].
  change (decode (fst z) (IndexMachine.first (AxiomRun.observe (FoldUpper.columns n) (snd z)))=phase_of n t).
  unfold AxiomRun.observe,FoldUpper.columns. rewrite map_map. cbn [AxiomRun.measure child lane site].
  rewrite Ef,Em. unfold IndexMachine.ready,AxiomRun.header. cbn [fst snd]. rewrite translate_head.
  pose proof (stage_bound Ht) as B.
  assert (Z:IndexMachine.first (map (fun _=>0) (seq 0 n))=None).
  { exact (IndexMachine.first_none n 0). }
  destruct (phase_of n t);cbn [code_at body0 after_value position active bit_of Nat.eqb bit] in *.
  - now rewrite Z.
  - change (decode 0 (IndexMachine.first (map (fun j=>bit (active (Some v) j)) (seq 0 n)))=Waiting v).
    rewrite IndexMachine.first_some by (cbn [bounded_stage] in B;lia). now rewrite Nat.sub_0_r.
  - change (decode 1 (IndexMachine.first (map (fun j=>bit (active (Some v) j)) (seq 0 n)))=Using v).
    rewrite IndexMachine.first_some by (cbn [bounded_stage] in B;lia). now rewrite Nat.sub_0_r.
  - now rewrite Z.
Qed.
Definition result n t e :=
  (bit_of (phase_of n (t++[e])),match phase_of n t with Start=>group n (payload e) | _=>0 end).
Lemma positive n t e : extension n t e ->
  decide n (phase_of n t) e=Some (result n t e) /\
  advance (IndexMachine.ready 0 (code_at (phase_of n t)) (api_for n))
    (packet e (snd (result n t e))) =
    Some (IndexMachine.ready 0 (code_at (phase_of n (t++[e]))) (api_for n)).
Proof.
  intro E. destruct E.
  - split;[reflexivity|]. apply (@IndexProof.call_ok (api_for n) 0 0 after_value x (group n x)).
    + reflexivity.
    + apply IndexProof.covers_num,range_group;assumption.
  - split;[|reflexivity].
    change ((if event_dec (finish_call (group n x)) (finish_call (group n x))
             then Some (1,0) else None)=Some (1,0)). destruct (event_dec _ _);congruence.
  - split.
    + change ((if event_dec (ack (group n x)) (ack (group n x))
             then Some (1,0) else None)=Some (1,0)). destruct (event_dec _ _);congruence.
    + apply (@IndexProof.call_ok (api_for n) 0 (S (group n x)) (fun _=>Halt) 0 0);reflexivity.
Qed.
Lemma enabled n t e a : legal (law n) t -> In e (alphabet (law n)) ->
  decide n (phase_of n t) e=Some a -> legal (law n) (t++[e]).
Proof.
  rewrite shape_exact. intros H T E. destruct H.
  - apply FoldLaw.letters in T as [(x & B & ->)|[(v & B & ->)|(v & B & ->)]].
    + exact (head_ok B).
    + discriminate.
    + discriminate.
  - change ((if event_dec e (finish_call (group n x)) then Some (1,0) else None)=Some a) in E.
    destruct (event_dec _ _) as [->|];[exact (back_ok H)|discriminate].
  - change ((if event_dec e (ack (group n x)) then Some (1,0) else None)=Some a) in E.
    destruct (event_dec _ _) as [->|];[exact (exit_ok H)|discriminate].
  - discriminate.
Qed.
Lemma service n t z e : legal (law n) t -> aligned n t z ->
  match probe z e with
  | None => ~legal (law n) (t++[e])
  | Some a => legal (law n) (t++[e]) /\ exists w, send z e a=Some w /\ aligned n (t++[e]) w
  end.
Proof.
  intros Ht Hz. unfold probe;cbn [machine control]. rewrite (visible Ht Hz).
  destruct (in_dec _ _ _) as [T|N];[|intro U;apply legal_snoc in U as [_ [U _]];contradiction].
  destruct (decide _ _ _) eqn:E.
  - pose proof (enabled _ Ht T E) as U. split;[assumption|].
    pose proof (extend _ _ U) as G.
    assert (J : lane (owner e)=0) by (destruct G;reflexivity).
    destruct (positive G) as [Q F]. rewrite Q in E;injection E as <-.
    unfold send,commit. cbv zeta. change (lane (owner (packet e (snd (result n t e))))) with (lane (owner e)).
    rewrite J,(proj2 Hz). cbn [machine api]. rewrite F.
    eexists;split;[reflexivity|]. split;reflexivity.
  - intro U. destruct (positive (extend _ _ U)) as [Q _]. congruence.
Qed.
Lemma invariant n t : legal (law n) t ->
  exists z, at_word (machine n) t=Some z /\ aligned n t z.
Proof.
  induction t using rev_ind;intro Ht.
  - exists (begin_at (machine n));split;[reflexivity|split;reflexivity].
  - pose proof (proj1 (proj1 (legal_snoc _ _ _) Ht)) as Hu.
    destruct (IHt Hu) as [z [F G]]. pose proof (service x Hu G) as M.
    rewrite snoc,F. unfold Messages.follow,move. destruct (probe z x);tauto.
Qed.
Theorem exact n : valid (law n) (machine n) /\
  private_bound (law n) (machine n) 2 /\
  length (wires (machine n))=n /\ length (formats (machine n) root)=n /\
  (forall v, length (formats (machine n) (child v))=1).
Proof.
  split.
  - split.
    + apply sufficient;[reflexivity|]. intros t Ht z E e.
      destruct (invariant Ht) as [w [F G]]. rewrite F in E. injection E as <-.
      pose proof (service e Ht G) as K. destruct (probe w e);[|assumption].
      destruct K as [L [u [U _]]];eauto.
    + intros o. unfold waiting;cbn [machine api api_for].
      unfold api_for. destruct (slot_dec o root);discriminate.
  - split.
    + apply numbered. intros t z Ht E. destruct (invariant Ht) as [w [F [G _]]].
      rewrite F in E. injection E as <-. rewrite G;destruct (phase_of _ _);cbn [bit_of];lia.
    + split;[change (length (FoldUpper.columns n)=n);unfold FoldUpper.columns;now rewrite length_map,length_seq|].
      split;[|intro v;reflexivity].
      change (length (nodup Nat.eq_dec (tokens (choose (seq 0 n))))=n).
      rewrite tokens_choose,nodup_fixed_point,length_seq;auto using seq_NoDup.
Qed.
Theorem eliminates_gap n : 1<n ->
  (~exists g, ResourceSearch.compile (law n) (ResourceSearch.Budget 2 n (2*n))=Some g) /\
  (exists g, valid (law n) g /\ private_bound (law n) g 2 /\ length (wires g)<=n /\
    message_bound g root n /\ forall v, message_bound g (child v) 1).
Proof.
  intros H. split.
  - rewrite FoldFrontier.frontier by lia. rewrite (proj2 (Nat.eqb_neq n 0) ltac:(lia));lia.
  - destruct (exact n) as [V [M [W [R C]]]]. exists (machine n). unfold message_bound.
    split;[assumption|]. split;[assumption|]. rewrite W,R;split;[reflexivity|].
    split;[reflexivity|intro v;now rewrite C].
Qed.
End FoldCompression.
