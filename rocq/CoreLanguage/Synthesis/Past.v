From Stdlib Require Import List Bool PeanoNat Lia.
Import ListNotations.
Set Implicit Arguments.

(* 一次动态调用由分支和位置共同命名。每个位置至多发起一次和完成一次。 *)
Record slot := Slot { lane : nat; site : nat }.
Record event := Evt { owner : slot; finish : bool; payload : nat }.
Definition issue o v := Evt o false v.
Definition done o v := Evt o true v.
Definition point e := (owner e, finish e).
Definition slot_dec (a b : slot) : {a=b}+{a<>b}.
Proof. decide equality; apply Nat.eq_dec. Defined.
Definition event_dec (a b : event) : {a=b}+{a<>b}.
Proof. decide equality; first [apply Nat.eq_dec | apply Bool.bool_dec | apply slot_dec]. Defined.
Definition same (a b : slot) : bool := if slot_dec a b then true else false.
Lemma same_spec a b : same a b = true <-> a=b.
Proof. unfold same; destruct (slot_dec a b); intuition discriminate. Qed.

(* 选择器是当前事件上的封闭语法，不接收状态或历史参数。 *)
Inductive test :=
| Any | Is (o : slot) | Lane (j : nat) | Closing | Carries (v : nat)
| Both (p q : test) | Either (p q : test) | Except (p : test).
Fixpoint matches (p : test) (e : event) : bool :=
  match p with
  | Any => true
  | Is o => same (owner e) o
  | Lane j => Nat.eqb (lane (owner e)) j
  | Closing => finish e
  | Carries v => Nat.eqb (payload e) v
  | Both l r => matches l e && matches r e
  | Either l r => matches l e || matches r e
  | Except t => negb (matches t e)
  end.
Definition phase o (f : bool) := Both (Is o) (if f then Closing else Except Closing).
Lemma matches_phase e o f : matches (phase o f) e = true <-> point e = (o,f).
Proof.
  unfold phase, point. destruct f, e as [a [] v]; cbn [matches owner finish];
    rewrite Bool.andb_true_iff, same_spec; cbn; intuition congruence.
Qed.

(* Before 取最近一次匹配事件之前的查询值，缺少匹配时取零。历史按时间正序。 *)
Inductive query :=
| Count (p : test)
| Latest (p : test) (initial : nat)
| Before (p : test) (child : query).
Definition test_dec (a b : test) : {a=b}+{a<>b}.
Proof. decide equality; first [apply Nat.eq_dec | apply slot_dec]. Defined.
Definition query_dec (a b : query) : {a=b}+{a<>b}.
Proof. decide equality; first [apply Nat.eq_dec | apply test_dec]. Defined.

(* cut 返回最后一个匹配事件的严格前缀。 *)
Fixpoint cut (p : test) (xs : list event) : option (list event) :=
  match xs with
  | [] => None
  | e :: tail =>
      match cut p tail with
      | Some u => Some (e :: u)
      | None => if matches p e then Some [] else None
      end
  end.
Fixpoint meaning (q : query) (xs : list event) : nat :=
  match q with
  | Count p => length (filter (matches p) xs)
  | Latest p initial => last (map payload (filter (matches p) xs)) initial
  | Before p child => match cut p xs with Some u => meaning child u | None => 0 end
  end.

Inductive expr :=
| Lit (n : nat) | Get (q : query)
| Plus (l r : expr) | Minus (l r : expr).
Inductive formula :=
| Eq (l r : expr) | Le (l r : expr)
| And (l r : formula) | Or (l r : formula) | Neg (p : formula).
Fixpoint eval (v : query -> nat) (x : expr) : nat :=
  match x with
  | Lit n => n
  | Get q => v q
  | Plus l r => eval v l + eval v r
  | Minus l r => eval v l - eval v r
  end.
Fixpoint holds (v : query -> nat) (f : formula) : bool :=
  match f with
  | Eq l r => Nat.eqb (eval v l) (eval v r)
  | Le l r => Nat.leb (eval v l) (eval v r)
  | And l r => holds v l && holds v r
  | Or l r => holds v l || holds v r
  | Neg p => negb (holds v p)
  end.
Definition rule := (test * formula)%type.
Record theory := Theory { alphabet : list event; laws : list rule }.
Definition applies (t : list event) (e : event) (r : rule) :=
  matches (fst r) e = true -> holds (fun q => meaning q t) (snd r) = true.

(* 全局规范只涉及列表分解、事件位置、投影及历史查询，不含解释器转移。 *)
Definition legal (A : theory) (t : list event) : Prop :=
  incl t (alphabet A) /\ NoDup (map point t) /\
  forall u e w, t = u ++ e :: w ->
    (finish e = true -> In (owner e, false) (map point u)) /\
    forall r, In r (laws A) -> applies u e r.

Definition allowed (A : theory) (t : list event) (e : event) :=
  In e (alphabet A) /\ ~ In (point e) (map point t) /\
  (finish e = true -> In (owner e, false) (map point t)) /\
  forall r, In r (laws A) -> applies t e r.

Lemma empty_legal A : legal A [].
Proof.
  split; [intros x H; contradiction|]. split; [constructor|].
  intros [|a u] e w H; discriminate.
Qed.

Lemma snoc_split {X} (t : list X) e u a v :
  t ++ [e] = u ++ a :: v ->
  (u=t /\ a=e /\ v=[]) \/ exists w, t=u ++ a :: w /\ v=w ++ [e].
Proof.
  revert u; induction t as [|h t IH]; intros [|b u] H; cbn in H.
  - inversion H; auto.
  - destruct u; discriminate.
  - inversion H; right; exists t; auto.
  - injection H as -> H. destruct (IH u H) as [(-> & -> & ->) | [w [-> ->]]].
    + auto.
    + right; exists w; auto.
Qed.

Lemma nodup_snoc {X} (xs : list X) a :
  NoDup (xs ++ [a]) <-> NoDup xs /\ ~In a xs.
Proof.
  induction xs as [|x xs IH].
  - cbn. split; [intros; split; [constructor|auto]|].
    intros; constructor; [auto|constructor].
  - cbn. rewrite !NoDup_cons_iff, IH, in_app_iff. cbn. intuition congruence.
Qed.

Lemma legal_snoc A t e : legal A (t ++ [e]) <-> legal A t /\ allowed A t e.
Proof.
  unfold legal, allowed. rewrite map_app. cbn [map].
  rewrite nodup_snoc. split.
  - intros (Hsub & [Hnd Hfresh] & H).
    destruct (H t e [] eq_refl) as [Hstart Hrules].
    split.
    + split; [intros x Hx; apply Hsub,in_or_app; auto|].
      split; [exact Hnd|]. intros u a w ->. apply (H u a (w ++ [e])).
      rewrite <- app_assoc; reflexivity.
    + split; [apply Hsub,in_or_app; right; now left|]; auto.
  - intros [[Hsub [Hnd H]] [Hin [Hfresh [Hs Hr]]]].
    split.
    + intros x Hx. apply in_app_or in Hx. destruct Hx as [Hx|[<-|[]]]; auto.
    + split; [auto|]. intros u a w Heq.
      destruct (snoc_split t e u a w Heq) as [(-> & -> & _) | [v [Hv _]]]; eauto.
Qed.

Lemma legal_bound A t : legal A t -> length t <= length (alphabet A).
Proof.
  intros [Hsub [Hnd _]]. rewrite <- (length_map point t), <- (length_map point (alphabet A)).
  apply NoDup_incl_length; [exact Hnd|]. now apply incl_map.
Qed.

(* 编译器把唯一性和配对条件也翻译为过去式查询。 *)
Definition fresh e := Eq (Get (Count (phase (owner e) (finish e)))) (Lit 0).
Definition paired e := Le (Lit 1) (Get (Count (phase (owner e) false))).
Definition requirements (A : theory) (e : event) : list formula :=
  fresh e :: (if finish e then [paired e] else []) ++
     map snd (filter (fun r => matches (fst r) e) (laws A)).
Definition enabled (A : theory) v e :=
  if in_dec event_dec e (alphabet A) then forallb (holds v) (requirements A e) else false.

Lemma count_positive o f t :
  1 <= meaning (Count (phase o f)) t <-> In (o,f) (map point t).
Proof.
  cbn [meaning]. rewrite in_map_iff. split.
  - destruct (filter (matches (phase o f)) t) as [|a u] eqn:Hf; cbn; [lia|].
    intros _. assert (H : In a (filter (matches (phase o f)) t)) by (rewrite Hf; now left).
    apply filter_In in H as [Hin Ha]. apply matches_phase in Ha. eauto.
  - intros [a [Ha Hin]]. apply matches_phase in Ha.
    assert (H : In a (filter (matches (phase o f)) t)) by (apply filter_In; auto).
    destruct (filter _ _) in *; cbn in *; [contradiction | lia].
Qed.

Lemma requirements_exact A t e :
  enabled A (fun q => meaning q t) e = true <-> allowed A t e.
Proof.
  unfold enabled, allowed. destruct (in_dec event_dec e (alphabet A)) as [Hin | Hout];
    [rewrite forallb_forall | intuition discriminate].
  unfold requirements.
  assert (Hfresh : holds (fun q => meaning q t) (fresh e) = true <->
          ~ In (point e) (map point t)).
  { unfold fresh, point. cbn [holds eval]. rewrite Nat.eqb_eq, <- count_positive. lia. }
  assert (Hpair : holds (fun q => meaning q t) (paired e) = true <->
          In (owner e,false) (map point t)).
  { unfold paired. cbn [holds eval]. rewrite Nat.leb_le. apply count_positive. }
  split.
  - intros H. split; [exact Hin|]. split; [apply Hfresh,H; now left|].
    split.
    + intros He. apply Hpair,H; right; apply in_or_app; left; rewrite He; now left.
    + intros r Hr Hm. apply H; right; apply in_or_app; right; apply in_map.
      apply filter_In; auto.
  - intros (_ & Hf & Hp & Hr) q [<-|H].
    + now apply Hfresh.
    + apply in_app_or in H. destruct H as [H|H].
      * destruct (finish e) eqn:He; cbn in H; [|contradiction].
        destruct H as [<-|[]]. apply Hpair. auto.
      * apply in_map_iff in H as [r [<- H]]. apply filter_In in H as [H1 H2].
        now apply (Hr r).
Qed.
