import AccessSafety

/- 模型回归。使用实例的解码、实际队列、UB、读值和写入规则，不声称这些是硬件结果。 -/
namespace RoPE.MemoryExamples
open CoreTrace Fine

set_option maxRecDepth 4096
set_option maxHeartbeats 2000000

abbrev D := Domain Nat
abbrev Ev := Fine.Event Nat
abbrev St := Fine.State Nat
abbrev Tag := VF.Tag
def hw := runtime Nat 1
def tile (n : Nat) : General.Block Nat := fun _ _ => n
def val (n : Nat) := known (tile n 0)
def mem := Pipeline.memory (fun _ => tile 7) (fun _ => tile 2) []
  (Pipeline.buffer (tile 3)) (Pipeline.buffer (tile 2))
def submit (p : Nat) (i : Item D) : Ev := .outer (.issued 0 (.submit p i))
def invoke := submit Pipe.vec Pipeline.vec
def event (id : Nat) (t : Tag) (v : Payload Nat) : Ev := .internal (call id) t (some v)
def atEnd (b : Body Nat) (tr : Trace Nat) := VF.history (machine b) hw [0] (VF.start mem) tr
def legal (b : Body Nat) (prog : Program D) :=
  VF.trace_semantics (machine b) hw Pipeline.alloc prog Pipeline.env mem

private theorem issueOK {b : Body Nat} {s : St} {p i} :
    VF.step (machine b) hw [0] s (submit p i) :=
  ⟨by intro; contradiction,⟨trivial,rfl⟩,fun _ => trivial,trivial,fun _ => trivial⟩

private theorem internal {b : Body Nat} {s : St} {n : Nat} {tag : Tag} {v : Payload Nat}
    (head : VF.head (machine b) s (call n))
    (unique : (function b).code.distinct) (member : tag ∈ (function b).code.tags)
    (fresh : ¬ (frame s n).seen tag.index) (plain : (function b).code.fences = [])
    (memOK : VF.access (machine b) hw s (event n tag v))
    (deps : VF.dep (machine b) s (event n tag v))
    (value : VF.compute (machine b) hw s (event n tag v)) :
    VF.step (machine b) hw [0] s (event n tag v) := by
  refine ⟨⟨function b,rfl,List.mem_of_getElem? head,unique,member,fresh⟩,
    ⟨head,?_⟩,memOK,deps,value⟩
  intro f eq
  obtain rfl := (resolve_iff.mp eq).2.2
  simp [VF.ordered,plain]

def justVF : Program D := [(0,.issue Pipe.vec Op.rotate [] (.ret []))]
def probe (row : Nat) : Body Nat :=
  ⟨.natural,1,[("arith.constant",[2,0]),("arith.constant",[3,row]),
    ("ave.hir.vload",[4,0,3,2]),("ave.hir.vload",[5,1,2,2,2])],by checkReduction⟩

-- CS 第 4 行（下标从 0 开始）越界后与 X 的第一行实际同址。两次读取都从 X 取 3。
theorem alias_read :
    let b := probe 4
    let bad := VF.Tag.load 0 (0,512)
    let good := VF.Tag.load 1 (1,0)
    legal b justVF [invoke,event 0 bad (val 3),event 0 good (val 3)] ∧
    ∃ r x, vectorSpan b bad = some r ∧ vectorSpan b good = some x ∧
      (∀ i, i < 64 → r.atLane i = x.atLane i) ∧
      r.start = 2048 ∧ r.atLane 63 = (.ub,2300,4) ∧ ¬ r.InBounds ∧ x.InBounds := by
  dsimp only
  constructor
  · refine (VF.legal_iff ..).mpr ⟨⟨?_,?_⟩,issueOK,
      internal rfl (by unfold VF.Code.distinct; decide +kernel) (by decide +kernel) id rfl
        ⟨rfl,rfl⟩ trivial trivial,
      internal rfl (by unfold VF.Code.distinct; decide +kernel) (by decide +kernel) ?_ rfl
        ⟨rfl,rfl⟩ trivial trivial,trivial⟩
    · intro sc m; obtain rfl := List.mem_singleton.mp m; exact ⟨[],rfl⟩
    · simp [justVF,invoke,event,submit,VF.project,owner]
    · rintro (h|h) <;> contradiction
  · refine ⟨ubSpan 1 (0,512) false 64 false,ubSpan 1 (1,0) false,rfl,rfl,
      fun _ _ => rfl,rfl,rfl,?_,?_⟩ <;> unfold Location.Span.InBounds <;> decide +kernel

-- 同一个合法发射前缀，接下来能尝试访问 UB 末尾之外，或尝试模型未解释的非对齐访问。
theorem issued (b : Body Nat) : legal b justVF [invoke] := by
  refine (VF.legal_iff ..).mpr ⟨⟨?_,?_⟩,issueOK,trivial⟩
  · intro sc m; obtain rfl := List.mem_singleton.mp m; exact ⟨[],rfl⟩
  · simp [justVF,invoke,submit,VF.project,owner]

theorem beyond :
    let b := probe 8
    let s := atEnd b [invoke]
    let tag := VF.Tag.load 0 (0,1024)
    legal b justVF [invoke] ∧ VF.Attempt (machine b) hw [0] s (.internal (call 0) tag none) ∧
    ¬ VectorSafe b hw s ∧ ∀ v, ¬ VF.access (machine b) hw s (event 0 tag v) := by
  intro b s tag
  have h : VF.Attempt (machine b) hw [0] s (.internal (call 0) tag none) := by
    have head : VF.head (machine b) s (call 0) := rfl
    refine ⟨⟨function b,rfl,List.mem_of_getElem? head,
      ?_,?_,id⟩,⟨rfl,?_⟩,trivial⟩
    · unfold VF.Code.distinct; decide +kernel
    · decide +kernel
    · intro f eq
      obtain rfl := (resolve_iff.mp eq).2.2
      intro f mem; change f ∈ ([] : List VF.Fence) at mem; contradiction
  have no (v : Payload Nat) : ¬ VF.access (machine b) hw s (event 0 tag v) := by
    intro a
    have bad := a.2
    have failure : (VF.body (machine b) (call (A := Nat) 0).id.stream (call (A := Nat) 0).item).bind
        (fun f => f.read s.obs.contents (0,1024)) = none := by checkReduction
    rw [failure] at bad
    contradiction
  refine ⟨issued _,h,?_,no⟩
  intro safe
  obtain ⟨_,_,_,_,v,_,step⟩ := safe _ _ h
  exact no v step.2.2.1

-- 模拟搬入 16 个元素后的内容。VLoad 实际取得 64 个 lane，后 48 个无有效值。
def shortMem := Pipeline.memory (fun _ => tile 7) (fun _ => tile 2) [] .uninit
  (Pipeline.data (.pieces (fun i l => if i = 0 ∧ l.val < 16 then some (tile 2) else none)))

def square (active storeCount : Nat) : List AVE.Instruction :=
  [("arith.constant",[2,0]),("ave.hir.pge",[3,active]),
    ("ave.hir.pge",[4,storeCount]),("ave.hir.vload",[5,0,2,2]),
    ("ave.hir.vmul",[6,5,5,3]),("ave.hir.masked_store",[1,2,2,2,4,6])]

def short : Body Nat := ⟨.natural,1,square 16 16,by checkReduction⟩
def wide : Body Nat := ⟨.natural,1,square 64 64,by checkReduction⟩
def hidden : Body Nat := ⟨.natural,1,square 64 16,by checkReduction⟩
def sample16 := restrict 16 (val 2)
def product := restrict 16 (val 4)
def fetch := event 0 (.load 0 (0,0)) sample16
def save := event 0 (.store 1 (1,0)) product
def partialRun (b : Body Nat) := VF.history (machine b) hw [0] (VF.start shortMem) [invoke,fetch,save]

theorem masked_uses :
    InitializedUse short 0 sample16 ∧ ¬ InitializedUse hidden 0 sample16 ∧
    ¬ InitializedUse wide 0 sample16 ∧ initialized 16 product ∧ ¬ initialized 64 product := by
  have check (b : Body Nat) (a w : Nat) (scan : AVE.Scan (List Nat))
      (eq : AVE.sources (VectorCall.layout b.heads) b.ops = some scan)
      (used : scan.uses = [(w,[0]),(a,[0])]) :
      InitializedUse b 0 sample16 ↔ initialized w sample16 ∧ initialized a sample16 := by
    simp [InitializedUse,eq,used]
    constructor
    · exact fun h => ⟨h w [0] (.inl ⟨rfl,rfl⟩) (.head _),h a [0] (.inr ⟨rfl,rfl⟩) (.head _)⟩
    · rintro ⟨x,y⟩ _ _ (⟨rfl,rfl⟩|⟨rfl,rfl⟩) _
      · exact x
      · exact y
  have yes : initialized 16 sample16 := by unfold initialized; decide +kernel
  have no : ¬ initialized 64 sample16 := fun h => by
    have bad : false = true := h 16 (by decide)
    contradiction
  rw [check short 16 16 _ rfl rfl, check hidden 64 16 _ rfl rfl, check wide 64 64 _ rfl rfl]
  have inside : initialized 16 product := by unfold initialized; decide +kernel
  have outside : ¬ initialized 64 product := by unfold initialized; decide +kernel
  simp [yes,no,inside,outside]

-- 错误使用尾部也能进入合法轨迹，安全检查另行拒绝。写入不把无效通道变成有效。
theorem short_trace (b : Body Nat) (kind : b = short ∨ b = wide) :
    VF.trace_semantics (machine b) hw Pipeline.alloc justVF Pipeline.env shortMem
      [invoke,fetch,save] ∧ read 1 (partialRun b).obs.contents (1,0) = some product := by
  rcases kind with rfl|rfl
  all_goals
    refine ⟨(VF.legal_iff ..).mpr ⟨⟨?_,?_⟩,issueOK,
      internal rfl (by unfold VF.Code.distinct; decide +kernel) (by decide +kernel) id rfl
        ⟨rfl,?_⟩ trivial trivial,
      internal rfl (by unfold VF.Code.distinct; decide +kernel) (by decide +kernel) ?_ rfl
        ⟨_,rfl,rfl⟩ ?_ ?_,trivial⟩,?_⟩
    · intro sc m; obtain rfl := List.mem_singleton.mp m; exact ⟨[],rfl⟩
    · simp [justVF,invoke,submit,fetch,save,event,VF.project,owner]
    · apply congrArg some
      funext l; revert l; decide +kernel
    · rintro (h|h) <;> contradiction
    · intro f eq src edge
      obtain rfl := (resolve_iff.mp eq).2.2
      change ∃ addr deps, [(1,((1,0) : VF.Address),[0])].lookup 1 = some (addr,deps) ∧ src ∈ deps at edge
      simp at edge
      obtain ⟨_,_,_,⟨_,rfl⟩,src⟩ := edge
      exact .inl (List.mem_singleton.mp src)
    · apply congrArg some
      funext i; revert i; decide +kernel
    · apply congrArg some
      funext i; revert i; decide +kernel

-- 首次写之前没有固定初值。分两次覆盖，第二次只写前 16 个，旧尾部和邻向量保留。
theorem repeated :
    let first := write 1 mem none (1,0) (val 7)
    let second := first.bind (fun m => write 1 m (some 16) (1,0) product)
    let bad := first.bind (fun m => write 1 m none (1,0) product)
    let want : Payload Nat := fun l => if l.val < 16 then some 4 else some 7
    (second.bind fun m => read 1 m (1,0)) = some want ∧
    (second.bind fun m => read 1 m (1,64)) = some (val 3) ∧
    (bad.bind fun m => read 1 m (1,0)) = some product ∧
    write 1 mem (some 0) (1,0) (val 0) = some mem ∧
    read 1 mem (1,1) = none := by
  dsimp only
  refine ⟨?_,?_,?_,rfl,rfl⟩ <;> apply congrArg some <;> funext i <;> revert i <;> decide +kernel

theorem uninitialized :
    let u := Pipeline.memory (fun _ => tile 7) (fun _ => tile 2) [] .uninit .uninit
    let unknown : Payload Nat := fun _ => none
    read 1 u (1,0) = some unknown ∧ Represents unknown (tile 3 0) ∧ Represents unknown (tile 7 0) ∧
    (write 1 u none (1,0) (val 7)).bind (fun m => read 1 m (1,0)) = some (val 7) ∧
    Pipeline.dma (Tile := General.Block Nat) 1 Op.store [.int 0]
      [(Addr.ubX,.uninit),(Addr.output,Pipeline.output [])] =
      some [(Addr.output,Pipeline.data (.partialOutput [(0,fun _ _ => none)]))] := by
  refine ⟨rfl,fun _ _ h => by contradiction,fun _ _ h => by contradiction,?_,rfl⟩
  apply congrArg some
  funext i; revert i; decide +kernel

-- 硬件域内的 CS 可以被写到。这个 VF 的程序写权限不允许这种行为。
def illegalWriter : Body Nat := ⟨.natural,1,[("arith.constant",[2,0]),("ave.hir.pge",[3]),
  ("ave.hir.vload",[4,1,2,2,2]),("ave.hir.masked_store",[0,2,2,3,4])],by checkReduction⟩

theorem permission :
    let t := [invoke,event 0 (.load 0 (1,0)) (val 3),event 0 (.store 1 (0,0)) (val 3)]
    legal illegalWriter justVF t ∧ read 1 (atEnd illegalWriter t).obs.contents (0,0) = some (val 3) ∧
    ∃ w, vectorSpan illegalWriter (.store 1 (0,0)) = some w ∧ w.InBounds ∧ ¬ w.Permitted := by
  refine ⟨(VF.legal_iff ..).mpr ⟨⟨?_,?_⟩,issueOK,
    internal rfl (by unfold VF.Code.distinct; decide +kernel) (by decide +kernel) id rfl
      ⟨rfl,rfl⟩ trivial trivial,
    internal rfl (by unfold VF.Code.distinct; decide +kernel) (by decide +kernel) ?_ rfl
      ⟨_,rfl,rfl⟩ ?_ rfl,trivial⟩,rfl,ubSpan 1 (0,0) true,rfl,?_,?_⟩
  · intro sc m; obtain rfl := List.mem_singleton.mp m; exact ⟨[],rfl⟩
  · simp [justVF,invoke,submit,event,VF.project,owner]
  · rintro (h|h) <;> contradiction
  · intro f eq j deps
    obtain rfl := (resolve_iff.mp eq).2.2
    obtain ⟨_,ids,lookup,mem⟩ := deps
    have e : some ((0,0),[0]) = some (_,ids) := lookup
    have same := (Prod.mk.inj (Option.some.inj e)).2
    rw [← same] at mem
    exact .inl (List.mem_singleton.mp mem)
  · unfold Location.Span.InBounds; decide +kernel
  · unfold Location.Span.Permitted; decide +kernel

-- 对照同一块 UB，GM 的首向量为 7，旧内容为 3。这里只修改同步指令。
def reader : Body Nat := ⟨.natural,1,
  [("arith.constant",[2,0]),("ave.hir.vload",[3,1,2,2,2])],by checkReduction⟩

def launchDMA := submit Pipe.mte2 (Pipeline.loadX 0)
def notify := submit Pipe.mte2 (Pipeline.put Pipe.vec)
def waitV := submit Pipe.vec (Pipeline.take Pipe.mte2)
def finishDMA : Ev := .outer (.done 0 Pipe.mte2 0 (Pipeline.loadX 0)
  [(Addr.ubX,Pipeline.buffer (tile 7))])
def signal : Ev := .outer (.done 0 Pipe.mte2 0 (Pipeline.put Pipe.vec) [])
def receive : Ev := .outer (.done 0 Pipe.vec 0 (Pipeline.take Pipe.mte2) [])
def getX (n x : Nat) := event n (.load 0 (1,0)) (val x)

def overlap (withFlags : Bool) : Program D :=
  let vf := Command.issue Pipe.vec Op.rotate [] (.ret [])
  let gated := Pipeline.sync .localSet Pipe.mte2 Pipe.vec
    (Pipeline.sync .localWait Pipe.mte2 Pipe.vec vf)
  [(0,.issue Pipe.mte2 Op.loadX [Pipeline.lit 0] (if withFlags then gated else vf))]

private theorem transferX {s : St} (q : (s.obs.pending 0 Pipe.mte2)[0]? = some (Pipeline.loadX 0))
    (gm : s.obs.contents Addr.inputX = some (Pipeline.source (fun _ => tile 7)))
    (ub : s.obs.contents Addr.ubX = some (Pipeline.buffer (tile 3))) :
    VF.step (machine reader) hw [0] s finishDMA := by
  refine ⟨by intro; contradiction,⟨⟨q,rfl⟩,rfl⟩,?_,trivial,?_⟩
  · intro _
    simp [access_law,Pipeline.loadX,hw,runtime,Pipeline.hardware,gm,ub]
    decide
  · intro _
    exact ⟨[(Addr.inputX,Pipeline.source (fun _ => tile 7))],
      by simp [snapshot,traverse,sample,gm],rfl⟩

theorem no_flag (first : Bool) :
    let events := if first then [finishDMA,getX 1 7] else [getX 1 3,finishDMA]
    legal reader (overlap false) (launchDMA :: invoke :: events) := by
  cases first
  · refine (VF.legal_iff ..).mpr ⟨⟨?_,?_⟩,issueOK,issueOK,
      internal rfl (by unfold VF.Code.distinct; decide +kernel) (by decide +kernel) id rfl
        ⟨rfl,rfl⟩ trivial trivial,transferX rfl rfl rfl,trivial⟩
    · intro sc m; obtain rfl := List.mem_singleton.mp m; exact ⟨[],rfl⟩
    · simp [overlap,launchDMA,invoke,submit,getX,event,finishDMA,VF.project,owner]
  · refine (VF.legal_iff ..).mpr ⟨⟨?_,?_⟩,issueOK,issueOK,transferX rfl rfl rfl,
      internal rfl (by unfold VF.Code.distinct; decide +kernel) (by decide +kernel) id rfl
        ⟨rfl,rfl⟩ trivial trivial,trivial⟩
    · intro sc m; obtain rfl := List.mem_singleton.mp m; exact ⟨[],rfl⟩
    · simp [overlap,launchDMA,invoke,submit,getX,event,finishDMA,VF.project,owner]

def queued := [launchDMA,notify,waitV,invoke]
def waited := queued ++ [finishDMA,signal,receive]

theorem with_flag :
    legal reader (overlap true) (waited ++ [getX 3 7]) ∧
    ¬ VF.sync (machine reader) hw [0] (atEnd reader queued) (getX 3 3) ∧
    ¬ VF.sync (machine reader) hw [0] (atEnd reader queued) receive ∧
    ¬ VF.sync (machine reader) hw [0] (atEnd reader queued)
        (.outer (.done 0 Pipe.mte2 1 (Pipeline.put Pipe.vec) [])) ∧
    ¬ VF.access (machine reader) hw (atEnd reader waited) (getX 3 3) := by
  refine ⟨(VF.legal_iff ..).mpr ⟨⟨?_,?_⟩,issueOK,issueOK,issueOK,issueOK,
    transferX rfl rfl rfl,?_,?_,
    internal rfl (by unfold VF.Code.distinct; decide +kernel) (by decide +kernel) id rfl
      ⟨rfl,rfl⟩ trivial trivial,trivial⟩,?_,?_,?_,?_⟩
  · intro sc m; obtain rfl := List.mem_singleton.mp m; exact ⟨[],rfl⟩
  · simp [overlap,waited,queued,launchDMA,invoke,notify,waitV,signal,receive,submit,getX,event,
      finishDMA,VF.project,owner]
  · exact ⟨by intro; contradiction,⟨⟨rfl,rfl⟩,rfl⟩,fun _ => rfl,trivial,fun _ => trivial⟩
  · exact ⟨by intro; contradiction,⟨⟨rfl,rfl⟩,rfl⟩,fun _ => rfl,trivial,fun _ => trivial⟩
  · intro early
    have h : some ((2,Pipeline.take Pipe.mte2) : Nat × Item D) = some (3,Pipeline.vec) := early.1
    have bad : (2 : Nat) = 3 := congrArg Prod.fst (Option.some.inj h)
    contradiction
  · intro early; have bad : false = true := early.2; contradiction
  · intro early; have bad : false = true := early.1.2; contradiction
  · intro stale
    have eq : some (val 7) = some (val 3) := stale.2
    have bad : some 7 = some 3 := congrFun (Option.some.inj eq) 0
    contradiction

-- 竞争是独立的反例，不会从合法集合中提前删除冲突前缀。
theorem race_without_flag :
    legal reader (overlap false) [launchDMA,invoke] ∧
    race (atEnd reader [launchDMA,invoke]).obs := by
  refine ⟨VF.prefix_closed _ _ (u := [getX 1 3,finishDMA]) (no_flag false),
    0,Pipe.mte2,0,0,Pipe.vec,0,[Addr.inputX],[Addr.ubX],[Addr.ubCS,Addr.ubX],[Addr.ubX],Addr.ubX,
    by decide,⟨Op.loadX,[.int 0],rfl,rfl⟩,⟨Op.rotate,[],rfl,rfl⟩,Or.inl (by decide)⟩

-- 不同原对象的两个跨度按字节相交。相邻位置和掩码关闭的尾部不算冲突。
theorem conflicts_by_byte :
    let r := ubSpan 1 (0,512) false 64 false
    let w := ubSpan 1 (1,0) true 16
    r.Conflicts w ∧ ¬ w.Covers .ub 2112 ∧ ¬ w.Covers .gm 2048 := by
  refine ⟨⟨.inr rfl,.ub,2048,⟨rfl,0,by decide,by decide,by decide⟩,
    rfl,0,by decide,by decide,by decide⟩,?_,?_⟩
  · rintro ⟨_,i,lt,_,bound⟩
    change i < 16 at lt
    change 2112 < 2048 + i*4 + 4 at bound
    omega
  · intro cover
    have h : Location.Space.gm = .ub := cover.1
    contradiction

-- 对任意旧内容和算术元素类型验证槽内更新，不局限于例子里的 VL16。
theorem lane_effect {A : Type} (cell : Cell (Domain A)) (i n k : Nat) (v : Payload A)
    {old : Pipeline.Parts (General.Block A)} (present : Pipeline.parts cell = some old) :
    (Fine.replace cell i n v).bind (fun updated => cellValues updated k) =
      some (fun l => if k = i ∧ l.val < n then v l else (old k l).map (fun t => t k l)) := by
  have pieces : cellValues (Pipeline.data (.pieces (fun a l =>
        if a = i ∧ l.val < n then (v l).map (fun x _ _ => x) else old a l))) k =
      some (fun l => if k = i ∧ l.val < n then v l else (old k l).map (fun t => t k l)) := by
    apply congrArg some
    funext l
    by_cases enabled : k = i ∧ l.val < n <;> simp [enabled]
    cases v l <;> rfl
  unfold Fine.replace
  split
  · split
    · split
      · rename_i _ _ eq _
        cases present
        apply congrArg some
        funext l
        have active := l.isLt
        by_cases same : k = i <;> simp [same,active,eq,update]
      · rw [present]; exact pieces
    · rw [present]; exact pieces
  · rw [present]; exact pieces

end RoPE.MemoryExamples
