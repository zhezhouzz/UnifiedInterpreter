From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.Base Require Import Free.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Semantic.
Import ListNotations.
Set Implicit Arguments.

Module Timing.
Import Semantic.

(* 成功投递后，挂起的标识只依赖事件位置、阶段和恢复时机。 *)
Definition pending {d} (f : fiber d) :=
  match f with Ready _ => None | Parked o _ => Some o end.
Definition pending_next old kind e :=
  if finish e then
    match old with
    | Some o => if same (owner e) o then None else Some o
    | None => None
    end
  else match kind with Await => Some (owner e) | _ => None end.
Lemma delivered_pending {d} (f h : fiber d) e :
  deliver f e = Some h ->
  pending h = pending_next (pending f) (boundary (d (owner e))) e.
Proof.
  unfold deliver,pending_next. destruct (finish e).
  - destruct f as [b|o k]; [intro H; now injection H as <-|].
    cbn [pending]. destruct (same _ _); intro H; now injection H as <-.
  - destruct f as [[|X r k]|]; try discriminate. destruct r as [o].
    cbn [react]. destruct (same _ _) eqn:E; [|discriminate].
    apply same_spec in E. rewrite E. destruct (encode _ _) as [v|]; [|discriminate].
    destruct (boundary _); intro H; now injection H as <-.
Qed.
Lemma route_owner l e : owner (route l e) = owner e.
Proof. destruct e as [o [] v]; reflexivity. Qed.
Lemma route_finish l e : finish (route l e) = finish e.
Proof. destruct e as [o [] v]; reflexivity. Qed.
Lemma sent_pending l fs gs e :
  send l fs e = Some gs ->
  pending (gs (lane (owner e))) =
    pending_next (pending (fs (lane (owner e)))) (boundary (types l (owner e))) e /\
  forall j, lane (owner e) <> j -> gs j = fs j.
Proof.
  unfold send. intro E. destruct (delivered _ _ E) as [Hd Hother].
  pose proof (delivered_pending _ _ Hd) as H. unfold pending_next in *.
  rewrite route_finish,route_owner in H. rewrite route_owner in Hother; auto.
Qed.
Definition same_wait A l r :=
  forall o, In o (sites A) ->
     (boundary (types l o) = Await <-> boundary (types r o) = Await).
Lemma pending_agree A p l r t fs gs :
  same_wait A l r -> denotes A p t -> local l p t = Some fs ->
  local r p t = Some gs -> forall j, pending (fs j) = pending (gs j).
Proof.
  intros H. revert fs gs. induction t using rev_ind; intros fs gs Ht Hf Hg j.
  - injection Hf as <-; injection Hg as <-; reflexivity.
  - rewrite local_snoc in Hf,Hg.
    destruct (local l p t) as [fx|] eqn:Ef; [|discriminate].
    destruct (local r p t) as [gx|] eqn:Eg; [|discriminate].
    cbn [advance] in Hf,Hg. apply denotes_snoc in Ht as [Ht [[Hin _] _]].
    destruct (sent_pending l _ _ Hf) as [Hs Hu].
    destruct (sent_pending r _ _ Hg) as [Hs' Hu'].
    destruct (Nat.eq_dec (lane (owner x)) j) as [<-|Hne].
    + rewrite Hs,Hs', (IHt _ _ Ht eq_refl eq_refl).
      assert (Hx : In (owner x) (sites A)) by (apply nodup_In; now apply in_map).
      specialize (H _ Hx). unfold pending_next. destruct (finish x); [reflexivity|].
      destruct (boundary (types l _)),(boundary (types r _)); intuition congruence.
    + rewrite Hu,Hu' by assumption. exact (IHt _ _ Ht eq_refl eq_refl j).
Qed.
Lemma routed_consumed l p t fs :
  local l p t = Some fs -> consumed p (types l) (map (route l) t) fs.
Proof.
  revert fs; induction t using rev_ind; intros fs E.
  - injection E as <-; constructor.
  - rewrite local_snoc in E. rewrite map_app.
    destruct (local l p t) as [gs|] eqn:Eg; [|discriminate].
    eapply More; [apply IHt; reflexivity|exact E].
Qed.
Lemma route_points l t : map point (map (route l) t) = map point t.
Proof.
  rewrite map_map. apply map_ext. intros [o [] v]; reflexivity.
Qed.
Theorem wait_necessary A p l : delivers_all A p l ->
  compatible A p (fun o => boundary (types l o)).
Proof.
  intros H o t e Ht [Ho He] Hw. destruct (H _ Ht) as [gs Eg].
  rewrite local_snoc in Eg. destruct (local l p t) as [fs|] eqn:Ef; [|discriminate].
  assert (Hr : outstanding o (map (route l) t)) by (unfold outstanding; now rewrite route_points).
  destruct (waiting_until_end Hw (routed_consumed _ _ _ Ef) Hr) as [k Ek].
  cbn [advance] in Eg. unfold send in Eg. apply delivered in Eg as [D _].
  unfold starts_on in He. rewrite andb_true_iff, negb_true_iff,Nat.eqb_eq in He.
  destruct He as [Hf Hl]. rewrite route_owner,Hl,Ek in D.
  unfold deliver in D. rewrite route_finish,Hf in D. discriminate.
Qed.
Lemma precise_equal p l r t fs gs j :
  local l p t = Some fs -> local r p t = Some gs ->
  pending (fs j) = pending (gs j) ->
  cursor (fs j) = cursor (gs j) -> head_of (fs j) = head_of (gs j).
Proof.
  intros _ _ Hw Hc. destruct (fs j),(gs j); try discriminate; auto.
Qed.
Theorem visible_exact A p l r : same_wait A l r ->
  ports l = ports r -> delivers_all A p l -> delivers_all A p r ->
  matches_control A p precise_cursor (as_plan l) ->
  matches_control A p precise_cursor (as_plan r) ->
  forall t, denotes A p t -> visible l p t = visible r p t.
Proof.
  intros Hw Hp Hl Hr Cl Cr t Ht. destruct (Hl _ Ht) as [fs Hf], (Hr _ Ht) as [gs Hg].
  assert (Heq : forall j, head_of (fs j) = head_of (gs j)).
  { intro j. eapply precise_equal; [exact Hf|exact Hg|eapply pending_agree; eassumption|].
    unfold cursor. rewrite (local_cursor _ _ _ Hf), (local_cursor _ _ _ Hg),!translate_head.
    destruct (in_dec Nat.eq_dec j (lanes A)) as [Hin|Hout].
    - specialize (Cl _ Ht j Hin). specialize (Cr _ Ht j Hin).
      change (precise_cursor (position (after p t j)) =
              precise_cursor (position (after p (map (route l) t) j))) in Cl.
      change (precise_cursor (position (after p t j)) =
              precise_cursor (position (after p (map (route r) t) j))) in Cr.
      rewrite Cl in Cr. destruct (position (after p (map (route l) t) j)),
        (position (after p (map (route r) t) j)); cbn [precise_cursor] in Cr; congruence.
    - unfold after. rewrite !recoded_projection,(local_history j t).
      now rewrite (history_absent j (proj1 Ht) Hout). }
  unfold visible. rewrite Hf,Hg,Hp. cbn [option_map]. f_equal.
  apply map_ext. intros [j|o]; cbn [inspect]; now rewrite Heq.
Qed.
End Timing.
