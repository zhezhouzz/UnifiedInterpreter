From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export AxiomMemory Compact.
Import ListNotations.
Set Implicit Arguments.

Module AxiomColors.
Import Feedback AxiomAPI AxiomRun AxiomSynthesis Justification AxiomMemory.
Import Constraints.
Definition respects A (v : word -> bank) (c : Coloring.memory) :=
  forall t u, legal A t -> legal A u -> c t = c u -> v t = v u ->
   Raw.menu A t = Raw.menu A u /\
   forall e, In e (Raw.menu A t) -> c (t++[e]) = c (u++[e]).
Definition bounded A k (c : Coloring.memory) := forall t, legal A t -> c t < k.
Definition fact A v t := Fact t (Some (v t)) (Raw.menu A t).
Definition clauses A v := relate (map (fact A v) (Raw.histories A)).
Theorem clauses_exact A v c :
  satisfies c (clauses A v) <-> respects A v c.
Proof.
  unfold clauses. rewrite relates_exact. split.
  - intros H t u Ht Hu E V. apply Raw.histories_exact in Ht,Hu.
    specialize (H _ _ (in_map _ _ _ Ht) (in_map _ _ _ Hu)).
    apply (proj1 (pair_exact _ _ _) H E). unfold fact; cbn [heads]. now rewrite V.
  - intros H x y Hx Hy. apply in_map_iff in Hx as [t [<- Ht]].
    apply in_map_iff in Hy as [u [<- Hu]]. apply Raw.histories_exact in Ht,Hu.
    apply pair_exact. cbn [fact past heads options]. intros E V; injection V as V; auto.
Qed.
Definition code A g t := Coloring.number (states A g) (memory g t).
Lemma code_spec A g t : legal A t -> nth_error (states A g) (code A g t) = Some (memory g t).
Proof. intro H. apply Coloring.index_exact,members. exists t; auto. Qed.
Lemma code_bound A g : bounded A (size A g) (code A g).
Proof.
  intros t H. apply nth_error_Some. rewrite (code_spec g H); discriminate.
Qed.
Theorem required A g : correct A g -> respects A (view g) (code A g).
Proof.
  intro H; destruct (necessary H) as [_ [_ Hs]]. intros t u Ht Hu E V.
  assert (He : memory g t = memory g u).
  { pose proof (code_spec g Ht) as F; rewrite E, (code_spec g Hu) in F. congruence. }
  assert (Hpair : forall e, Raw.permit A t e = Raw.permit A u e /\
       (Raw.permit A t e = true -> code A g (t++[e]) = code A g (u++[e]))).
  { intro e. assert (Ha : answer A (memory g) t e = answer A (memory g) u e).
    { rewrite <- (Hs _ Ht), <- (Hs _ Hu), He. unfold access. now rewrite V. }
    unfold answer in Ha. destruct (Raw.permit A t e),(Raw.permit A u e);
      try discriminate; [|intuition discriminate].
    injection Ha as Ha. unfold code. now rewrite Ha. }
  split; [apply filter_ext; intro e; apply Hpair|].
  intros e Hin. apply Hpair. apply filter_In in Hin; tauto.
Qed.
Lemma input_range A v c d :
  (forall t, legal A t -> c t = d t) -> respects A v c -> respects A v d.
Proof.
  intros H Hc t u Ht Hu E V. rewrite <- (H _ Ht),<- (H _ Hu) in E.
  destruct (Hc t u Ht Hu E V) as [Hm He]. split; [assumption|].
  intros e Hin. rewrite <- (H (t++[e])),<- (H (u++[e])).
  - apply He; assumption.
  - apply Raw.menu_exact; [assumption|now rewrite <- Hm].
  - now apply Raw.menu_exact.
Qed.
Definition row_of A v c t : row :=
  (Some (c t :: v t),
    map (fun e => (e,Some [c (t++[e])])) (Raw.menu A t)).
Definition rows A v c := map (row_of A v c) (Raw.histories A).
Definition build A (base : artifact) (c : Coloring.memory) :=
  Artifact (alphabet A) (description base) (branches base) (ports base) [c []]
    (dispatch (Compact.table (rows A (view base) c))).
Lemma row_correct A v c t e : legal A t ->
  read_row (row_of A v c t) e = answer A (Coloring.encode_state c) t e.
Proof.
  intro Ht. unfold read_row,row_of,answer; cbn [snd].
  destruct (find _ _) as [[x m]|] eqn:E.
  - apply find_some in E as [Hin H]. apply in_map_iff in Hin as [a [Eq Hin]].
    injection Eq as -> <-. cbn [fst] in H. destruct (event_dec x e) as [->|]; [|discriminate].
    apply filter_In in Hin as [_ He]. now rewrite He.
  - destruct (Raw.permit _ _ _) eqn:H; [|reflexivity].
    assert (Hin : In e (Raw.menu A t)) by (apply Raw.menu_exact; [assumption|now apply Raw.permit_exact]).
    specialize (find_none _ _ E _ (in_map (fun a => (a,Some [c (t++[a])])) _ _ Hin)) as Hbad.
    cbn [fst] in Hbad. destruct (event_dec e e); congruence.
Qed.
Lemma answer_equal A v c t u : respects A v c ->
  legal A t -> legal A u -> c t = c u -> v t = v u -> forall e,
  answer A (Coloring.encode_state c) t e = answer A (Coloring.encode_state c) u e.
Proof.
  intros H Ht Hu E V e. destruct (H t u Ht Hu E V) as [Hm Ha].
  assert (He : Raw.permit A t e = Raw.permit A u e).
  { assert (Hi : Raw.permit A t e = true <-> Raw.permit A u e = true).
    { rewrite (Raw.permit_exact e Ht),(Raw.permit_exact e Hu),
              <- (Raw.menu_exact e Ht),<- (Raw.menu_exact e Hu),Hm. tauto. }
    destruct (Raw.permit _ t _), (Raw.permit _ u _); intuition discriminate. }
  unfold answer,Coloring.encode_state. rewrite <- He. destruct (Raw.permit _ _ _) eqn:Hb; [|auto].
  rewrite (Ha e); [reflexivity|]. apply Raw.menu_exact; [assumption|now apply Raw.permit_exact].
Qed.
Theorem table_correct A g c :
  covers_language A (signature_of g) (branches g) -> respects A (view g) c ->
  simulates A (build A g c) (Coloring.encode_state c).
Proof.
  intros Hd Hc. split; [reflexivity|]. split; [assumption|].
  intros t Ht e. unfold access,build. cbn [inspect]. rewrite Compact.same. unfold dispatch.
  set (k := c t :: view g t).
  assert (Hin : In (row_of A (view g) c t) (rows A (view g) c)).
  { apply in_map. now apply Raw.histories_exact. }
  assert (Hm : matching k (row_of A (view g) c t) = true) by (apply eqv_spec;reflexivity).
  destruct (locate _ _ _ Hin Hm) as [r [Er [Hr Hk]]].
  change (match find (matching k) (rows A (view g) c) with
          | None => None | Some r => read_row r e end = answer A (Coloring.encode_state c) t e).
  rewrite Er. apply in_map_iff in Hr as [u [<- Hu]]. apply Raw.histories_exact in Hu.
  rewrite row_correct by assumption. apply eqv_spec in Hk. unfold k,row_of in Hk.
  cbn [fst] in Hk. injection Hk as Ec Ev. eapply answer_equal; eassumption.
Qed.
Lemma size_bound A g k c : simulates A g (Coloring.encode_state c) ->
  bounded A k c -> size A g <= k.
Proof.
  intros H Hb. unfold size. rewrite <- (length_seq k 0) at 1.
  rewrite <- (length_map (fun i => [i]) (seq 0 k)).
  apply NoDup_incl_length; [apply NoDup_nodup|]. intros m Hin.
  apply members in Hin as [t [Ht <-]]. rewrite (memory_exact H Ht).
  apply in_map_iff. exists (c t). split; [reflexivity|apply in_seq; specialize (Hb t Ht); lia].
Qed.
End AxiomColors.
