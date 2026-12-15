From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export TableBounds.
Import ListNotations.
Set Implicit Arguments.

Module TableCover.
Section Search.
Context {X Y:Type}.
Variable fits:X->Y->bool.
Variable candidates:list Y.
Definition covers (xs:list X) (ys:list Y) :=
  forall x,In x xs -> exists y,In y ys /\ fits x y=true.
Definition pending xs y := filter (fun x=>negb (fits x y)) xs.

(* 每一层只尝试能够解释第一个未覆盖要求的回复。 *)
Fixpoint solve (r:nat) (xs:list X) : option (list Y) :=
  match xs,r with
  | [],_=>Some []
  | _::_,0=>None
  | x::_,S k=>first_some (fun y=>if fits x y then
        option_map (cons y) (solve k (pending xs y)) else None) candidates
  end.
Theorem sound r xs ys : solve r xs=Some ys -> length ys<=r /\ covers xs ys.
Proof.
  induction r as [|r IH] in xs,ys |- *;destruct xs as [|x xs];cbn [solve];intro E.
  - injection E as <-. split;[reflexivity|intros z []].
  - discriminate.
  - injection E as <-. split;[cbn;lia|intros z []].
  - apply first_some_yes in E as [y [W E]].
    destruct (fits _ _) eqn:F;[|discriminate].
    destruct (solve _ _) as [zs|] eqn:Q;[|discriminate]. injection E as <-.
    destruct (IH _ _ Q) as [L C]. split;[cbn;lia|].
    intros z Z. destruct (fits z y) eqn:G.
    + exists y;split;[now left|assumption].
    + destruct (C z ltac:(apply filter_In;rewrite G;auto)) as [v [V D]].
      exists v;split;[now right|assumption].
Qed.
Theorem complete r xs ys : length ys<=r -> incl ys candidates -> covers xs ys ->
  exists zs,solve r xs=Some zs.
Proof.
  induction r as [|r IH] in xs,ys |- *;intros L J C;destruct xs as [|x xs];try (eexists;reflexivity).
  - destruct (C x (or_introl eq_refl)) as [y [Iy _]].
    destruct ys;[contradiction|cbn [length] in L;lia].
  - destruct (C x (or_introl eq_refl)) as [y [Iy F]].
    specialize (J _ Iy) as A. apply in_split in Iy as [us [vs ->]].
    assert (K:length (us++vs)<=r) by
      (rewrite length_app in *;cbn [length] in L;lia).
    assert (D:incl (us++vs) candidates).
    { intros v V. apply J. apply in_or_app. apply in_app_or in V as [V|V];[now left|right;now right]. }
    assert (P:covers (pending (x::xs) y) (us++vs)).
    { intros a U. apply filter_In in U as [U N]. destruct (C a U) as [b [V H]].
      exists b;split;[|assumption]. apply in_app_or in V as [V|[<-|V]].
      - apply in_or_app;now left.
      - rewrite H in N;discriminate.
      - apply in_or_app;now right. }
    destruct (IH _ _ K D P) as [zs G]. cbn [solve].
    destruct (first_some _ _) as [w|] eqn:E;[eauto|].
    pose proof (first_some_no _ _ E y A) as T. cbv beta in T. rewrite F,G in T. discriminate.
Qed.
Fixpoint symbol x (ys:list Y) :=
  match ys with []=>0 | y::rest=>if fits x y then 0 else S (symbol x rest) end.
Lemma symbol_spec xs ys x default : covers xs ys -> In x xs ->
  symbol x ys<length ys /\ fits x (nth (symbol x ys) ys default)=true.
Proof.
  intros C W. destruct (C x W) as [y [J H]]. clear C W.
  induction ys as [|v ys IH];[contradiction|]. cbn [symbol length].
  destruct (fits x v) eqn:F;[split;[lia|exact F]|].
  destruct J as [<-|J];[congruence|]. destruct (IH J) as [L E];split;[lia|exact E].
Qed.
End Search.
End TableCover.
