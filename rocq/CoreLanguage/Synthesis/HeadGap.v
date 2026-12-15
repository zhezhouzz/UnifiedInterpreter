From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export FoldFrontier Unrestricted.
Import ListNotations.
Set Implicit Arguments.

Module HeadGap.
Import Echo FoldLaw Feedback AxiomAPI AxiomRun AxiomSynthesis Justification AxiomMemory
       ResourceSearch FoldHeads FoldUpper.

(* 两种发起值均可完成。只有较大的那个值允许继续调用子位置。 *)
Definition guard n : rule :=
  (Except (Is root), Le (Lit n) (Get (Latest (phase root false) 0))).
Definition law n := Theory (alphabet (FoldLaw.law n)) (guard n :: laws (FoldLaw.law n)).
Lemma restrict n t : legal (law n) t -> legal (FoldLaw.law n) t.
Proof.
  intros [H [D Hs]]. split;[exact H|]. split;[exact D|].
  intros u e w E. specialize (Hs _ _ _ E) as [Hp Hs]. split; [assumption|].
  intros r Hr; apply Hs; now right.
Qed.
Lemma add n t e : legal (law n) t -> legal (FoldLaw.law n) (t++[e]) ->
  applies t e (guard n) -> legal (law n) (t++[e]).
Proof.
  intros Ht He Hg. apply legal_snoc in He as [_ [Hi [Hf [Ho Hr]]]].
  apply legal_snoc. split; [assumption|]. split; [assumption|].
  split; [assumption|]. split; [assumption|]. intros r [<-|H];auto.
Qed.
Lemma head_ok n x : x<2*n -> legal (law n) (sent x).
Proof.
  intro H. change (legal (law n) ([]++[call x])). apply add; [apply empty_legal|now apply FoldLaw.head_ok|].
  intro E;discriminate.
Qed.
Lemma back_ok n x : x<2*n -> legal (law n) (back n x).
Proof.
  intro H. change (legal (law n) (sent x ++ [finish_call (group n x)])).
  apply add; [now apply head_ok|now apply FoldLaw.back_ok|]. intro E;discriminate.
Qed.
Lemma exit_iff n x : legal (law n) (exit n x) <-> n<=x /\ x<2*n.
Proof.
  change (legal (law n) (back n x ++ [ack (group n x)]) <-> n<=x /\ x<2*n).
  split.
  - intro H. pose proof (restrict H) as Hr. apply FoldLaw.shape_exact in Hr.
    change (shape n (exit n x)) in Hr. inversion Hr; subst.
    apply legal_snoc in H as [_ [_ [_ [_ H]]]]. specialize (H _ (or_introl eq_refl) eq_refl).
    change ((n<=?x) = true) in H. apply Nat.leb_le in H. auto.
  - intros [Hl Hx]. apply add; [now apply back_ok|now apply FoldLaw.exit_ok|].
    intro E. change ((n<=?x) = true). now apply Nat.leb_le.
Qed.
Theorem live_sites n : 0<n -> forall o, In o (sites (law n)) ->
  exists t v, legal (law n) (t++[issue o v]).
Proof.
  intros Hn o Ho. apply nodup_In in Ho. apply in_map_iff in Ho as [e [<- He]].
  change (In e (alphabet (FoldLaw.law n))) in He. apply FoldLaw.letters in He as
    [(x & _ & ->)|[(v & _ & ->)|(v & Hv & ->)]].
  - exists [],0. apply head_ok;lia.
  - exists [],0. apply head_ok;lia.
  - exists (back n (n+v)),0.
    assert (H : group n (n+v) = v) by (apply (groups (n:=n) (x:=n+v) ltac:(lia) Hv);auto).
    change (legal (law n) (back n (n+v) ++ [ack v])).
    replace (ack v) with (ack (group n (n+v))) by now rewrite H. apply exit_iff;lia.
Qed.
Lemma empty_after n g x : faithful (law n) g -> x<n -> forall j,
   header (frame (signature_of g) (AxiomRun.branches g) (sent x) j) = None.
Proof.
  intros [[Hg _] Hj] Hx j. set (k := waiting (signature_of g)).
  unfold header,frame. cbn [fst snd]. fold k.
  destruct (held k (sent x) j) eqn:Eh;[reflexivity|]. rewrite translate_head.
  destruct (position _) as [i|] eqn:E; [|reflexivity].
  apply (Hj _ (@head_ok n x ltac:(lia))) in E.
  apply LocalCode.requests_exact in E as (u & e & Hu & He & Eq & Ei).
  pose proof (FoldLaw.extend _ _ (restrict Hu)) as Hstep.
  fold k in He,Eq. unfold LocalCode.context in Eq. injection Eq as Ej Ev.
  subst j. destruct Hstep; cbn [owner lane call finish_call ack issue done child root] in Eh,Ev.
  - change ((if k root then Some root else None) = None) in Eh.
    destruct (k root) eqn:Hk; [discriminate|].
    unfold received in Ev. cbn [sent after_call filter informs lane owner call issue root Nat.eqb andb feedback finish map] in Ev.
    unfold feedback in Ev. cbn [issue owner finish] in Ev. rewrite Hk in Ev; discriminate.
  - change ((if k root then Some root else None) = None) in Eh.
    change (k root = true) in He. rewrite He in Eh;discriminate.
  - change ((if k root then Some root else None) = None) in Eh.
    destruct (k root) eqn:Hk; [discriminate|].
    assert (Hsame : forall y, received k (back n y) 0 = [y] /\ received k (sent y) 0 = [y]).
    { intros y. unfold received. cbn [back sent after_call filter informs call finish_call
           issue done lane owner Nat.eqb andb feedback finish].
      unfold informs,feedback,call,finish_call; cbn [issue done owner finish]. rewrite Hk. auto. }
    rewrite (proj1 (Hsame x0)),(proj2 (Hsame x)) in Ev. injection Ev as ->.
    apply exit_iff in Hu; lia.
Qed.
Theorem faithful_lower n g : faithful (law n) g -> n <= size (law n) g.
Proof.
  intro Hf. unfold size. rewrite <- (length_seq n 0) at 1.
  eapply (distinguish_length (f:=fun x => memory g (sent x))); [apply seq_NoDup| |].
  - intros x y Hx Hy E. apply in_seq in Hx,Hy.
    assert (Ht : legal (law n) (sent x)) by (apply head_ok;lia).
    assert (Hu : legal (law n) (sent y)) by (apply head_ok;lia).
    assert (Hv : view g (sent x) = view g (sent y)).
    { unfold view,visibility,observe. apply map_ext. intros [j|o]; cbn [measure];
        now rewrite (empty_after Hf (proj2 Hx)),(empty_after Hf (proj2 Hy)). }
    assert (Hc : AxiomColors.code (law n) g (sent x) = AxiomColors.code (law n) g (sent y))
      by (unfold AxiomColors.code; now rewrite E).
    destruct (AxiomColors.required (proj1 (proj1 Hf)) Ht Hu Hc Hv) as [Hm _].
    assert (Hin : In (finish_call (group n x)) (Raw.menu (law n) (sent y))).
    { rewrite <- Hm. apply Raw.menu_exact; [assumption|apply back_ok;lia]. }
    apply (Raw.menu_exact _ Hu) in Hin. apply restrict,legal_snoc in Hin as [_ Hr].
    rewrite (@small n x (proj2 Hx)) in Hr.
    pose proof (@must_finish n y x ltac:(lia) (proj2 Hx) Hr) as F. now rewrite small in F by lia.
  - intros x Hx. apply in_seq in Hx. apply members; exists (sent x);split;[apply head_ok;lia|reflexivity].
Qed.

Definition usable n t := negb (Nat.ltb (payload (hd (call 0) t)) n).
Lemma extend_iff n t e : legal (law n) t ->
  (legal (law n) (t++[e]) <-> legal (FoldLaw.law n) (t++[e]) /\
   (phase_of n t = Using (group n (payload (hd (call 0) t))) -> usable n t = true)).
Proof.
  intro Ht. split.
  - intro H. pose proof (restrict H) as He. split;[assumption|].
    apply FoldLaw.extend in He. destruct He;[discriminate|discriminate|].
    intros _. apply exit_iff in H. unfold usable.
    apply negb_true_iff,Nat.ltb_ge. exact (proj1 H).
  - intros [He Hcond]. apply FoldLaw.extend in He. destruct He.
    + now apply head_ok.
    + now apply back_ok.
    + apply exit_iff. specialize (Hcond eq_refl). apply negb_true_iff,Nat.ltb_ge in Hcond.
      split; [exact Hcond|assumption].
Qed.
Definition distinguished n t :=
  (phase_of n t, match phase_of n t with Waiting _ | Using _ => usable n t | _ => false end).
Lemma same n t u e : legal (law n) t -> legal (law n) u ->
  distinguished n t = distinguished n u -> legal (law n) (t++[e]) ->
  legal (law n) (u++[e]) /\ distinguished n (t++[e]) = distinguished n (u++[e]).
Proof.
  intros Ht Hu E H. pose proof (restrict H) as He.
  unfold distinguished in *. injection E as Es Eb.
  destruct (@same_extension n t u e (restrict Ht) (restrict Hu) Es He) as [Hu' Ef].
  apply FoldLaw.extend in He. pose proof (restrict Hu) as Hu0. apply FoldLaw.shape_exact in Hu0.
  destruct He;destruct Hu0;try discriminate.
  - auto.
  - split;[apply (proj2 (extend_iff _ Hu));split;[assumption|discriminate]|].
    rewrite Ef. f_equal. exact Eb.
  - split; [|rewrite Ef; reflexivity].
    apply (proj2 (extend_iff _ Hu));split; [assumption|]. intro _H.
    apply (proj1 (extend_iff _ Ht)) in H as [_ H]. specialize (H eq_refl).
    change (usable n (back n x) = usable n (back n x0)) in Eb. congruence.
Qed.
Definition state n t :=
  match phase_of n t with
  | Start => 0 | End => 1
  | Waiting _ => if usable n t then 0 else 2
  | Using _ => if usable n t then 1 else 3
  end.
Definition machine n := AxiomColors.build (law n) (base n false n) (state n).
Lemma distinguishes n t u : 0<n -> legal (law n) t -> legal (law n) u ->
  state n t = state n u -> view (base n false n) t = view (base n false n) u ->
  distinguished n t = distinguished n u.
Proof.
  intros Hn Ht Hu He Hv. destruct (standard false n Hn) as [Hf Hw].
  pose proof (restrict Ht) as Ht'. pose proof (restrict Hu) as Hu'.
  rewrite (view_exact Hn Hf Hw Ht'), (view_exact Hn Hf Hw Hu') in Hv.
  pose proof (stage_bound Ht') as Hs. pose proof (stage_bound Hu') as Hr.
  unfold distinguished,state in *. destruct (phase_of n t), (phase_of n u);
    destruct (usable n t), (usable n u); try discriminate; try reflexivity;
    cbn [bounded_stage] in Hs,Hr.
  all: match goal with
  | V : observe_stage _ _ ?x = observe_stage _ _ ?y |- _ =>
    assert (Ex : x=y) by (apply (@eager_unique n n x y);
      [cbn [eager_state]; lia|exact V|assumption|assumption]); congruence
  end.
Qed.
Lemma state_eq n t u :
  distinguished n t = distinguished n u -> state n t = state n u.
Proof.
  unfold distinguished,state.
  destruct (phase_of n t),(phase_of n u),(usable n t),(usable n u); congruence.
Qed.
Lemma compatible n : 0<n -> AxiomColors.respects (law n) (view (base n false n)) (state n).
Proof.
  intros Hn t u Ht Hu E V. pose proof (distinguishes Hn Ht Hu E V) as H.
  split.
  - apply filter_ext; intro e.
    assert (He : Raw.permit (law n) t e = true <-> Raw.permit (law n) u e = true).
    { rewrite (Raw.permit_exact _ Ht), (Raw.permit_exact _ Hu).
      split;intro He;[exact (proj1 (@same n t u e Ht Hu H He))|
                         exact (proj1 (@same n u t e Hu Ht (eq_sym H) He))]. }
    destruct (Raw.permit _ t _),(Raw.permit _ u _); intuition discriminate.
  - intros e Hin. apply (Raw.menu_exact _ Ht) in Hin. apply state_eq.
    exact (proj2 (@same n t u e Ht Hu H Hin)).
Qed.
Theorem small_machine n : 0<n ->
  Unrestricted.fits (law n) (Budget 4 n (3*n)) (machine n).
Proof.
  intro Hn. destruct (standard false n Hn) as [Hf Hw].
  assert (Hcover : covers_language (law n) (signature_of (base n false n))
                    (AxiomRun.branches (base n false n))).
  { intros t Ht. apply (AxiomRun.necessary (proj1 (proj1 Hf))). now apply restrict. }
  pose proof (@AxiomColors.table_correct (law n) (base n false n) (state n) Hcover (compatible Hn)) as Hs.
  destruct (achieves false n Hn) as [[_ Hp] [_ [_ Hpc]]].
  split.
  - split;[eapply AxiomMemory.sufficient; [reflexivity|exact Hs]|exact (proj2 (proj1 Hf))].
  - split; [exact Hp|]. split.
    + eapply AxiomColors.size_bound; [exact Hs|]. intros t Ht.
      change (state n t < 4). unfold state. destruct (phase_of n t),(usable n t);lia.
    + split;[exact Hpc|].
      change (traffic (FoldLaw.law n) (FoldUpper.machine n false n) <= 3*n).
      rewrite FoldCost.exact by assumption. unfold FoldCost.total,FoldCost.replies_needed;lia.
Qed.
Theorem gap n : 4<n ->
  (forall o, In o (sites (law n)) -> exists t v, legal (law n) (t++[issue o v])) /\
  (exists g, Unrestricted.compile (law n) (Budget 4 n (3*n)) = Some g) /\
  (exists g, faithful (law n) g) /\
  (forall g, faithful (law n) g -> n <= size (law n) g) /\
  (forall p r, ResourceSearch.compile (law n) (Budget (n-1) p r) = None).
Proof.
  intro H. pose proof (small_machine (n:=n) ltac:(lia)) as Hm.
  split; [apply live_sites;lia|]. split; [eapply Unrestricted.complete;exact Hm|].
  split.
  - destruct (options_complete (proj1 Hm)) as [ds [Hd _]].
    exists (install (law n) (member ds));now apply installation.
  - split;[exact (@faithful_lower n)|]. intros p r.
    destruct (ResourceSearch.compile _ _) as [g|] eqn:E;[|reflexivity].
    destruct (budget_sound _ _ E) as [[Hf _] [Hl _]].
    pose proof (faithful_lower Hf). cbn [memory_cap] in Hl. lia.
Qed.
End HeadGap.
