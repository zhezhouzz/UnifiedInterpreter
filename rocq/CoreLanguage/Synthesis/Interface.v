From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Reachability.
Import ListNotations.
Set Implicit Arguments.

(* 以可达发起载荷的像集为回复字母表。分支从回复恢复观察到的载荷。 *)
Definition possible A p o v := exists t, denotes A p (t ++ [issue o v]).
Definition values_from (ts : list (list event)) o :=
  nodup Nat.eq_dec
    (map payload (filter (matches (phase o false)) (concat ts))).
Definition values A p := values_from (reachable A p []).
Theorem values_exact A p o v : In v (values A p o) <-> possible A p o v.
Proof.
  unfold values,values_from,possible. rewrite nodup_In,in_map_iff. split.
  - intros [[a b n] [Hv H]]. apply filter_In in H as [Hin He].
    apply matches_phase in He. unfold point in He; cbn in He,Hv. inversion He; subst.
    apply in_concat in Hin as [t [Ht Hx]]. apply reachable_sound in Ht.
    apply in_split in Hx as [u [w ->]]. exists u. apply denotes_prefix with w.
    rewrite <- app_assoc. exact Ht.
  - intros [t H]. exists (issue o v). split; [reflexivity|]. apply filter_In; split.
    + destruct (reachable_covers [] H) as (u & Hu & Eq).
      apply in_concat. exists u. split; [assumption|].
      apply (proj1 (same_members H (reachable_sound _ _ _ _ Hu) Eq _)).
      apply in_or_app; right; now left.
    + apply matches_phase. reflexivity.
Qed.

(* 对任意精确编解码器，所有可达载荷的编码互异。 *)
Theorem reply_lower_bound A p o (X : Type) (enc : nat -> X) (dec : X -> nat)
    (tokens : list X) :
  (forall v, possible A p o v -> In (enc v) tokens /\ dec (enc v) = v) ->
  length (values A p o) <= length tokens.
Proof.
  intro H. rewrite <- (length_map enc (values A p o)).
  apply NoDup_incl_length.
  - apply NoDup_map_inv with (f:=dec).
    rewrite map_map. replace (map _ (values A p o)) with (values A p o).
    + apply NoDup_nodup.
    + transitivity (map (fun x => x) (values A p o)).
      * symmetry; apply map_id.
      * apply map_ext_in; intros v Hv. symmetry. apply H, values_exact. assumption.
  - intros token Hin. apply in_map_iff in Hin as [v [<- Hin]]. apply H, values_exact. assumption.
Qed.

Inductive format := Silent | Constant (v : nat) | Dynamic (x y : nat) (tail : list nat).
Definition choose (vs : list nat) : format :=
  match vs with [] => Silent | [v] => Constant v | x :: y :: rest => Dynamic x y rest end.
Definition covers (f : format) v : Prop :=
  match f with Silent => False | Constant x => x=v | Dynamic x y rest => In v (x::y::rest) end.
Definition varying (f : format) := match f with Dynamic _ _ _ => true | _ => false end.
Definition tokens (f : format) :=
  match f with Silent => [] | Constant v => [v] | Dynamic x y rest => x::y::rest end.
Lemma tokens_choose vs : tokens (choose vs) = vs.
Proof. destruct vs as [|x [|y vs]]; reflexivity. Qed.
Lemma choose_covers vs v : In v vs -> covers (choose vs) v.
Proof. destruct vs as [|a [|b vs]]; cbn; tauto. Qed.
Theorem dynamic_iff A p o :
  varying (choose (values A p o)) = true <->
    exists x y, possible A p o x /\ possible A p o y /\ x<>y.
Proof.
  setoid_rewrite <- values_exact. pose proof (NoDup_nodup Nat.eq_dec
    (map payload (filter (matches (phase o false)) (concat (reachable A p []))))) as H.
  change (NoDup (values A p o)) in H. destruct (values A p o) as [|x [|y xs]].
  - cbn. split; [discriminate|intros (? & ? & [] & _)].
  - cbn. split; [discriminate|intros (a & b & [<-|[]] & [He|[]] & Hn); contradiction].
  - split; [|reflexivity]. intros _. exists x,y.
    split; [now left|]. split; [right; now left|].
    apply NoDup_cons_iff in H as [H _]. intros ->. apply H; now left.
Qed.

(* 默认把续体延迟到完成。仅当存在同分支可继续的前缀时，才需要分离完成。
   没有完成字母的调用在发起处结束。 *)
Inductive timing := Atomic | Split | Await.
Definition has_end A o := existsb (matches (phase o true)) (alphabet A).
Definition bypass A p ts o :=
  existsb (fun t => existsb (fun e => admitted A p t e && overlapb o t e) (alphabet A)) ts.
Theorem bypass_exact A p o :
  bypass A p (reachable A p []) o = true <-> need_early A p o.
Proof.
  unfold bypass. rewrite existsb_exists. split.
  - intros [t [Ht H]]. apply reachable_sound in Ht. apply existsb_exists in H as [e [_ He]].
    rewrite andb_true_iff, admitted_exact in He by assumption.
    unfold overlapb in He; rewrite andb_true_iff, open_at_exact in He. now exists t,e.
  - intros (t & e & H & [Ho He]). apply denotes_snoc in H as [Ht [Ha Hp]].
    destruct (reachable_covers [] Ht) as (u & Hu & E). exists u. split; [assumption|].
    apply reachable_sound in Hu. apply existsb_exists. exists e. split; [apply Ha|].
    rewrite <- (same_permission Ht Hu E). unfold overlapb.
    rewrite !andb_true_iff, open_at_exact, admitted_exact, denotes_snoc by assumption.
    unfold outstanding. rewrite <- !(same_points Ht Hu E). auto.
Qed.
Definition mode A p o : timing :=
  if has_end A o then if bypass A p (reachable A p []) o then Split else Await else Atomic.
Theorem split_iff A p o : mode A p o = Split <-> has_end A o = true /\ need_early A p o.
Proof.
  unfold mode. rewrite <- bypass_exact. destruct (has_end A o), (bypass A p _ o); intuition congruence.
Qed.

(* 从一个合法前缀中计算所有不能被延迟回复阻止的同分支发起。 *)
Definition compatible A p (kind : slot -> timing) :=
  forall o t e, denotes A p (t ++ [e]) -> overlap o t e -> kind o <> Await.
Theorem boundary_safe A p : compatible A p (mode A p).
Proof.
  intros o t e H Hover. unfold mode.
  assert (He : bypass A p (reachable A p []) o = true) by (apply bypass_exact; now exists t,e).
  rewrite He; now destruct (has_end A o).
Qed.
Theorem forced_split A p kind :
  compatible A p kind ->
  (forall o, has_end A o = true -> kind o <> Atomic) ->
  forall o, mode A p o = Split -> kind o = Split.
Proof.
  intros Hc Hk o H. apply split_iff in H as [Hd (t & e & Ht & Hover)].
  specialize (Hc o t e Ht Hover). specialize (Hk o Hd).
  now destruct (kind o).
Qed.

(* 共享一次枚举结果。生成表只保留请求描述，不在执行期间搜索轨迹。 *)
Record descriptor := Desc { form : format; boundary : timing }.
Definition signature := slot -> descriptor.
Definition canonical A p o := Desc (choose (values A p o)) (mode A p o).
Definition valid A p (d : signature) :=
  (forall o v, possible A p o v -> covers (form (d o)) v) /\
  compatible A p (fun o => boundary (d o)).
Theorem canonical_valid A p : valid A p (canonical A p).
Proof.
  split; [intros o v H; apply choose_covers; now apply values_exact|apply boundary_safe].
Qed.

Definition describe A p ts o :=
  let cont := bypass A p ts o in
  Desc (choose (values_from ts o))
    (if has_end A o then if cont then Split else Await else Atomic).
Definition table := list (slot * descriptor).
Definition derive A p : table :=
  let ts := reachable A p [] in
  map (fun o => (o, describe A p ts o)) (nodup slot_dec (map owner (alphabet A))).
Fixpoint lookup (xs : table) (o : slot) :=
  match xs with
  | [] => Desc Silent Atomic
  | (k,d) :: tail => if slot_dec k o then d else lookup tail o
  end.
Definition interface A p : signature := lookup (derive A p).
Lemma lookup_map (ks : list slot) (f : signature) o :
  In o ks -> lookup (map (fun a => (a,f a)) ks) o = f o.
Proof.
  induction ks as [|k ks IH]; [contradiction|].
  cbn. destruct (slot_dec k o) as [->|H]; [reflexivity|].
  intros [Hk|Hin]; [contradiction|auto].
Qed.
Lemma interface_exact A p o : In o (map owner (alphabet A)) ->
  interface A p o = canonical A p o.
Proof.
  intros H. unfold interface,derive. rewrite lookup_map; [reflexivity |now apply nodup_In].
Qed.
Lemma owner_in A p t o f :
  denotes A p t -> In (o,f) (map point t) -> In o (map owner (alphabet A)).
Proof.
  intros [[Hin _] _] H. apply in_map_iff in H as [x [Hx Hx']].
  unfold point in Hx; injection Hx as <- _. apply in_map,Hin,Hx'.
Qed.
Theorem derived_valid A p : valid A p (interface A p).
Proof.
  destruct (canonical_valid A p) as [Hf Hb]; split.
  - intros o v H. rewrite interface_exact; [auto|].
    destruct H as [t H]. eapply owner_in with (f:=false); [exact H|].
    rewrite map_app. apply in_or_app; right; now left.
  - intros o t e H Hover. rewrite interface_exact; [exact (Hb o t e H Hover)|].
    apply denotes_snoc in H as [Ht _]. eapply owner_in; [exact Ht|exact (proj1 (proj1 Hover))].
Qed.
