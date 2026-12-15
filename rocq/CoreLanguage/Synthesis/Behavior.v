From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Private.
Import ListNotations.
Set Implicit Arguments.

(* 对生成器没有语法限制。私有记忆可以是任意有限个可达 bank 值。
   recall 只在规范与审计中重建记忆。实际执行仍使用 launch。 *)
Definition correct A p g :=
  events g = alphabet A /\
  forall (S : Type) (pi : policy S) n s, launch g p pi n s = reference A p pi n s [].
Definition scripts_ok A p g :=
  forall t, launch g p script (S (length t)) t = reference A p script (S (length t)) t [].
Definition access g p t m e :=
  match local (config g) p t with
  | Some fs => observe_step (config g) (decide g) m fs e
  | None => None
  end.
Fixpoint recall_rev g p xs : bank :=
  match xs with
  | [] => initial_state g
  | e::us => match access g p (rev us) (recall_rev g p us) e with
             | Some m => m | None => [] end
  end.
Definition recall g p t := recall_rev g p (rev t).
Lemma recall_snoc g p t e :
  recall g p (t ++ [e]) =
  match access g p t (recall g p t) e with Some m => m | None => [] end.
Proof.
  unfold recall. rewrite rev_app_distr. cbn [rev app recall_rev]. now rewrite rev_involutive.
Qed.
Definition response A p (memory : word -> bank) t e :=
  if admitted A p t e then Some (memory (t ++ [e])) else None.
Definition simulates A p g (memory : word -> bank) :=
  initial_state g = memory [] /\ delivers_all A p (config g) /\
  forall t, denotes A p t -> forall e, access g p t (memory t) e = response A p memory t e.
Definition agrees_after A p g t (fs : fibers (types (config g))) :=
  forall u, interpret (events g) (send (config g)) (observe_step (config g) (decide g))
                      script (S (length u)) u (recall g p t) fs =
            reference A p script (S (length u)) u t.
Arguments agrees_after A p g t fs : clear implicits.
Lemma tested_after A p g t :
  scripts_ok A p g -> denotes A p t ->
  exists fs, local (config g) p t = Some fs /\ agrees_after A p g t fs.
Proof.
  intro H. induction t using rev_ind; intro Ht.
  - exists (start (types (config g)) p); split; [reflexivity|exact H].
  - assert (Hu : denotes A p t) by (apply denotes_snoc in Ht; tauto).
    destruct (IHt Hu) as [fs [Ef Hfs]].
    pose proof (proj2 (admitted_exact x Hu) Ht) as Ha.
    pose proof (Hfs [x]) as E.
    cbn [interpret reference script length] in E. rewrite Ha in E.
    destruct (observe_step _ _ _ _ _) as [m|] eqn:Em; [|discriminate].
    destruct (send _ _ _) as [gs|] eqn:Eg; [|discriminate].
    exists gs; split; [now rewrite local_snoc,Ef|].
    intro u. specialize (Hfs (x::u)).
    cbn [interpret reference script length] in Hfs. rewrite Em,Eg,Ha in Hfs.
    rewrite recall_snoc. unfold access. rewrite Ef,Em.
    assert (inj : forall a b : output, emit x a = emit x b -> a=b).
    { intros [a us] [b vs] H'; now injection H' as -> ->. }
    apply inj. exact Hfs.
Qed.
Theorem behavior_necessary A p g : scripts_ok A p g -> simulates A p g (recall g p).
Proof.
  intro H. split; [reflexivity|]. split.
  - intros t Ht. destruct (tested_after H Ht) as [fs [Ef _]]. eauto.
  - intros t Ht e. destruct (tested_after H Ht) as [fs [Ef Hfs]].
    specialize (Hfs [e]). cbn [interpret reference script length] in Hfs.
    unfold response. rewrite recall_snoc. unfold access; rewrite Ef.
    destruct (admitted _ _ _ _), (observe_step _ _ _ _ _); try reflexivity; try discriminate.
    destruct (send _ _ _); discriminate.
Qed.
Theorem simulation_recall A p g memory :
  simulates A p g memory -> forall t, denotes A p t -> recall g p t = memory t.
Proof.
  intros [Hi [_ Hs]] t. induction t using rev_ind; [intros _; exact Hi|].
  intro Ht. assert (Hp : denotes A p t) by (apply denotes_snoc in Ht; tauto).
  rewrite recall_snoc, (IHt Hp), (Hs t Hp). unfold response.
  now rewrite (proj2 (admitted_exact x Hp) Ht).
Qed.
Theorem behavior_sufficient A p g memory :
  events g = alphabet A -> simulates A p g memory -> correct A p g.
Proof.
  intros Ha [Hi [Htot Hs]]. split; [exact Ha|]. intros X pi n s.
  unfold launch. rewrite Ha,Hi.
  enough (H : forall s t fs, denotes A p t -> local (config g) p t = Some fs ->
     interpret (alphabet A) (send (config g)) (observe_step (config g) (decide g)) pi n s
        (memory t) fs = reference A p pi n s t) by (apply H; [apply denotes_nil|reflexivity]).
  clear s. induction n; intros s t fs Ht Hfs; [reflexivity|].
  pose proof (Hs _ Ht) as Hstep. unfold access in Hstep. rewrite Hfs in Hstep.
  assert (Hm : candidates (alphabet A) (observe_step (config g) (decide g)) (memory t) fs =
               menu A p t).
  { apply filter_ext. intros e; rewrite Hstep. unfold response. now destruct (admitted _ _ _ _). }
  cbn [interpret reference]. rewrite Hm. destruct (pi s _) as [| |e s']; try reflexivity.
  rewrite Hstep. unfold response. destruct (admitted _ _ _ _) eqn:E; [|reflexivity].
  apply (admitted_exact _ Ht) in E. destruct (Htot _ E) as [gs Hg].
  pose proof Hg as Hsend. rewrite local_snoc,Hfs in Hsend. cbn [advance] in Hsend.
  rewrite Hsend. f_equal. now apply IHn.
Qed.
Theorem scripts_complete A p g : events g = alphabet A ->
  (scripts_ok A p g <-> correct A p g).
Proof.
  intro H. split; [intro Hs; eapply behavior_sufficient; [exact H|now apply behavior_necessary]|].
  intros [_ Hpi] t; apply Hpi.
Qed.
Definition private_states A p g := nodup bank_dec (map (recall g p) (domain A p)).
Definition size A p g := length (private_states A p g).
Lemma private_states_spec A p g m :
  In m (private_states A p g) <-> exists t, denotes A p t /\ recall g p t = m.
Proof.
  unfold private_states. rewrite nodup_In,in_map_iff. split.
  - intros [t [<- Ht]]. exists t. now rewrite <- domain_exact.
  - intros [t [Ht <-]]. exists t. now rewrite domain_exact.
Qed.
Definition right_cursor A p (see : observer) g :=
  forall t fs, denotes A p t -> local (config g) p t = Some fs ->
    forall j, In j (lanes A) -> see (position (after p t j)) = see (cursor (fs j)).
Definition contract A p (see : observer) g := correct A p g /\ right_cursor A p see g.
Definition as_plan l := Plan (methods l) (renaming l).
Lemma cursor_test A p see g : delivers_all A p (config g) ->
  (right_cursor A p see g <-> matches_control A p see (as_plan (config g))).
Proof.
  intro H. split.
  - intros Hc t Ht j Hj. destruct (H t Ht) as [fs Hfs]. specialize (Hc t fs Ht Hfs j Hj).
    unfold cursor in Hc. rewrite (local_cursor _ _ _ Hfs),translate_head in Hc. exact Hc.
  - intros Hc t fs Ht Hfs j Hj. unfold cursor.
    rewrite (local_cursor _ _ _ Hfs),translate_head. exact (Hc t Ht j Hj).
Qed.
Lemma snapshot_machine A p see l f :
  faithful A p see l f ->
  let g := Artifact (alphabet A) l (storage l []) f in
  contract A p see g /\ size A p g = length (states A p l).
Proof.
  intros [Hr Ho] g. pose proof (implementation_necessary Hr) as [Htot Hi].
  assert (Hs : simulates A p g (storage l)).
  { split; [reflexivity|]. split; [exact Htot|]. intros t Ht e.
    destruct (Htot t Ht) as [fs Hfs]. unfold access; cbn [g config decide].
    rewrite Hfs. apply (Hi _ _ Ht Hfs). }
  split.
  - split; [exact (@behavior_sufficient A p g _ eq_refl Hs)|].
    intros t fs Ht Hfs j Hj. destruct (covers_traces Hr Ht) as (m & gs & Hd).
    change (local l p t = Some fs) in Hfs. rewrite (drive_local Hd) in Hfs.
    injection Hfs as ->. eapply Ho; eauto.
  - unfold size. apply Nat.le_antisymm; apply NoDup_incl_length; try apply NoDup_nodup.
    + intros m Hm. apply private_states_spec in Hm as [t [Ht <-]].
      rewrite (simulation_recall Hs Ht). apply states_exact; eauto.
    + intros m Hm. apply states_exact in Hm as [t [Ht <-]].
      apply private_states_spec; exists t. split; [assumption|exact (simulation_recall Hs Ht)].
Qed.
