From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export LocalGuard.
Import ListNotations.
Set Implicit Arguments.

Module Guarded.
Import Feedback AxiomAPI AxiomRun AxiomSynthesis StaticFeedback LocalGuard.

Definition next rs j (xs : list nat) := select rs j (length xs) (last xs 0).
Lemma feedback_site A k t e : protected A k -> certify (source A k) = true ->
  legal A (t++[e]) -> feedback k e = true ->
  next (source A k) (lane (owner e)) (received k t (lane (owner e))) = Some (site (owner e)).
Proof.
  intros H Hv Ht He. destruct (finish e) eqn:E.
  - apply (@stable_while_waiting A k (next (source A k)) H).
    + intros u a Hu Ha; exact (@select_exact A k u a H Hv Hu Ha).
    + apply legal_snoc in Ht; tauto.
    + apply (at_most_one H (proj1 (proj1 (legal_snoc _ _ _) Ht))).
      unfold feedback in He. rewrite E in He.
      split; [reflexivity|]. split; [destruct (k (owner e)); [reflexivity|discriminate]|exact (closed_before Ht E)].
  - exact (@select_exact A k t e H Hv Ht E).
Qed.
Fixpoint build rs j fuel n v : code :=
  match fuel with
  | 0 => Halt
  | S i =>
    match select rs j n v with
    | None => Halt
    | Some s => Invoke s (fun y => build rs j i (S n) y)
    end
  end.
Definition program_of A k : program :=
  let rs := source A k in
  let fuel := Raw.bound A in
  fun j => build rs j fuel 0 0.
Lemma body_exact A k t j :
  protected A k -> certify (source A k) = true -> legal A t ->
  let xs := received k t j in
  body (program_of A k) k t j =
    build (source A k) j (Raw.bound A - length xs) (length xs) (last xs 0).
Proof.
  intros H Hv. induction t using rev_ind; intro Ht; cbv zeta.
  - cbn [received filter map length]. rewrite Nat.sub_0_r. reflexivity.
  - specialize (IHt (proj1 (proj1 (legal_snoc _ _ _) Ht))).
    unfold body,follow in *. rewrite LocalCode.received_snoc.
    destruct (informs _ _ _) eqn:E; [|exact IHt].
    rewrite fold_left_app, IHt,length_app,last_last. cbn [length fold_left].
    unfold informs in E. apply andb_true_iff in E as [Ej Ef]. apply Nat.eqb_eq in Ej; subst j.
    pose proof (LocalCode.before_edge k t (lane (owner x)) x Ht) as Hb.
    replace (Raw.bound A - length (received k t (lane (owner x)))) with
      (S (Raw.bound A - (length (received k t (lane (owner x))) + 1))) by lia.
    cbn [build]. unfold next in *.
    pose proof (@feedback_site A k t x H Hv Ht Ef) as Hs. unfold next in Hs.
    now rewrite Hs,Nat.add_1_r.
Qed.
Theorem from_guards A k : protected A k -> certify (source A k) = true ->
  supports A k (program_of A k).
Proof.
  intros H Hv. apply supported;[assumption|]. intros t e Ht He.
  rewrite (body_exact _ H Hv (proj1 (proj1 (legal_snoc _ _ _) Ht))).
  pose proof (LocalCode.before_edge k t (lane (owner e)) e Ht) as Hb.
  destruct (Raw.bound A - length (received k t (lane (owner e)))) eqn:E; [lia|].
  cbn [build]. rewrite (@select_exact A k t e H Hv Ht He). reflexivity.
Qed.

(* 采用字母表中可能返回的值，避免为了缩小类型而枚举全局前缀。 *)
Definition values A k o :=
  nodup Nat.eq_dec (map payload (filter (AxiomAPI.matches_phase k o) (alphabet A))).
Definition descriptor A k o :=
  Desc (choose (values A k o)) (if k o then Await else if has_end A o then Split else Atomic).
Definition table_of A k := map (fun o => (o,descriptor A k o)) (sites A).
Definition interface A k := lookup (table_of A k).
Lemma entry A k o : In o (sites A) -> interface A k o = descriptor A k o.
Proof. apply lookup_map. Qed.
Lemma timing A k : permitted A k -> forall o, waiting (interface A k) o = k o.
Proof.
  intros H o. unfold waiting. destruct (in_dec slot_dec o (sites A)) as [Hin|Hout].
  - rewrite entry by assumption. cbn [descriptor boundary]. now destruct (k o), (has_end A o).
  - assert (E : k o = false) by
      (apply not_true_iff_false; intro E; apply H in E; apply filter_In in E; tauto).
    unfold interface. rewrite default_lookup; [now rewrite E|].
    unfold table_of. rewrite map_map. cbn [fst]. now rewrite map_id.
Qed.
Lemma types A k : permitted A k -> enough A (interface A k).
Proof.
  intros H t e Ht He. unfold feedback in He. rewrite (timing H) in He.
  rewrite entry by (now apply (event_site t)).
  apply choose_covers,nodup_In,in_map. apply filter_In; split.
  - apply legal_snoc in Ht as [_ [Hin _]]. exact Hin.
  - unfold AxiomAPI.matches_phase. rewrite andb_true_iff,same_spec. auto.
Qed.
Definition generate A k :=
  let c := specialize_circuit A in
  Artifact (alphabet A) (table_of A k) (program_of A k) [] (image A [])
           (fun m e => transition c e m).
Theorem correct_for A k : permitted A k -> protected A k ->
  certify (source A k) = true -> valid A (generate A k).
Proof.
  intros Hp H Hv. split.
  - apply (@AxiomMemory.sufficient A (generate A k) (image A)); [reflexivity|].
    split;[reflexivity|]. split.
    + change (covers_language A (interface A k) (program_of A k)).
      apply covers_iff. split; [|now apply types].
      eapply same_support; [intro o; symmetry; apply (timing Hp)|]. now apply from_guards.
    + intros t Ht e.
      change (transition (specialize_circuit A) e (image A t ++ []) =
               if Raw.permit A t e then Some (image A (t++[e])) else None).
      rewrite app_nil_r,specialized_exact. apply transition_exact.
  - change (permitted A (waiting (interface A k))).
    intros o E. rewrite timing in E by assumption. now apply Hp.
Qed.
Definition compile A :=
  let k := choice A in
  if certify (source A k) then Some (generate A k) else None.
Theorem success A g : compile A = Some g -> valid A g.
Proof.
  unfold compile. destruct (certify _) eqn:E; [|discriminate].
  intro H;injection H as <-. now apply correct_for;auto using allowed_wait,safe.
Qed.
Theorem exact A g : compile A = Some g ->
  (forall (X : Type) (pi : policy X) n s,
      launch g pi n s = Raw.reference A pi n s []) /\
  forall t, launch g script (S (length t)) t = (Stopped,t) <-> legal A t.
Proof.
  intros H. destruct (success _ H) as [Hc _]. split;[exact (proj2 Hc)|now apply replay].
Qed.
End Guarded.
