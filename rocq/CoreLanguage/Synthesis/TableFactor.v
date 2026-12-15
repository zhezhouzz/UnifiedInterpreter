From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export IndexLocal HeadCapacity.
Import ListNotations.
Set Implicit Arguments.

Module TableFactor.
Import Feedback Messages MessageLower IndexLaw IndexLaw.Table.

Definition proper f := bounded f /\ 0<rows f /\ 0<cols f.
Definition domain f := list_prod (seq 0 (rows f)) (seq 0 (cols f)).
Definition image f := nodup Nat.eq_dec (map (fun a=>cell f (fst a) (snd a)) (domain f)).
Definition results f := length (image f).
Lemma in_domain f i x : In (i,x) (domain f) <-> i<rows f /\ x<cols f.
Proof. unfold domain. rewrite in_prod_iff,!in_seq. lia. Qed.
Lemma in_image f v : In v (image f) <->
  exists i x, i<rows f /\ x<cols f /\ v=cell f i x.
Proof.
  unfold image;rewrite nodup_In,in_map_iff.
  split.
  - intros [[i x] [<- W]]. apply in_domain in W;exists i,x;tauto.
  - intros [i [x [I [X ->]]]]. exists (i,x);split;[reflexivity|now apply in_domain].
Qed.
Definition blocks f m u r (h a:nat->nat) (z d:nat->nat->nat) :=
  (forall i,i<rows f -> h i<m /\ a i<u) /\
  (forall q x,q<m -> x<cols f -> z q x<r) /\
  forall i x,i<rows f -> x<cols f -> d (a i) (z (h i) x)=cell f i x.
Definition factors f m u r := exists h a z d,blocks f m u r h a z d.

(* 列表下标给任意编码重新编号。只有已出现的值需要保留原义。 *)
Section Rank.
Context {X:Type} (eqx:forall a b:X,{a=b}+{a<>b}).
Fixpoint index (xs:list X) x :=
  match xs with []=>0 | y::ys=>if eqx x y then 0 else S (index ys x) end.
Lemma numbered xs x : In x xs -> nth_error xs (index xs x)=Some x.
Proof.
  induction xs as [|y xs IH];[contradiction|]. cbn [index].
  destruct (eqx x y);[now subst|]. intros [E|H];[congruence|now apply IH].
Qed.
Lemma index_bound xs x : In x xs -> index xs x<length xs.
Proof. intros I. apply nth_error_Some. rewrite numbered by assumption. discriminate. Qed.
Lemma index_nth xs x y : In x xs -> nth (index xs x) xs y=x.
Proof. intros I;apply nth_error_nth;now apply numbered. Qed.
End Rank.

(* 两个读取续延仅通过所有可能的读取回复之后可见的请求位置进行区分。 *)
Definition predict g (c:thread (api g)) v :=
  match advance c (issue read v) with
  | None=>0
  | Some w=>match AxiomRun.header w with Some i=>i-2 | None=>0 end
  end.
Arguments predict g c v : clear implicits.
Definition profile g c := map (predict g c) (formats g read).
Arguments profile g c : clear implicits.
Definition after_mode g i := profile g (local g (front i) 0).
Definition profiles f g := nodup bank_dec (map (after_mode g) (seq 0 (rows f))).
Lemma in_profiles f g i : i<rows f -> In (after_mode g i) (profiles f g).
Proof. intro I;unfold profiles;apply nodup_In,in_map,in_seq;lia. Qed.
Definition response_at g q x :=
  match control g q (observation (current g (front 0))) (ask x) with
  | Some a=>snd a | None=>0
  end.
Definition store g xs i := index Nat.eq_dec xs (memory g (front i)).
Definition tell f g i := index bank_dec (profiles f g) (after_mode g i).
Definition transmit g xs q x :=
  let v:=response_at g (nth q xs 0) x in
  if in_dec Nat.eq_dec v (formats g read) then index Nat.eq_dec (formats g read) v else 0.
Definition decode f g a z := nth z (nth a (profiles f g) []) 0.

(* 完成时才回复会隐藏主分支的请求。此时各个结果只能由私有状态区分。 *)
Definition witness f v :=
  match find (fun a=>cell f (fst a) (snd a)=?v) (domain f) with
  | Some a=>a | None=>(0,0)
  end.
Lemma witness_ok f v : In v (image f) ->
  exists i x, witness f v=(i,x) /\ i<rows f /\ x<cols f /\ cell f i x=v.
Proof.
  intro V. apply in_image in V as [i [x [I [X ->]]]].
  destruct (@locate _ (fun a=>cell f (fst a) (snd a)=?cell f i x)
    (domain f) (i,x) (proj2 (in_domain _ _ _) (conj I X)) (Nat.eqb_refl _))
    as [[j y] [E [N F]]].
  unfold witness;rewrite E. apply in_domain in N as [J Y]. apply Nat.eqb_eq in F.
  exists j,y. repeat split;assumption.
Qed.
Theorem late f g m : bounded f -> correct (law f) g ->
  waiting (api g) read=true -> private_bound (law f) g m -> results f<=m.
Proof.
  intros B C D [xs [L R]].
  assert (V:forall i x j y, i<rows f -> x<cols f -> j<rows f -> y<cols f ->
     observation (current g (sent i x))=observation (current g (sent j y))).
  { intros i x j y I X J Y. apply same_view. intros [|s].
    - exact (eq_trans (hidden C (sent_ok B I X) D) (eq_sym (hidden C (sent_ok B J Y) D))).
    - assert (E:forall a b,a<rows f -> b<cols f -> local g (sent a b) (S s)=local g [] (S s)).
      { intros a b A U. exact (eq_trans (change_none (S s) C (sent_ok B A U) ltac:(discriminate))
          (@change_none _ _ [] (select a) (S s) C (front_ok B A) ltac:(discriminate))). }
      now rewrite !E by assumption. }
  eapply Nat.le_trans;[|exact L]. unfold results.
  apply (distinguish_length (f:=fun v=>let '(i,x):=witness f v in memory g (sent i x))).
  - apply NoDup_nodup.
  - intros v w Hv Hw. destruct (witness_ok f v Hv) as [i [x [E [I [X <-]]]]].
    destruct (witness_ok f w Hw) as [j [y [F [J [Y <-]]]]]. rewrite E,F. intro M.
    pose proof (proj2 (menu_test _ C (sent_ok B I X)) (back_ok B I X)) as H.
    unfold memory in M. unfold probe in H. rewrite M,(V i x j y I X J Y) in H.
    apply (proj1 (menu_test _ C (sent_ok B J Y))) in H.
    rewrite (snoc _ B (sent_ok B J Y)) in H. destruct H as [[G _]|H];[discriminate|].
    change (step f [select j;ask y] (finish_read (cell f i x))) in H. now inversion H.
  - intros v Hv. destruct (witness_ok f v Hv) as [i [x [E [I [X _]]]]]. rewrite E.
    exact (R _ _ (sent_ok B I X) (reachable C (sent_ok B I X))).
Qed.
Section Necessity.
Variable f:matrix.
Variable g:device.
Hypothesis B:bounded f.
Hypothesis I:0<rows f.
Hypothesis X:0<cols f.
Hypothesis C:correct (law f) g.
Hypothesis D:waiting (api g) read=false.

Lemma front_head i : i<rows f -> AxiomRun.header (local g (front i) 0)=Some 1.
Proof. intro H;exact (needs C (sent_ok B H X)). Qed.
Lemma immediate : waiting (api g) mode=false.
Proof.
  destruct (waiting (api g) mode) eqn:E;[|reflexivity].
  pose proof (@hidden _ _ [] mode 0 C (front_ok B I) E) as H.
  change (AxiomRun.header (local g (front 0) 0)=None) in H.
  now rewrite front_head in H by assumption.
Qed.
Lemma early_head i x : i<rows f -> x<cols f ->
   AxiomRun.header (local g (sent i x) 0)=Some (S (S (cell f i x))).
Proof.
  intros Hi Hx. pose proof (needs C (exit_ok B Hi Hx)) as E.
  change (AxiomRun.header (local g (back f i x) (lane read))=Some (S (S (cell f i x)))) in E.
  unfold back,finish_read in E. rewrite (unchanged C (back_ok B Hi Hx) D) in E. exact E.
Qed.
Lemma before_view i : i<rows f ->
  observation (current g (front i))=observation (current g (front 0)).
Proof.
  intro Hi. apply same_view. intros [|j];[now rewrite !front_head|].
  assert (E: forall k,k<rows f -> local g (front k) (S j)=local g [] (S j)).
  { intros k Hk;exact (@change_none _ _ [] (select k) (S j) C (front_ok B Hk) ltac:(discriminate)). }
  now rewrite !E.
Qed.
Lemma value_at i x : i<rows f -> response_at g (memory g (front i)) x=value g (front i) (ask x).
Proof. intro Hi;unfold response_at,memory,value,probe. now rewrite (before_view Hi). Qed.
Lemma predict_at i x : i<rows f -> x<cols f ->
  predict g (local g (front i) 0) (value g (front i) (ask x))=cell f i x.
Proof.
  intros Hi Hx. pose proof (proj1 (next C (sent_ok B Hi Hx))) as F.
  change (advance (local g (front i) 0) (issue read (value g (front i) (ask x))) =
     Some (local g (sent i x) 0)) in F.
  unfold predict. rewrite F,early_head by assumption. lia.
Qed.
Lemma profiles_cost : length (profiles f g)<=length (formats g mode).
Proof.
  set (p:=fun a=>match advance (local g [] 0) (issue mode a) with
                Some w=>profile g w | None=>[] end).
  rewrite <- (length_map p (formats g mode)).
  apply NoDup_incl_length;[apply NoDup_nodup|].
  intros u H. unfold profiles in H. apply nodup_In,in_map_iff in H as [i [<- Hi]].
  apply in_seq in Hi. pose proof (front_ok B (proj2 Hi)) as T.
  apply in_map_iff. exists (value g [] (select i));split.
  - pose proof (proj1 (@next _ _ [] (select i) C T)) as F.
    change (advance (local g [] 0) (issue mode (value g [] (select i))) =
     Some (local g (front i) 0)) in F. unfold p. now rewrite F.
  - exact (@early_token _ _ [] mode i C T immediate).
Qed.
Lemma private_minimum m : private_bound (law f) g m -> 2<=m.
Proof.
  intros [xs [L R]]. pose proof (sent_ok B I X) as T. pose proof (back_ok B I X) as U.
  assert (E:observation (current g (back f 0 0))=observation (current g (sent 0 0))).
  { apply same_view. intros [|j].
    - exact (f_equal AxiomRun.header (unchanged C U D)).
    - exact (f_equal AxiomRun.header (change_none (S j) C U ltac:(discriminate))). }
  assert (F:memory g (back f 0 0)<>memory g (sent 0 0)).
  { intro M. unfold memory in M.
    pose proof (proj2 (menu_test _ C T) U) as G. unfold probe in G. rewrite <- M,<- E in G.
    apply (proj1 (menu_test _ C U)) in G. rewrite (snoc _ B U) in G.
    destruct G as [[Q _]|Q];[discriminate|]. change (step f
     [select 0;ask 0;finish_read (cell f 0 0)] (finish_read (cell f 0 0))) in Q. inversion Q. }
  pose proof (R _ _ U (reachable C U)). pose proof (R _ _ T (reachable C T)).
  unfold memory in F. destruct xs as [|x [|y ys]];cbn [length In] in *;intuition congruence || lia.
Qed.
Theorem factorization m u r :
  private_bound (law f) g m -> length (profiles f g)<=u -> message_bound g read r ->
  factors f m u r.
Proof.
  intros [xs [L R]] U P. unfold message_bound in P.
  exists (store g xs),(tell f g),(transmit g xs),(decode f g).
  split.
  - intros i Hi. unfold store,tell. split.
    + eapply Nat.lt_le_trans;[apply index_bound|exact L].
      exact (R _ _ (front_ok B Hi) (reachable C (front_ok B Hi))).
    + eapply Nat.lt_le_trans;[apply index_bound,in_profiles;assumption|assumption].
  - split.
    + intros q x _ _. unfold transmit. destruct (in_dec _ _ _) as [V|].
      * eapply Nat.lt_le_trans;[apply index_bound;assumption|assumption].
      * pose proof (early_token C (sent_ok B I X) D) as V.
        destruct (formats g read);[contradiction|cbn [length] in P;lia].
    + intros i x Hi Hx. unfold decode,transmit,store,tell.
      pose proof (R _ _ (front_ok B Hi) (reachable C (front_ok B Hi))) as M.
      rewrite (index_nth bank_dec _ _ [] (in_profiles f g Hi)).
      change (In (memory g (front i)) xs) in M. rewrite (index_nth Nat.eq_dec _ _ 0 M),value_at by assumption.
      pose proof (early_token C (sent_ok B Hi Hx) D) as V.
      destruct (in_dec _ _ _) as [Z|Z];[|contradiction].
      unfold after_mode,profile. rewrite (nth_indep _ _ (predict g (local g (front i) 0) 0))
        by (rewrite length_map;now apply index_bound).
      rewrite map_nth,index_nth by assumption. now apply predict_at.
Qed.
(* 用结果或读取续延的行为作可判等的键，避免假设函数外延性。 *)
Inductive key := StartKey | Output (v:nat) | Reading (xs:bank).
Definition key_of (w:thread (api g)) :=
  match AxiomRun.header w with
  | Some 1=>Reading (profile g w)
  | Some (S (S v))=>Output v
  | _=>StartKey
  end.
Definition keys := StartKey::(map Output (image f) ++ map Reading (profiles f g)).
Lemma keys_unique : NoDup keys.
Proof.
  constructor.
  - intro W;apply in_app_or in W as [W|W];apply in_map_iff in W as [a [E _]];discriminate.
  - apply NoDup_app.
    + apply distinguish_map;[apply NoDup_nodup|intros a b _ _ E;now injection E].
    + apply distinguish_map;[apply NoDup_nodup|intros a b _ _ E;now injection E].
    + intros x U V. apply in_map_iff in U as [a [<- _]],V as [b [E _]];discriminate.
Qed.
Lemma key_used k : In k keys ->
  exists t,legal (law f) t /\ IndexLocal.needed (law f) g (local g t 0) /\
    key_of (local g t 0)=k.
Proof.
  intros [<-|U].
  - exists [];split;[apply empty_legal|]. split.
    + exists [],mode,0. split;[reflexivity|]. split;[exact (front_ok B I)|reflexivity].
    + unfold key_of. pose proof (@needs _ _ [] mode 0 C (front_ok B I)) as E.
      change (AxiomRun.header (local g [] 0)=Some 0) in E. now rewrite E.
  - apply in_app_or in U as [U|U];apply in_map_iff in U as [a [<- H]].
    + apply in_image in H as [i [x [Hi [Hx ->]]]]. exists (back f i x).
      split;[exact (back_ok B Hi Hx)|]. split.
      * exists (back f i x),(child (cell f i x)),0. split;[reflexivity|].
        split;[exact (exit_ok B Hi Hx)|reflexivity].
      * pose proof (needs C (exit_ok B Hi Hx)) as E.
        change (AxiomRun.header (local g (back f i x) 0)=Some (S (S (cell f i x)))) in E.
        unfold key_of;now rewrite E.
    + unfold profiles in H. apply nodup_In,in_map_iff in H as [i [<- Hi]].
      apply in_seq in Hi. exists (front i). split;[exact (front_ok B (proj2 Hi))|]. split.
      * exists (front i),read,0. split;[reflexivity|]. split;[exact (sent_ok B (proj2 Hi) X)|reflexivity].
      * unfold key_of. rewrite front_head by lia. reflexivity.
Qed.
Lemma representatives ks : incl ks keys ->
  exists xs:list (thread (api g)),map key_of xs=ks /\
    forall w,In w xs -> (exists t,legal (law f) t /\ w=local g t 0) /\
                        IndexLocal.needed (law f) g w.
Proof.
  induction ks as [|k ks IH];intro W.
  - exists [];split;[reflexivity|intros w []].
  - destruct (key_used (W k (or_introl eq_refl))) as [t [T [N E]]].
    destruct (IH ltac:(intros v Hv;apply W;now right)) as [xs [M R]].
    exists (local g t 0::xs);split;[cbn [map];now rewrite E,M|].
    intros w [<-|U];[split;[eauto|assumption]|now apply R].
Qed.
Theorem local_cost l : local_bound (law f) g 0 l ->
  results f+length (profiles f g)+2<=l.
Proof.
  intros [ys [L H]].
  destruct (representatives (ks:=keys) (incl_refl _)) as [xs [M R]].
  assert (J:incl xs ys).
  { intros w Hw. destruct (R _ Hw) as [[t [T ->]] _]. exact (H _ _ T (reachable C T)). }
  assert (N:NoDup xs) by (apply (NoDup_map_inv key_of);rewrite M;exact keys_unique).
  assert (P: length xs=S (results f+length (profiles f g))).
  { rewrite <- (length_map key_of xs), M. unfold keys,results. cbn [length].
    now rewrite length_app,!length_map. }
  destruct (Nat.lt_ge_cases (length xs) (length ys)) as [Less|More];[lia|].
  exfalso. apply (IndexLocal.last_local C). intros t T.
  apply (proj2 (R (local g t 0) (NoDup_length_incl N More J _
            (H _ _ T (reachable C T))))).
Qed.
Definition capacity f u l := Nat.min u (l-(results f+2)).
Theorem necessary m u r l :
  private_bound (law f) g m -> message_bound g mode u -> message_bound g read r ->
  local_bound (law f) g 0 l -> 2<=m /\ factors f m (capacity f u l) r.
Proof.
  intros M U R L. split;[exact (private_minimum M)|]. apply factorization;auto.
  unfold capacity,message_bound in *. pose proof profiles_cost. pose proof (local_cost L);lia.
Qed.
End Necessity.
End TableFactor.
