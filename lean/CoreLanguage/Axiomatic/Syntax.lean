import Std

namespace CoreTrace

structure Domains where
  float_type : Type
  view_type : Type

inductive Value (D : Domains) where
  | int (z : Int)
  | float (x : D.float_type)
  | bool (b : Bool)
  | event (e : Nat)
  | view (v : D.view_type)

inductive Category where
  | int | float | bool | event | view
  deriving DecidableEq

variable {D : Domains}

def category_of : Value D → Category
  | .int _ => .int
  | .float _ => .float
  | .bool _ => .bool
  | .event _ => .event
  | .view _ => .view

inductive Operand (D : Domains) where
  | literal (v : Value D)
  | var (x : Nat)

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

inductive Command (D : Domains) where
  | ret (vs : List (Operand D))
  | end
  | scalar (x op : Nat) (vs : List (Operand D)) (next : Command D)
  | alloc (x space : Nat) (dims : List (Operand D)) (next : Command D)
  | issue (p f : Nat) (vs : List (Operand D)) (next : Command D)
  | sync (mode : Signal) (p : Nat) (q : Endpoint) (e : Operand D) (next : Command D)
  | barrier (b : Barrier) (next : Command D)
  | branch (test : Operand D) (yes no next : Command D)
  | forLoop (index : Nat) (lo hi stride : Operand D) (body next : Command D)

inductive Cell (D : Domains) where
  | uninit
  | stored (v : Value D)

abbrev Memory (D : Domains) := Nat → Option (Cell D)
abbrev Patch (D : Domains) := List (Nat × Cell D)

structure Hardware (D : Domains) where
  available_stream : Nat → Prop
  data_pipes : Nat → List Nat
  local_edge : Nat → Nat → Nat → Prop
  block_edge : Nat → Nat → Nat → Endpoint → Bool
  has_space : Nat → Nat → Prop
  barrier_allowed : Nat → Barrier → Prop
  accessible : Nat → Nat → Prop
  scalar_signature : Nat → Option (List Category × Category)
  issue_signature : Nat → Nat → Nat → Option (List Category)
  scalar_eval : Nat → Nat → List (Value D) → Option (Value D)
  allocation : Nat → Nat → List Int → List Nat → D.view_type → Prop
  footprint : Nat → Nat → Nat → List (Value D) → Option (List Nat × List Nat)
  evaluate : Nat → Nat → Nat → List (Value D) → Patch D → Patch D → Prop

abbrev Program (D : Domains) := List (Nat × Command D)

def endpoint_ok (h : Hardware D) (s : Nat) : Endpoint → Prop
  | .data p => p ∈ h.data_pipes s
  | .scalarEnd => True

structure ValidHardware (h : Hardware D) : Prop where
  pipes_unique : ∀ s, (h.data_pipes s).Nodup
  local_pipes : ∀ s p q, h.local_edge s p q → p ∈ h.data_pipes s ∧ q ∈ h.data_pipes s
  block_pipes : ∀ s p t q, h.block_edge s p t q = true →
    s ≠ t ∧ p ∈ h.data_pipes s ∧ endpoint_ok h t q
  barrier_pipe : ∀ s p, h.barrier_allowed s (.pipe p) → p ∈ h.data_pipes s
  scalar_typed : ∀ s f vs v, h.scalar_eval s f vs = some v →
    h.scalar_signature f = some (vs.map category_of, category_of v)
  allocation_local : ∀ s sp dims ls v, h.allocation s sp dims ls v →
    h.has_space s sp ∧ ls.Nodup ∧ ∀ a ∈ ls, h.accessible s a
  footprint_sets : ∀ s p f vs r w, h.footprint s p f vs = some (r,w) →
    r.Nodup ∧ w.Nodup ∧ ∀ a ∈ r ++ w, h.accessible s a

def update {α : Type} (f : Nat → α) (x : Nat) (v : α) (y : Nat) :=
  if y == x then v else f y

def traverse {α β : Type} (f : α → Option β) : List α → Option (List β)
  | [] => some []
  | x :: xs => do return (← f x) :: (← traverse f xs)

def lookup (env : Nat → Option (Value D)) : Operand D → Option (Value D)
  | .literal a => some a
  | .var x => env x

def integer : Value D → Option Int
  | .int z => some z
  | _ => none

abbrev Context := Nat → Option Category

def typeof (g : Context) : Operand D → Option Category
  | .literal a => some (category_of a)
  | .var x => g x

def endpoints_ok (h : Hardware D) (active : List Nat) (s : Nat)
    (mode : Signal) (p : Nat) (q : Endpoint) : Prop :=
  match mode, q with
  | .localSet, .data r | .localWait, .data r =>
    p ∈ h.data_pipes s ∧ r ∈ h.data_pipes s ∧ h.local_edge s p r
  | .blockSet, _ => p ∈ h.data_pipes s ∧ ∃ t ∈ active, t ≠ s ∧
    h.block_edge s p t q = true ∧ endpoint_ok h t q
  | .blockWait, _ => endpoint_ok h s q ∧ ∃ t ∈ active, t ≠ s ∧
    p ∈ h.data_pipes t ∧ h.block_edge t p s q = true
  | _, _ => False

def typed (h : Hardware D) (active : List Nat) (s : Nat) (g : Context) :
    Command D → Prop
  | .end => True
  | .ret vs => ∃ ts, traverse (typeof g) vs = some ts
  | .scalar x f vs n => ∃ ts t, traverse (typeof g) vs = some ts ∧
    h.scalar_signature f = some (ts,t) ∧ g x = none ∧ typed h active s (update g x (some t)) n
  | .alloc x m vs n => h.has_space s m ∧
    traverse (typeof g) vs = some (List.replicate vs.length .int) ∧
    g x = none ∧ typed h active s (update g x (some .view)) n
  | .issue p f vs n => p ∈ h.data_pipes s ∧
    (∃ ts, traverse (typeof g) vs = some ts ∧ h.issue_signature s p f = some ts) ∧
    typed h active s g n
  | .sync mode p q e n => typeof g e = some .event ∧ endpoints_ok h active s mode p q ∧
    typed h active s g n
  | .barrier b n => h.barrier_allowed s b ∧
    (match b with | .pipe p => p ∈ h.data_pipes s | .all => True) ∧ typed h active s g n
  | .branch v y z n => typeof g v = some .bool ∧ typed h active s g y ∧
    typed h active s g z ∧ typed h active s g n
  | .forLoop x lo hi k body n =>
    traverse (typeof g) [lo,hi,k] = some [.int,.int,.int] ∧ g x = none ∧
    typed h active s (update g x (some .int)) body ∧ typed h active s g n

def well_formed (h : Hardware D) (params : Nat → Context) (P : Program D) :=
  let streams := P.map Prod.fst
  ValidHardware h ∧ streams.Nodup ∧ (∀ s ∈ streams, h.available_stream s) ∧
    ∀ sc ∈ P, typed h streams sc.1 (params sc.1) sc.2

end CoreTrace
