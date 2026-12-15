From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export AxiomAPI.
Import ListNotations.
Set Implicit Arguments.

Module AxiomRun.
Import Feedback AxiomAPI.
Record artifact := Artifact {
  events : list event;
  description : table;
  branches : program;
  ports : list port;
  initial : bank;
  inspect : bank -> event -> option bank
}.
Definition signature_of g := lookup (description g).
Definition header {d} (f : thread d) :=
  match fst f with None => head_of (Ready (snd f)) | Some _ => None end.
Definition measure {d} (fs : pool d) x :=
  match x with
  | Busy j => bit (available (header (fs j)))
  | At o => bit (active (header (fs (lane o))) (site o))
  end.
Definition observe {d} ps (fs : pool d) := map (measure fs) ps.
Definition test g m (fs : pool (signature_of g)) := inspect g (m ++ observe (ports g) fs).
Arguments test g m fs : clear implicits.
Fixpoint run {S} (g : artifact) (pi : policy S) n s m (fs : pool (signature_of g)) : output :=
  match n with
  | 0 => (Expired,[])
  | Datatypes.S i =>
    let probe := test g m fs in
    match pi s (filter (fun e => available (probe e)) (events g)) with
    | Stop => (Stopped,[])
    | Block => (Blocked,[])
    | Pick e u =>
        match probe e with
        | None => (Rejected e,[])
        | Some m' => match commit fs e with
                     | None => (Fault e,[])
                     | Some gs => emit e (run g pi i u m' gs)
                     end
        end
    end
  end.
Arguments run {S} g pi n s m fs.
Definition launch {S} (g : artifact) (pi : policy S) n s :=
  run g pi n s (initial g) (boot (signature_of g) (branches g)).
Definition correct A g :=
  events g = alphabet A /\
  forall (S : Type) (pi : policy S) n s, launch g pi n s = Raw.reference A pi n s [].
Definition install A k :=
  let c := compile A in
  Artifact (alphabet A) (descriptors A k) (build A k) [] (image A [])
           (fun m e => transition c e m).
Theorem run_exact {X} A k (pi : policy X) n s t fs :
  covers_language A (abi A k) (build A k) -> legal A t ->
  aligned (abi A k) (build A k) t fs ->
  run (install A k) pi n s (image A t) fs = Raw.reference A pi n s t.
Proof.
  intros H. apply covers_iff in H as [Hs He].
  revert s t fs. induction n; intros s t fs Ht Hf; [reflexivity|].
  set (g := install A k).
  assert (Htest : forall e, test g (image A t) fs e =
     if Raw.permit A t e then Some (image A (t++[e])) else None).
  { intro e. unfold test. change (transition (compile A) e (image A t ++ []) =
                            if Raw.permit A t e then Some (image A (t++[e])) else None).
    rewrite app_nil_r. apply transition_exact. }
  assert (Hm : filter (fun e => available (test g (image A t) fs e)) (events g) = Raw.menu A t).
  { apply filter_ext. intros e.
    rewrite Htest. now destruct (Raw.permit _ _ _). }
  cbn [run Raw.reference]. rewrite Hm. destruct (pi s _) as [| |e u]; try reflexivity.
  rewrite Htest. destruct (Raw.permit A t e) eqn:Hperm; [|reflexivity].
  apply (Raw.permit_exact _ Ht) in Hperm.
  destruct (proj1 (commits e Hf) (conj (Hs _ _ Hperm) (He _ _ Hperm))) as [gs Eg].
  change (@commit (signature_of g) fs e = Some gs) in Eg.
  rewrite Eg. f_equal. apply IHn; [exact Hperm|eapply commit_aligned; eassumption].
Qed.
Theorem installed A k : permitted A k -> Diagnostics.diagnose A k = None ->
  correct A (install A k).
Proof.
  intros H Hdiag. split; [reflexivity|]. intros X pi n s. unfold launch.
  apply run_exact; [now apply implementable|apply empty_legal|intro j; reflexivity].
Qed.
Lemma emitted {X} g (pi : policy X) n s m t fs :
  reachable (signature_of g) (branches g) t fs ->
  exists gs, reachable (signature_of g) (branches g) (t++snd (run g pi n s m fs)) gs.
Proof.
  revert s m t fs. induction n; intros s m t fs H; cbn [run];
    [rewrite app_nil_r; eauto|].
  destruct (pi s _) as [| |e u]; try (rewrite app_nil_r; eauto).
  destruct (test _ _ _ _) as [m'|]; [|rewrite app_nil_r; eauto].
  destruct (commit _ _) as [gs|] eqn:E; [|rewrite app_nil_r; eauto].
  specialize (IHn u m' _ gs (More e H E)). now rewrite <- app_assoc in IHn.
Qed.
Theorem necessary A g : correct A g ->
  covers_language A (signature_of g) (branches g).
Proof.
  intros [_ H] t Ht.
  pose proof (@emitted _ g script (S (length t)) t (initial g) [] _
                (Begin (signature_of g) (branches g))) as Hg.
  fold (launch g script (S (length t)) t) in Hg.
  rewrite H,(proj2 (Raw.replay_exact A t) Ht) in Hg. exact Hg.
Qed.
Theorem replay A g : correct A g -> forall t,
  launch g script (S (length t)) t = (Stopped,t) <-> legal A t.
Proof. intros [_ H] t; rewrite H; apply Raw.replay_exact. Qed.
Theorem generates A g : correct A g -> forall t,
  (exists (S : Type) (pi : policy S) n s, snd (launch g pi n s) = t) <-> legal A t.
Proof.
  intros H t. split.
  - intros (X & pi & n & s & <-). rewrite (proj2 H). exact (Raw.reference_sound pi n s (empty_legal A)).
  - intro Ht. exists (list event),script,(S (length t)),t.
    now rewrite (proj2 (replay H t) Ht).
Qed.
End AxiomRun.
