From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export ResourceSearch Schedule.
Import ListNotations.
Set Implicit Arguments.

Module SchedulerTags.
Import AxiomRun Constraints ColorSearch.
Definition tag := event -> nat.
Definition coenabled A t e a :=
  legal A (t++[e]) /\ legal A (t++[a]) /\ public e = public a.
Definition live A e := exists t, legal A (t++[e]).
Definition safe A (c : tag) :=
  forall t e a, coenabled A t e a -> c e = c a -> e=a.
Definition static A k (c : tag) :=
  (forall e, live A e -> c e < k) /\ safe A c.
Definition from_color (c : Coloring.memory) : tag := fun e => c [e].
Definition lift (c : tag) (t : word) := match t with [e] => c e | _ => 0 end.
Definition pair e a :=
  if action_dec (public e) (public a)
  then if event_dec e a then [] else [Rule [e] [a] None]
  else [].
Definition constraints (xs : list event) :=
  flat_map (fun e => flat_map (pair e) xs) xs.
Definition requirements A :=
  flat_map (fun t => constraints (Raw.menu A t)) (Raw.histories A).
Lemma pair_exact c e a :
  satisfies c (pair e a) <-> (public e = public a -> from_color c e = from_color c a -> e=a).
Proof.
  unfold pair,from_color. destruct (action_dec _ _) as [H|H].
  - destruct (event_dec _ _) as [->|Hne].
    + split; [auto|intros _ r Hr; contradiction].
    + split.
      * intros Hs _ E. exfalso; exact (Hs _ (or_introl eq_refl) E).
      * intros He r [<-|[]] E. apply Hne,He; assumption.
  - split; [congruence|intros _ r Hr; contradiction].
Qed.
Lemma constraints_exact c xs :
  satisfies c (constraints xs) <->
  forall e a, In e xs -> In a xs -> satisfies c (pair e a).
Proof.
  unfold constraints,satisfies. split.
  - intros H e a He Ha r Hr. apply H,in_flat_map. exists e; split; [assumption|].
    apply in_flat_map. exists a;auto.
  - intros H r Hr. apply in_flat_map in Hr as [e [He Hr]].
    apply in_flat_map in Hr as [a [Ha Hr]]. exact (H _ _ He Ha _ Hr).
Qed.
Lemma graph A c : satisfies c (requirements A) <-> safe A (from_color c).
Proof.
  unfold requirements,safe,coenabled. split.
  - intros H t e a [He [Ha Hp]] Ec.
    assert (Ht : legal A t) by (apply legal_snoc in He; tauto).
    assert (Hs : satisfies c (constraints (Raw.menu A t))).
    { intros r Hr; apply H,in_flat_map. exists t; split; [now apply Raw.histories_exact|assumption]. }
    apply (proj1 (pair_exact c e a)); [|assumption|assumption].
    apply (proj1 (constraints_exact _ _) Hs); now apply Raw.menu_exact.
  - intros H r Hr. apply in_flat_map in Hr as [t [Ht Hr]]. apply Raw.histories_exact in Ht.
    refine (proj2 (constraints_exact _ _) _ r Hr).
    intros e a He Ha. apply pair_exact. intros Hp E.
    apply (H t); [|assumption]. unfold coenabled; rewrite <- !(Raw.menu_exact _ Ht); auto.
Qed.
Definition ordered (rs : list clause) xs :=
  let constrained := fun t => existsb (fun r => if Coloring.word_dec t (left_word r) then true else false) rs in
  filter constrained xs ++ filter (fun t => negb (constrained t)) xs.
Lemma ordered_iff rs xs x : In x (ordered rs xs) <-> In x xs.
Proof.
  unfold ordered. rewrite in_app_iff,!filter_In,negb_true_iff.
  destruct (existsb _ _); intuition discriminate.
Qed.
Definition vertices A :=
  ordered (requirements A) (map (fun e => [e]) (nodup event_dec (map snd (Raw.edges A)))).
Lemma vertex A x : In x (vertices A) <-> exists e, x=[e] /\ live A e.
Proof.
  unfold vertices,live. rewrite ordered_iff,in_map_iff. split.
  - intros [e [<- H]]. apply nodup_In,in_map_iff in H as [[t a] [<- H]].
    exists a; split; [reflexivity|exists t;now apply Raw.edges_exact].
  - intros [e [-> [t H]]]. exists e. split; [reflexivity|].
    apply nodup_In,in_map_iff. exists (t,e). split; [reflexivity|now apply Raw.edges_exact].
Qed.
Definition attempt A k :=
  option_map (fun xs => from_color (read xs)) (color k (requirements A) (vertices A) []).
Theorem attempt_ok A k c : attempt A k = Some c -> static A k c.
Proof.
  intro H. unfold attempt in H. apply Diagnostics.some in H as [xs [Hx <-]].
  destruct (@color_sound k (requirements A) (vertices A) [] xs
       ltac:(intros t i E;discriminate) Hx) as [Hb Hs].
  split; [|now apply graph].
  intros e He. unfold from_color,read. destruct (find_color xs [e]) eqn:E.
  - eapply Hb; eauto.
  - destruct k; [|lia].
    assert (Hin : In [e] (vertices A)) by (apply vertex;exists e;auto).
    destruct (vertices A) as [|t us]; [contradiction|discriminate].
Qed.
Theorem attempt_complete A k c : static A k c -> exists h, attempt A k = Some h.
Proof.
  intros [Hb Hs].
  assert (H : exists xs, color k (requirements A) (vertices A) [] = Some xs).
  { apply (@generic_complete (fun t => In t (vertices A)) k (lift c)).
    - intros t Ht. apply vertex in Ht as [e [-> He]]. apply Hb; exact He.
    - apply graph; exact Hs.
    - intros d Hd. apply graph. intros t e a [He [Ha Hp]] Ec.
      assert (H1 : In [e] (vertices A)) by (apply vertex; exists e; split; [reflexivity|exists t;assumption]).
      assert (H2 : In [a] (vertices A)) by (apply vertex; exists a; split; [reflexivity|exists t;assumption]).
      unfold from_color in Ec. rewrite <- (Hd _ H1),<- (Hd _ H2) in Ec.
      apply (Hs t);[unfold coenabled;auto|exact Ec].
    - auto.
    - auto.
    - intros t i E; discriminate. }
  destruct H as [xs E]. unfold attempt. rewrite E. eexists;reflexivity.
Qed.
Definition synthesize A :=
  first_some (fun k => option_map (Datatypes.pair k) (attempt A k))
    (seq 0 (S (length (alphabet A)))).
Theorem minimum A k c : synthesize A = Some (k,c) ->
  static A k c /\ forall m d, static A m d -> k <= m.
Proof.
  unfold synthesize; intro H. apply Semantic.earliest in H as [H Hm].
  split; [eapply attempt_ok; exact H|]. intros m d Hd.
  destruct (Nat.lt_ge_cases m k) as [Hlt|Hle]; [|assumption].
  destruct (attempt_complete Hd) as [f Hf]. rewrite Hm in Hf; [discriminate|lia].
Qed.
Lemma alphabet_rank A : static A (length (alphabet A)) (fun e => rank e (alphabet A)).
Proof.
  assert (H : forall t e, legal A (t++[e]) -> In e (alphabet A))
    by (intros t e He; apply legal_snoc in He as [_ [Hin _]]; assumption).
  split.
  - intros e [t He]. apply nth_error_Some. rewrite (rank_ok _ _ (H _ _ He));discriminate.
  - intros t e a [He [Ha _]] E. pose proof (rank_ok _ _ (H _ _ He)) as Hr.
    rewrite E,(rank_ok _ _ (H _ _ Ha)) in Hr; congruence.
Qed.
Theorem total A : exists k c, synthesize A = Some (k,c).
Proof.
  unfold synthesize. destruct (first_some _ _) as [[k c]|] eqn:E; [eauto|].
  destruct (attempt_complete (alphabet_rank A)) as [h Hh].
  assert (Hin : In (length (alphabet A)) (seq 0 (S (length (alphabet A))))) by (apply in_seq;lia).
  pose proof (first_some_no _ _ E _ Hin) as Hno. cbv beta in Hno. rewrite Hh in Hno. discriminate.
Qed.
End SchedulerTags.
