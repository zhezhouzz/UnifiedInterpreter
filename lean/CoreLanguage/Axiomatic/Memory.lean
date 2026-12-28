import CoreLanguage.Axiomatic.History

namespace CoreTrace
variable {domains : Domains}

-- 精细地址使用字节单位。view 是原对象的约束，不参与比较实际位置。
namespace Location

inductive Space where
  | ub | gm
  deriving DecidableEq

structure View where
  space : Space
  base : Nat
  bytes : Nat
  writable : Bool

structure Span where
  view : View
  offset : Nat
  width : Nat
  count : Nat
  stride : Nat
  write : Bool
  indicesOK : Bool := true

def Span.start (s : Span) := s.view.base + s.offset

def Span.atLane (s : Span) (i : Nat) :=
  (s.view.space, s.start + i*s.stride, s.width)

def Span.Covers (s : Span) (space : Space) (byte : Nat) :=
  space = s.view.space ∧ ∃ i < s.count,
    s.start + i*s.stride ≤ byte ∧ byte < s.start + i*s.stride + s.width

-- 非负步幅下，末通道的末字节决定整个跨度是否越界。
def Span.InBounds (s : Span) :=
  s.count = 0 ∨ (s.indicesOK = true ∧
    s.offset + (s.count - 1)*s.stride + s.width ≤ s.view.bytes)

def Span.Permitted (s : Span) :=
  s.count = 0 ∨ s.write = false ∨ s.view.writable = true

def Span.Conflicts (s t : Span) :=
  (s.write = true ∨ t.write = true) ∧ ∃ space byte, s.Covers space byte ∧ t.Covers space byte

theorem Span.within {s : Span} (bound : s.InBounds) {space byte}
    (h : s.Covers space byte) :
    space = s.view.space ∧ s.view.base ≤ byte ∧ byte < s.view.base + s.view.bytes := by
  obtain ⟨rfl,i,lt,lo,hi⟩ := h
  have le := Nat.mul_le_mul_right s.stride (show i ≤ s.count - 1 by omega)
  unfold start at lo hi
  unfold InBounds at bound
  exact ⟨rfl,by omega,by omega⟩

end Location

-- 保留未初始化的单元。读取已初始化的性质由 initialized_reads 单独表达。
def sample (memory : Memory domains) (address : Nat) := (memory address).map (address, ·)

def snapshot (state : Observations domains) (reads : List Nat) :=
  traverse (sample state.contents) reads

-- accessible 是物理域。Nodup 限制单个 patch 的表示，不限制不同事件写同一地址。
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
