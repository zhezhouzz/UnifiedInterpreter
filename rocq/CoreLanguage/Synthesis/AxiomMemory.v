From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Justification.
Import ListNotations.
Set Implicit Arguments.

Module AxiomMemory.
Import Feedback AxiomAPI AxiomRun AxiomSynthesis Justification.
Definition access g t m e := inspect g (m ++ view g t) e.
Fixpoint reverse_state g xs : bank :=
  match xs with
  | [] => initial g
  | e::us => match access g (rev us) (reverse_state g us) e with
             | Some m => m | None => [] end
  end.
Definition memory g t := reverse_state g (rev t).
Lemma memory_snoc g t e :
  memory g (t++[e]) =
  match access g t (memory g t) e with Some m => m | None => [] end.
Proof.
  unfold memory. rewrite rev_app_distr. cbn [rev app reverse_state]. now rewrite rev_involutive.
Qed.
Definition answer A (m : word -> bank) t e :=
  if Raw.permit A t e then Some (m (t++[e])) else None.
Definition simulates A g m :=
  initial g = m [] /\ covers_language A (signature_of g) (branches g) /\
  forall t, legal A t -> forall e, access g t (m t) e = answer A m t e.
Lemma observe_aligned g t fs m :
  aligned (signature_of g) (branches g) t fs ->
  forall e, test g m fs e = access g t m e.
Proof.
  intros H e. unfold test,access,view,visibility,observe. f_equal; f_equal.
  apply map_ext; intros [j|o]; cbn [measure]; now rewrite H.
Qed.
Lemma reachable_tests A g t : correct A g -> legal A t ->
  exists fs, aligned (signature_of g) (branches g) t fs /\
    forall u, run g script (S (length u)) u (memory g t) fs =
              Raw.reference A script (S (length u)) u t.
Proof.
  intros [_ Hpi]. induction t using rev_ind; intro Ht.
  - exists (boot (signature_of g) (branches g)).
    split; [intro; reflexivity|intro u; exact (Hpi _ script _ u)].
  - assert (Hu : legal A t) by (apply legal_snoc in Ht; tauto).
    destruct (IHt Hu) as [fs [Ha Hfs]].
    pose proof (proj2 (Raw.permit_exact x Hu) Ht) as Hx.
    pose proof (Hfs [x]) as E. cbn [run Raw.reference script length] in E.
    rewrite Hx in E. destruct (test _ _ _ _) as [m|] eqn:Em; [|discriminate].
    destruct (commit _ _) as [gs|] eqn:Eg; [|discriminate].
    exists gs; split; [eapply commit_aligned; eassumption|].
    intro u; specialize (Hfs (x::u)). cbn [run Raw.reference script length] in Hfs.
    rewrite Hx,Em,Eg in Hfs. rewrite memory_snoc, <- (observe_aligned _ _ Ha),Em.
    assert (Hinj : forall a b, emit x a = emit x b -> a=b).
    { intros [a us] [b vs] E'; now injection E' as -> ->. }
    apply Hinj. exact Hfs.
Qed.
Theorem necessary A g : correct A g -> simulates A g (memory g).
Proof.
  intro H. split; [reflexivity|]. split; [exact (AxiomRun.necessary H)|].
  intros t Ht e. destruct (reachable_tests H Ht) as [fs [Ha Hfs]].
  specialize (Hfs [e]). cbn [run Raw.reference script length] in Hfs.
  unfold answer. rewrite memory_snoc, <- (observe_aligned _ _ Ha).
  destruct (Raw.permit _ _ _), (test _ _ _ _); try reflexivity; try discriminate.
  destruct (commit _ _); discriminate.
Qed.
Theorem sufficient A g m : events g = alphabet A -> simulates A g m -> correct A g.
Proof.
  intros He [Hi [Hd Hm]]. apply covers_iff in Hd as [Hs Hc]. split; [exact He|].
  intros X pi n s. unfold launch. rewrite Hi.
  enough (H : forall s t fs, legal A t -> aligned (signature_of g) (branches g) t fs ->
       run g pi n s (m t) fs = Raw.reference A pi n s t).
  { apply H; [apply empty_legal|intro; reflexivity]. }
  clear s; induction n; intros s t fs Ht Ha; [reflexivity|].
  assert (Hstep : forall e, test g (m t) fs e = answer A m t e).
  { intro e. rewrite (observe_aligned _ _ Ha). apply Hm; assumption. }
  assert (Hmenu : filter (fun e => available (test g (m t) fs e)) (events g) = Raw.menu A t).
  { rewrite He. apply filter_ext. intro e; rewrite Hstep. unfold answer. now destruct (Raw.permit _ _ _). }
  cbn [run Raw.reference]. rewrite Hmenu. destruct (pi s _) as [| |e u]; try reflexivity.
  rewrite Hstep. unfold answer. destruct (Raw.permit _ _ _) eqn:E; [|reflexivity].
  apply (Raw.permit_exact _ Ht) in E.
  destruct (proj1 (commits e Ha) (conj (Hs _ _ E) (Hc _ _ E))) as [gs Eg].
  rewrite Eg; f_equal. apply IHn; [exact E|eapply commit_aligned; eassumption].
Qed.
Lemma memory_exact A g m : simulates A g m -> forall t, legal A t -> memory g t = m t.
Proof.
  intros [Hi [_ Hs]] t. induction t using rev_ind; intro Ht; [exact Hi|].
  assert (Hu : legal A t) by (apply legal_snoc in Ht; tauto).
  rewrite memory_snoc, (IHt Hu), (Hs _ Hu). unfold answer.
  now rewrite (proj2 (Raw.permit_exact x Hu) Ht).
Qed.
Definition states A g := nodup bank_dec (map (memory g) (Raw.histories A)).
Definition size A g := length (states A g).
Lemma members A g m : In m (states A g) <-> exists t, legal A t /\ memory g t = m.
Proof.
  unfold states. rewrite nodup_In,in_map_iff. split.
  - intros [t [<- Ht]]. exists t; now rewrite <- Raw.histories_exact.
  - intros [t [Ht <-]]. exists t; now rewrite Raw.histories_exact.
Qed.
Lemma limits A g : 1 <= size A g <= length (Raw.histories A).
Proof.
  unfold size. split.
  - assert (H : In (memory g []) (states A g))
      by (apply members; exists []; split; [apply empty_legal|reflexivity]).
    destruct (states _ _); [contradiction|cbn; lia].
  - rewrite <- (length_map (memory g) (Raw.histories A)).
    apply NoDup_incl_length; [apply NoDup_nodup|]. intros m H; now apply nodup_In in H.
Qed.
End AxiomMemory.
