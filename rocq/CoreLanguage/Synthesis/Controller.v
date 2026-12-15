From Stdlib Require Import List Bool PeanoNat.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Locality.
Import ListNotations.
Set Implicit Arguments.

Definition bank_dec : forall (a b : bank), {a=b}+{a<>b} := list_eq_dec Nat.eq_dec.
Definition response_dec : forall (a b : option bank), {a=b}+{a<>b}.
Proof. decide equality; apply bank_dec. Defined.
Definition eqv a b := if response_dec a b then true else false.
Lemma eqv_spec a b : eqv a b = true <-> a=b.
Proof. unfold eqv. destruct (response_dec _ _); intuition discriminate. Qed.
Lemma outside A p l t e : ~In e (alphabet A) -> answer A p l t e = None.
Proof.
  intros H. unfold answer,admitted,enabled.
  destruct (in_dec event_dec _ _); [contradiction|reflexivity].
Qed.
Lemma locate {X} (f : X -> bool) xs x : In x xs -> f x = true ->
  exists y, find f xs = Some y /\ In y xs /\ f y = true.
Proof.
  intros Hin Hx. destruct (find f xs) as [y|] eqn:H.
  - exists y; split; [reflexivity|now apply find_some].
  - apply (find_none _ _ H) in Hin. congruence.
Qed.

(* 离线生成每一行的动作许可与成功后状态。行表中没有历史或源程序。 *)
Definition row := (option bank * list (event * option bank))%type.
Definition entry A p l t : row :=
  (observation l p t, map (fun e => (e,answer A p l t e)) (alphabet A)).
Definition matching (k : bank) (r : row) := eqv (fst r) (Some k).
Definition read_row (r : row) e :=
  match find (fun kv => if event_dec (fst kv) e then true else false) (snd r) with
  | None => None
  | Some (_,v) => v
  end.
Definition dispatch (rows : list row) : controller := fun k e =>
  match find (matching k) rows with None => None | Some r => read_row r e end.
Definition sample A p l := reachable A p (cells l).
Definition synthesize A p l := dispatch (map (entry A p l) (sample A p l)).
Lemma entry_correct A p l t e : read_row (entry A p l t) e = answer A p l t e.
Proof.
  unfold read_row,entry; cbn [snd].
  destruct (find _ _) as [[x v]|] eqn:H.
  - apply find_some in H as [Hin He]. apply in_map_iff in Hin as [a [E _]].
    injection E as -> <-. cbn in He. destruct (event_dec x e); [now subst|discriminate].
  - symmetry. apply outside. intro Hin.
    specialize (find_none _ _ H (e,answer A p l t e) (in_map _ _ _ Hin)) as Hbad.
    cbn in Hbad. destruct (event_dec e e); congruence.
Qed.
Theorem consistent_implements A p l : consistent A p l -> implements A p l (synthesize A p l).
Proof.
  intros H t fs Ht Hfs e. unfold observe_step,synthesize,dispatch.
  set (k := key l (storage l t) fs).
  assert (Ho : observation l p t = Some k) by (unfold observation; now rewrite Hfs).
  destruct (reachable_covers (cells l) Ht) as (v & Hv & E).
  assert (Hin : In (entry A p l v) (map (entry A p l) (sample A p l))) by (now apply in_map).
  rewrite (observation_invariant l Ht (reachable_sound _ _ _ _ Hv) E) in Ho.
  destruct (locate (matching k) _ _ Hin (proj2 (eqv_spec _ _) Ho))
    as (r & Hr & Hrow & Hk).
  rewrite Hr. apply in_map_iff in Hrow as [u [<- Hu]]. unfold sample in Hu.
  apply reachable_sound in Hu. rewrite entry_correct. apply H; auto.
  rewrite (observation_invariant l Ht (reachable_sound _ _ _ _ Hv) E),Ho. now apply eqv_spec.
Qed.
Theorem controller_exact A p l : feasible A p l <-> exists f, realizes A p l f.
Proof.
  split.
  - intros [Ht Hc]. exists (synthesize A p l). apply implementation_sufficient; auto.
    now apply consistent_implements.
  - intros [f H]. eapply realizes_feasible; eauto.
Qed.

Definition installed {S} A p l (f : controller) (pi : policy S) n s :=
  interpret (alphabet A) (send l) (observe_step l f) pi n s (storage l []) (start (types l) p).
Lemma interpret_exact {S} A p l f (pi : policy S) n s t fs :
  delivers_all A p l -> implements A p l f -> denotes A p t -> local l p t = Some fs ->
  interpret (alphabet A) (send l) (observe_step l f) pi n s (storage l t) fs =
  reference A p pi n s t.
Proof.
  intros Htot Himpl. revert s t fs; induction n; intros s t fs Ht Hfs; [reflexivity|].
  assert (Hm : candidates (alphabet A) (observe_step l f) (storage l t) fs = menu A p t).
  { unfold candidates,menu. apply filter_ext. intros e.
    rewrite (Himpl t fs Ht Hfs). unfold answer. now destruct (admitted A p t e). }
  cbn [interpret reference]. rewrite Hm. destruct (pi s _) as [| |e s']; try reflexivity.
  rewrite (Himpl t fs Ht Hfs). unfold answer. destruct (admitted A p t e) eqn:H; [|reflexivity].
  apply (admitted_exact e Ht) in H. destruct (Htot _ H) as [gs Hg].
  pose proof Hg as Hs. rewrite local_snoc,Hfs in Hs. cbn [advance] in Hs.
  rewrite Hs. f_equal. now apply IHn.
Qed.
Theorem installed_exact {S} A p l (pi : policy S) n s : feasible A p l ->
  installed A p l (synthesize A p l) pi n s = execute A p pi n s.
Proof.
  intros [Htot Hc]. rewrite execute_exact. eapply interpret_exact; auto using consistent_implements,
    denotes_nil.
Qed.

(* 决策失败时，返回被丢弃的前缀，或一对无法区分的历史与区分它们的动作。 *)
Inductive obstruction :=
| Lost (t : list event)
| Clash (t u : list event) (e : event).
Definition refutes A p l (w : obstruction) :=
  match w with
  | Lost t => denotes A p t /\ local l p t = None
  | Clash t u e => denotes A p t /\ denotes A p u /\
      observation l p t = observation l p u /\ answer A p l t e <> answer A p l u e
  end.
Lemma impossible A p l w : refutes A p l w -> forall f, ~realizes A p l f.
Proof.
  intros H f Hr. apply realizes_feasible in Hr as [Htot Hc].
  destruct w; cbn [refutes] in H.
  - destruct H as [Ht Hnone]. destruct (Htot t Ht); congruence.
  - destruct H as (Ht & Hu & Heq & Hne). apply Hne. auto.
Qed.
Fixpoint first_some {X Y} (f : X -> option Y) xs :=
  match xs with
  | [] => None
  | x :: rest => match f x with Some y => Some y | None => first_some f rest end
  end.
Lemma first_some_yes {X Y} (f : X -> option Y) xs y :
  first_some f xs = Some y -> exists x, In x xs /\ f x = Some y.
Proof.
  induction xs as [|x xs IH]; cbn; [discriminate|]. destruct (f x) eqn:E.
  - intros He. exists x; split; [now left|congruence].
  - intros H; apply IH in H as [z [Hin Hz]]. exists z; auto.
Qed.
Lemma first_some_no {X Y} (f : X -> option Y) xs :
  first_some f xs = None -> forall x, In x xs -> f x = None.
Proof.
  induction xs as [|x xs IH]; cbn; [intros _ a H; contradiction|].
  destruct (f x) eqn:E; [discriminate|intros H a [<-|Hin]; auto].
Qed.
Definition conflict A p l t u :=
  if eqv (observation l p t) (observation l p u)
  then option_map (Clash t u) (find (fun e => negb (eqv (answer A p l t e)
                                                   (answer A p l u e))) (alphabet A))
  else None.
Definition inspect_history A p l ts t :=
  if available (local l p t)
  then first_some (conflict A p l t) ts
  else Some (Lost t).
Definition diagnose A p l :=
  let ts := sample A p l in first_some (inspect_history A p l ts) ts.
Theorem diagnostic_sound A p l w :
  diagnose A p l = Some w -> refutes A p l w.
Proof.
  intro H. apply first_some_yes in H as [t [Ht H]]. unfold sample in Ht. apply reachable_sound in Ht.
  unfold inspect_history in H. destruct (local l p t) eqn:Et; cbn [available] in H.
  - apply first_some_yes in H as [u [Hu H]]. unfold sample in Hu. apply reachable_sound in Hu.
    unfold conflict in H. destruct (eqv _ _) eqn:E; [|discriminate].
    apply eqv_spec in E. destruct (find _ _) eqn:Hf; [|discriminate].
    injection H as <-. apply find_some in Hf as [_ He].
    rewrite negb_true_iff, <- not_true_iff_false, eqv_spec in He. cbn [refutes]. auto.
  - injection H as <-. split; assumption.
Qed.
Theorem diagnostic_complete A p l : diagnose A p l = None -> feasible A p l.
Proof.
  intro H. assert (G : forall t, In t (sample A p l) ->
      (exists fs, local l p t = Some fs) /\ first_some (conflict A p l t) (sample A p l) = None).
  { intros t Ht.
    pose proof (first_some_no _ _ H t Ht) as Hg. unfold inspect_history in Hg.
    destruct (local l p t); [split; eauto|discriminate]. }
  split.
  { intros t Ht. destruct (reachable_covers (cells l) Ht) as (v & Hv & E).
    destruct (proj1 (G _ Hv)) as [fs Hfs].
    destruct (local_invariant l (reachable_sound _ _ _ _ Hv) Ht (eq_sym E) Hfs) as (gs & Hg & _).
    now exists gs. }
  intros t u Ht Hu Ho e.
  destruct (reachable_covers (cells l) Ht) as (v & Hv & Et).
  destruct (reachable_covers (cells l) Hu) as (w & Hw & Eu).
  pose proof (first_some_no _ _ (proj2 (G _ Hv)) w Hw) as He.
  apply reachable_sound in Hv,Hw.
  rewrite (observation_invariant l Ht Hv Et),(observation_invariant l Hu Hw Eu) in Ho.
  rewrite (answer_invariant l e Ht Hv Et),(answer_invariant l e Hu Hw Eu).
  unfold conflict in He. rewrite (proj2 (eqv_spec _ _) Ho) in He.
  destruct (find _ _) eqn:E; [discriminate|].
  destruct (in_dec event_dec e (alphabet A)) as [Hin|Hout].
  - pose proof (find_none _ _ E e Hin) as Hf. now rewrite negb_false_iff,eqv_spec in Hf.
  - now rewrite !outside.
Qed.
Corollary realizability A p l : diagnose A p l = None <-> exists f, realizes A p l f.
Proof.
  split; [intro H; apply controller_exact; now apply diagnostic_complete|].
  intros [f H]. destruct (diagnose A p l) eqn:E; [|reflexivity].
  exfalso. eapply impossible; [apply diagnostic_sound; exact E|exact H].
Qed.
