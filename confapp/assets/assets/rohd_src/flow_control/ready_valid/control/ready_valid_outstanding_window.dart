// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_outstanding_window.dart
// Bounded outstanding-request admission for ready/valid traffic.
//
// 2026 August 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Limits a ready/valid stream to a bounded number of incomplete requests.
///
/// An accepted downstream request increments [outstanding]. `completionCount`
/// retires previously accepted requests. Completions may free space for a
/// same-cycle replacement request. This is an outstanding-transaction window,
/// not returned receiver-storage credit accounting.
/// {@category Flow Control}
class ReadyValidOutstandingWindow<LogicType extends Logic> extends Module {
  /// Maximum accepted requests awaiting completion.
  final int maximumOutstanding;

  /// Request stream subject to the outstanding-window limit.
  late final ReadyValidInterface<LogicType> upstream;

  /// Admitted request stream.
  late final ReadyValidInterface<LogicType> downstream;

  /// Current number of accepted but incomplete requests.
  Logic get outstanding => output('outstanding');

  /// High when the window has no capacity without a completion.
  Logic get full => output('full');

  /// High when requested completions exceed current outstanding requests.
  Logic get invalidCompletion => output('invalidCompletion');

  /// Creates an outstanding-request window.
  ReadyValidOutstandingWindow(
      {required Logic clk,
      required Logic reset,
      required Logic completionCount,
      required ReadyValidInterface<LogicType> upstream,
      required ReadyValidInterface<LogicType> downstream,
      required this.maximumOutstanding,
      super.name = 'ready_valid_outstanding_window'})
      : super(
            definitionName: 'ReadyValidOutstandingWindow_M$maximumOutstanding'
                '_C${completionCount.width}_${upstream.data.name}') {
    if (maximumOutstanding < 1) {
      throw ArgumentError.value(
          maximumOutstanding, 'maximumOutstanding', 'Must be positive.');
    }
    upstream.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    downstream.requireConsumerComposableWith(upstream.contract,
        providerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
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
      maximumInFlight: maximumOutstanding,
      name: '${name}_window',
    );
    addOutput('outstanding', width: window.occupancy.width) <= window.occupancy;
    addOutput('full') <= window.full;
    addOutput('invalidCompletion') <= window.invalidRetire;
    this.downstream.valid <= this.upstream.valid & window.canAccept;
    this.downstream.data <= this.upstream.data;
    this.upstream.ready <= this.downstream.ready & window.canAccept;
    issue <= this.downstream.accepted;
  }
}
