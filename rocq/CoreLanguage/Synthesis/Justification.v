From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export AxiomSynthesis Semantic.
Import ListNotations.
Set Implicit Arguments.

Module Justification.
Import Feedback AxiomAPI AxiomRun AxiomSynthesis LocalCode.

(* 每个可见的请求位置必须有同一局部回复记录下的实际请求作为依据。
   即使当前受全局约束阻止，这个位置仍然可以有依据。 *)
Definition justified A k p :=
  forall t, legal A t -> forall j i, position (body p k t j) = Some i ->
    In ((j,received k t j),i) (requirements A k).
Lemma lookup_in ds u i : lookup ds u = Some i -> In (u,i) ds.
Proof.
  induction ds as [|[x v] ds IH]; [discriminate|]. cbn [lookup].
  destruct (key_dec u x) as [->|]; [intros E; injection E as <-; now left|intros E; right; apply IH,E].
Qed.
Theorem generated A k : coherent A k -> justified A k (build A k).
Proof.
  intros H t Ht j i E. unfold build in E. rewrite (branch_exact _ H Ht) in E.
  destruct (Raw.bound _ - _) as [|n]; [discriminate|].
  cbn [LocalCode.compile] in E. destruct (lookup _ _) eqn:El; [|discriminate].
  injection E as ->. now apply lookup_in.
Qed.
Lemma justified_position A k p : supports A k p -> justified A k p ->
  forall t j i, legal A t ->
    (position (body p k t j) = Some i <-> In ((j,received k t j),i) (requirements A k)).
Proof.
  intros H Hjust t j i Ht. split; [apply Hjust; assumption|].
  intro Hin. apply requests_exact in Hin as (u & e & Hu & He & E & <-).
  unfold context in E. injection E as Ej Ev.
  pose proof (proj2 (H u e Hu) He) as Ep. unfold body in *. now rewrite Ev,Ej in Ep.
Qed.
Definition required A k t j i :=
  In ((j,received k t j),i) (requirements A k).
Lemma agrees_on A k h :
  (forall o, k o = h o) -> forall t j i, required A k t j i <-> required A h t j i.
Proof.
  intros H t j i. unfold required. rewrite !requests_exact.
  assert (Eq : forall x e, context k x e = context h x e).
  { intros x e. unfold context; now rewrite (@equivalent_received k h H). }
  assert (Er : forall e, requires k e = requires h e) by (intro; unfold requires; now rewrite H).
  setoid_rewrite Eq. setoid_rewrite Er. now rewrite (@equivalent_received k h H).
Qed.
Lemma justified_change A k h p :
  (forall o, k o = h o) -> justified A k p -> justified A h p.
Proof.
  intros H Hk t Ht j i Ep. apply (proj1 (@agrees_on A k h H t j i)).
  apply Hk; [assumption|]. unfold body. now rewrite (@equivalent_received k h H).
Qed.
Definition faithful A g :=
  valid A g /\ justified A (waiting (signature_of g)) (branches g).
Theorem installation A ds : In ds (options A) -> faithful A (install A (member ds)).
Proof.
  intro Hin. destruct (options_valid _ _ Hin) as [Hp Hd].
  split; [now apply valid_install|].
  apply (@justified_change _ (member ds) _ _ (fun o => eq_sym (wait_for Hp o))).
  apply generated. now apply Diagnostics.diagnosis_exact in Hd.
Qed.
Definition visibility d p t ps := observe ps (frame d p t).
Lemma same_held k h : (forall o, k o = h o) -> forall t j, held k t j = held h t j.
Proof.
  intros E t j. unfold held. generalize (@None slot). induction t as [|x t IH]; [reflexivity|].
  intro a. cbn [fold_left]. rewrite (IH _). f_equal. unfold step_lock,update; now rewrite E.
Qed.
Lemma same_header A p d q d' :
  supports A (waiting d) p -> supports A (waiting d') q ->
  justified A (waiting d) p -> justified A (waiting d') q ->
  (forall o, waiting d o = waiting d' o) ->
  forall t j, legal A t -> header (frame d p t j) = header (frame d' q t j).
Proof.
  intros Hp Hq Jp Jq E t j Ht.
  assert (He : forall i, position (body p (waiting d) t j) = Some i <->
                          position (body q (waiting d') t j) = Some i).
  { intro i. rewrite (justified_position Hp Jp j i Ht),(justified_position Hq Jq j i Ht).
    exact (@agrees_on A (waiting d) (waiting d') E t j i). }
  unfold header,frame; cbn [fst snd]. rewrite (@same_held _ _ E).
  destruct (held _ _ _); [reflexivity|]. rewrite !translate_head.
  destruct (position (body p _ _ _)) as [i|] eqn:Ei.
  - symmetry; apply He; reflexivity.
  - destruct (position (body q _ _ _)) as [i|]; [specialize (He i); intuition discriminate|reflexivity].
Qed.
Definition view g t := visibility (signature_of g) (branches g) t (AxiomRun.ports g).
Lemma transport A g h : faithful A g -> faithful A h ->
  (forall o, waiting (signature_of g) o = waiting (signature_of h) o) ->
  incl (AxiomRun.ports g) (AxiomRun.ports h) ->
  forall t u, legal A t -> legal A u -> view h t = view h u -> view g t = view g u.
Proof.
  intros [[Hg _] Jg] [[Hh _] Jh] E Hsub t u Ht Hu Ho.
  apply necessary,covers_iff in Hg as [Hg _],Hh as [Hh _].
  pose proof (same_header Hg Hh Jg Jh E) as H.
  unfold view,visibility,observe in *. apply map_ext_in. intros x Hx.
  pose proof (ext_in_map Ho _ (Hsub _ Hx)) as Eq.
  destruct x; cbn [measure] in *; now rewrite (H t _ Ht),(H u _ Hu).
Qed.
End Justification.
