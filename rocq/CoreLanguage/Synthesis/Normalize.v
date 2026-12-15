From Stdlib Require Import List Bool PeanoNat Lia.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Timing.
Import ListNotations.
Set Implicit Arguments.

Module Normalize.
Import Semantic Timing Coloring.
(* 仅在允许等待时列出两种时机。每个位置的原值回复表复用同一次可达性计算。 *)
Fixpoint variants (ds : table) : list table :=
  match ds with
  | [] => [[]]
  | (o,d)::rest =>
    let ys := variants rest in
    map (cons (o,d)) ys ++
      match boundary d with
      | Await => map (cons (o,Desc (form d) Split)) ys
      | _ => []
      end
  end.
Definition alternatives A p := map (fun ds => Plan ds []) (variants (derive A p)).
Definition choose_wait (l : layout) o d :=
  match boundary d, boundary (types l o) with
  | Await, Await => d
  | Await, _ => Desc (form d) Split
  | _, _ => d
  end.
Definition adjusted l (ds : table) :=
  map (fun '(o,d) => (o,choose_wait l o d)) ds.
Definition normal A p l := Plan (adjusted l (derive A p)) [].
Definition normalize A p l := layout_of (ports l) (normal A p l).
Lemma variants_original ds : In ds (variants ds).
Proof.
  induction ds as [|[o d] ds IH]; [now left|].
  cbn [variants]. apply in_or_app; left. now apply in_map.
Qed.
Lemma original A p : In (direct A p) (alternatives A p).
Proof. apply in_map_iff. exists (derive A p). split; [reflexivity|apply variants_original]. Qed.
Lemma variants_adjusted l ds : In (adjusted l ds) (variants ds).
Proof.
  induction ds as [|[o d] ds IH]; [now left|].
  cbn [adjusted map variants]. apply in_or_app.
  destruct d as [f k]. unfold choose_wait at 1 3. cbn [boundary].
  destruct k, (boundary (types l o)); cbn [form].
  all: try (left; apply in_map_iff; exists (adjusted l ds); split; [reflexivity | exact IH]).
  all: right; apply in_map_iff; exists (adjusted l ds); split; [reflexivity | exact IH].
Qed.
Lemma normal_in A p l : In (normal A p l) (alternatives A p).
Proof.
  apply in_map_iff. exists (adjusted l (derive A p)).
  split; [reflexivity|apply variants_adjusted].
Qed.
Lemma adjusted_lookup l o ds : In o (map fst ds) ->
  lookup (adjusted l ds) o = choose_wait l o (lookup ds o).
Proof.
  induction ds as [|[x d] ds IH]; [contradiction|]. cbn [adjusted lookup map fst].
  destruct (slot_dec x o) as [->|H]; [reflexivity|].
  intros [E|Hin]; [congruence|auto].
Qed.
Lemma lookup_normal A p l o : In o (sites A) ->
  types (normalize A p l) o = choose_wait l o (canonical A p o).
Proof.
  intro Hin. change (lookup (adjusted l (derive A p)) o = choose_wait l o (canonical A p o)).
  rewrite adjusted_lookup.
  - apply nodup_In in Hin. fold (interface A p o). now rewrite (interface_exact A p o Hin).
  - unfold derive. rewrite map_map. cbn [fst]. now rewrite map_id.
Qed.
Definition conventional A l :=
  forall o, In o (sites A) -> boundary (types l o) = Await -> has_end A o = true.
Lemma issued_member A p t e : denotes A p (t ++ [e]) -> In (owner e) (sites A).
Proof.
  intro H; apply denotes_snoc in H as [_ [[Hin _] _]].
  apply nodup_In; now apply in_map.
Qed.
Lemma allowed_wait A p l o : delivers_all A p l -> conventional A l ->
  In o (sites A) -> boundary (types l o) = Await -> mode A p o = Await.
Proof.
  intros Hd Hconv Hin He. unfold mode. rewrite (Hconv _ Hin He).
  destruct (bypass _ _ _ _) eqn:Eb; [|reflexivity].
  apply bypass_exact in Eb as (t & e & Ht & Hover).
  exfalso; exact (wait_necessary Hd Ht Hover He).
Qed.
Lemma normalize_wait A p l : delivers_all A p l -> conventional A l ->
  same_wait A l (normalize A p l).
Proof.
  intros Hd Hconv o Hin. rewrite (lookup_normal _ _ _ _ Hin).
  unfold choose_wait,canonical. cbn [boundary]. split.
  - intro E; rewrite (allowed_wait o Hd Hconv Hin E),E. reflexivity.
  - destruct (mode A p o),(boundary (types l o)); discriminate || reflexivity.
Qed.
Lemma valid_normal A p l : delivers_all A p l -> conventional A l ->
  valid A p (types (normalize A p l)).
Proof.
  intros Hd Hconv. split.
  - intros o v Hv. assert (Ho : In o (sites A)).
    { destruct Hv as [t H]. exact (issued_member t (issue o v) H). }
    rewrite (lookup_normal _ _ _ _ Ho).
    assert (E : form (choose_wait l o (canonical A p o)) = choose (values A p o)).
    { unfold choose_wait,canonical; cbn [boundary]. now destruct (mode A p o), (boundary (types l o)). }
    rewrite E. apply choose_covers. now apply values_exact.
  - intros o t e Ht Hover E. assert (Hin : In o (sites A)).
    { apply nodup_In. apply denotes_snoc in Ht as [Ht _].
      eapply owner_in; [exact Ht|exact (proj1 (proj1 Hover))]. }
    apply (wait_necessary Hd Ht Hover). now apply (normalize_wait Hd Hconv o Hin).
Qed.
Lemma normal_delivery A p l : delivers_all A p l -> conventional A l ->
  delivers_all A p (normalize A p l).
Proof.
  intros Hd Hconv t Ht.
  pose proof (valid_normal Hd Hconv) as Hv.
  assert (Hall : exists fs, local (normalize A p l) p t = Some fs /\
                      synchronized p (types (normalize A p l)) t fs).
  { induction t using rev_ind; [eexists; split; [reflexivity|apply start_valid]|].
    pose proof Ht as Hu. apply denotes_snoc in Hu as [Hu _].
    destruct (IHt Hu) as (fs & E & Hs). destruct (commit_ok x Hv Hs Ht) as (gs & Eg & Hgs).
    exists gs. split; [|assumption]. rewrite local_snoc,E. cbn [advance].
    unfold send. replace (route (normalize A p l) x) with x by (destruct x as [a [] v]; reflexivity).
    assumption. }
  destruct Hall as [fs [Ef _]]. eauto.
Qed.
Lemma normal_cursor A p l : matches_control A p precise_cursor (as_plan (normalize A p l)).
Proof. exact (@direct_conforms A p precise_cursor). Qed.

(* 原控制器与初始记忆保持不变。归一化只替换各位置的回复格式与编码。 *)
Definition retarget A p g :=
  Artifact (events g) (normalize A p (config g)) (initial_state g) (decide g).
Theorem eliminate_routing A p g :
  contract A p precise_cursor g -> conventional A (config g) ->
  contract A p precise_cursor (retarget A p g) /\
  (forall t, denotes A p t -> recall (retarget A p g) p t = recall g p t) /\
  size A p (retarget A p g) = size A p g.
Proof.
  intros [[Ha Hpi] Hcursor] Hconv.
  destruct (@behavior_necessary A p g (fun t => Hpi _ script _ t)) as [Hi [Hd Hstep]].
  pose proof (normal_delivery Hd Hconv) as Htotal.
  pose proof (visible_exact (normalize_wait Hd Hconv) eq_refl Hd Htotal
            (proj1 (cursor_test precise_cursor g Hd) Hcursor) (@normal_cursor A p (config g))) as Hv.
  assert (Hsim : simulates A p (retarget A p g) (recall g p)).
  { split; [exact Hi|]. split; [exact Htotal|]. intros t Ht e. rewrite <- (Hstep _ Ht).
    specialize (Hv _ Ht). destruct (Hd _ Ht) as [fs E],(Htotal _ Ht) as [gs Eg].
    unfold visible in Hv. rewrite E,Eg in Hv. cbn [option_map] in Hv. injection Hv as Hv.
    unfold access,observe_step,key. cbn [retarget config decide].
    now rewrite E,Eg,Hv. }
  split.
  - split; [exact (@behavior_sufficient A p (retarget A p g) _ Ha Hsim)|].
    apply (proj2 (@cursor_test A p precise_cursor (retarget A p g) Htotal)). apply normal_cursor.
  - split; [exact (simulation_recall Hsim)|].
    unfold size,private_states. rewrite (map_ext_in (recall (retarget A p g) p) (recall g p)
                                            (domain A p)); [reflexivity|].
    intros t Ht. apply (simulation_recall Hsim). now apply domain_exact.
Qed.
Lemma variants_valid A p ds :
  In ds (variants (derive A p)) ->
  forall o, In o (sites A) -> boundary (lookup ds o) = Await -> has_end A o = true.
Proof.
  assert (H : forall xs ys, In ys (variants xs) -> forall o,
            boundary (lookup ys o) = Await -> boundary (lookup xs o) = Await).
  { intros xs. induction xs as [|[x d] xs IH]; intros ys H o; [destruct H as [<-|[]]; auto|].
    cbn [variants] in H. apply in_app_or in H as [H|H].
    - apply in_map_iff in H as [zs [<- Hz]]. cbn [lookup].
      destruct (slot_dec x o); [auto|apply IH; assumption].
    - destruct (boundary d); try contradiction. apply in_map_iff in H as [zs [<- Hz]].
      cbn [lookup]. destruct (slot_dec x o); [discriminate|apply IH; assumption]. }
  intros Hy o Hin Hw. specialize (H _ _ Hy o Hw). fold (interface A p o) in H.
  apply nodup_In in Hin. rewrite (interface_exact A p o Hin) in H.
  unfold canonical,mode in H. cbn [boundary] in H.
  destruct (has_end A o); [reflexivity|discriminate].
Qed.
Definition unrestricted A p ps g :=
  contract A p precise_cursor g /\ conventional A (config g) /\ incl (ports (config g)) ps.
Definition minimize A p ps := solve A p precise_cursor ps (alternatives A p).
Theorem state_optimal A p ps :
  exists k g, minimize A p ps = Some (k,g) /\
    unrestricted A p ps g /\ size A p g = k /\
    (forall h, unrestricted A p ps h -> k <= size A p h).
Proof.
  destruct (total _ _ precise_cursor ps _ (original A p)) as [k [g H]].
  exists k,g. split; [exact H|].
  destruct (solve_optimal _ _ _ _ _ H) as [[Hg [Hin Hp]] [Hk Hmin]].
  split.
  - split; [exact Hg|]. split; [|assumption].
    apply in_map_iff in Hin as [ds [E Hv]]. unfold as_plan in E. injection E as Ed _.
    intro o. unfold types. rewrite <- Ed. now apply (variants_valid A p ds).
  - split; [exact Hk|]. intros h [Hh [Hconv Hps]].
    destruct (eliminate_routing Hh Hconv) as [Hc [_ Es]]. rewrite <- Es.
    apply Hmin. split; [exact Hc|]. split; [|exact Hps].
    change (In (as_plan (normalize A p (config h))) (alternatives A p)).
    unfold normalize. rewrite as_layout. apply normal_in.
Qed.
(* 字母表含顺序和重复次数。保持该列表与合法前缀集合即可改写整套公理。 *)
Definition same_language A B p :=
  alphabet A = alphabet B /\ forall t, denotes A p t <-> denotes B p t.
Lemma ref_equal A B p X (pi : policy X) n s :
  same_language A B p -> reference A p pi n s [] = reference B p pi n s [].
Proof.
  intros [E H]. enough (Haux : forall s t, denotes A p t ->
          reference A p pi n s t = reference B p pi n s t).
  { apply Haux,denotes_nil. }
  clear s. induction n; intros s t Ht; [reflexivity|].
  assert (Hstep : forall e, admitted A p t e = admitted B p t e).
  { intro e. assert (He : admitted A p t e = true <-> admitted B p t e = true).
    { rewrite (admitted_exact e Ht),(admitted_exact e (proj1 (H t) Ht)). apply H. }
    destruct (admitted A p t e),(admitted B p t e); intuition discriminate. }
  assert (Hm : menu A p t = menu B p t) by (unfold menu; rewrite E; now apply filter_ext).
  cbn [reference]. rewrite Hm. destruct (pi s _); try reflexivity.
  rewrite <- Hstep. destruct (admitted A p t e) eqn:Ha; [|reflexivity].
  f_equal; apply IHn. now apply (admitted_exact _ Ht).
Qed.
Lemma language_transfer A B p ps g : same_language A B p ->
  unrestricted A p ps g -> unrestricted B p ps g /\ size A p g = size B p g.
Proof.
  intros H [[[Ha Hp] Hc] [Hconv Hps]]. destruct H as [E Hl].
  split.
  - split.
    + split.
      * split; [congruence|]. intros X pi n s. rewrite Hp. apply ref_equal; split; assumption.
      * intros t fs Ht Hfs j Hj. apply (Hc _ _ (proj2 (Hl _) Ht) Hfs).
        unfold lanes. now rewrite E.
    + split; [|exact Hps]. unfold conventional,sites,has_end in *. now rewrite <- E.
  - unfold size. apply Nat.le_antisymm; apply NoDup_incl_length; try apply NoDup_nodup.
    all: intros m Hm; apply private_states_spec in Hm as [t [Ht <-]];
      apply private_states_spec; exists t; split; [now apply Hl|reflexivity].
Qed.
Theorem language_invariant A B p ps k g j h :
  same_language A B p -> minimize A p ps = Some (k,g) -> minimize B p ps = Some (j,h) ->
  k = j.
Proof.
  intros H Ha Hb. destruct (state_optimal A p ps) as (ka & ga & Ea & Hga & Sa & Ma).
  destruct (state_optimal B p ps) as (kb & gb & Eb & Hgb & Sb & Mb).
  rewrite Ha in Ea. rewrite Hb in Eb. injection Ea as <- <-. injection Eb as <- <-.
  assert (H' : same_language B A p) by (destruct H as [E H]; split; [auto|intro; symmetry; apply H]).
  destruct (language_transfer H Hga) as [Hga' Es].
  destruct (language_transfer H' Hgb) as [Hgb' Es'].
  specialize (Ma _ Hgb'); specialize (Mb _ Hga'); lia.
Qed.
End Normalize.
