From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Axiomatic Require Import TraceSemantics.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Flags.
Import ListNotations.
Set Implicit Arguments.

(* 结构化同步投影。程序已经分配位置，数据值由投影擦除。 *)
Record line := Line { source : nat; target : nat; flag : nat }.
Definition line_dec (a b : line) : {a=b}+{a<>b}.
Proof. decide equality; apply Nat.eq_dec. Defined.
Inductive role := Instant | Work (pipe : option nat) | Signal (c : line) | Wait (c : line).
Record node := Node { name : slot; job : role }.
Definition pipe_of x :=
  match job x with
  | Instant => None | Work p => p | Signal c => Some (source c) | Wait c => Some (target c)
  end.
Definition same_pipe x y :=
  match pipe_of x,pipe_of y with Some p,Some q => Nat.eqb p q | _,_ => false end.
Definition signature_of x :=
  issue (name x) 0 :: match job x with Instant => [] | _ => [done (name x) 0] end.
Definition sequence_of nodes :=
  fold_right (fun x rest => Invoke (site (name x)) (fun _ => rest)) Halt nodes.
Definition network xs : program := fun j =>
  sequence_of (filter (fun x => Nat.eqb (lane (name x)) j) xs).
Definition union (xs : list node) :=
  fold_right (fun x s => Either (Is (name x)) s) (Except Any) xs.
Lemma union_spec xs e :
  matches (union xs) e = true <-> In (owner e) (map name xs).
Proof.
  induction xs as [|x xs IH]; [cbn; intuition discriminate|].
  change (union (x::xs)) with (Either (Is (name x)) (union xs)).
  cbn [matches map In]. rewrite orb_true_iff,same_spec,IH. intuition congruence.
Qed.
Definition eligible_pipe xs x := filter (same_pipe x) xs.
Definition waiting_for xs w := opened (Either (Lane (lane (name w))) (union (eligible_pipe xs w))).
Definition sync_at xs x : list rule :=
  match job x with
  | Wait _ => [barrier (name x) (waiting_for xs x)]
  | Signal _ => map (fun y => capture_at (name x) (name y)) (eligible_pipe xs x)
  | _ => []
  end.
Definition is_set c x :=
  match job x with Signal k => if line_dec k c then true else false | _ => false end.
Definition is_wait c x :=
  match job x with Wait k => if line_dec k c then true else false | _ => false end.
Definition sets xs c := ended (union (filter (is_set c) xs)).
Definition waits xs c := ended (union (filter (is_wait c) xs)).
Definition wires xs :=
  nodup line_dec (flat_map (fun x => match job x with Signal c | Wait c => [c] | _ => [] end) xs).
Definition wiring xs c := flag_rules (sets xs c) (waits xs c).
Definition protocol xs :=
  Theory (flat_map signature_of xs) (flat_map (sync_at xs) xs ++ flat_map (wiring xs) (wires xs)).

(* 规范按全局先后关系和每个通道的投影词定义。 *)
Definition after_wait xs w t :=
  forall u e v, t = u ++ e :: v -> finish e = false ->
    (lane (owner e) = lane (name w) \/
     exists y, In y xs /\ same_pipe w y = true /\ owner e = name y) ->
    In (name w,false) (map point u) -> In (name w,true) (map point u).
Definition order_at xs x t :=
  match job x with
  | Wait _ => after_wait xs x t
  | Signal _ => forall y, In y xs -> same_pipe x y = true -> captures (name x) (name y) t
  | _ => True
  end.
Definition one_line xs c t :=
  exists w, projection (flag_select (sets xs c) (waits xs c)) t w /\
            prefix_language (star (fun b => b = [FlagSet;FlagWait])) w.
Definition network_language xs t :=
  legal (Theory (flat_map signature_of xs) []) t /\
  (forall j, accepts (network xs j) (local_events j t)) /\
  (forall x, In x xs -> order_at xs x t) /\ (forall c, In c (wires xs) -> one_line xs c t).

Lemma respects_nil t : respects [] t.
Proof. intros u e v E r Hr; contradiction. Qed.
Lemma respects_flat {X} (f : X -> list rule) xs t :
  respects (flat_map f xs) t <-> forall x, In x xs -> respects (f x) t.
Proof.
  split.
  - intros H x Hx u e v E r Hr. apply (H _ _ _ E),in_flat_map; eauto.
  - intros H u e v E r Hr. apply in_flat_map in Hr as [x [Hx Hr]]. exact (H x Hx u e v E r Hr).
Qed.
Lemma selector_wait xs w e : matches (waiting_for xs w) e = true <->
    finish e = false /\ (lane (owner e) = lane (name w) \/
      exists y, In y xs /\ same_pipe w y = true /\ owner e = name y).
Proof.
  unfold waiting_for,opened. cbn [matches]. rewrite andb_true_iff,orb_true_iff,
    Nat.eqb_eq,negb_true_iff,union_spec,in_map_iff.
  unfold eligible_pipe. setoid_rewrite filter_In. firstorder congruence.
Qed.
Lemma wait_exact xs w t : NoDup (map point t) ->
  (respects [barrier (name w) (waiting_for xs w)] t <-> after_wait xs w t).
Proof.
  intro Hnd. split.
  - intros H u e v E Hf Ho Hi. pose proof (proj2 (selector_wait xs w e) (conj Hf Ho)) as Hm.
    specialize (H u e v E _ (or_introl eq_refl) Hm).
    cbn [snd barrier holds count_of eval] in H. apply Nat.leb_le in H.
    apply count_positive. eapply Nat.le_trans; [apply count_positive; exact Hi|exact H].
  - intros H u e v E r [<-|[]] Hm. apply selector_wait in Hm as [Hf Ho].
    cbn [barrier snd holds count_of eval]. apply Nat.leb_le.
    destruct (Nat.leb_spec0 1 (meaning (Count (phase (name w) false)) u)) as [Hi|Hi]; [|lia].
    eapply Nat.le_trans; [apply count_le_one|].
    + rewrite E,map_app in Hnd. now apply NoDup_app_remove_r in Hnd.
    + apply count_positive. eapply H; eauto. now apply count_positive.
Qed.
Lemma order_exact xs x t : NoDup (map point t) ->
  (respects (sync_at xs x) t <-> order_at xs x t).
Proof.
  intro Hnd. unfold sync_at,order_at. destruct (job x).
  1,2: split; [auto|intros; apply respects_nil].
  - split.
    + intros H y Hy Hp. apply (proj1 (capture_exact _ _ _ Hnd)).
      intros u e v E r [<-|[]]. apply (H _ _ _ E). apply in_map_iff.
      exists y; split; [reflexivity|now apply filter_In].
    + intros H u e v E r Hr. apply in_map_iff in Hr as [y [<- Hy]].
      apply filter_In in Hy as [Hin Hp].
      apply (proj2 (capture_exact _ _ _ Hnd) (H y Hin Hp) u e v E); now left.
  - now apply wait_exact.
Qed.
Lemma distinct_nodes xs x y : NoDup (map name xs) ->
  In x xs -> In y xs -> name x = name y -> x = y.
Proof.
  induction xs as [|a xs IH]; [contradiction|]. cbn [map In]. intros H Hx Hy E.
  apply NoDup_cons_iff in H as [Ho H].
  destruct Hx as [<-|Hx],Hy as [<-|Hy]; auto.
  - exfalso; apply Ho. rewrite E. now apply in_map.
  - exfalso; apply Ho. rewrite <- E. now apply in_map.
Qed.
Lemma channel_disjoint xs c : NoDup (map name xs) -> disjoint (sets xs c) (waits xs c).
Proof.
  intros Hnd e H1 H2. unfold sets,waits,ended in *. cbn [matches] in H1,H2.
  rewrite andb_true_iff,union_spec,in_map_iff in H1,H2.
  destruct H1 as [[x [Ex Hx]] _]. destruct H2 as [[y [Ey Hy]] _].
  apply filter_In in Hx as [Hx Hs]. apply filter_In in Hy as [Hy Hw].
  assert (x = y) by (eapply distinct_nodes; eauto; congruence). subst y.
  unfold is_set in Hs; unfold is_wait in Hw. destruct (job x); discriminate.
Qed.
Theorem network_exact xs t : NoDup (map name xs) ->
  (denotes (protocol xs) (network xs) t <-> network_language xs t).
Proof.
  intro Hnames. unfold denotes,network_language. rewrite law_partition,follows_projection.
  cbn [protocol alphabet laws]. rewrite respects_app, !respects_flat.
  split.
  - intros [[Hl [Horder Hflag]] Hlocal]. split; [assumption|split; [assumption|split]].
    + intros x Hx. apply order_exact; [apply Hl|auto].
    + intros c Hc. apply (proj1 (flag_language t (channel_disjoint xs c Hnames))). apply Hflag; auto.
  - intros [Hl [Hlocal [Horder Hflag]]]. split; [split; [assumption|split]|assumption].
    + intros x Hx. apply order_exact; [apply Hl|auto].
    + intros c Hc. apply (proj2 (flag_language t (channel_disjoint xs c Hnames))). apply Hflag; auto.
Qed.
Theorem network_handler xs t : NoDup (map name xs) ->
  (streaming (protocol xs) (network xs) script (S (length t)) t = (Stopped,t)
   <-> network_language xs t).
Proof. intro H. now rewrite streaming_language,network_exact. Qed.
