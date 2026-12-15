From Stdlib Require Import List Bool PeanoNat.
From UnifiedInterpreter.Base Require Import Free.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Interface.
Import ListNotations.
Set Implicit Arguments.

Definition reply (f : format) : Type :=
  match f with
  | Silent => Empty_set
  | Constant _ => unit
  | Dynamic x y xs => {v : nat | In v (x :: y :: xs)}
  end.
Definition decode (f : format) : reply f -> nat :=
  match f as f' return reply f' -> nat with
  | Silent => fun z => match z with end
  | Constant v => fun _ => v
  | Dynamic _ _ _ => fun r => proj1_sig r
  end.
Definition encode (f : format) (v : nat) : option (reply f) :=
  match f as f' return option (reply f') with
  | Silent => None
  | Constant x => if Nat.eqb x v then Some tt else None
  | Dynamic x y rest =>
      match in_dec Nat.eq_dec v (x::y::rest) with
      | left h => Some (exist _ v h)
      | right _ => None
      end
  end.
Lemma codec f v :
  covers f v -> exists r, encode f v = Some r /\ decode f r = v.
Proof.
  destruct f as [|x|x y rest]; cbn [covers encode]; intro H; [contradiction| |].
  - subst; rewrite Nat.eqb_refl. now exists tt.
  - destruct (in_dec Nat.eq_dec v (x::y::rest)) as [h|h]; [|contradiction].
    eexists; split; reflexivity.
Qed.
Lemma represented f (r : reply f) : In (decode f r) (tokens f).
Proof.
  destruct f; cbn [reply] in r; [destruct r|now left|exact (proj2_sig r)].
Qed.

(* 请求类型由编译得到的描述表索引。每次动态调用的参数是位置，回复由表确定。 *)
Inductive request (d : signature) : Type -> Type :=
| Ask (o : slot) : request d (reply (form (d o))).
Arguments Ask {d} _.
Definition branch d := computation (request d) unit.
Fixpoint translate d j (c : code) : branch d :=
  match c with
  | Halt => Free.Return tt
  | Invoke i k =>
      let o := Slot j i in
      Trigger (Ask o) (fun r => translate d j (k (decode (form (d o)) r)))
  end.
Inductive fiber d :=
| Ready (body : branch d)
| Parked (wait_for : slot) (continue : unit -> branch d).
Arguments Ready {d} _.
Arguments Parked {d} _ _.
Definition fibers d := nat -> fiber d.
Definition start d (p : program) : fibers d := fun j => Ready (translate d j (p j)).

(* 探测只读取请求头。函数体没有调用续体的权限。 *)
Definition location_of {d X} (r : request d X) : nat :=
  match r with Ask o => site o end.
Definition head_of {d} (f : fiber d) :=
  match f with
  | Ready (Trigger r _) => Some (location_of r)
  | _ => None
  end.
Lemma translate_head d j c :
  head_of (Ready (translate d j c)) = position c.
Proof. destruct c; reflexivity. Qed.
Definition active (h : option nat) i :=
  match h with Some k => Nat.eqb k i | None => false end.
Definition submitted {d} (fs : fibers d) (e : event) :=
  finish e || active (head_of (fs (lane (owner e)))) (site (owner e)).
Definition probe (c : circuit) {d} (m : bank) (fs : fibers d) (e : event) :=
  if submitted fs e then transition c e m else None.

Definition react {d X} (r : request d X) (k : X -> branch d) (e : event) : option (fiber d) :=
  match r in request _ X' return (X' -> branch d) -> option (fiber d) with
  | Ask o => fun next =>
      if same (owner e) o then match encode (form (d o)) (payload e) with
      | None => None
      | Some x =>
          match boundary (d o) with
          | Await => Some (Parked o (fun _ => next x))
          | Split | Atomic => Some (Ready (next x))
          end
      end else None
  end k.
Definition deliver {d} (f : fiber d) (e : event) : option (fiber d) :=
  if finish e then
    match f with
    | Parked o k => if same (owner e) o then Some (Ready (k tt)) else Some f
    | Ready _ => Some f
    end
  else
    match f with
    | Ready (Trigger r k) => react r k e
    | _ => None
    end.
Definition replace {X} (f : nat -> X) (i : nat) (x : X) :=
  fun j => if Nat.eqb i j then x else f j.
Definition commit {d} (fs : fibers d) (e : event) : option (fibers d) :=
  let j := lane (owner e) in
  option_map (replace fs j) (deliver (fs j) e).

(* 正确性关系保留等待中的续体，但不在探测时恢复它。 *)
Inductive represents (p : program) (d : signature) (t : list event) (j : nat) : fiber d -> Prop :=
| AtHead : @represents p d t j (Ready (translate d j (after p t j)))
| Waiting o (k : unit -> branch d) :
    lane o = j -> boundary (d o) = Await -> outstanding o t ->
    k tt = translate d j (after p t j) ->
    @represents p d t j (Parked o k).
Arguments represents p d t j _ : clear implicits.
Definition synchronized p d t (fs : fibers d) := forall j, represents p d t j (fs j).
Arguments synchronized p d t fs : clear implicits.
Lemma start_valid p d : synchronized p d [] (start d p).
Proof. intro j. apply AtHead. Qed.

Lemma submitted_legal A p d t fs e :
  valid A p d -> synchronized p d t fs -> denotes A p (t ++ [e]) ->
  submitted fs e = true.
Proof.
  intros [_ Hkind] Hsync He. unfold submitted.
  destruct (finish e) eqn:Hf; [reflexivity|].
  destruct (Hsync (lane (owner e))) as [|o k Hlane Hb Ho Hk].
  - rewrite translate_head. apply denotes_snoc in He as [_ [_ Hp]].
    unfold permitted in Hp. rewrite Hf in Hp. exact Hp.
  - exfalso. apply (Hkind o t e He); [|exact Hb]. split; [assumption|].
    unfold starts_on. rewrite Hf, Hlane, Nat.eqb_refl. reflexivity.
Qed.
Lemma submitted_permitted p d t fs e :
  synchronized p d t fs -> submitted fs e = true -> permitted p t e = true.
Proof.
  intros Hs. unfold submitted, permitted.
  destruct (finish e); [reflexivity|].
  destruct (Hs (lane (owner e))); [now rewrite translate_head|discriminate].
Qed.
Theorem probe_exact A p d t fs e :
  valid A p d -> synchronized p d t fs -> denotes A p t ->
  probe (compile A) (image A t) fs e =
    if admitted A p t e then Some (image A (t ++ [e])) else None.
Proof.
  intros Hd Hsync Ht. unfold probe. destruct (admitted A p t e) eqn:Ha.
  - apply (admitted_exact e Ht) in Ha. rewrite (submitted_legal e Hd Hsync Ha).
    apply (transition_iff e _ (proj1 Ht)); split; [apply Ha|reflexivity].
  - destruct (submitted fs e) eqn:Hs; [|reflexivity].
    apply (submitted_permitted e Hsync) in Hs. unfold admitted in Ha.
    rewrite Hs,andb_true_r in Ha. now rewrite transition_exact,Ha.
Qed.

Lemma keep_open o t e : outstanding o t -> point e <> (o,true) ->
  outstanding o (t ++ [e]).
Proof.
  intros [Hi Hn] H. unfold outstanding. rewrite map_app, !in_app_iff. cbn. intuition.
Qed.
Lemma new_open A t o v : legal A (t ++ [issue o v]) -> outstanding o (t ++ [issue o v]).
Proof.
  intros H. apply legal_snoc in H as [[_ [_ Hpast]] [_ [Hfresh _]]].
  unfold outstanding. rewrite map_app,!in_app_iff. cbn [map point issue owner finish In].
  split; [auto|]. intros [Hin|[Heq|[]]]; [|discriminate].
  apply in_map_iff in Hin as [e [He Hin]]. apply in_split in Hin as [u [w ->]].
  unfold point in He. injection He as Ho Hf. apply Hfresh. rewrite map_app.
  apply in_or_app; left. rewrite <- Ho. apply (proj1 (Hpast u e w eq_refl)); exact Hf.
Qed.
Lemma other_lane p d t j e f : represents p d t j f -> lane (owner e) <> j ->
  represents p d (t ++ [e]) j f.
Proof.
  intros H Hne. assert (Ha : after p (t ++ [e]) j = after p t j).
  { rewrite after_snoc. unfold starts_on. rewrite (proj2 (Nat.eqb_neq _ _) Hne),andb_false_r.
    reflexivity. }
  destruct H.
  - rewrite <- Ha; apply AtHead.
  - apply Waiting; auto.
    + apply keep_open; [assumption|].
      unfold point. intros E; injection E as Hown _. congruence.
    + now rewrite Ha.
Qed.

Lemma deliver_ok A p d t f e : valid A p d ->
  represents p d t (lane (owner e)) f -> denotes A p (t ++ [e]) ->
  exists f', deliver f e = Some f' /\ represents p d (t ++ [e]) (lane (owner e)) f'.
Proof.
  intros [Hvalues Hkind] Hrep Htrace.
  destruct e as [[j i] [|] v]; cbn [owner lane] in *.
  - assert (Ha : after p (t ++ [done (Slot j i) v]) j = after p t j)
      by (rewrite after_snoc; reflexivity).
    destruct Hrep as [|o k Hj Hb Ho Hk].
    + eexists; split; [reflexivity|]. rewrite <- Ha. constructor.
    + cbn [deliver finish owner]. destruct (same (Slot j i) o) eqn:Heq.
      * eexists; split; [reflexivity|]. rewrite Hk, <- Ha; constructor.
      * eexists; split; [reflexivity|]. apply Waiting; auto.
        -- apply keep_open; [exact Ho|]. unfold point. cbn. intros E; injection E as E.
           assert (same (Slot j i) o = true) by (apply same_spec; exact E). congruence.
        -- rewrite Hk. now rewrite <- Ha.
  - assert (Ha : after p (t ++ [issue (Slot j i) v]) j = resume (after p t j) v)
      by (rewrite after_snoc; unfold starts_on; cbn; now rewrite Nat.eqb_refl).
    destruct Hrep as [|o k Hj Hb Ho Hk].
    + pose proof (Hvalues (Slot j i) v (ex_intro _ t Htrace)) as Hcover.
      apply codec in Hcover as [r [Henc Hdec]].
      pose proof Htrace as Htr. apply denotes_snoc in Htr as [_ [_ Hp]].
      cbn [permitted finish owner lane site orb] in Hp.
      remember (after p t j) as c eqn:Hc. destruct c as [|l k]; [discriminate|].
      apply Nat.eqb_eq in Hp; subst l. cbn [translate deliver react finish payload owner].
      rewrite (proj2 (same_spec _ _) eq_refl), Henc.
      destruct (boundary (d (Slot j i))) eqn:Hmode.
      * eexists; split; [reflexivity|]. rewrite Hdec. cbn [resume] in Ha. rewrite <- Ha. constructor.
      * eexists; split; [reflexivity|]. rewrite Hdec. cbn [resume] in Ha. rewrite <- Ha. constructor.
      * eexists; split; [reflexivity|]. apply Waiting; [reflexivity|exact Hmode| |].
        -- eapply new_open; apply Htrace.
        -- cbn [resume] in Ha. now rewrite Hdec, <- Ha.
    + exfalso. apply (Hkind o t _ Htrace); [|exact Hb]. split; [exact Ho|].
      unfold starts_on. cbn. now rewrite Hj,Nat.eqb_refl.
Qed.
Theorem commit_ok A p d t fs e :
  valid A p d -> synchronized p d t fs -> denotes A p (t ++ [e]) ->
  exists fs', commit fs e = Some fs' /\ synchronized p d (t ++ [e]) fs'.
Proof.
  intros Hd Hs Ht. unfold commit.
  destruct (deliver_ok e Hd (Hs (lane (owner e))) Ht) as [f' [He Hf]].
  rewrite He. eexists; split; [reflexivity|].
  intro j. unfold replace. destruct (Nat.eqb_spec (lane (owner e)) j) as [<-|Hne].
  - exact Hf.
  - apply other_lane; [apply Hs|assumption].
Qed.
