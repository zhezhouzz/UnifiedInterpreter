import CoreLanguage.Axiomatic.AVEEvents
import CoreLanguage.Axiomatic.ResourceExamples

namespace CoreTrace.VFExamples
open VF
open ResourceExamples (D)

-- 以单个元素为视图单位。把地址 0 的值写到地址 1，随后重新读取地址 1。
def layout : AVE.Layout := ⟨1,[(0,[4])]⟩
def ops (gap : List AVE.Instruction) : List AVE.Instruction :=
  [("arith.constant",[0,0]),("arith.constant",[1,1]),("ave.hir.pge",[2]),
   ("ave.hir.vload",[3,0,0]),("ave.hir.masked_store",[0,1,2,3])] ++
    gap ++ [("ave.hir.vload",[4,0,1])]

def body (gap : List AVE.Instruction) := AVE.effects Arithmetic.natural layout (ops gap)
def call : Item D := .operation 7 [.view 0,.view 1] [0,1] [1]
def copy : Item D := .operation 0 [.view 2,.view 3] [2] [3]

def hw : Hardware D := { ResourceExamples.hw with
  footprint := fun stream pipe op args =>
    if op = 7 then some ([0,1],[1]) else ResourceExamples.hw.footprint stream pipe op args }

def machine (gap : List AVE.Instruction) (valid : (body gap (fun _ => none)).isSome = true) :
    Machine D Nat where
  stream := 0
  pipe := 0
  item := call
  operation := ⟨_,_,_,_,rfl⟩
  code := ((body gap (fun _ => none)).get valid).code
  read mem addr := do
    let some (.stored (.int n)) := mem addr.2 | none
    return n.toNat
  write mem addr v := some (update mem addr.2 (some (.stored (.int v))))
  value samples a := do
    let effects ← body gap samples
    let value ← effects.stores.lookup a
    value

def fenced := machine [("ave.hir.membar",[1])] (by decide +kernel)
def plain := machine [] (by decide +kernel)
def reverseFence := machine [("ave.hir.membar",[2])] (by decide +kernel)

def memory : Memory D := fun i => some (.stored (.int (if i = 0 then 9 else 2)))
def ready : State D Nat :=
  { obs := { initial memory with pending := fun s p =>
      if s == 0 then if p == 0 then [call] else if p == 1 then [copy] else [] else [] } }

theorem code : fenced.code =
    ⟨[.load (0,0),.load (0,1),.store (0,1)],[⟨.vst_vld,[.load (0,0),.store (0,1)],0⟩]⟩ := rfl

def load : VF.Event D Nat := .internal 0 (.load (0,0)) (some 9)
def store : VF.Event D Nat := .internal 0 (.store (0,1)) (some 9)
def fence : VF.Event D Nat := .internal 0 (.membar .vst_vld 0) none
def reload (v : Nat) : VF.Event D Nat := .internal 0 (.load (0,1)) (some v)
def dma : VF.Event D Nat := .outer (.done 0 1 0 copy [(3,.stored (.int 2))])
def retire : VF.Event D Nat := .outer (.done 0 0 0 call [])
abbrev valid (m : Machine D Nat) := VF.step m hw [0]

theorem wait_blocks_load (n : Nat) (s : State D Nat)
    (q : s.obs.pending 0 0 = [.waitItem false 1 n,call]) : ¬ valid fenced s load := by
  intro legal
  have head : (s.obs.pending 0 0)[0]? = some call := legal.2.1.1
  simp [q,call] at head

theorem pipe_barrier_blocks_load (s : State D Nat)
    (q : s.obs.pending 0 0 = [.barItem,call]) : ¬ valid fenced s load := by
  intro legal
  have head : (s.obs.pending 0 0)[0]? = some call := legal.2.1.1
  simp [q,call] at head

theorem set_waits_for_call (s : State D Nat) :
    ¬ valid fenced s (.outer (.done 0 0 1 (.setItem false (.data 1) 0) [])) :=
  fun legal => Bool.noConfusion legal.2.1.1.2

theorem wrong_epoch : ¬ valid fenced ready (.internal 1 (.load (0,0)) (some 9)) :=
  fun legal => Nat.noConfusion legal.1.1

theorem no_duplicate : ¬ valid fenced (next fenced hw [0] ready load) load :=
  fun legal => legal.1.2.2 (.inl rfl)

theorem no_early_retire : ¬ valid fenced ready retire :=
  fun legal => legal.1 rfl |>.2 (.load (0,0)) (by exact .head _)

theorem no_invented_access : ¬ valid fenced ready (.internal 0 (.load (0,2)) (some 2)) := by
  intro legal
  have mem : Tag.load (0,2) ∈ [Tag.load (0,0),.load (0,1),.store (0,1),.membar .vst_vld 0] :=
    legal.1.2.1
  exact (by decide : ¬ Tag.load (0,2) ∈ [Tag.load (0,0),.load (0,1),.store (0,1),.membar .vst_vld 0]) mem

theorem missing_operand : ¬ valid fenced ready store :=
  fun legal => (by decide : (none : Option Nat) ≠ some 9) legal.2.2.2

theorem store_before_fence : ¬ valid fenced ready fence := by
  intro legal
  exact (legal.2.1.2 ⟨.vst_vld,[.load (0,0),.store (0,1)],0⟩ (.head _)).1 rfl
    (.store (0,1)) (.tail _ (.head _)) rfl

theorem fence_before_reload : ¬ valid fenced ready (reload 2) := by
  intro legal
  exact (legal.2.1.2 ⟨.vst_vld,[.load (0,0),.store (0,1)],0⟩ (.head _)).2 rfl (by decide)

theorem no_fence_permits_old : valid plain ready (reload 2) := by
  exact ⟨⟨rfl,.tail _ (.head _),id⟩,⟨rfl,fun _ h => by contradiction⟩,⟨rfl,rfl⟩,trivial⟩

theorem other_direction_permits_old : valid reverseFence ready (reload 2) := by
  refine ⟨⟨rfl,.tail _ (.head _),id⟩,⟨rfl,?_⟩,⟨rfl,rfl⟩,trivial⟩
  intro f hf
  obtain rfl := List.mem_singleton.mp (show f ∈ [Fence.mk .vld_vst [.load (0,0),.store (0,1)] 0] from hf)
  exact ⟨fun eq => by contradiction,fun eq => by contradiction⟩

theorem stale_after_store : ¬ valid fenced (VF.history fenced hw [0] ready [load,store,fence]) (reload 2) :=
  fun legal => (by decide : (some 9 : Option Nat) ≠ some 2) legal.2.2.1.2

-- 搬运在向量读取和写入之间完成。屏障消费本次调用的写入，重新读取实际的新值。
theorem interleaved : Steps fenced hw [0] ready [load,dma,store,fence,reload 9,retire] := by
  refine ⟨⟨⟨rfl,.head _,id⟩,⟨rfl,?_⟩,⟨rfl,rfl⟩,trivial⟩,
    ⟨fun eq => by contradiction,⟨⟨rfl,rfl⟩,rfl⟩,?_,fun _ => ⟨_,rfl,2,3,_,rfl,rfl,rfl⟩⟩,
    ⟨⟨rfl,.tail _ (.tail _ (.head _)),?_⟩,⟨rfl,?_⟩,⟨9,rfl,rfl⟩,rfl⟩,
    ⟨⟨rfl,.tail _ (.tail _ (.tail _ (.head _))),?_⟩,⟨rfl,?_⟩,rfl,trivial⟩,
    ⟨⟨rfl,.tail _ (.head _),?_⟩,⟨rfl,?_⟩,⟨rfl,rfl⟩,trivial⟩,
    ⟨fun _ => ⟨rfl,?_⟩,⟨⟨rfl,rfl⟩,rfl⟩,fun h => by contradiction,fun h => by contradiction⟩,trivial⟩
  case refine_2 =>
    intro _
    refine ⟨fun a _ => ⟨trivial,_,rfl⟩,by simp,by simp⟩
  all_goals simp [VF.ordered,source,target,Fence.tag,VF.next,VF.record,VF.retiring,load,store,
    ready,dma,copy,fence,reload,code,Code.tags,show fenced.pipe = 0 from rfl] <;> grind

def program : Program D :=
  [(0, .issue 0 7 [.literal (.view 0),.literal (.view 1)]
    (.issue 1 0 [.literal (.view 2),.literal (.view 3)] (.ret [])))]
def issued : List (VF.Event D Nat) :=
  [.outer (.issued 0 (.submit 0 call)),.outer (.issued 0 (.submit 1 copy))]
def trace := issued ++ [load,dma,store,fence,reload 9,retire]

-- 直接从控制程序到终止，同时检查投影中 DMA 完成在 VF 完成之前。
theorem full_trace :
    VF.trace_semantics fenced hw ResourceExamples.alloc program ResourceExamples.env memory trace ∧
    VF.terminated fenced hw ResourceExamples.alloc program ResourceExamples.env memory trace ∧
    CoreTrace.A_sync hw [0] (initial memory) (project trace) := by
  have plan : control_plan hw ResourceExamples.alloc 0 program[0].2 (ResourceExamples.env 0) =
      (issued_by 0 (project trace),true) := rfl
  have before : VF.history fenced hw [0] (VF.start memory) issued = ready := by
    unfold VF.history issued ready
    simp only [List.foldl_cons,List.foldl_nil,VF.next,retiring,Bool.false_eq_true,if_false]
    congr 2
    apply Observations.ext
    · funext s p
      match s,p with
      | 0,0 | 0,1 | 0,_+2 | _+1,_ => rfl
    · rfl
    · rfl
  have valid : VF.trace_semantics fenced hw ResourceExamples.alloc program ResourceExamples.env memory trace := by
    refine (VF.legal_iff ..).mpr ⟨⟨?_,?_⟩,by rw [code]; decide,(steps_append ..).mpr ⟨?_,?_⟩⟩
    · intro entry m; obtain rfl := List.mem_singleton.mp m
      exact ⟨[],by rw [List.append_nil]; exact congrArg Prod.fst plan⟩
    · simp [trace,issued,project,dma,load,store,fence,reload,retire,owner,program]
    · exact ⟨⟨fun h => by contradiction,⟨trivial,rfl⟩,fun _ => trivial,fun _ => trivial⟩,
        ⟨fun h => by contradiction,⟨trivial,rfl⟩,fun _ => trivial,fun _ => trivial⟩,trivial⟩
    · change Steps fenced hw [0] (VF.history fenced hw [0] (VF.start memory) issued) _
      rw [before]
      exact interleaved
  refine ⟨valid,⟨?_,?_⟩,sync_projection fenced hw [0] (VF.start memory) _ valid.2.1⟩
  · intro entry m; obtain rfl := List.mem_singleton.mp m; exact plan
  · intro s p
    match s,p with
    | 0,0 | 0,1 | 0,_+2 | _+1,_ => rfl

end CoreTrace.VFExamples
