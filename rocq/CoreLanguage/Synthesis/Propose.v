From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export ReachableGraph TagBoundary.
Import ListNotations.
Set Implicit Arguments.

Module Propose.
Import Feedback Messages LocalGraph.
Definition action := (event*Messages.response)%type.
Definition decision := (bank*list action)%type.
Record guide := Guide {
  delay_at:list slot;
  signals:list port;
  graphs:list (nat*graph);
  decisions:list decision
}.
Record budget := Budget {
  memory:nat;
  ports:nat;
  messages:slot->nat;
  locals:nat->nat;
  tags:nat
}.
Definition fragment p j :=
  match find (fun a=>fst a =? j) (graphs p) with Some (_,rs)=>rs | None=>[] end.
Definition heads p : program := fun j=>root (fragment p j).
Definition instructions p :=
  map (fun r=>(Some (fst r),map (fun a=>(fst a,Some [fst (snd a);snd (snd a)])) (snd r)))
      (decisions p).
Definition controller (rs:list row) (m:nat) (vs:bank) e : option Messages.response :=
  match dispatch rs (m::vs) e with Some [u;v]=>Some (u,v) | _=>None end.
Definition wait A p o := has_end A o && AxiomAPI.member (delay_at p) o.
Definition codes_at k (as0:list action) o :=
  nodup Nat.eq_dec (map (fun a=>snd (snd a))
     (filter (fun a=>AxiomAPI.matches_phase k o (fst a)) as0)).
Definition descriptions A p :=
  let acts:=flat_map snd (decisions p) in
  map (fun o=>(o,Desc (choose (codes_at (wait A p) acts o))
        (if wait A p o then Await else if has_end A o then Split else Atomic))) (sites A).
Definition assemble A p :=
  let d:=lookup (descriptions A p) in
  let c:=controller (Compact.table (instructions p)) in
  Device (alphabet A) d (heads p) (signals p) 0 c.

Lemma times A p : AxiomAPI.permitted A (waiting (api (assemble A p))).
Proof.
  intros o E. change (waiting (lookup (descriptions A p)) o = true) in E.
  unfold waiting in E. destruct (in_dec slot_dec o (sites A)) as [Ho|Ho].
  - unfold descriptions in E;rewrite lookup_map in E by assumption.
    cbn [boundary] in E. apply filter_In. split;[assumption|].
    unfold wait in E. destruct (has_end A o);[reflexivity|discriminate].
  - rewrite AxiomAPI.default_lookup in E;[discriminate|].
    unfold descriptions. rewrite map_map. cbn [fst]. now rewrite map_id.
Qed.
Definition within A b p g :=
  forallb (MessageCheck.private_check g (memory b)) (Raw.histories A) &&
  (length (nodup port_dec (wires g)) <=? ports b) &&
  forallb (fun o=>length (formats g o) <=? messages b o) (sites A) &&
  forallb (fun j=>ReachableGraph.cost A g j (fragment p j) <=? locals b j) (lanes A) &&
  (TagBoundary.capacity A <=? tags b).
Definition compile A b p :=
  match MessageCheck.verify A (assemble A p) with
  | None => None
  | Some g => if within A b p g then Some g else None
  end.
Definition meets A b g :=
  valid A g /\ private_bound A g (memory b) /\
  length (nodup port_dec (wires g)) <= ports b /\
  (forall o, In o (sites A) -> message_bound g o (messages b o)) /\
  (forall j, In j (lanes A) -> local_bound A g j (locals b j)) /\
  TagBoundary.dynamic A (tags b).
Theorem sound A b p g : compile A b p = Some g -> meets A b g.
Proof.
  unfold compile. destruct (MessageCheck.verify _ _) as [d|] eqn:E;[|discriminate].
  destruct (within _ _ _ _) eqn:W;[|discriminate].
  intro F;injection F as ->.
  pose proof (MessageCheck.sound _ _ E) as H.
  assert (G:g=MessageCheck.restrict A (assemble A p)).
  { unfold MessageCheck.verify in E. destruct (MessageCheck.check _ _);congruence. }
  unfold within in W. rewrite !andb_true_iff in W. destruct W as [[[[M O] R] L] T].
  split;[split;[assumption|rewrite G;apply times]|].
  split;[apply numbered;now apply (proj1 (MessageCheck.bounded _ H))|].
  split;[now apply Nat.leb_le|]. split.
  - intros o Ho. apply forallb_forall with (x:=o) in R;[now apply Nat.leb_le|assumption].
  - split;[|apply TagBoundary.dynamic_exact;now apply Nat.leb_le].
    intros j Hj. apply forallb_forall with (x:=j) in L;[|assumption]. apply Nat.leb_le in L.
    destruct (@ReachableGraph.size A g j (fragment p j) H ltac:(now rewrite G)) as [xs [X B]].
    exists xs;split;[lia|assumption].
Qed.
Theorem replay A b p g : compile A b p=Some g -> forall t,
  launch g (adapt recorded) (S (length t)) (TagBoundary.record A [] t)=(Stopped,t) <-> legal A t.
Proof.
  intros H t. pose proof (proj1 (proj1 (sound _ _ _ H))) as [_ C]. rewrite C. split.
  - intro E. pose proof (Raw.reference_sound (adapt recorded) (S (length t))
      (TagBoundary.record A [] t) (empty_legal A)) as Ht. now rewrite E in Ht.
  - exact (@TagBoundary.recorded_from A [] t).
Qed.
End Propose.
