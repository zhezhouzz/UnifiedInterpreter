From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export MessageLower.
Import ListNotations.
Set Implicit Arguments.

Module IndexLaw.
Import IndexData.
Definition mode := Slot 0 0.
Definition read := Slot 0 1.
Definition child v := Slot 0 (S (S v)).
Definition select i := issue mode i.
Definition ask x := issue read x.
Definition finish_read v := done read v.
Definition use v := issue (child v) 0.
Definition tick := issue (Slot 1 0) 0.
Definition front i := [select i].
Definition sent i x := front i ++ [ask x].
Definition count j := Eq (count_of (Lane 0)) (Lit j).
Definition which i := Eq (Get (Latest (Is mode) 0)) (Lit i).
Definition what x := Eq (Get (Latest (phase read false) 0)) (Lit x).
Definition use_rule v : rule :=
  (Is (child v), And (count 3) (Eq (Get (Latest (phase read true) 0)) (Lit v))).
Definition main t := filter (matches (Lane 0)) t.
Definition live t := negb (seen (Slot 1 0) false t).

Module Table.
Record matrix := Matrix {
  rows:nat;
  cols:nat;
  outputs:nat;
  cell:nat->nat->nat
}.
Definition bounded f := forall i x,i<rows f -> x<cols f -> cell f i x<outputs f.
Definition back f i x := sent i x ++ [finish_read (cell f i x)].
Definition exit f i x := back f i x ++ [use (cell f i x)].

(* 分支 1 的事件可以与分支 0 的任意一步交错。 *)
Definition letters f := map select (seq 0 (rows f)) ++ map ask (seq 0 (cols f)) ++
  map finish_read (seq 0 (outputs f)) ++ map use (seq 0 (outputs f)).
Definition restrict f u : rule :=
  let '(i,x) := u in
  (Both Closing (Except (Carries (cell f i x))), Neg (And (which i) (what x))).
Definition rules f : list rule :=
  (Is mode,count 0)::(phase read false,count 1)::(Closing,count 2)::
  (map use_rule (seq 0 (outputs f)) ++
  map (restrict f) (list_prod (seq 0 (rows f)) (seq 0 (cols f)))).
Definition law f := Theory (tick::letters f) (rules f).
Lemma members f e : In e (alphabet (law f)) <->
  e=tick \/ (exists i, i<rows f /\ e=select i) \/ (exists x, x<cols f /\ e=ask x) \/
  (exists v, v<outputs f /\ e=finish_read v) \/ (exists v, v<outputs f /\ e=use v).
Proof.
  cbn [law alphabet In].
  unfold letters. rewrite !in_app_iff,!in_map_iff. setoid_rewrite in_seq.
  split.
  - intros [<-|[(i & <- & Hi)|[(x & <- & Hx)|[(v & <- & Hv)|(v & <- & Hv)]]]];[auto| | | |].
    + right;left;exists i; split;[lia|reflexivity].
    + right;right;left;exists x;split;[lia|reflexivity].
    + right;right;right;left;exists v;split;[lia|reflexivity].
    + right;right;right;right;exists v;split;[lia|reflexivity].
  - intros [->|[(i & Hi & ->)|[(x & Hx & ->)|[(v & Hv & ->)|(v & Hv & ->)]]]];[auto| | | |].
    + right;left;exists i; split;[reflexivity|lia].
    + right;right;left;exists x;split;[reflexivity|lia].
    + right;right;right;left;exists v;split;[reflexivity|lia].
    + right;right;right;right;exists v;split;[reflexivity|lia].
Qed.
Inductive step (f:matrix) : word -> event -> Prop :=
| Choose i : i<rows f -> step f [] (select i)
| Query i x : i<rows f -> x<cols f -> step f (front i) (ask x)
| Complete i x : i<rows f -> x<cols f -> step f (sent i x) (finish_read (cell f i x))
| Use i x : i<rows f -> x<cols f -> step f (back f i x) (use (cell f i x)).
Inductive prefix (f:matrix) : word -> Prop :=
| Start : prefix f []
| Selected i : i<rows f -> prefix f (front i)
| Asked i x : i<rows f -> x<cols f -> prefix f (sent i x)
| Returned i x : i<rows f -> x<cols f -> prefix f (back f i x)
| Finished i x : i<rows f -> x<cols f -> prefix f (exit f i x).
Lemma next_prefix f t e : step f t e -> prefix f (t++[e]).
Proof. intro H;destruct H;constructor;assumption. Qed.
Lemma main_event f t e : step f t e -> matches (Lane 0) e = true.
Proof. intros H;destruct H;reflexivity. Qed.
Arguments main_event {f t e} _.
Lemma after_main t e : main (t++[e]) =
  if matches (Lane 0) e then main t ++ [e] else main t.
Proof. unfold main;rewrite filter_app;cbn [filter];destruct (matches _ _);now rewrite ?app_nil_r. Qed.
Lemma live_iff t : live t = true <-> ~In (point tick) (map point t).
Proof. unfold live. now rewrite negb_true_iff,<- not_true_iff_false,seen_exact. Qed.
Lemma live_main t e : matches (Lane 0) e = true -> live (t++[e]) = live t.
Proof.
  intros H. unfold live,seen. rewrite existsb_app. cbn [existsb].
  assert (E : matches (phase (Slot 1 0) false) e = false).
  { rewrite <- not_true_iff_false, matches_phase. intro E. injection E as E _.
    cbn [matches] in H. rewrite E in H;discriminate. }
  now rewrite E,!orb_false_r.
Qed.
Lemma live_tick t : live (t++[tick]) = false.
Proof. unfold live,seen;rewrite existsb_app. now destruct (existsb _ _). Qed.
Lemma point_main t o f : lane o = 0 ->
  (In (o,f) (map point t) <-> In (o,f) (map point (main t))).
Proof.
  intro H. rewrite !in_map_iff. split;intros [e [E Hx]];exists e;split;auto.
  - apply filter_In. split;[assumption|]. injection E as E _;cbn [matches];now rewrite E,H.
  - apply filter_In in Hx;tauto.
Qed.
Lemma select_main t : filter (matches (Is mode)) t = filter (matches (Is mode)) (main t).
Proof.
  induction t as [|[[[|j] i] f x] t IH]; [reflexivity| |];
    cbn [main filter matches owner lane] in *;now rewrite IH.
Qed.
Lemma ask_main t :
  filter (matches (phase read false)) t = filter (matches (phase read false)) (main t).
Proof.
  induction t as [|[[[|j] i] f x] t IH]; [reflexivity| |];
    cbn [main filter matches owner lane] in *;now rewrite IH.
Qed.
Lemma read_main t :
  filter (matches (phase read true)) t = filter (matches (phase read true)) (main t).
Proof.
  induction t as [|[[[|j] i] f x] t IH]; [reflexivity| |];
    cbn [main filter matches owner lane] in *;now rewrite IH.
Qed.
Definition pass f t e := forall r, In r (rules f) -> applies t e r.
Definition when_use t v := length (main t) = 3 /\
  meaning (Latest (phase read true) 0) (main t) = v.
Lemma tick_pass f t : pass f t tick.
Proof.
  intros r [<-|[<-|[<-|Hr]]];try (intro;discriminate).
  apply in_app_or in Hr as [Hr|Hr];apply in_map_iff in Hr as [a [<- _]].
  - intro;discriminate.
  - destruct a;intro;discriminate.
Qed.
Lemma select_pass f t i : pass f t (select i) <-> length (main t) = 0.
Proof.
  split.
  - intro H;specialize (H _ (or_introl eq_refl) eq_refl). now apply Nat.eqb_eq.
  - intros H r [<-|[<-|[<-|Hr]]];try (intro;discriminate).
    + intros _. exact (proj2 (Nat.eqb_eq _ _) H).
    + apply in_app_or in Hr as [Hr|Hr];apply in_map_iff in Hr as [a [<- _]].
      * intro;discriminate.
      * destruct a;intro;discriminate.
Qed.
Lemma ask_pass f t x : pass f t (ask x) <-> length (main t) = 1.
Proof.
  split.
  - intro H;specialize (H _ (or_intror (or_introl eq_refl)) eq_refl). now apply Nat.eqb_eq.
  - intros H r [<-|[<-|[<-|Hr]]];try (intro;discriminate).
    + intros _. exact (proj2 (Nat.eqb_eq _ _) H).
    + apply in_app_or in Hr as [Hr|Hr];apply in_map_iff in Hr as [a [<- _]].
      * intro;discriminate.
      * destruct a;intro;discriminate.
Qed.
Lemma use_pass f t v : v<outputs f -> (pass f t (use v) <-> when_use t v).
Proof.
  intro Hv.
  assert (E : holds (fun q => meaning q t) (snd (use_rule v)) = true <-> when_use t v).
  { unfold when_use,use_rule,count,count_of. cbn [snd holds eval meaning].
    rewrite andb_true_iff,!Nat.eqb_eq,read_main. reflexivity. }
  rewrite <- E. split.
  - intro H;apply (H (use_rule v)).
    + right;right;right;apply in_or_app;left. change (In (use_rule v) (map use_rule (seq 0 (outputs f)))).
      apply in_map,in_seq;lia.
    + change (same (child v) (child v) = true);apply same_spec;reflexivity.
  - intros H r [<-|[<-|[<-|Hr]]];try (intro;discriminate).
    apply in_app_or in Hr as [Hr|Hr];apply in_map_iff in Hr as [a [<- _]].
    + intro Eq. change (same (child v) (child a) = true) in Eq. apply same_spec in Eq.
      injection Eq as ->. exact H.
    + destruct a; intro;discriminate.
Qed.
Lemma finish_pass f t v i x :
   i<rows f -> x<cols f -> main t = sent i x ->
   (pass f t (finish_read v) <-> v=cell f i x).
Proof.
  intros Hi Hx Ht.
  assert (E : forall j y, applies t (finish_read v) (restrict f (j,y)) <->
             (v <> cell f j y -> ~(i=j /\ x=y))).
  { intros j y. unfold applies,restrict,which,what.
    cbn [fst snd holds eval meaning]. rewrite select_main,ask_main,Ht.
    change ((negb (v =? cell f j y) = true ->
      negb ((i =? j) && (x =? y)) = true) <-> (v <> cell f j y -> ~(i=j /\ x=y))).
    rewrite !negb_true_iff, Nat.eqb_neq, <- not_true_iff_false,andb_true_iff,!Nat.eqb_eq. tauto. }
  split.
  - intro H. specialize (H (restrict f (i,x))) as He.
    assert (Hr : In (restrict f (i,x)) (rules f)).
    { right;right;right;apply in_or_app;right;apply in_map,in_prod;apply in_seq;lia. }
    pose proof (proj1 (E i x) (He Hr)) as Hneq. destruct (Nat.eq_dec v (cell f i x));tauto.
  - intros -> r [<-|[<-|[<-|Hr]]];try (intro;discriminate).
    + intros _. apply Nat.eqb_eq. change (length (main t) = 2). now rewrite Ht.
    + apply in_app_or in Hr as [Hr|Hr];apply in_map_iff in Hr as [a [<- _]].
      * intro;discriminate.
      * destruct a as [j y];apply E;intros Hne [<- <-];contradiction.
Qed.
Lemma allowed_exact f t e : bounded f -> prefix f (main t) ->
  (allowed (law f) t e <-> (e=tick /\ live t=true) \/ step f (main t) e).
Proof.
  intros Hn Hp. split.
  - intros [Hin [Hf [Hclose Hr]]]. change (pass f t e) in Hr.
    apply members in Hin as [->|[(i & Hi & ->)|[(x & Hx & ->)|[(v & Hv & ->)|(v & Hv & ->)]]]].
    + left;split;[reflexivity|now apply live_iff].
    + right. apply select_pass in Hr. destruct Hp;try discriminate. now constructor.
    + right. apply ask_pass in Hr. destruct Hp;try discriminate. constructor;auto.
    + right. pose proof (Hr (Closing,count 2) (or_intror (or_intror (or_introl eq_refl))) eq_refl) as Hc.
      apply Nat.eqb_eq in Hc. change (length (main t)=2) in Hc.
      remember (main t) as ts eqn:E. destruct Hp;try discriminate.
      apply (proj1 (@finish_pass f t v i x H H0 (eq_sym E))) in Hr.
      subst v;constructor;auto.
    + right. apply (proj1 (@use_pass f t v Hv)) in Hr. unfold when_use in Hr.
      destruct Hr as [Hlen Ev]. destruct Hp;try discriminate.
      change (cell f i x = v) in Ev;subst v;constructor;auto.
  - intros [[-> Hl]|Hs].
    + split;[now left|]. split;[now apply live_iff|]. split;[discriminate|apply tick_pass].
    + assert (Hin : In e (alphabet (law f))).
      { apply members. destruct Hs;[right;left|right;right;left|right;right;right;left|right;right;right;right];
        eexists;split;[ |reflexivity| |reflexivity| |reflexivity| |reflexivity];auto using Hn. }
      split;[assumption|]. assert (Hl : lane (owner e)=0) by (destruct Hs;reflexivity).
      split.
      * unfold point at 1. rewrite (point_main t (owner e) (finish e) Hl).
        destruct Hs;cbn [In sent front back app map];intuition discriminate.
      * split.
        -- intro F. rewrite (point_main t (owner e) false Hl).
           destruct Hs;try discriminate. right;now left.
        -- change (pass f t e). remember (main t) as ts eqn:E. destruct Hs.
           ++ apply select_pass; now rewrite <- E.
           ++ apply ask_pass; now rewrite <- E.
           ++ now apply (proj2 (@finish_pass f t _ i x H H0 (eq_sym E))).
           ++ apply use_pass; [now apply Hn|]. unfold when_use. rewrite <- E. split;reflexivity.
Qed.
Theorem shape f t : bounded f -> legal (law f) t -> prefix f (main t).
Proof.
  intro Hn. induction t using rev_ind;intro Ht;[constructor|].
  apply legal_snoc in Ht as [Ht Ha]. specialize (IHt Ht).
  apply (proj1 (allowed_exact t x Hn IHt)) in Ha.
  rewrite after_main. destruct Ha as [[-> _]|Hs];[assumption|].
  rewrite (main_event Hs);now apply next_prefix.
Qed.
Lemma snoc f t e : bounded f -> legal (law f) t ->
  (legal (law f) (t++[e]) <-> (e=tick /\ live t=true) \/ step f (main t) e).
Proof. intros Hn Ht. rewrite legal_snoc,(allowed_exact t e Hn (shape Hn Ht));tauto. Qed.
Lemma front_ok f i : bounded f -> i<rows f -> legal (law f) (front i).
Proof.
  intros Hn Hi. change (legal (law f) ([]++[select i])).
  rewrite (snoc _ Hn (empty_legal _)). right;now constructor.
Qed.
Arguments front_ok {f i} _ _.
Lemma sent_ok f i x : bounded f -> i<rows f -> x<cols f -> legal (law f) (sent i x).
Proof.
  intros Hn Hi Hx. unfold sent. rewrite (snoc _ Hn (front_ok Hn Hi)). right;now constructor.
Qed.
Arguments sent_ok {f i x} _ _ _.
Lemma back_ok f i x : bounded f -> i<rows f -> x<cols f -> legal (law f) (back f i x).
Proof. intros Hn Hi Hx. unfold back. rewrite (snoc _ Hn (sent_ok Hn Hi Hx)). right;now constructor. Qed.
Arguments back_ok {f i x} _ _ _.
Lemma exit_ok f i x : bounded f -> i<rows f -> x<cols f -> legal (law f) (exit f i x).
Proof. intros Hn Hi Hx. unfold exit. rewrite (snoc _ Hn (back_ok Hn Hi Hx)). right;now constructor. Qed.
Arguments exit_ok {f i x} _ _ _.
End Table.

(* INDEX 的公理和全部前缀性质直接实例化查询表。 *)
Definition coordinates n b := Table.Matrix (2*b) (width n b) n (answer n b).
Lemma coordinates_bounded n b : 0<n -> Table.bounded (coordinates n b).
Proof. intros H i x _ _. exact (answer_bound b i x H). Qed.
Definition law n b := Table.law (coordinates n b).
Definition back n b i x := sent i x ++ [finish_read (answer n b i x)].
Definition exit n b i x := back n b i x ++ [use (answer n b i x)].
Definition step n b := Table.step (coordinates n b).
Definition prefix n b := Table.prefix (coordinates n b).
Definition live_main := Table.live_main.
Definition live_tick := Table.live_tick.
Definition after_main := Table.after_main.
Definition main_event := @Table.main_event.
Arguments main_event {f t e} _.
Lemma members n b e : In e (alphabet (law n b)) <->
  e=tick \/ (exists i, i<2*b /\ e=select i) \/ (exists x, x<width n b /\ e=ask x) \/
  (exists v, v<n /\ e=finish_read v) \/ (exists v, v<n /\ e=use v).
Proof. exact (Table.members (coordinates n b) e). Qed.
Lemma allowed_exact n b t e : 0<n -> prefix n b (main t) ->
  (allowed (law n b) t e <-> (e=tick /\ live t=true) \/ step n b (main t) e).
Proof. intro H. exact (Table.allowed_exact t e (coordinates_bounded b H)). Qed.
Theorem shape n b t : 0<n -> legal (law n b) t -> prefix n b (main t).
Proof. intros H T. exact (Table.shape (coordinates_bounded b H) T). Qed.
Lemma snoc n b t e : 0<n -> legal (law n b) t ->
  (legal (law n b) (t++[e]) <-> (e=tick /\ live t=true) \/ step n b (main t) e).
Proof. intros H T. exact (Table.snoc e (coordinates_bounded b H) T). Qed.
Lemma front_ok n b i : 0<n -> i<2*b -> legal (law n b) (front i).
Proof. intros H I. exact (Table.front_ok (coordinates_bounded b H) I). Qed.
Arguments front_ok {n b i} _ _.
Lemma sent_ok n b i x : 0<n -> i<2*b -> x<width n b -> legal (law n b) (sent i x).
Proof. intros H I X. exact (Table.sent_ok (coordinates_bounded b H) I X). Qed.
Arguments sent_ok {n b i x} _ _ _.
Lemma back_ok n b i x : 0<n -> i<2*b -> x<width n b -> legal (law n b) (back n b i x).
Proof. intros H I X. exact (Table.back_ok (coordinates_bounded b H) I X). Qed.
Arguments back_ok {n b i x} _ _ _.
Lemma exit_ok n b i x : 0<n -> i<2*b -> x<width n b -> legal (law n b) (exit n b i x).
Proof. intros H I X. exact (Table.exit_ok (coordinates_bounded b H) I X). Qed.
Arguments exit_ok {n b i x} _ _ _.
End IndexLaw.
