import CoreLanguage.Axiomatic.Origins
import CoreLanguage.Axiomatic.ResourceExamples

namespace CoreTrace.OriginExamples
open ResourceExamples

-- 两个发射连 opcode、实参和访问范围也完全相同。
def copies : Program D :=
  let issue : Command D → Command D := Command.issue 0 0 [.literal (.view 0), .literal (.view 1)]
  [(0,issue (issue (.ret [])))]

def issued : List (Event D) := List.replicate 2 (.issued 0 (.submit 0 (copy 0 1)))
def finish (j : Nat) : Event D := .done 0 0 j (copy 0 1) [(1,word 0)]

theorem either_order (reverse : Bool) :
    let t := issued ++ [finish (if reverse then 1 else 0),finish 0]
    trace_semantics hw alloc copies env mem t ∧ terminated hw alloc copies env mem t := by
  cases reverse <;> refine ⟨⟨⟨?_,?_⟩,checked_laws ?_⟩,?_,?_⟩
  all_goals first
    | (intro sc m; obtain rfl := List.mem_singleton.mp m; exact ⟨[],rfl⟩)
    | (intro sc m; obtain rfl := List.mem_singleton.mp m; rfl)
    | (intro s p; match s,p with | 0,0 | 0,_+1 | _+1,_ => rfl)
    | simp [issued,finish,owner,copies,checked,allowed,queue_law,flag_law,flag_ok,memory_law,
        access_law,data_law,snapshot,copy,hw,after,arrival,initial,mem,commit,update,traverse,
        sample,position_ok,open_item,remove_at]

theorem moved :
    let q := Origins.replay hw issued
    q.identify (finish 1) = some (.done ⟨0,1⟩ 0) ∧
    (q.advance hw (finish 1)).identify (finish 0) = some (.done ⟨0,0⟩ 0) ∧
    q.identify (finish 0) = some (.done ⟨0,0⟩ 0) ∧
    (q.advance hw (finish 0)).identify (finish 0) = some (.done ⟨0,1⟩ 0) ∧
    (q.advance hw (finish 0)).identify (finish 1) = none :=
  ⟨rfl,rfl,rfl,rfl,rfl⟩

theorem stale_position :
    ¬ queue_law (history hw [0] (initial mem) (issued ++ [finish 0])) (finish 1) := by
  intro h
  have bad : none = some (copy 0 1) := h.1
  contradiction

def bar : Event D := .issued 0 (.fence .all)
def release (p : Nat) : Event D := .done 0 p 0 .barItem []

-- 控制、分配、标量等待均占用发射序号且不入队。这里只检查来源，不假定令牌存在。
theorem issue_only :
    let q := Origins.replay hw [.issued 0 .control,.issued 1 .control,
      .issued 0 (.reserve 0 [1024] [4] 4),.issued 0 (.scalarWait 0 9)]
    q.identify bar = some (.issue ⟨0,3⟩) ∧ q.identify (.issued 1 .control) = some (.issue ⟨1,1⟩) ∧
      (∀ s p, q.pending s p = []) := ⟨rfl,rfl,fun _ _ => rfl⟩

theorem all_pipes :
    let q := Origins.replay hw [bar]
    q.identify (release 1) = some (.done ⟨0,0⟩ 1) ∧
    (q.advance hw (release 1)).identify (release 0) = some (.done ⟨0,0⟩ 0) ∧
    (q.advance hw (release 1)).identify (release 1) = none ∧
    A_sync hw [0] (initial mem) [bar,release 1,release 0] := by
  refine ⟨rfl,rfl,rfl,(checked_laws ?_).1⟩
  exact ⟨⟨trivial,rfl,trivial,trivial⟩,⟨⟨rfl,rfl⟩,rfl,rfl,trivial⟩,
    ⟨⟨rfl,rfl⟩,rfl,rfl,trivial⟩,trivial⟩

end CoreTrace.OriginExamples
