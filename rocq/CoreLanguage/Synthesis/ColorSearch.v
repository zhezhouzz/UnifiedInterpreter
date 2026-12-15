From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Symmetry.
Import ListNotations.
Set Implicit Arguments.

Module ColorSearch.
Import Coloring Constraints.
Definition within_budget k (xs : assignment) :=
  forall t i, find_color xs t = Some i -> i < k.
Lemma insert_budget k xs t i :
  within_budget k xs -> i < k -> within_budget k ((t,i)::xs).
Proof.
  intros Hb Hi u j E. cbn [find_color] in E.
  destruct (word_dec u t); [congruence|eauto].
Qed.
Lemma insert_extends (c : memory) xs t :
  extends c xs -> extends c ((t,c t)::xs).
Proof.
  intros H u i E. cbn [find_color] in E.
  destruct (word_dec u t); [congruence|eauto].
Qed.
Fixpoint color (k : nat) (rs : list clause) (ts : list word) (xs : assignment) :=
  match ts with
  | [] => if forallb (check_clause (read xs)) rs then Some xs else None
  | t :: us =>
    first_some (fun i =>
      let ys := (t,i)::xs in
      if forallb (possible_clause ys) rs then color k rs us ys else None) (Symmetry.palette k xs)
  end.
Theorem color_sound k rs ts xs result :
  within_budget k xs -> color k rs ts xs = Some result ->
  within_budget k result /\ satisfies (read result) rs.
Proof.
  revert xs. induction ts as [|t us IH]; intros xs Hb H; cbn [color] in H.
  - destruct (forallb _ _) eqn:E; [|discriminate].
    injection H as <-. split; [exact Hb|now apply check_iff].
  - apply first_some_yes in H as [i [Hi H]]. apply Symmetry.palette_bound in Hi.
    destruct (forallb _ _) eqn:E; [|discriminate].
    eapply IH; [|eassumption]. apply insert_budget; [assumption|lia].
Qed.
Lemma inputs_only A p l (c d : memory) :
  (forall t, denotes A p t -> c t = d t) ->
  Coloring.closed A p l c -> Coloring.closed A p l d.
Proof.
  intros E H. rewrite closed_iff in H |- *. intros t u Ht Hu Ec Ev e.
  rewrite <- (E _ Ht),<- (E _ Hu) in Ec. destruct (H t u Ht Hu Ec Ev e) as [He Hn].
  split; [assumption|]. intro Ha. specialize (Hn Ha).
  rewrite <- (E (t++[e])),<- (E (u++[e])); [assumption| |].
  - apply (admitted_exact _ Hu). now rewrite <- He.
  - now apply (admitted_exact _ Ht).
Qed.
Theorem generic_complete (ok : word -> Prop) k c rs ts xs :
  (forall t, ok t -> c t < k) -> satisfies c rs ->
  (forall d, (forall t, ok t -> c t = d t) -> satisfies d rs) ->
  (forall t, In t ts -> ok t) ->
  (forall t, ok t -> In t ts \/ find_color xs t = Some (c t)) ->
  extends c xs ->
  exists result, color k rs ts xs = Some result.
Proof.
  revert c xs. induction ts as [|t us IH]; intros c xs Hb Hc Hinput Hv Hall Hxs; cbn [color].
  - assert (E : forall t, ok t -> c t = read xs t).
    { intros u Hu. destruct (Hall _ Hu) as [[]|He]. unfold read. now rewrite He. }
    rewrite (proj2 (check_iff _ _) (Hinput _ E)).
    eauto.
  - destruct (first_some _ _) as [ys|] eqn:F; [eauto|].
    destruct (@Symmetry.available ok k c rs xs t Hb Hc Hinput Hxs (Hv _ (or_introl eq_refl)))
      as [d [Hdb [Hdc [Hdx [Hin Hdinput]]]]].
    pose proof (first_some_no _ _ F _ Hin) as find_none_color.
    pose proof (insert_extends t Hdx) as Hext.
    cbv beta zeta in find_none_color.
    rewrite (extend_possible Hext Hdc) in find_none_color.
    assert (Hu : forall x, In x us -> ok x) by (intros; apply Hv; now right).
    assert (Hcover : forall x, ok x -> In x us \/ find_color ((t,d t)::xs) x = Some (d x)).
    { intros x Hx. cbn [find_color]. destruct (word_dec x t) as [->|Hne]; [now right|].
      destruct (Hall _ Hx) as [[H|H]|H]; [congruence|auto|].
      right; now rewrite (Hdx x _ H). }
    destruct (IH d _ Hdb Hdc Hdinput Hu Hcover Hext) as [a Hres].
    change (color k rs us ((t,d t)::xs) = None) in find_none_color.
    congruence.
Qed.
Theorem color_complete A p l k c ts xs :
  bounded A p k c -> Coloring.closed A p l c ->
  (forall t, In t ts -> denotes A p t) ->
  (forall t, denotes A p t -> In t ts \/ find_color xs t = Some (c t)) ->
  extends c xs ->
  exists result, color k (extract_constraints A p l) ts xs = Some result.
Proof.
  intros Hb Hc. apply (@generic_complete (denotes A p) k c _ ts xs Hb).
  - now apply Constraints.exact.
  - intros d E. apply Constraints.exact. exact (@inputs_only A p l c d E Hc).
Qed.
Definition coloring A p l k :=
  if accepts_all A p l then color k (extract_constraints A p l) (domain A p) [] else None.
Theorem coloring_sound A p l k xs :
  coloring A p l k = Some xs -> legal_coloring A p l k (read xs).
Proof.
  unfold coloring. destruct (accepts_all _ _ _) eqn:E; [|discriminate].
  intro H. split; [now apply accepts_exact|].
  pose proof H as Hk. destruct k.
  { unfold domain in Hk. destruct (length (alphabet A)); discriminate. }
  apply color_sound in H; [|intros t i Hx; discriminate].
  destruct H as [Hb Hc]. split; [|now apply Constraints.exact].
  intros t Ht; unfold read. destruct (find_color _ _) eqn:Ef; [eauto|lia].
Qed.
Theorem coloring_complete A p l k c :
  legal_coloring A p l k c -> exists xs, coloring A p l k = Some xs.
Proof.
  intros [Htot [Hb Hc]]. unfold coloring. rewrite (proj2 (accepts_exact _ _ _) Htot).
  eapply color_complete; [exact Hb|exact Hc| | |].
  - intros t H. now apply domain_exact.
  - intros t H; left. now apply domain_exact.
  - intros t i H; discriminate.
Qed.
Theorem decide_minimum A p l k :
  (exists xs, coloring A p l k = Some xs) <->
  (exists g, config g = l /\ correct A p g /\ size A p g <= k).
Proof.
  rewrite <- fixed_layout. split.
  - intros [xs H]; exists (read xs). now apply coloring_sound.
  - intros [c H]. now apply (coloring_complete H).
Qed.
End ColorSearch.
