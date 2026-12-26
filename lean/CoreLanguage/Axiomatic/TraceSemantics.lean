import CoreLanguage.Axiomatic.Synchronization
import CoreLanguage.Axiomatic.DataFlow

namespace CoreTrace

variable {domains : Domains}

abbrev A_control (hw : Hardware domains) := candidate hw

/-- 轨迹允许在程序执行中途结束。每个事件都在此前的历史上检查。 -/
def trace_semantics (hw : Hardware domains) (alloc : Allocator domains) (program : Program domains)
    (env : Nat → Environment domains) (memory : Memory domains) (trace : List (Event domains)) : Prop :=
  let streams := program.map Prod.fst
  let start := initial memory
  A_control hw alloc program env trace ∧
  A_sync hw streams start trace ∧
  A_memory hw streams start trace ∧
  A_data hw streams start trace

def program_semantics (hw : Hardware domains) (params : Nat → Context) (program : Program domains)
    (env : Nat → Environment domains) (memory : Memory domains) (trace : List (Event domains)) : Prop :=
  well_formed hw params program ∧
  (∀ stream varId, stream ∈ program.map Prod.fst →
    (env stream varId).map category_of = params stream varId) ∧
  ∃ alloc, trace_semantics hw alloc program env memory trace

def controls_finished (hw : Hardware domains) alloc (program : Program domains)
    (env : Nat → Environment domains) trace :=
  ∀ entry ∈ program,
    let (stream, command) := entry
    control_plan hw alloc stream command (env stream) = (issued_by stream trace, true)

def terminated (hw : Hardware domains) alloc program env memory trace :=
  controls_finished hw alloc program env trace ∧
    ∀ stream pipe, (history hw (program.map Prod.fst) (initial memory) trace).pending stream pipe = []

/-- 各实例的轨迹独立。合法性和终止性共享同一份程序、硬件和初始状态。 -/
structure GridExecution (domains : Domains) (size : Nat) where
  hw : Hardware domains
  alloc : Allocator domains
  program : Fin size → Program domains
  env : Nat → Environment domains
  memory : Memory domains

namespace GridExecution
variable {size : Nat} (run : GridExecution domains size)
    (traces : Fin size → List (Event domains))

def Launch : Prop :=
  ∀ block, trace_semantics run.hw run.alloc (run.program block) run.env run.memory (traces block)

def DoneGrid : Prop :=
  ∀ block, terminated run.hw run.alloc (run.program block) run.env run.memory (traces block)

end GridExecution

def deadlocked (hw : Hardware domains) program env memory trace :=
  (∃ alloc, trace_semantics hw alloc program env memory trace) ∧
  ¬ (∃ alloc, trace_semantics hw alloc program env memory trace ∧
              terminated hw alloc program env memory trace) ∧
  ∀ event alloc, ¬ trace_semantics hw alloc program env memory (trace ++ [event])

def opened_access (state : Observations domains) stream pipe position reads writes :=
  let queue := state.pending stream pipe
  ∃ opcode args, queue[position]? = some (.operation opcode args reads writes) ∧
    (queue.take position).all open_item = true

def race (state : Observations domains) :=
  ∃ stream₁ pipe₁ pos₁ stream₂ pipe₂ pos₂ reads₁ writes₁ reads₂ writes₂ addr,
    (stream₁, pipe₁, pos₁) ≠ (stream₂, pipe₂, pos₂) ∧
    opened_access state stream₁ pipe₁ pos₁ reads₁ writes₁ ∧
    opened_access state stream₂ pipe₂ pos₂ reads₂ writes₂ ∧
    ((addr ∈ writes₁ ∧ addr ∈ reads₂ ++ writes₂) ∨ (addr ∈ reads₁ ∧ addr ∈ writes₂))

theorem prefixes_append {hw : Hardware domains} {streams start test first rest}
    (valid : at_prefixes hw streams start test (first ++ rest)) :
    at_prefixes hw streams start test first := by
  rintro before event afterEvent rfl
  apply valid before event (afterEvent ++ rest)
  simp

theorem trace_prefix_closed {hw : Hardware domains} {alloc program env memory first rest}
    (legal : trace_semantics hw alloc program env memory (first ++ rest)) :
    trace_semantics hw alloc program env memory first := by
  obtain ⟨⟨plans, owners⟩, ⟨queues, flags⟩, accesses, results⟩ := legal
  refine ⟨⟨?_, fun event member => owners event (List.mem_append_left _ member)⟩,
    ⟨prefixes_append queues, prefixes_append flags⟩, prefixes_append accesses, prefixes_append results⟩
  intro entry member
  obtain ⟨remaining, eq⟩ := plans entry member
  exact ⟨issued_by entry.1 rest ++ remaining, by rw [eq, issued_append, List.append_assoc]⟩

theorem local_notification_origin (hw : Hardware domains) (streams : List Nat)
    (stream source target flag : Nat) (state : Observations domains) (trace : List (Event domains))
    (absent : state.token ⟨false, stream, source, .data target, flag⟩ = false)
    (present : (history hw streams state trace).token ⟨false, stream, source, .data target, flag⟩ = true) :
    ∃ pos delta, Event.done stream source pos (.setItem false (.data target) flag) delta ∈ trace := by
  induction trace generalizing state with
  | nil => simp [history, absent] at present
  | cons event rest ih =>
    cases updated : (after hw streams state event).token ⟨false, stream, source, .data target, flag⟩ with
    | false =>
      obtain ⟨pos, delta, member⟩ := ih _ updated present
      exact ⟨pos, delta, .tail _ member⟩
    | true =>
      cases event with
      | issued _ action => cases action <;> simp [after, bits, absent] at updated
      | done _ _ pos item delta =>
        cases item with
        | setItem cross _ _ =>
          cases cross <;> simp [after, bits, absent, addressed] at updated
          obtain ⟨rfl, rfl, rfl, rfl⟩ := updated
          exact ⟨pos, delta, .head _⟩
        | _ => simp [after, bits, absent] at updated

-- 同一令牌连续两次被消耗，两次 wait 之间必有对应的 set 完成。
theorem local_wait_requires_new_set (hw : Hardware domains) active state stream source target flag
    firstPos secondPos firstWrites secondWrites before middle rest
    (valid : at_prefixes hw active state (flag_law hw active)
      (before ++ Event.done stream target firstPos (.waitItem false source flag) firstWrites :: middle ++
        Event.done stream target secondPos (.waitItem false source flag) secondWrites :: rest)) :
    ∃ pos delta, Event.done stream source pos (.setItem false (.data target) flag) delta ∈ middle := by
  let wait := Event.done stream target firstPos (.waitItem false source flag) firstWrites
  specialize valid (before ++ wait :: middle)
    (.done stream target secondPos (.waitItem false source flag) secondWrites) rest rfl
  rw [history_append] at valid
  apply local_notification_origin hw active stream source target flag
    (after hw active (history hw active state before) wait) middle _ valid
  simp [wait, after, bits]

end CoreTrace
