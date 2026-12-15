From Stdlib Require Import List Bool PeanoNat.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Handler.
Import ListNotations.
Set Implicit Arguments.

Inductive decision (S : Type) := Stop | Block | Pick (e : event) (next : S).
Arguments Stop {S}.
Arguments Block {S}.
Arguments Pick {S} _ _.
Definition policy S := S -> list event -> decision S.
Inductive status := Stopped | Blocked | Rejected (e : event) | Fault (e : event) | Expired.
Definition output := (status * list event)%type.
Definition emit e (r : output) : output := (fst r,e :: snd r).
Definition available {X} (x : option X) := match x with None => false | Some _ => true end.
Definition inspector d := bank -> fibers d -> event -> option bank.
Definition candidates {d} events (test : inspector d) m fs :=
  filter (fun e => available (test m fs e)) events.
Definition enabled_events c {d} m (fs : fibers d) :=
  candidates (alphabet_of c) (probe c) m fs.

(* 候选列表只来自寄存器和请求头。迹仅出现在返回值中。 *)
Definition sender d := fibers d -> event -> option (fibers d).
Fixpoint interpret {S d} events (send : sender d) (test : inspector d)
    (pi : policy S) fuel s m (fs : fibers d) : output :=
  match fuel with
  | 0 => (Expired,[])
  | Datatypes.S n =>
      match pi s (candidates events test m fs) with
      | Stop => (Stopped,[])
      | Block => (Blocked,[])
      | Pick e s' =>
          match test m fs e with
          | None => (Rejected e,[])
          | Some m' =>
              match send fs e with
              | None => (Fault e,[])
              | Some fs' => emit e (interpret events send test pi n s' m' fs')
              end
          end
      end
  end.
Definition run {S d} (c : circuit) (pi : policy S) n s m (fs : fibers d) :=
  interpret (alphabet_of c) commit (probe c) pi n s m fs.
Definition machine {S} A p d (pi : policy S) n s :=
  let c := compile A in run c pi n s (initial c) (start d p).
Definition execute {S} A p (pi : policy S) n s := machine A p (interface A p) pi n s.

(* 规范解释器每步重新查询整个历史。策略也可以要求词表以外的动作。 *)
Definition menu A p t := filter (admitted A p t) (alphabet A).
Fixpoint reference {S} A p (pi : policy S) fuel s t : output :=
  match fuel with
  | 0 => (Expired,[])
  | Datatypes.S n =>
      match pi s (menu A p t) with
      | Stop => (Stopped,[])
      | Block => (Blocked,[])
      | Pick e s' =>
          if admitted A p t e
          then emit e (reference A p pi n s' (t ++ [e]))
          else (Rejected e,[])
      end
  end.
Lemma menu_exact A p d t fs :
  valid A p d -> synchronized p d t fs -> denotes A p t ->
  enabled_events (compile A) (image A t) fs = menu A p t.
Proof.
  intros Hd Hs Ht. unfold enabled_events,candidates,menu. cbn [compile alphabet_of].
  apply filter_ext. intro e. rewrite (probe_exact e Hd Hs Ht). now destruct (admitted A p t e).
Qed.
Theorem run_exact {S} A p d (pi : policy S) n s t fs :
  valid A p d -> synchronized p d t fs -> denotes A p t ->
  run (compile A) pi n s (image A t) fs = reference A p pi n s t.
Proof.
  intro Hd. revert s t fs. induction n; intros s t fs Hs Ht; [reflexivity|].
  unfold run; cbn [interpret reference].
  pose proof (menu_exact Hd Hs Ht) as Hm. unfold enabled_events in Hm. rewrite Hm.
  destruct (pi s (menu A p t)) as [| |e s']; try reflexivity.
  rewrite (probe_exact e Hd Hs Ht). destruct (admitted A p t e) eqn:He; [|reflexivity].
  apply (admitted_exact e Ht) in He. destruct (commit_ok e Hd Hs He) as [fs' [Hc Hfs]].
  rewrite Hc. f_equal. now apply IHn.
Qed.
Theorem execute_exact {S} A p (pi : policy S) n s :
  execute A p pi n s = reference A p pi n s [].
Proof. apply run_exact; auto using derived_valid, start_valid, denotes_nil. Qed.

Theorem reference_sound {S} A p (pi : policy S) n s t : denotes A p t ->
  denotes A p (t ++ snd (reference A p pi n s t)) /\
  (forall e, fst (reference A p pi n s t) <> Fault e).
Proof.
  revert s t. induction n; intros s t Ht; cbn [reference].
  - rewrite app_nil_r. split; [assumption|discriminate].
  - destruct (pi s _) as [| |e s']; try (rewrite app_nil_r; split; [assumption|discriminate]).
    destruct (admitted A p t e) eqn:He; [|rewrite app_nil_r; split; [assumption|discriminate]].
    specialize (IHn s' _ (proj1 (admitted_exact e Ht) He)).
    rewrite <- app_assoc in IHn. exact IHn.
Qed.
Theorem all_prefixes_sound {S} A p (pi : policy S) n s :
  denotes A p (snd (execute A p pi n s)) /\
  (forall e, fst (execute A p pi n s) <> Fault e).
Proof. rewrite execute_exact. apply (reference_sound pi n s (denotes_nil A p)). Qed.

Definition script : policy (list event) :=
  fun xs _ => match xs with [] => Stop | e :: es => Pick e es end.
Definition first_enabled : policy unit :=
  fun _ xs => match xs with [] => Block | e :: _ => Pick e tt end.
Definition replay A p t := execute A p script (S (length t)) t.
Lemma reference_replay A p u t :
  denotes A p (u ++ t) -> reference A p script (S (length t)) t u = (Stopped,t).
Proof.
  revert u. induction t as [|e es IH]; intros u H; [reflexivity|].
  assert (He : denotes A p (u ++ [e])).
  { apply denotes_prefix with es; now rewrite <- app_assoc. }
  apply (proj2 (admitted_exact e (denotes_prefix _ _ H))) in He.
  change ((if admitted A p u e
           then emit e (reference A p script (S (length es)) es (u ++ [e]))
           else (Rejected e, [])) = (Stopped, e :: es)).
  rewrite He.
  rewrite IH by (now rewrite <- app_assoc).
  reflexivity.
Qed.
Theorem replay_iff A p t : replay A p t = (Stopped,t) <-> denotes A p t.
Proof.
  split.
  - intro E. pose proof (proj1 (all_prefixes_sound A p script (S (length t)) t)) as H.
    unfold replay in E; now rewrite E in H.
  - intro H. unfold replay. rewrite execute_exact. now apply reference_replay.
Qed.
Theorem synthesis A p t :
  replay A p t = (Stopped,t) <->
  legal A t /\ forall j, accepts (p j) (local_events j t).
Proof. rewrite replay_iff. unfold denotes. now rewrite follows_projection. Qed.
Corollary generates A p t :
  (exists (S : Type) (pi : policy S) n s, snd (execute A p pi n s) = t) <-> denotes A p t.
Proof.
  split.
  - intros (S & pi & n & s & <-). apply all_prefixes_sound.
  - intro H. exists (list event),script,(S (length t)),t.
    apply replay_iff in H. unfold replay in H. now rewrite H.
Qed.
