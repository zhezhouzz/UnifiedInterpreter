From Stdlib Require Import List Bool PeanoNat.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Necessity.
Import ListNotations.
Set Implicit Arguments.

(* 局部处理器可以观察哪些请求头。已经返回和等待中的续体都没有可见请求。
   成功事件始终含真实载荷，分支收到的回复允许用代表值重编码。 *)
Inductive port := Busy (j : nat) | At (o : slot).
Definition bit (b : bool) := if b then 1 else 0.
Definition inspect {d} (fs : fibers d) (x : port) :=
  match x with
  | Busy j => bit (available (head_of (fs j)))
  | At o => bit (active (head_of (fs (lane o))) (site o))
  end.
Record layout := Layout {
  cells : list query;
  ports : list port;
  methods : table;
  renaming : list (event * nat)
}.
Definition types l := lookup (methods l).
Definition storage l t := snapshot (cells l) t.
Definition key l m (fs : fibers (types l)) := m ++ map (inspect fs) (ports l).
Arguments key l m fs : clear implicits.
Fixpoint recode (r : list (event * nat)) (e : event) : nat :=
  match r with
  | [] => payload e
  | (a,v) :: xs => if event_dec a e then v else recode xs e
  end.
Definition route l e :=
  if finish e then e else issue (owner e) (recode (renaming l) e).
Definition send l : sender (types l) := fun fs e => commit fs (route l e).
Arguments send l fs e : clear implicits.
Definition advance {X} (k : X -> event -> option X) (v : option X) e :=
  match v with None => None | Some x => k x e end.
Definition local l p t : option (fibers (types l)) :=
  fold_left (advance (send l)) t (Some (start (types l) p)).
Lemma local_snoc l p t e :
  local l p (t ++ [e]) = advance (send l) (local l p t) e.
Proof. unfold local. now rewrite fold_left_app. Qed.
Definition observation l p t := option_map (key l (storage l t)) (local l p t).
Definition answer A p l t e :=
  if admitted A p t e then Some (storage l (t ++ [e])) else None.
Definition delivers_all A p l :=
  forall t, denotes A p t -> exists fs, local l p t = Some fs.
Definition consistent A p l :=
  forall t u, denotes A p t -> denotes A p u ->
    observation l p t = observation l p u ->
    forall e, answer A p l t e = answer A p l u e.
Definition feasible A p l := delivers_all A p l /\ consistent A p l.

(* 候选实现的私有状态恰好是选定的寄存器。允许任意确定性函数实现探测。 *)
Definition controller := bank -> event -> option bank.
Definition observe_step l (f : controller) : inspector (types l) :=
  fun m fs e => f (key l m fs) e.
Arguments observe_step l f m fs e : clear implicits.
Inductive drives l p (f : controller) :
    list event -> bank -> fibers (types l) -> Prop :=
| Init : @drives l p f [] (storage l []) (start (types l) p)
| Step t m fs e m' fs' :
    @drives l p f t m fs ->
    observe_step l f m fs e = Some m' ->
    send l fs e = Some fs' ->
    @drives l p f (t ++ [e]) m' fs'.
Arguments drives l p f t m fs : clear implicits.
Lemma drive_local l p f t m fs : drives l p f t m fs -> local l p t = Some fs.
Proof. intro H. induction H; [reflexivity|]. rewrite local_snoc, IHdrives. assumption. Qed.
Lemma drive_last l p f t e m' fs' : drives l p f (t ++ [e]) m' fs' ->
  exists m fs, drives l p f t m fs /\ observe_step l f m fs e = Some m' /\
               send l fs e = Some fs'.
Proof.
  intro H. remember (t ++ [e]) as w eqn:E. destruct H.
  - destruct t; discriminate.
  - apply app_inj_tail in E as [-> ->]. eauto.
Qed.

(* 完备性、前缀与寄存器正确性，以及承诺给调度器的动作能够提交。 *)
Record realizes A p l (f : controller) : Prop := Realizes {
  covers_traces : forall t, denotes A p t -> exists m fs, drives l p f t m fs;
  preserves : forall t m fs, drives l p f t m fs -> denotes A p t /\ m = storage l t;
  no_fault : forall t m fs e m', drives l p f t m fs ->
    observe_step l f m fs e = Some m' -> exists fs', send l fs e = Some fs'
}.
Definition implements A p l (f : controller) :=
  forall t fs, denotes A p t -> local l p t = Some fs ->
    forall e, observe_step l f (storage l t) fs e = answer A p l t e.

Theorem implementation_necessary A p l f : realizes A p l f ->
  delivers_all A p l /\ implements A p l f.
Proof.
  intros [Hcover Hsound Hsafe]. split.
  - intros t Ht. destruct (Hcover t Ht) as (m & fs & H). exists fs. eapply drive_local; eauto.
  - intros t fs Ht Hfs e. unfold answer. destruct (admitted A p t e) eqn:He.
    + apply (admitted_exact e Ht) in He.
      destruct (Hcover _ He) as (m' & fs' & H).
      destruct (Hsound _ _ _ H) as [_ ->].
      apply drive_last in H as (m & gs & H & Hg & _).
      destruct (Hsound _ _ _ H) as [_ ->]. rewrite (drive_local H) in Hfs.
      injection Hfs as ->; assumption.
    + destruct (Hcover _ Ht) as (m & gs & H).
      destruct (Hsound _ _ _ H) as [_ ->]. rewrite (drive_local H) in Hfs.
      injection Hfs as ->. destruct (observe_step _ _ _ _ _) eqn:E; [|reflexivity].
      destruct (Hsafe _ _ _ _ _ H E) as [fs' Hd].
      exfalso. apply (proj2 (not_true_iff_false _) He). apply (admitted_exact e Ht).
      exact (proj1 (Hsound _ _ _ (Step e H E Hd))).
Qed.
Lemma implements_consistent A p l f :
  delivers_all A p l -> implements A p l f -> consistent A p l.
Proof.
  intros Htot Himpl t u Ht Hu Ho e.
  destruct (Htot _ Ht) as [fs Hfs]. destruct (Htot _ Hu) as [gs Hgs].
  unfold observation in Ho. rewrite Hfs,Hgs in Ho. injection Ho as Ho.
  rewrite <- (Himpl t fs Ht Hfs e),<- (Himpl u gs Hu Hgs e).
  unfold observe_step. now rewrite Ho.
Qed.
Theorem implementation_sufficient A p l f : delivers_all A p l ->
  implements A p l f -> realizes A p l f.
Proof.
  intros Htot Himpl.
  assert (Hs : forall t m fs, drives l p f t m fs -> denotes A p t /\ m = storage l t).
  { intros t m fs H. induction H as [|t m fs e m' fs' H IH Hd Hc].
    - split; [apply denotes_nil|reflexivity].
    - destruct IH as [Ht ->]. rewrite (Himpl t fs Ht (drive_local H)) in Hd.
      unfold answer in Hd. destruct (admitted A p t e) eqn:He; [|discriminate].
      injection Hd as <-. split; [now apply admitted_exact|reflexivity]. }
  constructor; [|exact Hs|].
  - intros t. induction t using rev_ind; intros Ht.
    + eexists; eexists; constructor.
    + assert (Hpre : denotes A p t) by (apply denotes_snoc in Ht; tauto).
      destruct (IHt Hpre) as (m & fs & H). destruct (Hs _ _ _ H) as [_ ->].
      pose proof (drive_local H) as Hfs. destruct (Htot _ Ht) as [fs' Hfs'].
      rewrite local_snoc,Hfs in Hfs'. exists (storage l (t ++ [x])),fs'.
      eapply Step; [exact H| |exact Hfs'].
      rewrite (Himpl _ _ Hpre Hfs). unfold answer.
      now rewrite (proj2 (admitted_exact x Hpre) Ht).
  - intros t m fs e m' H E. destruct (Hs _ _ _ H) as [Ht ->].
    pose proof (drive_local H) as Hfs. rewrite (Himpl _ _ Ht Hfs) in E.
    unfold answer in E. destruct (admitted A p t e) eqn:Ha; [|discriminate].
    apply (admitted_exact e Ht) in Ha. destruct (Htot _ Ha) as [fs' Hfs'].
    rewrite local_snoc,Hfs in Hfs'. now exists fs'.
Qed.
Theorem realizes_feasible A p l f : realizes A p l f -> feasible A p l.
Proof.
  intros H. apply implementation_necessary in H as [Ht Hi].
  split; [assumption|eapply implements_consistent; eauto].
Qed.
