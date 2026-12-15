module A = Extracted_semantics.Axiom_handlers
open A
module T = IndexLaw.Table
module Option = Stdlib.Option

let check test reason = if not test then failwith reason
let distinct xs = List.sort_uniq Stdlib.compare xs
let range n = List.init n Fun.id
let matrix outputs rows =
  let cols = Array.length rows.(0) in
  check (Array.for_all (fun r -> Array.length r=cols) rows) "nonrectangular table";
  {T.rows=Array.length rows;cols;outputs;cell=(fun i x -> rows.(i).(x))}
let asymmetric = matrix 3 [|
  [|0;0;1;1;2|];[|1;1;2;2;0|];[|0;2;0;2;1|];[|1;0;1;0;2|]|]
let sparse = matrix 6 [|[|1;4;4|];[|4;1;1|];[|1;4;4|]|]
let partial = matrix 3 [|[|0;1;0;2|];[|1;2;1;0|];[|1;2;2;1|]|]
let constant = matrix 1 [|[|0|]|]
let cases = [
  "index-3-2",IndexLaw.coordinates 3 2,2,2,9,7;
  "asymmetric",asymmetric,2,2,3,7;
  "sparse",sparse,2,1,2,5;
  "partial",partial,2,2,3,7;
  "constant",constant,2,1,1,4]
let compile a m u r l p k = TableAxioms.compile a m u r l p k
let compare name expected actual = check (expected=actual) name

let verify (name,f,m,u,r,l) =
  let a=T.law f in
  let k=max f.rows f.cols in
  check (TableBounds.tags f=k) "schedule capacity";
  let values=distinct (List.concat_map (fun i -> List.map (f.cell i) (range f.cols)) (range f.rows)) in
  let d=List.length values in
  check (TableFactor.results f=d) "reachable results";
  let t0=Sys.time () in
  let recovered=Option.get (TableAxioms.recognize a) in
  check (T.law recovered=a) "recognition roundtrip";
  let t1=Sys.time () in
  let generated=Option.get (compile a m u r l 2 k) in
  let t2=Sys.time () in
  Printf.eprintf "timing %s recognition=%.4fs compile_including_recognition=%.4fs\n%!"
    name (t1-.t0) (t2-.t1);
  let impossible b c e j p t =
    check (TableSearch.compile recovered b c e j p t=None) (name ^ " smaller budget")
  in
  impossible 1 u r l 2 k;
  impossible m u r l 1 k;
  impossible m u r l 2 (k-1);
  impossible m 0 r l 2 k;
  impossible m u 0 l 2 k;
  impossible m u r (d+2) 2 k;
  if name="index-3-2" || name="asymmetric" then begin
    impossible m (u-1) r l 2 k;
    check (compile a m u (r-1) l 2 k=None) "insufficient read budget";
    impossible m u r (l-1) 2 k
  end;
  let reorder={a with laws=List.rev a.laws} in
  check (TableAxioms.recognize reorder=None) "rule order";
  let missing={a with laws=List.tl a.laws} in
  check (TableAxioms.recognize missing=None) "missing rule";
  check (compile missing m u r l 2 k=None) "invalid rules";
  check (List.length generated.wires=d+2) "wire count";
  let modes=List.length (Messages.formats generated IndexLaw.mode) in
  let replies=List.length (Messages.formats generated IndexLaw.read) in
  check (modes<=u) "mode replies";
  check (replies<=r) "read replies";
  check (not (Feedback.waiting generated.api IndexLaw.read)) "immediate feedback";
  let t3=Sys.time () in
  let histories=distinct (Raw.histories a) in
  let count=List.length histories in
  Printf.eprintf "timing %s negative_cases=%.4fs reference_prefixes=%.4fs\n%!"
    name (t3-.t2) (Sys.time ()-.t3);
  check (count=2+3*f.rows+15*f.rows*f.cols) "interleaved prefixes";
  let words=List.concat_map (fun i -> List.map (fun x ->
      let v=f.cell i x in
      [issue IndexLaw.mode i;issue IndexLaw.read x;done0 IndexLaw.read v;
       issue {lane=0;site=v+2} 0]) (range f.cols)) (range f.rows) in
  let prefixes w=List.map (fun i -> Stdlib.List.take i w) (range (List.length w+1)) in
  let interleave w=w::List.map (fun i ->
    Stdlib.List.take i w @ (IndexLaw.tick :: Stdlib.List.drop i w)) (range (List.length w+1)) in
  let oracle=List.concat_map (fun w -> List.concat_map interleave (prefixes w)) words in
  check (distinct oracle=histories) "independent language";
  let policy=TagBoundary.policy_for TableBounds.code (fun _ -> TagBoundary.scripted) in
  let tag=TagBoundary.key TableBounds.code in
  let memory=List.map (fun t ->
    let w=Option.get (Messages.at_word generated t) in
    let offered=List.filter (fun e -> Option.is_some (Messages.probe generated w e)) generated.letters in
    check (offered=Raw.menu a t) "ordered menu";
    let fuel=1+List.length t and input=List.map tag t in
    check (List.for_all (fun (_,j) -> j<k) input) "tag out of range";
    let expected=Stopped,t in
    compare "extracted table" expected (Messages.launch generated policy fuel input);
    compare "native table" expected (fst (Native_handler.from_messages generated policy fuel input));
    fst w) histories in
  let states=List.length (distinct memory) in
  check (states<=m) "private states";
  let run pi n x =
    let expected=Raw.reference a pi n x [] in
    compare "extracted policy" expected (Messages.launch generated pi n x);
    compare "native policy" expected (fst (Native_handler.from_messages generated pi n x))
  in
  run first_enabled 8 ();
  run (fun () _ -> Block) 1 ();
  run (fun () _ -> Stop) 2 ();
  run first_enabled 0 ();
  List.iter (fun i -> List.iter (fun x ->
    let t=IndexLaw.sent i x in
    run script 3 t;
    run script 4 (t@[IndexLaw.finish_read (f.cell i x+1)])) (range f.cols)) (range f.rows);
  Printf.eprintf "table %-12s size=%dx%d results=%d prefixes=%d states=%d modes=%d replies=%d local_cap=%d ports=%d tags=%d\n%!"
    name f.rows f.cols d count states modes replies l (List.length generated.wires) k

let array f xs = `List (List.map f xs)
let int x = `Int x
let query (f:T.matrix) (m,u,r,l,p,k) =
  let answer=TableSearch.compile f m u r l p k in
  `List [int m;int u;int r;int l;int p;int k;`Bool (Option.is_some answer)]
let export (name,f,m,u,r,l) =
  let k=max f.T.rows f.cols in
  let profiles=distinct [
    m,u,r,l,2,k; m-1,u,r,l,2,k; m,u-1,r,l,2,k; m,u,r-1,l,2,k;
    m,u,r,l-1,2,k; m,u,r,l,1,k; m,u,r,l,2,k-1;
    m+1,u,r,l,2,k; m+1,1,r,l,2,k; m,u,r+1,l,2,k] in
  let row i=array (fun x -> int (f.cell i x)) (range f.cols) in
  `Assoc ["name",`String name;"table",array row (range f.rows);
          "cases",array (query f) profiles]
let binary bits =
  let f:T.matrix={rows=3;cols=2;outputs=2;cell=(fun i x -> (bits lsr (2*i+x)) land 1)} in
  let l=TableFactor.results f+4 in
  export (Printf.sprintf "binary-%02d" bits,f,2,2,2,l)
let () =
  check (TableAxioms.recognize ReadAfter.memory=None) "unrelated protocol";
  check (TableSearch.compile (matrix 1 [|[|1|]|]) 2 1 1 4 2 1=None) "overflowing entry";
  check (TableSearch.compile (matrix 1 [|[||]|]) 2 1 1 4 2 1=None) "zero columns";
  check (TableSearch.compile {T.rows=0;cols=1;outputs=1;cell=(fun _ _ -> 0)}
    2 1 1 4 2 1=None) "zero rows";
  List.iter verify cases;
  Yojson.Safe.to_channel stdout (`List (List.map export cases @ List.init 64 binary));
  print_newline ()
