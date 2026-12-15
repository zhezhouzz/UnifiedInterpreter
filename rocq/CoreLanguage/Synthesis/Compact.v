From Stdlib Require Import List Bool PeanoNat.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Controller.
Import ListNotations.
Set Implicit Arguments.

Module Compact.
(* 每个可观察输入仅保留首次出现的行。 *)
Fixpoint collect (seen : list (option bank)) (rs : list row) :=
  match rs with
  | [] => []
  | r::us =>
      if in_dec response_dec (fst r) seen
      then collect seen us
      else r :: collect (fst r::seen) us
  end.
Definition table rs := collect [] rs.
Lemma lookup seen rs k : ~In (Some k) seen ->
  find (matching k) (collect seen rs) = find (matching k) rs.
Proof.
  revert seen. induction rs as [|r us IH]; intros seen H; [reflexivity|].
  cbn [collect]. destruct (in_dec _ _ _) as [Hin|Hn];cbn [find].
  - destruct (matching k r) eqn:E; [|apply IH,H].
    apply eqv_spec in E. rewrite E in Hin;contradiction.
  - destruct (matching k r) eqn:E; [reflexivity|]. apply IH. intros [He|H']; [|contradiction].
    assert (matching k r = true) by (apply eqv_spec;auto). congruence.
Qed.
Theorem same rs k e : dispatch (table rs) k e = dispatch rs k e.
Proof. unfold dispatch,table. rewrite lookup;[reflexivity|auto]. Qed.
Lemma fresh seen rs : NoDup (map fst (collect seen rs)) /\
    forall x, In x (map fst (collect seen rs)) -> ~In x seen.
Proof.
  revert seen. induction rs as [|r us IH]; intro seen.
  - split;[constructor|intros x []].
  - cbn [collect]. destruct (in_dec _ _ _) as [Hin|Hn]; [apply IH|].
    destruct (IH (fst r::seen)) as [Hnd H]. cbn [map]. split.
    + constructor;[intro E;apply (H _ E);now left|assumption].
    + intros x [<-|Hx];[assumption|]. intro Hy;apply (H x Hx);now right.
Qed.
Theorem unique rs : NoDup (map fst (table rs)).
Proof. apply fresh. Qed.
End Compact.
