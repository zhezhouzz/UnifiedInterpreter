From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Conflicts.
Import ListNotations.
Set Implicit Arguments.

(* 兄弟分支按第一项能区分冲突的特征划分，避免反复枚举同一集合的排列。 *)
Fixpoint alternatives (pool options : list feature) : list (feature * list feature) :=
  match options with
  | [] => []
  | f :: rest => (f,pool) :: alternatives (remove feature_dec f pool) rest
  end.
Lemma alt_member pool options f small : In (f,small) (alternatives pool options) ->
  In f options /\ incl small pool.
Proof.
  revert pool. induction options as [|x rest IH]; intros pool H; [contradiction|].
  destruct H as [H|H].
  - injection H as -> ->. split; [now left|apply incl_refl].
  - apply IH in H as [Hin Hsub]. split; [now right|].
    intros a Ha. apply Hsub in Ha. apply in_remove in Ha. tauto.
Qed.
Lemma alt_covers pool options ys :
  incl ys pool -> (exists f, In f options /\ In f ys) ->
  exists f small, In (f,small) (alternatives pool options) /\ In f ys /\ incl ys small.
Proof.
  revert pool. induction options as [|x rest IH]; intros pool Hsub [f [Hf Hys]]; [contradiction|].
  destruct (in_dec feature_dec x ys) as [Hin|Hout].
  - exists x,pool; split; [now left|auto].
  - assert (Hs : incl ys (remove feature_dec x pool)).
    { intros a Ha. apply in_in_remove; [congruence|auto]. }
    destruct Hf as [->|Hin]; [contradiction|].
    destruct (IH _ Hs (ex_intro _ f (conj Hin Hys))) as (y & small & H & Hy).
    exists y,small; split; [now right|assumption].
Qed.

Fixpoint solutions A p a (n : nat) pool xs : list (list feature) :=
  match diagnose A p (assemble a xs) with
  | None => [xs]
  | Some w =>
    match n with
    | 0 => []
    | S k =>
        flat_map (fun z => solutions A p a k (snd z) (fst z :: xs))
          (alternatives pool (repairs p a xs w pool))
    end
  end.
Definition within (xs pool : list feature) := NoDup xs /\ incl xs pool.
Lemma fresh_extension f xs pool : within xs pool -> In f pool -> ~In f xs ->
  within (f::xs) pool.
Proof.
  intros [Hnd Hsub] Hf Hne. split; [now constructor|].
  intros y [<-|Hin]; auto.
Qed.
Lemma solutions_sound A p a n all pool xs zs :
  incl pool all -> within xs all -> In zs (solutions A p a n pool xs) ->
  within zs all /\ feasible A p (assemble a zs).
Proof.
  revert pool xs. induction n; intros pool xs Hsub Hx; cbn [solutions];
    destruct (diagnose _ _ _) as [w|] eqn:E;
      try (intros [<-|[]]; split; [assumption|now apply diagnostic_complete]).
  - contradiction.
  - intros H; apply in_flat_map in H as [[f small] [Halt H]].
    apply alt_member in Halt as [Hf Hsmall]. apply repair_member in Hf as [Hin Hnot].
    eapply IHn; [eapply incl_tran; eassumption|apply fresh_extension; eauto|exact H].
Qed.
Theorem solutions_cover A p a n pool xs ys :
  NoDup xs -> incl xs ys -> incl ys pool -> length ys <= n + length xs ->
  feasible A p (assemble a ys) ->
  exists zs, In zs (solutions A p a n pool xs) /\ incl zs ys.
Proof.
  revert pool xs. induction n; intros pool xs Hnd Hxy Hyp Hlen Hgood; cbn [solutions];
    destruct (diagnose _ _ _) as [w|] eqn:E;
      try (exists xs; split; [now left|assumption]).
  all: apply diagnostic_sound in E;
    pose proof (repair_necessary w Hxy Hyp E Hgood) as Hneed.
  - destruct Hneed as [f [Hf Hy]]. apply repair_member in Hf as [_ Hnot].
    assert (Hsub : incl (f::xs) ys) by (intros z [<-|Hin]; auto).
    assert (Hnd' : NoDup (f::xs)) by (now constructor).
    apply (NoDup_incl_length Hnd') in Hsub. cbn in Hsub. lia.
  - destruct (alt_covers _ Hyp Hneed) as (f & small & Halt & Hin & Hsub).
    pose proof (alt_member _ _ _ _ Halt) as [Hf _]. apply repair_member in Hf as [_ Hne].
    assert (Hsub' : incl (f::xs) ys) by (intros z [<-|Hz]; auto).
    destruct (IHn small (f::xs) ltac:(now constructor) Hsub' Hsub ltac:(cbn; lia) Hgood)
      as (zs & Hz & Hzy).
    exists zs; split; [apply in_flat_map; now exists (f,small)|assumption].
Qed.

Definition frontier A p a pool := solutions A p a (length pool) pool [].
Lemma frontier_sound A p a pool xs :
  In xs (frontier A p a pool) -> within xs pool /\ feasible A p (assemble a xs).
Proof.
  apply solutions_sound; [apply incl_refl|]. split; [constructor|intros f H; contradiction].
Qed.
Theorem frontier_covers A p a pool ys :
  within ys pool -> feasible A p (assemble a ys) ->
  exists zs, In zs (frontier A p a pool) /\ incl zs ys.
Proof.
  intros [Hnd Hsub] H. apply solutions_cover; auto.
  - constructor.
  - intros x HX; contradiction.
  - rewrite Nat.add_0_r. now apply NoDup_incl_length.
Qed.
