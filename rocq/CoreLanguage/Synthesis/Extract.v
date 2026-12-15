From Stdlib Require Import Extraction ExtrOcamlBasic ExtrOcamlNatInt.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Import Examples CoreProjection Separation Normalize.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Import ZeroGate ResourceSearch ReadAfter.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Import FoldFrontier.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Import TagGraph.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Import HeadGap.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Import RankedNetwork GuardedRead.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Import IndexWires Propose FoldCompression.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Import TableAxioms.

Extraction Language OCaml.
Set Extraction Output Directory "Extraction".
Extraction "axiom_handlers.ml"
  issue done phase matches meaning holds fields snapshot compile image
  admitted domain reachable menu early mode derive interface values
  execute replay first_enabled script reference run probe commit start
  basis static_api static_types specialize_circuit streaming
  opaque finished precise_cursor conforms optimal_for compile_for
  cheapest cardinal economical states private_range head_range
  private_states size recall Coloring.rows Constraints.extract_constraints
  ColorSearch.coloring Semantic.synthesize_at Semantic.solve Semantic.synthesize
  Normalize.minimize Normalize.alternatives Normalize.retarget
  ZeroGate.law ZeroGate.client ZeroGate.ports_for_client
  Raw.reference Raw.histories Raw.menu Raw.permit
  AxiomRun.launch AxiomRun.signature_of AxiomRun.install
  AxiomSynthesis.options AxiomSynthesis.witnesses AxiomSynthesis.synthesis
  Justification.view AxiomMemory.size AxiomMemory.memory AxiomColors.rows
  ResourceSearch.compile ResourceSearch.pool ResourceSearch.traffic ResourceSearch.footprint
  Joint.at_budget Joint.minimize Joint.attempt
  FoldLaw.law FoldLaw.back FoldLaw.exit FoldUpper.machine FoldUpper.need FoldCost.total
  FoldUpper.wires FoldUpper.color
  Messages.launch Messages.formats Messages.at_word Messages.packet
  MessageCheck.verify MessageCheck.private_check
  IndexLaw.law IndexLaw.exit IndexLaw.sent IndexLaw.ask IndexLaw.tick
  IndexLaw.mode IndexLaw.read IndexMachine.build IndexMachine.ps IndexData.width
  IndexLaw.coordinates IndexLaw.Table.law IndexLaw.Table.exit
  TableFactor.results TableBounds.tags TableBounds.code TableSearch.compile
  TableAxioms.recognize TableAxioms.compile
  LocalGraph.cost ReachableGraph.cost FoldCompression.machine
  Propose.fragment Propose.compile Propose.assemble Propose.within
  lanes sites
  SchedulerTags.synthesize SchedulerTags.attempt
  TagBoundary.capacity TagBoundary.record TagBoundary.policy_for TagBoundary.scripted TagBoundary.key
  TagGraph.law TagGraph.clique TagGraph.mark
  HeadGap.law HeadGap.machine Unrestricted.compile ExtraHeads.free_keys
  Guarded.compile GuardedRead.laws_read RankedNetwork.law
  ReadAfter.memory ReadAfter.before ReadAfter.between ReadAfter.after ReadAfter.incompatible
  ReadAfter.ask ReadAfter.complete ReadAfter.publish ReadAfter.r ReadAfter.use_value
  Echo.source Echo.root Echo.spec Echo.sent Tradeoff.design Tradeoff.solution
  initial_choice direct plans build cost weighted best generate launch
  diagnose assemble entry sample offer outcomes drive adapt recorded
  width fanout certificate instruction
  capacity barrier flag_rules fifo_rules match_value capture_at
  queue pair_program gated select_program echo state_price reply_price
  either_site choice_law notifier logging capacity_law capacity_program blind occupied
  snapshot_law snapshot_program crossing read_law reverse_results
  one_bit mailbox peers received queued swapped
  network protocol Projection.checked_graph Projection.check Projection.erase
  Projection.serialized_records Projection.overlapped_records.
