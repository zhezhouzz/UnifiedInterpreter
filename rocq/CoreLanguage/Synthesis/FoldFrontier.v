From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export FoldCost.
Import ListNotations.
Set Implicit Arguments.

Module FoldFrontier.
Import Echo FoldLaw Feedback AxiomAPI AxiomRun AxiomSynthesis Justification AxiomMemory
       ResourceSearch FoldHeads FoldLower FoldUpper FoldCost.

Theorem sharp n b p g : 0<n -> faithful (law n) g ->
  exact_wait g (later b) -> footprint g <= p ->
  need n b p <= size (law n) g /\ total n b <= traffic (law n) g.
Proof.
  intros Hn Hf Hw Hp. split; [|exact (FoldCost.necessary Hn (proj1 Hf) Hw)].
  destruct b.
  - destruct p.
    + specialize (no_ports Hn Hf Hw ltac:(lia)) as H.
      unfold need; cbn [Nat.eqb negb andb]; lia.
    + exact (parked Hn Hf Hw).
  - pose proof (exposed Hn Hf Hw). pose proof (two Hn Hf Hw).
    unfold need; cbn [andb]; lia.
Qed.
Theorem tight n b p : 0<n ->
  let g := machine n b p in
  size (law n) g = need n b p /\ traffic (law n) g = total n b /\
  footprint g <= p /\ exact_wait g (later b) /\
  (forall (X : Type) (pi : policy X) fuel s,
    launch g pi fuel s = Raw.reference (law n) pi fuel s []).
Proof.
  intro Hn. destruct (achieves b p Hn) as [[Hf _] [Hw [Hm Hp]]].
  pose proof (sharp Hn Hf Hw Hp) as [Hl _].
  split; [lia|]. split; [now apply FoldCost.exact|].
  split; [assumption|]. split; [assumption|exact (proj2 (proj1 (proj1 Hf)))].
Qed.
Definition viable n b B :=
  need n b (port_cap B) <= memory_cap B /\ total n b <= reply_cap B.
Theorem capacity n b B : 0<n ->
  (exists g, fits (law n) B g /\ exact_wait g (later b)) <-> viable n b B.
Proof.
  intro Hn. split.
  - intros (g & [[Hf _] [Hm [Hp Hr]]] & Hw).
    destruct (sharp Hn Hf Hw Hp) as [H1 H2]. unfold viable; lia.
  - intros [Hm Hr]. exists (machine n b (port_cap B)).
    destruct (achieves b (port_cap B) Hn) as [Ha [Hw [Hs Hp]]].
    split; [|exact Hw]. split; [exact Ha|]. rewrite FoldCost.exact by assumption. lia.
Qed.

(* 针对整个公理族的闭式判定。所有状态编码和全部合法请求分支均在比较范围中。 *)
Theorem frontier n m p r : 0<n ->
  (exists g, ResourceSearch.compile (law n) (Budget m p r) = Some g) <->
  (2*(n-p)+2 <= m /\ 3*n <= r) \/
  ((if p =? 0 then 2*n+2 else n+1) <= m /\ 2*n <= r).
Proof.
  intro Hn. rewrite ResourceSearch.exact.
  assert (H : (exists h, fits (law n) (Budget m p r) h) <->
      viable n false (Budget m p r) \/ viable n true (Budget m p r)).
  { rewrite <- (capacity false _ Hn),<- (capacity true _ Hn).
    split; [|intros [[g [H _]]|[g [H _]]]; eauto].
    intros [g H]. pose proof (any_time (proj1 (proj1 (proj1 H)))) as Hw.
    destruct (waiting _ _); [right|left]; exists g;auto. }
  rewrite H. unfold viable,need,total,replies_needed.
  cbn [andb port_cap memory_cap reply_cap]. destruct (p =? 0); cbn [negb]; lia.
Qed.
Theorem switch n : 1<n ->
  let yes m r := exists g, ResourceSearch.compile (law n) (Budget m n r) = Some g in
  yes 2 (3*n) /\ yes (n+1) (2*n) /\ ~yes n (3*n-1) /\
  (forall g, fits (law n) (Budget 2 n (3*n)) g ->
    waiting (signature_of g) root = false /\ n <= footprint g) /\
  (forall g, fits (law n) (Budget (n+1) n (2*n)) g ->
    waiting (signature_of g) root = true).
Proof.
  intro H. assert (Hn : 0<n) by lia. cbv zeta.
  rewrite !frontier by assumption. rewrite (proj2 (Nat.eqb_neq n 0) ltac:(lia)).
  split; [lia|]. split; [lia|]. split; [lia|]. split.
  - intros g [[Hf _] [Hm [Hp Hr]]].
    pose proof (any_time (proj1 Hf)) as Hw.
    cbn [memory_cap port_cap reply_cap] in *. destruct (waiting _ _) eqn:E.
    + pose proof (parked Hn Hf Hw); lia.
    + pose proof (exposed Hn Hf Hw); split; [reflexivity|lia].
  - intros g [[Hf _] [Hm [Hp Hr]]].
    pose proof (any_time (proj1 Hf)) as Hw.
    cbn [memory_cap port_cap reply_cap] in *. destruct (waiting _ _) eqn:E; [reflexivity|].
    pose proof (FoldCost.necessary Hn (proj1 Hf) Hw) as Ht.
    unfold total,replies_needed in Ht; lia.
Qed.
End FoldFrontier.
