module A = Extracted_semantics.Axiom_handlers
open A
module J = Yojson.Safe.Util
module Option = Stdlib.Option

let check ok what = if not ok then failwith what
let unique xs = List.sort_uniq Stdlib.compare xs
let int n = `Int n
let slot o = `List [int o.lane; int o.site]
let event e = `List [slot e.owner0; `Bool e.finish; int e.payload0]
let array f xs = `List (List.map f xs)
type problem = {name:string; a:theory; budget:Propose.budget; feasible:bool}

let data name a memory ports messages locals tags feasible =
  {name; a; budget={memory; ports; messages; locals; tags}; feasible}
let fold n =
  data (Printf.sprintf "fold-%d" n) (FoldLaw.law n) 2 n
    (fun o -> if o=Echo.root then n else 1) (fun _ -> n+2) (2*n) true
let index n b =
  data (Printf.sprintf "index-%d-%d" n b) (IndexLaw.law n b) 2 (n+2)
    (fun o -> if o=IndexLaw.mode then b else if o=IndexLaw.read then IndexData.block n b else 1)
    (fun j -> if j=0 then n+b+2 else 2) (IndexData.width n b) true
let read =
  data "read" ReadAfter.memory 2 3
    (fun o -> if o=ReadAfter.r then 2 else 1) (fun j -> if j=0 then 5 else 2) 1 true
let local_cases =
  let a={lane=0;site=0} and z={lane=1;site=0} and q={lane=1;site=1} in
  let pair={alphabet=[issue a 0;done0 a 0];laws=[]} in
  let silent={pair with laws=[Closing,Eq0 (Lit 0,Lit 1)]} in
  let r={lane=0;site=1} in
  let sequential={alphabet=[issue a 0;issue z 0;issue r 0;done0 r 0];
                  laws=[Is z,occurs (Is a);Is r,occurs (Is z)]} in
  let values=[0;1;2] in
  let relay={
    alphabet=List.map (issue a) values @ List.map (issue z) values;
    laws=(Is z,occurs (Is a)) :: List.map (match_value (Is a) 0 (Is z)) values}
  in
  let received={
    alphabet=[issue a 0;issue z 0;done0 a 0;done0 a 1;issue q 0;issue q 1];
    laws=[Is z,occurs (phase a false);Closing,occurs (Is z);Is q,occurs Closing;
          match_value Closing 0 (Is q) 0;match_value Closing 0 (Is q) 1]}
  in
  [data "pair" pair 1 2 (fun _ -> 1) (fun _ -> 3) 1 true;
   data "sequential" sequential 1 3 (fun _ -> 1) (fun j -> if j=0 then 4 else 2) 1 true;
   data "silent" silent 1 1 (fun _ -> 0) (fun _ -> 2) 1 true;
   data "silent-private" silent 2 0 (fun _ -> 0) (fun _ -> 2) 1 true;
   data "relay" relay 1 4 (fun o -> if o=a then 3 else 1) (fun j -> if j=0 then 4 else 2) 3 true;
   data "received" received 1 4 (fun o -> if o=a then 2 else 1) (fun j -> if j=0 then 4 else 3) 2 true]
let cases =
  let i = index 3 1 and f = fold 3 in
  local_cases @ [data "empty" {alphabet=[];laws=[]} 1 0 (fun _ -> 0) (fun _ -> 1) 0 true;
   read; {read with name="read-duplicate";a={ReadAfter.memory with
     alphabet=ReadAfter.ask::ReadAfter.memory.alphabet}};
   {name="read-conflict";a=ReadAfter.incompatible;feasible=false;
      budget={read.budget with memory=12;ports=7;locals=(fun _ -> 8)}};
   fold 2; f; fold 5; {f with name="fold-one-state";feasible=false;
     budget={f.budget with memory=1}};
   i; {i with name="index-no-room";feasible=false;
       budget={i.budget with messages=(fun o -> if o=IndexLaw.read then 2 else 1)}};
   index 2 2;
   {i with name="index-roomy";budget={i.budget with memory=4;ports=6;
     locals=(fun j -> if j=0 then 7 else 2)}}]
let alphabet c = unique c.a.alphabet
let export c =
  let b = c.budget and a = c.a and alpha = alphabet c in
  let index e = int (Option.get (Stdlib.List.find_index ((=) e) alpha)) in
  let prefixes = unique (Raw.histories a) in
  `Assoc ["name",`String c.name; "events",array event alpha;
          "prefixes",array (array index) prefixes;
          "messages",array (fun o -> `List [slot o;int (b.messages o)]) (sites a);
          "locals",array (fun j -> `List [int j;int (b.locals j)]) (lanes a);
          "states",int b.memory;"ports",int b.ports;"tags",int b.tags]

let natural v = let x=J.to_int v in check (x>=0) "negative number"; x
let pair f g v =
  match J.to_list v with [x;y] -> f x,g y | _ -> failwith "expected pair"
let position v = let lane,site=pair natural natural v in {lane;site}
let port v =
  match J.to_list v with
  | [`String "busy";j] -> Busy (natural j)
  | [`String "at";o] -> At (position o)
  | _ -> failwith "illegal port"
let node v =
  let where_at,targets=pair natural (J.convert_each natural) v in
  {LocalGraph.where_at;targets}
let guide c json =
  let alpha=alphabet c in
  let action = pair (fun e -> List.nth alpha (natural e)) (pair natural natural) in
  let field name f = J.convert_each f (J.member name json) in
  Propose.{delay_at=field "wait" position; signals=field "ports" port;
    graphs=field "graphs" (pair natural (J.convert_each node));
    decisions=field "rows" (pair (J.convert_each natural) (J.convert_each action))}

let verify c v =
  let a=c.a and b=c.budget in
  if v=`Null then (
    check (not c.feasible) (c.name ^ " no candidate found");
    Printf.printf "search %-17s no model within bounds\n%!" c.name)
  else (
    check c.feasible (c.name ^ " unexpected candidate");
    let p=guide c v in
    let g=match Propose.compile a b p with
      | Some g -> g | None -> failwith (c.name ^ " candidate rejected") in
    let prefixes = unique (Raw.histories a) in
    let states = unique (List.map (fun t -> fst (Option.get (Messages.at_word g t))) prefixes) in
    let count j = ReachableGraph.cost a g j (Propose.fragment p j) in
    let replies o = List.length (Messages.formats g o) in
    let rank = adapt (fun _ r x -> recorded r x) in
    List.iter (fun t ->
      let n=List.length t+1 in
      let expected=Stopped,t and xs=TagBoundary.record a [] t in
      check (Messages.launch g rank n xs=expected) "rank replay";
      check (fst (Native_handler.from_messages g rank n xs)=expected) "native rank replay";
      let z=Option.get (Messages.at_word g t) in
      let menu=List.filter (fun e -> Option.is_some (Messages.probe g z e)) g.letters in
      check (menu=Raw.menu a t) "menu order") prefixes;
    let reject description budget plan =
      check (Propose.compile a budget plan=None) (c.name ^ " accepted " ^ description)
    in
    reject "empty private memory" {b with memory=0} p;
    if a.alphabet<>[] then (
      reject "no actions" b {p with decisions=[]};
      reject "no continuations" b {p with graphs=[]};
      reject "no local memory" {b with locals=(fun _ -> 0)} p;
      if List.exists (fun o -> replies o>0) (sites a) then
        reject "no replies" {b with messages=(fun _ -> 0)} p;
      reject "no tags" {b with tags=0} p;
      if p.signals<>[] then reject "no ports" {b with ports=0} p);
    List.iter (fun j ->
      reject "too few reachable nodes" {b with locals=(fun k -> if k=j then count j-1 else b.locals k)} p)
      (lanes a);
    let show values = String.concat "," (List.map string_of_int values) in
    Printf.printf "certified %-14s prefixes=%d states=%d ports=%d waits=%d replies=[%s] locals=[%s] tags=%d rows=%d\n%!"
      c.name (List.length prefixes) (List.length states) (List.length p.signals)
      (List.length p.delay_at) (show (List.map replies (unique (sites a))))
      (show (List.map count (unique (lanes a)))) (TagBoundary.capacity a) (List.length p.decisions))
let () =
  match Array.to_list Sys.argv with
  | [_;"export"] -> Yojson.Safe.to_channel stdout (array export cases);print_newline ()
  | [_;"verify";file] ->
      let answers = J.to_assoc (Yojson.Safe.from_file file) in
      let names = List.sort String.compare (List.map (fun c -> c.name) cases) in
      check (List.sort String.compare (List.map fst answers)=names) "case list";
      List.iter (fun c -> verify c (List.assoc c.name answers)) cases
  | _ -> failwith "compressed (export | verify candidates.json)"
