From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export MessageLower.
Import ListNotations.
Set Implicit Arguments.

Module HeadCapacity.
Import Feedback Messages MessageLower.

Definition source p := match p with Busy j=>j | At o=>lane o end.
Definition wires_at g j :=
  filter (fun p=>source p =? j) (nodup port_dec (wires g)).
Definition single j t := forall e, In e t -> lane (owner e)=j.
Definition tag j h := match h with None=>Busy j | Some i=>At (Slot j i) end.
Definition encode g j t :=
  let p:=tag j (AxiomRun.header (local g t j)) in
  if in_dec port_dec p (wires g) then Some p else None.

(* 同一分支只有一个可见请求头。Busy 在没有请求时取特殊编号。 *)
Lemma signal j h k p :
  (if in_dec port_dec (tag j h) p then Some (tag j h) else None) =
  (if in_dec port_dec (tag j k) p then Some (tag j k) else None) ->
  (In (Busy j) p -> available h=available k) /\
  forall i, In (At (Slot j i)) p -> active h i=active k i.
Proof.
  destruct (in_dec _ _ _) as [A|A],(in_dec _ _ _) as [B|B];try discriminate.
  - injection 1 as E. destruct h,k;try discriminate;try injection E as ->;auto.
  - intros _. destruct h as [x|],k as [y|];cbn [tag available active] in *;
      split;try tauto;intros i Hi;try reflexivity;
      repeat match goal with
      | |- context[?x =? i] => destruct (Nat.eqb_spec x i) as [->|]
      end;auto;contradiction.
Qed.
Lemma unchanged_other A g j t i : correct A g -> single j t -> i<>j -> legal A t ->
  local g t i=local g [] i.
Proof.
  intro H. induction t using rev_ind;intros C D Ht;[reflexivity|].
  rewrite (change_none i H Ht);[apply IHt;[ |auto|apply legal_snoc in Ht;tauto]|].
  - intros e E;apply C,in_or_app;auto.
  - rewrite C;[assumption|apply in_or_app;right;now left].
Qed.
Lemma equal_view A g j t u : correct A g -> single j t -> single j u ->
  legal A t -> legal A u -> encode g j t=encode g j u ->
  observation (current g t)=observation (current g u).
Proof.
  intros H Ct Cu Ht Hu E. unfold encode in E. destruct (signal _ _ _ _ E) as [B F].
  assert (W:forall i,i<>j -> local g t i=local g u i).
  { intros i D;rewrite (unchanged_other H Ct D Ht),(unchanged_other H Cu D Hu);reflexivity. }
  unfold observation,AxiomRun.observe. apply map_ext_in. intros [i|[i r]] Hp;
    cbn [AxiomRun.measure lane site];unfold local in *;destruct (Nat.eq_dec i j) as [->|D].
  - now rewrite (B Hp).
  - now rewrite W.
  - now rewrite (F r Hp).
  - now rewrite W.
Qed.

Theorem bound {X} (xs:list X) (history:X->word) A g m j :
  correct A g -> private_bound A g m -> NoDup xs ->
  (forall x, In x xs -> legal A (history x) /\ single j (history x)) ->
  (forall x y, In x xs -> In y xs ->
    (forall e, legal A (history x++[e]) <-> legal A (history y++[e])) -> x=y) ->
  length xs<=m*S (length (wires_at g j)).
Proof.
  intros H [ys [L R]] D V P.
  set (zs:=@None port::map (@Some port) (wires_at g j)).
  assert (K:length (list_prod ys zs)<=m*S (length (wires_at g j))).
  { rewrite length_prod. unfold zs. cbn [length];rewrite length_map;nia. }
  eapply Nat.le_trans;[|exact K].
  apply (distinguish_length (f:=fun x=>(memory g (history x),encode g j (history x))));[auto| |].
  - intros x y Hx Hy E. injection E as M U.
    destruct (V _ Hx) as [T C],(V _ Hy) as [S' G].
    specialize (equal_view H C G T S' U) as Q.
    apply P;[auto|auto|]. intro e. rewrite <- (menu_test e H T),<- (menu_test e H S').
    unfold memory in M. unfold probe. now rewrite M,Q.
  - intros x Hx. apply in_prod.
    + exact (R _ _ (proj1 (V _ Hx)) (reachable H (proj1 (V _ Hx)))).
    + unfold encode,zs. destruct (in_dec _ _ _) as [K'|];[right|now left].
      apply in_map,filter_In;split;[now apply nodup_In|].
      destruct (AxiomRun.header _);apply Nat.eqb_refl.
Qed.
Lemma additional g j p : In p (wires g) -> source p<>j ->
  S (length (wires_at g j)) <= length (nodup port_dec (wires g)).
Proof.
  intros Hp D. change (length (p::wires_at g j) <= length (nodup port_dec (wires g))).
  apply NoDup_incl_length.
  - constructor;[|apply NoDup_filter,NoDup_nodup].
    intro M;apply filter_In in M as [_ E]. apply Nat.eqb_eq in E;contradiction.
  - intros q [<-|W];[now apply nodup_In|apply filter_In in W;tauto].
Qed.
End HeadCapacity.
