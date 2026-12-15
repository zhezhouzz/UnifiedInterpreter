From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export ExtraHeads.
Import ListNotations.
Set Implicit Arguments.

Module Unrestricted.
Import Feedback AxiomAPI AxiomRun AxiomSynthesis Justification AxiomMemory AxiomColors
   Joint ResourceSearch ExtraHeads.

(* 只要求对所有策略行为一致。未执行请求不必具备相同局部历史下的合法事件。 *)
Definition fits A b g :=
  valid A g /\ incl (ports g) (pool A) /\ size A g <= memory_cap b /\
  footprint g <= port_cap b /\ traffic A g <= reply_cap b.
Definition try_dictionary A ps k ds xs :=
  let g := base A ds ps xs in
  option_map (fun ys => AxiomColors.build A g (Constraints.read ys)) (explore A (view g) k).
Definition choose A b ps ds :=
  if (length (nodup port_dec ps) <=? port_cap b) &&
     (traffic A (base A ds ps []) <=? reply_cap b) then
    first_some (try_dictionary A ps (memory_cap b) ds) (extras A (member ds) ps)
  else None.
Definition compile A b :=
  let masks := options A in
  first_some (fun ps => first_some (choose A b ps) masks) (ResourceSearch.subsets (pool A)).
Theorem successful A ps k ds xs g : In ds (options A) ->
  try_dictionary A ps k ds xs = Some g ->
  valid A g /\ ports g = ps /\ description g = descriptors A (member ds) /\ size A g <= k.
Proof.
  intros Hin H. unfold try_dictionary in H; cbv zeta in H.
  apply Diagnostics.some in H as [ys [Ex <-]].
  destruct (explore_sound _ _ _ Ex) as [Hb Hr].
  pose proof (@table_correct A (base A ds ps xs) _ (@base_support A ds ps xs Hin) Hr) as Hs.
  split.
  - split; [eapply AxiomMemory.sufficient; [reflexivity|exact Hs]|exact (proj2 (valid_install A ds Hin))].
  - split; [reflexivity|]. split; [reflexivity|]. eapply size_bound; eassumption.
Qed.
Theorem sound A b g : compile A b = Some g -> fits A b g.
Proof.
  intro H. unfold compile in H; cbv zeta in H.
  apply first_some_yes in H as [ps [Hps H]]. apply first_some_yes in H as [ds [Hd H]].
  unfold choose in H. destruct (_ && _) eqn:Eb; [|discriminate].
  apply andb_true_iff in Eb as [Hp Hv]. apply Nat.leb_le in Hp,Hv.
  apply first_some_yes in H as [xs [Hx H]].
  destruct (successful _ _ _ _ _ Hd H) as [Hg [Ep [Ed Hm]]].
  unfold fits,footprint,traffic,tokens_at,signature_of. rewrite Ep,Ed.
  split;[assumption|]. split;[exact (subset_ok _ _ Hps)|].
  split;[assumption|]. split;[assumption|exact Hv].
Qed.
Lemma represents A ps k ds h : valid A h -> In ds (options A) -> exact_wait h (member ds) ->
  incl (ports h) ps -> size A h <= k ->
  exists xs g, In xs (extras A (member ds) ps) /\ try_dictionary A ps k ds xs = Some g.
Proof.
  intros Hh Hin Hw Hp Hk. destruct (match_view Hh Hin Hw Hp) as [xs [Hx Hobs]].
  assert (Hr : respects A (view (base A ds ps xs)) (code A h)).
  { intros t u Ht Hu E V. apply (required (proj1 Hh) Ht Hu E). eauto. }
  assert (Hb : bounded A k (code A h)).
  { intros t Ht. pose proof (code_bound h Ht);lia. }
  destruct (explore_complete Hb Hr) as [ys E]. exists xs.
  unfold try_dictionary; cbv zeta. rewrite E. eexists. split; [assumption|reflexivity].
Qed.
Theorem complete A b h : fits A b h -> exists g, compile A b = Some g.
Proof.
  intros [Hh [Hp [Hm [Hpc Ht]]]]. destruct (options_complete Hh) as [ds [Hd Hw]].
  set (ps := project (pool A) (ports h)).
  destruct (@represents A ps _ ds h Hh Hd Hw (project_covers Hp) Hm) as [xs [g [Hx H]]].
  assert (Hok : ((length (nodup port_dec ps) <=? port_cap b) &&
    (traffic A (base A ds ps []) <=? reply_cap b)) = true).
  { apply andb_true_iff. rewrite !Nat.leb_le.
    split; [eapply Nat.le_trans; [apply project_cost|exact Hpc]|].
    eapply Nat.le_trans; [eapply reply_bound; [exact Hd|reflexivity|exact Hh|exact Hw]|exact Ht]. }
  unfold compile; cbv zeta. destruct (first_some _ _) eqn:E; [eauto|].
  pose proof (first_some_no _ _ E ps (project_in _ _)) as Hno.
  apply (first_some_no _ _ Hno) in Hd. unfold choose in Hd. rewrite Hok in Hd.
  apply (first_some_no _ _ Hd) in Hx. congruence.
Qed.
Theorem exact A b : (exists g, compile A b = Some g) <-> exists g, fits A b g.
Proof.
  split; [intros [g H];exists g;now apply sound|].
  intros [g H];now apply (complete H).
Qed.
Theorem preservation A b g : compile A b = Some g ->
  (forall (X : Type) (pi : policy X) n s, launch g pi n s = Raw.reference A pi n s []) /\
  (forall t, launch g script (S (length t)) t = (Stopped,t) <-> legal A t).
Proof.
  intro H. pose proof (proj1 (proj1 (sound _ _ H))) as Hc.
  split; [apply Hc|now apply replay].
Qed.
End Unrestricted.
