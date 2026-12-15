From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export IndexSchedule HeadCapacity.
Import ListNotations.
Set Implicit Arguments.

Module IndexWires.
Import Feedback Messages MessageLower IndexData IndexLaw IndexLower.

Definition distinct_ports g := length (nodup port_dec (wires g)).
Definition different_state g t u := memory g t <> memory g u.
Definition obs g t := observation (current g t).
Definition wire j p :=
  match p with Busy k => k =? j | At o => lane o =? j end.
Definition mark g i := if in_dec port_dec (At (Slot 0 i)) (wires g) then true else false.
Definition clean t := forall e, In e t -> lane (owner e)=0.

Section Lower.
Variables n b:nat.
Variable g:device.
Hypothesis Hn:2<n.
Hypothesis Hb:0<b.
Hypothesis H:correct (law n b) g.
Hypothesis Hd:waiting (api g) read=false.
Hypothesis Hk:private_bound (law n b) g 2.
Hypothesis Hr:message_bound g read (block n b).
Let Hpos:0<n. Proof. lia. Qed.
Let Hi:b<2*b. Proof. lia. Qed.
Let Hv:0<width n b:=width_pos b Hpos.

Lemma different_menu t u e : legal (law n b) (t++[e]) -> legal (law n b) u ->
  ~legal (law n b) (u++[e]) -> obs g t=obs g u -> different_state g t u.
Proof.
  intros Ht Hu Hne E F. apply Hne. pose proof (proj1 (proj1 (legal_snoc _ _ _) Ht)) as Ht'.
  apply (proj1 (menu_test e H Hu)). pose proof (proj2 (menu_test e H Ht') Ht) as G.
  unfold different_state,memory in F. unfold obs in E. unfold probe in *. now rewrite <- F,<- E.
Qed.
Lemma three t u v : legal (law n b) t -> legal (law n b) u -> legal (law n b) v ->
  different_state g t u -> different_state g t v -> different_state g u v -> False.
Proof.
  intros Ht Hu Hw F G J. destruct Hk as [xs [L B]].
  pose proof (B _ _ Ht (reachable H Ht)) as A.
  pose proof (B _ _ Hu (reachable H Hu)) as C.
  pose proof (B _ _ Hw (reachable H Hw)) as D.
  unfold different_state,memory in *. destruct xs as [|p [|q [|r xs]]];
    cbn [length In] in *;[tauto| | |lia];intuition congruence.
Qed.
Lemma after_clean t j : clean t -> j<>0 -> legal (law n b) t ->
  local g t j=local g [] j.
Proof.
  induction t using rev_ind;intros C J Ht;[reflexivity|].
  rewrite (change_none j H Ht);[apply IHt;[ |auto|apply legal_snoc in Ht;tauto]|].
  - intros e E;apply C,in_or_app;auto.
  - rewrite C;[assumption|apply in_or_app;right;now left].
Qed.
Lemma unmarked t u i j :
  clean t -> clean u -> legal (law n b) t -> legal (law n b) u ->
  AxiomRun.header (local g t 0)=Some i -> AxiomRun.header (local g u 0)=Some j ->
  mark g i=false -> mark g j=false -> obs g t=obs g u.
Proof.
  intros Ct Cu Ht Hu Ei Ej Mi Mj. unfold obs,observation,AxiomRun.observe.
  apply map_ext_in. intros [[|k]|[[|k] v]] Hp;cbn [AxiomRun.measure lane site].
  - unfold local in Ei,Ej. now rewrite Ei,Ej.
  - change (bit (available (AxiomRun.header (local g t (S k)))) =
            bit (available (AxiomRun.header (local g u (S k))))).
    now rewrite (after_clean (j:=S k) Ct ltac:(lia) Ht),(after_clean (j:=S k) Cu ltac:(lia) Hu).
  - unfold local in Ei,Ej. rewrite Ei,Ej. cbn [active].
    assert (F : forall x, mark g x=false -> x<>v).
    { intros x M ->. unfold mark in M. destruct (in_dec _ _ _);contradiction || discriminate. }
    now rewrite (proj2 (Nat.eqb_neq _ _) (F i Mi)),(proj2 (Nat.eqb_neq _ _) (F j Mj)).
  - change (bit (active (AxiomRun.header (local g t (S k))) v) =
            bit (active (AxiomRun.header (local g u (S k))) v)).
    now rewrite (after_clean (j:=S k) Ct ltac:(lia) Ht),(after_clean (j:=S k) Cu ltac:(lia) Hu).
Qed.
Lemma clean_at x : clean (sent b x) /\ clean (back n b b x).
Proof.
  split;intros e He;cbn [back sent front app In] in He;
    repeat destruct He as [<-|He];try contradiction;reflexivity.
Qed.
Lemma exclusive t v : legal (law n b) t -> v<n ->
  ~legal (law n b) (t++[finish_read v]) -> ~legal (law n b) (t++[use v]) ->
  clean t -> (exists i, AxiomRun.header (local g t 0)=Some i /\ mark g i=false) ->
  mark g (S (S v))=true.
Proof.
  intros Ht Hx F J Ct [i [Hi' Mi]].
  destruct (mark g (S (S v))) eqn:Mj;[reflexivity|exfalso].
  destruct (picked Hpos Hb Hx) as [Y E].
  pose proof (sent_ok Hpos Hi Y) as Hs. pose proof (back_ok Hpos Hi Y) as Hu.
  pose proof (exit_ok Hpos Hi Y) as Hw.
  pose proof (early_head Hpos H Hd Hi Y) as Hs'. rewrite E in Hs'.
  pose proof (needs H Hw) as Hu'.
  change (AxiomRun.header (local g (back n b b v) 0) = Some (S (S (answer n b b v)))) in Hu'.
  rewrite E in Hu'.
  destruct (clean_at v) as [Cs Cu].
  pose proof (unmarked Cs Ct Hs Ht Hs' Hi' Mj Mi) as Vs.
  pose proof (unmarked Cu Ct Hu Ht Hu' Hi' Mj Mi) as Vu.
  eapply (three Hu Hs Ht).
  - exact (IndexLocal.different (n:=n) (b:=b) ltac:(lia) Hb H Hd Y).
  - eapply different_menu;[exact Hw|assumption|now rewrite E|exact Vu].
  - eapply different_menu;[exact Hu|assumption|now rewrite E|exact Vs].
Qed.
Lemma one_background i : i<n+2 -> mark g i=false -> forall v, v<n -> S (S v)<>i ->
  mark g (S (S v))=true.
Proof.
  intros Lt M v B D. destruct i as [|[|x]].
  - pose proof (empty_legal (law n b)) as Hl.
    eapply (exclusive Hl B);[ | |intros e []|].
    + rewrite (snoc _ Hpos Hl). intros [[E _]|F];[discriminate|inversion F].
    + rewrite (snoc _ Hpos Hl). intros [[E _]|F];[discriminate|inversion F].
    + exists 0. split;[exact (@needs _ _ [] mode b H (front_ok Hpos Hi))|assumption].
  - pose proof (front_ok Hpos Hi) as Hl.
    eapply (exclusive Hl B).
    + rewrite (snoc _ Hpos Hl). intros [[E _]|F];[discriminate|inversion F].
    + rewrite (snoc _ Hpos Hl). intros [[E _]|F];[discriminate|inversion F].
    + intros e [<-|[]];reflexivity.
    + exists 1. split;[exact (needs H (sent_ok Hpos Hi Hv))|assumption].
  - destruct (picked Hpos (v:=x) Hb ltac:(lia)) as [Y E].
    pose proof (sent_ok Hpos Hi Y) as Hl.
    eapply (exclusive Hl B).
    + intro F. pose proof (finish_only Hpos Hi Y F);congruence.
    + rewrite (snoc _ Hpos Hl). intros [[G _]|F];[discriminate|inversion F].
    + exact (proj1 (clean_at x)).
    + exists (S (S x)). split;[now rewrite (early_head Hpos H Hd Hi Y),E|assumption].
Qed.
Lemma different_initial : mark g 0=false -> mark g 1=true.
Proof.
  intro M. destruct (mark g 1) eqn:E;[reflexivity|exfalso].
  assert (N:~In (memory g []) (states g b)).
  { intro W;apply states_iff in W as [i [B F]].
    eapply (@different_menu [] (front i) (select b));[exact (front_ok Hpos Hi)|exact (front_ok Hpos B)| | |exact F].
    - rewrite (snoc _ Hpos (front_ok Hpos B)). intros [[Q _]|Q];[discriminate|inversion Q].
    - apply (unmarked (i:=0) (j:=1)).
      + intros e [].
      + intros e [<-|[]];reflexivity.
      + apply empty_legal.
      + exact (front_ok Hpos B).
      + exact (@needs _ _ [] mode b H (front_ok Hpos Hi)).
      + exact (needs H (sent_ok Hpos B Hv)).
      + assumption.
      + assumption. }
  assert (L:length (states g b)<2).
  { destruct Hk as [xs [L B]].
    change (length (memory g []::states g b)<=2).
    eapply Nat.le_trans;[|exact L]. apply NoDup_incl_length.
    - constructor;[auto|apply NoDup_nodup].
    - intros m [<-|W].
      + exact (B [] _ (empty_legal _) eq_refl).
      + apply states_iff in W as [i [Q ->]]. pose proof (front_ok Hpos Q) as Ht.
        exact (B _ _ Ht (reachable H Ht)). }
  pose proof (encoding Hpos H Hd) as C.
  assert (U:1<block n b) by (pose proof (IndexSchedule.large Hn Hb);unfold width in *;nia).
  unfold width in C;unfold message_bound in Hr.
  destruct (length (states g b)) as [|[|m]];cbn [Nat.pow] in C;nia.
Qed.
Lemma separate i j : i<n+2 -> j<n+2 -> mark g i=false -> mark g j=false -> i=j.
Proof.
  intros X Y F J. destruct (Nat.eq_dec i j);[assumption|].
  destruct j as [|[|v]].
  - destruct i as [|[|x]];[reflexivity|rewrite (different_initial J) in F;discriminate|].
    rewrite (one_background Y J (v:=x) ltac:(lia) ltac:(lia)) in F;discriminate.
  - destruct i as [|[|x]];[rewrite (different_initial F) in J;discriminate|reflexivity|].
    rewrite (one_background Y J (v:=x) ltac:(lia) ltac:(lia)) in F;discriminate.
  - rewrite (one_background X F (v:=v) ltac:(lia) ltac:(lia)) in J;discriminate.
Qed.
Lemma peer_port : exists p, In p (wires g) /\ wire 1 p=true.
Proof.
  destruct (existsb (wire 1) (wires g)) eqn:E.
  { apply existsb_exists in E;assumption. }
  pose proof (sent_ok Hpos Hi Hv) as Hs. pose proof (back_ok Hpos Hi Hv) as Hu.
  assert (Ht:legal (law n b) (sent b 0 ++ [tick])).
  { rewrite (snoc _ Hpos Hs). left;split;reflexivity. }
  assert (L : ~legal (law n b) ((sent b 0++[tick])++[tick])).
  { rewrite (snoc _ Hpos Ht). intros [[_ Q]|Q].
    - rewrite live_tick in Q;discriminate.
    - pose proof (main_event Q);discriminate. }
  assert (V : obs g (sent b 0++[tick])=obs g (sent b 0)).
  { unfold obs,observation,AxiomRun.observe. apply map_ext_in. intros p Hp.
    assert (J:wire 1 p=false).
    { apply not_true_iff_false; intro K.
      assert (A : existsb (wire 1) (wires g)=true) by (apply existsb_exists;eauto).
      congruence. }
    destruct p as [j|o];unfold wire in J;
      apply Nat.eqb_neq in J;cbn [AxiomRun.measure].
    - pose proof (change_none j H Ht J) as Q;unfold local in Q;now rewrite Q.
    - pose proof (change_none (lane o) H Ht J) as Q;unfold local in Q;now rewrite Q. }
  assert (W : obs g (back n b b 0)=obs g (sent b 0)).
  { apply same_view. intros [|j].
    - exact (f_equal AxiomRun.header (unchanged H Hu Hd)).
    - exact (f_equal AxiomRun.header (change_none (S j) H Hu ltac:(discriminate))). }
  exfalso. eapply (three Hu Hs Ht).
  - exact (IndexLocal.different (n:=n) (b:=b) ltac:(lia) Hb H Hd Hv).
  - eapply (@different_menu (back n b b 0) _ tick);[|exact Ht|exact L|now rewrite V].
    rewrite (snoc _ Hpos Hu);left;split;reflexivity.
  - eapply (@different_menu _ _ tick Ht Ht L);symmetry;exact V.
Qed.
Theorem covered_sites :
  n+1<=length (filter (mark g) (seq 0 (n+2))).
Proof.
  set (is:=seq 0 (n+2)).
  set (ms:=filter (mark g) is).
  set (us:=filter (fun i=>negb (mark g i)) is).
  assert (L:length ms+length us=n+2).
  { rewrite <- (length_seq (n+2) 0). apply filter_length. }
  assert (U:length us<=1).
  { change (length us<=length [0]).
    apply (distinguish_length (f:=fun _=>0));[apply NoDup_filter,seq_NoDup| |auto with datatypes].
    intros i j T V _. apply filter_In in T as [T Mt],V as [V Mv].
    apply in_seq in T,V. apply negb_true_iff in Mt,Mv. apply separate;auto;lia. }
  fold ms;lia.
Qed.

Definition stages := None::map (@Some FoldLaw.stage) (FoldLower.stages n).
Definition history s :=
  match s with
  | None=>front b
  | Some FoldLaw.Start=>[]
  | Some (FoldLaw.Waiting v)=>sent b v
  | Some (FoldLaw.Using v)=>back n b b v
  | Some FoldLaw.End=>exit n b b 0
  end.
Definition marker s :=
  match s with
  | None=>ask 0
  | Some FoldLaw.Start=>select b
  | Some (FoldLaw.Waiting v)=>finish_read v
  | Some (FoldLaw.Using v)=>use v
  | Some FoldLaw.End=>tick
  end.
Lemma bounded s : In s stages ->
  match s with None=>True | Some a=>FoldLaw.bounded_stage n a end.
Proof.
  intros [<-|J];[exact I|]. apply in_map_iff in J as [x [<- I]].
  now apply FoldLower.stage_ok.
Qed.
Lemma example_ok s : In s stages ->
  legal (law n b) (history s) /\ HeadCapacity.single 0 (history s).
Proof.
  intro I. pose proof (bounded I) as B. destruct s as [[|v|v|]|];
    split;try (intros e He;cbn [history exit back sent front app In] in He;
       repeat destruct He as [<-|He];try contradiction;reflexivity).
  - apply empty_legal.
  - exact (sent_ok Hpos Hi (proj1 (picked Hpos Hb B))).
  - exact (back_ok Hpos Hi (proj1 (picked Hpos Hb B))).
  - exact (exit_ok Hpos Hi Hv).
  - exact (front_ok Hpos Hi).
Qed.
Lemma marker_enabled s : In s stages -> s<>Some FoldLaw.End ->
  legal (law n b) (history s++[marker s]).
Proof.
  intros I N. pose proof (bounded I) as B. destruct s as [[|v|v|]|];try contradiction.
  - exact (front_ok Hpos Hi).
  - destruct (picked Hpos Hb B) as [V E]. pose proof (back_ok Hpos Hi V) as F.
    unfold back in F. now rewrite E in F.
  - destruct (picked Hpos Hb B) as [V E]. pose proof (exit_ok Hpos Hi V) as F.
    unfold exit in F. now rewrite E in F.
  - exact (sent_ok Hpos Hi Hv).
Qed.
Lemma marker_unique s t : In t stages -> s<>Some FoldLaw.End ->
  legal (law n b) (history t++[marker s]) -> s=t.
Proof.
  intros I N. rewrite (snoc _ Hpos (proj1 (example_ok I))).
  pose proof (bounded I) as B. intros [[E _]|F].
  - destruct s as [[|v|v|]|];congruence || discriminate.
  - destruct t as [[|w|w|]|];
      cbn [history main exit back sent front app filter matches select ask finish_read use issue done
           owner lane mode read child Nat.eqb] in F;
      inversion F;subst;destruct s as [[|v|v|]|];try contradiction;try discriminate;try reflexivity;
      pose proof (proj2 (picked Hpos Hb B));unfold marker,use,finish_read,issue,done,child in *;congruence.
Qed.
Theorem main_capacity m : private_bound (law n b) g m ->
  2*n+3 <= m*S (length (HeadCapacity.wires_at g 0)).
Proof.
  intro M. replace (2*n+3) with (length stages)
    by (unfold stages;cbn [length];rewrite length_map,FoldLower.count;lia).
  eapply (@HeadCapacity.bound _ stages history _ g m 0 H M).
  - constructor.
    + intro I;apply in_map_iff in I as [a [E _]];discriminate.
    + apply distinguish_map;[apply FoldLower.unique|intros a c _ _ E;now injection E].
  - exact example_ok.
  - intros s t I J E. destruct s as [[|v|v|]|].
    1-3,5: apply marker_unique;[exact J|discriminate|apply E,marker_enabled;[assumption|discriminate]].
    destruct t as [[|v|v|]|];try reflexivity.
    all: symmetry;apply marker_unique;[exact I|discriminate|apply E,marker_enabled;[assumption|discriminate]].
Qed.
Theorem required : n+2<=distinct_ports g.
Proof.
  destruct peer_port as [p [P J]].
  assert (K:HeadCapacity.source p<>0).
  { destruct p;unfold wire in J;apply Nat.eqb_eq in J;cbn [HeadCapacity.source];lia. }
  unfold distinct_ports. pose proof (HeadCapacity.additional _ _ P K).
  pose proof (main_capacity Hk);lia.
Qed.
End Lower.
Lemma sufficient n b : distinct_ports (IndexMachine.build n b false)<=n+2.
Proof.
  unfold distinct_ports. apply Nat.le_trans with (length (IndexMachine.ps n false));[apply NoDup_incl_length;
     [apply NoDup_nodup|intros p W;now apply nodup_In in W]|].
  change (length (IndexMachine.ps n false)<=n+2).
  unfold IndexMachine.ps,IndexMachine.columns. cbn [length]. rewrite length_map,length_seq;lia.
Qed.
Definition meets n b m r u l p w g :=
  valid (law n b) g /\ private_bound (law n b) g m /\
  message_bound g read r /\ message_bound g mode u /\
  local_bound (law n b) g 0 l /\ local_bound (law n b) g 1 p /\ distinct_ports g<=w.
Theorem witness n b u l p w : 2<n -> 0<b -> b<=u -> n+b+2<=l -> 2<=p -> n+2<=w ->
  meets n b 2 (block n b) u l p w (IndexMachine.build n b false).
Proof.
  intros Hn Hb U L P W. assert (N:0<n) by lia.
  destruct (IndexCost.channel_ok n b false) as [Er Eu].
  destruct (IndexCost.local_ok b false N) as [[xs [X M]] [ys [Y T]]].
  split;[now apply IndexProof.correct_device|]. split;[exact (IndexCost.memory_ok b false N)|].
  unfold message_bound;rewrite Er,Eu. cbn [IndexMachine.read_reply IndexMachine.mode_reply].
  cbn [IndexCost.count] in X. split;[reflexivity|]. split;[assumption|].
  split;[exists xs;split;[lia|assumption]|]. split;[exists ys;split;[lia|assumption]|].
  eapply Nat.le_trans;[apply sufficient|assumption].
Qed.
Theorem frontier n b m r u l p w k : 2<n -> 0<b -> m<=2 ->
  ((exists g, meets n b m r u l p w g) /\ TagBoundary.dynamic (law n b) k <->
    m=2 /\ block n b<=r /\ b<=u /\ n+b+2<=l /\ 2<=p /\ n+2<=w /\ width n b<=k).
Proof.
  intros Hn Hb Hm. rewrite <- TagBoundary.dynamic_exact,(IndexSchedule.boundary Hn Hb).
  split.
  - intros [[g [[C V] [M [R [U [L [P W]]]]]]] K].
    destruct (proj1 (IndexLocal.simultaneous Hn Hb) g m r u l p C M Hm R U L P)
      as [D [-> [R' [U' [L' P']]]]].
    pose proof (required Hn Hb C D M). intuition lia.
  - intros [-> [R [U [L [P [W K]]]]]]. split;[|assumption].
    exists (IndexMachine.build n b false).
    destruct (witness Hn Hb U L P W) as [D [M [B T]]].
    split;[assumption|]. split;[assumption|]. split;[exact (Nat.le_trans _ _ _ B R)|assumption].
Qed.
End IndexWires.
