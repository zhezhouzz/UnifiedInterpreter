import Refinement

register_option rope.useBundledProjection : Bool := {
  defValue := false
  descr := "Check the RoPE projection shipped with the Lean project"
}

namespace RoPE.Compiled
open CoreTrace Pipeline General

abbrev Instructions := List (String × List String)
abbrev Control := Instructions × Instructions × Instructions
abbrev Projection := (List Nat × Control) × List AVE.Instruction

def protocol : Control :=
  let before := [("hivm.hir.set_flag", ["MTE3", "MTE2"])]
  let body := [
    ("hivm.hir.wait_flag", ["MTE3", "MTE2"]),
    ("hivm.hir.load", ["X", "x"]),
    ("hivm.hir.load", ["CS", "cs"]),
    ("hivm.hir.set_flag", ["MTE2", "V"]),
    ("hivm.hir.wait_flag", ["MTE2", "V"]),
    ("func.call", ["cs", "x"]),
    ("hivm.hir.set_flag", ["V", "MTE3"]),
    ("hivm.hir.wait_flag", ["V", "MTE3"]),
    ("hivm.hir.store", ["x", "OUT"]),
    ("hivm.hir.set_flag", ["MTE3", "MTE2"])
  ]
  let afterLoop := [("hivm.hir.wait_flag", ["MTE3", "MTE2"]), ("hivm.hir.pipe_barrier", [])]
  (before, body, afterLoop)

def pipe : String → Option Nat
  | "MTE2" => some Pipe.mte2
  | "V" => some Pipe.vec
  | "MTE3" => some Pipe.mte3
  | _ => none

variable {Tile : Type}

def decode (instr : String × List String) (next : Command (rotaryDomains Tile)) :
    Option (Command (rotaryDomains Tile)) :=
  match instr with
  | ("hivm.hir.load", ["X", "x"]) => some (.issue Pipe.mte2 Op.loadX [.var 0] next)
  | ("hivm.hir.load", ["CS", "cs"]) => some (.issue Pipe.mte2 Op.loadCS [.var 0] next)
  | ("func.call", ["cs", "x"]) => some (.issue Pipe.vec Op.rotate [] next)
  | ("hivm.hir.store", ["x", "OUT"]) => some (.issue Pipe.mte3 Op.store [.var 0] next)
  | ("hivm.hir.set_flag", [src, dst]) => do return sync .localSet (← pipe src) (← pipe dst) next
  | ("hivm.hir.wait_flag", [src, dst]) => do return sync .localWait (← pipe src) (← pipe dst) next
  | ("hivm.hir.pipe_barrier", []) => some (.barrier .all next)
  | _ => none

def lower (shape : Shape) (blockId : Fin shape.grid) (control : Control) :
    Option (Program (rotaryDomains Tile)) := do
  let (before, inside, afterLoop) := control
  let body ← inside.foldrM decode .end
  let exitLoop ← afterLoop.foldrM decode (.ret [])
  let loop := Command.forLoop 0 (lit blockId) (lit shape.tiles) (lit shape.grid) body exitLoop
  let program ← before.foldrM decode loop
  return [(0, program)]

theorem lower_protocol (shape : Shape) (blockId : Fin shape.grid) :
    lower (Tile := Tile) shape blockId protocol = some (kernel shape blockId) := by checkReduction

variable {A : Type} {control : Control} {ops : List AVE.Instruction}

def decodes (shape : Shape) (control : Control) : Prop :=
  ∀ block, (lower (Tile := Tile) shape block control).isSome = true

def decoded (shape : Shape) (ok : decodes (Tile := Tile) shape control) (block : Fin shape.grid) :
    Program (rotaryDomains Tile) :=
  (lower shape block control).get (ok block)

theorem decoded_eq (shape : Shape) (success : decodes (Tile := Tile) shape control)
    (ok : control = protocol) : decoded shape success = kernel shape := by
  funext block
  exact Option.some.inj ((Option.some_get _).trans
    (show lower (Tile := Tile) shape block control = _ by rw [ok, lower_protocol]))

def execution (body : Fine.Body A) (shape : Shape) (X CS : Nat → A)
    (ok : decodes (Tile := Block A) shape control) :=
  Fine.execution body shape X CS (decoded shape ok)

section VectorProof
open VectorCall
variable (arith : Arithmetic A) (heads : Nat)

-- 在任意具体输入上检查整个向量程序的输出和写入次序。
def computes (code : List AVE.Instruction) : Prop :=
  ∀ cs x : Block A,
    VectorCall.output arith heads code cs x =
      some ((List.range (8 * heads)).map (vectorResult arith heads cs x), writeOrder heads)

theorem values (success : succeeds arith heads ops) (proof : computes arith heads ops)
    (cs x : Block A) (i : Nat) (hi : i < 8 * heads) :
    run arith heads ops success cs x i = vectorResult arith heads cs x i := by
  have same := Option.some.inj ((run_returns _ _ _ success cs x).1.symm.trans (proof cs x))
  have atIndex := congrArg (fun pair => pair.1[i]?) same
  simpa [List.getElem?_map, List.getElem?_range, hi] using atIndex

end VectorProof

theorem execution_eq (body : Fine.Body A) (shape : Shape) (X CS : Nat → A)
    (decodedOK : decodes (Tile := Block A) shape control) (protocolOK : control = protocol) :
    execution body shape X CS decodedOK = Fine.Run body shape X CS := by
  unfold execution
  rw [decoded_eq _ _ protocolOK]

end RoPE.Compiled
