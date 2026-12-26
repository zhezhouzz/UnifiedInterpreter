import CoreLanguage.Axiomatic.SerializedTrace

namespace CoreTrace.ResourceExamples

-- 复用 Rocq ResourceExamples 的双管道、复制和同步用例。
abbrev exampleDomains : Domains where
  float_type := Unit
  view_type := Nat

abbrev D := exampleDomains

def hw : Hardware exampleDomains where
  available_stream stream := stream = 0
  data_pipes _ := [0,1]
  local_edge _ source target := (source, target) ∈ [(1,0),(0,1)]
  block_edge _ _ _ _ := false
  has_space _ space := space = 0
  barrier_allowed _ scope := match scope with
    | .pipe pipe => pipe ∈ [0,1]
    | .all => True
  accessible _ _ := True
  scalar_signature _ := some ([.int],.bool)
  issue_signature _ _ _ := some [.view,.view]
  scalar_eval _ _ args := match args with
    | [.int n] => some (.bool (n == 0))
    | _ => none
  allocation _ space dims addresses view := space = 0 ∧ dims = [1024] ∧ addresses = [view]
  footprint _ _ _ args := match args with
    | [.view source, .view target] => some ([source], [target])
    | _ => none
  evaluate _ _ _ args input output := ∃ source target cell,
    args = [.view source, .view target] ∧ input = [(source, cell)] ∧ output = [(target, cell)]

def alloc : Allocator D := fun _ k => some ([k],k)
def env : Nat → Environment D := fun _ _ => none
def empty : Memory D := fun _ => none

def signal_program (eventId : Nat) : Program D :=
  [(0, Command.sequence [
    Command.sync .localWait 0 (.data 1) (.literal (.event eventId)),
    Command.sync .localSet 0 (.data 1) (.literal (.event 0))
  ] (.ret []))]

def wait (eventId : Nat) : Item D := .waitItem false 0 eventId
def set0 : Item D := .setItem false (.data 1) 0
def sent (eventId : Nat) : List (Event D) :=
  [.issued 0 (.submit 1 (wait eventId)),
   .issued 0 (.submit 0 set0),
   .done 0 0 0 set0 []]
def run := sent 0 ++ [.done 0 1 0 (wait 0) []]

theorem wait_before_set :
    trace_semantics hw alloc (signal_program 0) env empty run ∧
    terminated hw alloc (signal_program 0) env empty run := by
  refine ⟨⟨⟨?_,by simp [run,sent,owner,signal_program]⟩,checked_laws ?_⟩,?_,?_⟩
  · intro sc mem
    obtain rfl := List.mem_singleton.mp mem
    exact ⟨[],rfl⟩
  · simp only [run,sent,List.cons_append,List.nil_append,checked,allowed]
    repeat' first | constructor | rfl
  · intro sc mem
    obtain rfl := List.mem_singleton.mp mem
    rfl
  · intro s p
    match s,p with
    | 0,0 | 0,1 | 0,_+2 | _+1,_ => rfl

theorem only_wait_left (s p : Nat) :
    (history hw [0] (initial empty) (sent 1)).pending s p =
      if s == 0 && p == 1 then [wait 1] else [] := by
  match s,p with
  | 0,0 | 0,1 | 0,_+2 | _+1,_ => rfl

theorem wrong_event_stuck : deadlocked hw (signal_program 1) env empty (sent 1) := by
  refine ⟨⟨alloc,⟨?_,by simp [sent,owner,signal_program]⟩,checked_laws ?_⟩,?_,?_⟩
  · intro sc mem
    obtain rfl := List.mem_singleton.mp mem
    exact ⟨[],rfl⟩
  · simp only [sent,checked,allowed]
    repeat' first | constructor | rfl
  · rintro ⟨_,_,_,drained⟩
    have h : [wait 1] = [] := drained 0 1
    contradiction
  · rintro e a ⟨⟨cap,own⟩,⟨Q,F⟩,_⟩
    have same : owner e = 0 := List.mem_singleton.mp (own e (by simp))
    specialize Q (sent 1) e [] rfl
    specialize F (sent 1) e [] rfl
    cases e with
    | issued s act =>
      change s = 0 at same
      subst s
      obtain ⟨rest,eq⟩ := cap _ (.head _)
      have len : 2 = 3 + rest.length := (congrArg List.length eq).trans List.length_append
      omega
    | done s p j i delta =>
      change s = 0 at same
      subst s
      have m : ((history hw [0] (initial empty) (sent 1)).pending 0 p)[j]? = some i := Q.1
      rw [only_wait_left] at m
      split at m
      · rename_i eq
        simp at eq
        subst p
        cases j with
        | zero =>
          simp at m
          subst i
          exact Bool.false_ne_true F
        | succ k => simp at m
      · simp at m

def copy (source target : Nat) : Item D :=
  .operation 0 [.view source, .view target] [source] [target]

def copies : Program D :=
  [(0, Command.sequence [
    Command.issue 0 0 [.literal (.view 0), .literal (.view 1)],
    Command.issue 0 0 [.literal (.view 1), .literal (.view 2)]
  ] (.ret []))]
def word (n : Nat) : Cell D := .stored (.int n)
def mem : Memory D := fun a => some (word a)
def copies_issued : List (Event D) :=
  [.issued 0 (.submit 0 (copy 0 1)),.issued 0 (.submit 0 (copy 1 2))]
def first_then_second := copies_issued ++
  [.done 0 0 0 (copy 0 1) [(1,word 0)],.done 0 0 0 (copy 1 2) [(2,word 0)]]
def second_then_first := copies_issued ++
  [.done 0 0 1 (copy 1 2) [(2,word 1)],.done 0 0 0 (copy 0 1) [(1,word 0)]]

theorem open_copies_race : race (history hw [0] (initial mem) copies_issued) :=
  ⟨0,0,0,0,0,1,[0],[1],[1],[2],1,by decide,
    ⟨0,[.view 0,.view 1],rfl,rfl⟩,⟨0,[.view 1,.view 2],rfl,rfl⟩,.inl ⟨by decide,by decide⟩⟩

theorem copy_completion_order :
    trace_semantics hw alloc copies env mem first_then_second ∧
    trace_semantics hw alloc copies env mem second_then_first ∧
    (history hw [0] (initial mem) first_then_second).contents 2 = some (word 0) ∧
    (history hw [0] (initial mem) second_then_first).contents 2 = some (word 1) := by
  refine ⟨⟨⟨?_,?_⟩,checked_laws ?_⟩,⟨⟨?_,?_⟩,checked_laws ?_⟩,rfl,rfl⟩
  all_goals first
    | (intro sc m; obtain rfl := List.mem_singleton.mp m; exact ⟨[],rfl⟩)
    | solve | simp [first_then_second,second_then_first,copies_issued,owner,copies]
    | simp [first_then_second,second_then_first,copies_issued,checked,allowed,queue_law,flag_law,
        flag_ok,memory_law,access_law,data_law,snapshot,copy,hw,after,arrival,initial,mem,commit,update,traverse,sample,
        position_ok,open_item,remove_at]

theorem barrier_blocks_later_copy :
    let t := [Event.issued 0 (.submit 0 (copy 0 1)),.issued 0 (.fence (.pipe 0)),
      .issued 0 (.submit 0 (copy 1 2))]
    ¬ queue_law (history hw [0] (initial mem) t) (.done 0 0 2 (copy 1 2) [(2,word 1)]) :=
  fun bad => Bool.false_ne_true bad.2

def lit (i : Int) : Operand D := .literal (.int i)

example : iterations 5 (-2) (-2) = [5,3,1,-1] := by decide
example : iterations (-3) 6 2 = [-3,-1,1,3,5] := by decide
example : control_plan hw alloc 0
    (.forLoop 0 (lit 5) (lit (-2)) (lit (-2)) (.ret [.var 0]) (.barrier .all .end)) (env 0) =
    ([.control],true) := rfl
example : control_plan hw alloc 0
    (.forLoop 0 (lit 0) (lit 2) (lit 0) .end (.ret [])) (env 0) = ([],false) := rfl

-- 验证分支延续中的分配序号，以及重复占用相同地址时的内存约束。
example : control_plan hw alloc 0
    (.scalar 0 0 [lit 0] (.branch (.var 0) (.alloc 1 0 [lit 1024] .end)
      (.ret []) (.alloc 1 0 [lit 1024] (.ret [.var 1])))) (env 0) =
    ([.control,.control,.reserve 0 [1024] [0] 0,.reserve 0 [1024] [1] 1],true) := rfl

example : let e := @Event.issued D 0 (.reserve 0 [1024] [0] 0)
    memory_law hw (initial empty) e ∧ ¬ memory_law hw (after hw [0] (initial empty) e) e := by
  simp [memory_law,access_law,data_law,hw,initial,after,empty,commit,update]

section Broadcast
variable {B : Domains} (h : Hardware B) (m : Memory B) (p f : Nat)

def broadcast : Item B := .setItem true .scalarEnd f
def send : List (Event B) :=
  [.issued 0 (.submit p (broadcast f)),.done 0 p 0 (broadcast f) []]
def consume (s : Nat) : Event B := .issued s (.scalarWait p f)

theorem broadcast_round (targets : ∀ t, h.block_edge 0 p t .scalarEnd = (t == 1 || t == 2)) :
    checked h [0,1,2] (initial m) (send p f ++ [consume p f 1,consume p f 2]) ∧
    ¬ flag_law h [0,1,2] (history h [0,1,2] (initial m) (send p f ++ [consume p f 1]))
      (.done 0 p 0 (broadcast f) []) := by
  simp [checked,allowed,queue_law,position_ok,flag_law,memory_law,access_law,data_law,flag_ok,history,after,bits,
    send,consume,broadcast,initial,arrival,addressed,targets]

end Broadcast

#print axioms trace_prefix_closed
#print axioms local_wait_requires_new_set
#print axioms checked_iff_laws
#print axioms fragment_append

end CoreTrace.ResourceExamples
