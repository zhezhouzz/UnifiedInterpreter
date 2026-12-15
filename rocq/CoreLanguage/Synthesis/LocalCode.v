From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Feedback.
Import ListNotations.
Set Implicit Arguments.

Module LocalCode.
Import Feedback.
Definition key := (nat * list nat)%type.
Definition key_dec (a b : key) : {a=b}+{a<>b}.
Proof. decide equality; first [apply Nat.eq_dec|apply bank_dec]. Defined.
Definition context k t e : key := (lane (owner e),received k t (lane (owner e))).
Definition needs (k : delay) (x : Raw.edge) := requires k (snd x).
Definition identify k (x : Raw.edge) := (context k (fst x) (snd x),site (owner (snd x))).
Definition requirements A k := map (identify k) (filter (needs k) (Raw.edges A)).
Definition dictionary := list (key * nat).
Fixpoint lookup (ds : dictionary) u :=
  match ds with
  | [] => None
  | (k,v)::rest => if key_dec u k then Some v else lookup rest u
  end.
Lemma lookup_ok ds u i :
  In (u,i) ds -> (forall j, In (u,j) ds -> i=j) -> lookup ds u = Some i.
Proof.
  induction ds as [|[x v] ds IH]; [contradiction|]. cbn [lookup].
  intros Hin H. destruct (key_dec u x) as [->|Hne].
  - f_equal. symmetry. apply H; now left.
  - apply IH; [destruct Hin as [E|H']; [congruence|assumption]|intros; apply H; now right].
Qed.
Lemma requests_exact A k u i : In (u,i) (requirements A k) <->
  exists t e, legal A (t++[e]) /\ requires k e = true /\ context k t e = u /\ site (owner e) = i.
Proof.
  unfold requirements. rewrite in_map_iff. split.
  - intros [[t e] [E H]]. apply filter_In in H as [Ht He]. apply Raw.edges_exact in Ht.
    unfold identify in E; cbn [fst snd] in E. injection E as <- <-. exists t,e; auto.
  - intros (t & e & Ht & He & <- & <-). exists (t,e). split; [reflexivity|].
    apply filter_In; split; [now apply Raw.edges_exact|assumption].
Qed.
Theorem determined A k t e : coherent A k -> legal A (t++[e]) -> requires k e = true ->
  lookup (requirements A k) (context k t e) = Some (site (owner e)).
Proof.
  intros H Ht He. apply lookup_ok.
  - apply requests_exact. exists t,e; auto.
  - intros i Hx. apply requests_exact in Hx as (u & a & Hu & Ha & E & <-).
    unfold context in E. injection E as Ej Ev. eapply H; [exact Ht|exact Hu|exact He|exact Ha| |]; auto.
Qed.
Fixpoint compile (ds : dictionary) (j : nat) (n : nat) (xs : list nat) : code :=
  match n with
  | 0 => Halt
  | S r =>
    match lookup ds (j,xs) with
    | None => Halt
    | Some i => Invoke i (fun v => compile ds j r (xs++[v]))
    end
  end.
Definition generate A k : program :=
  let ds := requirements A k in
  let fuel := Raw.bound A in
  fun j => compile ds j fuel [].
Lemma received_bound A k t j :
  legal A t -> length (received k t j) <= Raw.bound A.
Proof.
  intros H. unfold received. rewrite length_map. eapply Nat.le_trans;
    [apply filter_length_le|now apply legal_bound].
Qed.
Lemma before_edge A k t j e :
  legal A (t++[e]) -> length (received k t j) < Raw.bound A.
Proof.
  intro H. unfold received,Raw.bound. rewrite length_map.
  pose proof (legal_bound H) as Ha. rewrite length_app in Ha.
  pose proof (filter_length_le (informs k j) t). cbn [length] in Ha; lia.
Qed.
Lemma received_snoc k t e j : received k (t++[e]) j =
    if informs k j e then received k t j ++ [payload e] else received k t j.
Proof.
  unfold received. rewrite filter_app,map_app; cbn [filter map].
  destruct (informs _ _ _); [reflexivity|now rewrite app_nil_r].
Qed.
Theorem branch_exact A k t j :
  coherent A k -> legal A t ->
  body (generate A k) k t j =
    compile (requirements A k) j (Raw.bound A - length (received k t j)) (received k t j).
Proof.
  intro H. induction t using rev_ind; intro Ht.
  - cbn [received filter map length]. rewrite Nat.sub_0_r. reflexivity.
  - assert (Hu : legal A t) by (apply legal_snoc in Ht; tauto).
    specialize (IHt Hu). unfold body,follow in *. rewrite received_snoc.
    destruct (informs _ _ _) eqn:E; [|exact IHt].
    rewrite fold_left_app,IHt,length_app. cbn [length fold_left].
    unfold informs in E. apply andb_true_iff in E as [Ej Ef]. apply Nat.eqb_eq in Ej; subst j.
    pose proof (before_edge k t (lane (owner x)) x Ht) as Hb.
    replace (Raw.bound A - length (received k t (lane (owner x)))) with
      (S (Raw.bound A - (length (received k t (lane (owner x))) + 1))) by lia.
    cbn [compile]. fold (context k t x). rewrite (@determined A k t x H Ht (feedback_requires k x Ef)).
    reflexivity.
Qed.
Theorem suffices A k :
  ready A k -> coherent A k -> supports A k (generate A k).
Proof.
  intros Hr H t e Ht. split; [apply Hr; assumption|]. intro He.
  rewrite (branch_exact _ H (proj1 (proj1 (legal_snoc _ _ _) Ht))).
  pose proof (before_edge k t (lane (owner e)) e Ht) as Hb.
  destruct (Raw.bound A - length (received k t (lane (owner e)))) eqn:E; [lia|].
  cbn [compile]. fold (context k t e). rewrite (@determined A k t e H Ht He). reflexivity.
Qed.
Theorem realizable A k :
  (exists p, supports A k p) <-> ready A k /\ coherent A k.
Proof.
  split; [intros [p H]; exact (control_necessary H)|].
  intros [Hr H]. exists (generate A k). now apply suffices.
Qed.
End LocalCode.
