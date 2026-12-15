From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export ResourceSearch Echo.
Import ListNotations.
Set Implicit Arguments.

Module FoldLaw.
Import Echo.
(* 两个发起值对应同一个完成值。完成后的请求位置由完成值唯一确定。 *)
Definition group n x := if x <? n then x else x-n.
Definition returns n v : rule :=
  let x := Get (Latest (phase root false) 0) in
  (Both Closing (Carries v), Or (Eq x (Lit v)) (Eq x (Lit (n+v)))).
Definition uses v : rule :=
  (Is (child v), And (occurs (phase root true))
                     (Eq (Get (Latest (phase root true) 0)) (Lit v))).
Definition law n :=
  Theory (map call (seq 0 (2*n)) ++ map finish_call (seq 0 n) ++ map ack (seq 0 n))
    (map (returns n) (seq 0 n) ++ map uses (seq 0 n)).
Definition back n x := [call x; finish_call (group n x)].
Definition exit n x := [call x; finish_call (group n x); ack (group n x)].
Inductive shape (n : nat) : word -> Prop :=
| Initial : shape n []
| Pending x : x < 2*n -> shape n (sent x)
| Answered x : x < 2*n -> shape n (back n x)
| Exited x : x < 2*n -> shape n (exit n x).
Lemma small n v : v<n -> group n v = v.
Proof. intro H. unfold group; now rewrite (proj2 (Nat.ltb_lt _ _) H). Qed.
Lemma range_group n x : x < 2*n -> group n x < n.
Proof. intro H; unfold group. destruct (Nat.ltb_spec0 x n); lia. Qed.
Lemma groups n x v : x < 2*n -> v < n ->
  (group n x = v <-> x=v \/ x=n+v).
Proof. intros H Hv. unfold group. destruct (Nat.ltb_spec0 x n); lia. Qed.
Arguments range_group {n x} _.
Arguments groups {n x v} _ _.
Lemma letters n e : In e (alphabet (law n)) <->
  (exists x, x<2*n /\ e=call x) \/ (exists v, v<n /\ e=finish_call v) \/
  (exists v, v<n /\ e=ack v).
Proof.
  unfold law; cbn [alphabet]. rewrite !in_app_iff,!in_map_iff. setoid_rewrite in_seq.
  split; intros [[x [E H]]|[[x [E H]]|[x [E H]]]]; [left|right;left|right;right|left|right;left|right;right];
    exists x; intuition (congruence || lia).
Qed.
Lemma head_ok n x : x < 2*n -> legal (law n) (sent x).
Proof.
  intro H. change (legal (law n) ([] ++ [call x])). apply legal_snoc.
  split; [apply empty_legal|]. split; [apply letters; left; eauto|].
  split; [auto|]. split; [discriminate|].
  intros r Hin. apply in_app_or in Hin as [Hin|Hin];
    apply in_map_iff in Hin as [v [<- _]]; intro E; discriminate.
Qed.
Lemma back_ok n x : x < 2*n -> legal (law n) (back n x).
Proof.
  intro H. pose proof (range_group H) as Hr.
  change (legal (law n) (sent x ++ [finish_call (group n x)])). apply legal_snoc.
  split; [now apply head_ok|]. split; [apply letters; right; left; eauto|].
  split; [intros [E|[]]; discriminate|]. split; [intro; now left|].
  intros r Hin. apply in_app_or in Hin as [Hin|Hin]; apply in_map_iff in Hin as [v [<- _]].
  - intro E. change (Nat.eqb (group n x) v = true) in E. apply Nat.eqb_eq in E. subst v.
    change ((Nat.eqb x (group n x) || Nat.eqb x (n+group n x)) = true).
    rewrite orb_true_iff,!Nat.eqb_eq. now apply (groups H Hr).
  - intro E; discriminate.
Qed.
Lemma exit_ok n x : x < 2*n -> legal (law n) (exit n x).
Proof.
  intro H. pose proof (range_group H) as Hr.
  change (legal (law n) (back n x ++ [ack (group n x)])). apply legal_snoc.
  split; [now apply back_ok|]. split; [apply letters; right; right; eauto|].
  split; [intros [E|[E|[]]]; discriminate|]. split; [discriminate|].
  intros r Hin. apply in_app_or in Hin as [Hin|Hin]; apply in_map_iff in Hin as [v [<- _]].
  - intro E. discriminate.
  - intro E. change (same (child (group n x)) (child v) = true) in E.
    apply same_spec in E. injection E as <-.
    change (Nat.eqb (group n x) (group n x) = true); apply Nat.eqb_refl.
Qed.
Lemma must_finish n x v : x<2*n -> v<n ->
  allowed (law n) (sent x) (finish_call v) -> group n x = v.
Proof.
  intros Hx Hv [_ [_ [_ Hlaw]]].
  assert (Hin : In (returns n v) (laws (law n))).
  { apply in_or_app. left; apply in_map,in_seq; lia. }
  assert (He : matches (fst (returns n v)) (finish_call v) = true)
    by (change (Nat.eqb v v = true); apply Nat.eqb_refl).
  specialize (Hlaw _ Hin He).
  change ((Nat.eqb x v || Nat.eqb x (n+v)) = true) in Hlaw.
  rewrite orb_true_iff,!Nat.eqb_eq in Hlaw. now apply (groups Hx Hv).
Qed.
Lemma must_use n t v : v<n -> allowed (law n) t (ack v) ->
  holds (fun q => meaning q t) (snd (uses v)) = true.
Proof.
  intros Hv [_ [_ [_ Hlaw]]]. apply Hlaw.
  - apply in_or_app; right; apply in_map,in_seq; lia.
  - change (same (child v) (child v) = true). now apply same_spec.
Qed.
Arguments must_finish {n x v} _ _ _.
Arguments must_use {n t v} _ _.
Lemma next n t e : shape n t -> allowed (law n) t e -> shape n (t++[e]).
Proof.
  intros H Ha. destruct (proj1 (letters n e) (proj1 Ha)) as
   [(x & Hx & ->)|[(v & Hv & ->)|(v & Hv & ->)]].
  - destruct H; [now constructor| | |]; exfalso; apply (proj1 (proj2 Ha)); now left.
  - destruct H.
    + destruct (proj1 (proj2 (proj2 Ha)) eq_refl).
    + rewrite <- (must_finish H Hv Ha). now constructor.
    + exfalso; apply (proj1 (proj2 Ha)); right; now left.
    + exfalso; apply (proj1 (proj2 Ha)); right; now left.
  - pose proof (must_use Hv Ha) as E. destruct H; [discriminate|discriminate| |].
    + change (Nat.eqb (group n x) v = true) in E. apply Nat.eqb_eq in E. subst v. now constructor.
    + change (Nat.eqb (group n x) v = true) in E. apply Nat.eqb_eq in E. subst v.
      exfalso. apply (proj1 (proj2 Ha)); right; right; now left.
Qed.
Theorem shape_exact n t : legal (law n) t <-> shape n t.
Proof.
  split.
  - induction t using rev_ind; [intro; constructor|]. rewrite legal_snoc; intros [Ht Ha].
    apply next; auto.
  - intro H; destruct H; auto using empty_legal,head_ok,back_ok,exit_ok.
Qed.
Arguments head_ok {n x} _.
Arguments back_ok {n x} _.
Arguments exit_ok {n x} _.
Inductive extension n : word -> event -> Prop :=
| Issue x : x<2*n -> extension n [] (call x)
| Return x : x<2*n -> extension n (sent x) (finish_call (group n x))
| Use x : x<2*n -> extension n (back n x) (ack (group n x)).
Lemma extend n t e : legal (law n) (t++[e]) -> extension n t e.
Proof.
  intro H. apply shape_exact in H. remember (t++[e]) as u eqn:E.
  destruct H as [|x H|x H|x H].
  - destruct t; discriminate.
  - change ([] ++ [call x] = t++[e]) in E. apply app_inj_tail in E as [<- <-]. now constructor.
  - change (sent x ++ [finish_call (group n x)] = t++[e]) in E.
    apply app_inj_tail in E as [<- <-]. now constructor.
  - change (back n x ++ [ack (group n x)] = t++[e]) in E.
    apply app_inj_tail in E as [<- <-]. now constructor.
Qed.
Inductive stage := Start | Waiting (v : nat) | Using (v : nat) | End.
Definition phase_of n (t : word) :=
  match t with
  | [] => Start
  | e::[] => Waiting (group n (payload e))
  | e::_::[] => Using (group n (payload e))
  | _ => End
  end.
Lemma same_extension n t u e : legal (law n) t -> legal (law n) u ->
  phase_of n t = phase_of n u -> legal (law n) (t++[e]) ->
  legal (law n) (u++[e]) /\ phase_of n (t++[e]) = phase_of n (u++[e]).
Proof.
  intros _ Hu Eq H. apply extend in H. apply shape_exact in Hu.
  destruct H; destruct Hu; try discriminate.
  - split; [now apply head_ok|reflexivity].
  - injection Eq as E. change (group n x = group n x0) in E. rewrite E.
    split; [now apply back_ok|]. change (Using (group n x) = Using (group n x0)). now rewrite E.
  - injection Eq as E. change (group n x = group n x0) in E. rewrite E.
    split; [now apply exit_ok|reflexivity].
Qed.
Definition bounded_stage n s := match s with Waiting v | Using v => v<n | _ => True end.
Lemma stage_bound n t : legal (law n) t -> bounded_stage n (phase_of n t).
Proof.
  rewrite shape_exact; intro H; destruct H; [exact I|apply range_group|apply range_group|exact I]; auto.
Qed.
Definition canonical n s :=
  match s with Start => [] | Waiting v => sent v | Using v => back n v | End => exit n 0 end.
Theorem canonical_exact n s : 0<n -> bounded_stage n s ->
  legal (law n) (canonical n s) /\ phase_of n (canonical n s) = s.
Proof.
  destruct s; cbn [canonical bounded_stage]; intros Hn Hr.
  - split; [apply empty_legal|reflexivity].
  - split; [apply head_ok; lia|]. change (Waiting (group n v) = Waiting v). now rewrite small.
  - split; [apply back_ok; lia|]. change (Using (group n v) = Using v). now rewrite small.
  - split; [apply exit_ok; lia|reflexivity].
Qed.
Definition marker n s :=
  match s with Start => call 0 | Waiting v => finish_call v | Using v => ack v | End => call n end.
Lemma enabled_marker n t : 0<n -> legal (law n) t -> phase_of n t <> End ->
  legal (law n) (t++[marker n (phase_of n t)]).
Proof.
  rewrite shape_exact. intros Hn H Hne. destruct H; [apply head_ok; lia|now apply back_ok|now apply exit_ok|contradiction].
Qed.
Lemma observes_marker n t e : legal (law n) (t++[e]) -> forall s,
  s <> End -> marker n s = e -> phase_of n t = s.
Proof.
  intro H. apply extend in H. destruct H; intros [|v|v|] Hs E;
    try contradiction; try discriminate; try reflexivity; injection E as ->; reflexivity.
Qed.
Lemma menus_separate n t u : 0<n -> legal (law n) t -> legal (law n) u ->
  Raw.menu (law n) t = Raw.menu (law n) u -> phase_of n t = phase_of n u.
Proof.
  intros Hn Ht Hu Hm.
  assert (H : forall a b, legal (law n) a -> legal (law n) b ->
     Raw.menu (law n) a = Raw.menu (law n) b -> phase_of n a <> End ->
     phase_of n b = phase_of n a).
  { intros a b Ha Hb He Hne.
    pose proof (enabled_marker Hn Ha Hne) as Hx.
    apply (Raw.menu_exact _ Ha) in Hx. rewrite He in Hx.
    apply (Raw.menu_exact _ Hb) in Hx. exact (@observes_marker n b _ Hx _ Hne eq_refl). }
  destruct (phase_of n t) eqn:E; rewrite <- E.
  1-3: symmetry; apply H; auto; rewrite E; discriminate.
  destruct (phase_of n u) eqn:F; [ | | |exact E]; rewrite <- F; apply H; auto; rewrite F; discriminate.
Qed.
End FoldLaw.
