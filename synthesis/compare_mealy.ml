module A = Extracted_semantics.Axiom_handlers
open A

let unique xs = List.sort_uniq Stdlib.compare xs
let array f xs = `List (List.map f xs)
let number i = `Int i
let slot o = `List [number o.lane;number o.site]
let event e = `List [slot e.owner0;`Bool e.finish;number e.payload0]
let wire = function
  | Busy j -> `List [`String "busy";number j]
  | At o -> `List [`String "at";slot o]
let optimum a ps =
  match Joint.minimize a ps with
  | None -> `Null
  | Some (k,g) ->
      if AxiomMemory.size a g <> k then failwith "size";
      number k
let profile a ts ps =
  let collect waits =
    let g = Joint.select a waits ps in
    `Assoc [
      "wait",array slot waits;
      "heads",array (fun t -> array number (Justification.view g t)) ts;
      "replies",number (ResourceSearch.traffic a g)]
  in
  `Assoc [
    "ports",array wire ps;
    "variants",array collect (AxiomSynthesis.options a);
    "minimum",optimum a ps]
let theory name a ports =
  let ts = unique (Raw.histories a) in
  let alpha = unique a.alphabet in
  let index e = Stdlib.List.find_index ((=) e) alpha |> Stdlib.Option.get in
  let profiles = unique ([] :: ResourceSearch.pool a :: ports) in
  let data = `Assoc [
    "name",`String name;
    "events",array event alpha;
    "prefixes",array (array (fun e -> number (index e))) ts;
    "profiles",array (profile a ts) profiles] in
  Printf.eprintf "exported %s prefixes=%d interfaces=%d\n%!" name (List.length ts) (List.length profiles);
  data
let () =
  let examples = [
    "empty",{alphabet=[];laws=[]},[];
    "read",ReadAfter.memory,[[Busy 0];[At ReadAfter.r; Busy 1]; [At ReadAfter.r; Busy 0; Busy 1]];
    "conflicting",ReadAfter.incompatible,[];
    "zero-4",ZeroGate.law 4,[[Busy 0]];
    "parallel",{alphabet=[issue {lane=0;site=0} 0;issue {lane=1;site=0} 1];laws=[]},
      [[Busy 0];[Busy 1]];
    "triangle",TagGraph.law [0,1;1,2;2,0],[[Busy 0]];
    "duplicate",{ReadAfter.memory with alphabet=ReadAfter.ask::ReadAfter.memory.alphabet},[];
    "fold-2",FoldLaw.law 2,[[Busy 0];FoldUpper.columns 1;FoldUpper.columns 2];
    "fold-3",FoldLaw.law 3,[[Busy 0];FoldUpper.columns 1;FoldUpper.columns 2;FoldUpper.columns 3]
  ] in
  Yojson.Safe.to_channel stdout (array (fun (name,a,ps) -> theory name a ps) examples);
  print_newline ()
