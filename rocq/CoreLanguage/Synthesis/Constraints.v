From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Partition.
Import ListNotations.
Set Implicit Arguments.

Module Constraints.
Import Coloring.
(* 前件是两个前缀被赋予同一编号。结论为空表示它们必须分开。 *)
Record clause := Rule { left_word : word; right_word : word; target : option (word * word) }.
Definition entails (c : memory) r :=
  c (left_word r) = c (right_word r) ->
  match target r with None => False | Some (a,b) => c a = c b end.
Definition satisfies c rs := forall r, In r rs -> entails c r.
Record fact := Fact { past : word; heads : option bank; options : list event }.
Definition info A p l t := Fact t (visible l p t) (menu A p t).
Definition compare_rows x y : list clause :=
  if response_dec (heads x) (heads y) then
    if word_dec (options x) (options y)
    then map (fun e => Rule (past x) (past y) (Some (past x ++ [e],past y ++ [e]))) (options x)
    else [Rule (past x) (past y) None]
  else [].
Definition relate facts :=
  flat_map (fun x => flat_map (compare_rows x) facts) facts.
Definition extract_constraints A p l :=
  relate (map (info A p l) (domain A p)).
Lemma same_menu A p t u :
  menu A p t = menu A p u <-> forall e, admitted A p t e = admitted A p u e.
Proof.
  split; [|intro E; apply filter_ext; assumption]. intros E e.
  assert (H : admitted A p t e = true <-> admitted A p u e = true).
  { now rewrite <- !menu_member,E. }
  destruct (admitted A p t e), (admitted A p u e); intuition discriminate.
Qed.
Lemma pair_exact c x y :
  satisfies c (compare_rows x y) <->
  (c (past x) = c (past y) -> heads x = heads y ->
    options x = options y /\
    forall e, In e (options x) -> c (past x ++ [e]) = c (past y ++ [e])).
Proof.
  unfold compare_rows,satisfies,entails.
  destruct (response_dec _ _) as [H|H]; [|split; [intros; congruence|intros _ r Hr; contradiction]].
  destruct (word_dec _ _) as [E|E].
  - split.
    + intros Ha He _; split; [exact E|]. intros e Hev.
      apply (Ha _ (in_map _ _ _ Hev)); assumption.
    + intros Ha r Hr. apply in_map_iff in Hr as [e [<- Hin]].
      cbn. intros He; apply (proj2 (Ha He H)); assumption.
  - split.
    + intros Ha He _. exfalso; exact (Ha _ (or_introl eq_refl) He).
    + intros Ha r [<-|[]] He. apply E; exact (proj1 (Ha He H)).
Qed.
Lemma relates_exact c facts : satisfies c (relate facts) <->
  forall x y, In x facts -> In y facts -> satisfies c (compare_rows x y).
Proof.
  unfold satisfies,relate. split.
  - intros H x y Hx Hy r Hr. apply H,in_flat_map. exists x. split; [assumption|].
    apply in_flat_map. exists y; auto.
  - intros H r Hr. apply in_flat_map in Hr as [x [Hx Hr]].
    apply in_flat_map in Hr as [y [Hy Hr]]. apply (H x y Hx Hy); assumption.
Qed.
Theorem exact A p l c :
  satisfies c (extract_constraints A p l) <-> Coloring.closed A p l c.
Proof.
  unfold extract_constraints. rewrite relates_exact,closed_iff. split.
  - intros H t u Ht Hu E V e. apply domain_exact in Ht,Hu.
    specialize (H _ _ (in_map _ _ _ Ht) (in_map _ _ _ Hu)).
    destruct (proj1 (pair_exact _ _ _) H E V) as [He Hn].
    split; [exact (proj1 (same_menu _ _ _ _) He e)|].
    intro Hx. apply Hn. now apply menu_member.
  - intros H x y Hx Hy. apply in_map_iff in Hx as [t [<- Ht]].
    apply in_map_iff in Hy as [u [<- Hu]]. apply domain_exact in Ht,Hu.
    apply pair_exact. cbn [info past heads options]. intros E V.
    specialize (H _ _ Ht Hu E V). split.
    + apply same_menu; intro e; apply H.
    + intros e He. apply H. now apply menu_member.
Qed.
Definition accepts_all A p l :=
  forallb (fun t => available (local l p t)) (domain A p).
Lemma accepts_exact A p l : accepts_all A p l = true <-> delivers_all A p l.
Proof.
  unfold accepts_all. rewrite forallb_forall. split.
  - intros H t Ht. specialize (H _ (proj2 (domain_exact _ _ _) Ht)).
    destruct (local l p t); [eauto|discriminate].
  - intros H t Ht. destruct (H _ (proj1 (domain_exact _ _ _) Ht)) as [fs E]. now rewrite E.
Qed.

(* 只在两个前件和必要的后件都已经赋值时排除分支。 *)
Definition assignment := list (word * nat).
Fixpoint find_color (xs : assignment) (u : word) :=
  match xs with
  | [] => None
  | (t,i)::ys => if word_dec u t then Some i else find_color ys u
  end.
Definition extends (c : memory) xs := forall u i, find_color xs u = Some i -> c u = i.
Definition read xs t := match find_color xs t with Some i => i | None => 0 end.
Definition compatible_pair xs (q : word * word) :=
  match find_color xs (fst q), find_color xs (snd q) with
  | Some i, Some j => Nat.eqb i j
  | _,_ => true
  end.
Definition possible_clause xs r :=
  match find_color xs (left_word r),find_color xs (right_word r) with
  | Some i, Some j =>
      if Nat.eqb i j then
        match target r with None => false | Some q => compatible_pair xs q end
      else true
  | _,_ => true
  end.
Lemma extend_possible c xs rs :
  extends c xs -> satisfies c rs -> forallb (possible_clause xs) rs = true.
Proof.
  intros H Hc. apply forallb_forall; intros r Hr. specialize (Hc _ Hr).
  unfold possible_clause. destruct (find_color _ _) as [i|] eqn:Ei; [|reflexivity].
  destruct (find_color xs (right_word r)) as [j|] eqn:Ej; [|reflexivity].
  destruct (Nat.eqb_spec i j) as [->|]; [|reflexivity].
  unfold entails in Hc. specialize (Hc (eq_trans (H _ _ Ei) (eq_sym (H _ _ Ej)))).
  destruct (target r) as [[a b]|]; [|contradiction]. unfold compatible_pair. cbn [fst snd].
  destruct (find_color xs a) as [v|] eqn:Ev; [|reflexivity].
  destruct (find_color xs b) as [w|] eqn:Ew; [|reflexivity].
  apply Nat.eqb_eq. rewrite <- (H _ _ Ev),<- (H _ _ Ew); exact Hc.
Qed.
Definition check_clause (c : memory) r :=
  if Nat.eqb (c (left_word r)) (c (right_word r))
  then match target r with None => false | Some (a,b) => Nat.eqb (c a) (c b) end
  else true.
Lemma check_iff c rs : forallb (check_clause c) rs = true <-> satisfies c rs.
Proof.
  assert (H : forall r, check_clause c r = true <-> entails c r).
  { intro r. unfold check_clause,entails. destruct (Nat.eqb_spec (c (left_word r)) (c (right_word r)));
    destruct (target r) as [[a b]|]; try rewrite Nat.eqb_eq; intuition discriminate. }
  unfold satisfies. rewrite forallb_forall. now setoid_rewrite H.
Qed.
End Constraints.
