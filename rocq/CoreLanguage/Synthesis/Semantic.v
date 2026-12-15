From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export ColorSearch.
Import ListNotations.
Set Implicit Arguments.

Module Semantic.
Import Coloring Constraints ColorSearch.
Definition layout_of (ps : list port) (a : plan) := Layout [] ps (api a) (routing a).
Definition admissible A p (see : observer) (ps : list port) (as_ : list plan) g :=
  contract A p see g /\ In (as_plan (config g)) as_ /\ incl (ports (config g)) ps.
Definition attempt A p see ps k a :=
  let l := layout_of ps a in
  if conforms A p see a then
    option_map (fun xs => Coloring.machine A p l (read xs)) (coloring A p l k)
  else None.
Definition synthesize_at A p see ps as_ k :=
  first_some (attempt A p see ps k) as_.
Lemma as_layout ps a : as_plan (layout_of ps a) = a.
Proof. destruct a; reflexivity. Qed.
Lemma attempt_sound A p see ps k a g : attempt A p see ps k a = Some g ->
  contract A p see g /\ config g = layout_of ps a /\ size A p g <= k.
Proof.
  unfold attempt. destruct (conforms _ _ _ _) eqn:E; [|discriminate].
  destruct (coloring _ _ _ _) as [xs|] eqn:H; [|discriminate].
  intro Hg; injection Hg as <-.
  destruct (coloring_sound _ _ _ _ H) as [Hd [Hb Hc]].
  pose proof (partition_sufficient Hd Hc) as Hsim.
  split; [|split; [reflexivity|eapply size_bound; eauto]].
  split; [eapply behavior_sufficient; [reflexivity|exact Hsim]|].
  apply (proj2 (@cursor_test A p see (Coloring.machine A p (layout_of ps a) (read xs)) Hd)).
  change (matches_control A p see (as_plan (layout_of ps a))).
  rewrite as_layout. now apply conforms_exact.
Qed.
Lemma transfer l p ps t u :
  incl (ports l) ps ->
  visible (layout_of ps (as_plan l)) p t = visible (layout_of ps (as_plan l)) p u ->
  visible l p t = visible l p u.
Proof.
  intro H. unfold visible.
  change (local (layout_of ps (as_plan l)) p t) with (local l p t).
  change (local (layout_of ps (as_plan l)) p u) with (local l p u).
  destruct (local l p t) as [fs|], (local l p u) as [gs|]; try discriminate; try reflexivity.
  cbn [option_map layout_of ports]. intro E; injection E as E. f_equal.
  apply map_ext_in. intros x Hx. apply (ext_in_map E). auto.
Qed.
Lemma attempt_complete A p see ps k g : contract A p see g ->
  incl (ports (config g)) ps -> size A p g <= k ->
  exists h, attempt A p see ps k (as_plan (config g)) = Some h.
Proof.
  intros [H Ho] Hin Hk. destruct (partition_necessary H) as [Hd [Hb Hc]].
  unfold attempt. rewrite (proj2 (conforms_exact _ _ _ _) (proj1 (cursor_test see g Hd) Ho)).
  set (l := layout_of ps (as_plan (config g))).
  assert (Hok : legal_coloring A p l k (numbering A p g)).
  { split; [exact Hd|]. split; [intros t Ht; specialize (Hb t Ht); lia|].
    intros t u Ht Hu E V. eapply Hc; [exact Ht|exact Hu|exact E|].
    exact (@transfer (config g) p ps t u Hin V). }
  destruct (coloring_complete Hok) as [xs Ex]. rewrite Ex; eexists; reflexivity.
Qed.
Theorem budget_exact A p see ps as_ k :
  (exists g, synthesize_at A p see ps as_ k = Some g) <->
  (exists g, admissible A p see ps as_ g /\ size A p g <= k).
Proof.
  unfold synthesize_at. split.
  - intros [g H]. apply first_some_yes in H as [a [Ha H]].
    destruct (attempt_sound _ _ _ _ _ _ H) as [Hc [E Hk]]. exists g.
    split; [split; [assumption|rewrite E,as_layout; split; [assumption|apply incl_refl]]|assumption].
  - intros [g [[Hc [Hin Hp]] Hk]].
    destruct (attempt_complete Hc Hp Hk) as [h H].
    destruct (first_some _ _) eqn:E; [eauto|].
    apply (first_some_no _ _ E) in Hin. congruence.
Qed.
Definition prefix_count A p := length (domain A p).
Definition solve A p see ps as_ :=
  first_some (fun k => option_map (pair k) (synthesize_at A p see ps as_ k))
    (seq 1 (prefix_count A p)).
Lemma memory_size A p g : 1 <= size A p g <= prefix_count A p.
Proof.
  unfold size,prefix_count. split.
  - assert (Hin : In (recall g p []) (private_states A p g)).
    { apply private_states_spec. exists []; split; [apply denotes_nil|reflexivity]. }
    destruct (private_states _ _ _); [contradiction|cbn; lia].
  - rewrite <- (length_map (recall g p) (domain A p)).
    apply NoDup_incl_length; [apply NoDup_nodup|].
    intros x Hx. now apply nodup_In in Hx.
Qed.
Lemma earliest {X} (f : nat -> option X) i n j x :
  first_some (fun k => option_map (pair k) (f k)) (seq i n) = Some (j,x) ->
  f j = Some x /\ forall k, i <= k < j -> f k = None.
Proof.
  revert i. induction n; intros i H; [discriminate|].
  cbn [seq first_some] in H. destruct (f i) eqn:Ei.
  - injection H as <- <-; split; [assumption|intros; lia].
  - destruct (IHn _ H) as [E Hprev]. split; [assumption|].
    intros k Hk; destruct (Nat.eq_dec i k) as [->|]; [assumption|apply Hprev; lia].
Qed.
Theorem solve_optimal A p see ps as_ k g :
  solve A p see ps as_ = Some (k,g) ->
  admissible A p see ps as_ g /\ size A p g = k /\
  forall h, admissible A p see ps as_ h -> k <= size A p h.
Proof.
  unfold solve; intro H. apply earliest in H as [H Hmin].
  apply first_some_yes in H as [a [Hin H]].
  destruct (attempt_sound _ _ _ _ _ _ H) as [Hc [He Hle]].
  assert (Ha : admissible A p see ps as_ g).
  { split; [assumption|rewrite He,as_layout; split; [assumption|apply incl_refl]]. }
  assert (Hopt : forall h, admissible A p see ps as_ h -> k <= size A p h).
  { intros h Hh. destruct (Nat.lt_ge_cases (size A p h) k) as [Hl|]; [|assumption].
    destruct (proj2 (budget_exact A p see ps as_ (size A p h))
             (ex_intro _ h (conj Hh (Nat.le_refl _)))) as [m Hm].
    rewrite Hmin in Hm; [discriminate|split; [apply memory_size|assumption]]. }
  split; [assumption|]. split; [apply Nat.le_antisymm; auto|assumption].
Qed.
Theorem solve_complete A p see ps as_ :
  (exists g, admissible A p see ps as_ g) <->
  (exists k g, solve A p see ps as_ = Some (k,g)).
Proof.
  split.
  - intros [g H]. destruct (solve A p see ps as_) as [[k h]|] eqn:E; [eauto|].
    destruct (proj2 (budget_exact A p see ps as_ (size A p g))
         (ex_intro _ g (conj H (Nat.le_refl _)))) as [h Eh].
    assert (Hin : In (size A p g) (seq 1 (prefix_count A p))).
    { apply in_seq. pose proof (memory_size A p g); lia. }
    apply (first_some_no _ _ E) in Hin. cbv beta in Hin. rewrite Eh in Hin. discriminate.
  - intros [k [g H]]. exists g. apply (proj1 (solve_optimal _ _ _ _ _ H)).
Qed.

Fixpoint rank (xs : list word) (t : word) :=
  match xs with
  | [] => 0
  | u::us => if word_dec t u then 0 else S (rank us t)
  end.
Lemma rank_spec xs t : In t xs -> nth_error xs (rank xs t) = Some t.
Proof.
  induction xs as [|u us IH]; [contradiction|]. cbn [rank].
  destruct (word_dec t u) as [->|H]; [reflexivity|]. intros [E|Hin]; [congruence|auto].
Qed.
Theorem total A p see ps as_ : In (direct A p) as_ ->
  exists k g, solve A p see ps as_ = Some (k,g).
Proof.
  intro H. apply solve_complete. set (l := layout_of ps (direct A p)).
  assert (Hd : delivers_all A p l) by (exact (proj1 (full_feasible A p))).
  assert (Hc : Coloring.closed A p l (rank (domain A p))).
  { intros t u Ht Hu Eq _ e. apply domain_exact in Ht,Hu. apply (f_equal (nth_error (domain A p))) in Eq.
    change (nth_error (domain A p) (rank (domain A p) t) =
            nth_error (domain A p) (rank (domain A p) u)) in Eq.
    assert (He : Some t = Some u).
    { exact (eq_trans (eq_sym (rank_spec _ _ Ht)) (eq_trans Eq (rank_spec _ _ Hu))). }
    now injection He as ->. }
  exists (Coloring.machine A p l (rank (domain A p))). split.
  - split; [eapply behavior_sufficient; [reflexivity|now apply partition_sufficient]|].
    apply (proj2 (@cursor_test A p see (Coloring.machine A p l (rank (domain A p))) Hd)).
    exact (@direct_conforms A p see).
  - split; [assumption|apply incl_refl].
Qed.
Definition synthesize A p see ps := solve A p see ps (plans A p).
Theorem synthesis_optimal A p see ps :
  exists k g, synthesize A p see ps = Some (k,g) /\
     admissible A p see ps (plans A p) g /\ size A p g = k /\
     forall h, admissible A p see ps (plans A p) h -> k <= size A p h.
Proof.
  destruct (total A p see ps (plans A p) (or_introl eq_refl)) as [k [g H]].
  exists k,g. split; [assumption|exact (solve_optimal _ _ _ _ _ H)].
Qed.
End Semantic.
