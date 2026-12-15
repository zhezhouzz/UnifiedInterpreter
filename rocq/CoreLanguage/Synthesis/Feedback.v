From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.Base Require Import Free.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Raw.
Import ListNotations.
Set Implicit Arguments.

Module Feedback.
Definition delay := slot -> bool.
Definition waiting (d : signature) : delay :=
  fun o => match boundary (d o) with Await => true | _ => false end.
Definition feedback (k : delay) e := Bool.eqb (finish e) (k (owner e)).
Definition requires (k : delay) e := negb (finish e) || k (owner e).
Definition gate (k : delay) (held : option slot) e :=
  if finish e then
    if k (owner e) then match held with None => false | Some o => same (owner e) o end
    else true
  else match held with None => true | Some _ => false end.
Definition update (k : delay) (held : option slot) e :=
  if finish e then (if k (owner e) then None else held)
  else (if k (owner e) then Some (owner e) else None).
Definition step_lock k j h e :=
  if Nat.eqb (lane (owner e)) j then update k h e else h.
Definition held k t j := fold_left (step_lock k j) t None.
Definition informs k j e := Nat.eqb (lane (owner e)) j && feedback k e.
Definition received k t j := map payload (filter (informs k j) t).
Definition follow (c : code) (xs : list nat) := fold_left resume xs c.
Definition body (p : program) k t j := follow (p j) (received k t j).
Definition compatible k p t e :=
  let o := owner e in
  gate k (held k t (lane o)) e = true /\
  (requires k e = true -> position (body p k t (lane o)) = Some (site o)).
Definition supports A k p :=
  forall t e, legal A (t++[e]) -> compatible k p t e.
Definition ready A k :=
  forall t e, legal A (t++[e]) -> gate k (held k t (lane (owner e))) e = true.
Definition coherent A k :=
  forall t u e a, legal A (t++[e]) -> legal A (u++[a]) ->
    requires k e = true -> requires k a = true ->
    lane (owner e) = lane (owner a) ->
    received k t (lane (owner e)) = received k u (lane (owner a)) ->
    site (owner e) = site (owner a).
Theorem control_necessary A k p : supports A k p -> ready A k /\ coherent A k.
Proof.
  intro H. split; [intros t e Ht; apply (H _ _ Ht)|].
  intros t u e a Ht Hu He Ha Hj Hv.
  pose proof (proj2 (H _ _ Ht) He) as E. pose proof (proj2 (H _ _ Hu) Ha) as F.
  unfold body in E,F. rewrite Hv,Hj in E. congruence.
Qed.

(* 每条分支的控制只读该分支已经收到的回复。发起并挂起后仍保留原请求。 *)
Definition thread d := (option slot * branch d)%type.
Definition pool d := nat -> thread d.
Definition boot d (p : program) : pool d := fun j => (None,translate d j (p j)).
Definition send_value {d X} (r : request d X) (next : X -> branch d) v :=
  match r in request _ T return (T -> branch d) -> option (branch d) with
  | Ask o => fun k => option_map k (encode (form (d o)) v)
  end next.
Definition resume_request {d} (b : branch d) v :=
  match b with
  | Free.Return _ => None
  | Trigger r k => send_value r k v
  end.
Definition agrees {d} (b : branch d) e :=
  if requires (waiting d) e then active (head_of (Ready b)) (site (owner e)) else true.
Definition advance {d} (f : thread d) e : option (thread d) :=
  let k := waiting d in
  let '(h,b) := f in
  if gate k h e && agrees b e then
    option_map (pair (update k h e))
        (if feedback k e then resume_request b (payload e) else Some b)
  else None.
Definition commit {d} (fs : pool d) e :=
  let j := lane (owner e) in
  option_map (replace fs j) (advance (fs j) e).
Definition enough A d :=
  forall t e, legal A (t++[e]) -> feedback (waiting d) e = true ->
    covers (form (d (owner e))) (payload e).
Definition frame d p t j : thread d :=
  (held (waiting d) t j,translate d j (body p (waiting d) t j)).
Definition aligned d p t (fs : pool d) := forall j, fs j = frame d p t j.
Arguments aligned d p t fs : clear implicits.
Lemma feedback_requires k e : feedback k e = true -> requires k e = true.
Proof. unfold feedback,requires. destruct (finish e), (k (owner e)); intuition discriminate. Qed.
Lemma active_exact h i : active h i = true <-> h = Some i.
Proof.
  destruct h; cbn [active]; [rewrite Nat.eqb_eq|]; intuition congruence.
Qed.
Lemma responds d c j e :
  position c = Some (site (owner e)) -> j=lane (owner e) ->
  (exists b, resume_request (translate d j c) (payload e) = Some b) ->
  covers (form (d (owner e))) (payload e) /\
  resume_request (translate d j c) (payload e) =
    Some (translate d j (resume c (payload e))).
Proof.
  destruct e as [[a i] f v],c as [|r next]; [discriminate|].
  cbn [owner lane site payload position]. intros E -> [b H]. injection E as ->.
  cbn [translate resume_request send_value resume] in *.
  destruct (encode _ _) as [x|] eqn:Ex; [|discriminate].
  split; [eapply encoded; eassumption|].
  cbn [option_map].
  destruct (codec _ _ (encoded _ _ Ex)) as [y [Ey Ev]]. rewrite Ex in Ey. injection Ey as <-.
  now rewrite Ev.
Qed.
Lemma can_respond d c j e : position c = Some (site (owner e)) -> j=lane (owner e) ->
  covers (form (d (owner e))) (payload e) ->
  resume_request (translate d j c) (payload e) =
    Some (translate d j (resume c (payload e))).
Proof.
  destruct e as [[a i] f v],c as [|r next]; [discriminate|].
  cbn [owner lane site payload position]. intros E -> H. injection E as ->.
  destruct (codec _ _ H) as [x [Ex Ev]]. cbn [translate resume_request send_value resume].
  rewrite Ex; cbn [option_map]. now rewrite Ev.
Qed.
Lemma frame_other d p t j e : lane (owner e) <> j -> frame d p (t++[e]) j = frame d p t j.
Proof.
  intro Hj. unfold frame,held,body,received. rewrite filter_app,fold_left_app.
  cbn [filter fold_left]. unfold step_lock,informs. now rewrite (proj2 (Nat.eqb_neq _ _) Hj),app_nil_r.
Qed.
Lemma frame_here d p t e :
  let j := lane (owner e) in let k := waiting d in
  let c := body p k t j in
  frame d p (t++[e]) j =
  (update k (held k t j) e,
   if feedback k e then translate d j (resume c (payload e)) else translate d j c).
Proof.
  cbv zeta. unfold frame,held,body,received,follow. rewrite filter_app,fold_left_app,map_app,fold_left_app.
  cbn [filter fold_left]. unfold step_lock,informs.
  rewrite Nat.eqb_refl; cbn [andb]. now destruct (feedback _ _).
Qed.
Definition legal_step d p t e :=
  compatible (waiting d) p t e /\
  (feedback (waiting d) e = true -> covers (form (d (owner e))) (payload e)).
Theorem advance_exact d p t e b :
  let j := lane (owner e) in
  advance (frame d p t j) e = Some b <->
  legal_step d p t e /\ b = frame d p (t++[e]) j.
Proof.
  cbv zeta. rewrite frame_here.
  unfold advance,legal_step,compatible,frame,agrees. cbn [fst snd].
  rewrite translate_head. set (k := waiting d). set (j := lane (owner e)).
  set (c := body p k t j).
  assert (H : (gate k (held k t j) e &&
          (if requires k e then active (position c) (site (owner e)) else true)) = true <->
          gate k (held k t j) e = true /\
          (requires k e = true -> position c = Some (site (owner e)))).
  { rewrite andb_true_iff. destruct (requires k e); [rewrite active_exact|]; intuition discriminate. }
  destruct (_ && _) eqn:E; [|intuition discriminate].
  destruct (proj1 H eq_refl) as [Hg Ha]. destruct (feedback k e) eqn:Ef.
  - specialize (Ha (feedback_requires _ _ Ef)). split.
    + destruct (resume_request _ _) as [br|] eqn:Er; [|discriminate].
      destruct (@responds d c j e Ha eq_refl (ex_intro _ br Er)) as [Hcov Hr].
      rewrite Er in Hr. injection Hr as ->. intro Eb. injection Eb as <-. auto.
    + intros [[_ Hcov] ->]. rewrite (@can_respond d c j e Ha eq_refl (Hcov eq_refl)).
      reflexivity.
  - split; [intro Eb; injection Eb as <-; intuition discriminate|intros [_ ->]; reflexivity].
Qed.
Theorem commits d p t fs e :
  aligned d p t fs -> (legal_step d p t e <-> exists gs, commit fs e = Some gs).
Proof.
  intro H. unfold commit. rewrite H. split.
  - intro Hs. rewrite (proj2 (@advance_exact d p t e _) (conj Hs eq_refl)). eexists; reflexivity.
  - intros [gs E]. destruct (advance _ _) eqn:Ex; [|discriminate].
    apply advance_exact in Ex; tauto.
Qed.
Theorem commit_aligned d p t fs e gs :
  aligned d p t fs -> commit fs e = Some gs -> aligned d p (t++[e]) gs.
Proof.
  intros H. unfold commit. rewrite H. destruct (advance _ _) eqn:E; [|discriminate].
  apply advance_exact in E as [_ ->]. intro Eg; injection Eg as <-.
  intro j. unfold replace. destruct (Nat.eqb_spec (lane (owner e)) j) as [<-|Hne];
    [reflexivity|now rewrite frame_other,H].
Qed.
Inductive reachable d p : word -> pool d -> Prop :=
| Begin : @reachable d p [] (boot d p)
| More t fs e gs : @reachable d p t fs -> commit fs e = Some gs -> @reachable d p (t++[e]) gs.
Arguments reachable d p t fs : clear implicits.
Definition covers_language A d p := forall t, legal A t -> exists fs, reachable d p t fs.
Lemma reachable_aligned d p t fs : reachable d p t fs -> aligned d p t fs.
Proof.
  intro H; induction H; [intro; reflexivity|]. eapply commit_aligned; eassumption.
Qed.
Theorem covers_iff A d p :
  covers_language A d p <-> supports A (waiting d) p /\ enough A d.
Proof.
  split.
  - intro H. assert (Hall : forall t e, legal A (t++[e]) -> legal_step d p t e).
    { intros t e Ht. destruct (H _ Ht) as [gs Hg]. remember (t++[e]) as xs eqn:E.
      destruct Hg as [|u fs a gs Hf Hc].
      - destruct t; discriminate.
      - apply app_inj_tail in E as [-> ->].
        apply (proj2 (commits _ (reachable_aligned Hf))). eauto. }
    split; intros t e Ht; apply (Hall _ _ Ht).
  - intros [Hs He] t Ht. induction t using rev_ind.
    + eexists; constructor.
    + destruct (IHt (proj1 (proj1 (legal_snoc _ _ _) Ht))) as [fs Hf].
      destruct (proj1 (commits x (reachable_aligned Hf)) (conj (Hs _ _ Ht) (He _ _ Ht))) as [gs Hg].
      exists gs; eapply More; eassumption.
Qed.
End Feedback.
