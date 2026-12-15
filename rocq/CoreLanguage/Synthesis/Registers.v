From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Past.
Import ListNotations.
Set Implicit Arguments.

(* 每个不同的查询只分配一个自然数。快照保留子查询的更新依赖。 *)
Fixpoint deps (q : query) : list query :=
  q :: match q with Before _ c => deps c | _ => [] end.
Fixpoint reads (x : expr) : list query :=
  match x with
  | Lit _ => []
  | Get q => deps q
  | Plus l r | Minus l r => reads l ++ reads r
  end.
Fixpoint inputs (f : formula) : list query :=
  match f with
  | Eq l r | Le l r => reads l ++ reads r
  | And p q | Or p q => inputs p ++ inputs q
  | Neg p => inputs p
  end.
Definition fields (A : theory) : list query :=
  nodup query_dec (flat_map (fun e => flat_map inputs (requirements A e)) (alphabet A)).

Definition closed (xs : list query) := forall q, In q xs -> incl (deps q) xs.
Lemma closed_join xs ys : closed xs -> closed ys -> closed (xs ++ ys).
Proof.
  intros L R q H. apply in_app_or in H. intros x Hx. apply in_or_app.
  destruct H as [H|H]; [left; apply (L q H)|right; apply (R q H)]; exact Hx.
Qed.
Lemma closed_deps q : closed (deps q).
Proof.
  induction q; cbn [deps]; intros x [<-|Hin]; try apply incl_refl; try contradiction.
  intros a Ha. right. apply (IHq x Hin); exact Ha.
Qed.
Lemma closed_reads x : closed (reads x).
Proof.
  induction x; cbn [reads]; [intros q H; contradiction|apply closed_deps | |];
    now apply closed_join.
Qed.
Lemma closed_inputs f : closed (inputs f).
Proof.
  induction f; cbn [inputs]; auto; apply closed_join; auto using closed_reads.
Qed.
Lemma closed_flat {X} (f : X -> list query) (xs : list X) :
  (forall x, closed (f x)) -> closed (flat_map f xs).
Proof.
  intros H. induction xs; cbn; [intros q Hq; contradiction|now apply closed_join].
Qed.
Lemma closed_fields A : closed (fields A).
Proof.
  unfold fields. intros q Hq x Hx. apply nodup_In in Hq. apply nodup_In.
  eapply closed_flat; [|exact Hq|exact Hx]. intros e; apply closed_flat,closed_inputs.
Qed.
Lemma fields_cover A e f : In e (alphabet A) -> In f (requirements A e) ->
  incl (inputs f) (fields A).
Proof.
  intros He Hf q Hq. apply nodup_In, in_flat_map. exists e; split; [assumption|].
  apply in_flat_map; now exists f.
Qed.

(* 编译时确定索引，执行时保存的状态只有寄存器值。 *)
Definition bank := list nat.
Definition snapshot (keys : list query) (t : list event) :=
  map (fun q => meaning q t) keys.
Fixpoint offset (keys : list query) (x : query) : nat :=
  match keys with
  | [] => 0
  | k :: ks => if query_dec k x then 0 else S (offset ks x)
  end.
Definition fetch (keys : list query) (x : query) : bank -> option nat :=
  let i := offset keys x in fun m => nth_error m i.
Lemma fetch_exact keys x t : In x keys ->
  fetch keys x (snapshot keys t) = Some (meaning x t).
Proof.
  unfold fetch, snapshot. induction keys as [|a ks IH]; [contradiction|].
  cbn [offset map]. destruct (query_dec a x) as [-> | H]; [reflexivity|].
  intros [He|Hin]; [contradiction|]. now apply IH.
Qed.

Definition combine {X Y Z} (f : X -> Y -> Z) (a : bank -> option X)
    (b : bank -> option Y) : bank -> option Z :=
  fun m => match a m, b m with Some u, Some v => Some (f u v) | _,_ => None end.
Fixpoint arithmetic keys (x : expr) : bank -> option nat :=
  match x with
  | Lit n => fun _ => Some n
  | Get q => fetch keys q
  | Plus l r => combine Nat.add (arithmetic keys l) (arithmetic keys r)
  | Minus l r => combine Nat.sub (arithmetic keys l) (arithmetic keys r)
  end.
Fixpoint guard keys (f : formula) : bank -> option bool :=
  match f with
  | Eq l r => combine Nat.eqb (arithmetic keys l) (arithmetic keys r)
  | Le l r => combine Nat.leb (arithmetic keys l) (arithmetic keys r)
  | And l r => combine andb (guard keys l) (guard keys r)
  | Or l r => combine orb (guard keys l) (guard keys r)
  | Neg p => let g := guard keys p in fun m => option_map negb (g m)
  end.
Definition conjunction keys (fs : list formula) : bank -> option bool :=
  fold_right (fun f g => combine andb (guard keys f) g) (fun _ => Some true) fs.

Lemma split_incl {X} (l r xs : list X) :
  incl (l ++ r) xs -> incl l xs /\ incl r xs.
Proof. intros H; split; intros a Ha; apply H,in_or_app; auto. Qed.
Lemma arithmetic_exact keys x t : incl (reads x) keys ->
  arithmetic keys x (snapshot keys t) = Some (eval (fun q => meaning q t) x).
Proof.
  induction x; cbn [reads arithmetic eval]; intros H; [reflexivity| | |].
  - apply fetch_exact, H. destruct q; now left.
  - apply split_incl in H as [L R]. unfold combine. now rewrite IHx1, IHx2.
  - apply split_incl in H as [L R]. unfold combine. now rewrite IHx1, IHx2.
Qed.
Lemma guard_exact keys f t : incl (inputs f) keys ->
  guard keys f (snapshot keys t) = Some (holds (fun q => meaning q t) f).
Proof.
  induction f; cbn [inputs guard holds]; intro H;
    [| | | | now rewrite IHf].
  all: apply split_incl in H as [L R]; unfold combine.
  1,2: now rewrite !arithmetic_exact.
  all: now rewrite IHf1, IHf2.
Qed.
Lemma conjunction_exact keys fs t :
  (forall f, In f fs -> incl (inputs f) keys) ->
  conjunction keys fs (snapshot keys t) = Some (forallb (holds (fun q => meaning q t)) fs).
Proof.
  unfold conjunction; induction fs as [|f fs IH]; [reflexivity|].
  intro H; cbn [fold_right forallb]. unfold combine at 1.
  rewrite guard_exact by (apply H; now left).
  rewrite IH by (intros; apply H; now right). reflexivity.
Qed.

Lemma cut_snoc p t e :
  cut p (t ++ [e]) = if matches p e then Some t else cut p t.
Proof.
  induction t as [|x xs IH]; cbn [app cut].
  - reflexivity.
  - rewrite IH. now destruct (matches p e).
Qed.
Definition update keys (e : event) (q : query) : bank -> option nat :=
  match q with
  | Count p => if matches p e then let rd := fetch keys q in fun m => option_map S (rd m)
               else fetch keys q
  | Latest p _ => if matches p e then fun _ => Some (payload e) else fetch keys q
  | Before p x => if matches p e then fetch keys x else fetch keys q
  end.
Lemma update_exact keys e t q : closed keys -> In q keys ->
  update keys e q (snapshot keys t) = Some (meaning q (t ++ [e])).
Proof.
  intros Hc Hq. destruct q as [p|p n|p c]; cbn [update meaning].
  - rewrite filter_app, length_app. cbn [filter]. destruct (matches p e);
      rewrite fetch_exact by assumption; cbn [meaning option_map length]; f_equal; lia.
  - rewrite filter_app, map_app. cbn [filter]. destruct (matches p e).
    + cbn [map]. now rewrite last_last.
    + cbn [map]. rewrite app_nil_r. now apply fetch_exact.
  - rewrite cut_snoc. destruct (matches p e).
    + apply fetch_exact. apply (Hc _ Hq). right. destruct c; now left.
    + now apply fetch_exact.
Qed.
Definition transfer keys e : bank -> option bank :=
  fold_right (fun q rest => combine (@cons nat) (update keys e q) rest)
    (fun _ => Some []) keys.
Lemma transfer_exact keys t e : closed keys ->
  transfer keys e (snapshot keys t) = Some (snapshot keys (t ++ [e])).
Proof.
  intro Hc. unfold transfer, snapshot at 2. generalize (incl_refl keys).
  generalize keys at 1 4 6 as xs. induction xs as [|q xs IH]; [reflexivity|].
  intro H; cbn [fold_right map]. unfold combine at 1.
  rewrite update_exact by (auto; apply H; now left).
  rewrite IH by (intros a Ha; apply H; now right). reflexivity.
Qed.

Record circuit := Circuit {
  alphabet_of : list event;
  initial : bank;
  transition : event -> bank -> option bank
}.
Definition compile (A : theory) :=
  let keys := fields A in
  Circuit (alphabet A) (snapshot keys [])
    (fun e =>
       if in_dec event_dec e (alphabet A) then
         let probe := conjunction keys (requirements A e) in
         let delta := transfer keys e in
         fun m => match probe m with Some true => delta m | _ => None end
       else fun _ => None).
Definition image A := snapshot (fields A).
Theorem transition_exact A t e :
  transition (compile A) e (image A t) =
    if enabled A (fun q => meaning q t) e then Some (image A (t ++ [e])) else None.
Proof.
  unfold compile, enabled, image; cbn [transition].
  destruct (in_dec event_dec e (alphabet A)) as [He|]; [|reflexivity].
  rewrite conjunction_exact by (intros; eapply fields_cover; eassumption).
  destruct (forallb _ _); [apply transfer_exact, closed_fields|reflexivity].
Qed.
Theorem transition_iff A t e m : legal A t ->
  (transition (compile A) e (image A t) = Some m <->
   legal A (t ++ [e]) /\ m = image A (t ++ [e])).
Proof.
  intros H. rewrite transition_exact, legal_snoc, <- requirements_exact.
  destruct (enabled A (fun q => meaning q t) e) eqn:E.
  - split.
    + intros Hm. injection Hm as <-. auto.
    + intros [_ ->]. reflexivity.
  - intros. split; [discriminate|]. intros [[_ Hbad] _]. discriminate.
Qed.
Theorem bank_width A t : length (image A t) = length (fields A).
Proof. apply length_map. Qed.
Theorem fields_unique A : NoDup (fields A).
Proof. apply NoDup_nodup. Qed.
