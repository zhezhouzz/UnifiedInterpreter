From Stdlib Require Import List Bool PeanoNat.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Execution.
From UnifiedInterpreter.Base Require Import Free.
Import ListNotations.
Set Implicit Arguments.

(* 从真实的续体操作反推接口的必要条件。这里不对请求表假设 valid。 *)
Inductive consumed p d : list event -> fibers d -> Prop :=
| Begin : @consumed p d [] (start d p)
| More t fs e fs' : @consumed p d t fs -> commit fs e = Some fs' ->
    @consumed p d (t ++ [e]) fs'.
Arguments consumed p d t fs : clear implicits.

Lemma consumes_last p d t e fs' :
  consumed p d (t ++ [e]) fs' ->
  exists fs, consumed p d t fs /\ commit fs e = Some fs'.
Proof.
  intro H. remember (t ++ [e]) as xs eqn:E. destruct H.
  - destruct t; discriminate.
  - apply app_inj_tail in E as [-> ->]. eauto.
Qed.

Lemma interpret_consumed {S} p d (pi : policy S) events test n s m t fs :
  consumed p d t fs ->
  exists fs', consumed p d (t ++ snd (interpret events commit test pi n s m fs)) fs'.
Proof.
  revert s m t fs. induction n; intros s m t fs H; cbn [interpret].
  - rewrite app_nil_r; eauto.
  - destruct (pi s _) as [| |e s']; try (rewrite app_nil_r; eauto).
    destruct (test _ _ _) as [m'|]; [|rewrite app_nil_r; eauto].
    destruct (commit fs e) as [fs'|] eqn:Hc; [|rewrite app_nil_r; eauto].
    specialize (IHn s' m' _ _ (More e H Hc)). now rewrite <- app_assoc in IHn.
Qed.
Lemma delivered {d} (fs fs' : fibers d) e :
  commit fs e = Some fs' ->
  deliver (fs (lane (owner e))) e = Some (fs' (lane (owner e))) /\
  forall j, lane (owner e) <> j -> fs' j = fs j.
Proof.
  unfold commit. destruct (deliver _ _) as [f|]; [|discriminate].
  intro H; injection H as <-. unfold replace. rewrite Nat.eqb_refl.
  split; [reflexivity|]. intros j Hj. now rewrite (proj2 (Nat.eqb_neq _ _) Hj).
Qed.
Lemma encoded f v r : encode f v = Some r -> covers f v.
Proof.
  destruct f as [|a|a b vs]; cbn [encode covers]; [discriminate| |].
  - destruct (Nat.eqb_spec a v); [auto|discriminate].
  - destruct (in_dec _ _ _); [auto|discriminate].
Qed.
Definition asleep {d} (f : fiber d) (o : slot) := exists k, f = Parked o k.
Lemma reacts {d X} (r : request d X) k e f :
  react r k e = Some f ->
  covers (form (d (owner e))) (payload e) /\
  (boundary (d (owner e)) = Await -> asleep f (owner e)).
Proof.
  destruct r as [o]. cbn [react]. destruct (same (owner e) o) eqn:E; [|discriminate].
  apply same_spec in E. rewrite E. destruct (encode _ _) eqn:He; [|discriminate].
  intros H. split; [eapply encoded; eassumption|]. intros Hb. rewrite Hb in H.
  injection H as <-. unfold asleep. eauto.
Qed.
Lemma issued {d} (f f' : fiber d) o v :
  deliver f (issue o v) = Some f' ->
  covers (form (d o)) v /\ (boundary (d o) = Await -> asleep f' o).
Proof.
  destruct f as [[|X r k]|]; cbn [deliver issue finish]; try discriminate.
  apply (reacts r k (issue o v)).
Qed.
Lemma waiting_until_end p d o t fs :
  boundary (d o) = Await -> consumed p d t fs -> outstanding o t ->
  asleep (fs (lane o)) o.
Proof.
  intros Hb H. induction H as [|t fs e fs' H IH Hc]; [intros [[] _]|].
  unfold outstanding. rewrite map_app,!in_app_iff. cbn [map In].
  intros [Hi Hf]. destruct (delivered _ _ Hc) as [Hd Ho].
  destruct Hi as [Hi|[He|[]]].
  - destruct (IH (conj Hi (fun Hin => Hf (or_introl Hin)))) as [k Hk].
    destruct (Nat.eq_dec (lane (owner e)) (lane o)) as [Hl|Hl].
    + rewrite Hl,Hk in Hd. unfold deliver in Hd. destruct (finish e) eqn:Hend; [|discriminate].
      destruct (same (owner e) o) eqn:Hj.
      * exfalso. apply Hf. right; left. unfold point. apply same_spec in Hj. now rewrite Hj,Hend.
      * injection Hd as <-. now exists k.
    + rewrite Ho by assumption. now exists k.
  - destruct e as [a b v]. unfold point in He. injection He as -> ->.
    apply (proj2 (issued _ _ _ Hd)); assumption.
Qed.

Definition covers_all A p d :=
  forall t, denotes A p t -> exists fs, consumed p d t fs.
Theorem necessary A p d : covers_all A p d -> valid A p d.
Proof.
  intro H. split.
  - intros o v [t Ht]. destruct (H _ Ht) as [fs' Hs].
    apply consumes_last in Hs as [fs [_ Hc]].
    exact (proj1 (issued _ o v (proj1 (delivered _ _ Hc)))).
  - intros o t e Ht [Ho Hstart] Hb. destruct (H _ Ht) as [fs' Hs].
    apply consumes_last in Hs as [fs [Hfs Hc]].
    destruct (waiting_until_end Hb Hfs Ho) as [k Hk].
    unfold starts_on in Hstart. rewrite andb_true_iff,negb_true_iff,Nat.eqb_eq in Hstart.
    destruct Hstart as [Hf Hl]. apply delivered in Hc as [Hc _].
    rewrite Hl,Hk in Hc. unfold deliver in Hc. rewrite Hf in Hc. discriminate.
Qed.

(* 在这个处理器族中，所有合法前缀可由某个策略产生，等价于两个接口条件。 *)
Definition complete A p d := forall t, denotes A p t ->
  exists (S : Type) (pi : policy S) n s, snd (machine A p d pi n s) = t.
Theorem complete_iff A p d : complete A p d <-> valid A p d.
Proof.
  split.
  - intros H. apply necessary. intros t Ht.
    destruct (H _ Ht) as (S & pi & n & s & <-).
    exact (interpret_consumed pi (alphabet A) (probe (compile A)) n s (initial (compile A)) (Begin p d)).
  - intros Hd t Ht. exists (list event),script,(S (length t)),t.
    unfold machine. change (snd (run (compile A) script (S (length t)) t
      (image A []) (start d p)) = t).
    rewrite (run_exact script _ _ Hd (start_valid p d) (denotes_nil A p)).
    now rewrite (reference_replay [] t Ht).
Qed.
Corollary completion_separation A p d o :
  complete A p d -> mode A p o = Split -> boundary (d o) <> Await.
Proof.
  intros H Hm. apply complete_iff in H as [_ H].
  apply split_iff in Hm as [_ (t & e & Ht & Ho)]. exact (H o t e Ht Ho).
Qed.
