From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export TableCover.
Import ListNotations.
Set Implicit Arguments.

Module TableSearch.
Import IndexLaw IndexLaw.Table TableFactor TableBounds.

Definition vector n (f:nat->nat) := map f (seq 0 n).
Definition get (xs:bank) i := nth i xs 0.
Definition choices n k := IndexLower.tuples (seq 0 k) n.
Lemma at_index n f i : i<n -> get (vector n f) i=f i.
Proof.
  intro H;unfold get,vector. rewrite (nth_indep _ 0 (f 0)) by (rewrite length_map,length_seq;lia).
  rewrite map_nth,seq_nth by assumption. reflexivity.
Qed.
Lemma enumerate n k f : (forall i,i<n -> f i<k) -> In (vector n f) (choices n k).
Proof.
  intro H. unfold choices. replace n with (length (vector n f)) at 2
    by (unfold vector;now rewrite length_map,length_seq).
  apply IndexLower.tuples_cover. intros x J. apply in_map_iff in J as [i [<- I]].
  apply in_seq in I. apply in_seq. split;[lia|apply H;lia].
Qed.
Lemma range n k xs : In xs (choices n k) -> forall i,i<n -> get xs i<k.
Proof.
  unfold choices. induction n as [|n IH] in xs |- *;[lia|].
  intros U i I. cbn [IndexLower.tuples] in U.
  apply in_map_iff in U as [[a l] [<- H]]. apply in_prod_iff in H as [W H].
  destruct i;[apply in_seq in W;exact (proj2 W)|exact (IH l H i ltac:(lia))].
Qed.

(* 一种读取回复是一列解码值。它须同时满足使用同一个处理器状态的所有模式。 *)
Definition tasks f m := list_prod (seq 0 m) (seq 0 (cols f)).
Definition fits f (h a:nat->nat) (t:nat*nat) (ys:bank) :=
  forallb (fun i=>negb (h i =? fst t) || (get ys (a i) =? cell f i (snd t))) (seq 0 (rows f)).
Definition encode f h a ys q x := TableCover.symbol (fits f h a) (q,x) ys.
Definition decode (ys:list bank) i j := get (nth j ys []) i.
Lemma task f m q x : In (q,x) (tasks f m) <-> q<m /\ x<cols f.
Proof. unfold tasks;rewrite in_prod_iff,!in_seq;lia. Qed.
Lemma fit_spec f h a q x ys : fits f h a (q,x) ys=true <->
  forall i,i<rows f -> h i=q -> get ys (a i)=cell f i x.
Proof.
  unfold fits;rewrite forallb_forall;cbn [fst snd]. split;intros H i I.
  - specialize (H i ltac:(apply in_seq;lia)). rewrite orb_true_iff,negb_true_iff,
      Nat.eqb_neq,Nat.eqb_eq in H. tauto.
  - apply in_seq in I. rewrite orb_true_iff,negb_true_iff,Nat.eqb_neq,Nat.eqb_eq.
    destruct (Nat.eq_dec (h i) q);[right;apply H;auto;lia|auto].
Qed.
Definition cover f m u r h a :=
  let ys:=choices u (outputs f) in
  let xs:=tasks f m in
  if forallb (fun x=>existsb (fits f h a x) ys) xs then
    TableCover.solve (fits f h a) ys r xs
  else None.
Lemma cover_sound f m u r h a ys :
  (forall i,i<rows f -> h i<m /\ a i<u) -> cover f m u r h a=Some ys ->
  blocks f m u r h a (encode f h a ys) (decode ys).
Proof.
  intros H E. unfold cover in E. destruct (forallb _ _) eqn:G;[|discriminate].
  apply TableCover.sound in E as [L C]. split;[assumption|]. split.
  - intros q x Q X. destruct (@TableCover.symbol_spec _ _ _ _ _ (q,x) [] C
       ltac:(apply task;auto)) as [I _]. exact (Nat.lt_le_trans _ _ _ I L).
  - intros i x I X. destruct (H i I) as [Q U].
    destruct (@TableCover.symbol_spec _ _ _ _ _ (h i,x) [] C ltac:(apply task;auto)) as [_ F].
    exact (proj1 (fit_spec _ _ _ _ _ _) F i I eq_refl).
Qed.
Lemma cover_complete f m u r h a z d : proper f -> blocks f m u r h a z d ->
  exists ys,cover f m u r h a=Some ys.
Proof.
  intros [B [I0 X0]] [R [Z D]].
  set (column:=fun j=>vector u (fun i=>if d i j <? outputs f then d i j else 0)).
  set (ys:=map column (seq 0 r)).
  assert (J:incl ys (choices u (outputs f))).
  { intros y Y. apply in_map_iff in Y as [j [<- _]]. apply enumerate. intros i I.
    destruct (Nat.ltb_spec (d i j) (outputs f));[assumption|].
    pose proof (B 0 0 I0 X0);lia. }
  assert (C:TableCover.covers (fits f h a) (tasks f m) ys).
  { intros [q x] T. apply task in T as [Q X]. exists (column (z q x)). split.
    - apply in_map,in_seq;split;[lia|now apply Z].
    - apply fit_spec. intros i I <-. unfold column. rewrite at_index by exact (proj2 (R i I)).
      rewrite D by assumption. rewrite (proj2 (Nat.ltb_lt _ _) (B i x I X));reflexivity. }
  assert (P:forallb (fun x=>existsb (fits f h a x) (choices u (outputs f))) (tasks f m)=true).
  { apply forallb_forall. intros t T. destruct (C t T) as [y [W E]].
    apply existsb_exists;exists y;auto. }
  unfold cover. rewrite P. apply (@TableCover.complete _ _ _ _ _ _ ys);[|exact J|exact C].
  unfold ys;rewrite length_map,length_seq;lia.
Qed.
(* 运行时回复表只按状态编号和读取列号查询。 *)
Definition cache f m h a ys :=
  map (fun q=>vector (cols f) (encode f h a ys q)) (seq 0 m).
Definition lookup (t:list bank) q x := get (nth q t []) x.
Lemma cached f m h a ys q x : q<m -> x<cols f ->
  lookup (cache f m h a ys) q x=encode f h a ys q x.
Proof.
  intros Q W. unfold lookup,cache. rewrite (nth_indep _ [] (vector (cols f) (encode f h a ys 0)))
    by (rewrite length_map,length_seq;assumption).
  rewrite (map_nth (fun j=>vector (cols f) (encode f h a ys j)) (seq 0 m) 0 q),seq_nth by assumption.
  now apply at_index.
Qed.
Definition compile_rows f m u r qs as0 :=
  let h:=get qs in let a:=get as0 in
  match cover f m u r h a with
  | Some ys=>Some (TableMachine.build f u r h a (lookup (cache f m h a ys)) (decode ys))
  | None=>None
  end.
Definition valid_table f :=
  (0<?rows f) && (0<?cols f) &&
  forallb (fun t=>cell f (fst t) (snd t) <? outputs f) (domain f).
Lemma valid_exact f : valid_table f=true <-> proper f.
Proof.
  unfold valid_table,proper;rewrite !andb_true_iff,!Nat.ltb_lt,forallb_forall.
  split.
  - intros [[I X] F]. split;[|tauto]. intros i x Hi Hx.
    apply Nat.ltb_lt;exact (F (i,x) ltac:(apply in_domain;auto)).
  - intros [B [I X]]. split;[tauto|]. intros [i x] H. apply in_domain in H.
    apply Nat.ltb_lt,B;tauto.
Qed.
Definition compile f m u r l p k :=
  if valid_table f && (2<=?m) && (2<=?p) && (tags f<=?k) then
    let c:=capacity f u l in
    first_some (fun qs=>first_some (compile_rows f m c r qs)
      (choices (rows f) c)) (choices (rows f) m)
  else None.
Theorem sound f m u r l p k g : compile f m u r l p k=Some g ->
  proper f /\ realizes f m u r l p k g /\ length (Messages.wires g)=results f+2.
Proof.
  unfold compile. destruct (_ && _) eqn:G;[|discriminate]. cbv zeta.
  rewrite !andb_true_iff,valid_exact,!Nat.leb_le in G. destruct G as [[[B M] P] K].
  intro E. apply first_some_yes in E as [qs [Q E]]. apply first_some_yes in E as [as0 [A E]].
  unfold compile_rows in E. destruct (cover _ _ _ _ _ _) as [ys|] eqn:Y;[|discriminate].
  injection E as <-. split;[assumption|].
  assert (R:forall i,i<rows f -> get qs i<m /\ get as0 i<capacity f u l).
  { intros i Hi. split;[exact (@range _ _ _ Q i Hi)|exact (@range _ _ _ A i Hi)]. }
  destruct (@cover_sound _ _ _ _ _ _ _ R Y) as [_ [Z D]].
  apply (@upper f m u r l p k _ _ _ _ B M P K). split;[assumption|]. split.
  - intros q x H X. rewrite cached by assumption. now apply Z.
  - intros i x I X. rewrite cached by (try assumption;exact (proj1 (R i I))). now apply D.
Qed.
Theorem complete f m u r l p k : proper f -> feasible f m u r l p k ->
  exists g,compile f m u r l p k=Some g.
Proof.
  intros B [M [P [K [h [a [z [d [H [Z D]]]]]]]]]. unfold compile.
  rewrite (proj2 (valid_exact _) B),(proj2 (Nat.leb_le _ _) M),
    (proj2 (Nat.leb_le _ _) P),(proj2 (Nat.leb_le _ _) K).
  cbn [andb]. set (qs:=vector (rows f) h). set (as0:=vector (rows f) a).
  assert (Q:In qs (choices (rows f) m)) by (apply enumerate;intros i I;exact (proj1 (H i I))).
  assert (A:In as0 (choices (rows f) (capacity f u l)))
    by (apply enumerate;intros i I;exact (proj2 (H i I))).
  assert (W:blocks f m (capacity f u l) r (get qs) (get as0) z d).
  { unfold qs,as0. split;[intros i I;rewrite !at_index by assumption;now apply H|].
    split;[auto|]. intros i x I X;rewrite !at_index by assumption;now apply D. }
  destruct (cover_complete B W) as [ys Y]. cbv zeta.
  destruct (first_some _ _) eqn:E;[eauto|].
  pose proof (first_some_no _ _ E qs Q) as U.
  pose proof (first_some_no _ _ U as0 A) as V. unfold compile_rows in V. rewrite Y in V;discriminate.
Qed.
Theorem exact f m u r l p k :
  (exists g,compile f m u r l p k=Some g) <->
  proper f /\ exists g,realizes f m u r l p k g.
Proof.
  split.
  - intros [g E]. destruct (sound _ _ _ _ _ _ _ E) as [B [T _]]. split;[assumption|eauto].
  - intros [B G]. apply complete;[assumption|]. now apply (frontier m u r l p k B).
Qed.
End TableSearch.
