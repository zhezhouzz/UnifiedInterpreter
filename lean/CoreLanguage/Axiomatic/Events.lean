import CoreLanguage.Axiomatic.Syntax

namespace CoreTrace

inductive Item (domains : Domains) where
  | operation (opcode : Nat) (args : List (Value domains)) (reads writes : List Nat)
  | setItem (cross : Bool) (target : Endpoint) (event : Nat)
  | waitItem (cross : Bool) (source event : Nat)
  | barItem

inductive Action (domains : Domains) where
  | control
  | reserve (space : Nat) (dims : List Int) (addresses : List Nat) (view : domains.view_type)
  | submit (pipe : Nat) (item : Item domains)
  | fence (scope : Barrier)
  | scalarWait (source event : Nat)

inductive Event (domains : Domains) where
  | issued (stream : Nat) (action : Action domains)
  | done (stream pipe position : Nat) (item : Item domains) (writes : Patch domains)

-- 布尔值记录控制序列能否正常结束。分配器按执行流和分配序号返回地址与视图。
abbrev Plan (domains : Domains) := List (Action domains) × Bool
abbrev Allocator (domains : Domains) :=
  (stream allocationIndex : Nat) → Option (List Nat × domains.view_type)

variable {domains : Domains}

def stop : Plan domains := ([], false)
def finish : Plan domains := ([], true)
def emit (action : Action domains) (tail : Plan domains) : Plan domains :=
  let (actions, finished) := tail
  (action :: actions, finished)

def iterations (lo hi stride : Int) : List Int :=
  let distance := if 0 < stride then hi - lo else lo - hi
  let width := (stride.natAbs : Int)
  (List.range ((distance + width - 1) / width).toNat).map fun i : Nat => lo + i * stride

-- 分支和循环结束时，onEnd 只接收下一次分配的序号。局部变量保留在各自的作用域内。
def stream_plan (hw : Hardware domains) (alloc : Allocator domains) (stream : Nat)
    (cmd : Command domains) (env : Environment domains) (onEnd : Nat → Plan domains)
    (fresh : Nat) : Plan domains :=
  let values := traverse (lookup env)
  match cmd with
  | .end => onEnd fresh
  | .ret results => if (values results).isSome then finish else stop
  | .scalar dest opcode args next =>
    match (values args).bind (hw.scalar_eval stream opcode) with
    | some result =>
      let nextEnv := update env dest (some result)
      emit .control (stream_plan hw alloc stream next nextEnv onEnd fresh)
    | none => stop
  | .alloc dest space dims next =>
    let sizes := traverse (fun dim => (lookup env dim).bind integer) dims
    match sizes, alloc stream fresh with
    | some shape, some (addresses, view) =>
      let nextEnv := update env dest (some (.view view))
      emit (.reserve space shape addresses view)
        (stream_plan hw alloc stream next nextEnv onEnd (fresh + 1))
    | _, _ => stop
  | .issue pipe opcode args next =>
    match values args with
    | some inputs =>
      match hw.footprint stream pipe opcode inputs with
      | some (reads, writes) =>
        let item := Item.operation opcode inputs reads writes
        emit (.submit pipe item) (stream_plan hw alloc stream next env onEnd fresh)
      | none => stop
    | none => stop
  | .sync mode source target event next =>
    let tail := stream_plan hw alloc stream next env onEnd fresh
    match lookup env event with
    | some (.event flag) =>
      -- set 进入源管道，wait 进入目标管道。标量等待在发射时处理。
      match mode, target with
      | .localSet, .data dest => emit (.submit source (.setItem false (.data dest) flag)) tail
      | .blockSet, _ => emit (.submit source (.setItem true target flag)) tail
      | .localWait, .data dest => emit (.submit dest (.waitItem false source flag)) tail
      | .blockWait, .data dest => emit (.submit dest (.waitItem true source flag)) tail
      | .blockWait, .scalarEnd => emit (.scalarWait source flag) tail
      | _, _ => stop
    | _ => stop
  | .barrier scope next =>
    emit (.fence scope) (stream_plan hw alloc stream next env onEnd fresh)
  | .branch test yes no next =>
    match lookup env test with
    | some (.bool condition) =>
      let resume := stream_plan hw alloc stream next env onEnd
      emit .control (if condition then stream_plan hw alloc stream yes env resume fresh
                     else stream_plan hw alloc stream no env resume fresh)
    | _ => stop
  | .forLoop index lo hi stride body next =>
    match values [lo, hi, stride] with
    | some [.int start, .int limit, .int step] =>
      if step == 0 then stop else
        let runBody := fun value rest ordinal =>
          let bodyEnv := update env index (some (.int value))
          emit .control (stream_plan hw alloc stream body bodyEnv rest ordinal)
        let exitLoop := fun ordinal =>
          emit .control (stream_plan hw alloc stream next env onEnd ordinal)
        (iterations start limit step).foldr runBody exitLoop fresh
    | _ => stop
termination_by structural cmd

def control_plan (hw : Hardware domains) (alloc : Allocator domains) (stream : Nat)
    (cmd : Command domains) (env : Environment domains) :=
  stream_plan hw alloc stream cmd env (fun _ => finish) 0

def owner : Event domains → Nat
  | .issued stream _ | .done stream .. => stream

def issued_by (stream : Nat) (trace : List (Event domains)) :=
  trace.flatMap fun event => match event with
    | .issued sender action => if stream == sender then [action] else []
    | _ => []

theorem issued_append (stream : Nat) (first rest : List (Event domains)) :
    issued_by stream (first ++ rest) = issued_by stream first ++ issued_by stream rest :=
  List.flatMap_append

def is_prefix {α : Type} (xs ys : List α) := ∃ rest, ys = xs ++ rest

def candidate (hw : Hardware domains) (alloc : Allocator domains) (program : Program domains)
    (env : Nat → Environment domains) (trace : List (Event domains)) :=
  (∀ entry ∈ program,
    let (stream, command) := entry
    let actions := (control_plan hw alloc stream command (env stream)).1
    is_prefix (issued_by stream trace) actions) ∧
  ∀ event ∈ trace, owner event ∈ program.map Prod.fst

end CoreTrace
