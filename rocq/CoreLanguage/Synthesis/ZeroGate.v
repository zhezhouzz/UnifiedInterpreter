From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Normalize Echo.
Import ListNotations.
Set Implicit Arguments.

Module ZeroGate.
Import Echo Coloring.
Definition client := branches [Invoke 0 (fun _ => Halt)].
Definition mark v := if Nat.eqb v 0 then 0 else 1.
Definition reading := Latest (phase root false) 0.
Definition starts := Count (phase root false).
Definition ends := Count (phase root true).
Definition zero := Eq (Get reading) (Lit 0).
Definition law n := Theory (map call (seq 0 n) ++ [finish_call 0;finish_call 1])
   [(Both Closing (Carries 0),zero); (Both Closing (Carries 1),Neg zero)].
Definition complete v := [call v;finish_call (mark v)].
Inductive shape n : word -> Prop :=
| Begin : shape n []
| Open v : v<n -> shape n (sent v)
| Ended v : v<n -> shape n (complete v).
Lemma letters n e : In e (alphabet (law n)) <->
  (exists v, v<n /\ e=call v) \/ e=finish_call 0 \/ e=finish_call 1.
Proof.
  unfold law; cbn [alphabet]. rewrite in_app_iff,in_map_iff. setoid_rewrite in_seq.
  cbn [In]. split.
  - intros [(v & <- & _ & H)|[<-|[<-|[]]]]; auto; left; exists v; auto.
  - intros [(v & H & ->)|[-> | ->]]; auto. left. exists v; split; [reflexivity|lia].
Qed.
Lemma sent_ok n v : v<n -> denotes (law n) client (sent v).
Proof.
  intro H. change (denotes (law n) client ([] ++ [call v])).
  apply denotes_snoc. split; [apply denotes_nil|]. split; [|reflexivity].
  split; [apply letters; left; eauto|]. split; [auto|]. split; [discriminate|].
  intros r [<-|[<-|[]]]; intro; discriminate.
Qed.
Lemma complete_ok n v : v<n -> denotes (law n) client (complete v).
Proof.
  intro H. change (denotes (law n) client (sent v ++ [finish_call (mark v)])).
  apply denotes_snoc. split; [now apply sent_ok|]. split; [|reflexivity].
  split; [apply letters; unfold mark; destruct (v =? 0); auto|].
  split; [intros [E|[]]; discriminate|]. split; [intros; now left|].
  intros r [<-|[<-|[]]]; destruct v; intro; reflexivity || discriminate.
Qed.
Lemma zero_only n v : allowed (law n) (sent v) (finish_call 0) -> mark v = 0.
Proof.
  intros [_ [_ [_ H]]]. specialize (H _ (or_introl eq_refl) eq_refl).
  change (Nat.eqb v 0 = true) in H. unfold mark; now rewrite H.
Qed.
Lemma one_only n v : allowed (law n) (sent v) (finish_call 1) -> mark v = 1.
Proof.
  intros [_ [_ [_ H]]]. specialize (H _ (or_intror (or_introl eq_refl)) eq_refl).
  change (negb (Nat.eqb v 0) = true) in H. apply negb_true_iff in H. unfold mark; now rewrite H.
Qed.
Lemma shape_step n t e : shape n t -> allowed (law n) t e ->
  shape n (t ++ [e]).
Proof.
  intros H Ha. destruct (proj1 (letters n _) (proj1 Ha)) as [(v & Hv & ->)|[-> | ->]].
  - destruct H; [now apply Open| |]; exfalso; apply (proj1 (proj2 Ha)); now left.
  - destruct H.
    + destruct (proj1 (proj2 (proj2 Ha)) eq_refl).
    + rewrite <- (zero_only Ha); now apply Ended.
    + exfalso; apply (proj1 (proj2 Ha)); right; now left.
  - destruct H.
    + destruct (proj1 (proj2 (proj2 Ha)) eq_refl).
    + rewrite <- (one_only Ha); now apply Ended.
    + exfalso; apply (proj1 (proj2 Ha)); right; now left.
Qed.
Theorem language n t : denotes (law n) client t <-> shape n t.
Proof.
  split.
  - induction t using rev_ind; [intros; constructor|].
    rewrite denotes_snoc; intros [Ht [He _]]. apply shape_step; auto.
  - intro H; destruct H; auto using denotes_nil,sent_ok,complete_ok.
Qed.
Lemma after_sent n v e : v<n ->
  (admitted (law n) client (sent v) e = true <-> e = finish_call (mark v)).
Proof.
  intro H. rewrite (admitted_exact e (sent_ok H)). split.
  - intro He. apply language in He.
    change (shape n [call v;e]) in He. inversion He. subst. reflexivity.
  - intros ->. now apply complete_ok.
Qed.
Lemma after_done n v e : v<n -> admitted (law n) client (complete v) e = false.
Proof.
  intro H. apply not_true_iff_false. rewrite (admitted_exact e (complete_ok H)),language.
  intro He. change (shape n [call v;finish_call (mark v);e]) in He. inversion He.
Qed.
Definition ports_for_client := [At root].
Definition controller_layout n := Semantic.layout_of ports_for_client (direct (law n) client).
Lemma start_visible n : visible (controller_layout n) client [] = Some [1].
Proof. reflexivity. Qed.
Lemma no_heads l t fs : local l client t = Some fs ->
  (exists v xs, t=call v::xs) -> forall j, head_of (fs j) = None.
Proof.
  intros Ef (v & xs & ->) j.
  assert (H : cursor (fs j) = None).
  { unfold cursor. rewrite (local_cursor _ _ _ Ef),translate_head.
    assert (Hhalt : forall t, fold_left (fun c e => resume c (payload e)) t Halt = Halt).
    { intro t. induction t; [reflexivity|apply IHt]. }
    destruct j as [|j]; unfold after,client,branches.
    - change (position (fold_left (fun c e => resume c (payload e))
         (local_events 0 (map (route l) xs)) Halt) = None). now rewrite Hhalt.
    - assert (En : nth (S j) [Invoke 0 (fun _ => Halt)] Halt = Halt) by (now destruct j).
      now rewrite En,Hhalt. }
  destruct (fs j); [exact H|reflexivity].
Qed.
Lemma no_visible n l : delivers_all (law n) client l ->
  forall t, denotes (law n) client t -> t<>[] ->
    visible l client t = Some (map (fun _ => 0) (ports l)).
Proof.
  intros Hd t Ht Hne. destruct (Hd _ Ht) as [fs Hf].
  assert (H : exists v xs, t=call v::xs).
  { apply language in Ht. destruct Ht; [contradiction|exists v,[]|exists v,[finish_call (mark v)]];
    reflexivity. }
  unfold visible; rewrite Hf. cbn [option_map]. f_equal.
  apply map_ext; intros [j|o]; cbn [inspect]; now rewrite (@no_heads l t fs Hf H).
Qed.
Definition three (t : word) :=
  match t with [e] => S (mark (payload e)) | _ => 0 end.
Lemma cap n : bounded (law n) client 3 three.
Proof.
  intros t H. unfold three,mark. destruct t as [|e [|a t]]; [lia|destruct (payload e =? 0); lia|lia].
Qed.
Lemma close_three n : Coloring.closed (law n) client (controller_layout n) three.
Proof.
  pose proof (proj1 (full_feasible (law n) client)) as Hd.
  change (delivers_all (law n) client (controller_layout n)) in Hd.
  intros t u Ht Hu E V e.
  assert (Ev : forall t, denotes (law n) client t -> t<>[] ->
    visible (controller_layout n) client t = Some [0]).
  { intros v Hv Hne; exact (no_visible Hd Hv Hne). }
  destruct t as [|x t],u as [|y u]; [reflexivity| | |].
  - rewrite start_visible,(Ev _ Hu ltac:(discriminate)) in V. discriminate.
  - rewrite start_visible,(Ev _ Ht ltac:(discriminate)) in V. discriminate.
  - apply language in Ht,Hu. inversion Ht; inversion Hu; subst;
      cbn [three sent after_call complete call issue payload] in E; try discriminate.
    + injection E as E. unfold response.
      assert (He : admitted (law n) client (sent v) e = admitted (law n) client (sent v0) e).
      { assert (Hiff : admitted (law n) client (sent v) e = true <->
                        admitted (law n) client (sent v0) e = true).
        { rewrite !after_sent by assumption. now rewrite E. }
        destruct (admitted _ _ (sent v) e), (admitted _ _ (sent v0) e); intuition discriminate. }
      unfold sent,after_call,call in He. rewrite He. reflexivity.
    + change (response (law n) client (encode_state three) (complete v) e =
              response (law n) client (encode_state three) (complete v0) e).
      unfold response. now rewrite !after_done by assumption.
Qed.
Definition instance n := Coloring.machine (law n) client (controller_layout n) three.
Lemma upper n : Normalize.unrestricted (law n) client ports_for_client (instance n) /\
  size (law n) client (instance n) <= 3.
Proof.
  pose proof (proj1 (full_feasible (law n) client)) as Hd.
  change (delivers_all (law n) client (controller_layout n)) in Hd.
  pose proof (partition_sufficient Hd (@close_three n)) as H.
  split; [|eapply size_bound; [exact H|apply cap]].
  split.
  - split; [eapply behavior_sufficient; [reflexivity|exact H]|].
    apply (proj2 (@cursor_test _ _ _ (instance n) Hd)).
    exact (@direct_conforms (law n) client precise_cursor).
  - split; [|apply incl_refl]. intro o.
    exact (Normalize.variants_valid (law n) client _ (Normalize.variants_original _) o).
Qed.
Definition trials (i : nat) := match i with 0 => sent 0 | 1 => sent 1 | _ => complete 0 end.
Lemma separate_three n : 1<n -> separated (law n) client trials [0;1;2].
Proof.
  intro H. split.
  - intros x [<-|[<-|[<-|[]]]]; cbn [trials]; apply sent_ok || apply complete_ok; lia.
  - intros x y [<-|[<-|[<-|[]]]] [<-|[<-|[<-|[]]]] Hne; try contradiction.
    all: cbn [trials].
    all: first [exists (finish_call 0); intro E;
         assert (Hb : admitted (law n) client (sent 0) (finish_call 0) = true)
           by (apply after_sent; [lia|reflexivity]);
         try rewrite (after_done (n:=n) (v:=0) _ ltac:(lia)) in E;
         try (assert (Hc : admitted (law n) client (sent 1) (finish_call 0) = false)
            by (apply not_true_iff_false; rewrite after_sent by lia; discriminate)); congruence
       |exists (finish_call 1); intro E; rewrite after_done in E by lia;
         assert (Hb : admitted (law n) client (sent 1) (finish_call 1) = true)
           by (apply after_sent; [lia|reflexivity]); congruence].
Qed.
Theorem necessary_three n g : 1<n -> correct (law n) client g -> 3 <= size (law n) client g.
Proof.
  intros Hn Hg. destruct (partition_necessary Hg) as [Hd _].
  destruct (separate_three Hn) as [Ht Hsep].
  change (length [0;1;2] <= length (private_states (law n) client g)).
  eapply distinguish_length with (f:=fun i => recall g client (trials i)).
  - repeat constructor; cbn; intuition congruence.
  - intros x y Hx Hy E. destruct (Nat.eq_dec x y) as [He|Hne]; [assumption|].
    exfalso; destruct (Hsep _ _ Hx Hy Hne) as [e He]. apply He.
    assert (Hvisible : visible (config g) client (trials x) = visible (config g) client (trials y)).
    { rewrite (no_visible Hd (Ht _ Hx)), (no_visible Hd (Ht _ Hy)); try reflexivity;
      destruct x as [|[|x]],y as [|[|y]]; discriminate. }
    pose proof (same_input Hg (Ht _ Hx) (Ht _ Hy) E Hvisible e) as H.
    unfold response in H. destruct (admitted _ _ (trials x) e),(admitted _ _ (trials y) e);
      congruence.
  - intros x Hx; apply private_states_spec. exists (trials x); auto.
Qed.
Theorem minimum_three n : 1<n ->
  exists g, Normalize.minimize (law n) client ports_for_client = Some (3,g) /\
    contract (law n) client precise_cursor g /\ size (law n) client g = 3.
Proof.
  intro Hn.
  destruct (Normalize.state_optimal (law n) client ports_for_client)
    as (k & g & H & [Hc _] & Hsize & Hmin).
  destruct (upper n) as [Hu Hle]. specialize (Hmin _ Hu).
  pose proof (necessary_three Hn (proj1 Hc)).
  assert (E : k=3) by lia. rewrite E in H,Hsize. exists g; auto.
Qed.

(* 按公理语法选取查询时，最近载荷和完成计数都不可删除。 *)
Lemma only_fields n q : In q (fields (law n)) -> q=starts \/ q=ends \/ q=reading.
Proof.
  unfold fields. rewrite nodup_In,in_flat_map. intros [e [He Hin]].
  apply letters in He as [(v & H & ->)|[-> | ->]].
  all: cbn [requirements fresh paired law laws filter inputs reads deps fst snd matches zero
         finish finish_call done call issue owner payload andb Nat.eqb flat_map map app In] in Hin;
      unfold starts,ends,reading in *; cbn [deps app In] in Hin; intuition congruence.
Qed.
Lemma required n l f : 1<n -> realizes (law n) client l f -> incl (cells l) (fields (law n)) ->
  In reading (cells l) /\ In ends (cells l).
Proof.
  intros Hn Hr Hfields. destruct (realizes_feasible Hr) as [Hd Hc].
  assert (Hneq : forall x y, In x [0;1;2] -> In y [0;1;2] -> x<>y ->
                    storage l (trials x) <> storage l (trials y)).
  { destruct (separate_three Hn) as [Ht Hsep]. intros x y Hx Hy Hne E.
    destruct (Hsep _ _ Hx Hy Hne) as [e He]. apply He.
    assert (V : visible l client (trials x) = visible l client (trials y)).
    { rewrite (no_visible Hd (Ht _ Hx)), (no_visible Hd (Ht _ Hy)); try reflexivity;
      destruct x as [|[|x]],y as [|[|y]]; discriminate. }
    assert (Ho : observation l client (trials x) = observation l client (trials y)).
    { unfold observation,key. unfold visible in V. rewrite E.
      destruct (local _ _ (trials x)),(local _ _ (trials y)); cbn [option_map] in *; congruence. }
    specialize (Hc _ _ (Ht _ Hx) (Ht _ Hy) Ho e). unfold answer in Hc.
    destruct (admitted _ _ (trials x) e), (admitted _ _ (trials y) e); congruence. }
  split.
  - destruct (in_dec query_dec reading (cells l)) as [|H]; [assumption|].
    exfalso. apply (Hneq 0 1 ltac:(now left) ltac:(right; now left) ltac:(discriminate)).
    apply map_ext_in. intros q Hq. destruct (only_fields _ _ (Hfields _ Hq)) as [-> | [-> | ->]];
      reflexivity || congruence.
  - destruct (in_dec query_dec ends (cells l)) as [|H]; [assumption|].
    exfalso. apply (Hneq 0 2 ltac:(now left) ltac:(right; right; now left) ltac:(discriminate)).
    apply map_ext_in. intros q Hq. destruct (only_fields _ _ (Hfields _ Hq)) as [-> | [-> | ->]];
      reflexivity || congruence.
Qed.
Definition phase_word (x : nat * bool) := if snd x then complete (fst x) else sent (fst x).
Lemma distinct_pair l :
  In reading (cells l) -> In ends (cells l) ->
  forall x y, storage l (phase_word x) = storage l (phase_word y) -> x=y.
Proof.
  intros Hq He [x [|]] [y [|]] H.
  all: pose proof (ext_in_map H reading Hq) as Er; pose proof (ext_in_map H ends He) as Ec.
  all: change (x = y) in Er; subst y; reflexivity || discriminate Ec.
Qed.
Lemma distinct_stages (xs : list nat) : NoDup xs -> NoDup (list_prod xs [true;false]).
Proof.
  intro H. induction H as [|x xs Hnot Hnd IH]; [constructor|].
  cbn [list_prod map app]. constructor.
  - intros [E|Hin]; [discriminate|]. apply in_prod_iff in Hin; tauto.
  - constructor; [|assumption]. intro Hin; apply in_prod_iff in Hin; tauto.
Qed.
Theorem basis_bound n a xs f :
  1<n -> candidate (law n) client (a,xs) -> realizes (law n) client (assemble a xs) f ->
  2*n <= cardinal (law n) client (a,xs).
Proof.
  intros Hn [_ [_ Hsub]] Hr. set (l := assemble a xs).
  assert (Hfields : incl (cells l) (fields (law n))).
  { intros q Hq. unfold l in Hq. apply in_cells in Hq. specialize (Hsub _ Hq).
    cbn [snd] in Hsub. unfold basis in Hsub. rewrite !in_app_iff,!in_map_iff in Hsub.
    destruct Hsub as [[r [E H]] | [[o [E H]]|[j [E H]]]]; congruence. }
  destruct (required Hn Hr Hfields) as [Hq He].
  replace (2*n) with (length (list_prod (seq 0 n) [true;false]))
    by (rewrite length_prod,length_seq; cbn; lia).
  eapply distinguish_length with (f:=fun x => storage l (phase_word x)).
  - apply distinct_stages,seq_NoDup.
  - intros x y _ _. apply (distinct_pair l Hq He).
  - intros [v b] Hx. apply in_prod_iff in Hx as [Hv _]. apply in_seq in Hv.
    apply states_exact. exists (phase_word (v,b)); split; [|reflexivity].
    destruct b; [exact (@complete_ok n v ltac:(lia))|exact (@sent_ok n v ltac:(lia))].
Qed.
Theorem unbounded_gap n : 1<n ->
  (exists g, Normalize.minimize (law n) client ports_for_client = Some (3,g) /\
      contract (law n) client precise_cursor g /\ size (law n) client g = 3) /\
  2*n <= cardinal (law n) client (cheapest (law n) client precise_cursor).
Proof.
  intro Hn. split; [now apply minimum_three|].
  destruct (cheapest_valid (law n) client precise_cursor) as [Hc [Hf _]].
  destruct (cheapest _ _ _) as [a xs]. apply controller_exact in Hf as [f H].
  eapply basis_bound; eassumption.
Qed.
End ZeroGate.
