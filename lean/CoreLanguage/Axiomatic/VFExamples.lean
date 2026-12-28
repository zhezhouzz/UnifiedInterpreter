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

def call : Item D := .operation 7 [.view 0,.view 1] [0,1] [1]
def copy : Item D := .operation 0 [.view 2,.view 3] [2] [3]

def hw : Hardware D := { ResourceExamples.hw with
  available_stream := fun s => s < 2
  footprint := fun stream pipe op args =>
    match op with
    | 7 => some ([0,1],[1])
    | 8 => some ([0,1],[0])
    | 9 => some ([1],[])
    | _ => ResourceExamples.hw.footprint stream pipe op args }

def function (xs : List AVE.Instruction) (ok : (AVE.dependencies layout xs).isSome = true) :
    VF.Function D Nat where
  code := (AVE.dependencies layout xs).get ok
  read mem addr := do
    let some (.stored (.int n)) := mem addr.2 | none
    return n.toNat
  write mem _ addr v := some (update mem addr.2 (some (.stored (.int v))))
  stores := AVE.storeFunctions Arithmetic.natural layout xs

def reader := function [("arith.constant",[0,1]),("ave.hir.vload",[1,0,0])] (by decide +kernel)
def readerItem : Item D := .operation 9 [.view 1,.view 1] [1] []

def machine (f : VF.Function D Nat) : Machine D Nat where
  pipe _ := 0
  resolve
    | _,7,[.view 0,.view 1],[0,1],[1] => some f
    | _,9,[.view 1,.view 1],[1],[] => some reader
    | _,_,_,_,_ => none

def fn := function (ops [("ave.hir.membar",[1])]) (by decide +kernel)
def fenced := machine fn
def plain := machine (function (ops []) (by decide +kernel))
def reverseFn := function (ops [("ave.hir.membar",[2])]) (by decide +kernel)
def reverseFence := machine reverseFn

def memory : Memory D := fun i => some (.stored (.int (if i = 0 then 9 else 2)))
abbrev Ev := VF.Event D Nat
def c : Call D := ⟨⟨0,0⟩,call⟩
def submit (s p : Nat) (i : Item D) : Ev := .outer (.issued s (.submit p i))
def issued := [submit 0 0 call,submit 0 1 copy]
def ready := VF.history fenced hw [0] (VF.start memory) issued

theorem code : fn.code =
    ⟨[(0,0,0),(3,0,1)],[(1,(0,1),[0])],[⟨2,.vst_vld,[.load 0 (0,0),.store 1 (0,1)]⟩],[],[]⟩ := rfl

def load : Ev := .internal c (.load 0 (0,0)) (some 9)
def store : Ev := .internal c (.store 1 (0,1)) (some 9)
def fence : Ev := .internal c (.membar 2 .vst_vld) none
def reload (v : Nat) : Ev := .internal c (.load 3 (0,1)) (some v)
def dma : Ev := .outer (.done 0 1 0 copy [(3,.stored (.int 2))])
def retire : Ev := .outer (.done 0 0 0 call [])
abbrev valid (m : Machine D Nat) := VF.step m hw [0]

theorem wait_blocks_load (n k : Nat) (s : State D Nat)
    (q : s.origins.pending 0 0 = [(k,.waitItem false 1 n),(k+1,call)]) :
    ¬ valid fenced s (.internal ⟨⟨0,k+1⟩,call⟩ (.load 0 (0,0)) (some 9)) := by
  intro legal
  have front : (s.origins.pending 0 0)[0]? = some (k+1,call) := legal.2.1.1
  simp [q,call] at front

theorem pipe_barrier_blocks_load (k : Nat) (s : State D Nat)
    (q : s.origins.pending 0 0 = [(k,.barItem),(k+1,call)]) :
    ¬ valid fenced s (.internal ⟨⟨0,k+1⟩,call⟩ (.load 0 (0,0)) (some 9)) := by
  intro legal
  have front : (s.origins.pending 0 0)[0]? = some (k+1,call) := legal.2.1.1
  simp [q,call] at front

theorem set_waits_for_call (s : State D Nat) :
    ¬ valid fenced s (.outer (.done 0 0 1 (.setItem false (.data 1) 0) [])) :=
  fun legal => Bool.noConfusion legal.2.1.1.2

theorem wrong_issue : ¬ valid fenced ready (.internal ⟨⟨0,1⟩,call⟩ (.load 0 (0,0)) (some 9)) :=
  fun legal => Nat.noConfusion (congrArg Prod.fst (Option.some.inj
    (show some (0,call) = some (1,call) from legal.2.1.1)))

theorem no_duplicate : ¬ valid fenced (next fenced hw [0] ready load) load := by
  rintro ⟨⟨_,_,_,_,_,fresh⟩,_⟩
  exact fresh (.inl rfl)

theorem no_early_retire : ¬ valid fenced ready retire := by
  intro legal
  obtain ⟨⟨⟨u,n⟩,i⟩,f,eq,front,bound,_,done⟩ := legal.1 rfl
  cases eq
  change some (0,call) = some (n,call) at front
  cases front
  change some fn = some f at bound
  cases bound
  exact done (.load 0 (0,0)) (.head _)

theorem no_invented_access : ¬ valid fenced ready (.internal c (.load 0 (0,1)) (some 2)) := by
  rintro ⟨⟨f,bound,_,_,mem,_⟩,_⟩
  change some fn = some f at bound
  cases bound
  exact (by decide +kernel : ¬ Tag.load 0 (0,1) ∈ fn.code.tags) mem

theorem direct : fn.code.depends 0 1 := ⟨(0,1),[0],rfl,.head _⟩

theorem missing_operand : ¬ valid fenced ready store :=
  fun legal => legal.2.2.2.1 fn rfl _ direct

theorem store_before_fence : ¬ valid fenced ready fence := by
  intro legal
  exact (legal.2.1.2 fn rfl ⟨2,.vst_vld,[.load 0 (0,0),.store 1 (0,1)]⟩ (.head _)).1 rfl
    (.store 1 (0,1)) (.tail _ (.head _)) rfl

theorem fence_before_reload : ¬ valid fenced ready (reload 2) := by
  intro legal
  exact (legal.2.1.2 fn rfl ⟨2,.vst_vld,[.load 0 (0,0),.store 1 (0,1)]⟩ (.head _)).2 rfl (by decide)

private theorem inside {m : Machine D Nat} {a : List Nat} {s : State D Nat} {k : Call D}
    {t : Tag} {v : Option Nat} (f : VF.Function D Nat)
    (bound : VF.body m k.id.stream k.item = some f) (front : head m s k)
    (unique : f.code.distinct) (mem : t ∈ f.code.tags) (fresh : ¬ (s.frames k.id).seen t.index)
    (bar : ordered f.code (s.frames k.id).seen t)
    (acc : access m hw s (.internal k t v))
    (deps : ∀ j addr, t = .store j addr → ∀ src, f.code.depends src j → (s.frames k.id).seen src)
    (computed : compute m hw s (.internal k t v)) :
    VF.step m hw a s (.internal k t v) := by
  refine ⟨⟨f,bound,List.mem_of_getElem? front,unique,mem,fresh⟩,⟨front,?_⟩,acc,?_,computed⟩
  · intro g eq; rw [bound] at eq; cases eq; exact bar
  · cases t with
    | store j addr =>
      intro g eq; rw [bound] at eq; cases eq; exact deps j addr rfl
    | _ => trivial

theorem no_fence_permits_old : valid plain ready (.internal c (.load 2 (0,1)) (some 2)) := by
  refine inside (function (ops []) (by decide +kernel)) rfl rfl
    (by unfold Code.distinct; decide +kernel) (by decide +kernel) id ?_ ⟨rfl,rfl⟩ ?_
    trivial
  · intro _ m; contradiction
  · intro _ _ h; contradiction

theorem other_direction_permits_old : valid reverseFence ready (reload 2) := by
  refine inside reverseFn rfl rfl (by unfold Code.distinct; decide +kernel)
    (by decide +kernel) id ?_ ⟨rfl,rfl⟩ ?_ trivial
  · intro f hf
    obtain rfl := List.mem_singleton.mp
      (show f ∈ [Fence.mk 2 .vld_vst [.load 0 (0,0),.store 1 (0,1)]] from hf)
    exact ⟨fun eq => by contradiction,fun eq => by contradiction⟩
  · intro _ _ h; contradiction

theorem stale_after_store : ¬ valid fenced (VF.history fenced hw [0] ready [load,store,fence]) (reload 2) :=
  fun legal => (by decide : (some 9 : Option Nat) ≠ some 2) legal.2.2.1.2

private theorem issued_step {m : Machine D Nat} {a s u p i} :
    VF.step m hw a s (submit u p i) :=
  ⟨fun h => by contradiction,⟨trivial,rfl⟩,fun _ => trivial,trivial,fun _ => trivial⟩

private theorem complete {m : Machine D Nat} {a s} (k : Call D) (f : VF.Function D Nat)
    (bound : VF.body m k.id.stream k.item = some f) (front : head m s k)
    (q : queue_law s.obs (.done k.id.stream (m.pipe k.id.stream) 0 k.item []))
    (flags : flag_law hw a s.obs (.done k.id.stream (m.pipe k.id.stream) 0 k.item []))
    (unique : f.code.distinct) (seen : ∀ t ∈ f.code.tags, (s.frames k.id).seen t.index) :
    VF.step m hw a s (.outer (.done k.id.stream (m.pipe k.id.stream) 0 k.item [])) := by
  have ok : retiring m (.done k.id.stream (m.pipe k.id.stream) 0 k.item []) = true := by
    simp [retiring,bound]
  exact ⟨fun _ => ⟨k,f,rfl,front,bound,unique,seen⟩,⟨q,flags⟩,
    fun h => by rw [ok] at h; contradiction,trivial,fun h => by rw [ok] at h; contradiction⟩

private theorem copy_step {m : Machine D Nat} {a p pos} {s : State D Nat}
    (ordinary : VF.body m 0 copy = none)
    (q : (s.obs.pending 0 p)[pos]? = some copy)
    (openBefore : position_ok (s.obs.pending 0 p) pos copy = true)
    (src : s.obs.contents 2 = some (.stored (.int 2)))
    (dst : s.obs.contents 3 = some (.stored (.int 2))) :
    VF.step m hw a s (.outer (.done 0 p pos copy [(3,.stored (.int 2))])) := by
  refine ⟨?_,⟨⟨q,openBefore⟩,rfl⟩,?_,trivial,?_⟩
  · simp [VF.control,retiring,ordinary]
  · intro _
    refine ⟨?_,by simp,by simp⟩
    intro i mem
    rcases (show i = 2 ∨ i = 3 by simpa using mem) with rfl|rfl
    · exact ⟨trivial,_,src⟩
    · exact ⟨trivial,_,dst⟩
  · intro _
    exact ⟨[(2,.stored (.int 2))],by simp [snapshot,traverse,sample,src],2,3,_,rfl,rfl,rfl⟩

private theorem uniq : fn.code.distinct := by unfold Code.distinct; decide +kernel

private theorem depOK {r : Frame Nat} (seen : r.seen 0) :
    ∀ j a, Tag.store 1 (0,1) = .store j a → ∀ src, fn.code.depends src j → r.seen src := by
  rintro _ _ ⟨⟩ src mem
  simp [Code.depends,code] at mem
  obtain ⟨_,_,_,⟨_,rfl⟩,mem⟩ := mem
  exact (List.mem_singleton.mp mem) ▸ seen

private theorem ordered_load (r : Frame Nat) : ordered fn.code r.seen (.load 0 (0,0)) := by
  simp [ordered,code,Fence.tag,target]

private theorem ordered_store (r : Frame Nat) : ordered fn.code r.seen (.store 1 (0,1)) := by
  simp [ordered,code,Fence.tag,target]

def tailEvents := [fence,reload 9,retire]

private theorem tail_steps {s : State D Nat}
    (front : head fenced s c) (q : (s.obs.pending 0 0)[0]? = some call)
    (val : s.obs.contents 1 = some (.stored (.int 9)))
    (seen : ∀ j, (s.frames c.id).seen j ↔ j = 0 ∨ j = 1) :
    Steps fenced hw [0] s tailEvents := by
  have bar : ordered fn.code (s.frames c.id).seen (.membar 2 .vst_vld) := by
    simp [ordered,code,Fence.tag,source,target,seen,Tag.index]
  refine ⟨inside fn rfl front uniq (by decide +kernel) ?_ bar rfl
      (by intro _ _ h; contradiction) trivial,
    inside fn rfl front uniq (by decide +kernel) ?_ ?_ ⟨rfl,?_⟩
      (by intro _ _ h; contradiction) trivial,
    complete c fn rfl front ⟨q,rfl⟩ rfl uniq ?_,trivial⟩
  · exact fun h => (by decide : ¬ (2 = 0 ∨ 2 = 1)) ((seen 2).mp h)
  · rintro (h|h)
    · contradiction
    · exact (by decide : ¬ (3 = 0 ∨ 3 = 1)) ((seen 3).mp h)
  · simp [ordered,code,Fence.tag,target,VF.next,fence,record,Frame.record,Tag.index]
  · change fn.read s.obs.contents (0,1) = some 9
    simp [fn,function,val]
  · simp [VF.next,fence,reload,record,Frame.record,seen,code,Code.tags,Fence.tag,Tag.index]

-- 搬运在向量读取和写入之间完成。屏障约束本次调用的写入，随后重新读取实际的新值。
theorem interleaved : Steps fenced hw [0] ready ([load,dma,store] ++ tailEvents) := by
  refine ⟨inside fn rfl rfl uniq (by decide +kernel) id (ordered_load _) ⟨rfl,rfl⟩
      (by intro _ _ h; contradiction) trivial,
    copy_step rfl rfl rfl rfl rfl,
    inside fn rfl rfl uniq (by decide +kernel) ?_ (ordered_store _) ⟨9,rfl,rfl⟩
      (depOK (.inl rfl)) rfl,
    tail_steps rfl rfl rfl ?_⟩
  · rintro (h|h) <;> contradiction
  · intro j
    change (j = 1 ∨ j = 0 ∨ False) ↔ _
    simp [or_comm]

def program : Program D :=
  [(0, .issue 0 7 [.literal (.view 0),.literal (.view 1)]
    (.issue 1 0 [.literal (.view 2),.literal (.view 3)] (.ret [])))]
def trace := issued ++ [load,dma,store] ++ tailEvents

theorem full_trace :
    VF.trace_semantics fenced hw ResourceExamples.alloc program ResourceExamples.env memory trace ∧
    VF.terminated fenced hw ResourceExamples.alloc program ResourceExamples.env memory trace ∧
    CoreTrace.A_sync hw [0] (initial memory) (project trace) := by
  have plan : control_plan hw ResourceExamples.alloc 0 program[0].2 (ResourceExamples.env 0) =
      (issued_by 0 (project trace),true) := rfl
  have legal : VF.trace_semantics fenced hw ResourceExamples.alloc program ResourceExamples.env memory trace := by
    refine (VF.legal_iff ..).mpr ⟨⟨?_,?_⟩,issued_step,issued_step,interleaved⟩
    · intro entry m; obtain rfl := List.mem_singleton.mp m
      exact ⟨[],by rw [List.append_nil]; exact congrArg Prod.fst plan⟩
    · simp [trace,issued,submit,tailEvents,project,dma,load,store,fence,reload,retire,owner,program]
  refine ⟨legal,⟨?_,?_⟩,sync_projection fenced hw [0] (VF.start memory) _ legal.2.1⟩
  · intro entry m; obtain rfl := List.mem_singleton.mp m; exact plan
  · intro s p
    match s,p with
    | 0,0 | 0,1 | 0,_+2 | _+1,_ => rfl

theorem fresh_call :
    let s := VF.history fenced hw [0] (VF.start memory) (trace ++ [submit 0 0 call])
    head fenced s ⟨⟨0,2⟩,call⟩ ∧
    (∀ j, ¬ (s.frames c.id).seen j ∧ (s.frames c.id).reads j = none) ∧
    ¬ dep fenced s (.internal ⟨⟨0,2⟩,call⟩ (.store 1 (0,1)) (some 9)) ∧
    ¬ compute fenced hw s (.internal ⟨⟨0,2⟩,call⟩ (.store 1 (0,1)) (some 9)) ∧
    ¬ valid fenced s load :=
  ⟨rfl,fun _ => ⟨id,rfl⟩,fun order => order fn rfl _ direct,
    fun h => (by simp : (none : Option Nat) ≠ some 9) h,
    fun h => Nat.noConfusion (congrArg Prod.fst (Option.some.inj
      (show some (2,call) = some (0,call) from h.2.1.1)))⟩

-- V 管道顺序发射一次读、普通复制、另一种 VF。第二条流也发射一次读。
namespace Calls

def readCall (u : Nat) : Call D := ⟨⟨u,0⟩,readerItem⟩
def get (u : Nat) : Ev := .internal (readCall u) (.load 0 (0,1)) (some 2)
def finish (u : Nat) : Ev := .outer (.done u 0 0 readerItem [])
def later : Call D := ⟨⟨0,2⟩,call⟩
def readX : Ev := .internal later (.load 0 (0,0)) (some 9)
def copyDone : Ev := .outer (.done 0 0 0 copy [(3,.stored (.int 2))])
def firstPart := [submit 0 0 readerItem,submit 0 0 copy,submit 0 0 call,submit 1 0 readerItem,
  get 0,get 1,finish 0]
def start := VF.start (V := Nat) memory
def atCopy := VF.history fenced hw [0,1] start firstPart
def beforeX := next fenced hw [0,1] atCopy copyDone
def atX := next fenced hw [0,1] beforeX readX
def program : Program D :=
  [(0,.issue 0 9 [.literal (.view 1),.literal (.view 1)]
    (.issue 0 0 [.literal (.view 2),.literal (.view 3)]
      (.issue 0 7 [.literal (.view 0),.literal (.view 1)] (.ret [])))),
   (1,.issue 0 9 [.literal (.view 1),.literal (.view 1)] (.ret []))]
def run := firstPart ++ [copyDone,readX,finish 1]

private theorem unique : reader.code.distinct := by unfold Code.distinct; decide +kernel

private theorem read_step {s : State D Nat} (u : Nat) (front : head fenced s (readCall u))
    (empty : s.frames ⟨u,0⟩ = {}) (val : s.obs.contents 1 = some (.stored (.int 2))) :
    VF.step fenced hw [0,1] s (get u) := by
  refine inside reader rfl front unique (by decide +kernel) ?_
    (by intro _ m; contradiction) ⟨rfl,?_⟩ (by intro _ _ h; contradiction) trivial
  · exact fun h => by rw [readCall,empty] at h; exact h
  · change reader.read s.obs.contents (0,1) = some 2
    simp [reader,function,val]

private theorem finish_step {s : State D Nat} (u : Nat) (front : head fenced s (readCall u))
    (q : (s.obs.pending u 0)[0]? = some readerItem) (seen : (s.frames ⟨u,0⟩).seen 0) :
    VF.step fenced hw [0,1] s (finish u) := by
  refine complete (readCall u) reader rfl front ⟨q,rfl⟩ rfl unique ?_
  intro t h
  obtain rfl := List.mem_singleton.mp (show t ∈ [Tag.load 0 (0,1)] from h)
  exact seen

theorem mixed_prefix :
    VF.trace_semantics fenced hw ResourceExamples.alloc program ResourceExamples.env memory run := by
  refine (VF.legal_iff ..).mpr ⟨⟨?_,?_⟩,issued_step,issued_step,issued_step,issued_step,
    read_step 0 rfl rfl rfl,read_step 1 rfl rfl rfl,finish_step 0 rfl rfl (.inl rfl),
    copy_step rfl rfl rfl rfl rfl,inside fn rfl rfl uniq (by decide +kernel)
      id (ordered_load _) ⟨rfl,rfl⟩ (by intro _ _ h; contradiction) trivial,
    finish_step 1 rfl rfl (.inl rfl),trivial⟩
  · intro sc mem; simp only [program,List.mem_cons,List.not_mem_nil,or_false] at mem
    rcases mem with rfl|rfl <;> exact ⟨[],rfl⟩
  · simp [program,run,firstPart,project,submit,get,finish,copyDone,readX,owner]

-- 调用 0 已退休，流 1 的调用 0 保留载荷，流 0 的调用 2 没有借用这个读。
theorem isolated :
    (atCopy.frames ⟨0,0⟩).reads 0 = none ∧
    (atX.frames ⟨1,0⟩).reads 0 = some 2 ∧
    (atX.frames ⟨0,2⟩).reads 0 = some 9 ∧
    ¬ dep fenced beforeX (.internal later (.store 1 (0,1)) (some 9)) ∧
    ¬ compute fenced hw beforeX (.internal later (.store 1 (0,1)) (some 2)) ∧
    compute fenced hw atX (.internal later (.store 1 (0,1)) (some 9)) ∧
    ¬ sync fenced hw [0,1] atCopy readX := by
  refine ⟨rfl,rfl,rfl,fun law => law fn rfl _ direct,
    fun h => (by simp : (none : Option Nat) ≠ some 2) h,rfl,?_⟩
  intro law
  have eq : some (1,copy) = some (2,call) := law.1
  cases eq

theorem no_wrong_body :
    ¬ VF.control fenced beforeX (.internal ⟨later.id,readerItem⟩ (.load 0 (0,1)) (some 2)) := by
  rintro ⟨_,_,mem,_⟩
  have eq := List.mem_singleton.mp (show (2,readerItem) ∈ [(2,call)] from mem)
  contradiction

-- 普通操作须检查写范围以及由输入快照算出的值。不能把它当作空写入的 VF 完成。
theorem ordinary_checked :
    ¬ access fenced hw atCopy (.outer (.done 0 0 0 copy [(1,.stored (.int 2))])) ∧
    ¬ compute fenced hw atCopy (.outer (.done 0 0 0 copy [(3,.stored (.int 9))])) ∧
    ¬ compute fenced hw atCopy (.outer (.done 0 0 0 copy [])) := by
  refine ⟨fun h => ?_,fun h => ?_,fun h => ?_⟩
  · have bad : 1 ∈ [3] := (h rfl).2.2 1 (.head _)
    contradiction
  · obtain ⟨inputs,snap,x,y,v,args,values,out⟩ := h rfl
    change some [(2,(.stored (.int 2) : Cell D))] = some inputs at snap
    cases snap; cases args; cases values; cases out
  · obtain ⟨_,_,_,_,_,_,_,out⟩ := h rfl; contradiction

-- S5 约束的是 VF。同一管道上，S1 允许这个普通操作越过尚未完成的读调用。
theorem ordinary_passes :
    let s := VF.history fenced hw [0,1] start [submit 0 0 readerItem,submit 0 0 copy,get 0]
    VF.step fenced hw [0,1] s (.outer (.done 0 0 1 copy [(3,.stored (.int 2))])) ∧
    ¬ VF.control fenced s (.outer (.done 0 0 0 readerItem [(3,.stored (.int 2))])) := by
  refine ⟨copy_step rfl rfl rfl rfl rfl,?_⟩
  intro bad
  obtain ⟨_,_,eq,_⟩ := bad rfl
  simp at eq

-- 两项的函数、实参和读写范围都相同。第二项已入队，但 S5 仍能区分它们。
theorem identical_calls :
    let a := VF.history fenced hw [0] start [submit 0 0 readerItem,submit 0 0 readerItem,get 0]
    let b := next fenced hw [0] a (finish 0)
    let second : Ev := .internal ⟨⟨0,1⟩,readerItem⟩ (.load 0 (0,1)) (some 2)
    VF.control fenced a second ∧ ¬ sync fenced hw [0] a second ∧
    ¬ VF.control fenced a (.outer (.done 0 0 1 readerItem [])) ∧
    identify a (finish 0) = some (.done ⟨0,0⟩ 0) ∧
    identify b second = some (.internal ⟨0,1⟩ 0) ∧
    valid fenced b second := by
  refine ⟨⟨reader,rfl,.tail _ (.head _),unique,by decide +kernel,id⟩,?_,?_,rfl,rfl,
    inside reader rfl rfl unique (by decide +kernel) id
      (by intro _ h; contradiction) ⟨rfl,rfl⟩ (by intro _ _ h; contradiction)
      trivial⟩
  · intro law
    have eq : some (0,readerItem) = some (1,readerItem) := law.1
    cases eq
  · intro law
    obtain ⟨_,_,eq,_⟩ := law rfl
    simp at eq

end Calls

end CoreTrace.VFExamples
