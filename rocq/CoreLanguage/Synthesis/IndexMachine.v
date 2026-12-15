From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export IndexLower.
Import ListNotations.
Set Implicit Arguments.

Module IndexMachine.
Import Feedback Messages IndexData IndexLaw.

(* 端口只暴露分支 0 的下个请求位置以及分支 1 是否已有请求。 *)
Fixpoint first (xs : bank) : option nat :=
  match xs with
  | [] => None
  | 0::ys => option_map S (first ys)
  | _ => Some 0
  end.
Definition columns n (d:bool) := map (fun i => At (Slot 0 i))
  (if d then seq 0 (n+2) else seq 1 (n+1)).
Definition ps n d := Busy 1 :: columns n d.
Definition exposed (d:bool) (h:option nat) :=
  if d then h else match h with Some (S i) => Some (S i) | _ => None end.
Definition scan (d:bool) vs := if d then first (tl vs) else option_map S (first (tl vs)).
Definition ready j (c : code) (s : signature) : thread s := (None,translate s j c).
Lemma first_none k i :
  first (map (fun j => bit (active None j)) (seq i k)) = None.
Proof. induction k in i |- *;[reflexivity|cbn [seq map first active bit];now rewrite IHk]. Qed.
Lemma first_some k i v : i <= v -> v < i+k ->
  first (map (fun j => bit (active (Some v) j)) (seq i k)) = Some (v-i).
Proof.
  induction k in i |- *;[lia|]. intros H Hk. cbn [seq map active].
  destruct (Nat.eqb_spec v i) as [->|Hne];[now rewrite Nat.sub_diag|].
  cbn [bit first]. rewrite IHk by lia. cbn [option_map]. f_equal;lia.
Qed.
Lemma measure_main s (fs : pool s) n d h :
  AxiomRun.header (fs 0) = h -> (forall v, h=Some v -> v<n+2) ->
  scan d (AxiomRun.observe (ps n d) fs) = exposed d h.
Proof.
  intros H Hb. unfold scan,AxiomRun.observe,ps,columns,exposed. cbn [map tl]. rewrite map_map.
  cbn [AxiomRun.measure lane site]. rewrite H. destruct d,h as [v|].
  - rewrite first_some by (specialize (Hb _ eq_refl);lia). now rewrite Nat.sub_0_r.
  - apply first_none.
  - destruct v as [|v].
    + assert (Z:forall k i, first (map (fun j=>bit (active (Some 0) j)) (seq (S i) k))=None).
      { induction k in |- *;intro i;[reflexivity|]. cbn [seq map first active bit]. now rewrite IHk. }
      now rewrite Z.
    + rewrite first_some by (specialize (Hb _ eq_refl);lia). cbn [option_map]. f_equal;lia.
  - now rewrite first_none.
Qed.
Inductive stage := Initial | Chosen (m:nat) | Waiting (v:nat) | Using (v:nat) | Final.
Definition phase (n b : nat) (d:bool) (t:word) :=
  match t with
  | [] => Initial
  | [i] => Chosen (if d then payload i else group b (payload i))
  | [i;x] => Waiting (answer n b (payload i) (payload x))
  | [_;_;v] => Using (payload v)
  | _ => Final
  end.
Definition head (d:bool) s :=
  match s with
  | Initial => Some 0
  | Chosen _ => Some 1
  | Waiting v => if d then None else Some (S (S v))
  | Using v => Some (S (S v))
  | Final => None
  end.
Definition store n (d:bool) s :=
  match s with
  | Initial => 0
  | Chosen m => m
  | Waiting v => if d then v else 0
  | Using v => 1
  | Final => if d then n else 1
  end.
Definition recover n (d:bool) m h :=
  match h with
  | Some 0 => Initial
  | Some 1 => Chosen m
  | Some (S (S v)) => if d || (m =? 1) then Using v else Waiting v
  | None => if d then (if m <? n then Waiting m else Final)
            else if m =? 0 then Initial else Final
  end.
Definition valid_stage n b (d:bool) s :=
  match s with
  | Initial | Final => True
  | Chosen m => m < (if d then 2*b else 2)
  | Waiting v | Using v => v<n
  end.
Lemma recover_ok n b d s : valid_stage n b d s -> recover n d (store n d s) (exposed d (head d s)) = s.
Proof.
  destruct s,d;cbn [valid_stage recover store head exposed];try reflexivity.
  - intro H; now rewrite (proj2 (Nat.ltb_lt _ _) H).
  - now rewrite Nat.ltb_irrefl.
Qed.
Lemma valid_head n b d s : valid_stage n b d s -> forall v, head d s = Some v -> v<n+2.
Proof. destruct s,d;cbn [valid_stage head];intros H v' E;try discriminate;injection E as <-;lia. Qed.
Lemma stage_ok n b d t : 0<n -> prefix n b t -> valid_stage n b d (phase n b d t).
Proof.
  intros Hn Ht. destruct Ht;[exact I| |apply answer_bound|apply answer_bound|exact I];try assumption.
  destruct d;[exact H|exact (proj1 (range b H))].
Qed.
Definition read_reply n b (d:bool) := if d then n else block n b.
Definition mode_reply b (d:bool) := if d then 1 else b.
Definition interface n b (d:bool) : signature := fun o =>
  match lane o,site o with
  | 0,0 => Desc (choose (seq 0 (mode_reply b d))) Atomic
  | 0,1 => Desc (choose (seq 0 (read_reply n b d))) (if d then Await else Split)
  | _,_ => Desc (Constant 0) Atomic
  end.
Definition finish_at v := Invoke (S (S v)) (fun _ => Halt).
Definition read_at n (d:bool) i :=
  Invoke 1 (fun v => finish_at (if d then v else digit n i v)).
Definition run_main n d := Invoke 0 (read_at n d).
Definition other := Invoke 0 (fun _ => Halt).
Definition program n d : Programs.program :=
  fun j => match j with 0 => run_main n d | 1 => other | _ => Halt end.
Definition name_at o e := same o (owner e) && negb (finish e).
Definition flag e := match event_dec e tick with left _ => true | right _ => false end.
Definition permitted s e :=
  match s with
  | Initial => name_at mode e
  | Chosen _ => name_at read e
  | Waiting v => if event_dec (finish_read v) e then true else false
  | Using v => if event_dec (use v) e then true else false
  | Final => false
  end.
Definition send_index b (d:bool) i := if d then 0 else offset b i.
Definition tell n b (d:bool) s e : response :=
  let x := payload e in
  match s with
  | Initial => (if d then x else group b x,send_index b d x)
  | Chosen m => if d then (answer n b m x,0) else (0,half n b m x)
  | Waiting v => (1,v)
  | Using _ | Final => (if d then n else 1,0)
  end.
Definition decide n b d m (vs:bank) e :=
  if flag e then (if hd 0 vs =? 1 then Some (m,0) else None)
  else let s := recover n d m (scan d vs) in
       if permitted s e then Some (tell n b d s e) else None.
Definition build n b d :=
  let a := law n b in
  Device (alphabet a) (interface n b d) (program n d) (ps n d) 0
    (fun m vs e => if in_dec event_dec e (alphabet a) then decide n b d m vs e else None).
Theorem timing n b d : waiting (api (build n b d)) read = d.
Proof. now destruct d. Qed.
Lemma typed n b d : 0<n -> AxiomAPI.permitted (law n b) (waiting (api (build n b d))).
Proof.
  intros Hn [[|j] [|[|i]]] Hw;try discriminate.
  assert (Hin : In (finish_read 0) (alphabet (law n b))).
  { apply members. right;right;right;left;eauto. }
  apply filter_In. split.
  - apply nodup_In. exact (in_map owner _ _ Hin).
  - apply existsb_exists;exists (finish_read 0);auto.
Qed.
Lemma permitted_spec n b d t e :
  prefix n b t -> In e (alphabet (law n b)) ->
  (permitted (phase n b d t) e = true <-> step n b t e).
Proof.
  intros Hp Hin. split.
  - destruct Hp; cbn [phase];unfold permitted.
    + apply members in Hin as [->|[(i & Hi & ->)|[(x & Hx & ->)|[(v & Hv & ->)|(v & Hv & ->)]]]];
        try discriminate;intro;now constructor.
    + apply members in Hin as [->|[(i' & Hi & ->)|[(x & Hx & ->)|[(v & Hv & ->)|(v & Hv & ->)]]]];
        try discriminate;intro;now constructor.
    + change ((if event_dec (finish_read (answer n b i x)) e then true else false)=true ->
              step n b (sent i x) e).
      destruct (event_dec _ _) as [<-|E];[intro;now constructor|discriminate].
    + change ((if event_dec (use (answer n b i x)) e then true else false)=true ->
              step n b (back n b i x) e).
      destruct (event_dec _ _) as [<-|E];[intro;now constructor|discriminate].
    + discriminate.
  - intro He. destruct He;try reflexivity.
    + change ((if event_dec (finish_read (answer n b i x)) (finish_read (answer n b i x))
              then true else false)=true). destruct (event_dec _ _);congruence.
    + change ((if event_dec (use (answer n b i x)) (use (answer n b i x))
              then true else false)=true). destruct (event_dec _ _);congruence.
Qed.
Definition branch_at n b d (t:word) : thread (interface n b d) :=
  let s := interface n b d in
  match t with
  | [] => ready 0 (run_main n d) s
  | [i] => ready 0 (read_at n d (send_index b d (payload i))) s
  | [i;x] =>
      if d then (Some read,translate s 0 (read_at n d 0))
      else ready 0 (finish_at (answer n b (payload i) (payload x))) s
  | [_;_;v] => ready 0 (finish_at (payload v)) s
  | _ => ready 0 Halt s
  end.
Definition peer (s:signature) (alive:bool) := ready 1 (if alive then other else Halt) s.
Lemma branch_head n b d t :
  AxiomRun.header (branch_at n b d t) = head d (phase n b d t).
Proof.
  destruct t as [|i [|x [|v [|r y]]]];destruct d;reflexivity.
Qed.
Definition phase_at n b d t := phase n b d (main t).
Definition matches_state n b d (t:word) (z:state (build n b d)) :=
  fst z = store n d (phase_at n b d t) /\
  snd z 0 = branch_at n b d (main t) /\ snd z 1 = peer (interface n b d) (live t).
Arguments matches_state n b d t z : clear implicits.
Lemma see_state n b d t z :
  0<n -> legal (law n b) t -> matches_state n b d t z ->
  hd 0 (observation z) = bit (live t) /\
  recover n d (fst z) (scan d (observation z)) = phase_at n b d t.
Proof.
  intros Hn Ht [Em [E0 E1]]. split.
  - change (bit (available (AxiomRun.header (snd z 1))) = bit (live t)).
    rewrite E1;destruct (live t);reflexivity.
  - pose proof (stage_ok d Hn (shape Hn Ht)) as Hv.
    change (recover n d (fst z) (scan d (AxiomRun.observe (ps n d) (snd z))) = phase_at n b d t).
    rewrite (measure_main (snd z) n d (h:=head d (phase_at n b d t))),Em.
    + now apply recover_ok with b.
    + rewrite E0. exact (branch_head n b d (main t)).
    + exact (@valid_head n b d _ Hv).
Qed.
End IndexMachine.
