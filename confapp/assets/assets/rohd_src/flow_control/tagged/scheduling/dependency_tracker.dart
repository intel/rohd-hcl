// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// dependency_tracker.dart
// Dependency operand capture, wakeup, and speculative invalidation.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Tracks one dependency operand through wakeup and invalidation.
///
/// An accepted [load] replaces the tracked operand. Accepted wakeups matching
/// its producer tag capture a value, including when the dependency is loaded in
/// the same cycle. A non-speculative wakeup takes priority over speculative
/// wakeups, then the lowest-index matching lane wins. An accepted
/// [invalidation] makes a matching speculative operand busy again, but cannot
/// revoke confirmed readiness.
///
/// Instantiate one tracker per operand in a reservation or issue entry.
/// Broadcast wakeups to trackers with [ReadyValidBroadcastFork], and use
/// [ReadyValidElasticPipeline] when a wakeup path needs an elastic delay.
/// {@category Flow Control}
class DependencyTracker<LogicType extends Logic> extends Module {
  /// Number of independent wakeup lanes.
  final int wakeupLaneCount;

  /// Stream replacing the tracked operand.
  late final ReadyValidInterface<DependencyOperand<LogicType>> load;

  /// Independent producer-wakeup streams.
  late final List<ReadyValidInterface<WakeupEvent<LogicType>>> wakeups;

  /// Stream revoking speculative producer readiness.
  late final ReadyValidInterface<WakeupInvalidation> invalidation;

  /// Current dependency state.
  late final DependencyOperand<LogicType> operand;

  /// High when two or more accepted wakeup lanes match the active producer.
  Logic get multipleMatchingWakeups => output('multipleMatchingWakeups');

  /// High when an accepted invalidation rebusies the operand.
  Logic get rebusied => output('rebusied');

  /// Creates a dependency tracker.
  DependencyTracker({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<DependencyOperand<LogicType>> load,
    required List<ReadyValidInterface<WakeupEvent<LogicType>>> wakeups,
    required ReadyValidInterface<WakeupInvalidation> invalidation,
    super.name = 'dependency_tracker',
  })  : wakeupLaneCount = wakeups.length,
        super(
          definitionName: 'DependencyTracker_'
              'N${wakeups.length}_W${load.data.data.width}_'
              'T${load.data.tagWidth}_'
              '${payloadShapesIdentity([
                load.data.data,
                ...wakeups.map((port) => port.data.data)
              ])}',
        ) {
    if (wakeups.isEmpty) {
      throw ArgumentError.value(
          wakeups, 'wakeups', 'Must contain at least one wakeup lane.');
    }
    for (final wakeup in wakeups) {
      if (wakeup.data.tagWidth != load.data.tagWidth) {
        throw ArgumentError(
            'Wakeup tag and data widths must match the loaded operand.');
      }
      if (!rohdPayloadsCompatible([
        load.data.data,
        ...wakeups.map((port) => port.data.data),
      ], ignoreConstantNames: true)) {
        throw ArgumentError(
            'Wakeup and dependency payloads must be compatible.');
      }
      wakeup.requireProviderComposableWith(ReadyValidContract.readyAndValid,
          consumerName: name);
    }
    if (invalidation.data.tagWidth != load.data.tagWidth) {
      throw ArgumentError('Invalidation and dependency tag widths must match.');
    }
    load.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    invalidation.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.load = addPairInterface(load, PairRole.consumer,
        uniquify: (original) => 'load_$original');
    this.wakeups = [
      for (var index = 0; index < wakeups.length; index++)
        addPairInterface(wakeups[index], PairRole.consumer,
            uniquify: (original) => 'wakeup_${index}_$original')
    ];
    this.invalidation = addPairInterface(invalidation, PairRole.consumer,
        uniquify: (original) => 'invalidation_$original');
    operand = addTypedPayloadOutput(this, 'operand', this.load.data);
    addOutput('multipleMatchingWakeups');
    addOutput('rebusied');

    this.load.ready <= Const(1);
    this.invalidation.ready <= Const(1);
    for (final wakeup in this.wakeups) {
      wakeup.ready <= Const(1);
    }

    final transition = dependencyTransition(
        stored: operand,
        incoming: this.load.data,
        loadAccepted: this.load.accepted,
        updateEnabled: Const(1),
        wakeups: this.wakeups,
        invalidation: this.invalidation,
        name: name);
    multipleMatchingWakeups <= transition.multipleMatchingWakeups;
    rebusied <= transition.rebusied;

    Sequential(localClk, reset: localReset, resetValues: {
      operand.data: 0,
      operand.tag: 0,
      operand.ready: 0,
      operand.speculative: 0,
    }, [
      operand < transition.next,
    ]);
  }
}
