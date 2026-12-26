import CoreLanguage.Axiomatic.SerializedTrace

namespace CoreTrace

variable {D : Domains} {h : Hardware D}

-- 关系形式的原语语义可由确定性函数实现时，可以枚举所有合法完成事件。
structure Calculator (h : Hardware D) where
  audit : Observations D → Bool := fun _ => true
  access (stream addr : Nat) : Bool
  compute (stream pipe opcode : Nat) (args : List (Value D)) (inputs : Patch D) : Option (Patch D)
  access_iff : ∀ stream addr, access stream addr = true ↔ h.accessible stream addr
  compute_iff : ∀ stream pipe opcode args inputs delta,
    compute stream pipe opcode args inputs = some delta ↔
    h.evaluate stream pipe opcode args inputs delta

def initialized_reads (state : Observations D) :=
  ∀ stream pipe position reads writes,
    opened_access state stream pipe position reads writes →
    ∀ addr ∈ reads, ∃ value, state.contents addr = some (.stored value)

namespace Completion

-- 逐个读取输入值，执行原语，再检查写回地址是否互异且属于声明的写入范围。
def effect (engine : Calculator h) (state : Observations D) (stream pipe : Nat) :
    Item D → Option (Patch D)
  | .operation opcode args reads writes =>
    let accessible := fun addr => engine.access stream addr && (state.contents addr).isSome
    if (reads ++ writes).all accessible then
      let inputs := snapshot state reads
      let result := inputs.bind (engine.compute stream pipe opcode args)
      result.filter fun delta =>
        let addresses := delta.map Prod.fst
        decide addresses.Nodup && addresses.all writes.contains
    else none
  | _ => some []

variable (c : Calculator h) (active : List Nat) (o : Observations D)

theorem effect_iff (s p j : Nat) (i : Item D) (delta : Patch D) :
    effect c o s p i = some delta ↔ memory_law h o (.done s p j i delta) := by
  cases i with
  | operation f args r w =>
    simp only [effect,memory_law,access_law,data_law]
    split
    · rename_i ok
      simp only [List.all_eq_true,Bool.and_eq_true,c.access_iff,Option.isSome_iff_exists] at ok
      rw [Option.filter_eq_some_iff, Option.bind_eq_some_iff, Bool.and_eq_true, List.all_eq_true]
      simp only [decide_eq_true_eq, c.compute_iff]
      constructor
      · rintro ⟨ev,nd,sub⟩
        exact ⟨⟨ok,nd,fun a ha => List.contains_iff_mem.mp (sub a ha)⟩,ev⟩
      · rintro ⟨⟨_,nd,sub⟩,ev⟩
        exact ⟨ev,nd,fun a ha => List.contains_iff_mem.mpr (sub a ha)⟩
    · rename_i no
      simp only [List.all_eq_true,Bool.and_eq_true,c.access_iff,Option.isSome_iff_exists] at no
      exact ⟨by intro eq; contradiction, fun bad => False.elim (no bad.1.1)⟩
  | _ => simp [effect,memory_law,access_law,data_law,eq_comm]

structure Slot (D : Domains) where
  s : Nat     -- 流编号
  p : Nat     -- 管道编号
  j : Nat     -- 队列位置，从 0 开始
  i : Item D  -- 该位置的条目

-- 等待和屏障本身可以完成，后面的条目须等它们移除后再考虑。
def visible : List (Item D) → List (Item D)
  | [] => []
  | item :: rest => item :: (if open_item item then visible rest else [])

theorem visible_get {q : List (Item D)} {j : Nat} {i : Item D}
    (pos : position_ok q j i = true) : (visible q)[j]? = q[j]? := by
  induction j generalizing q with
  | zero => cases q <;> rfl
  | succ j ih =>
    cases q with
    | nil => rfl
    | cons a q =>
      have op : open_item a = true ∧ position_ok q j i = true := by
        cases i <;> simp [position_ok] at pos ⊢ <;> exact pos
      simp only [visible,op.1,if_true,List.getElem?_cons_succ,ih op.2]

def slots (active : List Nat) (state : Observations D) :=
  active.flatMap fun stream =>
    (h.data_pipes stream).flatMap fun pipe =>
      let queue := visible (state.pending stream pipe)
      queue.zipIdx.map fun (item, position) => Slot.mk stream pipe position item

-- 所有非空队列均属于列举的流和管道。
def covered (active : List Nat) (state : Observations D) :=
  ∀ stream pipe, state.pending stream pipe ≠ [] → stream ∈ active ∧ pipe ∈ h.data_pipes stream

theorem mem_slots (cov : covered (h := h) active o) (s p j : Nat) (i : Item D) :
    Slot.mk s p j i ∈ slots (h := h) active o ↔ (visible (o.pending s p))[j]? = some i := by
  simp [slots,List.mem_flatMap,List.mem_map, List.mk_mem_zipIdx_iff_getElem?]
  constructor
  · rintro ⟨_,_,_,_,_,_,m,rfl,rfl,rfl,rfl⟩
    exact m
  · intro eq
    obtain ⟨hs,hp⟩ := cov s p (by intro e; simp [e,visible] at eq)
    exact ⟨s,hs,p,hp,i,j,eq,rfl,rfl,rfl,rfl⟩

def choice (engine : Calculator h) (active : List Nat) (state : Observations D)
    (slot : Slot D) : Option (Event D) :=
  let stream := slot.s
  let pipe := slot.p
  let done := Event.done stream pipe slot.j slot.i
  let queue := state.pending stream pipe
  if position_ok queue slot.j slot.i && flag_ok h active state (done []) then
    (effect engine state stream pipe slot.i).map done
  else none

def choices := (slots (h := h) active o).filterMap (choice c active o)

theorem choices_iff (cov : covered (h := h) active o) (s p j : Nat) (i : Item D) (d : Patch D) :
    Event.done s p j i d ∈ choices c active o ↔ allowed h active o (.done s p j i d) := by
  have flags : ∀ s p j (i : Item D), flag_ok h active o (.done s p j i []) =
      flag_ok h active o (.done s p j i d) := by intros s p j i; cases i <;> rfl
  simp only [choices, List.mem_filterMap, choice]
  constructor
  · rintro ⟨⟨u,q,k,it⟩,m,eq⟩
    split at eq
    case isFalse => contradiction
    rename_i g
    obtain ⟨_,eff,eq⟩ := Option.map_eq_some_iff.mp eq
    cases eq
    simp only [Bool.and_eq_true,flags] at g
    have loc := (mem_slots active o cov _ _ _ _).mp m
    rw [visible_get g.1] at loc
    exact ⟨⟨loc,g.1⟩,g.2,(effect_iff c o _ _ _ _ _).mp eff⟩
  · rintro ⟨⟨m,pos⟩,fl,mem⟩
    refine ⟨⟨s,p,j,i⟩,(mem_slots active o cov _ _ _ _).mpr ((visible_get pos).trans m),?_⟩
    simp [pos,flags,show flag_ok h active o (.done s p j i d) = true from fl,
      (effect_iff c o _ _ _ _ _).mpr mem]

structure Access where
  id : Nat × Nat × Nat
  reads : List Nat
  writes : List Nat

def accesses (active : List Nat) (state : Observations D) :=
  (slots (h := h) active state).filterMap fun slot =>
    let ⟨stream, pipe, position, item⟩ := slot
    match item with
    | .operation _ _ reads writes =>
      let earlier := (state.pending stream pipe).take position
      if earlier.all open_item then some (Access.mk (stream, pipe, position) reads writes)
      else none
    | _ => none

-- 对每条可执行的操作检查读取是否已初始化，以及写入是否与其他操作冲突。
def safe (active : List Nat) (state : Observations D) :=
  let operations := accesses (h := h) active state
  let initialized := fun addr => match state.contents addr with
    | some (.stored _) => true
    | _ => false
  operations.all fun current =>
    current.reads.all initialized &&
    operations.all fun other =>
      current.id == other.id ||
      current.writes.all fun addr => !(other.reads ++ other.writes).contains addr

theorem safe_sound (cov : covered (h := h) active o) (ok : safe (h := h) active o = true) :
    initialized_reads o ∧ ¬ race o := by
  have mem : ∀ s p j r w, opened_access o s p j r w →
      Access.mk (s,p,j) r w ∈ accesses (h := h) active o := by
    rintro s p j r w ⟨f,args,m,op⟩
    apply List.mem_filterMap.mpr
    have pos : position_ok (o.pending s p) j (.operation f args r w) = true := op
    exact ⟨⟨s,p,j,.operation f args r w⟩,
      (mem_slots active o cov _ _ _ _).mpr ((visible_get pos).trans m),by simp [op]⟩
  simp only [safe,List.all_eq_true,Bool.and_eq_true,Bool.or_eq_true,beq_iff_eq,
    Bool.not_eq_true',Bool.eq_false_iff] at ok
  constructor
  · intro s p j r w acc a ha
    have rd := (ok _ (mem _ _ _ _ _ acc)).1 a ha
    split at rd
    · exact ⟨_,by assumption⟩
    · contradiction
  · rintro ⟨s,p,j,u,q,k,r,w,r',w',a,ne,left,right,conflict⟩
    have l := mem _ _ _ _ _ left
    have r := mem _ _ _ _ _ right
    rcases conflict with ⟨hw,hw'⟩ | ⟨hr,hw'⟩
    · exact ((ok _ l).2 _ r |>.resolve_left ne) a hw (List.contains_iff_mem.mpr hw')
    · exact ((ok _ r).2 _ l |>.resolve_left (Ne.symm ne)) a hw'
        (List.contains_iff_mem.mpr (List.mem_append_left _ hr))

def drained (state : Observations D) := ∀ stream pipe, state.pending stream pipe = []

variable (post : Observations D → Bool)

-- 深度只控制证书的计算。深度耗尽时必须检查所有队列均已清空。
def check (engine : Calculator h) (active : List Nat) (post : Observations D → Bool) :
    Nat → Observations D → Bool
  | 0, state => (slots (h := h) active state).isEmpty && post state
  | depth+1, state =>
    let events := choices engine active state
    (engine.audit state && safe (h := h) active state) && !events.isEmpty &&
      events.all fun event => check engine active post depth (after h active state event)

-- ready 描述轮首的不变式，advance 给出一轮对抽象状态的影响。
-- 末轮可以与退出屏障交错，因此允许独立证明。每轮的完成次数由协议给出。
theorem check_loop {Index State : Type} (ready : List Index → State → Observations D)
    (advance : State → Index → State) (goal : State → Observations D → Bool)
    (perRound onExit : Nat)
    (empty : ∀ state, check c active (goal state) onExit (ready [] state) = true)
    (last : ∀ index state,
      check c active (goal (advance state index)) (onExit + perRound) (ready [index] state) = true)
    (step : ∀ index next rest state condition depth,
      check c active condition depth (ready (next :: rest) (advance state index)) = true →
      check c active condition (depth + perRound) (ready (index :: next :: rest) state) = true)
    (ids : List Index) (state : State) :
    check c active (goal (ids.foldl advance state)) (ids.length * perRound + onExit)
      (ready ids state) = true := by
  induction ids generalizing state with
  | nil => simpa using empty state
  | cons index ids ih =>
    rw [List.foldl_cons, List.length_cons, Nat.succ_mul, Nat.add_right_comm]
    cases ids with
    | nil => simpa using last index state
    | cons next rest => exact step index next rest state _ _ (ih _)

def Good := covered (h := h) active o ∧ ∃ n, check c active post n o = true

variable {c active o post}

theorem empty_drained (cov : covered (h := h) active o)
    (emp : slots (h := h) active o = []) : drained o := by
  intro s p
  cases e : o.pending s p with
  | nil => rfl
  | cons i rest =>
    have := (mem_slots active o cov s p 0 i).mpr (by simp [e,visible])
    simp [emp] at this

theorem covered_done (cov : covered (h := h) active o) (s p j i d) :
    covered (h := h) active (after h active o (.done s p j i d)) := by
  intro u q nonempty
  apply cov
  intro eq
  simp [after,eq,remove_at] at nonempty

theorem Good.safety (g : Good c active o post) : initialized_reads o ∧ ¬ race o := by
  obtain ⟨cov,n,ok⟩ := g
  apply safe_sound active o cov
  cases n with
  | zero =>
    simp only [check,Bool.and_eq_true,List.isEmpty_iff] at ok
    simp [safe,accesses,ok.1]
  | succ n =>
    simp only [check,Bool.and_eq_true] at ok
    exact ok.1.1.2

theorem Good.audit (g : Good c active o post) (busy : ¬ drained o) : c.audit o = true := by
  obtain ⟨cov,n,ok⟩ := g
  cases n with
  | zero =>
    simp only [check,Bool.and_eq_true,List.isEmpty_iff] at ok
    exact (busy (empty_drained cov ok.1)).elim
  | succ n =>
    simp only [check,Bool.and_eq_true] at ok
    exact ok.1.1.1

theorem Good.done (g : Good c active o post) {s p j i d}
    (a : allowed h active o (.done s p j i d)) :
    Good c active (after h active o (.done s p j i d)) post := by
  obtain ⟨cov,n,ok⟩ := g
  have m := (choices_iff c active o cov _ _ _ _ _).mpr a
  cases n with
  | zero =>
    simp only [check,Bool.and_eq_true,List.isEmpty_iff] at ok
    simp [choices,ok.1] at m
  | succ n =>
    simp only [check,Bool.and_eq_true,List.all_eq_true] at ok
    exact ⟨covered_done cov _ _ _ _ _,n,ok.2 _ m⟩

theorem Good.result (g : Good c active o post) (emp : drained o) : post o = true := by
  obtain ⟨_,n,ok⟩ := g
  cases n with
  | zero => exact (Bool.and_eq_true _ _ |>.mp ok).2
  | succ n =>
    unfold drained at emp
    simp [check,choices,slots,emp,visible] at ok

theorem Good.finish {s : Nat} (g : Good c [s] o post) :
    fragment h [s] s o [] (fun a => drained a ∧ post a = true) := by
  obtain ⟨cov,n,ok⟩ := g
  induction n generalizing o with
  | zero =>
    simp only [check,Bool.and_eq_true,List.isEmpty_iff] at ok
    exact fragment_nil ⟨empty_drained cov ok.1,ok.2⟩
  | succ n ih =>
    have ne : choices c [s] o ≠ [] := by intro eq; simp [check,eq] at ok
    obtain ⟨e,m⟩ := List.exists_mem_of_ne_nil _ ne
    simp only [check,Bool.and_eq_true,List.all_eq_true] at ok
    have sub := ok.2 e m
    cases e with
    | issued u a =>
      obtain ⟨x,_,eq⟩ := List.mem_filterMap.mp m
      simp only [choice] at eq
      split at eq <;> simp at eq
    | done u p j i d =>
      have a := (choices_iff c [s] o cov u p j i d).mp m
      have own : u = s := List.mem_singleton.mp (cov u p (by
        have pos := a.1.1
        intro eq
        simp [eq] at pos)).1
      obtain ⟨t,ck,owners,iss,done⟩ := ih (covered_done cov _ _ _ _ _) sub
      refine ⟨.done u p j i d :: t,⟨a,ck⟩,?_,iss,done⟩
      exact List.forall_mem_cons.mpr ⟨own,owners⟩

end Completion
end CoreTrace
