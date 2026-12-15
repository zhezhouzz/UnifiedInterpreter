From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export StaticFeedback Protocols.
Import ListNotations.
Set Implicit Arguments.

Module LocalGuard.
Import Feedback StaticFeedback.
(* 能完全从分支回复流恢复的查询。 *)
Inductive field := Number | Last.
Definition key := (field * nat)%type.
Definition read (n v : nat) x := match x with Number => n | Last => v end.
Definition check n v (q : key) := Nat.eqb (read n v (fst q)) (snd q).
Definition covers_events A p f :=
  forallb (fun e => Bool.eqb (matches p e) (f e)) (alphabet A).
Lemma projection A p f t : covers_events A p f = true -> legal A t ->
  filter (matches p) t = filter f t.
Proof.
  unfold covers_events. rewrite forallb_forall. intros H [Ht _].
  induction t as [|e t IH];[reflexivity|].
  cbn [filter]. rewrite IH by (intros x Hx; apply Ht; now right).
  now rewrite (proj1 (Bool.eqb_true_iff _ _) (H e (Ht _ (or_introl eq_refl)))).
Qed.
Arguments projection {A p f t} _ _.
Definition identify A k j (q : query) :=
  match q with
  | Count p =>
      if covers_events A p (starts_on j) || covers_events A p (informs k j)
      then Some Number else None
  | Latest p 0 => if covers_events A p (informs k j) then Some Last else None
  | _ => None
  end.
Definition observation A k j f :=
  match f with
  | Eq (Get q) (Lit x) => option_map (fun y => (y,x)) (identify A k j q)
  | _ => None
  end.
Definition inferred A k e := flat_map
  (fun f => match observation A k (lane (owner e)) f with None => [] | Some x => [x] end)
  (requirements A e).
Lemma read_exact A k t e q x :
  protected A k -> legal A (t++[e]) -> finish e = false ->
  identify A k (lane (owner e)) q = Some x ->
  let xs := received k t (lane (owner e)) in
  read (length xs) (last xs 0) x = meaning q t.
Proof.
  intros H Ht He. pose proof (proj1 (proj1 (legal_snoc _ _ _) Ht)) as Hu.
  destruct q as [p|p [|n]|p y]; cbn [identify]; try discriminate.
  - destruct (_ || _) eqn:Eq;[|discriminate]. intro Ex. injection Ex as <-.
    cbv zeta. cbn [read meaning]. apply orb_true_iff in Eq as [Eq|Eq].
    + rewrite (projection Eq Hu).
      pose proof (equal_counts H Hu (lane (owner e))) as Hc. rewrite (free_issue H Ht He) in Hc.
      cbn [bit available] in Hc. now rewrite Nat.add_0_r in Hc.
    + rewrite (projection Eq Hu). unfold received. now rewrite length_map.
  - destruct (covers_events _ _ _) eqn:Eq; [|discriminate]. intro Ex;injection Ex as <-.
    cbv zeta. cbn [read meaning]. now rewrite (projection Eq Hu).
Qed.
Lemma inferred_exact A k t e :
  protected A k -> legal A (t++[e]) -> finish e = false ->
  let xs := received k t (lane (owner e)) in
  forallb (check (length xs) (last xs 0)) (inferred A k e) = true.
Proof.
  intros H Ht He. cbv zeta. apply forallb_forall;intros [x v] Hx.
  apply in_flat_map in Hx as [f [Hf Hin]]. destruct (observation _ _ _ _) as [y|] eqn:E;
    [destruct Hin as [Ey|[]];subst y|contradiction].
  destruct f as [[|q| |] [n| | |]| | | |]; try discriminate.
  cbn [observation] in E. destruct (identify _ _ _ _) as [z|] eqn:Ez; [|discriminate].
  injection E as -> ->. unfold check;cbn [fst snd].
  rewrite (@read_exact A k t e q x H Ht He Ez). apply legal_snoc in Ht as [_ Ha].
  apply requirements_exact in Ha. unfold enabled in Ha. destruct (in_dec _ _ _); [|discriminate].
  exact (proj1 (forallb_forall _ _) Ha _ Hf).
Qed.
Definition distinct (a b : key) :=
  match fst a,fst b with
  | Number,Number | Last,Last => negb (Nat.eqb (snd a) (snd b))
  | _,_ => false
  end.
Definition disjoint xs ys := existsb (fun x => existsb (distinct x) ys) xs.
Lemma no_match n v xs ys :
  forallb (check n v) xs = true -> forallb (check n v) ys = true -> disjoint xs ys = false.
Proof.
  intros Hx Hy. apply not_true_iff_false. unfold disjoint. rewrite existsb_exists.
  intros [[a i] [Ha Hb]]. apply existsb_exists in Hb as [[b j] [Hb E]].
  specialize (proj1 (forallb_forall _ _) Hx _ Ha) as H1.
  specialize (proj1 (forallb_forall _ _) Hy _ Hb) as H2.
  unfold distinct,check in *. destruct a,b;cbn [fst snd] in *;try discriminate;
    apply Nat.eqb_eq in H1,H2;apply negb_true_iff,Nat.eqb_neq in E;congruence.
Qed.
Record row := Entry { location : slot; conditions : list key }.
Definition source A k :=
  map (fun e => Entry (owner e) (inferred A k e))
      (filter (fun e => negb (finish e)) (alphabet A)).
Definition compatible a b :=
  negb (Nat.eqb (lane (location a)) (lane (location b))) ||
  same (location a) (location b) || disjoint (conditions a) (conditions b).
Definition certify rs := forallb (fun x => forallb (compatible x) rs) rs.
Definition eligible j n v x :=
  Nat.eqb (lane (location x)) j && forallb (check n v) (conditions x).
Definition select rs j n v :=
  option_map (fun x => site (location x)) (find (eligible j n v) rs).
Theorem select_exact A k t e : protected A k -> certify (source A k) = true ->
  legal A (t++[e]) -> finish e = false ->
  let xs := received k t (lane (owner e)) in
  select (source A k) (lane (owner e)) (length xs) (last xs 0) = Some (site (owner e)).
Proof.
  intros H Hvalid Ht He. cbv zeta. set (x := Entry (owner e) (inferred A k e)).
  assert (Hin : In x (source A k)).
  { apply in_map_iff; exists e;split;[reflexivity|apply filter_In;rewrite He].
    apply legal_snoc in Ht as [_ [Ht _]]. auto. }
  set (vals := received k t (lane (owner e))).
  assert (Hgood : eligible (lane (owner e)) (length vals) (last vals 0) x = true).
  { unfold eligible,x. cbn [location conditions]. rewrite Nat.eqb_refl; cbn [andb].
    exact (@inferred_exact A k t e H Ht He). }
  unfold select. destruct (locate _ _ _ Hin Hgood) as [y [Eq [Hy Hyes]]]. rewrite Eq.
  pose proof (proj1 (forallb_forall _ _) (proj1 (forallb_forall _ _) Hvalid y Hy) _ Hin) as Hcomp.
  unfold compatible in Hcomp;cbn [x location] in Hcomp.
  unfold eligible in Hgood,Hyes. cbn [x location] in Hgood.
  apply andb_true_iff in Hgood as [_ Hc], Hyes as [Ej Hd].
  rewrite Ej,(no_match _ _ _ _ Hd Hc),orb_false_r in Hcomp.
  cbn [negb orb] in Hcomp. apply same_spec in Hcomp. cbn [option_map]. now rewrite Hcomp.
Qed.
End LocalGuard.
