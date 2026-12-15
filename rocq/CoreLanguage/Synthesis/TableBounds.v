From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export TableMachine TagBoundary.
Import ListNotations.
Set Implicit Arguments.

Module TableBounds.
Import Feedback Messages IndexLaw IndexLaw.Table TableFactor.
Definition tags f := Nat.max (rows f) (cols f).
Definition code e := if finish e then 0 else payload e.
Lemma stable f : proper f -> SchedulerTags.static (law f) (tags f) code.
Proof.
  intros [B [I X]]. split.
  - intros e [t Ht]. apply legal_snoc in Ht as [_ [H _]].
    apply members in H as [->|[(i & Hi & ->)|[(x & Hx & ->)|[(v & Hv & ->)|(v & Hv & ->)]]]];
      unfold tags;cbn [code select ask tick finish_read use done issue payload finish];lia.
  - intros t e a [He [Hu E]] F. pose proof (proj1 (proj1 (legal_snoc _ _ _) He)) as T.
    rewrite (snoc _ B T) in He. rewrite (snoc _ B T) in Hu.
    destruct He as [[-> _]|Se],Hu as [[-> _]|Sa];[reflexivity| | |].
    + destruct Sa;discriminate.
    + destruct Se;discriminate.
    + remember (main t) as xs eqn:Ex. destruct Se;inversion Sa;try reflexivity.
      all: subst a;cbn [code select ask issue payload finish] in F;congruence.
Qed.
Theorem boundary f : proper f -> TagBoundary.capacity (law f)=tags f.
Proof.
  intro P. apply Nat.le_antisymm;[exact (TagBoundary.compatible (stable P))|].
  destruct P as [B [I X]]. unfold tags. apply Nat.max_lub.
  - eapply Nat.le_trans;[|exact (TagBoundary.capacity_ok (BeginAt 0) (empty_legal (law f)))].
    unfold TagBoundary.group_size. rewrite <- (length_seq (rows f) 0) at 1.
    eapply (distinguish_length (f:=select));[apply seq_NoDup| |].
    + intros i j _ _ H. now injection H.
    + intros i Hi. apply in_seq in Hi. apply (TagBoundary.candidates _ _ (empty_legal _)).
      split;[exact (front_ok B (proj2 Hi))|reflexivity].
  - eapply Nat.le_trans;[|exact (TagBoundary.capacity_ok (BeginAt 0) (front_ok B I))].
    unfold TagBoundary.group_size. rewrite <- (length_seq (cols f) 0) at 1.
    eapply (distinguish_length (f:=ask));[apply seq_NoDup| |].
    + intros x y _ _ H. now injection H.
    + intros x Hx. apply in_seq in Hx. apply (TagBoundary.candidates _ _ (front_ok B I)).
      split;[exact (sent_ok B I (proj2 Hx))|reflexivity].
Qed.
Definition realizes f m u r l p k g :=
  valid (law f) g /\ waiting (api g) read=false /\ private_bound (law f) g m /\
  message_bound g mode u /\ message_bound g read r /\
  local_bound (law f) g 0 l /\ local_bound (law f) g 1 p /\
  TagBoundary.dynamic (law f) k.
Definition feasible f m u r l p k :=
  2<=m /\ 2<=p /\ tags f<=k /\ factors f m (capacity f u l) r.

Lemma lower f m u r l p k g : proper f ->
  realizes f m u r l p k g -> feasible f m u r l p k.
Proof.
  intros P [[C _] [D [M [U [R [L [Q K]]]]]]].
  rewrite <- TagBoundary.dynamic_exact,(boundary P) in K.
  destruct P as [B [I X]].
  destruct (necessary B I X C D M U R L) as [G Y].
  assert (T:legal (law f) ([]++[tick])) by (rewrite (snoc _ B (empty_legal _));left;auto).
  exact (conj G (conj (IndexLocal.tick_cost T C Q) (conj K Y))).
Qed.
Lemma upper f m u r l p k h a z d : proper f -> 2<=m -> 2<=p -> tags f<=k ->
  blocks f m (capacity f u l) r h a z d ->
  let g:=TableMachine.build f (capacity f u l) r h a z d in
  realizes f m u r l p k g /\ length (wires g)=results f+2.
Proof.
  intros P M Q K F.
  assert (T:TagBoundary.dynamic (law f) k).
  { rewrite <- TagBoundary.dynamic_exact,(boundary P);assumption. }
  destruct P as [B [I X]].
  destruct (TableMachine.channels f (capacity f u l) r h a z d M) as [A [Z [W D]]].
  destruct (TableMachine.local_cost B M F) as [[ls [V H]] [ps [N J]]].
  pose proof (proj2 (proj1 F 0 I)) as U. cbv zeta. split;[|exact W].
  split;[exact (TableMachine.correct_device B F)|].
  split;[exact D|]. split;[exact (TableMachine.private_cost B M F)|].
  unfold message_bound;rewrite A,Z. unfold capacity in U,V |- *.
  split;[lia|]. split;[lia|]. split;[exists ls;split;[lia|assumption]|].
  split;[exists ps;split;[exact (Nat.le_trans _ _ _ N Q)|exact J]|exact T].
Qed.
Theorem frontier f m u r l p k : proper f ->
   ((exists g, realizes f m u r l p k g) <-> feasible f m u r l p k).
Proof.
  intro P. split.
  - intros [g V]. exact (lower P V).
  - intros [M [Q [K [h [a [z [d F]]]]]]]. eexists;exact (proj1 (@upper f m u r l p k h a z d P M Q K F)).
Qed.
End TableBounds.
