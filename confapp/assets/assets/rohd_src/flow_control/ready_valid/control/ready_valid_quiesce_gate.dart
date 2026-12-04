// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_quiesce_gate.dart
// Admission quiescing and drain tracking for ready/valid traffic.
//
// 2026 August 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Stops ready/valid admissions and reports when accepted work has drained.
///
/// Accepted downstream transfers increment [inFlight]. `completionCount`
/// retires previously accepted work and may free capacity for one same-cycle
/// replacement admission. While `quiesce` is high, no new input is accepted;
/// completions continue to retire and [drained] asserts once none remain.
/// {@category Flow Control}
class ReadyValidQuiesceGate<LogicType extends Logic> extends Module {
  /// Maximum accepted work items that may remain incomplete.
  final int maximumInFlight;

  /// Input channel subject to admission control.
  late final ReadyValidInterface<LogicType> upstream;

  /// Admitted output channel.
  late final ReadyValidInterface<LogicType> downstream;

  /// Current number of accepted but incomplete work items.
  Logic get inFlight => output('inFlight');

  /// High when [inFlight] equals [maximumInFlight].
  Logic get full => output('full');

  /// High when quiescing is requested and no work remains in flight.
  Logic get drained => output('drained');

  /// High when completions exceed the current in-flight count.
  Logic get invalidCompletion => output('invalidCompletion');

  /// Creates a bounded quiesce and drain gate.
  ReadyValidQuiesceGate(
      {required Logic clk,
      required Logic reset,
      required Logic quiesce,
      required Logic completionCount,
      required ReadyValidInterface<LogicType> upstream,
      required ReadyValidInterface<LogicType> downstream,
      required this.maximumInFlight,
      super.name = 'ready_valid_quiesce_gate'})
      : super(
            definitionName: 'ReadyValidQuiesceGate_M$maximumInFlight'
                '_C${completionCount.width}_${upstream.data.name}') {
    if (maximumInFlight < 1) {
      throw ArgumentError.value(
          maximumInFlight, 'maximumInFlight', 'Must be positive.');
    }
    upstream.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    downstream.requireConsumerComposableWith(upstream.contract,
        providerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localQuiesce = addInput('quiesce', quiesce);
    final localCompletionCount = addInput('completionCount', completionCount,
        width: completionCount.width);
    this.upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    this.downstream = addPairInterface(downstream, PairRole.provider,
        uniquify: (original) => 'downstream_$original');
    final issue = Logic(name: '${name}_issue');
    final window = InFlightWindowCore(
      clk: localClk,
      reset: localReset,
      issue: issue,
      retireCount: localCompletionCount,
      maximumInFlight: maximumInFlight,
      name: '${name}_window',
    );
    addOutput('inFlight', width: window.occupancy.width) <= window.occupancy;
    addOutput('full') <= window.full;
    addOutput('drained') <= localQuiesce & window.quiescent;
    addOutput('invalidCompletion') <= window.invalidRetire;

    final admissionEnabled =
        (~localQuiesce & window.canAccept).named('${name}_admission_enabled');
    this.downstream.valid <= this.upstream.valid & admissionEnabled;
    this.downstream.data <= this.upstream.data;
    this.upstream.ready <= this.downstream.ready & admissionEnabled;
    issue <= this.downstream.accepted;
  }
}
