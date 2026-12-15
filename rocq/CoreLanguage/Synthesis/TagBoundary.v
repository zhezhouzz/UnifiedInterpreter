From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.Base Require Import Free.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export SchedulerTags.
Import ListNotations.
Set Implicit Arguments.

Module TagBoundary.
Import SchedulerTags AxiomRun.

Definition dynamic A k :=
  forall t, legal A t -> forall a,
  exists select : nat -> option event,
  forall e, legal A (t++[e]) -> public e = a -> exists i, i<k /\ select i = Some e.
Definition group_size xs a := length (outcomes xs a).
Definition capacity A :=
  fold_right Nat.max 0 (map (fun x => group_size (Raw.menu A (fst x)) (public (snd x))) (Raw.edges A)).
Lemma candidates A t a e : legal A t ->
  (In e (outcomes (Raw.menu A t) a) <-> legal A (t++[e]) /\ public e = a).
Proof.
  intro Ht. unfold outcomes. rewrite nodup_In,filter_In,(Raw.menu_exact e Ht).
  destruct (action_dec _ _); intuition discriminate.
Qed.
Lemma capacity_ok A t a : legal A t -> group_size (Raw.menu A t) a <= capacity A.
Proof.
  intro Ht. unfold group_size. destruct (outcomes _ _) as [|e xs] eqn:E; [apply Nat.le_0_l|].
  assert (H : In e (outcomes (Raw.menu A t) a)) by (rewrite E;now left).
  apply (candidates a e Ht) in H as [He <-].
  assert (Hmax : capacity A <= capacity A) by reflexivity.
  unfold capacity in Hmax at 1.
  pose proof (proj1 (max_iff _ _ _) Hmax (t,e) (proj2 (Raw.edges_exact _ _ _) He)) as Hb.
  unfold group_size in Hb; cbn [fst snd] in Hb. now rewrite E in Hb.
Qed.
Theorem dynamic_exact A k : capacity A <= k <-> dynamic A k.
Proof.
  split.
  - intros H t Ht a. exists (nth_error (outcomes (Raw.menu A t) a)).
    intros e He Hp. assert (Hin : In e (outcomes (Raw.menu A t) a)) by (now apply candidates).
    apply In_nth_error in Hin as [i Hi]. exists i; split; [|assumption].
    eapply Nat.lt_le_trans; [|exact (Nat.le_trans _ _ _ (capacity_ok a Ht) H)].
    apply nth_error_Some. congruence.
  - intro H. unfold capacity. apply max_iff. intros [t e] Hin. apply Raw.edges_exact in Hin.
    assert (Ht : legal A t) by (apply legal_snoc in Hin; tauto).
    destruct (H t Ht (public e)) as [select Hsel]. unfold group_size. cbn [fst snd].
    rewrite <- (length_map (@Some event) (outcomes (Raw.menu A t) (public e))).
    rewrite <- (length_seq k 0),<- (length_map select). apply NoDup_incl_length.
    + apply some_injective,NoDup_nodup.
    + intros x Hx. apply in_map_iff in Hx as [u [<- Hu]].
      apply (candidates _ _ Ht) in Hu as [Hu Hp].
      destruct (Hsel _ Hu Hp) as [i [Hi E]]. apply in_map_iff. exists i; split; [auto|apply in_seq; lia].
Qed.
Definition key (c : tag) e := (public e,c e).
Definition key_dec (x y : action * nat) : {x=y}+{x<>y}.
Proof. decide equality; first [apply Nat.eq_dec|apply action_dec]. Defined.
Definition decode c xs u := find (fun e => if key_dec (key c e) u then true else false) xs.
Lemma decode_exact A c : safe A c ->
  forall t e, legal A (t++[e]) -> decode c (Raw.menu A t) (key c e) = Some e.
Proof.
  intros H t e He. assert (Ht : legal A t) by (apply legal_snoc in He; tauto).
  unfold decode. destruct (find _ _) as [a|] eqn:E.
  - apply find_some in E as [Ha E]. destruct (key_dec _ _) as [K|]; [|discriminate].
    unfold key in K. injection K as Hp Hk. f_equal. apply (H t); [|assumption].
    unfold coenabled. apply (Raw.menu_exact _ Ht) in Ha. auto.
  - assert (Hin : In e (Raw.menu A t)) by (now apply Raw.menu_exact).
    pose proof (find_none _ _ E e Hin) as F. cbv beta in F.
    destruct (key_dec (key c e) (key c e)); congruence.
Qed.
(* 解码器可以读取整个历史。即使放宽到这个范围，冲突条件仍然必要。 *)
Definition decodable A c :=
  exists f : word -> action * nat -> option event,
    forall t e, legal A (t++[e]) -> f t (key c e) = Some e.
Theorem decode_iff A c : decodable A c <-> safe A c.
Proof.
  split.
  - intros [f H] t e a [He [Ha Hp]] E. specialize (H _ _ He) as F. specialize (H _ _ Ha).
    unfold key in *. rewrite Hp,E in F; congruence.
  - intro H. exists (fun t => decode c (Raw.menu A t)). now apply decode_exact.
Qed.
Theorem compatible A k c : static A k c -> capacity A <= k.
Proof.
  intros [Hb Hs]. apply dynamic_exact. intros t Ht a.
  exists (fun i => decode c (Raw.menu A t) (a,i)). intros e He <-.
  exists (c e); split; [apply Hb; exists t; assumption|now apply decode_exact].
Qed.
Definition token := (action * nat)%type.
Inductive request : Type -> Type :=
| Choose (menu : list token) : request (option token).
Definition schedule c xs : computation request result :=
  Trigger (Choose (map (key c) (nodup event_dec xs))) (fun r =>
    Free.Return (match r with
    | None => HaltNow
    | Some u => match decode c xs u with None => NoStep | Some e => Take e end
    end)).
Definition service S := forall X, request X -> S -> X * S.
Fixpoint handle {X} (h : service X) s (p : computation request result) :=
  match p with
  | Free.Return HaltNow => Stop
  | Free.Return NoStep => Block
  | Free.Return (Take e) => Pick e s
  | Trigger a k => let '(r,u) := h _ a s in handle h u (k r)
  end.
Definition policy_for {X} c (h : service X) : policy X := fun s xs => handle h s (schedule c xs).
Definition scripted : service (list token) :=
  fun X r => match r in request Y return list token -> Y * list token with
  | Choose _ => fun s => match s with [] => (None,[]) | u::us => (Some u,us) end
  end.
Lemma replay_from A c t w : safe A c -> legal A (t++w) ->
  Raw.reference A (policy_for c scripted) (S (length w)) (map (key c) w) t = (Stopped,w).
Proof.
  intro H. induction w as [|e es IH] in t |- *; intro Hw; [reflexivity|].
  assert (He : legal A (t++[e])) by (apply Raw.prefix with es; now rewrite <- app_assoc).
  assert (Ht : legal A t) by (apply legal_snoc in He; tauto).
  assert (Hstep : policy_for c scripted (key c e::map (key c) es) (Raw.menu A t) =
                  Pick e (map (key c) es)).
  { unfold policy_for,schedule; cbn [handle scripted]. now rewrite (decode_exact H t e He). }
  remember (S (length es)) as m. change (S (length (e::es))) with (S (S (length es))).
  rewrite <- Heqm. cbn [Raw.reference map]. rewrite Hstep,(proj2 (Raw.permit_exact _ Ht) He).
  now rewrite IH by (now rewrite <- app_assoc).
Qed.
Theorem replay A g c : correct A g -> safe A c ->
  forall t, launch g (policy_for c scripted) (S (length t)) (map (key c) t) = (Stopped,t)
     <-> legal A t.
Proof.
  intros [_ H] Hs t. rewrite H. split; [|exact (@replay_from A c [] t Hs)].
  intro E. pose proof (Raw.reference_sound (policy_for c scripted) (S (length t)) (map (key c) t)
    (empty_legal A)) as Ht. now rewrite E in Ht.
Qed.
Fixpoint record A t w :=
  match w with
  | [] => []
  | e::es => instruction (Raw.menu A t) e ++ record A (t++[e]) es
  end.
Lemma recorded_from A t w : legal A (t++w) ->
  Raw.reference A (adapt recorded) (S (length w)) (record A t w) t = (Stopped,w).
Proof.
  induction w as [|e es IH] in t |- *; intro Hw; [reflexivity|].
  assert (He : legal A (t++[e])) by (apply Raw.prefix with es; now rewrite <- app_assoc).
  assert (Ht : legal A t) by (apply legal_snoc in He; tauto).
  assert (Hin : In e (outcomes (Raw.menu A t) (public e))) by (now apply candidates).
  remember (S (length es)) as m. change (S (length (e::es))) with (S (S (length es))).
  rewrite <- Heqm. cbn [Raw.reference record]. rewrite recorded_step by assumption.
  rewrite (proj2 (Raw.permit_exact e Ht) He). now rewrite IH by (now rewrite <- app_assoc).
Qed.
Theorem dynamic_replay A g : correct A g -> forall t,
  launch g (adapt recorded) (S (length t)) (record A [] t) = (Stopped,t) <-> legal A t.
Proof.
  intros [_ H] t. rewrite H. split; [|exact (@recorded_from A [] t)].
  intro E. pose proof (Raw.reference_sound (adapt recorded) (S (length t)) (record A [] t)
    (empty_legal A)) as Ht. now rewrite E in Ht.
Qed.
End TagBoundary.
