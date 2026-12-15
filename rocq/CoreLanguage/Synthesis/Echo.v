From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Information Protocols.
Import ListNotations.
Set Implicit Arguments.

Module Echo.
Definition root := Slot 0 0.
Definition child v := Slot 0 (S v).
Definition call v := issue root v.
Definition finish_call v := done root v.
Definition ack v := issue (child v) 0.
Definition source := branches [Invoke 0 (fun v => Invoke (S v) (fun _ => Halt))].
Definition alphabet_of_size n :=
  map call (seq 0 n) ++ map finish_call (seq 0 n) ++ map ack (seq 0 n).
Definition values_agree v := match_value (phase root false) 0 Closing v.
Definition gate : rule := (Both (Except Closing) (Except (Is root)),occurs (phase root true)).
Definition spec n := Theory (alphabet_of_size n) (gate :: map values_agree (seq 0 n)).
Definition sent v := after_call root v.
Definition received v := [call v;finish_call v].
Definition finished_trace v := [call v;finish_call v;ack v].
Inductive shape (n : nat) : word -> Prop :=
| Initial : shape n []
| Issued v : v < n -> shape n (sent v)
| Returned v : v < n -> shape n (received v)
| Exited v : v < n -> shape n (finished_trace v).
Lemma letters n e : In e (alphabet (spec n)) <->
  exists v, v < n /\ (e = call v \/ e = finish_call v \/ e = ack v).
Proof.
  cbn [spec alphabet alphabet_of_size]. unfold alphabet_of_size.
  rewrite !in_app_iff,!in_map_iff. setoid_rewrite in_seq. cbn.
  split.
  - intros [(v & <- & [_ H])|[(v & <- & [_ H])|(v & <- & [_ H])]]; exists v; auto.
  - intros [v [Hv [-> | [-> | ->]]]]; [left|right; left|right; right];
      exists v; split; auto; lia.
Qed.
Lemma accept_call n v : v<n -> denotes (spec n) source (sent v).
Proof.
  intro H. change (denotes (spec n) source ([] ++ [call v])).
  apply denotes_snoc. split; [apply denotes_nil|]. split; [|reflexivity].
  split; [apply letters; exists v; auto|]. split; [auto|]. split; [discriminate|].
  intros r [<-|Hin]; [intros E; discriminate|].
  apply in_map_iff in Hin as [a [<- _]]. intros E; discriminate.
Qed.
Lemma accept_completion n v : v<n -> denotes (spec n) source (received v).
Proof.
  intro H. change (denotes (spec n) source (sent v ++ [finish_call v])).
  apply denotes_snoc. split; [now apply accept_call|]. split; [|reflexivity].
  split; [apply letters; exists v; auto|]. split; [intros [E|[]]; discriminate|].
  split; [intros; now left|]. intros r [<-|Hin]; [intro E; discriminate|].
  apply in_map_iff in Hin as [x [<- _]]. intro Hx.
  change (Nat.eqb v x = true) in Hx. exact Hx.
Qed.
Lemma accept_final n v : v<n -> denotes (spec n) source (finished_trace v).
Proof.
  intro H. change (denotes (spec n) source (received v ++ [ack v])).
  apply denotes_snoc. split; [now apply accept_completion|]. split.
  - split; [apply letters; exists v; auto|].
    split; [intros [E|[E|[]]]; discriminate|]. split; [discriminate|].
    intros r [<-|Hin]; [intro; reflexivity|].
    apply in_map_iff in Hin as [a [<- _]]. intro E; discriminate.
  - change (Nat.eqb (S v) (S v) = true). now apply Nat.eqb_refl.
Qed.
Lemma only_reply n v w : w<n -> allowed (spec n) (sent v) (finish_call w) -> v=w.
Proof.
  intros Hw [_ [_ [_ Hlaw]]]. apply Nat.eqb_eq.
  assert (Hin : In (values_agree w) (laws (spec n))) by
    (right; apply in_map,in_seq; lia).
  apply (Hlaw _ Hin). change (Nat.eqb w w = true). now apply Nat.eqb_refl.
Qed.
Lemma shape_step n t e : shape n t -> allowed (spec n) t e -> permitted source t e = true ->
  shape n (t ++ [e]).
Proof.
  intros H Ha Hp. destruct (proj1 (letters n e) (proj1 Ha)) as [w [Hw [-> | [-> | ->]]]].
  - destruct H; [now constructor| | |]; exfalso; apply (proj1 (proj2 Ha)); now left.
  - destruct H.
    + destruct (proj1 (proj2 (proj2 Ha)) eq_refl).
    + apply only_reply in Ha; [subst; now constructor|assumption].
    + exfalso; apply (proj1 (proj2 Ha)); right; now left.
    + exfalso; apply (proj1 (proj2 Ha)); right; now left.
  - destruct H.
    + discriminate.
    + pose proof (proj2 (proj2 (proj2 Ha)) gate (or_introl eq_refl) eq_refl) as Hb. discriminate.
    + change (Nat.eqb (S v) (S w) = true) in Hp. apply Nat.eqb_eq in Hp. injection Hp as ->.
      now constructor.
    + discriminate.
Qed.
Theorem shape_exact n t : denotes (spec n) source t <-> shape n t.
Proof.
  split.
  - induction t using rev_ind; [intro; constructor|].
    rewrite denotes_snoc. intros [Ht [Ha Hp]]. now apply shape_step; auto.
  - intro H. destruct H; auto using denotes_nil,accept_call,accept_completion,accept_final.
Qed.
Lemma no_overlap n : ~ need_early (spec n) source root.
Proof.
  intros (t & e & H & [Ho Hs]). apply denotes_snoc in H as [Ht [Ha Hp]].
  apply shape_exact in Ht. destruct Ht.
  - destruct Ho as [[] _].
  - destruct (proj1 (letters n e) (proj1 Ha)) as [w [Hw [-> | [-> | ->]]]].
    + apply (proj1 (proj2 Ha)); now left.
    + discriminate.
    + pose proof (proj2 (proj2 (proj2 Ha)) gate (or_introl eq_refl) eq_refl) as Hb. discriminate.
  - apply (proj2 Ho); right; now left.
  - apply (proj2 Ho); right; now left.
Qed.
Theorem waiting_is_safe n : 0<n -> mode (spec n) source root = Await.
Proof.
  intro Hn. unfold mode. assert (He : has_end (spec n) root = true).
  { apply existsb_exists. exists (finish_call 0). split; [apply letters; exists 0; auto|reflexivity]. }
  rewrite He. destruct (bypass _ _ _ _) eqn:E; [|reflexivity].
  apply bypass_exact in E. exfalso; exact (no_overlap E).
Qed.
Theorem separates n : separated (spec n) source sent (seq 0 n).
Proof.
  split.
  - intros v H. apply accept_call. apply in_seq in H; lia.
  - intros v w Hv Hw Hne. apply in_seq in Hv,Hw. exists (finish_call v).
    assert (E : admitted (spec n) source (sent v) (finish_call v) = true).
    { apply admitted_exact; [apply accept_call|apply accept_completion]; lia. }
    rewrite E. intro H. symmetry in H.
    apply (admitted_exact _ (accept_call (n:=n) (v:=w) ltac:(lia))) in H.
    apply denotes_snoc in H as [_ [Ha _]]. apply Hne. symmetry. now apply (only_reply (n:=n)); auto; lia.
Qed.
Theorem hidden_bound n l f :
  realizes (spec n) source l f -> boundary (types l root) = Await ->
  n <= length (private_range l sent (seq 0 n)).
Proof.
  intros H Hw. pose proof (await_state_bound H (separates n) (seq_NoDup _ _) Hw) as Hb.
  now rewrite length_seq in Hb.
Qed.
End Echo.
