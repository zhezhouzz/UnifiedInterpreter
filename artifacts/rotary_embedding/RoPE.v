From Stdlib Require Import List ZArith Bool Lia.
From UnifiedInterpreter.CoreLanguage.Axiomatic Require Import SerializedTrace.
Import ListNotations.
Set Implicit Arguments.

(* 一个单元表示一个 512 元素 tile。GM X、CS、OUT 对应 0、1、2，
   UB X、CS 对应 3、4。scope 的参数顺序与 @rotate_scope_0 相同。 *)
Section RoPE.
Context {Tile : Type} (scope : Tile -> Tile -> Tile) (x cs : Tile).
Local Notation D := (Domains Tile nat).
Definition data (v : Tile) : cell D := Stored (@VFloat D v).
Definition image : memory D := fun a =>
  match a with
  | 0 => Some (data x) | 1 => Some (data cs)
  | 2 | 3 | 4 => Some Uninit | _ => None
  end.
Definition pipes := [2;0;3]. (* MTE2, V, MTE3 *)
Definition regions f : option (list nat * list nat) :=
  match f with
  | 0 => Some ([0],[3]) | 1 => Some ([1],[4])
  | 2 => Some ([4;3],[3]) | 3 => Some ([3],[2])
  | _ => None
  end.
Definition transfer f (inputs writes : patch D) : Prop :=
  match f with
  | 0 => exists a, inputs = [(0,data a)] /\ writes = [(3,data a)]
  | 1 => exists a, inputs = [(1,data a)] /\ writes = [(4,data a)]
  | 2 => exists a b, inputs = [(4,data a);(3,data b)] /\ writes = [(3,data (scope a b))]
  | 3 => exists a, inputs = [(3,data a)] /\ writes = [(2,data a)]
  | _ => False
  end.
Definition hw : hardware D := {|
  available_stream := fun s => s=0;
  data_pipes := fun _ => pipes;
  local_edge := fun _ p q => In (p,q) [(3,2);(2,0);(0,3)];
  block_edge := fun _ _ _ _ => false;
  has_space := fun _ _ => False;
  barrier_allowed := fun _ b => b=All;
  accessible := fun _ a => a < 5;
  scalar_signature := fun _ => None;
  issue_signature := fun _ p f =>
    if existsb (fun k => (p =? fst k) && (f =? snd k)) [(2,0);(2,1);(0,2);(3,3)]
    then Some [] else None;
  scalar_eval := fun _ _ _ => None;
  allocation := fun _ _ _ _ _ => False;
  footprint := fun _ _ f _ => regions f;
  evaluate := fun _ _ f _ => transfer f
|}.
Local Definition setf p q := @Sync D LocalSet p (Data q) (Literal (VEvent 0)).
Local Definition waitf p q := @Sync D LocalWait p (Data q) (Literal (VEvent 0)).
Local Definition op p f := @Issue D p f [].
Local Definition lit z : operand D := Literal (VInt z).
Definition body :=
  waitf 3 2 (op 2 0 (op 2 1 (setf 2 0 (waitf 2 0
  (op 0 2 (setf 0 3 (waitf 0 3 (op 3 3 (setf 3 2 End))))))))).
Definition kernel : program D :=
  [(0, setf 3 2 (For 0 (lit 0) (lit 1) (lit 1) body
         (waitf 3 2 (Barrier All (Return [])))))].
Definition env : nat -> environment D := fun _ _ => None.
Definition alloc : allocator D := fun _ _ => None.
Definition params : nat -> context := fun _ _ => None.

Lemma typed_kernel : well_formed hw params kernel.
Proof.
  split.
  - constructor; cbn [hw]; intros.
    + unfold pipes. repeat first [constructor | solve [simpl; intuition congruence]].
    + unfold pipes. cbn in *. intuition congruence.
    + discriminate.
    + discriminate.
    + discriminate.
    + contradiction.
    + destruct f as [|[|[|[|f]]]]; cbn in *; try discriminate;
        match goal with e : Some _ = Some _ |- _ => inversion e; subst end;
        repeat first [constructor | solve [simpl; intuition lia]].
  - vm_compute. repeat first [solve [intuition congruence] | split | constructor | eexists].
Qed.

Local Definition fire p (i : item D) d := [Issued 0 (Submit p i); Done 0 p 0 i d].
Local Definition put p q := fire p (SetItem false (Data q) 0) [].
Local Definition take p q := fire q (WaitItem false p 0) [].
Local Definition lx := @Operation D 0 [] [0] [3].
Local Definition lc := @Operation D 1 [] [1] [4].
Local Definition result := data (scope cs x).

(* 保持发射顺序，允许第二个搬入先完成。 *)
Definition execution (reverse : bool) : list (event D) :=
  put 3 2 ++ [Issued 0 Control] ++ take 3 2 ++
  [Issued 0 (Submit 2 lx); Issued 0 (Submit 2 lc)] ++
  (if reverse then [Done 0 2 1 lc [(4,data cs)]; Done 0 2 0 lx [(3,data x)]]
   else [Done 0 2 0 lx [(3,data x)]; Done 0 2 0 lc [(4,data cs)]]) ++
  put 2 0 ++ take 2 0 ++ fire 0 (Operation 2 [] [4;3] [3]) [(3,result)] ++
  put 0 3 ++ take 0 3 ++ fire 3 (Operation 3 [] [3] [2]) [(2,result)] ++
  put 3 2 ++ [Issued 0 Control] ++ take 3 2 ++
  [Issued 0 (Fence All); Done 0 2 0 BarItem []; Done 0 0 0 BarItem [];
   Done 0 3 0 BarItem []].

Theorem witnesses reverse :
  let t := execution reverse in
  trace_semantics hw alloc kernel env image t /\
  terminated hw alloc kernel env image t /\
  contents (history hw [0] (initial image) t) 2 = Some result.
Proof.
  cbn zeta. destruct reverse; split.
  all: try (split; [split; [constructor; [exists []; reflexivity |constructor]
                       |repeat constructor; simpl; auto] |apply checked_laws]).
  all: try (split; [split; [repeat constructor; reflexivity |]
                   |reflexivity]; intros [|s] [|[|[|[|p]]]]; reflexivity).
  all: vm_compute; repeat first [split | constructor | solve [lia] | eexists | reflexivity].
  all: simpl; tauto.
Qed.

Corollary legal_execution reverse : program_semantics hw params kernel env image (execution reverse).
Proof.
  split; [apply typed_kernel|]. split; [reflexivity|].
  exists alloc. exact (proj1 (witnesses reverse)).
Qed.
End RoPE.
Print Assumptions witnesses.
Print Assumptions legal_execution.
