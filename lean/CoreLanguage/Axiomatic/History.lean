import CoreLanguage.Axiomatic.Events

/- 从事件序列计算队列、令牌和内存。各条合法性规则使用事件发生前的状态。 -/
namespace CoreTrace

/-- 一枚同步令牌由接收流、源管道、目标端点、事件编号和同步范围确定。 -/
structure Key where
  is_block : Bool
  receiver : Nat
  source : Nat
  target : Endpoint
  flag : Nat
  deriving DecidableEq

variable {domains : Domains}

@[ext] structure Observations (domains : Domains) where
  pending (stream pipe : Nat) : List (Item domains)
  token (key : Key) : Bool
  contents : Memory domains

def initial (memory : Memory domains) : Observations domains where
  pending _ _ := []
  token _ := false
  contents := memory

def barriers (hw : Hardware domains) (stream : Nat) : Barrier → List Nat
  | .pipe pipe => [pipe]
  | .all => hw.data_pipes stream

def remove_at {α : Type} (position : Nat) (queue : List α) :=
  queue.take position ++ queue.drop (position + 1)

-- 一次发射向指定队列追加的条目。全管道屏障向每条数据管道追加一个条目。
def arrival (hw : Hardware domains) (sender : Nat) (action : Action domains)
    (stream pipe : Nat) : List (Item domains) :=
  match action with
  | .submit dest item => if stream == sender && pipe == dest then [item] else []
  | .fence scope => if stream == sender && (barriers hw sender scope).contains pipe then [.barItem] else []
  | _ => []

def addressed (hw : Hardware domains) (active : List Nat) (sender : Nat) (cross : Bool)
    (source : Nat) (target : Endpoint) (flag : Nat) :=
  let receivers :=
    if cross then active.filter (fun receiver => hw.block_edge sender source receiver target)
    else [sender]
  receivers.map fun receiver => Key.mk cross receiver source target flag

def bits (hw : Hardware domains) (active : List Nat) (token : Key → Bool)
    (event : Event domains) (key : Key) : Bool :=
  match event with
  | .issued stream (.scalarWait source flag) =>
    if key = ⟨true, stream, source, .scalarEnd, flag⟩ then false else token key
  | .done stream source _ (.setItem cross target flag) _ =>
    if key ∈ addressed hw active stream cross source target flag then true else token key
  | .done stream target _ (.waitItem cross source flag) _ =>
    if key = ⟨cross, stream, source, .data target, flag⟩ then false else token key
  | _ => token key

def commit (memory : Memory domains) (writes : Patch domains) :=
  writes.foldl (fun current (address, cell) => update current address (some cell)) memory

def after (hw : Hardware domains) (active : List Nat) (state : Observations domains)
    (event : Event domains) : Observations domains where
  pending stream pipe :=
    let queue := state.pending stream pipe
    match event with
    | .issued sender action => queue ++ arrival hw sender action stream pipe
    | .done ownerStream ownerPipe position _ _ =>
      if stream == ownerStream && pipe == ownerPipe then remove_at position queue else queue
  token := bits hw active state.token event
  contents := match event with
    | .issued _ (.reserve _ _ addresses _) => commit state.contents (addresses.map (·, .uninit))
    | .done _ _ _ _ writes => commit state.contents writes
    | _ => state.contents

def history (hw : Hardware domains) (active : List Nat) (state : Observations domains)
    (trace : List (Event domains)) :=
  trace.foldl (after hw active) state

theorem history_append (hw : Hardware domains) active state first rest :
    history hw active state (first ++ rest) = history hw active (history hw active state first) rest :=
  List.foldl_append

def at_prefixes (hw : Hardware domains) active start
    (test : Observations domains → Event domains → Prop) trace :=
  ∀ before event rest, trace = before ++ event :: rest → test (history hw active start before) event

end CoreTrace
