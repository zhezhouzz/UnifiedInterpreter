From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Axiomatic Require Import TraceSemantics.
From UnifiedInterpreter.CoreLanguage.Derived Require Import Soundness Completeness.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Structural.
Import ListNotations.
Set Implicit Arguments.

Definition count_of x := Get (Count x).
Definition occurs x := Le (Lit 1) (count_of x).
Definition opened x := Both x (Except Closing).
Definition ended x := Both x Closing.
Definition capacity x n : rule :=
  (opened x, Le (Plus (Lit 1) (count_of (opened x))) (Plus (Lit n) (count_of (ended x)))).
Definition barrier o x : rule :=
  (x, Le (count_of (phase o false)) (count_of (phase o true))).
Definition capture_at signal writer : rule :=
  (phase signal true, Le (Get (Before (phase signal false) (Count (phase writer false))))
                         (count_of (phase writer true))).
Definition match_value source default target v : rule :=
  (Both target (Carries v), Eq (Get (Latest source default)) (Lit v)).
Definition respects rs t := forall u e w, t = u ++ e::w -> forall r, In r rs -> applies u e r.
Lemma respects_snoc rs t e :
  respects rs (t ++ [e]) <-> respects rs t /\ forall r, In r rs -> applies t e r.
Proof.
  split.
  - intro H; split; [intros u a w ->; apply (H u a (w++[e])); now rewrite <- app_assoc|
                     apply (H t e []); reflexivity].
  - intros [H He] u a w E.
    destruct (snoc_split t e u a w E) as [(-> & -> & _)|[v [Hv _]]]; eauto.
Qed.
Lemma respects_app xs ys t : respects (xs ++ ys) t <-> respects xs t /\ respects ys t.
Proof.
  split.
  - intro H; split; intros u e v E r Hr; apply (H _ _ _ E),in_or_app; auto.
  - intros [H G] u e v E r Hr. apply in_app_iff in Hr as [Hr|Hr]; eauto.
Qed.
Lemma law_partition A t :
  legal A t <-> legal (Theory (alphabet A) []) t /\ respects (laws A) t.
Proof.
  unfold legal,respects; cbn [alphabet laws]. split.
  - intros [Hin [Hnd H]]. split; [split; [auto|split; [auto|]]|].
    + intros u e v E; split; [apply (H _ _ _ E)|intros r Hx; contradiction].
    + intros u e v E; apply (H _ _ _ E).
  - intros [[Hin [Hnd H]] G]. split; [auto|split; [auto|]].
    intros u e v E; split; [apply (H _ _ _ E)|apply G with v; auto].
Qed.

(* A3 的全局先后关系。每个先于信号发起的生产者，必须在信号完成前完成。 *)
Definition earlier_pair x y t :=
  exists u a w, t = u ++ a :: w /\ point a = (y,false) /\ In (x,false) (map point u).
Definition captures signal writer t :=
  forall u e v, t = u ++ e :: v -> point e = (signal,true) ->
    earlier_pair writer signal u -> In (writer,true) (map point u).
Lemma pair_snoc x y t e : earlier_pair x y (t ++ [e]) <->
  earlier_pair x y t \/ (point e = (y,false) /\ In (x,false) (map point t)).
Proof.
  split.
  - intros (u & a & w & E & Ha & Hx).
    destruct (snoc_split t e u a w E) as [(-> & -> & _)|[v [Hv _]]]; [now right|].
    left. exists u,a,v; auto.
  - intros [(u & a & w & -> & H1 & H2)|[He Hx]].
    + exists u,a,(w++[e]); rewrite <- app_assoc; auto.
    + exists t,e,[]; auto.
Qed.
Lemma snapshot_prior x y t :
  1 <= meaning (Before (phase y false) (Count (phase x false))) t <-> earlier_pair x y t.
Proof.
  induction t using rev_ind.
  - split; [cbn; lia|intros ([|a xs] & e & w & H & _); discriminate].
  - rewrite pair_snoc. cbn [meaning]. rewrite cut_snoc.
    destruct (matches (phase y false) x0) eqn:E.
    + apply matches_phase in E. rewrite <- count_positive. split; [auto|].
      intros [(u & a & v & -> & _ & H)|[_ H]]; [|auto].
      apply (proj2 (count_positive x false _)). rewrite map_app; apply in_or_app; auto.
    + assert (Hne : point x0 <> (y,false)) by (rewrite <- matches_phase; congruence).
      split; [intros H; left; now apply IHt|intros [H|[H _]]; [apply IHt; auto|contradiction]].
Qed.
Lemma count_le_one x y t : NoDup (map point t) ->
  meaning (Count (phase x y)) t <= 1.
Proof.
  intro H. cbn [meaning]. remember (filter _ t) as xs eqn:E.
  assert (Hnd : NoDup (map point xs)).
  { subst xs. induction t as [|a t IH]; [constructor|].
    apply NoDup_cons_iff in H as [H1 H2]. cbn [filter].
    destruct (matches _ _); [|auto]. cbn [map]. constructor; [|auto].
    intro Hin. apply in_map_iff in Hin as [e [He Hin]]. apply filter_In in Hin as [Hin _].
    apply H1. rewrite <- He; now apply in_map. }
  assert (Hall : forall e, In e xs -> point e = (x,y)).
  { intros e Hin. rewrite E in Hin. apply filter_In in Hin as [_ Hm]. now apply matches_phase. }
  rewrite <- (length_map point xs). apply (NoDup_incl_length Hnd (l':=[(x,y)])).
  intros z Hz. apply in_map_iff in Hz as [e [<- He]]. now left; symmetry; apply Hall.
Qed.
Lemma snapshot_bound x y t : NoDup (map point t) ->
  meaning (Before (phase y false) (Count (phase x false))) t <= 1.
Proof.
  induction t using rev_ind; intro H; [cbn; lia|].
  rewrite map_app in H. apply NoDup_app_remove_r in H.
  cbn [meaning]. rewrite cut_snoc. destruct (matches _ _); [now apply count_le_one|now apply IHt].
Qed.
Theorem capture_exact s x t : NoDup (map point t) ->
  (respects [capture_at s x] t <-> captures s x t).
Proof.
  intro Hnd; split.
  - intros H u e v E Hp Hpair. specialize (H _ _ _ E _ (or_introl eq_refl)).
    unfold applies,capture_at in H; cbn [fst snd] in H. apply matches_phase in Hp.
    specialize (H Hp). cbn [holds eval count_of] in H. apply Nat.leb_le in H.
    apply count_positive. eapply Nat.le_trans; [apply snapshot_prior; exact Hpair|exact H].
  - intros H u e v E r [<-|[]] He. apply matches_phase in He.
    change (Nat.leb (meaning (Before (phase s false) (Count (phase x false))) u)
            (meaning (Count (phase x true)) u) = true).
    apply Nat.leb_le. destruct (Nat.leb_spec0 1 (meaning (Before (phase s false) (Count (phase x false))) u)).
    + eapply Nat.le_trans; [apply snapshot_bound|apply count_positive,H with e v; auto; now apply snapshot_prior].
      rewrite E,map_app in Hnd. now apply NoDup_app_remove_r in Hnd.
    + lia.
Qed.
