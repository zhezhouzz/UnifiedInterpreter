From Stdlib Require Import Extraction ExtrOcamlBasic ExtrOcamlNatInt.
From UnifiedInterpreter.CoreLanguage.Synthesis Require Import Examples CoreProjection Separation Normalize.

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
