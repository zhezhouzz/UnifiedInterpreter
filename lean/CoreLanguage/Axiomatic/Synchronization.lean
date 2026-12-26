import CoreLanguage.Axiomatic.History

namespace CoreTrace
variable {domains : Domains}

section Queues

def open_item : Item domains → Bool
  | .waitItem .. | .barItem => false
  | _ => true

-- set 和屏障必须位于队首。其余条目前面不能有尚未完成的 wait 或屏障。
def position_ok (queue : List (Item domains)) (position : Nat) : Item domains → Bool
  | .setItem .. | .barItem => position == 0
  | _ => (queue.take position).all open_item

def queue_law (state : Observations domains) : Event domains → Prop
  | .done stream pipe position item _ =>
    let queue := state.pending stream pipe
    queue[position]? = some item ∧ position_ok queue position item = true
  | _ => True

end Queues

section Flags

-- wait 要求令牌存在。set 要求所有接收方的对应令牌均为空。
def flag_ok (hw : Hardware domains) (active : List Nat) (state : Observations domains) :
    Event domains → Bool
  | .issued stream (.scalarWait source flag) =>
    state.token ⟨true, stream, source, .scalarEnd, flag⟩
  | .done stream source _ (.setItem cross target flag) _ =>
    (addressed hw active stream cross source target flag).all fun key => !(state.token key)
  | .done stream target _ (.waitItem cross source flag) _ =>
    state.token ⟨cross, stream, source, .data target, flag⟩
  | _ => true

def flag_law (hw : Hardware domains) active state event := flag_ok hw active state event = true

end Flags

def A_sync (hw : Hardware domains) active start trace :=
  at_prefixes hw active start queue_law trace ∧
  at_prefixes hw active start (flag_law hw active) trace

end CoreTrace
