module A = Extracted_semantics.Axiom_handlers
module Native = Native_handler
open A
module Option = Stdlib.Option

let check condition message = if not condition then failwith message
let require = function Some x -> x | None -> failwith "missing value"
let time f =
  let t = Sys.time () in
  let v = f () in
  (v,Sys.time () -. t)
let len = List.length
let unique xs = List.sort_uniq Stdlib.compare xs
let event_text e =
  Printf.sprintf "%d.%d%s%d" e.owner0.lane e.owner0.site
    (if e.finish then "-" else "+") e.payload0
let trace_text t = String.concat " " (List.map event_text t)
let equal_run label expected actual =
  if expected <> actual then
    failwith (Printf.sprintf "%s expected [%s], got [%s]"
      label (trace_text (snd expected)) (trace_text (snd actual)))
let reject_outside = issue { lane = 47; site = 31 } 19
let recorded_service _ r s = recorded r s
let use_last () xs = match List.rev xs with [] -> Stop | e::_ -> Pick (e,())
let always_stop () _ = Stop
let force_outside () _ = Pick (reject_outside,())
let progress label (r, (stats : Native.stats)) =
  let t = snd r in
  let issues = len (List.filter (fun e -> not e.finish) t) in
  check (stats.resumed + stats.parked = issues + stats.woken) (label ^ " resumed twice");
  check (stats.woken <= stats.parked) (label ^ " invalid wakeup");
  check (stats.decisions >= len t) (label ^ " missing decision");
  r
let compare_all label a p g pi n s =
  let expected = reference a p pi n s [] in
  equal_run (label ^ "/optimized") expected (launch g p pi n s);
  equal_run (label ^ "/native") expected (progress label (Native.launch g p pi n s));
  equal_run (label ^ "/stream") expected (streaming a p pi n s);
  equal_run (label ^ "/native-stream") expected (progress label (Native.streaming a p pi n s))

let all_subsets xs =
  List.fold_right (fun x ys -> ys @ List.map (List.cons x) ys) xs [[]]

(* 在小实例上独立枚举每个候选表和每个子集，检查反例引导搜索的最低成本。 *)
let compare_minimum label a p c =
  let space = all_subsets (basis a) in
  let checked = ref 0 and good = ref 0 and minimum = ref max_int in
  List.iter (fun plan ->
    List.iter (fun features ->
      incr checked;
      let l = assemble plan features in
      match diagnose a p l with
      | Some (Clash (t,u,e)) ->
          check (observation l p t = observation l p u) (label ^ " invalid collision");
          check (answer a p l t e <> answer a p l u e) (label ^ " harmless collision")
      | Some (Lost t) -> check (local l p t = None) (label ^ " spurious loss")
      | None ->
          incr good;
          minimum := min !minimum (cost c (plan,features))) space) (plans a p);
  check (!minimum = cost c (best c a p)) (label ^ " not optimal");
  Printf.printf "minimum %-15s candidates=%d feasible=%d cost=%d\n%!" label !checked !good !minimum

let validate_generate label a p c =
  let g,seconds = time (fun () -> generate c a p) in
  let ts = domain a p in
  let descriptor = g.config in
  check (diagnose a p descriptor = None) (label ^ " invalid winner");
  let n = len a.alphabet + 1 in
  List.iter (fun pi -> compare_all label a p g pi n ())
    [first_enabled;use_last;always_stop;force_outside];
  compare_all label a p g first_enabled 0 ();
  let probes = ref 0 in
  List.iter (fun t ->
    let script_inputs = certificate a p [] t in
    let expected = Stopped,t in
    equal_run label expected (drive g p recorded_service (len t + 1) script_inputs);
    equal_run label expected (launch g p script (len t + 1) t);
    equal_run label expected (execute a p script (len t + 1) t);
    let m = storage descriptor t and fs = require (local descriptor p t) in
    check (candidates (types descriptor) g.events (observe_step descriptor g.decide) m fs =
           menu a p t) (label ^ " reordered menu");
    List.iter (fun e ->
      let w = t @ [e] in
      incr probes;
      compare_all label a p g script (len w + 1) w;
      check (g.decide (key descriptor m fs) e = answer a p descriptor t e)
        (label ^ " successor mismatch")) (reject_outside::a.alphabet)) ts;
  let size = len (sample a p descriptor) in
  let rows = unique (List.map (entry a p descriptor) (sample a p descriptor)) in
  let count_timing k = len (List.filter (fun (_,d) -> d.boundary = k) descriptor.methods) in
  Printf.printf
    "exact %-17s prefixes=%d reps=%d rows=%d probes=%d cells=%d/%d ports=%d split=%d await=%d cpu=%.4fs\n%!"
    label (len ts) size (len rows) !probes (len descriptor.cells) (len (fields a))
    (len descriptor.ports) (count_timing Split) (count_timing Await) seconds;
  g

let check_schedule () =
  let so = validate_generate "gated/state" gated select_program state_price in
  let ro = validate_generate "gated/reply" gated select_program reply_price in
  check (so.config.cells = [] && (types ro.config first).form = Constant 1) "reply tradeoff";
  List.iter (fun (see,expected) ->
    let g = compile_for reply_price gated select_program see in
    let z = optimal_for reply_price gated select_program see in
    check (cost reply_price z = expected) "observation optimum";
    check (conforms gated select_program see (fst z)) "observation lost";
    List.iter (fun t ->
      let recoded = List.map (route g.config) t in
      check (see (position (after select_program t 0)) =
             see (position (after select_program recoded 0))) "cursor";
      compare_all "observed" gated select_program g script (len t + 1) t)
      (domain gated select_program))
    [opaque,2;finished,7;precise_cursor,7];
  let anticipates = validate_generate "echo/state" echo select_program state_price in
  check ((types anticipates.config first).boundary = Split && mode echo select_program first = Await)
    "boundary tradeoff";
  let silent = validate_generate "logging" logging notifier reply_price in
  check ((types silent.config first).form = Constant 0 ||
         (types silent.config first).form = Constant 1) "dead payload";
  List.iter (fun n ->
    let label = Printf.sprintf "capacity-%d" n in
    ignore (validate_generate label (queue0 n) pair_program state_price)) [0;1;2];
  ignore (validate_generate "branch" choice_law either_site state_price);
  ignore (validate_generate "duplicates" { gated with alphabet = q0::gated.alphabet }
            select_program reply_price);
  ignore (validate_generate "empty" {alphabet=[]; laws=[]} select_program state_price);
  compare_minimum "gated/state" gated select_program state_price;
  compare_minimum "gated/reply" gated select_program reply_price;
  compare_minimum "echo/state" echo select_program state_price;
  compare_minimum "capacity-1" (queue0 1) pair_program reply_price;
  check (width read_law snapshot_program (Complete first) = 2) "read resolution width";
  check (certificate read_law snapshot_program [] reverse_results =
    [Action (BeginAt 0);Action (BeginAt 0);Action (Complete second);Rank 1;
     Action (Complete first);Rank 0]) "read certificates";
  check (List.filter (function Rank _ -> true | Action _ -> false)
    (certificate read_law snapshot_program [] [q0;notice;done0 remote 9;done0 first 9]) = [])
    "unnecessary choice";
  check (offer (menu capacity_law capacity_program (occupied 0)) <>
         offer (menu capacity_law capacity_program (occupied 1))) "invisible request";
  check (observation blind capacity_program (occupied 0) =
         observation blind capacity_program (occupied 1)) "invalid counterexample"

let valid_request a p t e =
  let own x = x.owner0 = e.owner0 in
  let same_phase x = own x && x.finish = e.finish in
  let starts = List.filter (fun x -> not x.finish && x.owner0.lane = e.owner0.lane) t in
  let code = List.fold_left (fun c x ->
      match c with Invoke (_,k) -> k x.payload0 | Halt -> failwith "source past return")
      (p e.owner0.lane) starts in
  List.mem e a.alphabet && not (List.exists same_phase t) &&
  if e.finish then List.exists (fun x -> own x && not x.finish) t
  else match code with Halt -> false | Invoke (i,_) -> i = e.owner0.site

(* 独立的列表规范。容量、信号、读取和队列语义均不调用生成的公式或电路。 *)
let open_writes xs t =
  List.filter (fun e -> not e.finish && List.mem e.owner0 xs &&
    not (List.exists (fun f -> f.finish && f.owner0 = e.owner0) t)) t
let limit xs n t e =
  e.finish || not (List.mem e.owner0 xs) || len (open_writes xs t) < n
let snapshot_rule t e =
  if not e.finish || e.owner0 <> remote then true
  else
    let rec prior = function
      | [] -> []
      | x::_ when x.owner0 = remote -> []
      | x::xs -> x::prior xs
    in
    List.for_all (fun x -> x.finish || List.mem (done0 x.owner0 0) t) (prior t)
let memory_rule t e =
  not e.finish || e.owner0 = remote || not (List.mem (done0 remote 9) t) || e.payload0 = 9
let fifo_rule tags n t e =
  let push x = x.owner0.lane <> 2 in
  let enq = List.filter (fun x -> x.finish && push x) t in
  let deq = List.filter (fun x -> x.finish && not (push x)) t in
  if e.finish then
    if push e then len enq - len deq < n
    else len enq > len deq && (not tags || (List.nth enq (len deq)).payload0 = e.payload0)
  else e.owner0 <> pollB || len deq > 0

let verify_stream label a p guard =
  let c = specialize_circuit a and d = static_types a in
  let prefixes = ref 0 and trials = ref 0 in
  let rec explore t m fs =
    incr prefixes;
    check (m = image a t) (label ^ " wrong local state");
    let expected = List.filter (fun e -> valid_request a p t e && guard t e) a.alphabet in
    check (expected = menu a p t) (label ^ " history " ^ trace_text t);
    check (expected = candidates d a.alphabet (probe c d) m fs) (label ^ " wrong menu");
    List.iter (fun e ->
      incr trials;
      let step = probe c d m fs e in
      check (Option.is_some step = List.mem e expected) (label ^ " illegal step");
      match step with
      | None -> ()
      | Some m' -> explore (t@[e]) m' (require (commit d fs e)))
      (reject_outside::a.alphabet)
  in
  let (),seconds = time (fun () -> explore [] c.initial (start d p)) in
  let ts = domain a p and rs = reachable a p [] in
  check (len ts = !prefixes) (label ^ " prefix count");
  check (unique (List.map (code_of a []) ts) = unique (List.map (code_of a []) rs))
    (label ^ " insufficient history classes");
  List.iter (fun (o,m) -> check (early a p o = bypass a p rs o) (label ^ " bypass");
    check (m.boundary <> Await || mode a p o = Await) (label ^ " unsafe wait")) (static_api a);
  Printf.printf "stream %-16s prefixes=%d reps=%d probes=%d cells=%d cpu=%.4fs\n%!"
    label !prefixes (len rs) !trials (len c.initial) seconds

let check_protocols () =
  List.iter (fun n -> verify_stream (Printf.sprintf "queue-%d" n) (queue0 n) pair_program
                      (limit [first;second] n)) [0;1;2];
  verify_stream "capacity-branch" capacity_law capacity_program (limit [remote;second] 1);
  verify_stream "snapshot" snapshot_law snapshot_program snapshot_rule;
  verify_stream "read" read_law snapshot_program memory_rule;
  verify_stream "bit" one_bit peers (fifo_rule false 1);
  List.iter (fun n -> verify_stream (Printf.sprintf "fifo-%d" n) (mailbox n) peers (fifo_rule true n))
    [1;2];
  let () = check (streaming (mailbox 2) peers script 9 received = (Stopped,received)) "FIFO" in
  check (fst (streaming (mailbox 2) peers script 9 swapped) = Rejected (done0 pollA 1))
    "reversed generations";
  check (fst (streaming snapshot_law snapshot_program script 7 crossing) = Stopped) "late write"

let check_separation () =
  List.iter (fun n ->
    let a = Echo.spec n and p = Echo.source in
    let xs = List.init n Fun.id in
    let closed = build (initial_choice a p) and eager = Tradeoff.design n in
    let post = len (private_range closed Echo.sent xs) in
    let transferred = len (private_range eager Echo.sent xs) in
    let heads = len (head_range eager p Echo.sent xs) in
    check (post = n && transferred = 1 && heads = n) "separation cardinality";
    check (len (states a p eager) = 2) "one-bit protocol";
    check ((types closed Echo.root).boundary = Await) "eager call unnecessary for progress";
    check (diagnose a p eager = None) "eager protocol rejected";
    Printf.printf "echo n=%-3d await-after-call=%d split-after-call=%d heads=%d\n%!"
      n post transferred heads) [1;2;3;4;8;16];
  List.iter (fun n ->
    let a = Echo.spec n and p = Echo.source in
    let g,sec = time (fun () -> economical a p precise_cursor) in
    let range = len (states a p g.config) in
    check (range = 2 && (types g.config Echo.root).boundary = Split)
      "cheapest implementation waits";
    let ts = domain a p in
    check (len ts = 1 + (3*n)) "echo length";
    List.iter (fun t ->
      compare_all "echo minimum" a p g script (len t + 1) t;
      List.iter (fun e ->
        let w = t@[e] in
        let expected = reference a p script (len w + 1) w [] in
        equal_run "echo extension" expected (launch g p script (len w + 1) w))
        (reject_outside::a.alphabet)) ts;
    Printf.printf "minimal n=%-3d prefixes=%d states=%d boundary=Split cpu=%.4fs\n%!"
      n (len ts) range sec) [3;4]

let check_projection () =
  let graph = require (Projection.checked_graph 3) in
  let nodes = List.map snd graph in
  let a = protocol nodes and p = network nodes in
  let (c,d),build_time = time (fun () -> specialize_circuit a, static_types a) in
  let ranked = RankedNetwork.law nodes in
  let g,compile_time = time (fun () -> require (Guarded.compile ranked)) in
  check (g.ports = [] && g.events = a.alphabet) "guarded network interface";
  let replay_guarded label pi fuel s expected =
    let log menus state xs = menus := xs :: !menus; pi state xs in
    let old = ref [] and extracted = ref [] and live = ref [] in
    equal_run label expected (run d c (log old) fuel s c.initial (start d p));
    equal_run label expected (AxiomRun.launch g (log extracted) fuel s);
    let result,stats = Native.from_axioms g (log live) fuel s in
    equal_run label expected (progress label (result,stats));
    check (!old = !extracted && !old = !live) (label ^ " menu mismatch");
    stats
  in
  let native = Native.streaming a in
  let run_script = run d c script in
  let serial = require Projection.serialized_records and overlap = require Projection.overlapped_records in
  let checks label records =
    let t = List.map (fun r -> require (Projection.erase graph r)) records in
    check (len t = 125 && len a.alphabet = 125) "Issue 316 cardinality";
    equal_run (label ^ "/verified adapter") (Stopped,t) (require (Projection.check 3 records));
    let (status,result),secs = time (fun () -> run_script (len t + 1) t c.initial (start d p)) in
    equal_run label (Stopped,t) (status,result);
    let raw,stats = native p script (len t + 1) t in
    equal_run label (Stopped,t) (progress label (raw,stats));
    let guarded = replay_guarded label script (len t + 1) t (Stopped,t) in
    check (guarded.woken = stats.woken) "different inferred wakeup count";
    let prefix = List.take_while (fun e -> not (e.finish &&
      (AxiomRun.signature_of g e.owner0).boundary = Await)) t in
    let partial = replay_guarded label script (len prefix+1) prefix (Stopped,prefix) in
    check (partial.parked > partial.woken) "expected an outstanding continuation";
    Printf.printf "guarded316 %-11s rules=%d cells=%d waits=%d prefix=%d held=%d compile=%.4fs\n%!"
      label (len ranked.laws) (len g.initial) guarded.woken (len prefix)
      (partial.parked-partial.woken) compile_time;
    Printf.printf "issue316 %-13s nodes=%d events=%d rules=%d cells=%d waits=%d cpu=%.4fs build=%.4fs\n%!"
      label (len nodes) (len t) (len a.laws) (len c.initial) stats.woken secs build_time;
    t
  in
  let t1 = checks "serialized" serial and t2 = checks "overlapped" overlap in
  check (t1 <> t2) "identical executions";
  let status,generated = run d c first_enabled 126 () c.initial (start d p) in
  check (status = Blocked && len generated = 125) "incomplete automatic schedule";
  equal_run "Issue316 independent history" (Stopped,generated)
    (reference a p script 126 generated []);
  ignore (replay_guarded "first" first_enabled 126 () (Blocked,generated));
  ignore (replay_guarded "last" use_last 126 () (run d c use_last 126 () c.initial (start d p)));
  let e = List.find (fun e -> e.finish) t2 in
  ignore (replay_guarded "premature completion" script 2 [e] (Rejected e,[]));
  equal_run "premature completion" (Rejected e,[]) (run d c script 2 [e] c.initial (start d p))

let check_memory label a p ps =
  let (k,g),seconds = time (fun () -> require (Normalize.minimize a p ps)) in
  let ts = unique (domain a p) in
  check (len (private_states a p g) = k) (label ^ " memory size");
  let normalized = Normalize.retarget a p g in
  let decisions = ref 0 in
  List.iter (fun t ->
    let m = recall g p t and fs = require (local g.config p t) in
    check (m = recall normalized p t) (label ^ " normalization");
    check (candidates (types g.config) g.events (observe_step g.config g.decide) m fs =
           menu a p t) (label ^ " wrong menu");
    equal_run label (Stopped,t) (launch g p script (len t + 1) t);
    List.iter (fun e ->
      let expected = if admitted a p t e then Some (recall g p (t@[e])) else None in
      check (g.decide (key g.config m fs) e = expected) (label ^ " wrong transition");
      incr decisions) (reject_outside::a.alphabet);
    equal_run label (Stopped,t) (progress label (Native.launch g p script (len t+1) t))) ts;
  List.iter (fun pi -> compare_all label a p g pi (len a.alphabet+1) ())
    [first_enabled;use_last;always_stop;force_outside];
  let rows = Compact.table (Coloring.rows a p g.config (fun t -> List.hd (recall g p t))) in
  check (len (unique (List.map fst rows)) = len rows) "duplicate controller keys";
  let total = List.fold_left (fun acc (_,edges) -> acc + len edges) 0 rows in
  Printf.printf
    "minimize %-16s prefixes=%d variants=%d states=%d ports=%d rows=%d edges=%d probes=%d cpu=%.4fs\n%!"
    label (len ts) (len (Normalize.alternatives a p)) k (len ps) (len rows) total !decisions seconds;
  k,g

let check_semantic () =
  let all a = List.map (fun o -> At o) (sites a) in
  List.iter (fun (name,a,p) ->
      let k,_ = check_memory name a p (all a) in
      let k',_ = require (Semantic.synthesize a p precise_cursor (all a)) in
      check (k = k') (name ^ " changed optimum");
      check (Semantic.synthesize_at a p precise_cursor (all a) (plans a p) (k-1) = None)
        (name ^ " accepted smaller budget"))
    ["queue1",queue0 1,pair_program;"queue2",queue0 2,pair_program;
     "gate",gated,select_program;"echo2",echo,select_program;
     "logging",logging,notifier;"empty",{alphabet=[];laws=[]},select_program;
     "duplicates",{gated with alphabet = q0::gated.alphabet},select_program];
  List.iter (fun n ->
    let a = Echo.spec n in
    let k,g = check_memory (Printf.sprintf "echo-%d" n) a Echo.source (all a) in
    check (k=2 && (types g.config Echo.root).boundary = Split) "semantic separation") [3;4;8;16;32];
  List.iter (fun n ->
    let a = ZeroGate.law n and p = ZeroGate.client in
    let k,_ = check_memory (Printf.sprintf "zero-%d" n) a p ZeroGate.ports_for_client in
    check (k=3) "zero test partition";
    if n <= 4 then begin
      let r = cardinal a p (cheapest a p precise_cursor) in
      check (r=2*n) "basis lower bound"
    end) [2;3;4;8;16]

let verify_raw label a (g : AxiomRun.artifact) =
  let heads = AxiomRun.signature_of g in
  let all = unique (Raw.histories a) in
  let check_policy pi n s =
    let expected = Raw.reference a pi n s [] in
    equal_run label expected (AxiomRun.launch g pi n s);
    let result,stats = Native.from_axioms g pi n s in
    equal_run label expected (progress label (result,stats))
  in
  let probes = ref 0 in
  List.iter (fun t ->
    let fs = List.fold_left (fun fs e -> require (Feedback.commit heads fs e))
      (Feedback.boot heads g.branches) t in
    let m = AxiomMemory.memory g t in
    check (AxiomRun.observe heads g.ports fs = Justification.view g t) "view mismatch";
    let offered = List.filter (fun e -> Option.is_some (AxiomRun.test g m fs e)) g.events in
    check (offered = Raw.menu a t) "incorrect raw menu";
    check_policy script (len t+1) t;
    List.iter (fun e ->
      incr probes;
      let w = t@[e] in
      let wanted = if List.mem e offered then Some (AxiomMemory.memory g w) else None in
      check (AxiomRun.test g m fs e = wanted) "incorrect memory transition";
      check_policy script (len w+1) w) (reject_outside::a.alphabet)) all;
  List.iter (fun pi -> check_policy pi (len a.alphabet+1) ())
    [first_enabled;use_last;always_stop;force_outside];
  check_policy first_enabled 0 ();
  let inputs = unique (List.map (fun t -> AxiomMemory.memory g t, Justification.view g t) all) in
  Printf.printf "raw %-17s prefixes=%d probes=%d states=%d ports=%d replies=%d keys=%d\n%!"
    label (len all) !probes (AxiomMemory.size a g) (ResourceSearch.footprint g)
    (ResourceSearch.traffic a g) (len inputs)

type read_phase = New | Reading | Value of int | Done

let read_prefixes () =
  let open ReadAfter in
  let rec enumerate t phase written =
    let plus e = t @ [e] in
    let write = if written then [] else enumerate (plus publish) phase true in
    let read = match phase with
      | New -> enumerate (plus ask) Reading written
      | Reading ->
          let v = Bool.to_int written in
          enumerate (plus (complete v)) (Value v) written
      | Value v -> enumerate (plus (use_value v)) Done written
      | Done -> []
    in
    t :: write @ read
  in
  enumerate [] New false

let check_raw () =
  let open ReadAfter in
  let legal = read_prefixes () in
  check (unique legal = unique (Raw.histories memory)) "read history oracle";
  let basic = require (AxiomSynthesis.synthesis memory) in
  verify_raw "read-registers" memory basic;
  check (Guarded.compile memory = None) "expected inconclusive syntactic check";
  let guarded = require (Guarded.compile GuardedRead.laws_read) in
  verify_raw "read-guarded" memory guarded;
  let pool = ResourceSearch.pool memory in
  let k,g = require (Joint.minimize memory pool) in
  check (AxiomMemory.size memory g = k) "joint bound";
  verify_raw "read-minimal" memory g;
  let d = AxiomRun.signature_of g in
  check ((d r).boundary = Await && unique (ResourceSearch.tokens_at g r) = [0;1])
    "read channel";
  List.iter (fun (t,site) ->
    let result,stats = Native.from_axioms g script (len t+1) t in
    equal_run "native read" (Stopped,t) result;
    check (stats.parked=1 && stats.woken=1) "read wakeup";
    let front = List.rev (List.tl (List.rev t)) in
    check (position (Feedback.body g.branches (Feedback.waiting d) front 0) = Some site)
      "read did not select next request") [before,1;between,2;after,1];
  let no = AxiomSynthesis.witnesses incompatible in
  check (List.exists (function [],Some (Diagnostics.Ambiguous _) -> true | _ -> false) no)
    "expected conflicting histories";
  check (List.exists (function [o],Some (Diagnostics.BlockedCall _) -> o=r | _ -> false) no)
    "expected premature issue";
  check (AxiomSynthesis.synthesis incompatible = None &&
         Joint.minimize incompatible (ResourceSearch.pool incompatible) = None)
    "unimplementable law";
  let budget n p v = ResourceSearch.{ memory_cap=n; port_cap=p; reply_cap=v } in
  let compact = require (ResourceSearch.compile memory (budget k (len pool) 5)) in
  verify_raw "read-budget" memory compact;
  check (ResourceSearch.compile memory (budget k (len pool) 4) = None) "unreachable read budget";
  check (ResourceSearch.compile memory (budget (k-1) (len pool) 5) = None) "insufficient memory"

let check_frontier () =
  List.iter (fun n ->
    let a = FoldLaw.law n in
    let xs = List.init (2*n) Fun.id in
    let expected = [] :: List.concat_map (fun x ->
      let v = x mod n in
      let t = [issue Echo.root x] in
      let u = t @ [done0 Echo.root v] in
      [t;u;u @ [issue {lane=0;site=1+v} 0]]) xs in
    check (unique (Raw.histories a) = unique expected) "folded replies";
    check (unique (AxiomSynthesis.options a) = [[];[Echo.root]]) "fold timing";
    let device = require (MessageCheck.verify a (FoldCompression.machine n)) in
    check (len device.wires=n && len (Messages.formats device Echo.root)=n)
      "fold compressed reply bounds";
    let states = unique (List.map (fun t ->
      let fuel = len t+1 in
      let result = Raw.reference a script fuel t [] in
      equal_run "fold/compressed" result (Messages.launch device script fuel t);
      let native = Native.from_messages device script fuel t in
      equal_run "fold/native" result (progress "fold" native);
      check ((snd native).parked=0) "fold compressed delay";
      fst (require (Messages.at_word device t))) expected)
    in
    check (states=[0;1]) "fold compressed memory";
    let budget m p r = ResourceSearch.{ memory_cap=m; port_cap=p; reply_cap=r } in
    List.iter (fun b ->
      List.iter (fun p ->
        let g = FoldUpper.machine n b p in
        let k = if b then (if p=0 then 2*n+2 else n+1) else 2*max 0 (n-p)+2 in
        let r = if b then 2*n else 3*n in
        let label = Printf.sprintf "fold-%d-%s-%d" n (if b then "late" else "early") p in
        check (FoldUpper.need n b p = k && AxiomMemory.size a g = k) "fold optimality";
        check (ResourceSearch.traffic a g = r && ResourceSearch.footprint g <= p) "fold budget";
        check (Feedback.waiting (AxiomRun.signature_of g) Echo.root = b) "fold boundary";
        if n <= 2 || p=n then verify_raw label a g)
        (unique [0;1;n/2;n;n+1])) [false;true];
    if n <= 3 then begin
      let early = require (ResourceSearch.compile a (budget 2 n (3*n))) in
      let late = require (ResourceSearch.compile a (budget (n+1) 1 (2*n))) in
      let waiting g = Feedback.waiting (AxiomRun.signature_of g) Echo.root in
      check (not (waiting early) && waiting late) "timing switch";
      check (ResourceSearch.compile a (budget n n (3*n-1)) = None) "fold impossible";
      verify_raw "fold-search-early" a early;
      verify_raw "fold-search-late" a late
    end) [2;3;4;8]

let check_tags () =
  let test name a expected_dynamic expected_static =
    let g = require (AxiomSynthesis.synthesis a) in
    let k,c = require (SchedulerTags.synthesize a) in
    let dynamic = TagBoundary.capacity a in
    check (k=expected_static && dynamic=expected_dynamic) (name ^ " tag budget");
    if k>0 then check (SchedulerTags.attempt a (k-1)=None) (name ^ " tag minimum");
    let ts = unique (Raw.histories a) in
    let stable = TagBoundary.policy_for c (fun _ -> TagBoundary.scripted) in
    let rank = adapt recorded_service in
    List.iter (fun t ->
      let n = 1+len t and expected = Stopped,t in
      let tokens = List.map (TagBoundary.key c) t in
      let instructions = TagBoundary.record a [] t in
      check (List.for_all (fun (_,i) -> i<k) tokens) "static token range";
      List.iter (function Rank i -> check (i<dynamic) "rank range" | Action _ -> ()) instructions;
      equal_run name expected (AxiomRun.launch g stable n tokens);
      equal_run name expected (AxiomRun.launch g rank n instructions);
      equal_run name expected (progress name (Native.from_axioms g stable n tokens));
      equal_run name expected (progress name (Native.from_axioms g rank n instructions))) ts;
    Printf.printf "scheduler %-14s prefixes=%d dynamic=%d static=%d\n%!" name (len ts) dynamic k
  in
  test "empty" {alphabet=[]; laws=[]} 0 0;
  test "read" ReadAfter.memory 1 1;
  test "triangle" (TagGraph.law [0,1;1,2;2,0]) 2 3;
  test "cycle4" (TagGraph.law [0,1;1,2;2,3;3,0]) 2 2;
  test "cycle5" (TagGraph.law [0,1;1,2;2,3;3,4;4,0]) 2 3;
  List.iter (fun n ->
    let graph = TagGraph.clique n |> List.filter (fun (x,y) -> x<y) in
    test (Printf.sprintf "complete-%d" n) (TagGraph.law graph) 2 n) [2;3;4;5];
  test "clique3-full" (TagGraph.law (TagGraph.clique 3)) 2 3

let check_optional_heads () =
  let open ResourceSearch in
  List.iter (fun n ->
    let a = HeadGap.law n in
    let all = unique (Raw.histories a) in
    check (len all = 1 + 5*n) "head gap language";
    let g = HeadGap.machine n in
    check (AxiomMemory.size a g = 4 && footprint g = n && traffic a g = 3*n) "head gap cost";
    List.iter (fun o ->
      check (List.exists (List.exists (fun e -> e.owner0=o && not e.finish)) all) "unused site") (sites a);
    let plain = require (AxiomSynthesis.synthesis a) in
    check (AxiomMemory.size a plain >= n) "justified lower bound";
    let has_head g x =
      let d = AxiomRun.signature_of g in
      position (Feedback.body g.branches (Feedback.waiting d) (Echo.sent x) 0)
    in
    check (has_head plain 0=None && has_head g 0=Some 1) "extra position";
    check (List.for_all (fun e -> e.finish) (Raw.menu a (Echo.sent 0)))
      "unexpected permitted child";
    verify_raw (Printf.sprintf "head-gap-%d" n) a g) [2;5;8];
  let a = ReadAfter.memory in
  let budget = {memory_cap=2; port_cap=3; reply_cap=5} in
  let g = require (Unrestricted.compile a budget) in
  verify_raw "optional-read" a g;
  check (Unrestricted.compile a {budget with reply_cap=4} = None) "invalid unrestricted replies";
  check (Unrestricted.compile ReadAfter.incompatible budget = None) "invalid unrestricted mode";
  let a = ZeroGate.law 2 in
  let budget = {memory_cap=2; port_cap=2; reply_cap=2} in
  check (ResourceSearch.compile a budget = None) "justified terminal state";
  let g = require (Unrestricted.compile a budget) in
  check (AxiomMemory.size a g = 2) "optional state";
  verify_raw "optional-zero" a g

let check_message_devices () =
  let open IndexLaw in
  let test n b exhaustive =
    let a=law n b and width=IndexData.width n b in
    let full = ref 0 and partial = ref 0 in
    let samples = unique [0;1;IndexData.block n b - 1;IndexData.block n b;width-2;width-1] in
    List.iter (fun delayed ->
      let g=IndexMachine.build n b delayed in
      check (len g.wires=n+(if delayed then 3 else 2)) "index wires";
      check (len (Messages.formats g mode)=(if delayed then 1 else b)) "index mode codes";
      check (len (Messages.formats g read)=(if delayed then n else IndexData.block n b))
        "index reply codes";
      let compare pi fuel x =
        let expected=Raw.reference a pi fuel x [] in
        equal_run "index/extracted" expected (Messages.launch g pi fuel x);
        let native=Native.from_messages g pi fuel x in
        equal_run "index/native" expected (progress "index" native);
        snd native
      in
      List.iter (fun pi -> ignore (compare pi 8 ()))
        [always_stop;first_enabled;use_last;force_outside;(fun () _ -> Block)];
      for i=0 to 2*b-1 do
        List.iter (fun x ->
          let w=exit n b i x in
          let t=sent i x in
          let stats=compare script 3 t in
          check (stats.parked=Bool.to_int delayed && stats.woken=0) "uncompleted read";
          let wrong=finish_read ((IndexData.answer n b i x+1) mod n) in
          let invalid=t@[wrong] in
          ignore (compare script 4 invalid);
          equal_run "index/reject" (Rejected wrong,t) (Messages.launch g script 4 invalid);
          incr partial;
          for k=0 to len w do
            let ts=Stdlib.List.take k w @ (tick::Stdlib.List.drop k w) in
            let stats=compare script 6 ts in
            check (stats.parked=stats.woken && stats.resumed=4) "index resumption";
            equal_run "index/complete" (Stopped,ts) (Messages.launch g script 6 ts);
            incr full
          done) samples
      done;
      if exhaustive then (
        let verified=require (MessageCheck.verify a g) in
        let histories=unique (Raw.histories a) in
        check (TagBoundary.capacity a=width) "index tag capacity";
        List.iter (fun t ->
          let input=TagBoundary.record a [] t in
          let policy=adapt recorded_service in
          let expected=Stopped,t in
          equal_run "index/extracted-rank" expected (Messages.launch verified policy (len t+1) input);
          equal_run "index/native-rank" expected
            (progress "index" (Native.from_messages verified policy (len t+1) input))) histories;
        let invalid={g with control=(fun _ _ _ -> None)} in
        check (MessageCheck.verify a invalid=None) "lost legal edge";
        let invalid={g with control=(fun _ _ _ -> Some (0,0))} in
        check (MessageCheck.verify a invalid=None) "extra edge";
        let bad_reply m h e = Option.map (fun (s,_) -> s,width+1) (g.control m h e) in
        check (MessageCheck.verify a {g with control=bad_reply}=None) "ill-typed reply")
      ) [false;true];
    Printf.printf "index n=%d b=%d full=%d partial=%d exhaustive=%b\n%!" n b !full !partial exhaustive
  in
  test 3 1 true;
  test 3 2 false

let () =
  check_schedule ();
  check_protocols ();
  check_separation ();
  check_semantic ();
  check_raw ();
  check_frontier ();
  check_tags ();
  check_optional_heads ();
  check_message_devices ();
  check_projection ();
  print_endline "All synthesis checks passed."
