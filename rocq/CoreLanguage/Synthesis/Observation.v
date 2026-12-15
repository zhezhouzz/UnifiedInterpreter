From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.Base Require Import Free.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Synthesis.
Import ListNotations.
Set Implicit Arguments.

(* 逻辑续体仅用于规范。在线处理器不能通过调用等待中的函数来探测其请求头。 *)
Definition logical {d} (f : fiber d) : branch d :=
  match f with Ready b => b | Parked _ k => k tt end.
Definition cursor {d} (f : fiber d) := head_of (Ready (logical f)).
Lemma decoded f v r : encode f v = Some r -> decode f r = v.
Proof.
  intros H. destruct (codec _ _ (encoded _ _ H)) as [s [Hs E]].
  rewrite H in Hs. now injection Hs as ->.
Qed.
Lemma advance_cursor d (f g : fiber d) c e j :
  logical f = translate d j c -> deliver f e = Some g ->
  logical g = translate d j (if finish e then c else resume c (payload e)).
Proof.
  intros H. unfold deliver. destruct (finish e).
  - destruct f as [b|o k].
    + intros E; injection E as <-. assumption.
    + destruct (same _ _); intro E; injection E as <-; exact H.
  - destruct f as [b|o k]; [|discriminate].
    cbn [logical] in H. subst b. destruct c as [|i next]; [discriminate|].
    cbn [translate resume react]. destruct (same _ _); [|discriminate].
    destruct (encode _ _) eqn:He; [|discriminate].
    rewrite (decoded _ _ He). destruct (boundary _); intro E; injection E as <-; reflexivity.
Qed.
Lemma local_cursor p l t fs :
  local l p t = Some fs -> forall j,
  logical (fs j) = translate (types l) j (after p (map (route l) t) j).
Proof.
  revert fs; induction t using rev_ind; intros fs Hf j.
  - injection Hf as <-. reflexivity.
  - rewrite local_snoc in Hf. destruct (local l p t) as [gs|] eqn:Hg; [|discriminate].
    cbn [advance] in Hf. unfold send in Hf. apply delivered in Hf as [Hd Ho].
    rewrite map_app. cbn [map]. rewrite after_snoc. unfold starts_on.
    destruct (Nat.eqb_spec (lane (owner (route l x))) j) as [<-|Hne].
    + rewrite andb_true_r. pose proof (advance_cursor _ _ _ _ (IHt _ eq_refl _) Hd) as E.
      destruct (finish (route l x)); exact E.
    + rewrite andb_false_r, Ho by assumption. now apply IHt.
Qed.

Definition observer := option nat -> nat.
Definition opaque : observer := fun _ => 0.
Definition finished : observer := fun h => match h with None => 1 | _ => 0 end.
Definition precise_cursor : observer := fun h => match h with None => 0 | Some i => S i end.
Definition matches_control A p (see : observer) a :=
  forall t, denotes A p t -> forall j, In j (lanes A) ->
    see (position (after p t j)) =
    see (position (after p (map (route (base a)) t) j)).
Definition faithful A p (see : observer) l f :=
  realizes A p l f /\ forall t m fs, drives l p f t m fs -> forall j, In j (lanes A) ->
    see (position (after p t j)) = see (cursor (fs j)).
Theorem faithful_iff A p see a xs f :
  faithful A p see (assemble a xs) f <->
  realizes A p (assemble a xs) f /\ matches_control A p see a.
Proof.
  split.
  - intros [Hr H]. split; [assumption|]. intros t Ht j Hj.
    destruct (covers_traces Hr Ht) as (m & fs & Hfs).
    specialize (H _ _ _ Hfs j Hj). unfold cursor in H.
    rewrite (local_cursor _ _ _ (drive_local Hfs)),translate_head in H. exact H.
  - intros [Hr H]; split; [assumption|]. intros t m fs Hfs j Hj. unfold cursor.
    rewrite (local_cursor _ _ _ (drive_local Hfs)),translate_head.
    exact (H t (proj1 (preserves Hr Hfs)) j Hj).
Qed.
Lemma recoded_projection l t j :
  local_events j (map (route l) t) = map (route l) (local_events j t).
Proof.
  induction t as [|e t IH]; [reflexivity|]. unfold local_events in *; cbn [map filter].
  assert (H : starts_on j (route l e) = starts_on j e) by (destruct e as [o [] v]; reflexivity).
  rewrite H,IH. now destruct (starts_on j e).
Qed.
Lemma same_after A p qs t u :
  denotes A p t -> denotes A p u -> equivalent A qs t u ->
  forall j l, after p t j = after p u j /\
              after p (map (route l) t) j = after p (map (route l) u) j.
Proof.
  intros Ht Hu E j l. unfold after. rewrite !recoded_projection.
  now rewrite (local_history j t), (local_history j u), (same_history Ht Hu E).
Qed.
Definition conforms A p (see : observer) a :=
  forallb (fun t => forallb (fun j =>
     Nat.eqb (see (position (after p t j)))
             (see (position (after p (map (route (base a)) t) j)))) (lanes A))
    (reachable A p []).
Theorem conforms_exact A p see a : conforms A p see a = true <-> matches_control A p see a.
Proof.
  unfold conforms. rewrite forallb_forall. split.
  - intros H t Ht j Hj. destruct (reachable_covers [] Ht) as (u & Hu & E).
    specialize (H u Hu). apply reachable_sound in Hu.
    destruct (same_after Ht Hu E j (base a)) as [He Hg]. rewrite He,Hg.
    apply Nat.eqb_eq. exact (proj1 (forallb_forall _ _) H j Hj).
  - intros H t Ht. apply reachable_sound in Ht. apply forallb_forall.
    intros j Hj. apply Nat.eqb_eq. now apply H.
Qed.
Lemma direct_conforms A p see : matches_control A p see (direct A p).
Proof.
  intros t _ j _. assert (E : map (route (base (direct A p))) t = t).
  { induction t as [|[o [] v] t IH]; [reflexivity| |]; cbn [map]; rewrite IH; reflexivity. }
  now rewrite E.
Qed.

Definition restricted A p see :=
  flat_map (fun a => map (pair a) (frontier A p a (basis A)))
     (filter (conforms A p see) (plans A p)).
Definition optimal_for c A p see := minimum c (initial_choice A p) (restricted A p see).
Definition compile_for c A p see :=
  let l := build (optimal_for c A p see) in
  Artifact (alphabet A) l (storage l []) (synthesize A p l).
Theorem optimal_for_valid c A p see :
  let z := optimal_for c A p see in
  candidate A p z /\ feasible A p (build z) /\ matches_control A p see (fst z).
Proof.
  unfold optimal_for. generalize (proj1 (minimum_result c (initial_choice A p) (restricted A p see))).
  generalize (minimum c (initial_choice A p) (restricted A p see)) as z. intros z [<-|Hin].
  - split; [|split; [apply full_feasible|apply direct_conforms]].
    split; [now left|split; [apply NoDup_nodup|intros f Hf; now apply nodup_In in Hf]].
  - apply in_flat_map in Hin as [a [Ha H]]. apply in_map_iff in H as [xs [<- Hxs]].
    apply filter_In in Ha as [Ha Hc]. apply conforms_exact in Hc.
    apply frontier_sound in Hxs as [Hw Hf]. split; [split; assumption|auto].
Qed.
Theorem minimum_faithful c A p see z f :
  candidate A p z -> faithful A p see (build z) f ->
  cost c (optimal_for c A p see) <= cost c z.
Proof.
  destruct z as [a ys]. cbn [build]. intros [Ha Hw] H.
  apply faithful_iff in H as [Hr Hc]. apply realizes_feasible in Hr.
  destruct (frontier_covers Hw Hr) as (xs & Hin & Hsub).
  assert (Hspace : In (a,xs) (restricted A p see)).
  { apply in_flat_map; exists a. split; [apply filter_In; now rewrite conforms_exact|now apply in_map]. }
  apply frontier_sound in Hin as [[Hnd _] _].
  eapply Nat.le_trans; [apply (proj2 (minimum_result _ _ _)); right; exact Hspace|].
  unfold cost; cbn [fst snd]. apply Nat.add_le_mono_l. now apply charges_incl.
Qed.
Theorem observable_synthesis c A p see :
  let g := compile_for c A p see in
  faithful A p see (config g) (decide g) /\
  (forall z f, candidate A p z -> faithful A p see (build z) f ->
    cost c (optimal_for c A p see) <= cost c z) /\
  (forall (S : Type) (pi : policy S) n s, launch g p pi n s = reference A p pi n s []).
Proof.
  destruct (optimal_for_valid c A p see) as [_ [[Htot Hc] Ho]].
  split.
  - apply faithful_iff; split; [|exact Ho]. apply implementation_sufficient;
      [exact Htot|now apply consistent_implements].
  - split; [apply minimum_faithful|intros; eapply interpret_exact;
      [exact Htot|now apply consistent_implements|apply denotes_nil|reflexivity]].
Qed.
Theorem observation_monotone c A p weak strong :
  (forall x y, strong x = strong y -> weak x = weak y) ->
  cost c (optimal_for c A p weak) <= cost c (optimal_for c A p strong).
Proof.
  intro H. apply (@minimum_faithful c A p weak (optimal_for c A p strong)
                   (decide (compile_for c A p strong))).
  - apply optimal_for_valid.
  - destruct (proj1 (observable_synthesis c A p strong)) as [Hr Hs]. split; [exact Hr|].
    intros t m fs Hd j Hj. apply H. exact (Hs t m fs Hd j Hj).
Qed.
