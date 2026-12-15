From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.Base Require Import Free.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Synthesis.
Import ListNotations.
Set Implicit Arguments.

(* 调度器给出分支或完成标识。候选载荷由处理器私下计算。 *)
Inductive action := BeginAt (j : nat) | Complete (o : slot).
Definition action_dec (a b : action) : {a=b}+{a<>b}.
Proof. decide equality; first [apply Nat.eq_dec | apply slot_dec]. Defined.
Definition public e := if finish e then Complete (owner e) else BeginAt (lane (owner e)).
Definition offer (xs : list event) := nodup action_dec (map public xs).
Definition outcomes (xs : list event) a :=
  nodup event_dec (filter (fun e => if action_dec (public e) a then true else false) xs).
Definition eligible A p t a e := denotes A p (t ++ [e]) /\ public e = a.
Lemma outcomes_exact A p t a e : denotes A p t ->
  (In e (outcomes (menu A p t) a) <-> eligible A p t a e).
Proof.
  intro H. unfold outcomes,menu,eligible.
  rewrite nodup_In,!filter_In, (admitted_exact e H).
  destruct (action_dec _ _); split; try intuition discriminate.
  intros [He Ha]; split; [split; [|assumption]|reflexivity].
  apply denotes_snoc in He as [_ [[Hin _] _]]; exact Hin.
Qed.
Theorem offer_exact A p t a : denotes A p t ->
  (In a (offer (menu A p t)) <-> exists e, eligible A p t a e).
Proof.
  intro H. unfold offer,menu. rewrite nodup_In,in_map_iff.
  split.
  - intros [e [He Hx]]. apply filter_In in Hx as [_ Ha].
    exists e; split; [now apply admitted_exact|assumption].
  - intros [e [Het He]]. exists e; split; [assumption|].
    apply filter_In; split; [apply denotes_snoc in Het as [_ [[Hin _] _]]; exact Hin|].
    now apply admitted_exact.
Qed.

Definition fanout A p a t := length (outcomes (menu A p t) a).
Definition width A p a :=
  fold_right Nat.max 0 (map (fanout A p a) (reachable A p [])).
Lemma max_iff {X} (f : X -> nat) xs n :
  fold_right Nat.max 0 (map f xs) <= n <-> forall x, In x xs -> f x <= n.
Proof.
  induction xs; cbn [map fold_right In]; [split; [contradiction|lia]|].
  rewrite Nat.max_lub_iff, IHxs. split.
  - intros [H Hs] x [<-|Hin]; auto.
  - intro H; split; [apply H; now left|intros x Hin; apply H; now right].
Qed.
Lemma width_exact A p a n :
  width A p a <= n <-> forall t, denotes A p t -> fanout A p a t <= n.
Proof.
  unfold width. rewrite max_iff. split.
  - intros H t Ht. destruct (reachable_covers [] Ht) as [u [Hu E]].
    assert (Hm : menu A p t = menu A p u).
    { apply filter_ext. now apply (same_permission Ht (reachable_sound _ _ _ _ Hu) E). }
    unfold fanout; rewrite Hm; exact (H _ Hu).
  - intros H t Ht. apply H. now apply reachable_sound in Ht.
Qed.

(* 固定历史与公开动作后，解码器只有一个额外选择。量化所有解码函数。 *)
Definition budget_suffices A p a n :=
  forall t, denotes A p t ->
    exists select : nat -> option event,
      forall e, eligible A p t a e -> exists i, i<n /\ select i = Some e.
Lemma some_injective {X} (xs : list X) : NoDup xs -> NoDup (map (@Some X) xs).
Proof.
  intro H. induction H; cbn; constructor; auto.
  intro Hin. apply in_map_iff in Hin as [y [E Hy]]. injection E as ->. contradiction.
Qed.
Theorem width_minimal A p a n : width A p a <= n <-> budget_suffices A p a n.
Proof.
  rewrite width_exact. split.
  - intros H t Ht. exists (nth_error (outcomes (menu A p t) a)).
    intros e He. apply (outcomes_exact a e Ht) in He. apply In_nth_error in He as [i Hi].
    exists i; split; [|assumption]. eapply Nat.lt_le_trans; [|apply H,Ht].
    apply nth_error_Some; congruence.
  - intros H t Ht. destruct (H _ Ht) as [select Hsel]. unfold fanout.
    rewrite <- (length_map (@Some event) (outcomes (menu A p t) a)).
    rewrite <- (length_seq n 0), <- (length_map select).
    apply NoDup_incl_length.
    + apply some_injective,NoDup_nodup.
    + intros x Hx. apply in_map_iff in Hx as [e [<- He]].
      destruct (Hsel e (proj1 (outcomes_exact a e Ht) He)) as [i [Hi Hit]].
      apply in_map_iff; exists i; split; [assumption|apply in_seq; lia].
Qed.

Inductive order := Pause | Stuck | Select (a : action).
Inductive prompt : Type -> Type :=
| Schedule (actions : list action) : prompt order
| Resolve (a : action) (count : nat) : prompt nat.
Inductive result := HaltNow | NoStep | Take (e : event).
Definition select_index xs n :=
  match nth_error xs n with None => NoStep | Some e => Take e end.
Definition arbitrate xs a : computation prompt result :=
  match outcomes xs a with
  | [] => Free.Return NoStep
  | [e] => Free.Return (Take e)
  | e::f::rest =>
      Trigger (Resolve a (length (e::f::rest))) (fun i => Free.Return (select_index (e::f::rest) i))
  end.
Definition choose_next xs : computation prompt result :=
  Trigger (Schedule (offer xs)) (fun choice =>
    match choice with
    | Pause => Free.Return HaltNow
    | Stuck => Free.Return NoStep
    | Select a => arbitrate xs a
    end).
Definition service S := forall X, prompt X -> S -> X * S.
Fixpoint respond {S} (h : service S) (s : S) (c : computation prompt result) : decision S :=
  match c with
  | Free.Return HaltNow => Stop
  | Free.Return NoStep => Block
  | Free.Return (Take e) => Pick e s
  | Trigger r k => let '(x,s') := h _ r s in respond h s' (k x)
  end.
Definition adapt {S} (h : service S) : policy S := fun s xs => respond h s (choose_next xs).
Definition drive {S} (g : artifact) p (h : service S) n s := launch g p (adapt h) n s.
Theorem drive_exact {S} c A p (h : service S) n s :
  drive (generate c A p) p h n s = reference A p (adapt h) n s [].
Proof. apply policy_preservation. Qed.

Inductive input := Action (a : action) | Rank (i : nat).
Definition recorded : service (list input) :=
  fun X r =>
    match r in prompt X' return list input -> X' * list input with
    | Schedule _ => fun s =>
        match s with [] => (Pause,[]) | Action a::rest => (Select a,rest)
                   | Rank _::_ => (Stuck,s) end
    | Resolve _ count => fun s =>
        match s with Rank i :: rest => (i,rest) | _ => (count,s) end
    end.
Fixpoint rank e xs :=
  match xs with [] => 0 | x::rest => if event_dec e x then 0 else S (rank e rest) end.
Lemma rank_ok e xs : In e xs -> nth_error xs (rank e xs) = Some e.
Proof.
  induction xs as [|x xs IH]; [contradiction|]. cbn [rank].
  destruct (event_dec e x) as [->|H]; [reflexivity|].
  intros [E|Hin]; [congruence|auto].
Qed.
Definition instruction xs e :=
  let ys := outcomes xs (public e) in
  Action (public e) :: match ys with _::_::_ => [Rank (rank e ys)] | _ => [] end.
Lemma recorded_step xs e rest : In e (outcomes xs (public e)) ->
  adapt recorded (instruction xs e ++ rest) xs = Pick e rest.
Proof.
  unfold adapt,instruction,choose_next. cbn [respond app recorded].
  unfold arbitrate. destruct (outcomes xs (public e)) as [|x [|y ys]]; [contradiction| |].
  - intros [<-|[]]; reflexivity.
  - intro H. cbn [app respond recorded]. unfold select_index. now rewrite (rank_ok _ _ H).
Qed.
Fixpoint certificate A p t w :=
  match w with
  | [] => []
  | e::es => instruction (menu A p t) e ++ certificate A p (t ++ [e]) es
  end.
Lemma recorded_reference A p t w : denotes A p (t ++ w) ->
  reference A p (adapt recorded) (S (length w)) (certificate A p t w) t = (Stopped,w).
Proof.
  revert t; induction w as [|e es IH]; intros t Ht; [reflexivity|].
  assert (Hpre : denotes A p t) by (eapply denotes_prefix; eauto).
  assert (He : denotes A p (t ++ [e])) by (apply denotes_prefix with es; now rewrite <- app_assoc).
  assert (Hin : In e (outcomes (menu A p t) (public e))) by
    (apply outcomes_exact; [assumption|split; auto]).
  remember (S (length es)) as n. change (S (length (e::es))) with (S (S (length es))).
  rewrite <- Heqn. cbn [reference certificate].
  rewrite recorded_step by assumption. rewrite (proj2 (admitted_exact e Hpre) He).
  now rewrite IH by (now rewrite <- app_assoc).
Qed.
Theorem public_replay c A p t :
  drive (generate c A p) p recorded (S (length t)) (certificate A p [] t) = (Stopped,t) <->
  denotes A p t.
Proof.
  rewrite drive_exact. split.
  - intro H. pose proof (proj1 (reference_sound (adapt recorded) (S (length t)) (certificate A p [] t)
                          (denotes_nil A p))) as Hd. now rewrite H in Hd.
  - intros H. now apply recorded_reference.
Qed.

Theorem no_choice_needed A p a :
  width A p a <= 1 <->
  forall t, denotes A p t -> forall e, eligible A p t a e ->
     arbitrate (menu A p t) a = Free.Return (Take e).
Proof.
  rewrite width_exact. split.
  - intros H t Ht e He. specialize (H _ Ht). unfold fanout in H. unfold arbitrate.
    apply (outcomes_exact a e Ht) in He.
    destruct (outcomes _ _) as [|x [|y xs]]; [contradiction| |cbn in H; lia].
    destruct He as [<-|[]]; reflexivity.
  - intros H t Ht. unfold fanout.
    assert (G : forall e, In e (outcomes (menu A p t) a) ->
                   arbitrate (menu A p t) a = Free.Return (Take e)).
    { intros e He. apply H; [assumption|now apply outcomes_exact]. }
    unfold arbitrate in G. destruct (outcomes _ _) as [|x [|y xs]]; cbn; try lia.
    specialize (G x (or_introl eq_refl)). discriminate.
Qed.
