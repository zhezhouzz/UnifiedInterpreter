From Stdlib Require Import List Bool PeanoNat ZArith Lia.
From UnifiedInterpreter.Base Require Import Result.
From UnifiedInterpreter.CoreLanguage.Axiomatic Require Import TraceSemantics Issue316.
From UnifiedInterpreter.CoreLanguage.Derived Require Import
  Automaton Handlers ExtractDerived.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Network.
Import ListNotations.
Set Implicit Arguments.

(* 控制流投影要求管线和信号可静态求出。保留二进制操作编号，稠密位置仅作内部索引。 *)
Module Projection.
Local Notation Val := (@value (@Tile Z) nat issue_pipe).
Local Notation Arg := (@operand (@Tile Z) nat issue_pipe).
Local Notation Env := (@environment (@Tile Z) nat issue_pipe).
Local Notation Cmd := (@command (@Tile Z) nat issue_pipe issue_resource op_id).
Local Notation Rec := (@event_record (@Tile Z) nat issue_pipe issue_resource).
Definition catalog := list (op_id * node).
Definition pipe_id p := match p with MTE2 => 0 | Vector => 1 end.
Fixpoint collect {X Y} (f : X -> option Y) xs :=
  match xs with
  | [] => Some []
  | a :: rest =>
      match f a,collect f rest with
      | Some y,Some ys => Some (y::ys)
      | _,_ => None
      end
  end.
Definition static (rho : Env) (v : Arg) : option Val :=
  match resolve rho v with Some (Known x) => Some x | _ => None end.
Definition link (rho : Env) p q v :=
  match static rho p,static rho q,static rho v with
  | Some (VPipe a),Some (VPipe b),Some (VEvent k) => Some (Line (pipe_id a) (pipe_id b) k)
  | _,_,_ => None
  end.
Definition work_kind (rho : Env) (d : execution issue_resource Arg) :=
  match queue d with
  | None => Some (Work None)
  | Some operand =>
      match static rho operand with Some (VPipe a) => Some (Work (Some (pipe_id a))) | _ => None end
  end.
Definition attach (o : op_id) i mode (tail : option catalog) :=
  match mode,tail with
  | Some kind,Some xs =>
      Some ((o,Node (Slot (Nat.pred (Pos.to_nat (fst o))) i) kind)::xs)
  | _,_ => None
  end.
Fixpoint scan (rho : Env) (i : nat) (c : Cmd) : option catalog :=
  match c with
  | Syntax.Return o _ => attach o i (Some Instant) (Some [])
  | CAlias x v n =>
      match resolve rho v with Some b => scan (Events.bind rho x b) i n | _ => None end
  | Syntax.Select x b yes no n =>
      match static rho b with
      | Some (VBool v) =>
          match resolve rho (if v then yes else no) with
          | Some z => scan (Events.bind rho x z) i n | None => None
          end
      | _ => None
      end
  | LetAtomic o x f args n =>
      match collect (static rho) args with
      | Some vs =>
          match eval_atomic f vs with
          | Some v => attach o i (Some Instant) (scan (Events.bind rho x (Known v)) (S i) n)
          | _ => None
          end
      | None => None
      end
  | Read o x d _ n | CCompute o x d _ n =>
      attach o i (work_kind rho d) (scan (Events.bind rho x (Async o)) (S i) n)
  | Write o d _ _ n => attach o i (work_kind rho d) (scan rho (S i) n)
  | SetFlag o p q v n => attach o i (option_map Signal (link rho p q v)) (scan rho (S i) n)
  | WaitFlag o p q v n => attach o i (option_map Wait (link rho p q v)) (scan rho (S i) n)
  | _ => None
  end.
Definition numbered n :=
  annotate_program (@Issue316.branches Z odd_allocation_layout n).
Definition extract_graph n := option_map (@concat (op_id * node))
  (collect (scan empty_environment 0) (numbered n)).
Definition names (xs : catalog) := map name (map snd xs).
Definition identity (xs : catalog) := map fst xs.
Definition closing (r : Rec) :=
  match Events.payload r with
  | LReadEnd _ | LWriteEnd | LComputeEnd _ | LSetFlagEnd | LWaitFlagEnd => true
  | _ => false
  end.
Definition erase (xs : catalog) (r : Rec) : option event :=
  option_map (fun z => Evt (name (snd z)) (closing r) 0)
    (find (fun z => op_id_eqb (fst z) (Events.owner r)) xs).
Lemma erase_owner xs r e : erase xs r = Some e ->
  exists k, In (Events.owner r,k) xs /\ owner e = name k /\ finish e = closing r /\ payload e = 0.
Proof.
  unfold erase. destruct (find _ _) as [[o k]|] eqn:E; [|discriminate].
  intro H; injection H as <-. apply find_some in E as [Hin H].
  apply op_id_eqb_spec in H. cbn in H. subst o. exists k; auto.
Qed.
Lemma unique_ids xs o a b :
  NoDup (identity xs) -> In (o,a) xs -> In (o,b) xs -> a=b.
Proof.
  unfold identity. induction xs as [|[o' x] xs IH]; [contradiction|].
  cbn [map In]. intro H. apply NoDup_cons_iff in H as [Hne H].
  intros [E|Ha] [G|Hb]; [congruence| | |auto].
  - injection E as -> ->. exfalso. apply Hne; apply in_map_iff; exists (o,b); auto.
  - injection G as -> ->. exfalso. apply Hne; apply in_map_iff; exists (o,a); auto.
Qed.
Lemma unique_names xs o k u l :
  NoDup (names xs) -> In (o,k) xs -> In (u,l) xs -> name k = name l -> o = u.
Proof.
  unfold names. induction xs as [|[x y] xs IH]; [contradiction|].
  cbn [map In]. intro H. apply NoDup_cons_iff in H as [Hne H].
  intros [E|Ha] [G|Hb] He; [congruence| | |auto].
  - injection E as -> ->. exfalso. apply Hne. cbn. rewrite He. apply in_map,in_map_iff. exists (u,l); auto.
  - injection G as -> ->. exfalso. apply Hne. cbn. rewrite <- He. apply in_map,in_map_iff. exists (o,k); auto.
Qed.
Theorem preserves_identity xs r e s a :
  NoDup (identity xs) -> NoDup (names xs) -> erase xs r = Some e -> erase xs s = Some a ->
  (point e = point a <-> Events.owner r = Events.owner s /\ closing r = closing s).
Proof.
  intros Hids Hnames Hr Hs.
  apply erase_owner in Hr as [k [Hk [Ek [Fk _]]]]. apply erase_owner in Hs as [l [Hl [El [Fl _]]]].
  unfold point. rewrite Ek,El,Fk,Fl. split.
  - intro E; injection E as E ->. split; [eapply unique_names; eassumption|reflexivity].
  - intros [E ->]. rewrite E in Hk. now rewrite (unique_ids _ _ _ _ Hids Hk Hl).
Qed.
Definition distinctb {X} (dec : forall a b:X, {a=b}+{a<>b}) (xs : list X) :=
  if list_eq_dec dec (nodup dec xs) xs then true else false.
Lemma distinctb_spec {X} dec (xs : list X) : distinctb dec xs = true <-> NoDup xs.
Proof.
  unfold distinctb. destruct (list_eq_dec _ _ _) as [E|E].
  - split; [intros _; rewrite <- E; apply NoDup_nodup|auto].
  - split; [discriminate|intro H; exfalso; apply E; now apply nodup_fixed_point].
Qed.
Definition id_dec (x y : op_id) : {x=y}+{x<>y}.
Proof. decide equality; apply Pos.eq_dec. Defined.
Definition checked_graph n :=
  match extract_graph n with
  | Some xs => if distinctb id_dec (identity xs) && distinctb slot_dec (names xs)
               then Some xs else None
  | None => None
  end.
Theorem checked_unique n xs :
  checked_graph n = Some xs -> NoDup (identity xs) /\ NoDup (names xs).
Proof.
  unfold checked_graph. destruct (extract_graph _); [|discriminate].
  destruct (_ && _) eqn:Hd; [|discriminate]. intros E; injection E as <-.
  now rewrite andb_true_iff,!distinctb_spec in Hd.
Qed.
Definition check n (rs : list Rec) :=
  match checked_graph n with
  | None => None
  | Some xs =>
      match collect (erase xs) rs with
      | None => None
      | Some t => Some (streaming (protocol (map snd xs)) (network (map snd xs))
                           script (S (length t)) t)
      end
  end.
Theorem projected_replay n xs rs t :
  checked_graph n = Some xs -> collect (erase xs) rs = Some t ->
  (check n rs = Some (Stopped,t) <-> network_language (map snd xs) t).
Proof.
  intros H Ht. unfold check. rewrite H,Ht. rewrite <- network_handler by (apply (checked_unique n H)).
  split; intro E; [now injection E|now rewrite E].
Qed.
Example three_rounds :
  exists xs, checked_graph 3 = Some xs /\
     identity xs = map fst (program_operations (numbered 3)) /\
     length (alphabet (protocol (map snd xs))) = 125.
Proof. vm_compute. eexists. repeat split; reflexivity. Qed.

Import DerivedExtractionDemo.
Definition records (r : Result.result step_error (@run_result (@Tile Z) nat issue_pipe issue_resource)) :=
  match r with Ok res => Some (rr_events res) | Error _ => None end.
Definition serialized_records := records demo_issue316_serialized.
Definition overlapped_records := records demo_issue316_free_overlapped.
End Projection.
