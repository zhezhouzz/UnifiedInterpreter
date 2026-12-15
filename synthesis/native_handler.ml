module A = Extracted_semantics.Axiom_handlers
open A
module Option = Stdlib.Option

(* 直接使用推导出的接口表。只有提交才能恢复这些一次性续体。 *)
type empty = |
type _ Effect.t +=
  | Silent_call : slot -> empty Effect.t
  | Fixed_call : slot -> unit Effect.t
  | Value_call : slot -> int Effect.t

type fiber =
  | Finished
  | Pending of slot * (int -> (unit -> fiber) option)
  | Parked_on of slot * (unit -> fiber)
  | Waiting_value of slot * (int -> (unit -> fiber) option)

type stats = {
  mutable decisions : int;
  mutable probes : int;
  mutable resumed : int;
  mutable parked : int;
  mutable woken : int;
}

let request d o =
  match (d o).form with
  | Silent -> (match Effect.perform (Silent_call o) with _ -> .)
  | Constant v ->
      Effect.perform (Fixed_call o);
      v
  | Dynamic _ -> Effect.perform (Value_call o)

let branch stats d j program =
  let rec eval = function
    | Halt -> ()
    | Invoke (site, k) -> eval (k (request d { lane = j; site }))
  in
  let resume k value () =
    stats.resumed <- stats.resumed + 1;
    Effect.Deep.continue k value
  in
  Effect.Deep.match_with eval (program j)
    { retc = (fun () -> Finished);
      exnc = raise;
      effc =
        (fun (type a) (e : a Effect.t) ->
          match e with
          | Silent_call o ->
              Some (fun (_ : (a, _) Effect.Deep.continuation) ->
                Pending (o, fun _ -> None))
          | Fixed_call o ->
              Some (fun (k : (a, _) Effect.Deep.continuation) ->
                Pending (o, fun x ->
                  if (d o).form = Constant x then Some (resume k ()) else None))
          | Value_call o ->
              Some (fun (k : (a, _) Effect.Deep.continuation) ->
                Pending (o, fun x ->
                  match (d o).form with
                  | Dynamic (a,b,vs) when x = a || x = b || List.mem x vs ->
                      Some (resume k x)
                  | _ -> None))
          | _ -> None) }

let visible get = function
  | At o -> (match get o.lane with Pending (a,_) -> a = o | _ -> false)
  | Busy j -> (match get j with Pending _ -> true | _ -> false)

let deliver_event stats d get e =
  let o = e.owner0 in
  match e.finish, get o.lane with
  | true, Parked_on (w,k) when w = o ->
      stats.woken <- stats.woken + 1;
      Some (k ())
  | true, f -> Some f
  | false, Pending (a,k) when a = o ->
      Option.map (fun resume ->
          match (d o).boundary with
          | Atomic | Split -> resume ()
          | Await ->
              stats.parked <- stats.parked + 1;
              Parked_on (o,resume)) (k e.payload0)
  | false, _ -> None

(* 回复依赖完成载荷时，仅在完成事件到达时恢复一次。 *)
let deliver_value stats d get e =
  let o = e.owner0 in
  match e.finish, get o.lane, (d o).boundary with
  | true, Waiting_value (w,k), Await when w = o ->
      stats.woken <- stats.woken + 1;
      Option.map (fun resume -> resume ()) (k e.payload0)
  | true, _, Await -> None
  | true, f, _ -> Some f
  | false, Pending (a,k), Await when a = o ->
      stats.parked <- stats.parked + 1;
      Some (Waiting_value (o,k))
  | false, Pending (a,k), _ when a = o -> Option.map (fun resume -> resume ()) (k e.payload0)
  | false, _, _ -> None

let execute_events deliver alphabet d initial test p pi fuel state =
  let stats = { decisions = 0; probes = 0; resumed = 0; parked = 0; woken = 0 } in
  let threads = Hashtbl.create 4 in
  let get j =
    match Hashtbl.find_opt threads j with
    | Some f -> f
    | None ->
        let f = branch stats d j p in
        Hashtbl.add threads j f;
        f
  in
  let rec loop n s m rev_trace =
    let output status = ((status, List.rev rev_trace),stats) in
    if n = 0 then output Expired
    else
      let check e =
        stats.probes <- stats.probes + 1;
        test get m e
      in
      let offered = List.filter (fun e -> Option.is_some (check e)) alphabet in
      stats.decisions <- stats.decisions + 1;
      match pi s offered with
      | Stop -> output Stopped
      | Block -> output Blocked
      | Pick (e,s') ->
          match check e with
          | None -> output (Rejected e)
          | Some (m',reply) ->
              match deliver stats d get reply with
              | None -> output (Fault e)
              | Some f ->
                  Hashtbl.replace threads e.owner0.lane f;
                  loop (n-1) s' m' (e::rev_trace)
  in
  loop fuel state initial []

let route_event test route get m e =
  Option.map (fun next -> next,route e) (test get m e)

let launch g =
  let test get m =
    let args = List.map (fun x -> Bool.to_int (visible get x)) g.config.ports in
    g.decide (m @ args)
  in
  execute_events deliver_event g.events (types g.config) g.initial_state
    (route_event test (route g.config))

let streaming a =
  let c = specialize_circuit a and d = static_types a in
  let test get m e =
    if e.finish || visible get (At e.owner0) then c.transition e m else None
  in
  execute_events deliver_event a.alphabet d c.initial (route_event test Fun.id)

let from_axioms (g : AxiomRun.artifact) =
  let test get m =
    let args = List.map (fun x -> Bool.to_int (visible get x)) g.ports in
    g.inspect (m @ args)
  in
  execute_events deliver_value g.events (AxiomRun.signature_of g) g.initial
    (route_event test Fun.id) g.branches

let from_messages (g : Messages.device) =
  let test get m e =
    let bits = List.map (fun x -> Bool.to_int (visible get x)) g.wires in
    Option.map (fun (next,reply) -> next,Messages.packet e reply) (g.control m bits e)
  in
  execute_events deliver_value g.letters g.api g.start test g.client
