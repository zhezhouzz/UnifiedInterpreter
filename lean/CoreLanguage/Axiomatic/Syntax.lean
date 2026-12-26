import Std

namespace CoreTrace

/-- 模型指定的两种类型。Value 的其余构造子使用固定类型。 -/
structure Domains where
  float_type : Type
  view_type : Type

inductive Value (domains : Domains) where
  | int (value : Int)
  | float (value : domains.float_type)
  | bool (value : Bool)
  | event (eventId : Nat)
  | view (value : domains.view_type)

inductive Category where
  | int | float | bool | event | view
  deriving DecidableEq

variable {domains : Domains}

def category_of : Value domains → Category
  | .int _ => .int
  | .float _ => .float
  | .bool _ => .bool
  | .event _ => .event
  | .view _ => .view

inductive Operand (domains : Domains) where
  | literal (value : Value domains)
  | var (variableId : Nat)

inductive Endpoint where
  | data (pipe : Nat)
  | scalarEnd
  deriving DecidableEq

inductive Barrier where
  | pipe (pipe : Nat)
  | all
  deriving DecidableEq

inductive Signal where
  | localSet | localWait | blockSet | blockWait
  deriving DecidableEq

/-- next 是同一作用域的下一条命令。end 离开当前作用域，ret 结束整条流。 -/
inductive Command (domains : Domains) where
  | ret (results : List (Operand domains))
  | end
  | scalar (dest opcode : Nat) (args : List (Operand domains)) (next : Command domains)
  | alloc (dest space : Nat) (dims : List (Operand domains)) (next : Command domains)
  | issue (pipe opcode : Nat) (args : List (Operand domains)) (next : Command domains)
  | sync (mode : Signal) (source : Nat) (target : Endpoint) (flag : Operand domains)
      (next : Command domains)
  | barrier (scope : Barrier) (next : Command domains)
  | branch (test : Operand domains) (yes no next : Command domains)
  | forLoop (index : Nat) (lo hi stride : Operand domains) (body next : Command domains)

/-- 按源码顺序列出命令，将后续命令传给每一步的 next。 -/
def Command.sequence (steps : List (Command domains → Command domains))
    (tail : Command domains) : Command domains :=
  steps.foldr (fun step next => step next) tail

/-- 每个条目给出一条执行流的编号和入口命令。 -/
abbrev Program (domains : Domains) := List (Nat × Command domains)

inductive Cell (domains : Domains) where
  | uninit
  | stored (value : Value domains)

-- none 表示地址尚未分配。Patch 用于记录读取或写入的地址和内容。
abbrev Memory (domains : Domains) := Nat → Option (Cell domains)
abbrev Patch (domains : Domains) := List (Nat × Cell domains)

structure Hardware (domains : Domains) where
  -- 执行流、管道和同步方向
  available_stream (stream : Nat) : Prop
  data_pipes (stream : Nat) : List Nat
  local_edge (stream source target : Nat) : Prop
  block_edge (sender source receiver : Nat) (target : Endpoint) : Bool
  has_space (stream space : Nat) : Prop
  barrier_allowed (stream : Nat) (scope : Barrier) : Prop
  accessible (stream address : Nat) : Prop

  -- 标量操作给出参数类型和结果类型，异步操作只给出参数类型。
  scalar_signature (opcode : Nat) : Option (List Category × Category)
  issue_signature (stream pipe opcode : Nat) : Option (List Category)
  scalar_eval (stream opcode : Nat) (args : List (Value domains)) : Option (Value domains)
  allocation (stream space : Nat) (dims : List Int) (addresses : List Nat)
    (view : domains.view_type) : Prop

  -- 发射时确定读取和写入的地址。完成时检查输入快照和实际写入。
  footprint (stream pipe opcode : Nat) (args : List (Value domains)) :
    Option (List Nat × List Nat)
  evaluate (stream pipe opcode : Nat) (args : List (Value domains))
    (inputs writes : Patch domains) : Prop

def endpoint_ok (hw : Hardware domains) (stream : Nat) : Endpoint → Prop
  | .data pipe => pipe ∈ hw.data_pipes stream
  | .scalarEnd => True

structure ValidHardware (hw : Hardware domains) : Prop where
  pipes_unique : ∀ stream, (hw.data_pipes stream).Nodup
  local_pipes : ∀ stream source target, hw.local_edge stream source target →
    source ∈ hw.data_pipes stream ∧ target ∈ hw.data_pipes stream
  block_pipes : ∀ sender source receiver target,
    hw.block_edge sender source receiver target = true →
    sender ≠ receiver ∧ source ∈ hw.data_pipes sender ∧ endpoint_ok hw receiver target
  barrier_pipe : ∀ stream pipe, hw.barrier_allowed stream (.pipe pipe) →
    pipe ∈ hw.data_pipes stream
  scalar_typed : ∀ stream opcode args result, hw.scalar_eval stream opcode args = some result →
    hw.scalar_signature opcode = some (args.map category_of, category_of result)
  allocation_local : ∀ stream space dims addresses view,
    hw.allocation stream space dims addresses view →
    hw.has_space stream space ∧ addresses.Nodup ∧ ∀ addr ∈ addresses, hw.accessible stream addr
  footprint_sets : ∀ stream pipe opcode args reads writes,
    hw.footprint stream pipe opcode args = some (reads, writes) →
    reads.Nodup ∧ writes.Nodup ∧ ∀ addr ∈ reads ++ writes, hw.accessible stream addr

def update {α : Type} (table : Nat → α) (key : Nat) (value : α) (index : Nat) :=
  if index == key then value else table index

def traverse {α β : Type} (f : α → Option β) : List α → Option (List β)
  | [] => some []
  | x :: xs => do return (← f x) :: (← traverse f xs)

abbrev Environment (domains : Domains) := Nat → Option (Value domains)

def lookup (env : Environment domains) : Operand domains → Option (Value domains)
  | .literal value => some value
  | .var name => env name

def integer : Value domains → Option Int
  | .int z => some z
  | _ => none

abbrev Context := Nat → Option Category

def typeof (context : Context) : Operand domains → Option Category
  | .literal value => some (category_of value)
  | .var name => context name

def endpoints_ok (hw : Hardware domains) (active : List Nat) (stream : Nat)
    (mode : Signal) (source : Nat) (target : Endpoint) : Prop :=
  match mode, target with
  | .localSet, .data dest | .localWait, .data dest =>
    source ∈ hw.data_pipes stream ∧ dest ∈ hw.data_pipes stream ∧ hw.local_edge stream source dest
  | .blockSet, _ =>
    source ∈ hw.data_pipes stream ∧ ∃ receiver ∈ active, receiver ≠ stream ∧
      hw.block_edge stream source receiver target = true ∧ endpoint_ok hw receiver target
  | .blockWait, _ =>
    endpoint_ok hw stream target ∧ ∃ sender ∈ active, sender ≠ stream ∧
      source ∈ hw.data_pipes sender ∧ hw.block_edge sender source stream target = true
  | _, _ => False

def typed (hw : Hardware domains) (active : List Nat) (stream : Nat) (context : Context) :
    Command domains → Prop
  | .end => True
  | .ret args => ∃ types, traverse (typeof context) args = some types
  | .scalar dest opcode args next =>
    ∃ types result, traverse (typeof context) args = some types ∧
      hw.scalar_signature opcode = some (types, result) ∧ context dest = none ∧
      typed hw active stream (update context dest (some result)) next
  | .alloc dest space dims next =>
    hw.has_space stream space ∧
    traverse (typeof context) dims = some (List.replicate dims.length .int) ∧
    context dest = none ∧ typed hw active stream (update context dest (some .view)) next
  | .issue pipe opcode args next =>
    pipe ∈ hw.data_pipes stream ∧
    (∃ types, traverse (typeof context) args = some types ∧
      hw.issue_signature stream pipe opcode = some types) ∧
    typed hw active stream context next
  | .sync mode source target flag next =>
    typeof context flag = some .event ∧ endpoints_ok hw active stream mode source target ∧
    typed hw active stream context next
  | .barrier scope next =>
    hw.barrier_allowed stream scope ∧
    (match scope with | .pipe pipe => pipe ∈ hw.data_pipes stream | .all => True) ∧
    typed hw active stream context next
  | .branch test yes no next =>
    typeof context test = some .bool ∧
    typed hw active stream context yes ∧ typed hw active stream context no ∧
    typed hw active stream context next
  | .forLoop index lo hi stride body next =>
    traverse (typeof context) [lo, hi, stride] = some [.int, .int, .int] ∧ context index = none ∧
    typed hw active stream (update context index (some .int)) body ∧
    typed hw active stream context next

def well_formed (hw : Hardware domains) (params : Nat → Context) (program : Program domains) :=
  let streams := program.map Prod.fst
  ValidHardware hw ∧ streams.Nodup ∧ (∀ stream ∈ streams, hw.available_stream stream) ∧
    ∀ entry ∈ program,
      let (stream, command) := entry
      typed hw streams stream (params stream) command

end CoreTrace
