From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export ResourceSearch.
Import ListNotations.
Set Implicit Arguments.

Module Messages.
Import Feedback.

(* 额外允许回复由处理器自己选择，保留对外报告的事件。 *)
Definition response := (nat * nat)%type.
Record device := Device {
  letters : list event;
  api : signature;
  client : program;
  wires : list port;
  start : nat;
  control : nat -> bank -> event -> option response
}.
Definition state g : Type := (nat * pool (api g))%type.
Definition begin_at g : state g := (start g,boot (api g) (client g)).
Definition observation g (z : state g) := AxiomRun.observe (wires g) (snd z).
Definition probe g (z : state g) := control g (fst z) (observation z).
Definition packet e x := Evt (owner e) (finish e) x.
Definition send g (z : state g) e (a : response) : option (state g) :=
  option_map (pair (fst a)) (commit (snd z) (packet e (snd a))).
Definition move g (z : state g) e :=
  match probe z e with None => None | Some a => send z e a end.
Definition follow g (z : option (state g)) e := match z with None => None | Some s => move s e end.
Definition at_word g t := fold_left (@follow g) t (Some (begin_at g)).
Lemma snoc g t e : at_word g (t++[e]) = follow (at_word g t) e.
Proof. unfold at_word. now rewrite fold_left_app. Qed.
Fixpoint run {X} g (pi : policy X) n x (z : state g) : output :=
  match n with
  | 0 => (Expired,[])
  | S b =>
    match pi x (filter (fun e => available (probe z e)) (letters g)) with
    | Stop => (Stopped,[])
    | Block => (Blocked,[])
    | Pick e x' =>
        match probe z e with
        | None => (Rejected e,[])
        | Some a => match send z e a with
                    | None => (Fault e,[])
                    | Some z' => emit e (run pi b x' z')
                    end
        end
    end
  end.
Definition launch {X} g (pi : policy X) n x := run pi n x (begin_at g).
Definition correct A g := letters g = alphabet A /\
  forall (X : Type) (pi : policy X) n x, launch g pi n x = Raw.reference A pi n x [].
Definition valid A g := correct A g /\ AxiomAPI.permitted A (waiting (api g)).
Definition consistent A g :=
  forall t, legal A t -> forall z, at_word g t = Some z -> forall e,
   match probe z e with
   | None => ~legal A (t++[e])
   | Some a => legal A (t++[e]) /\ exists w, send z e a = Some w
   end.
Lemma reach A g : consistent A g ->
  forall t, legal A t -> exists z, at_word g t = Some z.
Proof.
  intro H. induction t using rev_ind;intro Ht;[eexists;reflexivity|].
  pose proof (proj1 (proj1 (legal_snoc _ _ _) Ht)) as Hu.
  destruct (IHt Hu) as [z Hz]. specialize (H t Hu z Hz x).
  rewrite snoc,Hz. cbn [follow]. unfold move. destruct (probe z x);tauto.
Qed.
Theorem sufficient A g : letters g = alphabet A -> consistent A g -> correct A g.
Proof.
  intros He H. split;[assumption|]. intros X pi n x. unfold launch.
  enough (E : forall t x z, legal A t -> at_word g t = Some z ->
    run pi n x z = Raw.reference A pi n x t).
  { apply E;[apply empty_legal|reflexivity]. }
  clear x. induction n;intros t x z Ht Hz;[reflexivity|].
  assert (Hm : filter (fun e => available (probe z e)) (letters g) = Raw.menu A t).
  { rewrite He. apply filter_ext. intro e. specialize (H _ Ht _ Hz e).
    destruct (probe z e);cbn [available];symmetry.
    - apply Raw.permit_exact; tauto.
    - apply not_true_iff_false; now rewrite Raw.permit_exact. }
  cbn [run Raw.reference]. rewrite Hm. destruct (pi x _) as [| |e u];try reflexivity.
  specialize (H _ Ht _ Hz e). destruct (probe z e) as [a|] eqn:Ep.
  - destruct H as [Hl [w Hw]]. rewrite Hw,(proj2 (Raw.permit_exact _ Ht) Hl).
    f_equal;apply IHn; [assumption|]. rewrite snoc,Hz. unfold follow,move. now rewrite Ep.
  - destruct (Raw.permit A t e) eqn:E;[|reflexivity].
    exfalso. apply H;now apply (Raw.permit_exact _ Ht).
Qed.
Lemma scripts A g : correct A g -> forall t, legal A t ->
  exists z, at_word g t = Some z /\
    forall w, run script (S (length w)) w z = Raw.reference A script (S (length w)) w t.
Proof.
  intros [_ H]. induction t using rev_ind;intro Ht.
  - exists (begin_at g);split;[reflexivity|intro w;exact (H _ script _ w)].
  - pose proof (proj1 (proj1 (legal_snoc _ _ _) Ht)) as Hu.
    destruct (IHt Hu) as [z [Hz E]]. pose proof (E [x]) as F.
    cbn [run Raw.reference script length] in F.
    pose proof (proj2 (Raw.permit_exact x Hu) Ht) as Ex. rewrite Ex in F.
    destruct (probe z x) as [a|] eqn:Ep;[|discriminate].
    destruct (send z x a) as [w|] eqn:Ew;[|discriminate].
    exists w. split;[rewrite snoc,Hz;unfold follow,move;now rewrite Ep|].
    intro us. specialize (E (x::us)). cbn [run Raw.reference script length] in E.
    rewrite Ex,Ep,Ew in E.
    assert (Hinj : forall a b, emit x a = emit x b -> a=b).
    { intros [a' us'] [b vs] Eq. now injection Eq as -> ->. }
    now apply Hinj.
Qed.
Theorem necessary A g : correct A g -> consistent A g.
Proof.
  intros H t Ht z Hz e. destruct (scripts H Ht) as [w [E He]].
  rewrite Hz in E;injection E as <-. specialize (He [e]). cbn [run Raw.reference script length] in He.
  destruct (probe z e) as [a|];rewrite <- (Raw.permit_exact e Ht);
    destruct (Raw.permit A t e);try discriminate;try congruence.
  all: destruct (send z e a) eqn:E;try discriminate;eauto.
Qed.
Theorem replay A g : correct A g -> forall t,
  launch g script (S (length t)) t = (Stopped,t) <-> legal A t.
Proof. intros [_ H] t;rewrite H. apply Raw.replay_exact. Qed.

Definition memory_bound A g k :=
  forall t z, legal A t -> at_word g t = Some z -> fst z < k.
Definition private_bound A g k :=
  exists xs : list nat, length xs <= k /\
    forall t z, legal A t -> at_word g t = Some z -> In (fst z) xs.
Lemma numbered A g k : memory_bound A g k -> private_bound A g k.
Proof.
  intro H;exists (seq 0 k);split;[now rewrite length_seq|].
  intros t z Ht Hz;apply in_seq;split;[lia|exact (H _ _ Ht Hz)].
Qed.
Definition formats g o := nodup Nat.eq_dec (tokens (form (api g o))).
Definition message_bound g o k := length (formats g o) <= k.
Definition local_bound A g j k :=
  exists bs : list (thread (api g)), length bs <= k /\
  forall t z, legal A t -> at_word g t = Some z -> In (snd z j) bs.
End Messages.
