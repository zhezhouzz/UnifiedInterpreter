import CoreLanguage.Axiomatic.History

namespace CoreTrace
variable {domains : Domains}

-- 保留未初始化的单元。读取已初始化的性质由 initialized_reads 单独表达。
def sample (memory : Memory domains) (address : Nat) := (memory address).map (address, ·)

def snapshot (state : Observations domains) (reads : List Nat) :=
  traverse (sample state.contents) reads

-- 发射时 Events 已用 Hardware.footprint 确定 reads 和 writes。
def access_law (hw : Hardware domains) (state : Observations domains) : Event domains → Prop
  | .issued stream (.reserve space dims addresses view) =>
    hw.allocation stream space dims addresses view ∧
    ∀ address ∈ addresses, state.contents address = none
  | .done stream _ _ (.operation _ _ reads writes) patch =>
    let written := patch.map Prod.fst
    (∀ addr ∈ reads ++ writes, hw.accessible stream addr ∧ ∃ cell, state.contents addr = some cell) ∧
    written.Nodup ∧ (∀ addr ∈ written, addr ∈ writes)
  | .done _ _ _ _ patch => patch = []
  | _ => True

def A_memory (hw : Hardware domains) active start trace :=
  at_prefixes hw active start (access_law hw) trace

/-- 从给定前缀恢复读地址的值。reserve 和完成写入的更新顺序由 history 决定。 -/
def read_at (hw : Hardware domains) active start before (address : Nat) :=
  sample (history hw active start before).contents address

end CoreTrace
