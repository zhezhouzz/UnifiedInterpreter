From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Messages.
Import ListNotations.
Set Implicit Arguments.

Module MessageCheck.
Import Feedback Messages.

(* 在输入字母表外一律拒绝。 *)
Definition restrict A g :=
  Device (alphabet A) (api g) (client g) (wires g) (start g)
    (fun m h e => if in_dec event_dec e (alphabet A) then control g m h e else None).
Definition ok A g t (z : state g) e :=
  match probe z e with
  | None => negb (Raw.permit A t e)
  | Some a => Raw.permit A t e && available (send z e a)
  end.
Definition check A g :=
  forallb (fun t =>
    match at_word g t with
    | Some z => forallb (ok A t z) (alphabet A)
    | None => false
    end) (Raw.histories A).
Lemma check_spec A g : letters g = alphabet A ->
  (forall z : state g, forall e, ~In e (alphabet A) -> probe z e = None) ->
  (check A g = true <-> correct A g).
Proof.
  intros Ha Ho. unfold check. rewrite forallb_forall. split.
  - intro H. apply sufficient;[assumption|]. intros t Ht z Hz e.
    destruct (in_dec event_dec e (alphabet A)) as [Hin|Hout].
    + specialize (H _ (proj2 (Raw.histories_exact _ _) Ht)). rewrite Hz in H.
      apply forallb_forall with (x:=e) in H; [|exact Hin].
      unfold ok in H. destruct (probe z e) as [a|];rewrite <- (Raw.permit_exact e Ht).
      * apply andb_true_iff in H as [He Hs]. split;[assumption|].
        destruct (send _ _ _); [eauto|discriminate].
      * now apply negb_true_iff, not_true_iff_false in H.
    + rewrite Ho by assumption. intro He. apply legal_snoc in He as [_ [Hi _]];contradiction.
  - intros H t Ht. apply Raw.histories_exact in Ht.
    destruct (scripts H Ht) as [z [Hz _]]. rewrite Hz. apply forallb_forall. intros e Hin.
    pose proof (necessary H Ht Hz e) as Hw. unfold ok.
    destruct (probe z e) as [a|].
    + destruct Hw as [Hl [w E]]. now rewrite E,(proj2 (Raw.permit_exact _ Ht) Hl).
    + apply negb_true_iff,not_true_iff_false. now rewrite Raw.permit_exact.
Qed.
Definition verify A g :=
  let d := restrict A g in if check A d then Some d else None.
Theorem sound A g d : verify A g = Some d -> correct A d.
Proof.
  unfold verify. destruct (check A (restrict A g)) eqn:E;[|discriminate].
  intro H;injection H as <-.
  assert (Ho : forall (z : state (restrict A g)) e, ~In e (alphabet A) -> probe z e = None).
  { intros z e Hout. unfold probe;cbn [restrict control]. destruct (in_dec _ _ _);[contradiction|reflexivity]. }
  now apply (proj1 (@check_spec A (restrict A g) eq_refl Ho)).
Qed.
Theorem exact A g d : verify A g = Some d ->
  (forall (X : Type) (pi : policy X) n x, launch d pi n x = Raw.reference A pi n x []) /\
  (forall t, launch d script (S (length t)) t = (Stopped,t) <-> legal A t).
Proof. intro H; pose proof (sound _ _ H) as Hc;split;[apply Hc|now apply replay]. Qed.

Definition private_check g k t :=
  match at_word g t with None => false | Some z => fst z <? k end.
Theorem bounded A d k : correct A d ->
  (forallb (private_check d k) (Raw.histories A) = true <-> memory_bound A d k).
Proof.
  intros H. rewrite forallb_forall. split.
  - intros Hb t z Ht Hz. specialize (Hb t (proj2 (Raw.histories_exact _ _) Ht)).
    unfold private_check in Hb. rewrite Hz in Hb;now apply Nat.ltb_lt.
  - intros Hb t Ht. apply Raw.histories_exact in Ht. destruct (scripts H Ht) as [z [Hz _]].
    unfold private_check;rewrite Hz. apply Nat.ltb_lt; exact (Hb _ _ Ht Hz).
Qed.
End MessageCheck.
