From Stdlib Require Import List Bool PeanoNat Lia Cantor.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export TagBoundary Echo.
Import ListNotations.
Set Implicit Arguments.

Module TagGraph.
Import Echo SchedulerTags TagBoundary.

Definition edge := (nat * nat)%type.
Definition graph := list edge.
Definition source (a : edge) := Slot (S (Cantor.to_nat a)) 0.
Definition mark a := issue (source a) 0.
Definition adjacent (a : edge) x := fst a = x \/ snd a = x.
Definition vertices (G : graph) := flat_map (fun a => [fst a;snd a]) G.
Definition at_start : rule := (Except (Is root),Eq (Get (Count Any)) (Lit 0)).
Definition after : rule := (Is root,occurs Any).
Definition restrict (a : edge) : rule :=
  (Both (Is root) (Except (Either (Carries (fst a)) (Carries (snd a)))),
     Neg (occurs (Is (source a)))).
Definition law (G : graph) :=
  Theory (map mark G ++ map call (vertices G)) (at_start :: after :: map restrict G).
Lemma points G x : In x (vertices G) <-> exists a, In a G /\ adjacent a x.
Proof.
  unfold vertices,adjacent. rewrite in_flat_map. split.
  - intros [a [Ha [H|[H|[]]]]]; exists a; auto.
  - intros [a [Ha [H|H]]]; exists a; cbn;auto.
Qed.
Lemma letters G e : In e (alphabet (law G)) <->
  (exists a, In a G /\ e=mark a) \/ (exists x, In x (vertices G) /\ e=call x).
Proof.
  cbn [law alphabet]. rewrite in_app_iff,!in_map_iff.
  split; intros [[a [H E]]|[a [H E]]]; [left|right|left|right]; exists a;auto.
Qed.
Lemma trigger G a : In a G -> legal (law G) [mark a].
Proof.
  intro H. change (legal (law G) ([]++[mark a])). apply legal_snoc. split; [apply empty_legal|].
  split; [apply letters; left;eauto|]. split; [auto|]. split; [discriminate|].
  intros r [<-|[<-|Hin]]; [intro;reflexivity|intro;discriminate|].
  apply in_map_iff in Hin as [u [<- _]]. intro E; discriminate.
Qed.
Lemma source_inj a b : source a = source b -> a=b.
Proof.
  intro H. apply Cantor.to_nat_inj.
  change (Slot (S (Cantor.to_nat a)) 0 = Slot (S (Cantor.to_nat b)) 0) in H. now injection H.
Qed.
Lemma restrict_exact a b x :
  applies [mark a] (call x) (restrict b) <-> (a=b -> adjacent b x).
Proof.
  change ((negb (Nat.eqb x (fst b) || Nat.eqb x (snd b)) = true ->
     negb (1 <=? length (if same (source a) (source b) then [mark a] else [])) = true)
    <-> (a=b -> fst b=x \/ snd b=x)).
  rewrite negb_true_iff,orb_false_iff,!Nat.eqb_neq.
  destruct (same (source a) (source b)) eqn:E.
  - apply same_spec,source_inj in E; subst.
    cbn [length Nat.leb negb]. destruct (Nat.eq_dec x (fst b)),(Nat.eq_dec x (snd b));intuition congruence.
  - assert (Hne : a<>b) by (intro H;subst;rewrite (proj2 (same_spec _ _) eq_refl) in E;discriminate).
    cbn. intuition congruence.
Qed.
Lemma choice G a x : In a G -> adjacent a x -> legal (law G) [mark a;call x].
Proof.
  intros Ha Hx. change (legal (law G) ([mark a] ++ [call x])). apply legal_snoc.
  split; [now apply trigger|]. split.
  - apply letters;right. exists x;split; [apply points; exists a;auto|reflexivity].
  - split; [intros [E|[]];discriminate|]. split; [discriminate|].
    intros r [<-|[<-|Hin]]; [intro;discriminate|intro;reflexivity|].
    apply in_map_iff in Hin as [b [<- _]]. apply (proj2 (restrict_exact a b x)); intros <-;assumption.
Qed.
Lemma only G t e : legal (law G) (t++[e]) ->
  (exists a, In a G /\ t=[] /\ e=mark a) \/
  (exists a x, In a G /\ t=[mark a] /\ e=call x /\ adjacent a x).
Proof.
  rewrite legal_snoc. intros [Ht [Hi [Hnew [_ Hlaw]]]].
  apply letters in Hi as [[a [Ha ->]]|[x [Hx ->]]].
  - left; exists a; split; [auto|]. specialize (Hlaw at_start (or_introl eq_refl) eq_refl).
    destruct t; [auto|discriminate].
  - right. specialize (Hlaw after (or_intror (or_introl eq_refl)) eq_refl) as Hbefore.
    destruct t as [|u us]; [discriminate|].
    assert (Hletter : forall f, In f (u::us) -> exists a, In a G /\ f=mark a).
    { intros f Hf. pose proof (proj1 Ht _ Hf) as Hin.
      apply letters in Hin as [H|[v [_ ->]]]; [exact H|].
      exfalso. apply Hnew. apply in_map_iff. exists (call v);auto. }
    destruct (Hletter u (or_introl eq_refl)) as [a [Ha ->]].
    destruct us as [|z zs].
    + exists a,x;split; [auto|]. split; [reflexivity|]. split; [reflexivity|].
      apply (proj1 (restrict_exact a a x)); [|reflexivity].
      apply Hlaw. right;right; now apply in_map.
    + destruct (Hletter z (or_intror (or_introl eq_refl))) as [b [_ ->]].
      pose proof (proj2 (proj2 (proj2 Ht) [mark a] (mark b) zs eq_refl)
        at_start (or_introl eq_refl) eq_refl). discriminate.
Qed.
Lemma implementable G : exists g, AxiomSynthesis.valid (law G) g.
Proof.
  set (k := (fun _ => false) : Feedback.delay).
  set (p := (fun _ => Invoke 0 (fun _ => Halt)) : program).
  assert (H : Feedback.supports (law G) k p).
  { intros t e He. apply only in He as [(a & _ & -> & ->)|(a & x & _ & -> & -> & _)];
    split; [reflexivity|intro;reflexivity|reflexivity|intro;reflexivity]. }
  assert (Hp : AxiomAPI.permitted (law G) k) by (intros o E;discriminate).
  assert (Hd : Diagnostics.diagnose (law G) k = None) by
    (apply Diagnostics.diagnosis_exact; exact (Feedback.control_necessary H)).
  exists (AxiomRun.install (law G) k). split; [exact (AxiomRun.installed Hp Hd)|].
  change (AxiomAPI.permitted (law G) (Feedback.waiting (AxiomAPI.abi (law G) k))).
  intros o E. rewrite (AxiomAPI.wait_for Hp) in E. discriminate.
Qed.

Definition paint G k (f : nat -> nat) :=
  (forall x, In x (vertices G) -> f x < k) /\
  forall x y, In (x,y) G -> x<>y -> f x <> f y.
Definition encode (f : nat -> nat) e :=
  if same (owner e) root then f (payload e) else 0.
Theorem reduction G k : 0<k ->
  ((exists c, static (law G) k c) <-> (exists f, paint G k f)).
Proof.
  intro Hk. split.
  - intros [c [Hb Hs]]. exists (fun x=> c (call x));split.
    + intros x Hx. apply points in Hx as [a [Ha Hx]].
      apply Hb. exists [mark a]. now apply choice.
    + intros x y Hxy Hne E.
      assert (H : call x=call y).
      { apply (Hs [mark (x,y)]); [|assumption]. unfold coenabled.
        split; [apply choice;[assumption|now left]|].
        split; [apply choice;[assumption|now right]|reflexivity]. }
      apply Hne; now injection H.
  - intros [f [Hb Hf]]. exists (encode f). split.
    + intros e [t He]. apply only in He as [(a & _ & _ & ->)|(a & x & Ha & _ & -> & Hx)].
      * exact Hk.
      * change (f x < k). apply Hb,points. exists a;auto.
    + intros t e u [He [Hu Hp]] E.
      apply only in He as [(a & _ & -> & ->)|(a & x & Ha & -> & -> & Hx)];
        apply only in Hu as [(b & _ & Ht & ->)|(b & y & _ & Ht & -> & Hy)]; try discriminate.
      * change (BeginAt (S (Cantor.to_nat a)) = BeginAt (S (Cantor.to_nat b))) in Hp.
        injection Hp as Hp. apply Cantor.to_nat_inj in Hp. now subst.
      * assert (Hab : a=b) by (apply source_inj; exact (f_equal (fun t=> owner (hd (call 0) t)) Ht)).
        subst b. destruct a as [i j]. change (f x=f y) in E.
        destruct (Nat.eq_dec i j) as [->|Hne].
        -- unfold adjacent in *. cbn in Hx,Hy. intuition congruence.
        -- specialize (Hf i j Ha Hne). unfold adjacent in *. cbn in Hx,Hy. intuition congruence.
Qed.
Theorem adaptive G : capacity (law G) <= 2.
Proof.
  apply dynamic_exact. intros t Ht a. destruct t as [|e t].
  - destruct a as [[|j]|o].
    + exists (fun _ => None). intros u Hu E. apply only in Hu as
       [(b & _ & _ & ->)|(b & x & _ & H & _)];discriminate.
    + exists (fun _ => Some (mark (Cantor.of_nat j))). intros u Hu E.
      apply only in Hu as [(b & _ & _ & ->)|(b & x & _ & H & _)]; [|discriminate].
      change (BeginAt (S (Cantor.to_nat b)) = BeginAt (S j)) in E. injection E as <-.
      exists 0. rewrite Cantor.cancel_of_to. split;[lia|reflexivity].
    + exists (fun _ => None). intros u Hu E. apply only in Hu as
       [(b & _ & _ & ->)|(b & x & _ & H & _)];discriminate.
  - set (b := Cantor.of_nat (Nat.pred (lane (owner e)))).
    exists (fun i => Some (call (if i =? 0 then fst b else snd b))).
    intros u Hu E. apply only in Hu as [(v & _ & H & _)|(v & x & _ & H & -> & Hx)];[discriminate|].
    injection H as -> ->. unfold b.
    change (exists i, i<2 /\ Some (call (if i =? 0 then fst (Cantor.of_nat (Cantor.to_nat v))
                               else snd (Cantor.of_nat (Cantor.to_nat v)))) = Some (call x)).
    rewrite Cantor.cancel_of_to. destruct Hx as [<-|<-];[exists 0|exists 1]; split; [lia|reflexivity|lia|reflexivity].
Qed.
Lemma two_options G x y : In (x,y) G -> x<>y -> 2<=capacity (law G).
Proof.
  intros Hin Hne.
  eapply Nat.le_trans; [|apply (capacity_ok (BeginAt 0) (trigger G (x,y) Hin))].
  change (length [call x;call y] <= group_size (Raw.menu (law G) [mark (x,y)]) (BeginAt 0)).
  apply NoDup_incl_length.
  - constructor; [intros [E|[]];apply Hne; now injection E|].
    constructor; [intros []|constructor].
  - intros e [<-|[<-|[]]]; apply candidates; try (apply trigger;assumption);
    split; try reflexivity; apply choice; [assumption|now left|assumption|now right].
Qed.
Definition clique n := list_prod (seq 0 n) (seq 0 n).
Lemma full n x y : x<n -> y<n -> In (x,y) (clique n).
Proof. intros;apply in_prod;apply in_seq;lia. Qed.
Lemma clique_exact n k : 1<n -> (exists f, paint (clique n) k f) <-> n<=k.
Proof.
  intro Hn. split.
  - intros [f [Hb Hp]].
    rewrite <- (length_seq n 0),<- (length_seq k 0).
    eapply (distinguish_length (f:=f)); [apply seq_NoDup| |].
    + intros x y Hx Hy E. destruct (Nat.eq_dec x y) as [H|H]; [assumption|].
      exfalso; apply (Hp x y); [apply full;apply in_seq in Hx,Hy;lia|assumption|exact E].
    + intros x Hx. apply in_seq; split; [lia|]. cbn. apply Hb,points. exists (x,x).
      split; [apply full;apply in_seq in Hx;lia|now left].
  - intro Hk. exists (fun x=>x). split; [|auto].
    intros x Hx. apply points in Hx as [[a b] [Hin [<-|<-]]];
      apply in_prod_iff in Hin as [Ha Hb]; apply in_seq in Ha,Hb; cbn; lia.
Qed.
Theorem gap n : 1<n ->
  (exists g, AxiomSynthesis.valid (law (clique n)) g) /\
  capacity (law (clique n)) = 2 /\
  (exists c, synthesize (law (clique n)) = Some (n,c)).
Proof.
  intro Hn. split; [apply implementable|].
  assert (Hw : capacity (law (clique n)) = 2).
  { apply Nat.le_antisymm; [apply adaptive|].
    eapply two_options with (x:=0) (y:=1); [apply full|];lia. }
  split; [assumption|]. destruct (total (law (clique n))) as [k [c Hc]].
  destruct (minimum _ Hc) as [Hs Hb].
  assert (Hk : 0<k) by (pose proof (TagBoundary.compatible Hs);lia).
  assert (Hnk : n<=k).
  { apply (clique_exact _ Hn). apply (reduction _ Hk). eauto. }
  assert (Hkn : k<=n).
  { destruct (proj2 (reduction (clique n) (k:=n) ltac:(lia))
     (proj2 (clique_exact _ Hn) (Nat.le_refl n))) as [f Hf]. now apply (Hb _ f). }
  assert (E : k=n) by lia. subst k. now exists c.
Qed.
End TagGraph.
