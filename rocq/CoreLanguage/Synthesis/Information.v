From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Observation.
Import ListNotations.
Set Implicit Arguments.

(* 一组可达前缀，任意两个前缀的下一步许可都有区别。 *)
Definition separated A p {X} (ts : X -> word) xs :=
  (forall x, In x xs -> denotes A p (ts x)) /\
  (forall x y, In x xs -> In y xs -> x<>y ->
     exists e, admitted A p (ts x) e <> admitted A p (ts y) e).
Definition visible l p t :=
  option_map (fun fs => map (inspect fs) (ports l)) (local l p t).
Definition distinguish {X Y} (xs : list X) (view : X -> Y) :=
  forall x y, In x xs -> In y xs -> view x = view y -> x = y.
Lemma distinguish_map {X Y} (xs : list X) (f : X -> Y) :
  NoDup xs -> distinguish xs f -> NoDup (map f xs).
Proof. intros H Hf. now apply NoDup_map_NoDup_ForallPairs. Qed.
Lemma distinguish_length {X Y} (xs : list X) (f : X -> Y) ys :
  NoDup xs -> distinguish xs f -> (forall x, In x xs -> In (f x) ys) ->
  length xs <= length ys.
Proof.
  intros Hnd Hi Hy. rewrite <- (length_map f xs).
  apply NoDup_incl_length; [now apply distinguish_map|].
  intros y H. apply in_map_iff in H as [x [<- Hin]]. now apply Hy.
Qed.
Theorem information_separation A p l f (ts : nat -> word) xs :
  realizes A p l f -> separated A p ts xs ->
  distinguish xs (fun x => (storage l (ts x),visible l p (ts x))).
Proof.
  intros Hr [Ht Hsep] x y Hx Hy E.
  destruct (realizes_feasible Hr) as [Htot Hc].
  assert (Hobs : observation l p (ts x) = observation l p (ts y)).
  { injection E as Em Ev. unfold observation, key,visible in *.
    rewrite Em. destruct (local l p (ts x)), (local l p (ts y)); cbn [option_map] in *; congruence. }
  assert (Heq : forall e, admitted A p (ts x) e = admitted A p (ts y) e).
  { intros e. specialize (Hc _ _ (Ht x Hx) (Ht y Hy) Hobs e).
    unfold answer in Hc. destruct (admitted _ _ _ _), (admitted _ _ _ _); congruence. }
  destruct (Nat.eq_dec x y) as [He|Hne]; [assumption|].
  destruct (Hsep x y Hx Hy Hne) as [e He]. exfalso; apply He, Heq.
Qed.

Definition private_range {X} l (ts : X -> word) xs :=
  nodup bank_dec (map (fun x => storage l (ts x)) xs).
Definition head_range {X} l p (ts : X -> word) xs :=
  nodup response_dec (map (fun x => visible l p (ts x)) xs).
Theorem product_bound A p l f ts (xs : list nat) :
  realizes A p l f -> separated A p ts xs -> NoDup xs ->
  length xs <= length (private_range l ts xs) * length (head_range l p ts xs).
Proof.
  intros Hr Hsep Hnd. rewrite <- length_prod.
  eapply distinguish_length; [assumption|exact (information_separation Hr Hsep)|].
  intros x Hx. apply in_prod; apply nodup_In; apply in_map_iff; exists x; auto.
Qed.
Definition after_call o v := [issue o v].
Lemma routed_call l p o x y :
  recode (renaming l) (issue o x) = recode (renaming l) (issue o y) ->
  visible l p (after_call o x) = visible l p (after_call o y).
Proof.
  intro E. unfold visible,local,after_call. cbn [fold_left advance].
  unfold send,route; cbn [finish owner issue]. now rewrite E.
Qed.
Theorem reply_state_bound A p l f o xs :
  realizes A p l f -> separated A p (after_call o) xs -> NoDup xs ->
  length xs <= length (private_range l (after_call o) xs) *
    length (tokens (form (types l o))).
Proof.
  intros Hr Hsep Hnd. rewrite <- length_prod.
  eapply distinguish_length with
      (f:=fun v => (storage l (after_call o v),recode (renaming l) (issue o v))).
  - assumption.
  - intros x y Hx Hy E. injection E as Em Er.
    apply (information_separation Hr Hsep Hx Hy). now rewrite Em,(routed_call _ _ _ _ _ Er).
  - intros x Hx. apply in_prod.
    + apply nodup_In,in_map_iff. now exists x.
    + destruct (proj1 (realizes_feasible Hr) _ (proj1 Hsep _ Hx)) as [fs Hfs].
      change (commit (start (types l) p) (issue o (recode (renaming l) (issue o x))) = Some fs) in Hfs.
      pose proof (proj1 (delivered _ _ Hfs)) as Hd.
      apply issued in Hd as [Hcov _]. destruct (form (types l o)); cbn in *; intuition.
Qed.
Lemma await_hidden p l o x y :
  boundary (types l o) = Await ->
  (exists fs, local l p (after_call o x) = Some fs) ->
  (exists gs, local l p (after_call o y) = Some gs) ->
  visible l p (after_call o x) = visible l p (after_call o y).
Proof.
  intros Hw [fs Hf] [gs Hg]. unfold visible. rewrite Hf,Hg. cbn [option_map]. f_equal.
  change (commit (start (types l) p) (issue o (recode (renaming l) (issue o x))) = Some fs) in Hf.
  change (commit (start (types l) p) (issue o (recode (renaming l) (issue o y))) = Some gs) in Hg.
  apply delivered in Hf as [Df Of]. apply delivered in Hg as [Dg Og].
  destruct (proj2 (issued _ _ _ Df) Hw) as [k Hk]. destruct (proj2 (issued _ _ _ Dg) Hw) as [h Hh].
  cbn [issue owner] in Hk,Hh,Of,Og.
  assert (Hhead : forall j, head_of (fs j) = head_of (gs j)).
  { intros j. destruct (Nat.eq_dec (lane o) j) as [<-|Hne].
    - now rewrite Hk,Hh.
    - now rewrite Of,Og. }
  apply map_ext. intros [j|u]; cbn [inspect]; now rewrite Hhead.
Qed.
Theorem await_state_bound A p l f o xs :
  realizes A p l f -> separated A p (after_call o) xs -> NoDup xs ->
  boundary (types l o) = Await -> length xs <= length (private_range l (after_call o) xs).
Proof.
  intros Hr Hsep Hnd Hw.
  eapply distinguish_length with (f:=fun v => storage l (after_call o v)); [assumption| |].
  - intros x y Hx Hy E. apply (information_separation Hr Hsep Hx Hy).
    rewrite E. f_equal. apply await_hidden; [assumption| |];
      apply (proj1 (realizes_feasible Hr)),(proj1 Hsep); assumption.
  - intros x Hx. apply nodup_In,in_map_iff. now exists x.
Qed.
