From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export TableSearch.
Import ListNotations.
Set Implicit Arguments.

Module TableAxioms.
Import IndexLaw IndexLaw.Table TableFactor TableBounds.
Definition expr_dec (a b:expr) : {a=b}+{a<>b}.
Proof. decide equality;first [apply Nat.eq_dec|apply query_dec]. Defined.
Definition formula_dec (a b:formula) : {a=b}+{a<>b}.
Proof. decide equality;apply expr_dec. Defined.
Definition rule_dec (a b:rule) : {a=b}+{a<>b}.
Proof. decide equality;first [apply formula_dec|apply test_dec]. Defined.
Definition theory_dec (a b:theory) : {a=b}+{a<>b}.
Proof. decide equality;apply list_eq_dec;first [apply rule_dec|apply event_dec]. Defined.

(* 规范仅给出事件和过去式公理。通过合法扩展取出每个表项。 *)
Definition count_at (p:test) A := length (filter (matches p) (alphabet A)).
Definition result A i x :=
  match find finish (Raw.menu A (sent i x)) with
  | Some e=>payload e
  | None=>0
  end.
Definition recover A :=
  let nr:=count_at (Is mode) A in
  let nc:=count_at (phase read false) A in
  let table:=map (fun i=>TableSearch.vector nc (result A i)) (seq 0 nr) in
  Matrix nr nc (count_at Closing A) (TableSearch.lookup table).
Definition recognize A :=
  let f:=recover A in
  if TableSearch.valid_table f then
    if theory_dec (law f) A then Some f else None
  else None.
Lemma count_map p (es:nat->event) xs b :
  (forall i,matches p (es i)=b) ->
  length (filter (matches p) (map es xs))=if b then length xs else 0.
Proof.
  intro E;induction xs as [|i xs IH];[now destruct b|].
  cbn [map filter];rewrite E. destruct b;[cbn [length];now rewrite IH|exact IH].
Qed.
Lemma sizes f :
  count_at (Is mode) (law f)=rows f /\ count_at (phase read false) (law f)=cols f /\
  count_at Closing (law f)=outputs f.
Proof.
  unfold count_at,law,letters;cbn [alphabet filter].
  change (matches (Is mode) tick) with false.
  change (matches (phase read false) tick) with false.
  change (matches Closing tick) with false.
  cbv iota. rewrite !filter_app,!length_app.
  repeat match goal with
  | |- context[length (filter (matches ?p) (map ?e ?xs))] =>
      first [rewrite (count_map p e xs (b:=false) ltac:(intro;reflexivity))
            |rewrite (count_map p e xs (b:=true) ltac:(intro;reflexivity))]
  end;rewrite !length_seq;lia.
Qed.
Lemma result_exact f i x : bounded f -> i<rows f -> x<cols f ->
  result (law f) i x=cell f i x.
Proof.
  intros B I X. pose proof (sent_ok B I X) as T. pose proof (back_ok B I X) as U.
  assert (W:In (finish_read (cell f i x)) (Raw.menu (law f) (sent i x))).
  { apply Raw.menu_exact;assumption. }
  destruct (@locate _ finish _ _ W eq_refl) as [e [E [J G]]]. unfold result;rewrite E.
  apply (Raw.menu_exact _ T) in J. rewrite (snoc _ B T) in J.
  destruct J as [[-> _]|J];[discriminate|].
  change (step f [select i;ask x] e) in J. inversion J;reflexivity.
Qed.
Definition same_table f g := rows f=rows g /\ cols f=cols g /\ outputs f=outputs g /\
  forall i x,i<rows f -> x<cols f -> cell f i x=cell g i x.
Lemma recover_exact f : bounded f -> same_table (recover (law f)) f.
Proof.
  intro B. destruct (sizes f) as [Nr [Nc No]].
  unfold recover;rewrite Nr,Nc,No. repeat split;try reflexivity.
  cbn [rows cols cell]. intros i x I X. unfold TableSearch.lookup.
  rewrite (nth_indep _ [] (TableSearch.vector (cols f) (result (law f) 0)))
    by (rewrite length_map,length_seq;assumption).
  rewrite (map_nth (fun j=>TableSearch.vector (cols f) (result (law f) j)) _ 0 i),seq_nth by assumption.
  rewrite TableSearch.at_index by assumption. now apply result_exact.
Qed.
Lemma transfer f g : same_table f g -> proper g -> proper f /\ law f=law g.
Proof.
  intros [Nr [Nc [No E]]] [B [I X]]. split.
  - split;[|lia]. intros i x Hi Hx;rewrite E,No by assumption. apply B;lia.
  - unfold law,letters,rules. rewrite <- Nr,<- Nc,<- No.
    assert (K:map (restrict f) (domain f)=map (restrict g) (domain f)).
    { apply map_ext_in. intros [i x] U. apply in_domain in U.
      unfold restrict. now rewrite E by tauto. }
    unfold domain in K. now rewrite K.
Qed.
Theorem syntax A :
  (exists f,recognize A=Some f) <-> exists f,proper f /\ A=law f.
Proof.
  split.
  - intros [f E]. unfold recognize in E. destruct (TableSearch.valid_table _) eqn:V;[|discriminate].
    destruct (theory_dec _ _);[exists (recover A);split;[now apply TableSearch.valid_exact|auto]|discriminate].
  - intros [f [P ->]]. destruct (transfer (recover_exact (proj1 P)) P) as [V E].
    unfold recognize. rewrite (proj2 (TableSearch.valid_exact _) V).
    destruct (theory_dec _ _);[eauto|contradiction].
Qed.
Definition compile A m u r l p k :=
  match recognize A with
  | Some f=>TableSearch.compile f m u r l p k
  | None=>None
  end.
Definition budgets A m u r l p k g :=
  Messages.private_bound A g m /\ Messages.message_bound g mode u /\
  Messages.message_bound g read r /\ Messages.local_bound A g 0 l /\
  Messages.local_bound A g 1 p /\ TagBoundary.dynamic A k.
Definition meets A m u r l p k g :=
  Messages.valid A g /\ Feedback.waiting (Messages.api g) read=false /\
  budgets A m u r l p k g.
Lemma recognized A f : recognize A=Some f -> proper f /\ A=law f.
Proof.
  unfold recognize. destruct (TableSearch.valid_table _) eqn:V;[|discriminate].
  destruct (theory_dec _ _);[|discriminate]. injection 1 as <-;split;[now apply TableSearch.valid_exact|auto].
Qed.
Theorem sound A m u r l p k g : compile A m u r l p k=Some g ->
  meets A m u r l p k g /\
  forall (X:Type) (pi:policy X) fuel s,Messages.launch g pi fuel s=Raw.reference A pi fuel s [].
Proof.
  unfold compile. destruct (recognize A) as [f|] eqn:E;[|discriminate].
  intro H. destruct (TableSearch.sound _ _ _ _ _ _ _ H) as [_ [T _]].
  rewrite (proj2 (recognized _ E));split;[exact T|exact (proj2 (proj1 (proj1 T)))].
Qed.
Theorem replay A m u r l p k g : compile A m u r l p k=Some g -> forall t,
  Messages.launch g (TagBoundary.policy_for code TagBoundary.scripted)
    (S (length t)) (map (TagBoundary.key code) t)=(Stopped,t) <-> legal A t.
Proof.
  intros H t. rewrite (proj2 (sound _ _ _ _ _ _ _ H)).
  unfold compile in H. destruct (recognize A) as [f|] eqn:E;[|discriminate].
  destruct (recognized _ E) as [P ->]. split.
  - intro T. pose proof (Raw.reference_sound (TagBoundary.policy_for code TagBoundary.scripted)
      (S (length t)) (map (TagBoundary.key code) t) (empty_legal (law f))) as J.
    now rewrite T in J.
  - exact (@TagBoundary.replay_from (law f) code [] t (proj2 (stable P))).
Qed.
Theorem exact A m u r l p k :
  (exists g,compile A m u r l p k=Some g) <->
  (exists f,proper f /\ A=law f) /\ exists g,meets A m u r l p k g.
Proof.
  rewrite <- syntax. unfold compile. destruct (recognize A) as [f|] eqn:E.
  - destruct (recognized _ E) as [P ->]. rewrite TableSearch.exact.
    split;[intros [_ G];split;[eauto|exact G]|intros [_ G];split;[assumption|exact G]].
  - split;[intros [g H]|intros [[f H] _]];discriminate.
Qed.
(* 私有状态少于结果数量时，公理和预算共同决定读取请求必须立即回复。 *)
Theorem any_timing A f m u r l p k :
  recognize A=Some f -> m<results f ->
  ((exists g,compile A m u r l p k=Some g) <->
   exists g,Messages.valid A g /\ budgets A m u r l p k g).
Proof.
  intros E L. rewrite exact. destruct (recognized _ E) as [P ->].
  split.
  - intros [_ [g [V [_ B]]]]. exists g;auto.
  - intros [g [V B]]. split;[exists f;auto|]. exists g. split;[exact V|].
    split;[|exact B]. destruct (Feedback.waiting (Messages.api g) read) eqn:H;[|reflexivity].
    pose proof (late (proj1 P) (proj1 V) H (proj1 B));lia.
Qed.
End TableAxioms.
