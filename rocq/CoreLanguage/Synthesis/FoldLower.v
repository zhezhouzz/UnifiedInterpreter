From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export FoldHeads.
Import ListNotations.
Set Implicit Arguments.

Module FoldLower.
Import Echo FoldLaw Feedback AxiomAPI AxiomRun AxiomSynthesis Justification AxiomMemory
       ResourceSearch FoldHeads.

Definition stages n := Start :: End :: map Waiting (seq 0 n) ++ map Using (seq 0 n).
Lemma count n : length (stages n) = 2*n+2.
Proof. unfold stages; cbn [length]. rewrite length_app,!length_map,length_seq; lia. Qed.
Lemma stage_ok n s : In s (stages n) <-> bounded_stage n s.
Proof.
  unfold stages. cbn [In]. rewrite in_app_iff,!in_map_iff. setoid_rewrite in_seq.
  destruct s; cbn [bounded_stage]; split; auto.
  - intros [E|[E|[[x [E [_ H]]]|[x [E _]]]]]; try discriminate; now injection E as ->.
  - intro H. right;right;left. exists v; auto with arith.
  - intros [E|[E|[[x [E _]]|[x [E [_ H]]]]]]; try discriminate; now injection E as ->.
  - intro H. right;right;right. exists v; auto with arith.
Qed.
Lemma unique n : NoDup (stages n).
Proof.
  unfold stages. constructor.
  - intros [E|H]; [discriminate|]. apply in_app_or in H as [H|H];
      apply in_map_iff in H as [x [E _]]; discriminate.
  - constructor.
    + intro H. apply in_app_or in H as [H|H]; apply in_map_iff in H as [x [E _]]; discriminate.
    + generalize (seq_NoDup n 0). generalize (seq 0 n) at 1 2.
      intros xs H. induction H as [|x xs Hnot Hnd IH]; [apply distinguish_map;
        [apply seq_NoDup|intros a b _ _ E; now injection E]|].
      cbn [map app]. constructor; [|assumption].
      intro Hin; apply in_app_or in Hin as [Hin|Hin]; apply in_map_iff in Hin as [a [E Ha]];
        [injection E as ->; contradiction|discriminate].
Qed.

Lemma stage_distinct n g b s r : 0<n -> faithful (law n) g -> exact_wait g (later b) ->
  bounded_stage n s -> bounded_stage n r ->
  memory g (canonical n s) = memory g (canonical n r) ->
  observe_stage b (ports g) s = observe_stage b (ports g) r -> s=r.
Proof.
  intros Hn Hf Hb Hs Hr E V.
  destruct (canonical_exact s Hn Hs) as [Hl Ep].
  destruct (canonical_exact r Hn Hr) as [Hm Eq].
  rewrite <- Ep,<- Eq in V |- *.
  apply (menus_separate Hn Hl Hm).
  eapply (AxiomColors.required (proj1 (proj1 Hf)) Hl Hm).
  - unfold AxiomColors.code. now rewrite E.
  - now rewrite (view_exact Hn Hf Hb Hl),(view_exact Hn Hf Hb Hm).
Qed.

Lemma common_view n g b xs : 0<n -> faithful (law n) g -> exact_wait g (later b) ->
  NoDup xs -> (forall s, In s xs -> bounded_stage n s) ->
  (forall s r, In s xs -> In r xs -> observe_stage b (ports g) s = observe_stage b (ports g) r) ->
  length xs <= size (law n) g.
Proof.
  intros Hn Hf Hb Hnd Hs Hv. unfold size.
  eapply (distinguish_length (f:=fun s => memory g (canonical n s))); [exact Hnd| |].
  - intros s r Ht Hu E. exact (stage_distinct s r Hn Hf Hb (Hs s Ht) (Hs r Hu) E (Hv s r Ht Hu)).
  - intros s Ht. apply members. exists (canonical n s).
    split; [exact (proj1 (canonical_exact s Hn (Hs s Ht)))|reflexivity].
Qed.
Theorem no_ports n g b : 0<n -> faithful (law n) g -> exact_wait g (later b) ->
  footprint g = 0 -> 2*n+2 <= size (law n) g.
Proof.
  intros Hn Hf Hb Hp. rewrite <- count.
  apply (common_view Hn Hf Hb (unique n)); [intros s; apply stage_ok|].
  intros s r _ _. unfold footprint in Hp.
  destruct (ports g) as [|p ps]; [reflexivity|].
  assert (H : In p (nodup port_dec (p::ps))) by (apply nodup_In;now left).
  apply length_zero_iff_nil in Hp. rewrite Hp in H; contradiction.
Qed.
Theorem parked n g : 0<n -> faithful (law n) g -> exact_wait g (later true) ->
  n+1 <= size (law n) g.
Proof.
  intros Hn Hf Hb.
  replace (n+1) with (length (End::map Waiting (seq 0 n)))
    by (cbn [length]; rewrite length_map,length_seq; lia).
  apply (common_view Hn Hf Hb).
  - constructor.
    + intro H. apply in_map_iff in H as [x [E _]]; discriminate.
    + apply distinguish_map; [apply seq_NoDup|intros x y _ _ E; now injection E].
  - intros s [<-|Hin]; [exact I|]. apply in_map_iff in Hin as [v [<- Hv]].
    apply in_seq in Hv. cbn [bounded_stage]; lia.
  - intros s r Hs Hr. assert (E : forall t, In t (End::map Waiting (seq 0 n)) -> visible true t = None).
    { intros t [<-|Ht]; [reflexivity|]. apply in_map_iff in Ht as [x [<- _]]; reflexivity. }
    unfold observe_stage. now rewrite (E s Hs),(E r Hr).
Qed.
Theorem two n g : 0<n -> faithful (law n) g -> exact_wait g (later false) ->
  2 <= size (law n) g.
Proof.
  intros Hn Hf Hb. change (length [Waiting 0;Using 0] <= size (law n) g).
  apply (common_view Hn Hf Hb).
  - repeat constructor; cbn; intuition congruence.
  - intros s [<-|[<-|[]]]; exact Hn.
  - intros s r [<-|[<-|[]]] [<-|[<-|[]]]; reflexivity.
Qed.

(* 分裂时，一个 At 或 Busy 端口最多单独标记两个阶段。 *)
Definition tag s :=
  match s with
  | Start => At root
  | Waiting v | Using v => At (child v)
  | End => Busy 0
  end.
Definition half s := match s with Waiting _ => true | _ => false end.
Lemma inject_tag s r : tag s = tag r -> half s = half r -> s=r.
Proof.
  destruct s,r; intros E H; try discriminate; try reflexivity; now injection E as ->.
Qed.
Lemma background s p : tag s <> p -> signal (visible false s) p =
  match p with Busy 0 => true | _ => false end.
Proof.
  destruct s, p as [[|j]|[[|j] [|i]]]; intro H; try reflexivity; try (exfalso;now apply H).
  all: change (Nat.eqb v i = false); apply Nat.eqb_neq; intros ->; now apply H.
Qed.
Definition probes (g : artifact) := nodup port_dec (ports g).
Definition marked g s := if in_dec port_dec (tag s) (probes g) then true else false.
Lemma marked_iff g s : marked g s = true <-> In (tag s) (ports g).
Proof.
  unfold marked,probes. rewrite <- (nodup_In port_dec _ (tag s)) at 1.
  destruct (in_dec _ _ _); intuition discriminate.
Qed.
Lemma marked_bound g n :
  length (filter (marked g) (stages n)) <= 2 * footprint g.
Proof.
  unfold footprint. fold (probes g).
  replace (2 * length (probes g)) with (length (list_prod (probes g) [true;false]))
    by (rewrite length_prod; cbn [length]; lia).
  eapply (distinguish_length (f:=fun s => (tag s,half s))).
  - apply NoDup_filter,unique.
  - intros s r _ _ E. injection E as H1 H2. now apply inject_tag.
  - intros s H. apply filter_In in H as [_ H]. apply in_prod.
    + apply nodup_In. now apply marked_iff.
    + destruct (half s); cbn; auto.
Qed.
Theorem exposed n g : 0<n -> faithful (law n) g -> exact_wait g (later false) ->
  2*n+2 <= size (law n) g + 2*footprint g.
Proof.
  intros Hn Hf Hb. rewrite <- count, <- (filter_length (marked g)),Nat.add_comm.
  apply Nat.add_le_mono; [ |apply marked_bound].
  apply (common_view Hn Hf Hb).
  - apply NoDup_filter,unique.
  - intros s Hs. apply filter_In in Hs as [Hs _]. now apply stage_ok.
  - intros s r Hs Hr. apply filter_In in Hs as [_ Hs], Hr as [_ Hr].
    apply negb_true_iff in Hs,Hr.
    unfold observe_stage. apply map_ext_in. intros p Hp.
    assert (H : forall t, marked g t = false -> tag t <> p).
    { intros t E Ht. rewrite <- Ht in Hp. apply marked_iff in Hp. congruence. }
    now rewrite (background _ (H s Hs)),(background _ (H r Hr)).
Qed.
End FoldLower.
