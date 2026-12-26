import CoreLanguage.Axiomatic.SerializedTrace

namespace CoreTrace.Serial

-- 顺序调用的轨迹中，每条指令完成后才发射下一条。单元 0 保存调用的局部状态。
variable {Op State : Type} (step : State → Op → Option State)

-- 顺序模型用 .float 保存局部状态，用 .view 传递指令。
abbrev domain (Op State : Type) : Domains where
  float_type := State
  view_type := Op

def data (state : State) : Cell (domain Op State) := .stored (.float state)

def image (state : State) : Memory (domain Op State) :=
  update (fun _ => none) 0 (some (data state))

def hardware : Hardware (domain Op State) where
  available_stream stream := stream = 0
  data_pipes _ := [0]
  local_edge _ _ _ := False
  block_edge _ _ _ _ := false
  has_space _ _ := False
  barrier_allowed _ _ := False
  accessible _ address := address = 0
  scalar_signature _ := none
  issue_signature _ _ _ := some [.view]
  scalar_eval _ _ _ := none
  allocation _ _ _ _ _ := False
  footprint _ _ _ _ := some ([0],[0])
  evaluate _ _ _ args inputs writes :=
    ∃ op before result, args = [.view op] ∧ inputs = [(0, data before)] ∧
      writes = [(0, data result)] ∧ step before op = some result

def code : List Op → Command (domain Op State)
  | [] => .ret []
  | op :: ops => .issue 0 0 [.literal (.view op)] (code ops)

def program (ops : List Op) : Program (domain Op State) := [(0,code ops)]
def alloc : Allocator (domain Op State) := fun _ _ => none
def env : Nat → Environment (domain Op State) := fun _ _ => none
def params : Nat → Context := fun _ _ => none

theorem typed_code (ops : List Op) :
    well_formed (hardware step) params (program ops) := by
  have ty : typed (hardware step) [0] 0 (params 0) (code ops) := by
    induction ops with
    | nil => exact ⟨[],rfl⟩
    | cons op ops ih => exact ⟨.head _,⟨[.view],rfl,rfl⟩,ih⟩
  refine ⟨?_,by simp [program],?_,?_⟩
  · constructor <;> simp [hardware] <;> grind
  · simp [program,hardware]
  · simpa [program] using ty

def item (op : Op) : Item (domain Op State) := .operation 0 [.view op] [0] [0]

def send (op : Op) : Event (domain Op State) := .issued 0 (.submit 0 (item op))
def receive (op : Op) (result : State) : Event (domain Op State) :=
  .done 0 0 0 (item op) [(0, data result)]

def frames : List (Op × State) → List (Event (domain Op State))
  | [] => []
  | (op, result) :: rest => send op :: receive op result :: frames rest

def call (ops : List Op) (start final : State) :=
  let hw := hardware step
  let memory := image start
  ∃ log : List (Op × State), log.map Prod.fst = ops ∧
    let trace := frames log
    trace_semantics hw alloc (program ops) env memory trace ∧
    terminated hw alloc (program ops) env memory trace ∧
    (history hw [0] (initial memory) trace).contents 0 = some (data final)

theorem pair (op : Op) (a b : State) :
    after (hardware step) [0]
      (after (hardware step) [0] (initial (image a)) (send op)) (receive op b) =
      initial (image b) := by
  apply Observations.ext
  · funext s p
    simp [after,send,receive,arrival,initial]
    split <;> rfl
  · rfl
  · funext loc
    simp [after,send,receive,initial,commit,image,update]
    split <;> simp_all

theorem pair_law (op : Op) (a b : State) :
    allowed (hardware step) [0]
      (after (hardware step) [0] (initial (image a)) (send op)) (receive op b) ↔
      step a op = some b := by
  have mem : memory_law (hardware step)
      (after (hardware step) [0] (initial (image a)) (send op)) (receive op b) ↔
      step a op = some b := by
    simp [memory_law,access_law,data_law,snapshot,receive,item,send,after,initial,image,hardware,traverse,sample,update,data]
  exact ⟨fun h => mem.mp h.2.2,fun h => ⟨⟨rfl,rfl⟩,rfl,mem.mpr h⟩⟩

theorem finished (log : List (Op × State)) :
    control_plan (hardware step) alloc 0 (code (log.map Prod.fst)) (env 0) =
      (issued_by 0 (frames log),true) := by
  induction log with
  | nil => rfl
  | cons x log ih =>
    change emit (.submit 0 (item x.1)) (control_plan (hardware step) alloc 0
      (code (log.map Prod.fst)) (env 0)) = _
    rw [ih]
    rfl

theorem final_state (log : List (Op × State)) (a : State) :
    ∃ b, history (hardware step) [0] (initial (image a)) (frames log) = initial (image b) := by
  induction log generalizing a with
  | nil => exact ⟨a,rfl⟩
  | cons x log ih =>
    change ∃ b, history _ _ (after _ _ (after _ _ _ (send x.1)) (receive x.1 x.2))
      (frames log) = initial (image b)
    rw [pair]
    exact ih _

theorem call_iff_log (ops : List Op) (a b : State) :
    call step ops a b ↔ ∃ log : List (Op × State), log.map Prod.fst = ops ∧
      checked (hardware step) [0] (initial (image a)) (frames log) ∧
      (history (hardware step) [0] (initial (image a)) (frames log)).contents 0 = some (data b) := by
  constructor
  · rintro ⟨log,rfl,h,_,out⟩
    exact ⟨log,rfl,checked_iff_laws.mpr h.2,out⟩
  · rintro ⟨log,rfl,ck,out⟩
    refine ⟨log,rfl,⟨⟨?_,?_⟩,checked_laws ck⟩,⟨?_,?_⟩,out⟩
    · simp [program,is_prefix,finished]
    · have owners : ∀ e ∈ frames log, owner e = 0 := by
        clear ck out
        induction log with
        | nil => simp [frames]
        | cons x log ih => exact List.forall_mem_cons.mpr ⟨rfl,List.forall_mem_cons.mpr ⟨rfl,ih⟩⟩
      simpa [program] using owners
    · simp [controls_finished,program,finished]
    · obtain ⟨_,eq⟩ := final_state step log a
      simp [program,eq]
      intros
      rfl

-- 用可计算的折叠检查轨迹，两个方向分别给出存在性和结果唯一性。
theorem call_iff (ops : List Op) (a b : State) :
    call step ops a b ↔ ops.foldlM step a = some b := by
  induction ops generalizing a with
  | nil =>
    rw [call_iff_log]
    simp [frames,history,initial,image,update,data,checked]
  | cons op ops ih =>
    change _ ↔ (step a op).bind (fun mid => ops.foldlM step mid) = some b
    rw [Option.bind_eq_some_iff,call_iff_log]
    constructor
    · rintro ⟨log,eq,ck,out⟩
      cases log with
      | nil => contradiction
      | cons x log =>
        simp only [List.map_cons,List.cons.injEq] at eq
        obtain ⟨rfl,rfl⟩ := eq
        simp only [frames,checked,pair] at ck
        refine ⟨x.2,(pair_law step _ _ _).mp ck.2.1,(ih _).mp
          ((call_iff_log step _ _ _).mpr ⟨log,rfl,ck.2.2,?_⟩)⟩
        simpa only [frames,history,List.foldl_cons,pair] using out
    · rintro ⟨mid,first,rest⟩
      obtain ⟨log,eq,ck,out⟩ := (call_iff_log step _ _ _).mp ((ih _).mpr rest)
      refine ⟨(op,mid)::log,by simp [eq],?_,?_⟩
      · simp only [frames,checked,pair]
        exact ⟨⟨True.intro,rfl,True.intro,True.intro⟩,(pair_law step _ _ _).mpr first,ck⟩
      · simpa only [frames,history,List.foldl_cons,pair] using out

end CoreTrace.Serial
