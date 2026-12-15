From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Axiomatic Require Import TraceSemantics.
From UnifiedInterpreter.CoreLanguage.Derived Require Import Soundness Completeness.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Protocols.
Import ListNotations.
Set Implicit Arguments.

(* 两个互斥的完成事件投影到 Core Language 的单比特通知协议。 *)
Definition flag_rules give take : list rule :=
  [(give, Eq (count_of give) (count_of take));
   (take, Eq (count_of give) (Plus (count_of take) (Lit 1)))].
Definition flag_select give take e a :=
  matches (match a with FlagSet => give | FlagWait => take end) e = true.
Definition disjoint give take := forall e, matches give e = true -> matches take e = true -> False.
Definition channel A p give take t :=
  denotes (Theory (alphabet A) (laws A ++ flag_rules give take)) p t.
Definition letter (give take : test) e :=
  if matches give e then [FlagSet] else if matches take e then [FlagWait] else [].
Definition letters give take t := flat_map (letter give take) t.
Definition cycle := star (fun b => b = [FlagSet;FlagWait]).
Definition alternating := prefix_language cycle.
Lemma letters_project give take t : projection (flag_select give take) t (letters give take t).
Proof.
  induction t as [|e t IH]; [constructor|].
  unfold letters in *. cbn [flat_map]. unfold letter at 1.
  destruct (matches give e) eqn:Eg.
  - apply ProjectKeep; auto.
  - destruct (matches take e) eqn:Et.
    + apply ProjectKeep; auto.
    + apply ProjectSkip; [|assumption]. intros [[] H]; unfold flag_select in H; congruence.
Qed.
Lemma flag_unique give take t w : disjoint give take ->
  projection (flag_select give take) t w -> w = letters give take t.
Proof.
  intros Hd Hp. eapply projection_unique; [|exact Hp|apply letters_project].
  intros e [] [] H1 H2; try reflexivity; exfalso; now apply (Hd e).
Qed.
Lemma letters_snoc give take t e :
  letters give take (t ++ [e]) = letters give take t ++ letter give take e.
Proof. unfold letters. rewrite flat_map_app. cbn. now rewrite app_nil_r. Qed.
Lemma cycle_prefix w : cycle w -> alternating w /\ alternating (w ++ [FlagSet]).
Proof.
  intro H. split.
  - exists w; split; [assumption|exists []; now rewrite app_nil_r].
  - exists (w ++ [FlagSet;FlagWait]); split.
    + unfold cycle in *. now apply star_snoc.
    + exists [FlagWait]; now rewrite <- app_assoc.
Qed.
Definition balance give take t :=
  let g := meaning (Count give) t in let k := meaning (Count take) t in
  (g=k /\ cycle (letters give take t)) \/
  (g=S k /\ exists w, cycle w /\ letters give take t = w ++ [FlagSet]).
Lemma increment p t e : meaning (Count p) (t ++ [e]) =
  if matches p e then S (meaning (Count p) t) else meaning (Count p) t.
Proof.
  cbn [meaning]. rewrite filter_app,length_app. cbn [filter]. destruct (matches _ _); cbn; lia.
Qed.
Lemma flag_requirements give take t e :
  (forall r, In r (flag_rules give take) -> applies t e r) <->
  (matches give e = true -> meaning (Count give) t = meaning (Count take) t) /\
  (matches take e = true -> meaning (Count give) t = S (meaning (Count take) t)).
Proof.
  unfold flag_rules,applies; cbn [In]. split.
  - intros H; split; intro He.
    + apply Nat.eqb_eq. apply (H _ (or_introl eq_refl) He).
    + rewrite <- Nat.add_1_r. apply Nat.eqb_eq. apply (H _ (or_intror (or_introl eq_refl)) He).
  - intros [Hg Hk] r [<-|[<-|[]]] H.
    + now apply Nat.eqb_eq,Hg.
    + apply Nat.eqb_eq. cbn [snd eval count_of]. rewrite Hk by assumption. lia.
Qed.
Lemma flag_balance give take t : respects (flag_rules give take) t -> balance give take t.
Proof.
  induction t using rev_ind.
  - intros _. left; split; [reflexivity|constructor].
  - rewrite respects_snoc,flag_requirements. intros [H [Hg Hk]]. specialize (IHt H).
    unfold balance in *. rewrite !increment,letters_snoc. unfold letter.
    destruct (matches give x), (matches take x); try (exfalso; specialize (Hg eq_refl);
      specialize (Hk eq_refl); lia).
    + right; split; [lia|]. destruct IHt as [[_ Hc]|[He _]]; [eauto|lia].
    + left; split; [lia|]. destruct IHt as [[He _]|[_ [w [Hc E]]]]; [lia|].
      rewrite E,<- app_assoc. unfold cycle in *. apply star_snoc; auto.
    + now rewrite app_nil_r.
Qed.
Lemma flags_of_prefix give take t : disjoint give take ->
  alternating (letters give take t) -> respects (flag_rules give take) t.
Proof.
  intros Hd. induction t using rev_ind; intros H.
  - intros [|a xs] e w E; discriminate.
  - rewrite letters_snoc in H. apply respects_snoc.
    assert (Ht : respects (flag_rules give take) t).
    { apply IHt. eapply prefix_language_prefix; [|exact H]. eexists; reflexivity. }
    split; [assumption|]. apply flag_requirements. apply flag_balance in Ht.
    unfold balance in Ht. unfold letter in H. split.
    + intro He. rewrite He in H. destruct Ht as [[E _]|[_ [w [Hc E]]]]; [exact E|].
      rewrite E,<- app_assoc in H. exfalso. now apply (star_no_double_set Hc).
    + intro He. rewrite He in H. destruct (matches give x) eqn:Eg; [exfalso; eauto|].
      destruct Ht as [[_ Hc]|[E _]]; [|exact E].
      exfalso. now apply (star_no_leading_wait Hc).
Qed.
Theorem flag_language give take t : disjoint give take ->
  (respects (flag_rules give take) t <->
   exists w, projection (flag_select give take) t w /\
             prefix_language (star (fun b => b = [FlagSet;FlagWait])) w).
Proof.
  intro Hd; split.
  - intro H. exists (letters give take t); split; [apply letters_project|].
    apply flag_balance in H as [[_ Hc]|[_ [w [Hc ->]]]]; apply cycle_prefix; assumption.
  - intros [w [Hp H]]. rewrite (flag_unique Hd Hp) in H. now apply flags_of_prefix.
Qed.
Theorem channel_exact A p give take t : disjoint give take ->
  (channel A p give take t <-> denotes A p t /\
    exists w, projection (flag_select give take) t w /\ alternating w).
Proof.
  intro Hd. unfold channel,denotes. rewrite law_partition,(law_partition A t).
  cbn [alphabet laws]. rewrite respects_app, (flag_language t Hd). unfold alternating,cycle. tauto.
Qed.
