import CoreLanguage.Axiomatic.Syntax

namespace CoreTrace

inductive Item (D : Domains) where
  | operation (f : Nat) (args : List (Value D)) (reads writes : List Nat)
  | setItem (cross : Bool) (q : Endpoint) (event : Nat)
  | waitItem (cross : Bool) (source event : Nat)
  | barItem

inductive Action (D : Domains) where
  | control
  | reserve (space : Nat) (dims : List Int) (addresses : List Nat) (view : D.view_type)
  | submit (p : Nat) (i : Item D)
  | fence (b : Barrier)
  | scalarWait (source event : Nat)

inductive Event (D : Domains) where
  | issued (stream : Nat) (a : Action D)
  | done (stream pipe position : Nat) (i : Item D) (writes : Patch D)

abbrev Plan (D : Domains) := List (Action D) × Bool
abbrev Environment (D : Domains) := Nat → Option (Value D)
abbrev Allocator (D : Domains) := Nat → Nat → Option (List Nat × D.view_type)

variable {D : Domains}

def stop : Plan D := ([], false)
def finish : Plan D := ([], true)
def emit (a : Action D) (tail : Plan D) : Plan D := (a :: tail.1, tail.2)

def iterations (lo hi stride : Int) : List Int :=
  let distance := if 0 < stride then hi - lo else lo - hi
  let width := (stride.natAbs : Int)
  (List.range ((distance + width - 1) / width).toNat).map fun i : Nat => lo + i * stride

-- 分支与循环的延续只传递分配序号，局部变量保留在各自的作用域内。
def stream_plan (h : Hardware D) (alloc : Allocator D) (s : Nat) (c : Command D)
    (env : Environment D) (at_end : Nat → Plan D) (fresh : Nat) : Plan D :=
  let args := traverse (lookup env)
  match c with
  | .end => at_end fresh
  | .ret vs => if (args vs).isSome then finish else stop
  | .scalar x g vs n =>
    match (args vs).bind (h.scalar_eval s g) with
    | some v => emit .control (stream_plan h alloc s n (update env x (some v)) at_end fresh)
    | none => stop
  | .alloc x space vs n =>
    match traverse (fun v => (lookup env v).bind integer) vs, alloc s fresh with
    | some dims, some (ls,view) => emit (.reserve space dims ls view)
      (stream_plan h alloc s n (update env x (some (.view view))) at_end (fresh+1))
    | _, _ => stop
  | .issue p f vs n =>
    match args vs with
    | some av =>
      match h.footprint s p f av with
      | some (r,w) => emit (.submit p (.operation f av r w)) (stream_plan h alloc s n env at_end fresh)
      | none => stop
    | none => stop
  | .sync mode p q e n =>
    let tail := stream_plan h alloc s n env at_end fresh
    match lookup env e with
    | some (.event k) =>
      match mode, q with
      | .localSet, .data r => emit (.submit p (.setItem false (.data r) k)) tail
      | .blockSet, _ => emit (.submit p (.setItem true q k)) tail
      | .localWait, .data r => emit (.submit r (.waitItem false p k)) tail
      | .blockWait, .data r => emit (.submit r (.waitItem true p k)) tail
      | .blockWait, .scalarEnd => emit (.scalarWait p k) tail
      | _, _ => stop
    | _ => stop
  | .barrier b n => emit (.fence b) (stream_plan h alloc s n env at_end fresh)
  | .branch test yes no n =>
    match lookup env test with
    | some (.bool b) =>
      let next := stream_plan h alloc s n env at_end
      emit .control (if b then stream_plan h alloc s yes env next fresh
        else stream_plan h alloc s no env next fresh)
    | _ => stop
  | .forLoop x lo hi stride body n =>
    match args [lo,hi,stride] with
    | some [.int a,.int b,.int k] =>
      if k == 0 then stop else
        (iterations a b k).foldr (fun i rest index => emit .control
          (stream_plan h alloc s body (update env x (some (.int i))) rest index))
          (fun index => emit .control (stream_plan h alloc s n env at_end index)) fresh
    | _ => stop
termination_by structural c

def control_plan (h : Hardware D) (alloc : Allocator D) (s : Nat)
    (c : Command D) (env : Environment D) :=
  stream_plan h alloc s c env (fun _ => finish) 0

def owner : Event D → Nat
  | .issued s _ | .done s .. => s

def issued_by (s : Nat) (t : List (Event D)) :=
  t.flatMap fun e => match e with
    | .issued u a => if s == u then [a] else []
    | _ => []

theorem issued_append (s : Nat) (t u : List (Event D)) :
    issued_by s (t ++ u) = issued_by s t ++ issued_by s u := List.flatMap_append

def is_prefix {α : Type} (xs ys : List α) := ∃ rest, ys = xs ++ rest

def candidate (h : Hardware D) (alloc : Allocator D) (P : Program D)
    (env : Nat → Environment D) (t : List (Event D)) :=
  (∀ sc ∈ P, is_prefix (issued_by sc.1 t) (control_plan h alloc sc.1 sc.2 (env sc.1)).1) ∧
  ∀ e ∈ t, owner e ∈ P.map Prod.fst

end CoreTrace
