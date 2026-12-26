import CoreLanguage.Axiomatic.Memory

namespace CoreTrace
variable {domains : Domains}

-- 同一完成事件的输入由完成前状态唯一确定，输出取事件携带的 patch。
def data_law (hw : Hardware domains) (state : Observations domains) : Event domains → Prop
  | .done stream pipe _ (.operation opcode args reads _) patch =>
    ∃ inputs, snapshot state reads = some inputs ∧
      hw.evaluate stream pipe opcode args inputs patch
  | _ => True

def A_data (hw : Hardware domains) active start trace :=
  at_prefixes hw active start (data_law hw) trace

-- 逐事件检查器在同一个状态检查访问与求值。
def memory_law (hw : Hardware domains) (state : Observations domains) (event : Event domains) :=
  access_law hw state event ∧ data_law hw state event

theorem operation_iff (hw : Hardware domains) (state : Observations domains)
    stream pipe position opcode args reads writes patch :
    memory_law hw state (.done stream pipe position (.operation opcode args reads writes) patch) ↔
      (∀ addr ∈ reads ++ writes, hw.accessible stream addr ∧ ∃ cell, state.contents addr = some cell) ∧
      (patch.map Prod.fst).Nodup ∧ (∀ addr ∈ patch.map Prod.fst, addr ∈ writes) ∧
      ∃ inputs, traverse (sample state.contents) reads = some inputs ∧
        hw.evaluate stream pipe opcode args inputs patch := by
  simp only [memory_law, access_law, data_law, snapshot, and_assoc]

-- 事件前缀直接决定输入，求值与内存检查使用同一份 patch。
theorem inputs_at_completion (hw : Hardware domains) active start trace
    (legal : A_data hw active start trace) before rest stream pipe position opcode args reads writes patch
    (split : trace = before ++ .done stream pipe position (.operation opcode args reads writes) patch :: rest) :
    ∃ inputs, traverse (read_at hw active start before) reads = some inputs ∧
      hw.evaluate stream pipe opcode args inputs patch :=
  legal before _ rest split

theorem memory_data_iff (hw : Hardware domains) active start trace :
    at_prefixes hw active start (memory_law hw) trace ↔
      A_memory hw active start trace ∧ A_data hw active start trace :=
  ⟨fun h => ⟨fun p e t eq => (h p e t eq).1, fun p e t eq => (h p e t eq).2⟩,
   fun h p e t eq => ⟨h.1 p e t eq, h.2 p e t eq⟩⟩

end CoreTrace
