import CoreLanguage.Axiomatic.AVE
import CoreLanguage.Axiomatic.Serial

namespace CoreTrace.AVE

variable {α : Type}

def call (arith : Arithmetic α) (layout : Layout) (ops : List Instruction) (start final : State α) :=
  Serial.call (step arith layout) ops start final

theorem call_iff (arith : Arithmetic α) (layout : Layout) (ops : List Instruction)
    (start final : State α) :
    call arith layout ops start final ↔ ops.foldlM (step arith layout) start = some final :=
  Serial.call_iff _ _ _ _

end CoreTrace.AVE
