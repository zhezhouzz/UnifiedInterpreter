From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Schedule.
Import ListNotations.
Set Implicit Arguments.

(* 在“已经发起且尚未完成”的假设下作区间推断，不需要可达状态枚举。 *)
Definition interval := (nat * option nat)%type.
Definition inside (b : interval) v :=
  fst b <= v /\ match snd b with None => True | Some u => v <= u end.
Definition exact_value n : interval := (n,Some n).
Definition arbitrary : interval := (0,None).
Definition assume_open o q :=
  if query_dec q (Count (phase o true)) then exact_value 0
  else if query_dec q (Count (phase o false)) then (1,None)
  else arbitrary.
Lemma assume_open_sound o t q : outstanding o t -> inside (assume_open o q) (meaning q t).
Proof.
  intros [Hi Ho]. unfold assume_open.
  destruct (query_dec _ _) as [->|].
  - rewrite <- count_positive in Ho. unfold inside,exact_value; cbn [fst snd]. lia.
  - destruct (query_dec _ _) as [->|].
    + split; [now apply count_positive|exact I].
    + split; [apply Nat.le_0_l|exact I].
Qed.
Definition plus_range (l r : interval) : interval :=
  (fst l + fst r,match snd l,snd r with Some x,Some y => Some (x+y) | _,_ => None end).
Definition minus_range (l r : interval) : interval :=
  (match snd r with None => 0 | Some y => fst l - y end,
   option_map (fun x => x - fst r) (snd l)).
Fixpoint bounds o x :=
  match x with
  | Lit n => exact_value n
  | Get q => assume_open o q
  | Plus x y => plus_range (bounds o x) (bounds o y)
  | Minus x y => minus_range (bounds o x) (bounds o y)
  end.
Lemma bounds_sound o t x : outstanding o t ->
  inside (bounds o x) (eval (fun q => meaning q t) x).
Proof.
  intro H. induction x; cbn [bounds eval].
  1: split; apply Nat.le_refl.
  1: now apply assume_open_sound.
  all: destruct (bounds o x1) as [a [b|]], (bounds o x2) as [c [d|]];
       unfold inside,plus_range,minus_range in *; cbn [option_map fst snd] in *; intuition lia.
Qed.
Definition above (x y : interval) :=
  match snd y with Some v => v <? fst x | None => false end.
Definition below (x y : interval) :=
  match snd x with Some v => v <=? fst y | None => false end.
Definition precise (x y : interval) := below x y && below y x.
Fixpoint impossible_when o (positive : bool) f :=
  match f with
  | Eq x y =>
      let l := bounds o x in let r := bounds o y in
      if positive then above l r || above r l else precise l r
  | Le x y => if positive then above (bounds o x) (bounds o y)
              else below (bounds o x) (bounds o y)
  | And l r => if positive then impossible_when o true l || impossible_when o true r
               else impossible_when o false l && impossible_when o false r
  | Or l r => if positive then impossible_when o true l && impossible_when o true r
              else impossible_when o false l || impossible_when o false r
  | Neg g => impossible_when o (negb positive) g
  end.
Lemma above_sound x y v w : inside x v -> inside y w -> above x y = true -> w < v.
Proof.
  destruct x as [a [b|]],y as [c [d|]]; unfold inside,above; cbn [fst snd];
    try discriminate; rewrite Nat.ltb_lt; lia.
Qed.
Lemma below_sound x y v w : inside x v -> inside y w -> below x y = true -> v <= w.
Proof.
  destruct x as [a [b|]],y as [c [d|]]; unfold inside,below; cbn [fst snd];
    try discriminate; rewrite Nat.leb_le; lia.
Qed.
Lemma impossible_sound o t f polarity : outstanding o t ->
  impossible_when o polarity f = true -> holds (fun q => meaning q t) f <> polarity.
Proof.
  intros H. revert polarity. induction f; intros [] Ha; cbn [impossible_when holds] in *.
  1: { apply orb_true_iff in Ha. rewrite not_true_iff_false, Nat.eqb_neq.
       destruct Ha as [Ha|Ha].
       - pose proof (above_sound (bounds_sound l H) (bounds_sound r H) Ha). lia.
       - pose proof (above_sound (bounds_sound r H) (bounds_sound l H) Ha). lia. }
  1: { unfold precise in Ha. apply andb_true_iff in Ha as [Ha Hb].
       rewrite not_false_iff_true,Nat.eqb_eq. apply Nat.le_antisymm.
       - apply (below_sound (bounds_sound l H) (bounds_sound r H) Ha).
       - apply (below_sound (bounds_sound r H) (bounds_sound l H) Hb). }
  1: { rewrite not_true_iff_false,Nat.leb_gt.
       now apply (above_sound (bounds_sound l H) (bounds_sound r H)). }
  1: { rewrite not_false_iff_true,Nat.leb_le.
       now apply (below_sound (bounds_sound l H) (bounds_sound r H)). }
  all: try (specialize (IHf1 true) as Hp; specialize (IHf2 true) as Hq;
            specialize (IHf1 false) as Hr; specialize (IHf2 false) as Hs;
            rewrite ?andb_true_iff, ?orb_true_iff in Ha;
            destruct (holds _ f1), (holds _ f2); cbn; intuition discriminate).
  all: specialize (IHf _ Ha); destruct (holds _ f); cbn in *; congruence.
Qed.

Definition excludes A o e :=
  negb (starts_on (lane o) e) ||
  existsb (impossible_when o true) (requirements A e).
Definition independent_mode A o :=
  if has_end A o then if forallb (excludes A o) (alphabet A) then Await else Split
  else Atomic.
Definition structural A o :=
  Desc (choose (values_from [alphabet A] o)) (independent_mode A o).
Definition static_api A := map (fun o => (o,structural A o)) (sites A).
Definition static_types A := lookup (static_api A).
Lemma static_entry A o : In o (map owner (alphabet A)) -> static_types A o = structural A o.
Proof. intro H. apply lookup_map. now apply nodup_In. Qed.
Theorem structural_valid A p : valid A p (static_types A).
Proof.
  split.
  - intros o v [t H]. apply denotes_snoc in H as [_ [[Hin _] _]].
    rewrite static_entry by (apply in_map_iff; exists (issue o v); auto).
    apply choose_covers. unfold values_from. rewrite nodup_In. apply in_map_iff.
    exists (issue o v); split; [reflexivity|]. apply filter_In; split.
    + cbn. now rewrite app_nil_r.
    + now apply matches_phase.
  - intros o t e H [Ho Hs]. apply denotes_snoc in H as [Ht [Ha _]].
    rewrite static_entry by (eapply owner_in; [exact Ht|apply Ho]).
    cbn [structural boundary]. unfold independent_mode.
    destruct (has_end A o); [|discriminate].
    destruct (forallb _ _) eqn:E; [|discriminate].
    pose proof (proj1 (forallb_forall _ _) E e (proj1 Ha)) as Hbad.
    unfold excludes in Hbad. rewrite Hs in Hbad; cbn [negb orb] in Hbad.
    apply existsb_exists in Hbad as [f [Hin Hf]].
    apply requirements_exact in Ha. unfold enabled in Ha. destruct (in_dec _ _ _); [|discriminate].
    exfalso. apply (impossible_sound f Ho Hf). exact (proj1 (forallb_forall _ _) Ha f Hin).
Qed.

(* 预先按字母编译一次转移，避免逐步构造查询电路。 *)
Fixpoint choose_delta (xs : list (event * (bank -> option bank))) e :=
  match xs with
  | [] => fun _ : bank => None
  | (a,v)::rest => if event_dec a e then v else choose_delta rest e
  end.
Definition specialize_circuit A :=
  let c := compile A in
  let ds := map (fun e => (e,transition c e)) (alphabet A) in
  Circuit (alphabet A) (initial c) (choose_delta ds).
Lemma choose_delta_exact alphabet f e : In e alphabet ->
  choose_delta (map (fun x => (x,f x)) alphabet) e = f e.
Proof.
  induction alphabet as [|x xs IH]; [contradiction|]. cbn.
  destruct (event_dec x e) as [->|H]; [reflexivity|]. intros [E|Hin]; [congruence|auto].
Qed.
Lemma choose_delta_miss alphabet f e : ~In e alphabet ->
  choose_delta (map (fun x => (x,f x)) alphabet) e = (fun _ => None).
Proof.
  induction alphabet as [|x xs IH]; [reflexivity|].
  intro H; cbn. destruct (event_dec x e) as [->|]; [exfalso; apply H; now left|].
  apply IH; intro Hx; apply H; now right.
Qed.
Lemma specialized_exact A e :
  transition (specialize_circuit A) e = transition (compile A) e.
Proof.
  unfold specialize_circuit; cbn [transition]. destruct (in_dec event_dec e (alphabet A)) as [Hin|Hout].
  - now apply choose_delta_exact.
  - rewrite choose_delta_miss by assumption. unfold compile; cbn [transition].
    now destruct (in_dec event_dec e (alphabet A)).
Qed.
Definition streaming {S} A p (pi : policy S) n s :=
  let c := specialize_circuit A in
  run c pi n s (initial c) (start (static_types A) p).
Lemma run_specialized {S d} A (pi : policy S) n s m (fs : fibers d) :
  run (specialize_circuit A) pi n s m fs = run (compile A) pi n s m fs.
Proof.
  assert (Hp : forall m (gs : fibers d) e,
      probe (specialize_circuit A) m gs e = probe (compile A) m gs e)
    by (intros; unfold probe; now rewrite specialized_exact).
  unfold run. revert s m fs; induction n; intros s m fs; [reflexivity|].
  cbn [interpret].
  assert (Hmenu : candidates (alphabet A) (probe (specialize_circuit A)) m fs =
                  candidates (alphabet A) (probe (compile A)) m fs).
  { unfold candidates. apply filter_ext. intro e. now rewrite Hp. }
  change (alphabet_of (specialize_circuit A)) with (alphabet A).
  change (alphabet_of (compile A)) with (alphabet A) in *.
  rewrite Hmenu. destruct (pi s _) as [| |e s']; try reflexivity.
  rewrite Hp. destruct (probe _ _ _ _), (commit fs e); try reflexivity. f_equal; now apply IHn.
Qed.
Theorem streaming_exact {S} A p (pi : policy S) n s :
  streaming A p pi n s = reference A p pi n s [].
Proof.
  unfold streaming. rewrite run_specialized. apply run_exact;
    auto using structural_valid, start_valid, denotes_nil.
Qed.
Theorem streaming_language A p t :
  streaming A p script (S (length t)) t = (Stopped,t) <-> denotes A p t.
Proof. rewrite streaming_exact, <- execute_exact. apply replay_iff. Qed.
