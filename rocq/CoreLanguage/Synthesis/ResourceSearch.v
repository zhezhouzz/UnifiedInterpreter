From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Joint.
Import ListNotations.
Set Implicit Arguments.

Module ResourceSearch.
Import Feedback AxiomAPI AxiomRun AxiomSynthesis Justification AxiomMemory Joint.

(* 联合预算限制私有状态、请求头端口和回复值。每个时机的回复按自动生成的最小类型计数。 *)
Definition pool A := map At (sites A) ++ map Busy (lanes A).
Definition tokens_at g o := nodup Nat.eq_dec (tokens (form (signature_of g o))).
Definition traffic A g := list_sum (map (fun o => length (tokens_at g o)) (sites A)).
Definition footprint g := length (nodup port_dec (ports g)).
Record budget := Budget { memory_cap : nat; port_cap : nat; reply_cap : nat }.
Definition fits A b g := admissible A (pool A) g /\
  size A g <= memory_cap b /\ footprint g <= port_cap b /\ traffic A g <= reply_cap b.
Fixpoint subsets (xs : list port) : list (list port) :=
  match xs with
  | [] => [[]]
  | x::ys => let zs := subsets ys in zs ++ map (cons x) zs
  end.
Lemma subset_ok xs ps : In ps (subsets xs) -> incl ps xs.
Proof.
  induction xs as [|x xs IH] in ps |- *; cbn [subsets]; [intros [<-|[]]; apply incl_refl|].
  intros H o Ho. apply in_app_or in H as [H|H].
  - right; apply (IH _ H o Ho).
  - apply in_map_iff in H as [ys [<- Hy]]. destruct Ho as [<-|Ho]; [now left|].
    right; apply (IH _ Hy o Ho).
Qed.
Definition project xs ps := filter (fun o => if in_dec port_dec o ps then true else false) xs.
Lemma project_in xs ps : In (project xs ps) (subsets xs).
Proof.
  unfold project. induction xs as [|x xs IH]; [now left|]. cbn [subsets filter].
  apply in_or_app. destruct (in_dec _ _ _); [right; now apply in_map|auto].
Qed.
Lemma project_covers xs ps : incl ps xs -> incl ps (project xs ps).
Proof.
  intros H o Ho. apply filter_In; split; [apply H; exact Ho|].
  destruct (in_dec _ _ _); intuition congruence.
Qed.
Lemma project_cost xs ps :
  length (nodup port_dec (project xs ps)) <= length (nodup port_dec ps).
Proof.
  apply NoDup_incl_length; [apply NoDup_nodup|].
  intros x H. apply nodup_In in H. apply filter_In in H as [_ H].
  apply nodup_In. destruct (in_dec _ _ _); [assumption|discriminate].
Qed.
Lemma reply_subset A ds g h : In ds (options A) -> description g = descriptors A (member ds) ->
  valid A h -> exact_wait h (member ds) ->
  forall o, In o (sites A) -> incl (tokens_at g o) (tokens_at h o).
Proof.
  intros Hd Eg [Hh _] Hw o Ho v Hv. unfold tokens_at in *.
  apply nodup_In in Hv. apply nodup_In. unfold signature_of in Hv; rewrite Eg in Hv.
  change (In v (tokens (form (abi A (member ds) o)))) in Hv.
  rewrite format_exact in Hv by assumption.
  apply (values_necessary (AxiomRun.necessary Hh) o v).
  apply replies_exact in Hv as (t & e & Ht & E & Hf & Ev).
  apply replies_exact. exists t,e. unfold feedback in *. now rewrite Hw.
Qed.
Lemma reply_bound A ds g h : In ds (options A) -> description g = descriptors A (member ds) ->
  valid A h -> exact_wait h (member ds) -> traffic A g <= traffic A h.
Proof.
  intros Hd E Hv Hw. pose proof (reply_subset g Hd E Hv Hw) as H.
  unfold traffic. revert H. generalize (sites A) as os. intro os. induction os as [|o os IH]; intro H; [auto|].
  cbn [map list_sum]. apply Nat.add_le_mono.
  - apply NoDup_incl_length; [apply NoDup_nodup|]. apply H; now left.
  - apply IH; intros; apply H; now right.
Qed.
Definition attempt_budget A b ps ds :=
  if length (nodup port_dec ps) <=? port_cap b then
    match attempt A ps (memory_cap b) ds with
    | Some g => if traffic A g <=? reply_cap b then Some g else None
    | None => None
    end
  else None.
Definition compile A b :=
  first_some (fun ps => first_some (attempt_budget A b ps) (options A)) (subsets (pool A)).
Theorem budget_sound A b g : compile A b = Some g -> fits A b g.
Proof.
  intro H. apply first_some_yes in H as [ps [Hps H]].
  apply first_some_yes in H as [ds [Hd H]]. unfold attempt_budget in H.
  destruct (Nat.leb_spec0 (length (nodup port_dec ps)) (port_cap b)); [|discriminate].
  destruct (attempt _ _ _ _) as [h|] eqn:E; [|discriminate].
  destruct (Nat.leb_spec0 (traffic A h) (reply_cap b)); [|discriminate]. injection H as <-.
  destruct (attempt_sound _ _ _ _ Hd E) as [[Ha Hp] Hk].
  destruct (attempt_config _ _ _ _ E) as [_ He]. split.
  - split; [exact Ha|rewrite He; exact (subset_ok _ _ Hps)].
  - split; [exact Hk|]. unfold footprint. rewrite He; auto.
Qed.
Theorem budget_complete A b h : fits A b h -> exists g, compile A b = Some g.
Proof.
  intros [[Hh Hp] [Hk [Hports Htraffic]]].
  destruct (options_complete (proj1 Hh)) as [ds [Hd Hw]].
  set (ps := project (pool A) (ports h)).
  assert (Ha : admissible A ps h) by (split; [assumption|now apply project_covers]).
  destruct (attempt_with_timing Hd Hw Ha Hk) as [g Eg].
  pose proof (proj1 (attempt_config _ _ _ _ Eg)) as He.
  pose proof (reply_bound g Hd He (proj1 Hh) Hw) as Hreply.
  assert (Hsize : length (nodup port_dec ps) <= port_cap b)
    by (eapply Nat.le_trans; [apply project_cost|exact Hports]).
  assert (Hb : attempt_budget A b ps ds = Some g).
  { unfold attempt_budget. rewrite (proj2 (Nat.leb_le _ _) Hsize),Eg.
    rewrite (proj2 (Nat.leb_le _ _) (Nat.le_trans _ _ _ Hreply Htraffic)). reflexivity. }
  unfold compile. destruct (first_some _ _) eqn:F; [eauto|].
  pose proof (first_some_no _ _ F ps (project_in _ _)) as Hnone.
  apply (first_some_no _ _ Hnone) in Hd. congruence.
Qed.
Theorem exact A b : (exists g, compile A b = Some g) <-> exists h, fits A b h.
Proof.
  split; [intros [g H]; exists g; now apply budget_sound|].
  intros [h H]. now apply (budget_complete H).
Qed.
Theorem synthesis A b g : compile A b = Some g ->
  fits A b g /\
  (forall (S : Type) (pi : policy S) n s, launch g pi n s = Raw.reference A pi n s []) /\
  (forall t, launch g script (S (length t)) t = (Stopped,t) <-> legal A t).
Proof.
  intro H; pose proof (budget_sound _ _ H) as Hg. split; [assumption|].
  pose proof (proj1 (proj1 (proj1 (proj1 Hg)))) as Hc. split; [apply Hc|now apply replay].
Qed.
End ResourceSearch.
