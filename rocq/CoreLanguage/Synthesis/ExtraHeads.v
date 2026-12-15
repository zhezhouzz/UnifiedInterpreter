From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export ResourceSearch.
Import ListNotations.
Set Implicit Arguments.

Module ExtraHeads.
Import Feedback LocalCode.
Definition extend (A : theory) k ds : program :=
  let rs := requirements A k ++ ds in
  let n := S (Raw.bound A) in
  fun j => compile rs j n [].
Lemma lookup_app ds more u :
  lookup (ds++more) u =
    match lookup ds u with Some i => Some i | None => lookup more u end.
Proof.
  induction ds as [|[v i] ds IH]; [reflexivity|]. cbn [lookup app].
  now destruct (key_dec _ _).
Qed.
Lemma extend_exact A k ds t j : coherent A k -> legal A t ->
  body (extend A k ds) k t j =
    compile (requirements A k ++ ds) j (S (Raw.bound A) - length (received k t j)) (received k t j).
Proof.
  intro H. induction t using rev_ind; intro Ht.
  - cbn [received filter map length]. rewrite Nat.sub_0_r. reflexivity.
  - assert (Hu : legal A t) by (apply legal_snoc in Ht; tauto).
    specialize (IHt Hu). unfold body,follow in *. rewrite received_snoc.
    destruct (informs _ _ _) eqn:E; [|exact IHt].
    rewrite fold_left_app,IHt,length_app. cbn [length fold_left].
    unfold informs in E. apply andb_true_iff in E as [Ej Ef]. apply Nat.eqb_eq in Ej; subst j.
    pose proof (before_edge k t (lane (owner x)) x Ht) as Hb.
    replace (S (Raw.bound A) - length (received k t (lane (owner x)))) with
      (S (S (Raw.bound A) - (length (received k t (lane (owner x))) + 1))) by lia.
    cbn [compile]. fold (context k t x).
    rewrite lookup_app,(@determined A k t x H Ht (feedback_requires k x Ef)). reflexivity.
Qed.
Lemma extended_position A k ds t j : coherent A k -> legal A t ->
  position (body (extend A k ds) k t j) =
    lookup (requirements A k ++ ds) (j,received k t j).
Proof.
  intros H Ht. rewrite (extend_exact ds _ H Ht). pose proof (received_bound k j Ht).
  destruct (S (Raw.bound A) - length (received k t j)) eqn:E; [lia|].
  cbn [compile]. destruct (lookup _ _); reflexivity.
Qed.
Theorem supported A k ds : ready A k -> coherent A k -> supports A k (extend A k ds).
Proof.
  intros Hr H t e Ht;split; [now apply Hr|]. intro He.
  rewrite (extended_position ds _ H (proj1 (proj1 (legal_snoc _ _ _) Ht))).
  rewrite lookup_app. fold (context k t e).
  now rewrite (@determined A k t e H Ht He).
Qed.

Definition lane_of p := match p with Busy j => j | At o => lane o end.
Definition limit ps := S (fold_right Nat.max 0 (map (fun p => match p with Busy _ => 0 | At o => site o end) ps)).
Definition choices ps := limit ps :: map (fun p => match p with Busy _ => 0 | At o => site o end) ps.
Definition norm ps i := if in_dec Nat.eq_dec i (choices ps) then i else limit ps.
Definition squash ps := option_map (norm ps).
Lemma norm_mem ps i : In (norm ps i) (choices ps).
Proof. unfold norm; destruct (in_dec _ _ _); [assumption|now left]. Qed.
Lemma fixed ps o : In (At o) ps -> In (site o) (choices ps) /\ site o < limit ps.
Proof.
  intro Ho. set (f := fun p => match p with Busy _ => 0 | At o => site o end).
  assert (Hin : In (site o) (map f ps)) by (apply in_map_iff;exists (At o);auto).
  split; [right;assumption|]. unfold limit. fold f.
  assert (H : forall x xs, In x xs -> x <= fold_right Nat.max 0 xs).
  { intros x xs. induction xs as [|y ys IH]; [contradiction|].
    intros [<-|Hy]; cbn;[lia|specialize (IH Hy);lia]. }
  specialize (H _ _ Hin);lia.
Qed.
Lemma same_bits ps h :
  available (squash ps h) = available h /\
  forall o, In (At o) ps -> active (squash ps h) (site o) = active h (site o).
Proof.
  destruct h as [x|]; [|split;reflexivity]. split; [reflexivity|].
  intros o Ho. destruct (fixed _ _ Ho) as [Hin Hlt].
  cbn [squash option_map active]. unfold norm.
  destruct (in_dec _ _ _) as [Hi|Hi]; [reflexivity|].
  destruct (Nat.eqb_spec x (site o)), (Nat.eqb_spec (limit ps) (site o)); intuition congruence || lia.
Qed.
Definition keys A k ps :=
  nodup key_dec (flat_map (fun t => map (fun p => (lane_of p,received k t (lane_of p))) ps)
    (Raw.histories A)).
Definition free_keys A k ps :=
  let must := requirements A k in
  filter (fun u => negb (available (lookup must u))) (keys A k ps).
Fixpoint assignments (vs : list nat) (us : list key) : list dictionary :=
  match us with
  | [] => [[]]
  | u::xs => let ds := assignments vs xs in
      ds ++ flat_map (fun i => map (cons (u,i)) ds) vs
  end.
Lemma assignments_complete vs us (f : key -> option nat) :
  NoDup us -> (forall u i, f u = Some i -> In i vs) ->
  exists ds, In ds (assignments vs us) /\
     (forall u, In u us -> lookup ds u = f u) /\
     (forall u, ~In u us -> lookup ds u = None).
Proof.
  intros Hnd Hf. induction Hnd as [|u us Hnot Hnd IH].
  - exists []; split; [now left|]. split; [intros v []|reflexivity].
  - destruct IH as [ds [Hin [Hon Hoff]]]. cbn [assignments].
    destruct (f u) as [i|] eqn:E.
    + exists ((u,i)::ds). split.
      * apply in_or_app; right; apply in_flat_map. exists i;split;[eapply Hf;exact E|now apply in_map].
      * split; intros x Hx; cbn [lookup]; destruct (key_dec x u) as [->|Hne];
          [auto|apply Hon|exfalso;apply Hx;now left|apply Hoff];cbn in *;intuition congruence.
    + exists ds; split; [apply in_or_app;auto|]. split.
      * intros v [<-|Hv];[rewrite E;now apply Hoff|now apply Hon].
      * intros v Hv. apply Hoff; intro H;apply Hv;now right.
Qed.
Definition extras A k ps := assignments (choices ps) (free_keys A k ps).
Definition hint ps (p : program) (u : key) := squash ps (position (follow (p (fst u)) (snd u))).
Theorem represent A k ps p : supports A k p ->
  exists ds, In ds (extras A k ps) /\
  forall t q, legal A t -> In q ps -> let j := lane_of q in
    position (body (extend A k ds) k t j) = position (body p k t j) \/
    position (body (extend A k ds) k t j) = squash ps (position (body p k t j)).
Proof.
  intro H. destruct (control_necessary H) as [_ Hc].
  assert (Hf : forall u i, hint ps p u = Some i -> In i (choices ps)).
  { intros u i E. unfold hint,squash in E.
    destruct (position _) as [x|];[injection E as <-;apply norm_mem|discriminate]. }
  destruct (@assignments_complete (choices ps) (free_keys A k ps) (hint ps p)
    ltac:(apply NoDup_filter,NoDup_nodup) Hf) as [ds [Hin [Hon _]]].
  exists ds. split;[assumption|]. intros t q Ht Hq. cbv zeta.
  rewrite (extended_position ds _ Hc Ht),lookup_app.
  destruct (lookup _ _) as [i|] eqn:E.
  - apply Justification.lookup_in in E. apply requests_exact in E as (u & e & Hu & He & Eq & <-).
    unfold context in Eq. injection Eq as Ej Ev.
    pose proof (proj2 (H _ _ Hu) He) as Ep. unfold body in *. rewrite Ev,Ej in Ep.
    now left.
  - right. apply Hon. apply filter_In. split; [|now rewrite E].
    apply nodup_In,in_flat_map. exists t. split; [now apply Raw.histories_exact|].
    apply in_map_iff. exists q;auto.
Qed.

Import AxiomAPI AxiomRun AxiomSynthesis Justification.
Definition base A ds ps xs :=
  Artifact (alphabet A) (descriptors A (member ds)) (extend A (member ds) xs)
    ps (image A []) (fun m e => transition (Registers.compile A) e (firstn (length (fields A)) m)).
Lemma base_support A ds ps xs : In ds (options A) ->
  covers_language A (signature_of (base A ds ps xs)) (AxiomRun.branches (base A ds ps xs)).
Proof.
  intro Hin. destruct (options_valid _ _ Hin) as [Hp Hd].
  apply Diagnostics.diagnosis_exact in Hd as [Hr Hc]. apply covers_iff. split.
  - eapply same_support; [intro; symmetry; exact (wait_for Hp _)|now apply supported].
  - exact (AxiomAPI.sufficient Hp).
Qed.
Lemma measured d p d' q k t ps x :
  (forall o, waiting d o = k o) -> (forall o, waiting d' o = k o) ->
  In x ps ->
  (position (body q k t (lane_of x)) = position (body p k t (lane_of x)) \/
   position (body q k t (lane_of x)) = squash ps (position (body p k t (lane_of x)))) ->
  measure (frame d' q t) x = measure (frame d p t) x.
Proof.
  intros E E' Hx H. destruct x as [j|o]; unfold measure,header,frame;
    cbn [fst snd lane_of] in *;
    rewrite (@same_held _ _ E'),(@same_held _ _ E),!translate_head;
    unfold body in *; rewrite (@equivalent_received _ _ E'),(@equivalent_received _ _ E);
    destruct (held k t _); try reflexivity; destruct H as [H|H]; rewrite H;try reflexivity.
  - now rewrite (proj1 (same_bits _ _)).
  - now rewrite (proj2 (same_bits _ _) o Hx).
Qed.
Theorem match_view A ds ps g : valid A g -> In ds (options A) -> exact_wait g (member ds) ->
  incl (AxiomRun.ports g) ps ->
  exists xs, In xs (extras A (member ds) ps) /\
    forall t u, legal A t -> legal A u ->
      view (base A ds ps xs) t = view (base A ds ps xs) u -> view g t = view g u.
Proof.
  intros [Hg _] Hin Hw Hp. apply AxiomRun.necessary,covers_iff in Hg as [Hs _].
  destruct (represent ps (@same_support _ _ _ _ Hw Hs)) as [xs [Hx H]].
  exists xs. split; [assumption|]. intros t u Ht Hu Ho.
  unfold view,visibility,observe in *. apply map_ext_in. intros p Hpin.
  pose proof (Hp _ Hpin) as Hps.
  assert (Hb : forall o, waiting (signature_of (base A ds ps xs)) o = member ds o)
    by (exact (wait_for (proj1 (options_valid A ds Hin)))).
  pose proof (ext_in_map Ho _ Hps) as Eq.
  change (measure (frame (signature_of (base A ds ps xs)) (extend A (member ds) xs) t) p =
          measure (frame (signature_of (base A ds ps xs)) (extend A (member ds) xs) u) p) in Eq.
  rewrite (@measured _ (AxiomRun.branches g) _ _ _ _ _ _ Hw Hb Hps (H t p Ht Hps)),
          (@measured _ (AxiomRun.branches g) _ _ _ _ _ _ Hw Hb Hps (H u p Hu Hps)) in Eq.
  exact Eq.
Qed.
End ExtraHeads.
