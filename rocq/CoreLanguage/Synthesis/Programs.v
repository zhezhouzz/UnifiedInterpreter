From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Registers.
Import ListNotations.
Set Implicit Arguments.

(* 源程序只规定发起的顺序和对载荷的依赖。每个分支有自己的动态位置。 *)
Inductive code :=
| Halt
| Invoke (location : nat) (rest : nat -> code).
Definition program := nat -> code.
Definition branches (xs : list code) : program := fun j => nth j xs Halt.
Definition position (c : code) :=
  match c with Halt => None | Invoke i _ => Some i end.
Definition resume (c : code) (v : nat) :=
  match c with Halt => Halt | Invoke _ k => k v end.
Definition starts_on j e := negb (finish e) && Nat.eqb (lane (owner e)) j.
Definition local_events j t := filter (starts_on j) t.
Definition after (p : program) (t : list event) (j : nat) :=
  fold_left (fun c e => resume c (payload e)) (local_events j t) (p j).
Definition at_site (c : code) (i : nat) :=
  match position c with None => false | Some l => Nat.eqb l i end.
Definition permitted p t e :=
  finish e || at_site (after p t (lane (owner e))) (site (owner e)).
Definition follows (p : program) t : Prop :=
  forall u e w, t = u ++ e :: w -> permitted p u e = true.
Definition denotes A p t := legal A t /\ follows p t.

Lemma after_snoc p t e j :
  after p (t ++ [e]) j =
  if starts_on j e then resume (after p t j) (payload e) else after p t j.
Proof.
  unfold after, local_events. rewrite filter_app, fold_left_app.
  cbn [filter]. now destruct (starts_on j e).
Qed.
Lemma follows_snoc p t e : follows p (t ++ [e]) <-> follows p t /\ permitted p t e = true.
Proof.
  split.
  - intro H. split.
    + intros u a v ->. apply (H u a (v ++ [e])). now rewrite <- app_assoc.
    + apply (H t e []); reflexivity.
  - intros [H He] u a w Eq. destruct (snoc_split t e u a w Eq) as [(-> & -> & _)|[v [Hv _]]]; eauto.
Qed.
Lemma denotes_snoc A p t e :
  denotes A p (t ++ [e]) <-> denotes A p t /\ allowed A t e /\ permitted p t e = true.
Proof. unfold denotes. rewrite legal_snoc, follows_snoc. tauto. Qed.
Lemma denotes_nil A p : denotes A p [].
Proof.
  split; [apply empty_legal|]. intros [|a u] e v H; discriminate.
Qed.
Lemma denotes_prefix A p t u : denotes A p (t ++ u) -> denotes A p t.
Proof.
  induction u using rev_ind; [now rewrite app_nil_r|].
  rewrite app_assoc, denotes_snoc. tauto.
Qed.

(* 分支投影的独立归纳定义，允许停在任意请求前。 *)
Inductive accepts : code -> list event -> Prop :=
| EmptyBranch c : accepts c []
| CallBranch i k e es : site (owner e) = i -> accepts (k (payload e)) es ->
    accepts (Invoke i k) (e :: es).
Lemma accepts_snoc c xs e : accepts c (xs ++ [e]) <->
    accepts c xs /\ at_site (fold_left (fun b a => resume b (payload a)) xs c)
                             (site (owner e)) = true.
Proof.
  revert c; induction xs as [|a xs IH]; intros [|i k]; cbn [app fold_left resume at_site position].
  - split; [intro H; inversion H|intros [_ H]; discriminate].
  - rewrite Nat.eqb_eq. split.
    + intro H. inversion H; subst; split; [constructor|reflexivity].
    + intros [_ ->]. constructor; [reflexivity|constructor].
  - split; [intro H; inversion H|intros [H _]; inversion H].
  - split.
    + intro H. inversion H; subst.
      match goal with Hrest : accepts _ (_ ++ _) |- _ => apply IH in Hrest as [Ha Hb] end.
      split; [constructor; auto|assumption].
    + intros [H Ha]. inversion H; subst. constructor; [reflexivity|]. apply IH; auto.
Qed.
Lemma follows_projection p t :
  follows p t <-> forall j, accepts (p j) (local_events j t).
Proof.
  induction t using rev_ind.
  - split; [intro; intro; constructor|]. intro. apply (proj2 (denotes_nil (Theory [] []) p)).
  - rewrite follows_snoc, IHt. unfold local_events.
    split.
    + intros [H Hp] j. rewrite filter_app; cbn [filter].
      destruct (starts_on j x) eqn:Hs; [|rewrite app_nil_r; apply H].
      apply accepts_snoc. split; [apply H|].
      unfold starts_on in Hs. rewrite andb_true_iff, negb_true_iff, Nat.eqb_eq in Hs.
      destruct Hs as [He <-]. unfold permitted in Hp. rewrite He in Hp; exact Hp.
    + intro H. split.
      * intro j. specialize (H j). rewrite filter_app in H; cbn [filter] in H.
        destruct (starts_on j x); [apply accepts_snoc in H; tauto|now rewrite app_nil_r in H].
      * unfold permitted. destruct (finish x) eqn:Hf; [reflexivity|].
        specialize (H (lane (owner x))). rewrite filter_app in H; cbn [filter] in H.
        unfold starts_on in H. rewrite Hf, Nat.eqb_refl in H. cbn in H.
        apply accepts_snoc in H as [_ H]. exact H.
Qed.

(* 决策程序按合法前缀扩展。列表长度的上界来自唯一性，程序不提供展开预算。 *)
Definition admitted A p t e :=
  enabled A (fun q => meaning q t) e && permitted p t e.
Lemma admitted_exact A p t e : denotes A p t ->
  (admitted A p t e = true <-> denotes A p (t ++ [e])).
Proof. intro H; unfold admitted; rewrite andb_true_iff, requirements_exact, denotes_snoc. tauto. Qed.
Fixpoint paths (A : theory) (p : program) (n : nat) (t : list event) : list (list event) :=
  t :: match n with
       | 0 => []
       | S k => flat_map (fun e => if admitted A p t e then paths A p k (t ++ [e]) else [])
                    (alphabet A)
       end.
Definition domain A p := paths A p (length (alphabet A)) [].
Lemma paths_sound A p n t u :
  denotes A p t -> In u (paths A p n t) -> denotes A p u.
Proof.
  revert t. induction n; intros t H; cbn [paths]; [intros [<-|[]]; auto|].
  intros [<-|Hu]; [auto|]. apply in_flat_map in Hu as [e [_ Hu]].
  destruct (admitted A p t e) eqn:He; [|contradiction].
  eapply IHn; [|exact Hu]. now apply admitted_exact.
Qed.
Lemma paths_cover A p n t u :
  denotes A p (t ++ u) -> length u <= n -> In (t ++ u) (paths A p n t).
Proof.
  revert t u. induction n; intros t [|e u] H Hlen; cbn [length] in Hlen; try lia;
    try (rewrite app_nil_r; now left).
  right. apply in_flat_map. exists e.
  assert (He : denotes A p (t ++ [e])).
  { apply denotes_prefix with u. rewrite <- app_assoc. exact H. }
  split.
  - apply denotes_snoc in He as [_ [[Hin _] _]]. exact Hin.
  - assert (Ha : admitted A p t e = true).
    { apply admitted_exact; [eapply denotes_prefix; eassumption|assumption]. }
    rewrite Ha. replace (t ++ e :: u) with ((t ++ [e]) ++ u) in * by (rewrite <- app_assoc; auto).
    apply IHn; [exact H|lia].
Qed.
Theorem domain_exact A p t : In t (domain A p) <-> denotes A p t.
Proof.
  split; [apply paths_sound, denotes_nil|]. intro H.
  change (In ([] ++ t) (paths A p (length (alphabet A)) [])).
  apply paths_cover; [assumption|apply legal_bound; apply H].
Qed.

(* 某个发起尚未完成，只由迹的集合成员关系定义。 *)
Definition outstanding o t :=
  In (o,false) (map point t) /\ ~ In (o,true) (map point t).
Definition seen o f t := existsb (matches (phase o f)) t.
Lemma seen_exact o f t : seen o f t = true <-> In (o,f) (map point t).
Proof.
  unfold seen; rewrite existsb_exists,in_map_iff. split.
  - intros [x [Hx He]]. apply matches_phase in He. eauto.
  - intros [x [He Hx]]. apply matches_phase in He. eauto.
Qed.
Definition open_at o t := seen o false t && negb (seen o true t).
Lemma open_at_exact o t : open_at o t = true <-> outstanding o t.
Proof.
  unfold open_at, outstanding. rewrite andb_true_iff, negb_true_iff, <- not_true_iff_false,
    !seen_exact. reflexivity.
Qed.
Definition overlap o (t : list event) e :=
  outstanding o t /\ starts_on (lane o) e = true.
Definition need_early A p o :=
  exists t e, denotes A p (t ++ [e]) /\ overlap o t e.
Definition overlapb o t e := open_at o t && starts_on (lane o) e.
Definition early A p o :=
  existsb (fun t => existsb (fun e => admitted A p t e && overlapb o t e) (alphabet A))
    (domain A p).
Theorem early_exact A p o : early A p o = true <-> need_early A p o.
Proof.
  unfold early, need_early. rewrite existsb_exists. split.
  - intros [t [Ht H]]. apply domain_exact in Ht. apply existsb_exists in H as [e [_ He]].
    rewrite andb_true_iff, admitted_exact in He by assumption.
    unfold overlapb in He; rewrite andb_true_iff, open_at_exact in He.
    now exists t,e.
  - intros (t & e & H & [Ho He]). exists t.
    assert (Ht : denotes A p t) by (apply denotes_snoc in H; tauto).
    split; [now apply domain_exact|]. apply existsb_exists. exists e; split.
    + apply denotes_snoc in H as [_ [[Hin _] _]]; exact Hin.
    + unfold overlapb. rewrite !andb_true_iff, open_at_exact, admitted_exact by assumption. auto.
Qed.
