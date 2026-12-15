From Stdlib Require Import List Bool PeanoNat.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Export Guarded ReadAfter.
Import ListNotations.
Set Implicit Arguments.

Module GuardedRead.
Import Feedback ReadAfter.
Definition step o n : rule :=
  (phase o false,Eq (count_of (opened (Lane (lane o)))) (Lit n)).
Definition recent v : rule :=
  (Is (out v), Eq (Get (Latest (Either (phase r true) (Both (Lane 0) (Except (Is r)))) 0)) (Lit v)).
Definition laws_read := Theory (alphabet memory)
  [read_law 0; read_law 1; barrier r (opened (Lane 0));step r 0;step (out 0) 1;
   step (out 1) 1;recent 0;recent 1].
Definition machine := Guarded.generate laws_read (StaticFeedback.choice laws_read).
Example success : Guarded.compile laws_read = Some machine.
Proof. vm_compute. reflexivity. Qed.
Example limitation : Guarded.compile memory = None.
Proof. vm_compute. reflexivity. Qed.
Lemma same_prefixes : Raw.histories laws_read = Raw.histories memory.
Proof. vm_compute. reflexivity. Qed.
Theorem equivalent t : legal laws_read t <-> legal memory t.
Proof. now rewrite <- !Raw.histories_exact,same_prefixes. Qed.
Theorem behavior t :
  AxiomRun.launch machine script (S (length t)) t = (Stopped,t) <-> legal memory t.
Proof. now rewrite (proj2 (Guarded.exact _ success)),equivalent. Qed.
Example choices :
  boundary (AxiomRun.signature_of machine r) = Await /\
  tokens (form (AxiomRun.signature_of machine r)) = [0;1] /\
  position (body (AxiomRun.branches machine) waits [ask;complete 0] 0) = Some 1 /\
  position (body (AxiomRun.branches machine) waits [ask;publish;complete 1] 0) = Some 2.
Proof. vm_compute; repeat split. Qed.
End GuardedRead.
