From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export IndexData.
Import ListNotations.
Set Implicit Arguments.

Module MessageLower.
Import Feedback Messages.

Definition current g t : state g :=
  match at_word g t with Some s => s | None => begin_at g end.
Definition memory g t := fst (current g t).
Definition local g t j := snd (current g t) j.
Definition value g t e :=
  match probe (current g t) e with None => 0 | Some a => snd a end.
Lemma reachable A g t : correct A g -> legal A t -> at_word g t = Some (current g t).
Proof. intros H Ht. unfold current. destruct (scripts H Ht) as [z [E _]]. now rewrite E. Qed.
Lemma delivered A g t e : correct A g -> legal A (t++[e]) ->
  exists a, probe (current g t) e = Some a /\
  send (current g t) e a = Some (current g (t++[e])).
Proof.
  intros H Ht. pose proof (proj1 (proj1 (legal_snoc _ _ _) Ht)) as Hu.
  pose proof (reachable H Ht) as He. rewrite snoc,(reachable H Hu) in He.
  unfold follow,move in He. destruct (probe _ _) as [a|];[eauto|discriminate].
Qed.
Arguments delivered {A g t e} _ _.
Lemma next A g t e : correct A g -> legal A (t++[e]) ->
  let j := lane (owner e) in
  advance (local g t j) (packet e (value g t e)) = Some (local g (t++[e]) j) /\
  forall i, i<>j -> local g (t++[e]) i = local g t i.
Proof.
  intros H Ht. destruct (delivered H Ht) as [a [Ea F]]. unfold value;rewrite Ea.
  unfold send,commit in F. cbv zeta in *. unfold packet in F;cbn [owner] in F.
  destruct (advance _ _) as [w|] eqn:Hw;[|discriminate]. injection F as E.
  unfold local. rewrite <- E. cbn [snd]. unfold replace. rewrite Nat.eqb_refl.
  split; [reflexivity|]. intros i Hne. now rewrite (proj2 (Nat.eqb_neq _ _) (not_eq_sym Hne)).
Qed.
Arguments next {A g t e} _ _.
Lemma translated A g t j : correct A g -> legal A t ->
  exists c, snd (local g t j) = translate (api g) j c.
Proof.
  intro H. induction t using rev_ind;intro Ht.
  - exists (client g j);reflexivity.
  - destruct (IHt (proj1 (proj1 (legal_snoc _ _ _) Ht))) as [c Hc].
    destruct (Nat.eq_dec j (lane (owner x))) as [->|Hne].
    + pose proof (proj1 (next H Ht)) as E.
      destruct (local g t (lane (owner x))) as [h b]. cbn [snd] in Hc. subst b.
      unfold advance in E. destruct (_ && _);[|discriminate].
      destruct (feedback _ _) eqn:Ef.
      * destruct c as [|i f];[discriminate|].
        cbn [translate resume_request send_value] in E.
        destruct (encode _ _) as [w|];[|discriminate]. injection E as <-. eexists;reflexivity.
      * injection E as <-. eexists;reflexivity.
    + rewrite (proj2 (next H Ht) j Hne). eauto.
Qed.
Lemma needs A g t o x : correct A g -> legal A (t++[issue o x]) ->
   AxiomRun.header (local g t (lane o)) = Some (site o).
Proof.
  intros H Ht. pose proof (proj1 (next H Ht)) as E.
  cbn [packet issue finish owner] in E.
  destruct (local g t (lane o)) as [[r|] b];[discriminate|].
  unfold advance,gate,agrees,requires in E. cbn [issue finish owner negb andb orb] in E.
  destruct (active _ _) eqn:Eh;[|discriminate]. now apply active_exact in Eh.
Qed.
Arguments needs {A g t o x} _ _.
Lemma early_token A g t o x : correct A g -> legal A (t++[issue o x]) ->
   waiting (api g) o = false -> In (value g t (issue o x)) (formats g o).
Proof.
  intros H Ht Hd. pose proof (proj1 (next H Ht)) as E.
  cbn [packet issue finish owner] in E.
  destruct (translated (lane o) H (proj1 (proj1 (legal_snoc _ _ _) Ht))) as [c Hc].
  pose proof (needs H Ht) as F. destruct (local g t (lane o)) as [[r|] b]; [discriminate|].
  cbn [snd] in Hc;subst b. cbn [AxiomRun.header fst snd] in F. rewrite translate_head in F.
  unfold advance,gate,agrees,requires,feedback in E. cbn [issue finish owner negb andb orb] in E.
  cbn [packet issue finish owner andb negb orb] in E.
  rewrite Hd in E. destruct (active _ _) eqn:Eh;[|discriminate].
  cbn [Bool.eqb] in E.
  destruct (resume_request _ _) as [w|] eqn:Ev;[|discriminate].
  pose proof (proj1 (@responds (api g) c (lane o) (issue o (value g t (issue o x))) F
    eq_refl (ex_intro _ w Ev))) as Hv.
  cbn [issue owner payload] in Hv. unfold formats;apply nodup_In.
  destruct (form (api g o));cbn [covers tokens In] in *;tauto.
Qed.
Arguments early_token {A g t o x} _ _ _.
Lemma unchanged A g t o x : correct A g -> legal A (t++[done o x]) ->
  waiting (api g) o = false -> local g (t++[done o x]) (lane o) = local g t (lane o).
Proof.
  intros H Ht Hd. pose proof (proj1 (next H Ht)) as E.
  cbn [packet done owner] in E. destruct (local g t (lane o)) as [h b].
  unfold advance,gate,agrees,requires,feedback,update in E.
  cbn [packet done finish owner negb andb orb] in E.
  rewrite Hd in E. now injection E as <-.
Qed.
Arguments unchanged {A g t o x} _ _ _.
Lemma same_step A g t u o x y : correct A g -> legal A (t++[issue o x]) ->
  legal A (u++[issue o y]) -> local g t (lane o) = local g u (lane o) ->
  value g t (issue o x) = value g u (issue o y) ->
  local g (t++[issue o x]) (lane o) = local g (u++[issue o y]) (lane o).
Proof.
  intros H Ht Hu E V. pose proof (proj1 (next H Ht)) as F.
  pose proof (proj1 (next H Hu)) as G. cbn [packet issue owner finish] in F,G.
  rewrite E,V in F. unfold packet in F,G. cbn [issue owner finish] in F,G. congruence.
Qed.
Arguments same_step {A g t u o x y} _ _ _ _ _.
Lemma hidden A g t o x : correct A g -> legal A (t++[issue o x]) ->
  waiting (api g) o = true -> AxiomRun.header (local g (t++[issue o x]) (lane o)) = None.
Proof.
  intros H Ht Hd. pose proof (proj1 (next H Ht)) as E.
  cbn [packet issue owner] in E. destruct (local g t (lane o)) as [h b].
  unfold advance,feedback,update in E. destruct (_ && _) in E;[|discriminate].
  cbn [packet issue finish owner] in E. rewrite Hd in E. now injection E as <-.
Qed.
Arguments hidden {A g t o x} _ _ _.
Lemma same_view g t u : (forall j, AxiomRun.header (local g t j) = AxiomRun.header (local g u j)) ->
  observation (current g t) = observation (current g u).
Proof.
  intro H. unfold observation,AxiomRun.observe. apply map_ext;intros [j|o];
    unfold local in H;cbn [AxiomRun.measure]; now rewrite H.
Qed.
Lemma menu_test A g t e : correct A g -> legal A t ->
  (available (probe (current g t) e) = true <-> legal A (t++[e])).
Proof.
  intros H Ht. pose proof (necessary H Ht (reachable H Ht) e).
  destruct (probe _ _);cbn [available];intuition discriminate.
Qed.
Lemma change_none A g t e j : correct A g -> legal A (t++[e]) ->
  j <> lane (owner e) -> local g (t++[e]) j = local g t j.
Proof. intros H Ht;exact (proj2 (next H Ht) j). Qed.
Arguments change_none {A g t e} j _ _ _.
End MessageLower.
