From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export TableFactor.
Import ListNotations.
Set Implicit Arguments.

Module TableMachine.
Import Feedback Messages IndexLaw IndexLaw.Table IndexMachine TableFactor.

(* 仅观察真正出现在表内的结果。模式和终止由同一个空观察和两个编号区分。 *)
Definition names f := 1::map (fun v=>S (S v)) (image f).
Definition ports f := Busy 1::map (fun i=>At (Slot 0 i)) (names f).
Fixpoint location (is vs:list nat) : option nat :=
  match is,vs with
  | i::js,b::bits=>if b=?1 then Some i else location js bits
  | _,_=>None
  end.
Lemma detect is h :
  location is (map (fun i=>bit (active h i)) is)=
  match h with Some a=>if in_dec Nat.eq_dec a is then Some a else None | None=>None end.
Proof.
  induction is as [|i is IH];[now destruct h|]. cbn [map location]. rewrite IH.
  destruct h as [a|];[|reflexivity]. cbn [active].
  destruct (Nat.eqb_spec a i) as [->|N].
  - destruct (in_dec Nat.eq_dec i (i::is)) as [|W];[reflexivity|exfalso;apply W;now left].
  - change ((if in_dec Nat.eq_dec a is then Some a else None)=
      (if in_dec Nat.eq_dec a (i::is) then Some a else None)).
    destruct (in_dec _ _ _), (in_dec _ _ _);cbn [In] in *;intuition congruence.
Qed.
Definition signals is (vs:bank) := location is (tl vs).
Definition signature_for u r : signature := fun o=>
  match lane o,site o with
  | 0,0=>Desc (choose (seq 0 u)) Atomic
  | 0,1=>Desc (choose (seq 0 r)) Split
  | _,_=>Desc (Constant 0) Atomic
  end.
Definition read_at (d:nat->nat->nat) a := Invoke 1 (fun v=>finish_at (d a v)).
Definition main_at d := Invoke 0 (read_at d).
Definition program d : Programs.program :=
  fun j=>match j with 0=>main_at d | 1=>other | _=>Halt end.
Definition reply h a z s e : Messages.response :=
  match s with
  | Initial=>(h (payload e),a (payload e))
  | Chosen q=>(0,z q (payload e))
  | _=>(1,0)
  end.
Definition decide is h a z q (vs:bank) e :=
  if flag e then (if hd 0 vs =? 1 then Some (q,0) else None)
  else let s:=recover 0 false q (signals is vs) in
       if permitted s e then Some (reply h a z s e) else None.
Definition controller es is h a z q vs e :=
  if in_dec event_dec e es then decide is h a z q vs e else None.
Definition build f u r h a z d :=
  let es:=alphabet (law f) in
  Device es (signature_for u r) (program d) (ports f) 0
    (controller es (names f) h a z).
Definition at_phase f h (t:word) :=
  match t with
  | []=>Initial
  | [i]=>Chosen (h (payload i))
  | [i;x]=>Waiting (cell f (payload i) (payload x))
  | [_;_;v]=>Using (payload v)
  | _=>Final
  end.
Definition code_at f a d (t:word) :=
  match t with
  | []=>main_at d
  | [i]=>read_at d (a (payload i))
  | [i;x]=>finish_at (cell f (payload i) (payload x))
  | [_;_;v]=>finish_at (payload v)
  | _=>Halt
  end.
Lemma permitted_exact f h t e :
  prefix f t -> In e (alphabet (law f)) ->
  (permitted (at_phase f h t) e=true <-> step f t e).
Proof.
  intros Hp Hin. split.
  - destruct Hp.
    + apply members in Hin as [->|[(i & Hi & ->)|[(x & Hx & ->)|[(v & Hv & ->)|(v & Hv & ->)]]]];
        try discriminate;intro;now constructor.
    + apply members in Hin as [->|[(j & Hj & ->)|[(x & Hx & ->)|[(v & Hv & ->)|(v & Hv & ->)]]]];
        try discriminate;intro;now constructor.
    + change ((if event_dec (finish_read (cell f i x)) e then true else false)=true -> step f (sent i x) e).
      destruct (event_dec _ _) as [<-|E];[intro;now constructor|discriminate].
    + change ((if event_dec (use (cell f i x)) e then true else false)=true -> step f (back f i x) e).
      destruct (event_dec _ _) as [<-|E];[intro;now constructor|discriminate].
    + discriminate.
  - intro H. destruct H;try reflexivity.
    + change ((if event_dec (finish_read (cell f i x)) (finish_read (cell f i x)) then true else false)=true).
      destruct (event_dec _ _);congruence.
    + change ((if event_dec (use (cell f i x)) (use (cell f i x)) then true else false)=true).
      destruct (event_dec _ _);congruence.
Qed.
Section Proof.
Variable f:matrix.
Variables m u r:nat.
Variables h a:nat->nat.
Variables z d:nat->nat->nat.
Hypothesis B:bounded f.
Hypothesis M:2<=m.
Hypothesis F:blocks f m u r h a z d.
Let g:=build f u r h a z d.
Let s:=signature_for u r.
Definition stage_at t:=at_phase f h (main t).
Definition local_at t:=ready 0 (code_at f a d t) s.
Definition aligned t (w:state g) :=
  fst w=IndexMachine.store 0 false (stage_at t) /\
  snd w 0=local_at (main t) /\ snd w 1=peer s (live t).
Lemma see t w : legal (law f) t -> aligned t w ->
  hd 0 (observation w)=bit (live t) /\
  recover 0 false (fst w) (signals (names f) (observation w))=stage_at t.
Proof.
  intros T [E [J K]]. split.
  - change (bit (available (AxiomRun.header (snd w 1))) = bit (live t)).
    rewrite K;now destruct (live t).
  - change (recover 0 false (fst w) (signals (names f) (AxiomRun.observe (ports f) (snd w)))=stage_at t).
    unfold signals,AxiomRun.observe,ports. cbn [map tl]. rewrite map_map.
    cbn [AxiomRun.measure lane site]. rewrite E,J. unfold local_at,ready,AxiomRun.header.
    cbn [fst snd]. rewrite translate_head,detect. unfold stage_at.
    destruct (shape B T).
    + change (recover 0 false 0 (if in_dec Nat.eq_dec 0 (names f) then Some 0 else None)=Initial).
      now destruct (in_dec _ _ _).
    + change (recover 0 false (h i) (if in_dec Nat.eq_dec 1 (names f) then Some 1 else None)=Chosen (h i)).
      destruct (in_dec _ _ _) as [|N];[reflexivity|exfalso;apply N;now left].
    + assert (V:In (S (S (cell f i x))) (names f)).
      { right. apply in_map_iff;exists (cell f i x);split;[reflexivity|].
        apply in_image. exists i,x;auto. }
      change (recover 0 false 0
        (if in_dec Nat.eq_dec (S (S (cell f i x))) (names f) then Some (S (S (cell f i x))) else None)
        =Waiting (cell f i x)). destruct (in_dec _ _ _);[reflexivity|contradiction].
    + assert (V:In (S (S (cell f i x))) (names f)).
      { right. apply in_map_iff;exists (cell f i x);split;[reflexivity|].
        apply in_image. exists i,x;auto. }
      change (recover 0 false 1
        (if in_dec Nat.eq_dec (S (S (cell f i x))) (names f) then Some (S (S (cell f i x))) else None)
        =Using (cell f i x)). destruct (in_dec _ _ _);[reflexivity|contradiction].
    + reflexivity.
Qed.
Lemma step_at t e : step f t e ->
  let y:=reply h a z (at_phase f h t) e in
  fst y=IndexMachine.store 0 false (at_phase f h (t++[e])) /\
  advance (local_at t) (packet e (snd y))=Some (local_at (t++[e])).
Proof.
  intros U. destruct F as [R [Z D]]. destruct U;cbv zeta;split;try reflexivity.
  - apply (@IndexProof.call_ok s 0 0 (read_at d) i (a i));[reflexivity|].
    apply IndexProof.covers_num;exact (proj2 (R i H)).
  - pose proof (@IndexProof.call_ok s 0 1 (fun v=>finish_at (d (a i) v)) x
      (z (h i) x) eq_refl (IndexProof.covers_num (Z _ _ (proj1 (R _ H)) H0))) as K.
    cbv beta in K. rewrite (D _ _ H H0) in K. exact K.
  - apply (@IndexProof.call_ok s 0 (S (S (cell f i x))) (fun _=>Halt) 0 0);reflexivity.
Qed.
Lemma tick_step t w : aligned t w -> live t=true ->
  exists y,send w tick (fst w,0)=Some y /\ aligned (t++[tick]) y.
Proof.
  intros [E [J K]] T. rewrite T in K. unfold send,commit.
  change (exists y,option_map (pair (fst w)) (option_map (replace (snd w) 1)
    (advance (snd w 1) (packet tick 0)))=Some y /\ aligned (t++[tick]) y).
  rewrite K. change (advance (peer s true) (packet tick 0)) with (Some (peer s false)).
  eexists;split;[reflexivity|]. unfold aligned,stage_at. rewrite after_main,live_tick.
  split;[exact E|]. split;[exact J|reflexivity].
Qed.
Lemma main_step t w e : aligned t w -> step f (main t) e ->
  exists y,send w e (reply h a z (stage_at t) e)=Some y /\ aligned (t++[e]) y.
Proof.
  intros [E [J K]] U. destruct (step_at U) as [Y W].
  pose proof (main_event U) as P. cbn [matches] in P. apply Nat.eqb_eq in P.
  unfold send,commit,stage_at. cbv zeta.
  change (lane (owner (packet e (snd (reply h a z (at_phase f h (main t)) e)))))
     with (lane (owner e)).
  rewrite P,J. change (@advance (api g) (local_at (main t)) (packet e (snd (reply h a z (at_phase f h (main t)) e))))
    with (@advance s (local_at (main t)) (packet e (snd (reply h a z (at_phase f h (main t)) e)))).
  rewrite W. eexists;split;[reflexivity|]. unfold aligned,stage_at.
  rewrite after_main,(live_main t e (main_event U)),(main_event U).
  split;[exact Y|]. split;[reflexivity|exact K].
Qed.
Lemma action t w e : legal (law f) t -> aligned t w ->
  match probe w e with
  | None=>~legal (law f) (t++[e])
  | Some y=>legal (law f) (t++[e]) /\ exists l,send w e y=Some l /\ aligned (t++[e]) l
  end.
Proof.
  intros T V. destruct (see T V) as [K J]. unfold probe;cbn [g build control]. unfold controller.
  destruct (in_dec _ _ _) as [Hin|N].
  2:{ intro H;apply legal_snoc in H as [_ [He _]];contradiction. }
  unfold decide,flag. destruct (event_dec e tick) as [->|N].
  - rewrite K. destruct (live t) eqn:E.
    + split;[rewrite (snoc _ B T);auto|now apply tick_step].
    + intro H. rewrite (snoc _ B T) in H. destruct H as [[_ Q]|Q];[congruence|].
      pose proof (main_event Q);discriminate.
  - rewrite J. unfold stage_at. destruct (permitted _ _) eqn:E.
    + apply (proj1 (permitted_exact h (shape B T) Hin)) in E.
      split;[rewrite (snoc _ B T);auto|now apply main_step].
    + intro H. rewrite (snoc _ B T) in H. destruct H as [[Q _]|Q];[congruence|].
      rewrite (proj2 (permitted_exact h (shape B T) Hin) Q) in E;discriminate.
Qed.
Lemma invariant t : legal (law f) t -> exists w,at_word g t=Some w /\ aligned t w.
Proof.
  induction t using rev_ind;intro T.
  - exists (begin_at g);split;[reflexivity|repeat split;reflexivity].
  - pose proof (proj1 (proj1 (legal_snoc _ _ _) T)) as U.
    destruct (IHt U) as [w [E V]]. pose proof (action x U V) as R.
    rewrite Messages.snoc,E. unfold Messages.follow,move. destruct (probe w x);tauto.
Qed.
Theorem correct_device : valid (law f) g.
Proof.
  split.
  - apply sufficient;[reflexivity|]. intros t T w E e. destruct (invariant T) as [q [R V]].
    rewrite E in R;injection R as <-. pose proof (action e T V) as H.
    destruct (probe w e);[destruct H as [L [y [Y _]]];eauto|assumption].
  - intros [[|j] [|[|i]]] W;discriminate.
Qed.
Theorem private_cost : private_bound (law f) g m.
Proof.
  apply Messages.numbered. intros t w T W. destruct (invariant T) as [q [R [E _]]].
  rewrite W in R;injection R as <-. rewrite E. unfold stage_at.
  destruct (shape B T);try exact (proj1 (proj1 F _ H));
    cbn [at_phase back sent front exit app IndexMachine.store];lia.
Qed.
Definition states :=
  ready 0 (main_at d) s :: ready 0 Halt s ::
  map (fun v=>ready 0 (finish_at v) s) (image f) ++
  map (fun i=>ready 0 (read_at d i) s) (seq 0 u).
Lemma states_ok t : prefix f t -> In (local_at t) states.
Proof.
  intro T. destruct T;[now left| | | |now right;left].
  - right;right;apply in_or_app;right;apply in_map_iff;exists (a i);split;[reflexivity|].
    apply in_seq;split;[lia|exact (proj2 (proj1 F i H))].
  - right;right;apply in_or_app;left;apply in_map_iff;exists (cell f i x);split;[reflexivity|].
    apply in_image;exists i,x;auto.
  - right;right;apply in_or_app;left;apply in_map_iff;exists (cell f i x);split;[reflexivity|].
    apply in_image;exists i,x;auto.
Qed.
Theorem local_cost :
  local_bound (law f) g 0 (results f+u+2) /\ local_bound (law f) g 1 2.
Proof.
  split.
  - exists states;split.
    + unfold states,results;cbn [length]. rewrite length_app,!length_map,length_seq;lia.
    + intros t w T E. destruct (invariant T) as [q [R [_ [J _]]]].
      rewrite E in R;injection R as <-;rewrite J;apply states_ok;exact (shape B T).
  - exists [peer s true;peer s false];split;[reflexivity|].
    intros t w T E. destruct (invariant T) as [q [R [_ [_ K]]]].
    rewrite E in R;injection R as <-;rewrite K;destruct (live t);[now left|now right;left].
Qed.
Theorem channels : length (formats g mode)=u /\ length (formats g read)=r /\
  length (wires g)=results f+2 /\ waiting (api g) read=false.
Proof.
  split.
  - change (length (nodup Nat.eq_dec (tokens (choose (seq 0 u))))=u).
    rewrite tokens_choose,nodup_fixed_point,length_seq;auto using seq_NoDup.
  - split.
    + change (length (nodup Nat.eq_dec (tokens (choose (seq 0 r))))=r).
      rewrite tokens_choose,nodup_fixed_point,length_seq;auto using seq_NoDup.
    + split;[|reflexivity]. change (length (ports f)=results f+2).
      unfold ports,names,results. cbn [length map]. rewrite !length_map;lia.
Qed.
End Proof.
End TableMachine.
