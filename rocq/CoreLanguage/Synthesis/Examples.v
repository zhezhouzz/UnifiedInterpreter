From Stdlib Require Import List Bool PeanoNat.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export FIFO Observation.
Import ListNotations.
Set Implicit Arguments.

Definition seq_call i rest := Invoke i (fun _ => rest).
Definition one i := seq_call i Halt.
Definition first := Slot 0 0.
Definition second := Slot 0 1.
Definition third := Slot 0 2.
Definition remote := Slot 1 0.
Definition q0 := issue first 0.
Definition q1 := issue first 1.
Definition end0 := done first 0.
Definition next := issue second 0.
Definition end1 := done second 0.

(* 同一源程序。容量一时第二次发起必须等待，容量二时存在完成前的第二次发起。 *)
Definition queue n := Theory [q0;end0;next;end1] [capacity Any n].
Definition pair_program := branches [seq_call 0 (one 1)].
Example queue_one : boundary (interface (queue 1) pair_program first) = Await.
Proof. vm_compute. reflexivity. Qed.
Example queue_two : boundary (interface (queue 2) pair_program first) = Split.
Proof. vm_compute. reflexivity. Qed.
Example unfinished : denotes (queue 2) pair_program [q0;next;end1].
Proof. apply replay_iff; vm_compute; reflexivity. Qed.
Example forced_overlap d : complete (queue 2) pair_program d -> boundary (d first) <> Await.
Proof. intro H. apply (completion_separation first H). vm_compute. reflexivity. Qed.
Example blocked_at_capacity :
  replay (queue 1) pair_program [q0;next] = (Rejected next,[q0]).
Proof. vm_compute. reflexivity. Qed.
Example intermediate_wait : replay (queue 1) pair_program [q0] = (Stopped,[q0]).
Proof. vm_compute. reflexivity. Qed.
Example unreachable_alternative :
  form (interface (Theory [q0;q1] [(Carries 1, occurs Closing)]) pair_program first) = Constant 0.
Proof. vm_compute. reflexivity. Qed.

(* 只允许值 1 后的第二个事件。跨过分支与处理器的边界保存该区别有两种方式。 *)
Definition gated := Theory [q0;q1;next] [(Is second, Eq (Get (Latest Any 0)) (Lit 1))].
Definition select_program :=
  branches [Invoke 0 (fun v => if Nat.eqb v 0 then Halt else one 1)].
Definition state_price := weighted 5 1 1 1.
Definition reply_price := weighted 1 1 5 1.
Definition best_gate c := derive_layout c gated select_program.
Definition gate_plan := direct gated select_program.
Definition merged := Plan [(first,Desc (Constant 1) Atomic);(second,Desc (Constant 0) Atomic)]
                          [(q0,1)].
Definition by_heads := [Head (At first); Head (At second)].
Definition by_store := [Head (At first); Cell (Latest Any 0)].
Example failed_merge :
  refutes gated select_program (assemble merged by_heads) (Clash [q0] [q1] next).
Proof.
  cbn [refutes]. split; [apply replay_iff; vm_compute; reflexivity|].
  split; [apply replay_iff; vm_compute; reflexivity|]. split; vm_compute; congruence.
Qed.
Example different_repairs :
  feasible gated select_program (assemble gate_plan by_heads) /\
  feasible gated select_program (assemble merged by_store).
Proof. split; apply diagnostic_complete; vm_compute; reflexivity. Qed.
Example minimum_value_channel :
  cost state_price (best state_price gated select_program) = 3 /\
  varying (form (types (best_gate state_price) first)) = true /\
  cells (best_gate state_price) = [].
Proof. vm_compute; repeat split. Qed.
Example minimum_feedback :
  cost reply_price (best reply_price gated select_program) = 2 /\
  form (types (best_gate reply_price) first) = Constant 1 /\
  In (Latest Any 0) (cells (best_gate reply_price)).
Proof. vm_compute; repeat split; auto. Qed.
Example strict_observation_gap :
  cost reply_price (optimal_for reply_price gated select_program opaque) = 2 /\
  cost reply_price (optimal_for reply_price gated select_program finished) = 7 /\
  varying (form (types (config (compile_for reply_price gated select_program finished)) first)) = true.
Proof. vm_compute; repeat split. Qed.
Theorem strict_lower_bound z f :
  candidate gated select_program z -> faithful gated select_program finished (build z) f ->
  7 <= cost reply_price z.
Proof.
  intros H Hf. rewrite <- (proj1 (proj2 strict_observation_gap)).
  eapply minimum_faithful; eassumption.
Qed.

(* 增加一个表面上有用的寄存器，会引入对其子查询的更新义务。 *)
Definition notice := issue remote 0.
Definition notifier := branches [Invoke 0 (fun _ => Halt);one 0].
Definition record_at := Before (Is remote) (Latest (Is first) 0).
Definition logging :=
  Theory [q0;q1;notice] [(Is remote,Le (Get record_at) (Lit 1))].
Definition log_heads := [Head (Busy 0);Head (Busy 1)].
Definition log_layout xs := assemble (direct logging notifier) xs.
Example not_monotone :
  feasible logging notifier (log_layout log_heads) /\
  refutes logging notifier (log_layout (Cell record_at :: log_heads)) (Clash [q0] [q1] notice) /\
  feasible logging notifier (log_layout (Cell (Latest (Is first) 0)::Cell record_at::log_heads)).
Proof.
  split; [apply diagnostic_complete; vm_compute; reflexivity|].
  split; [|apply diagnostic_complete; vm_compute; reflexivity].
  cbn [refutes]. split; [apply replay_iff; vm_compute; reflexivity|].
  split; [apply replay_iff; vm_compute; reflexivity|]. split; vm_compute; congruence.
Qed.

(* 等待时隐藏请求头。即使没有同分支提前发起，也可能需要在完成之前观察请求头。 *)
Definition first_end1 := done first 1.
Definition echo := Theory [q0;q1;end0;first_end1;next]
  [barrier first (Is second);
   match_value (Is first) 0 Closing 0; match_value (Is first) 0 Closing 1].
Definition echo_plan k :=
  Plan [(first,Desc (Dynamic 0 1 []) k);(second,Desc (Constant 0) Atomic)] [].
Definition echo_features := Cell (Count (phase first true))::by_heads.
Example visibility_before_completion :
  mode echo select_program first = Await /\
  refutes echo select_program (assemble (echo_plan Await) echo_features) (Clash [q0] [q1] end0) /\
  feasible echo select_program (assemble (echo_plan Split) echo_features).
Proof.
  split; [vm_compute; reflexivity|]. split; [|apply diagnostic_complete; vm_compute; reflexivity].
  cbn [refutes]. split; [apply replay_iff; vm_compute; reflexivity|].
  split; [apply replay_iff; vm_compute; reflexivity|]. split; vm_compute; congruence.
Qed.
Example anticipation :
  boundary (types (derive_layout state_price echo select_program) first) = Split /\
  length (cells (derive_layout state_price echo select_program)) = 1.
Proof. vm_compute. split; reflexivity. Qed.
Example anticipation_faithful :
  boundary (types (config (compile_for state_price echo select_program precise_cursor)) first) = Split /\
  cost state_price (optimal_for state_price echo select_program precise_cursor) = 9.
Proof. vm_compute. split; reflexivity. Qed.
Definition blocked_pair := Theory [q0;end0;next] [barrier first (Is second)].
Definition wait_api k := Plan [(first,Desc (Constant 0) k);(second,Desc (Constant 0) Atomic)] [].
Definition wait_bits := [Head (Busy 0);Cell (Count (phase first true))].
Example park_to_distinguish :
  feasible blocked_pair pair_program (assemble (wait_api Await) wait_bits) /\
  refutes blocked_pair pair_program (assemble (wait_api Split) wait_bits) (Clash [] [q0] q0).
Proof.
  split; [apply diagnostic_complete; vm_compute; reflexivity|]. cbn [refutes].
  split; [apply denotes_nil|]. split; [apply replay_iff; vm_compute; reflexivity|].
  split; vm_compute; congruence.
Qed.

(* 若两种载荷都需要各自的后继请求，合并回复会直接丢失一个合法前缀。 *)
Definition either_site := branches [Invoke 0 (fun v => if Nat.eqb v 0 then one 2 else one 1)].
Definition choice_law := Theory [q0;q1;next;issue third 0] [].
Example distinct_continuations :
  refutes choice_law either_site
    (assemble (Plan ((third,Desc (Constant 0) Atomic)::api merged) (routing merged)) by_heads)
    (Lost [q0;issue third 0]).
Proof. split; [apply replay_iff|]; vm_compute; reflexivity. Qed.

(* 正在写入的分支已占用唯一名额。另一分支的请求头可能是新写入，也可能是返回。 *)
Definition returned := issue third 0.
Definition capacity_law :=
  Theory [q0;q1;next;end1;returned;issue remote 0;done remote 0]
    [capacity (Either (Is remote) (Is second)) 1].
Definition capacity_program :=
  branches [Invoke 0 (fun v => if Nat.eqb v 0 then one 1 else one 2);one 0].
Definition blind := assemble (direct capacity_law capacity_program) [Head (Busy 0); Head (Busy 1);
  Cell (Count (Is remote)); Cell (Count (phase remote true))].
Definition occupied v := [issue remote 0; issue first v].
Example blind_clash :
  refutes capacity_law capacity_program blind (Clash (occupied 0) (occupied 1) returned).
Proof.
  cbn [refutes]. split; [apply replay_iff; vm_compute; reflexivity|].
  split; [apply replay_iff; vm_compute; reflexivity|]. split; vm_compute; congruence.
Qed.

(* 信号只等待自己发起之前已经发起的写入。 *)
Definition snapshot_law :=
  Theory [q0;end0;next;end1;issue remote 0;done remote 0]
    [capture_at remote first;capture_at remote second].
Definition snapshot_program := branches [seq_call 0 (one 1);one 0].
Definition crossing := [q0;issue remote 0;next;end0;done remote 0].
Example snapshot_late_write : denotes snapshot_law snapshot_program crossing.
Proof. apply replay_iff. vm_compute. reflexivity. Qed.
Example snapshot_early_write :
  ~denotes snapshot_law snapshot_program [q0;next;issue remote 0;end0;done remote 0].
Proof. rewrite <- replay_iff. vm_compute. discriminate. Qed.

(* 同一地址没有先前写入时分两次自由取值。已有写入时由最近一次完成的写入决定。 *)
Definition read_alphabet :=
  [q0;done first 7;done first 9;next;done second 7;done second 9;issue remote 0;done remote 9].
Definition read_constraints :=
  let w := phase remote true in
  let r := ended (Either (Is first) (Is second)) in
  map (fun v => match_value w v r v) [7;9].
Definition read_law := Theory read_alphabet read_constraints.
Definition reverse_results := [q0;next;done second 9;done first 7].
Example reverse_completion_order :
  denotes read_law snapshot_program reverse_results.
Proof. apply replay_iff; vm_compute; reflexivity. Qed.
Example latest_forced :
  ~denotes read_law snapshot_program [q0;issue remote 0;done remote 9;done first 7].
Proof.
  change (~denotes read_law snapshot_program ([q0;issue remote 0;done remote 9] ++ [done first 7])).
  rewrite denotes_snoc. intros [_ [H _]]. apply requirements_exact in H. vm_compute in H. discriminate.
Qed.
Example results_need_a_choice :
  width read_law snapshot_program (Complete first) = 2 /\
  width read_law snapshot_program (Complete remote) = 1 /\
  width echo select_program (Complete first) = 1 /\
  width echo select_program (BeginAt 0) = 2.
Proof. vm_compute. repeat split. Qed.
Example two_replies :
  certificate read_law snapshot_program [] reverse_results =
    [Action (BeginAt 0);Action (BeginAt 0);Action (Complete second);Rank 1;
     Action (Complete first);Rank 0].
Proof. vm_compute. reflexivity. Qed.
Example forced_reply :
  certificate read_law snapshot_program [] [q0;notice;done remote 9;done first 9] =
    [Action (BeginAt 0);Action (BeginAt 1);Action (Complete remote);Action (Complete first)].
Proof. vm_compute. reflexivity. Qed.
Example hidden_payload :
  ~exists observe : list nat -> action -> bool,
   forall t, t = occupied 0 \/ t = occupied 1 ->
    forall fs, local blind capacity_program t = Some fs ->
    forall a, observe (key blind (storage blind t) fs) a = true <->
              In a (offer (menu capacity_law capacity_program t)).
Proof.
  intros [f H].
  destruct blind_clash as (_ & _ & E & _).
  assert (H0 : exists fs, local blind capacity_program (occupied 0) = Some fs)
    by (vm_compute; eexists; reflexivity).
  assert (H1 : exists fs, local blind capacity_program (occupied 1) = Some fs)
    by (vm_compute; eexists; reflexivity).
  destruct H0 as [fs Hfs]. destruct H1 as [gs Hgs].
  unfold observation in E. rewrite Hfs,Hgs in E. apply (f_equal (fun k =>
     match k with Some x => x | None => [] end)) in E.
  change (key blind (storage blind (occupied 0)) fs =
          key blind (storage blind (occupied 1)) gs) in E.
  specialize (H (occupied 0) (or_introl eq_refl) fs Hfs (BeginAt 0)) as Hx.
  specialize (H (occupied 1) (or_intror eq_refl) gs Hgs (BeginAt 0)) as Hy.
  rewrite E, Hy in Hx. vm_compute in Hx; intuition congruence.
Qed.

(* 两个生产者都发送数据 7，通知携带的轮次标识不同。 *)
Definition keyA := Slot 0 0.
Definition keyB := Slot 1 0.
Definition pollA := Slot 2 0.
Definition pollB := Slot 2 1.
Definition writes := Either (Is keyA) (Is keyB).
Definition polls := Lane 2.
Definition messaging :=
  [issue keyA 7; done keyA 1;issue keyB 7;done keyB 2;
   issue pollA 0;done pollA 1;done pollA 2;issue pollB 0;done pollB 1;done pollB 2].
Definition peers := branches [one 0;one 0;seq_call 0 (one 1)].
Definition serialized_polls := [barrier pollA (phase pollB false)].
Definition mailbox n := Theory messaging
   (serialized_polls ++ fifo_rules (ended writes) (ended polls) n [1;2]).
Definition one_bit := Theory messaging (serialized_polls ++ flag_rules (ended writes) (ended polls)).
Definition queued := [issue keyA 7;issue keyB 7;done keyB 2;done keyA 1].
Definition received :=
  queued ++ [issue pollA 0;done pollA 2;issue pollB 0;done pollB 1].
Definition swapped :=
  queued ++ [issue pollA 0;done pollA 1;issue pollB 0;done pollB 2].
Example two_notifications :
  denotes (mailbox 2) peers received /\ ~denotes one_bit peers queued /\
  ~denotes (mailbox 1) peers queued /\ ~denotes (mailbox 2) peers swapped.
Proof. rewrite <- !streaming_language. vm_compute. intuition congruence. Qed.
Example interval_wait :
  boundary (static_types (mailbox 2) pollA) = Await /\
  boundary (static_types echo first) = Await /\
  boundary (static_types (queue 2) first) = Split.
Proof. vm_compute. repeat split. Qed.
Example shared_projection :
  length (reachable logging notifier []) < length (domain logging notifier).
Proof. vm_compute. apply Nat.lt_succ_diag_r. Qed.
