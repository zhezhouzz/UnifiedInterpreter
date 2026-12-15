From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Behavior Compact.
Import ListNotations.
Set Implicit Arguments.

Module Coloring.
Definition word_dec := list_eq_dec event_dec.
Definition memory := word -> nat.
Definition encode_state (c : memory) t : bank := [c t].
Definition label l p (c : memory) t :=
  option_map (cons (c t)) (visible l p t).
Definition closed A p l (c : memory) :=
  forall t u, denotes A p t -> denotes A p u -> c t = c u ->
    visible l p t = visible l p u ->
    forall e, response A p (encode_state c) t e = response A p (encode_state c) u e.
Definition bounded A p k (c : memory) := forall t, denotes A p t -> c t < k.
Definition legal_coloring A p l k c :=
  delivers_all A p l /\ bounded A p k c /\ closed A p l c.

Lemma same_input A p g : correct A p g ->
  forall t u, denotes A p t -> denotes A p u ->
  recall g p t = recall g p u -> visible (config g) p t = visible (config g) p u ->
  forall e, response A p (recall g p) t e = response A p (recall g p) u e.
Proof.
  intros [Ha H] t u Ht Hu E V e.
  destruct (@behavior_necessary A p g (fun s => H _ script _ s)) as [_ [Ht' Hs]].
  rewrite <- (Hs _ Ht), <- (Hs _ Hu), E.
  destruct (Ht' _ Ht) as [fs Ef], (Ht' _ Hu) as [gs Eg].
  unfold access, observe_step, key. unfold visible in V.
  rewrite Ef,Eg in V |- *. injection V as ->. reflexivity.
Qed.
Lemma closed_iff A p l (c : memory) :
  closed A p l c <->
  forall t u, denotes A p t -> denotes A p u -> c t = c u ->
    visible l p t = visible l p u ->
    forall e, admitted A p t e = admitted A p u e /\
      (admitted A p t e = true -> c (t ++ [e]) = c (u ++ [e])).
Proof.
  unfold closed,response,encode_state. split; intros H t u Ht Hu E V e;
    specialize (H t u Ht Hu E V e); destruct (admitted _ _ t e), (admitted _ _ u e);
      intuition congruence.
Qed.
Fixpoint number (xs : list bank) (m : bank) : nat :=
  match xs with
  | [] => 0
  | x::ys => if bank_dec m x then 0 else S (number ys m)
  end.
Lemma index_exact xs m : In m xs -> nth_error xs (number xs m) = Some m.
Proof.
  induction xs as [|x xs IH]; [contradiction|]. cbn [number].
  destruct (bank_dec m x) as [->|H]; [reflexivity|].
  intros [E|Hin]; [congruence|apply IH; assumption].
Qed.
Definition numbering A p g t := number (private_states A p g) (recall g p t).
Lemma coding_exact A p g t : denotes A p t ->
  nth_error (private_states A p g) (numbering A p g t) = Some (recall g p t).
Proof. intro H. apply index_exact,private_states_spec; eauto. Qed.
Theorem partition_necessary A p g :
  correct A p g -> legal_coloring A p (config g) (size A p g) (numbering A p g).
Proof.
  intro H. split.
  - exact (proj1 (proj2 (@behavior_necessary A p g (fun t => proj2 H _ script _ t)))).
  - split.
    + intros t Ht. unfold size. apply nth_error_Some. rewrite (coding_exact g Ht). discriminate.
    + intros t u Ht Hu E V e. apply (f_equal (nth_error (private_states A p g))) in E.
      rewrite (coding_exact g Ht), (coding_exact g Hu) in E. injection E as E.
      pose proof (same_input H Ht Hu E V e) as He. unfold response in *.
      destruct (admitted A p t e), (admitted A p u e); try discriminate; [|reflexivity].
      injection He as He. unfold encode_state,numbering. now rewrite He.
Qed.

(* 控制表以状态编号和请求头为键。每行只存放成功事件及其目标编号。 *)
Definition record_row A p l c t : row :=
  (label l p c t,map (fun e => (e,Some (encode_state c (t ++ [e])))) (menu A p t)).
Definition rows A p l c := map (record_row A p l c) (domain A p).
Definition machine A p l c :=
  Artifact (alphabet A) l (encode_state c []) (dispatch (Compact.table (rows A p l c))).
Lemma menu_member A p t e : In e (menu A p t) <-> admitted A p t e = true.
Proof.
  unfold menu. rewrite filter_In. split; [tauto|]. intro E. split; [|assumption].
  unfold admitted,enabled in E. destruct (in_dec _ _ _); [assumption|discriminate].
Qed.
Lemma row_correct A p l c t e :
  read_row (record_row A p l c t) e = response A p (encode_state c) t e.
Proof.
  unfold read_row,record_row,response. cbn [snd].
  destruct (find _ _) as [[x m]|] eqn:E.
  - apply find_some in E as [Hin H]. apply in_map_iff in Hin as [a [Eq Hin]].
    injection Eq as -> <-. cbn [fst] in H. destruct (event_dec x e) as [->|]; [|discriminate].
    now rewrite (proj1 (menu_member _ _ _ _) Hin).
  - destruct (admitted _ _ _ _) eqn:H; [|reflexivity].
    apply menu_member in H.
    specialize (find_none _ _ E _ (in_map (fun a => (a,Some (encode_state c (t ++ [a]))))
                                             _ _ H)) as Hbad.
    cbn [fst] in Hbad; destruct (event_dec e e); congruence.
Qed.
Theorem partition_sufficient A p l c :
  delivers_all A p l -> closed A p l c ->
  simulates A p (machine A p l c) (encode_state c).
Proof.
  intros Ht Hc. split; [reflexivity|]. split; [exact Ht|].
  intros t H e. destruct (Ht _ H) as [fs E].
  unfold access,machine,observe_step. cbn [config decide]. rewrite E.
  cbn [option_map]. rewrite Compact.same. unfold dispatch.
  set (k := key l (encode_state c t) fs).
  assert (Hin : In (record_row A p l c t) (rows A p l c)).
  { apply in_map,domain_exact; assumption. }
  assert (Hm : matching k (record_row A p l c t) = true).
  { apply eqv_spec. cbn [fst record_row]. unfold label,visible. now rewrite E. }
  destruct (locate _ _ _ Hin Hm) as [r [Er [Hr Hk]]].
  rewrite Er. apply in_map_iff in Hr as [u [<- Hu]]. apply domain_exact in Hu.
  rewrite row_correct. apply eqv_spec in Hk. cbn [fst record_row] in Hk.
  destruct (Ht _ Hu) as [gs Eg]. unfold label,visible in Hk.
  rewrite Eg in Hk. unfold k,key,encode_state in Hk. cbn [option_map app] in Hk.
  injection Hk as Heq Hv. apply Hc; auto. unfold visible. rewrite Eg,E. cbn [option_map]. now rewrite Hv.
Qed.
Theorem size_bound A p g k c : simulates A p g (encode_state c) ->
  bounded A p k c -> size A p g <= k.
Proof.
  intros H Hb. unfold size. rewrite <- (length_seq k 0) at 1.
  rewrite <- (length_map (fun i => [i]) (seq 0 k)).
  apply NoDup_incl_length; [apply NoDup_nodup|]. intros m Hin.
  apply private_states_spec in Hin as [t [Ht <-]]. rewrite (simulation_recall H Ht).
  apply in_map_iff. exists (c t). split; [reflexivity|apply in_seq; specialize (Hb t Ht); lia].
Qed.
Theorem fixed_layout A p l k :
  (exists c, legal_coloring A p l k c) <->
  (exists g, config g = l /\ correct A p g /\ size A p g <= k).
Proof.
  split.
  - intros [c [Hd [Hb Hc]]]. exists (machine A p l c). split; [reflexivity|].
    pose proof (partition_sufficient Hd Hc) as H.
    split; [eapply behavior_sufficient; [reflexivity|exact H]|eapply size_bound; eauto].
  - intros [g [<- [H Hn]]]. destruct (partition_necessary H) as [Hd [Hb Hc]].
    exists (numbering A p g). split; [assumption|]. split; [|assumption].
    intros t Ht. specialize (Hb t Ht); lia.
Qed.
End Coloring.
