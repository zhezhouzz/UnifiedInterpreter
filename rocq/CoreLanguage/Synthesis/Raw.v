From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Execution Controller.
Import ListNotations.
Set Implicit Arguments.

(* 仅以公理为输入。执行规范不提供源程序与分支顺序。 *)
Module Raw.
Definition permit A t := enabled A (fun q => meaning q t).
Definition menu A t := filter (permit A t) (alphabet A).
Lemma permit_exact A t e : legal A t -> (permit A t e = true <-> legal A (t ++ [e])).
Proof. intro H. unfold permit; rewrite requirements_exact,legal_snoc; tauto. Qed.
Lemma menu_exact A t e : legal A t -> (In e (menu A t) <-> legal A (t ++ [e])).
Proof.
  intro H. unfold menu. rewrite filter_In,permit_exact by assumption.
  split; [tauto|]. intro He. split; [apply legal_snoc in He as [_ [Hm _]]; assumption|assumption].
Qed.
Lemma prefix A t v : legal A (t ++ v) -> legal A t.
Proof.
  induction v using rev_ind; [now rewrite app_nil_r|].
  rewrite app_assoc,legal_snoc. tauto.
Qed.
Fixpoint explore A n t :=
  t :: match n with
       | 0 => []
       | S k => flat_map (fun e => explore A k (t++[e])) (menu A t)
       end.
Definition bound A := length (alphabet A).
Definition histories A := explore A (bound A) [].
Lemma explore_sound A n t u : legal A t -> In u (explore A n t) -> legal A u.
Proof.
  revert t. induction n; intros t Ht; cbn [explore]; [intros [<-|[]]; auto|].
  intros [<-|H]; [assumption|]. apply in_flat_map in H as [e [He Hv]].
  apply (IHn _ (proj1 (menu_exact e Ht) He) Hv).
Qed.
Lemma explore_covers A n t u :
  legal A (t++u) -> length u <= n -> In (t++u) (explore A n t).
Proof.
  revert t u. induction n; intros t [|e es] H Hlen; cbn [length] in Hlen; try lia;
    try (rewrite app_nil_r; now left).
  cbn [explore]. right. apply in_flat_map. exists e.
  replace (t++e::es) with ((t++[e])++es) in * by (rewrite <- app_assoc; reflexivity).
  split; [|apply IHn; [exact H|lia]].
  pose proof (prefix _ _ H) as Hp. apply menu_exact; [apply legal_snoc in Hp; tauto|exact Hp].
Qed.
Theorem histories_exact A t : In t (histories A) <-> legal A t.
Proof.
  split; [apply explore_sound,empty_legal|]. intro H.
  change (In ([]++t) (explore A (length (alphabet A)) [])).
  apply explore_covers; [assumption|now apply legal_bound].
Qed.
Definition edge := (word * event)%type.
Definition edges A := flat_map (fun t => map (pair t) (menu A t)) (histories A).
Lemma edges_exact A t e : In (t,e) (edges A) <-> legal A (t++[e]).
Proof.
  unfold edges. rewrite in_flat_map. split.
  - intros [u [Hu Hin]]. apply in_map_iff in Hin as [a [E Ha]].
    injection E as -> ->. apply histories_exact in Hu. now apply (menu_exact e Hu).
  - intro H. pose proof (proj1 (proj1 (legal_snoc _ _ _) H)) as Hu.
    exists t; split; [now apply histories_exact|apply in_map; now apply menu_exact].
Qed.
Fixpoint reference {X} A (pi : policy X) n s t : output :=
  match n with
  | 0 => (Expired,[])
  | S k =>
    match pi s (menu A t) with
    | Stop => (Stopped,[])
    | Block => (Blocked,[])
    | Pick e u => if permit A t e then emit e (reference A pi k u (t++[e]))
                  else (Rejected e,[])
    end
  end.
Theorem reference_sound {X} A (pi : policy X) n s t :
  legal A t -> legal A (t ++ snd (reference A pi n s t)).
Proof.
  revert s t. induction n; intros s t H; cbn [reference]; [now rewrite app_nil_r|].
  destruct (pi s _) as [| |e u]; try now rewrite app_nil_r.
  destruct (permit _ _ _) eqn:E; [|now rewrite app_nil_r].
  cbn [snd emit]. specialize (IHn u _ (proj1 (permit_exact e H) E)).
  now rewrite <- app_assoc in IHn.
Qed.
Lemma replay A t u : legal A (t++u) ->
  reference A script (S (length u)) u t = (Stopped,u).
Proof.
  revert t. induction u as [|e es IH]; [reflexivity|]. intros t H.
  replace (t++e::es) with ((t++[e])++es) in H by (rewrite <- app_assoc;reflexivity).
  pose proof (prefix _ _ H) as He. pose proof (proj1 (proj1 (legal_snoc _ _ _) He)) as Ht.
  change ((if permit A t e
           then emit e (reference A script (S (length es)) es (t++[e]))
           else (Rejected e,[])) = (Stopped,e::es)).
  now rewrite (proj2 (permit_exact e Ht) He), (IH _ H).
Qed.
Theorem replay_exact A t :
  reference A script (S (length t)) t [] = (Stopped,t) <-> legal A t.
Proof.
  split; [intro H|intro H; exact (@replay A [] t H)].
  pose proof (reference_sound script (S (length t)) t (empty_legal A)) as He.
  change (legal A ([]++snd (reference A script (S (length t)) t []))) in He. now rewrite H in He.
Qed.
End Raw.
