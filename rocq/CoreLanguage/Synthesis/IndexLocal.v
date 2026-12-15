From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export IndexCost.
Import ListNotations.
Set Implicit Arguments.

Module IndexLocal.
Import Feedback Messages MessageLower IndexData IndexLaw IndexLower.

Lemma digit_zero n j : 0<n -> digit n j 0 = 0.
Proof.
  intro H. induction j;cbn [digit];[apply Nat.mod_small|rewrite Nat.div_small];auto.
Qed.
Lemma unit_vector n a j : 1<n ->
  digit n j (n^a) = if a =? j then 1 else 0.
Proof.
  intro H. induction a as [|a IH] in j |- *; destruct j;cbn [digit Nat.pow Nat.eqb].
  - apply Nat.mod_small;assumption.
  - rewrite Nat.div_small by lia. apply digit_zero;lia.
  - rewrite Nat.mul_comm. apply Nat.Div0.mod_mul.
  - rewrite Nat.mul_comm,Nat.div_mul by lia. apply IH.
Qed.
Lemma distinct n b i j : 1<n -> i<2*b -> j<2*b ->
  (forall x, x<width n b -> answer n b i x = answer n b j x) -> i=j.
Proof.
  intros Hn Hi Hj He.
  assert (Hp : 0<block n b) by (apply block_pos;lia).
  assert (Ht : n^(offset b i) < block n b).
  { apply Nat.pow_lt_mono_r;[assumption|exact (proj2 (range b Hi))]. }
  pose proof (He (n^(offset b i) * block n b) ltac:(unfold width;nia)) as F.
  specialize (He (n^(offset b i)) ltac:(unfold width;nia)).
  unfold answer,half,group in He,F.
  destruct (Nat.ltb_spec i b), (Nat.ltb_spec j b);cbn [Nat.eqb] in He,F;
    rewrite ?Nat.div_mul,?Nat.Div0.mod_mul in F by lia;
    rewrite ?Nat.div_small,?Nat.mod_small in He by lia;
    rewrite ?unit_vector,?digit_zero,?Nat.eqb_refl in He by lia;
    rewrite ?unit_vector,?digit_zero,?Nat.eqb_refl in F by lia;try discriminate;
    destruct (Nat.eqb_spec (offset b i) (offset b j)) as [E|E];try discriminate;
    unfold offset,FoldLaw.group in E;
    destruct (Nat.ltb_spec i b),(Nat.ltb_spec j b);lia.
Qed.
Section Lower.
Variable n b:nat.
Variable g:device.
Hypothesis Hn:1<n.
Hypothesis Hb:0<b.
Hypothesis H:correct (law n b) g.
Hypothesis Hd:waiting (api g) read=false.
Let Hpos:0<n := Nat.lt_trans _ 1 _ (Nat.lt_0_succ 0) Hn.
Let X := width_pos b Hpos.

Lemma front_head i : i<2*b -> AxiomRun.header (local g (front i) 0) = Some 1.
Proof. intro Hi;exact (needs H (sent_ok Hpos Hi X)). Qed.
Lemma mode_fast : waiting (api g) mode=false.
Proof.
  destruct (waiting (api g) mode) eqn:E;[|reflexivity].
  assert (Hi : 0<2*b) by lia.
  assert (F : AxiomRun.header (local g (front 0) 0) = None).
  { exact (@hidden _ _ [] mode 0 H (front_ok Hpos Hi) E). }
  rewrite front_head in F by lia. discriminate.
Qed.
Lemma distinguishes_modes i j : i<2*b -> j<2*b ->
  memory g (front i)=memory g (front j) ->
  local g (front i) 0=local g (front j) 0 -> i=j.
Proof.
  intros Hi Hj E F. apply (@distinct n b);[assumption..|].
  intros x Hx. assert (U : value g (front i) (ask x)=value g (front j) (ask x)).
  { rewrite (value_at Hpos H x Hi),(value_at Hpos H x Hj),E. reflexivity. }
  pose proof (same_step H (sent_ok Hpos Hi Hx) (sent_ok Hpos Hj Hx) F U) as Es.
  change (local g (sent i x) 0=local g (sent j x) 0) in Es.
  pose proof (early_head Hpos H Hd Hi Hx). pose proof (early_head Hpos H Hd Hj Hx). congruence.
Qed.
Theorem mode_info m r : private_bound (law n b) g m -> message_bound g mode r -> 2*b <= m*r.
Proof.
  intros [xs [Hl Hxs]] Hr. unfold message_bound in Hr.
  eapply Nat.le_trans;[|exact (Nat.mul_le_mono _ _ _ _ Hl Hr)].
  rewrite <- length_prod,<- (length_seq (2*b) 0) at 1.
  apply (distinguish_length (f:=fun i=>(memory g (front i),value g [] (select i))));
    [apply seq_NoDup| |].
  - intros i j Hi Hj E; apply in_seq in Hi,Hj. injection E as Em Ev.
    apply distinguishes_modes;[lia|lia|assumption|].
    exact (@same_step _ _ [] [] mode i j H (front_ok Hpos (proj2 Hi))
      (front_ok Hpos (proj2 Hj)) eq_refl Ev).
  - intros i Hi;apply in_seq in Hi. pose proof (front_ok Hpos (proj2 Hi)) as Ht.
    apply in_prod;[exact (Hxs _ _ Ht (reachable H Ht))|].
    exact (@early_token _ _ [] mode i H Ht mode_fast).
Qed.
End Lower.

Section Finite.
Variable A:theory.
Variable g:device.
Hypothesis H:correct A g.
Definition needed (f:thread (api g)) :=
  exists t o x, lane o=0 /\ legal A (t++[issue o x]) /\ local g t 0=f.
Lemma needed_visible f : needed f -> exists i, AxiomRun.header f = Some i.
Proof.
  intros (t & o & x & Hj & Ht & <-). exists (site o).
  pose proof (needs H Ht) as E. now rewrite Hj in E.
Qed.
(* 沿着严格递减的 Free 子计算，可以排除所有可达状态都能承担合法发起的情形。 *)
Lemma last_local (Hneed : forall t, legal A t -> needed (local g t 0)) :
  False.
Proof.
  assert (aux : forall c h u, legal A u ->
            local g u 0=(h,translate (api g) 0 c) -> False).
  2:{ exact (aux (client g 0) None [] (empty_legal _) eq_refl). }
  intros c h u.
  induction c as [|i k IH] in h,u |- *;intros Hu E.
  - destruct (needed_visible (Hneed u Hu)) as [i Hh].
    rewrite E in Hh. now destruct h.
  - destruct h as [held|].
    + destruct (needed_visible (Hneed u Hu)) as [r Hh].
      rewrite E in Hh. discriminate.
    + destruct (Hneed u Hu) as (t & o & x & Hj & Ht & F). pose proof (proj1 (next H Ht)) as G.
      cbn [issue owner] in G. rewrite Hj,F,E in G.
      unfold advance,feedback,update in G. destruct (_ && _) in G;[|discriminate].
      cbn [packet issue finish owner] in G.
      destruct (waiting (api g) o) eqn:Hd'.
      * destruct (needed_visible (Hneed _ Ht)) as [r Hh].
        pose proof (hidden H Ht Hd') as Hf. rewrite Hj,Hh in Hf. discriminate.
      * cbn [Bool.eqb translate resume_request send_value] in G.
        destruct (encode _ _) as [a|];[|discriminate].
        cbn [option_map] in G. injection G as G.
        exact (IH _ _ _ Ht (eq_sym G)).
Qed.
End Finite.
Arguments needed A g _ : clear implicits.

Section Lower.
Variable n b:nat.
Variable g:device.
Hypothesis Hn:1<n.
Hypothesis Hb:0<b.
Hypothesis H:correct (law n b) g.
Let Hpos:0<n := Nat.lt_trans _ 1 _ (Nat.lt_0_succ 0) Hn.
Let X := width_pos b Hpos.
Hypothesis Hd:waiting (api g) read=false.
Definition base i := match i with 0 => [] | S v => back n b b v end.
Definition here i := local g (base i) 0.
Lemma base_step i : i<S n ->
  legal (law n b) (base i) /\ needed (law n b) g (here i) /\
  AxiomRun.header (here i) = Some (if i =? 0 then 0 else S i).
Proof.
  intro Hi. assert (Hm : b<2*b) by lia.
  destruct i as [|v].
  - split;[apply empty_legal|]. split.
    + exists [],mode,b. split;[reflexivity|]. split;[exact (front_ok Hpos Hm)|reflexivity].
    + exact (@needs _ _ [] mode b H (front_ok Hpos Hm)).
  - destruct (picked Hpos (v:=v) Hb ltac:(lia)) as [Hv E].
    pose proof (exit_ok Hpos Hm Hv) as He. unfold exit in He. rewrite E in He.
    split;[exact (back_ok Hpos Hm Hv)|]. split.
    + exists (back n b b v),(child v),0. auto.
    + exact (needs H He).
Qed.

(* 区分模式所需的读取续延，与初始请求、所有孩子和至少一个剩余状态互不重合。 *)
Theorem local_info m l : private_bound (law n b) g m -> local_bound (law n b) g 0 l ->
  2*b < m*(l-(n+1)).
Proof.
  intros [xs [Lx M]] [bs [Lb B]].
  set (test:=fun f:thread (api g)=>active (AxiomRun.header f) 1).
  set (rs:=filter test bs). set (os:=filter (fun f=>negb (test f)) bs).
  assert (L : length rs+length os=length bs) by apply filter_length.
  set (modes:=map (fun i=>(memory g (front i),local g (front i) 0)) (seq 0 (2*b))).
  assert (Nm:NoDup modes).
  { apply distinguish_map;[apply seq_NoDup|]. intros i j Hi Hj E.
    apply in_seq in Hi,Hj. injection E as E F. eapply (distinguishes_modes Hn H Hd);auto;lia. }
  assert (Im:incl modes (list_prod xs rs)).
  { intros a Ha;apply in_map_iff in Ha as [i [<- Hi]]. apply in_seq in Hi.
    pose proof (front_ok Hpos (proj2 Hi)) as Ht.
    apply in_prod;[exact (M _ _ Ht (reachable H Ht))|]. apply filter_In;split.
    - exact (B _ _ Ht (reachable H Ht)).
    - unfold test;rewrite (front_head Hn H) by lia. reflexivity. }
  set (bases:=map here (seq 0 (S n))).
  assert (Nb:NoDup bases).
  { apply distinguish_map;[apply seq_NoDup|]. intros i j Hi Hj E.
    apply in_seq in Hi,Hj. pose proof (proj2 (proj2 (base_step (proj2 Hi)))) as Fi.
    pose proof (proj2 (proj2 (base_step (proj2 Hj)))) as Fj.
    rewrite E,Fj in Fi. destruct i,j;cbn [Nat.eqb] in Fi;congruence. }
  assert (Ib:incl bases os).
  { intros a Ha;apply in_map_iff in Ha as [i [<- Hi]]. apply in_seq in Hi.
    destruct (base_step (proj2 Hi)) as [Ht [_ F]]. apply filter_In;split.
    - exact (B _ _ Ht (reachable H Ht)).
    - unfold test; rewrite F. now destruct i. }
  pose proof (NoDup_incl_length Nm Im) as Lm. pose proof (NoDup_incl_length Nb Ib) as Lo.
  assert (Fm:length modes=2*b) by (unfold modes;now rewrite length_map,length_seq).
  assert (Fb:length bases=S n) by (unfold bases;now rewrite length_map,length_seq).
  rewrite Fm,length_prod in Lm. rewrite Fb in Lo.
  destruct (Nat.eq_dec (S n) (length os)) as [E|E].
  2:{ assert (P:0<length xs) by nia.
      eapply Nat.le_lt_trans;[exact Lm|].
      replace (length xs*length rs) with (length xs*length rs+0) by lia.
      assert (G : length xs * length rs < length xs * (l-(n+1))) by
        (apply Nat.mul_lt_mono_pos_l;lia).
      pose proof (Nat.mul_le_mono_r _ _ (l-(n+1)) Lx);lia. }
  destruct (Nat.lt_ge_cases (2*b) (length xs * length rs)) as [G|G].
  { eapply Nat.lt_le_trans;[exact G|]. apply Nat.mul_le_mono;lia. }
  exfalso. apply (last_local H). intros t Ht.
  pose proof (reachable H Ht) as R.
  destruct (test (local g t 0)) eqn:Ft.
  - assert (J:incl (list_prod xs rs) modes).
    { apply NoDup_length_incl;[assumption|now rewrite Fm,length_prod|assumption]. }
    assert (W:In (memory g t,local g t 0) modes).
    { apply J,in_prod;[exact (M _ _ Ht R)|]. apply filter_In;exact (conj (B _ _ Ht R) Ft). }
    apply in_map_iff in W as [i [F Hi]]. apply in_seq in Hi. injection F as _ F.
    exists (front i),read,0. split;[reflexivity|]. split;[exact (sent_ok Hpos (proj2 Hi) X)|assumption].
  - assert (J:incl os bases).
    { apply NoDup_length_incl;[assumption|lia|assumption]. }
    assert (W:In (local g t 0) bases).
    { apply J,filter_In;split;[exact (B _ _ Ht R)|now rewrite Ft]. }
    apply in_map_iff in W as [i [<- Hi]]. apply in_seq in Hi. exact (proj1 (proj2 (base_step (proj2 Hi)))).
Qed.
Lemma different v : v<width n b -> memory g (back n b b v) <> memory g (sent b v).
Proof.
  intro Hv.
  assert (Ht:legal (law n b) (sent b v)) by (apply sent_ok;auto;lia).
  assert (Hu:legal (law n b) (back n b b v)) by (apply back_ok;auto;lia).
  assert (V : observation (current g (back n b b v))=observation (current g (sent b v))).
  { apply same_view. intros [|j];unfold back,finish_read.
    - exact (f_equal AxiomRun.header (unchanged H Hu Hd)).
    - exact (f_equal AxiomRun.header (change_none (S j) H Hu ltac:(discriminate))). }
    intro E. unfold memory in E. set (a:=finish_read (answer n b b v)).
    pose proof (proj2 (menu_test a H Ht) Hu) as F.
    unfold probe in F. rewrite <- E,<-V in F. apply (proj1 (menu_test a H Hu)) in F.
    rewrite (snoc _ Hpos Hu) in F. destruct F as [[G _]|G];[discriminate|].
    change (step n b [select b;ask v;finish_read (answer n b b v)] a) in G.
    unfold a,finish_read in G. inversion G.
Qed.
Theorem two_states m : private_bound (law n b) g m -> 2<=m.
Proof.
  intros [xs [L M]].
  assert (Ht:legal (law n b) (sent b 0)) by (apply sent_ok;auto;lia).
  assert (Hu:legal (law n b) (back n b b 0)) by (apply back_ok;auto;lia).
  pose proof (different X) as D.
  pose proof (M _ _ Ht (reachable H Ht)) as U. pose proof (M _ _ Hu (reachable H Hu)) as W.
  unfold memory in D. destruct xs as [|x [|y ys]];cbn [length In] in *;intuition congruence || lia.
Qed.
End Lower.

Lemma strict s (c:branch s) v : resume_request c v <> Some c.
Proof.
  induction c as [|X o f IH];[discriminate|]. destruct o.
  cbn [resume_request send_value]. destruct (encode _ _) as [a|] eqn:E;[|discriminate].
  intro F. apply (IH a). cbn [option_map] in F. injection F as F.
  rewrite F. cbn [resume_request send_value]. rewrite E. cbn [option_map]. now rewrite F.
Qed.
Lemma tick_cost A g l : legal A ([]++[tick]) -> correct A g -> local_bound A g 1 l -> 2<=l.
Proof.
  intros Ht H [xs [Hl B]].
  assert (E:local g [] 1 <> local g ([]++[tick]) 1).
  { intro F. pose proof (proj1 (next H Ht)) as G.
    change (advance (local g [] 1) (issue (Slot 1 0) (value g [] tick)) =
       Some (local g ([]++[tick]) 1)) in G.
    rewrite <- F in G. change (local g [] 1)
       with (@None slot,translate (api g) 1 (client g 1)) in G.
    unfold advance,feedback,update in G. destruct (_ && _) in G;[|discriminate].
    cbn [issue finish owner payload] in G. destruct (waiting _ _) in G;[discriminate|].
    cbn [Bool.eqb] in G. destruct (resume_request _ _) as [a|] eqn:Er;[|discriminate].
    injection G as ->. exact (strict _ Er). }
  pose proof (B _ _ Ht (reachable H Ht)) as U. pose proof (B _ _ (empty_legal _) eq_refl) as W.
  change (In (local g ([]++[tick]) 1) xs) in U. change (In (local g [] 1) xs) in W.
  destruct xs as [|x [|y ys]];cbn [length In] in *;intuition congruence || lia.
Qed.

Lemma independent n b g l : 0<n -> correct (law n b) g -> local_bound (law n b) g 1 l -> 2<=l.
Proof. intro Hn. apply tick_cost. rewrite (snoc _ Hn (empty_legal _)). left;auto. Qed.

Theorem simultaneous n b : 2<n -> 0<b ->
  (forall g m r u l p, correct (law n b) g -> private_bound (law n b) g m -> m<=2 ->
     message_bound g read r -> message_bound g mode u ->
     local_bound (law n b) g 0 l -> local_bound (law n b) g 1 p ->
     waiting (api g) read=false /\ m=2 /\ block n b<=r /\ b<=u /\ n+b+2<=l /\ 2<=p) /\
  (exists g, valid (law n b) g /\ private_bound (law n b) g 2 /\
     message_bound g read (block n b) /\ message_bound g mode b /\
     local_bound (law n b) g 0 (n+b+2) /\ local_bound (law n b) g 1 2).
Proof.
  intros Hn Hb. destruct (IndexCost.tight Hn Hb) as [Hl Hu]. split;[|exact Hu].
  intros g m r u l p H Hm Hk Hr Hu' Hmain Hpeer.
  assert (H2:private_bound (law n b) g 2).
  { destruct Hm as [xs [L F]];exists xs;split;[lia|assumption]. }
  destruct (Hl g r H H2 Hr) as [Hd Hread].
  assert (Hp:1<n) by lia.
  assert (Hpos : 0<n) by lia.
  pose proof (@two_states n b g Hp Hb H Hd m Hm).
  pose proof (mode_info Hp Hb H Hd H2 Hu').
  pose proof (local_info Hp Hb H Hd H2 Hmain).
  pose proof (independent Hpos H Hpeer). intuition lia.
Qed.
End IndexLocal.
