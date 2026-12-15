From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Canonical.
Import ListNotations.
Set Implicit Arguments.

(* 每个位置分别枚举可达载荷到代表值的映射，以及可用的回复时机。
   映射的像集决定生成的回复类型。 *)
Fixpoint vectors (choices : list nat) n : list (list nat) :=
  match n with
  | 0 => [[]]
  | S k => let rest := vectors choices k in
           flat_map (fun v => map (cons v) rest) choices
  end.
Lemma vectors_spec vs n ws :
  In ws (vectors vs n) <-> length ws = n /\ incl ws vs.
Proof.
  revert ws. induction n; intros ws; cbn [vectors].
  - destruct ws; cbn; [|intuition discriminate].
    split; [intros _; split; [reflexivity|intros v H; contradiction]|auto].
  - rewrite in_flat_map. split.
    + intros [x [H Hmap]]. apply in_map_iff in Hmap as [xs [<- Hxs]].
      apply IHn in Hxs as [Hlen Hsub]. split; [cbn; congruence|].
      intros y [<-|Hin]; auto.
    + destruct ws as [|x xs]; [intros [H _]; discriminate|].
      intros [Hlen Hsub]. exists x; split; [apply Hsub; now left|].
      apply in_map, IHn. split; [now injection Hlen|].
      intros y Hy. apply Hsub; now right.
Qed.
Definition timings A o := if has_end A o then [Await;Split] else [Atomic].
Definition routes (o : slot) (vs ws : list nat) :=
  List.combine (map (issue o) vs) ws.
Definition extend_plan o vs ws k a :=
  Plan ((o, Desc (choose (nodup Nat.eq_dec ws)) k) :: api a) (routes o vs ws ++ routing a).
Fixpoint designs A ts os : list plan :=
  match os with
  | [] => [Plan [] []]
  | o :: rest =>
      let vs := values_from ts o in
      let tails := designs A ts rest in
      flat_map (fun ws => flat_map (fun k => map (extend_plan o vs ws k) tails)
                  (timings A o)) (vectors vs (length vs))
  end.
Definition plans A p := direct A p :: designs A (reachable A p []) (sites A).
Inductive describes A p : list slot -> plan -> Prop :=
| PNil : describes A p [] (Plan [] [])
| PCons o os ws k a :
    length ws = length (values A p o) ->
    incl ws (values A p o) ->
    (if has_end A o then k = Await \/ k = Split else k = Atomic) ->
    describes A p os a ->
    describes A p (o::os) (extend_plan o (values A p o) ws k a).
Theorem designs_exact A p os a :
  In a (designs A (reachable A p []) os) <-> describes A p os a.
Proof.
  split.
  - revert a. induction os as [|o os IH]; intros a H.
    + destruct H as [<-|[]]; constructor.
    + cbn [designs] in H. apply in_flat_map in H as [ws [Hv H]].
      apply in_flat_map in H as [k [Hk Hmap]]. apply in_map_iff in Hmap as [b [<- Hb]].
      apply vectors_spec in Hv as [Hlen Hsub]. apply PCons; auto.
      unfold timings in Hk. destruct (has_end A o); cbn in Hk; intuition congruence.
  - intros H; induction H as [|o os ws k a Hlen Hsub Hk Ha IH]; [now left|].
    cbn [designs]. apply in_flat_map. exists ws; split; [apply vectors_spec; auto|].
    apply in_flat_map. exists k; split; [|now apply in_map].
    unfold timings. destruct (has_end A o); cbn; intuition congruence.
Qed.

Record price := Price {
  feature_cost : feature -> nat;
  plan_cost : plan -> nat
}.
Definition charges (d : descriptor) :=
  (match form d with Dynamic x y vs => S (length vs) | _ => 0 end,
   match boundary d with Split => 1 | _ => 0 end).
Definition weighted (r h v s : nat) : price :=
  Price (fun f => match f with Cell _ => r | Head _ => h end)
    (fun a => list_sum (map (fun kd =>
      let '(extra,early) := charges (snd kd) in v * extra + s * early) (api a))).
Definition choice := (plan * list feature)%type.
Definition cost c (z : choice) :=
  plan_cost c (fst z) + list_sum (map (feature_cost c) (snd z)).
Definition build (z : choice) := assemble (fst z) (snd z).
Definition candidate A p (z : choice) :=
  In (fst z) (plans A p) /\ within (snd z) (basis A).
Definition space A p :=
  flat_map (fun a => map (pair a) (frontier A p a (basis A))) (plans A p).
Definition initial_choice A p := (direct A p,nodup feature_dec (basis A)).
Fixpoint minimum c (b : choice) (zs : list choice) :=
  match zs with
  | [] => b
  | x :: xs => minimum c (if cost c x <? cost c b then x else b) xs
  end.
Definition best c A p := minimum c (initial_choice A p) (space A p).
Definition derive_layout c A p := build (best c A p).
Lemma minimum_result c b xs :
  In (minimum c b xs) (b::xs) /\
  forall y, In y (b::xs) -> cost c (minimum c b xs) <= cost c y.
Proof.
  revert b. induction xs as [|x xs IH]; intros b; cbn [minimum].
  - split; [now left|intros y [<-|[]]; auto].
  - destruct (Nat.ltb_spec (cost c x) (cost c b)).
    + destruct (IH x) as [Hin Hle]. split; [now right|]. intros y [<-|Hy]; [|auto].
      specialize (Hle x (or_introl eq_refl)). lia.
    + destruct (IH b) as [Hin Hle]. split; [destruct Hin; cbn; auto|].
      intros y [<-|[<-|Hy]]; [apply Hle; now left| |apply Hle; now right].
      specialize (Hle b (or_introl eq_refl)). lia.
Qed.
Lemma charges_app f (xs ys : list feature) :
  list_sum (map f (xs ++ ys)) = list_sum (map f xs) + list_sum (map f ys).
Proof. now rewrite map_app, list_sum_app. Qed.
Lemma charges_incl f (xs ys : list feature) : NoDup xs -> incl xs ys ->
  list_sum (map f xs) <= list_sum (map f ys).
Proof.
  revert ys; induction xs as [|x xs IH]; intros ys Hnd Hsub; [apply Nat.le_0_l|].
  apply NoDup_cons_iff in Hnd as [Hne Hnd].
  assert (Hx : In x ys) by (apply Hsub; now left).
  apply in_split in Hx as (u & v & ->).
  assert (Hincl : incl xs (u++v)).
  { intros z Hz. assert (Hin : In z (u ++ x :: v)) by (apply Hsub; now right).
    rewrite in_app_iff in Hin |- *. destruct Hin as [H|[<-|H]]; tauto. }
  specialize (IH _ Hnd Hincl). rewrite charges_app in IH |- *.
  unfold list_sum in IH |- *. cbn. lia.
Qed.
Theorem best_valid c A p :
  candidate A p (best c A p) /\ feasible A p (derive_layout c A p).
Proof.
  unfold derive_layout,best. generalize (proj1 (minimum_result c (initial_choice A p) (space A p))).
  generalize (minimum c (initial_choice A p) (space A p)) as z.
  intros z [<-|Hin].
  - split; [|apply full_feasible].
    split; [now left|]. split; [apply NoDup_nodup|].
    intros f Hf. now apply nodup_In in Hf.
  - apply in_flat_map in Hin as [a [Ha H]]. apply in_map_iff in H as [xs [<- Hxs]].
    apply frontier_sound in Hxs as [Hw Hf]. split; [split; assumption|assumption].
Qed.
Theorem best_optimal c A p z f :
  candidate A p z -> realizes A p (build z) f ->
  cost c (best c A p) <= cost c z.
Proof.
  destruct z as [a ys]. intros [Ha Hw] Hr.
  apply realizes_feasible in Hr. destruct (frontier_covers Hw Hr) as (xs & Hin & Hsub).
  assert (Hspace : In (a,xs) (space A p)).
  { apply in_flat_map. exists a. split; [assumption|now apply in_map]. }
  apply frontier_sound in Hin as [[Hnd _] _].
  eapply Nat.le_trans; [apply (proj2 (minimum_result _ _ _)); right; exact Hspace|].
  unfold cost; cbn [fst snd]. apply Nat.add_le_mono_l. now apply charges_incl.
Qed.

Record artifact := Artifact {
  events : list event;
  config : layout;
  initial_state : bank;
  decide : controller
}.
Definition generate c A p :=
  let l := derive_layout c A p in
  Artifact (alphabet A) l (storage l []) (synthesize A p l).
Definition launch {S} (g : artifact) p (pi : policy S) n s :=
  interpret (events g) (send (config g)) (observe_step (config g) (decide g)) pi n s
    (initial_state g) (start (types (config g)) p).
Theorem generate_correct c A p :
  realizes A p (config (generate c A p)) (decide (generate c A p)).
Proof.
  destruct (proj2 (best_valid c A p)) as [Ht Hc].
  apply implementation_sufficient; [exact Ht|]. now apply consistent_implements.
Qed.
Theorem policy_preservation {S} c A p (pi : policy S) n s :
  launch (generate c A p) p pi n s = reference A p pi n s [].
Proof.
  rewrite <- execute_exact. apply installed_exact. apply best_valid.
Qed.
Theorem generated_language c A p t :
  launch (generate c A p) p script (S (length t)) t = (Stopped,t) <->
  legal A t /\ forall j, accepts (p j) (local_events j t).
Proof. rewrite policy_preservation, <- execute_exact. apply synthesis. Qed.
Theorem optimal_synthesis c A p :
  let g := generate c A p in
  realizes A p (config g) (decide g) /\
  (forall z f, candidate A p z -> realizes A p (build z) f ->
    cost c (best c A p) <= cost c z) /\
  (forall (S : Type) (pi : policy S) n s, launch g p pi n s = reference A p pi n s []).
Proof.
  split; [apply generate_correct|]. split; [apply best_optimal|intros; apply policy_preservation].
Qed.
