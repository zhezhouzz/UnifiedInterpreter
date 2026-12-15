From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Quotient.
Import ListNotations.
Set Implicit Arguments.

(* 同一层内每个等价类只展开一个代表。签名只计算一次。 *)
Definition item := (stamp * word)%type.
Definition mark A qs t : item := (code_of A qs t,t).
Definition insert (x : item) (xs : list item) :=
  if existsb (fun y => if stamp_dec (fst x) (fst y) then true else false) xs
  then xs else x::xs.
Definition compact A qs ts :=
  map snd (fold_right insert [] (map (mark A qs) ts)).
Lemma compact_sound A qs ts u : In u (compact A qs ts) -> In u ts.
Proof.
  unfold compact. induction ts as [|t ts IH]; [contradiction|].
  cbn [map fold_right]. unfold insert at 1. destruct (existsb _ _); [intro H; right; auto|].
  intros [<-|H]; [now left|right; auto].
Qed.
Lemma folded_valid xs y : In y (fold_right insert [] xs) -> In y xs.
Proof.
  induction xs as [|x xs IH]; [trivial|]. cbn [fold_right]. unfold insert at 1.
  destruct (existsb _ _); cbn [In]; intuition.
Qed.
Lemma folded_covers xs x : In x xs ->
  exists y, In y (fold_right insert [] xs) /\ fst x = fst y.
Proof.
  induction xs as [|a xs IH]; [contradiction|]. cbn [fold_right]. unfold insert at 1.
  destruct (existsb _ _) eqn:E.
  - intros [<-|Hin]; [|auto]. apply existsb_exists in E as [y [Hy He]].
    destruct (stamp_dec _ _); [now exists y|discriminate].
  - intros [<-|Hin]; [exists a; split; [now left|reflexivity]|].
    destruct (IH Hin) as [y [Hy He]]. exists y; split; [now right|assumption].
Qed.
Lemma compact_covers A qs ts t : In t ts ->
  exists u, In u (compact A qs ts) /\ equivalent A qs t u.
Proof.
  intro H. destruct (folded_covers _ _ (in_map (mark A qs) ts t H)) as [y [Hy E]].
  pose proof (folded_valid _ _ Hy) as Hm. apply in_map_iff in Hm as [u [<- _]].
  exists u; split; [unfold compact; apply in_map_iff; exists (mark A qs u); auto|assumption].
Qed.
Definition successor A p t := map (fun e => t ++ [e]) (filter (admitted A p t) (alphabet A)).
Fixpoint level A p qs n :=
  match n with
  | 0 => [[]]
  | S k => compact A qs (flat_map (successor A p) (level A p qs k))
  end.
Fixpoint explore A p qs fuel front :=
  match fuel with
  | 0 => front
  | S k =>
      match front with
      | [] => []
      | _ => front ++ explore A p qs k (compact A qs (flat_map (successor A p) front))
      end
  end.
Definition reachable A p qs := explore A p qs (length (alphabet A)) [[]].
Lemma level_sound A p qs n t : In t (level A p qs n) ->
  denotes A p t /\ length t = n.
Proof.
  revert t. induction n; intros t H.
  - destruct H as [<-|[]]. auto using denotes_nil.
  - cbn [level] in H. apply compact_sound in H. apply in_flat_map in H as [u [Hu Hx]].
    apply in_map_iff in Hx as [e [<- He]]. apply filter_In in He as [_ Ha].
    destruct (IHn u Hu) as [Ht Hlen]. split; [now apply admitted_exact|].
    rewrite length_app; cbn; lia.
Qed.
Lemma level_covers A p qs t : denotes A p t ->
  exists u, In u (level A p qs (length t)) /\ equivalent A qs t u.
Proof.
  induction t using rev_ind; intro Ht.
  - exists []; split; [now left|reflexivity].
  - pose proof Ht as Hd. apply denotes_snoc in Hd as [H [[Hx _] _]].
    destruct (IHt H) as [u [Hu Eq]]. rewrite length_app, Nat.add_1_r.
    assert (Hin : In (u ++ [x]) (flat_map (successor A p) (level A p qs (length t)))).
    { apply in_flat_map. exists u. split; [assumption|].
      apply in_map_iff. exists x; split; [reflexivity|]. apply filter_In. split; [assumption|].
      rewrite <- (same_permission H (proj1 (level_sound _ _ _ _ _ Hu)) Eq).
      now apply admitted_exact. }
    destruct (compact_covers A qs _ _ Hin) as [v [Hv Ev]].
    exists v; split; [exact Hv|].
    unfold equivalent. transitivity (code_of A qs (u ++ [x])); [now apply equivalent_step|exact Ev].
Qed.
Lemma empty_level A p qs n m : n <= m -> level A p qs n = [] -> level A p qs m = [].
Proof. intros H. induction H; [auto|]. intro E. cbn [level]. now rewrite IHle. Qed.
Lemma explore_levels A p qs k n t :
  In t (explore A p qs k (level A p qs n)) <->
  exists m, n <= m <= n+k /\ In t (level A p qs m).
Proof.
  revert n. induction k; intros n.
  - cbn [explore]. split; [intro H; exists n; auto with arith|].
    intros [m [H He]]. now replace n with m by lia.
  - cbn [explore]. destruct (level A p qs n) as [|x xs] eqn:E.
    + split; [contradiction|]. intros [m [[H _] Hin]].
      rewrite (empty_level A p qs H E) in Hin. contradiction.
    + rewrite in_app_iff. rewrite <- E.
      change (compact A qs (flat_map (successor A p) (level A p qs n))) with (level A p qs (S n)).
      rewrite IHk. split.
      * intros [Hin|[m [Hm Hin]]]; [exists n|exists m]; split; auto; lia.
      * intros [m [Hm Hin]]. destruct (Nat.eq_dec n m) as [->|H].
        -- now left.
        -- right. exists m; split; [lia|assumption].
Qed.
Theorem reachable_sound A p qs t : In t (reachable A p qs) -> denotes A p t.
Proof.
  unfold reachable. change ([[]] : list word) with (level A p qs 0).
  rewrite explore_levels. intros [m [_ H]]. eapply level_sound; eassumption.
Qed.
Theorem reachable_covers A p qs t : denotes A p t ->
  exists u, In u (reachable A p qs) /\ equivalent A qs t u.
Proof.
  intro H. destruct (level_covers qs H) as [u [Hu Eq]].
  exists u; split; [|assumption].
  change (In u (explore A p qs (length (alphabet A)) (level A p qs 0))).
  apply explore_levels. exists (length t). split; [|assumption].
  split; [apply Nat.le_0_l|apply legal_bound; apply H].
Qed.
