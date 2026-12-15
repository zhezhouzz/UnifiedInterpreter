From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export LocalCode.
Import ListNotations.
Set Implicit Arguments.

Module Diagnostics.
Import Feedback LocalCode.
Inductive conflict :=
| BlockedCall (x : Raw.edge)
| Ambiguous (x y : Raw.edge).
Definition bad A k w :=
  match w with
  | BlockedCall (t,e) => legal A (t++[e]) /\ gate k (held k t (lane (owner e))) e = false
  | Ambiguous (t,e) (u,a) =>
      legal A (t++[e]) /\ legal A (u++[a]) /\ requires k e = true /\ requires k a = true /\
      context k t e = context k u a /\ site (owner e) <> site (owner a)
  end.
Definition disagree k (x y : Raw.edge) :=
  if key_dec (context k (fst x) (snd x)) (context k (fst y) (snd y))
  then negb (Nat.eqb (site (owner (snd x))) (site (owner (snd y)))) else false.
Definition blocked k (x : Raw.edge) :=
  negb (gate k (held k (fst x) (lane (owner (snd x)))) (snd x)).
Definition diagnose A k :=
  let xs := Raw.edges A in
  match find (blocked k) xs with
  | Some x => Some (BlockedCall x)
  | None =>
    let ys := filter (needs k) xs in
    first_some (fun x => option_map (Ambiguous x) (find (disagree k x) ys)) ys
  end.
Lemma required_edge A k t e :
  In (t,e) (filter (needs k) (Raw.edges A)) <-> legal A (t++[e]) /\ requires k e = true.
Proof. rewrite filter_In, Raw.edges_exact. reflexivity. Qed.
Lemma none {X Y} (f : X -> Y) o : option_map f o = None -> o = None.
Proof. destruct o; [discriminate|auto]. Qed.
Lemma some {X Y} (f : X -> Y) o y : option_map f o = Some y -> exists x, o = Some x /\ f x = y.
Proof. destruct o; [intro E; injection E as <-; eauto|discriminate]. Qed.
Theorem diagnosis_exact A k : diagnose A k = None <-> ready A k /\ coherent A k.
Proof.
  unfold diagnose. destruct (find _ _) as [[t e]|] eqn:E.
  - split; [discriminate|]. intros [Hr _].
    apply find_some in E as [He H]. apply Raw.edges_exact in He.
    unfold blocked in H. cbn [fst snd] in H. rewrite (Hr _ _ He) in H. discriminate.
  - split.
    + intro H. split.
      * intros t e Ht. apply Raw.edges_exact in Ht. apply (find_none _ _ E) in Ht.
        now apply negb_false_iff in Ht.
      * intros t u e a Ht Hu He Ha Ej Ev.
        pose proof (proj2 (required_edge A k t e) (conj Ht He)) as Hx.
        pose proof (proj2 (required_edge A k u a) (conj Hu Ha)) as Hy.
        apply (first_some_no _ _ H) in Hx. cbv beta in Hx.
        assert (F : find (disagree k (t,e)) (filter (needs k) (Raw.edges A)) = None).
        { apply none in Hx. exact Hx. }
        apply (find_none _ _ F) in Hy. unfold disagree in Hy. cbn [fst snd] in Hy.
        destruct (key_dec _ _) as [Hc|Hc].
        -- now apply negb_false_iff,Nat.eqb_eq in Hy.
        -- exfalso; apply Hc. unfold context. now rewrite Ev,Ej.
    + intros [_ H]. destruct (first_some _ _) eqn:F; [|reflexivity].
      apply first_some_yes in F as [[t e] [Hx Hf]]. cbv beta in Hf.
      apply some in Hf as [[u a] [Ef _]].
      apply find_some in Ef as [Hy Hd]. unfold disagree in Hd. cbn [fst snd] in Hd.
      destruct (key_dec _ _) as [Hc|]; [|discriminate]. unfold context in Hc.
      injection Hc as Ej Ev. apply required_edge in Hx as [Ht He], Hy as [Hu Ha].
      rewrite (H t u e a Ht Hu He Ha Ej Ev),Nat.eqb_refl in Hd. discriminate.
Qed.
Theorem witness A k w : diagnose A k = Some w -> bad A k w.
Proof.
  unfold diagnose. destruct (find _ _) as [[t e]|] eqn:E.
  - intros H. injection H as <-. apply find_some in E as [Ht Hg].
    apply Raw.edges_exact in Ht. apply negb_true_iff in Hg. split; assumption.
  - intro H. apply first_some_yes in H as [[t e] [Hx Hf]]. cbv beta in Hf.
    apply some in Hf as [[u a] [Ef <-]].
    apply find_some in Ef as [Hy Hd]. unfold disagree in Hd. cbn [fst snd] in Hd.
    destruct (key_dec _ _); [|discriminate]. apply negb_true_iff,Nat.eqb_neq in Hd.
    apply required_edge in Hx as [Ht He], Hy as [Hu Ha]. cbn [bad]. tauto.
Qed.
Theorem excludes A k w : bad A k w -> forall d p, waiting d = k -> ~covers_language A d p.
Proof.
  intros H d p <- Hs. apply covers_iff in Hs as [Hs _].
  destruct (control_necessary Hs) as [Hr Hc]. destruct w as [[t e]|[t e] [u a]].
  - destruct H as [Ht E]. rewrite (Hr t e Ht) in E. discriminate.
  - destruct H as (Ht & Hu & He & Ha & E & Hne). apply Hne.
    unfold context in E. injection E as Ej Ev. exact (Hc _ _ _ _ Ht Hu He Ha Ej Ev).
Qed.
End Diagnostics.
