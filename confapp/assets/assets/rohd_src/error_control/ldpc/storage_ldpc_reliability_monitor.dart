// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// storage_ldpc_reliability_monitor.dart
// Reliability telemetry and maintenance recommendations for storage LDPC.
//
// 2026 September 19
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/arithmetic/accumulation/accumulator.dart';
import 'package:rohd_hcl/src/error_control/ldpc/storage_ldpc_retry_controller.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Monitors accepted storage LDPC results and accumulates reliability metrics.
///
/// The monitor is a transparent ready/valid adapter. Recommendation outputs
/// are one-cycle accepted-result events; surrounding policy decides whether
/// they cause refresh, relocation, retirement, or another maintenance action.
/// Counters saturate at their configured natural maximum.
/// {@category Error Control}
class StorageLdpcReliabilityMonitor extends Module {
  /// Width of every accumulated telemetry counter.
  final int counterWidth;

  /// Retry level at or above which successful data should be refreshed.
  final int refreshRetryThreshold;

  /// Iteration count at or above which successful data should be refreshed.
  final int refreshIterationThreshold;

  /// Results entering the monitor.
  late final ReadyValidInterface<StorageLdpcDecodeResult> upstream;

  /// Unmodified results leaving the monitor.
  late final ReadyValidInterface<StorageLdpcDecodeResult> downstream;

  /// Number of accepted final results.
  Logic get completedBlocks => output('completedBlocks');

  /// Number of accepted results corrected by the final decoder attempt.
  Logic get correctedBlocks => output('correctedBlocks');

  /// Number of accepted results that used a non-zero retry level.
  Logic get retriedBlocks => output('retriedBlocks');

  /// Number of accepted uncorrectable results.
  Logic get uncorrectableBlocks => output('uncorrectableBlocks');

  /// Number of accepted terminal media failures.
  Logic get mediaFailures => output('mediaFailures');

  /// Sum of final retry levels across accepted results.
  Logic get totalRetries => output('totalRetries');

  /// Sum of final decoder iteration counts across accepted results.
  Logic get totalIterations => output('totalIterations');

  /// Largest accepted retry level observed since reset or clear.
  Logic get maximumRetryLevel => output('maximumRetryLevel');

  /// Largest accepted iteration count observed since reset or clear.
  Logic get maximumIterations => output('maximumIterations');

  /// Pulses when a successful result reaches a configured maintenance limit.
  Logic get refreshRecommended => output('refreshRecommended');

  /// Pulses when an accepted result is uncorrectable or a media failure.
  Logic get relocationRecommended => output('relocationRecommended');

  /// Creates a transparent storage LDPC reliability monitor.
  StorageLdpcReliabilityMonitor({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<StorageLdpcDecodeResult> upstream,
    required ReadyValidInterface<StorageLdpcDecodeResult> downstream,
    this.counterWidth = 32,
    this.refreshRetryThreshold = 1,
    this.refreshIterationThreshold = 1,
    Logic? clear,
    super.name = 'storage_ldpc_reliability_monitor',
  }) : super(
          definitionName: 'StorageLdpcReliabilityMonitor_'
              'C${counterWidth}_R${refreshRetryThreshold}_'
              'I${refreshIterationThreshold}_'
              'ID${upstream.data.requestIdWidth}_'
              'D${upstream.data.messageWidth}_'
              '${clear == null ? 'NoClear' : 'Clear'}_'
              '${payloadShapesIdentity([upstream.data, downstream.data])}',
        ) {
    if (counterWidth < 1 ||
        refreshRetryThreshold < 0 ||
        refreshIterationThreshold < 0) {
      throw ArgumentError(
        'Counter width and maintenance thresholds must be non-negative, '
        'with a positive counter width.',
      );
    }
    if (upstream.data.width != downstream.data.width ||
        upstream.data.requestIdWidth != downstream.data.requestIdWidth ||
        upstream.data.blockAddressWidth != downstream.data.blockAddressWidth ||
        upstream.data.messageWidth != downstream.data.messageWidth ||
        upstream.data.codewordWidth != downstream.data.codewordWidth ||
        upstream.data.syndromeWidth != downstream.data.syndromeWidth ||
        upstream.data.retryLevelWidth != downstream.data.retryLevelWidth ||
        upstream.data.iterationWidth != downstream.data.iterationWidth) {
      throw ArgumentError(
          'Telemetry input and output result shapes must match.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localClear = clear == null ? Const(0) : addInput('clear', clear);
    this.upstream = addPairInterfacePorts(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    this.downstream = addPairInterfacePorts(
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );
    this.downstream.valid <= this.upstream.valid;
    this.downstream.data <= this.upstream.data;
    this.upstream.ready <= this.downstream.ready;
    final accepted = this.downstream.accepted;

    Logic counter(
      String counterName, {
      required Logic amount,
      required Logic enable,
    }) =>
        Accumulator(
          amount,
          clk: localClk,
          reset: localReset,
          clear: localClear,
          enable: enable,
          width: counterWidth,
          saturates: true,
          name: '${name}_$counterName',
        ).value;

    final completed = counter(
      'completed',
      amount: Const(1),
      enable: accepted,
    );
    final corrected = counter(
      'corrected',
      amount: Const(1),
      enable: accepted & this.upstream.data.corrected,
    );
    final retried = counter(
      'retried',
      amount: Const(1),
      enable: accepted & this.upstream.data.retried,
    );
    final uncorrectable = counter(
      'uncorrectable',
      amount: Const(1),
      enable: accepted & this.upstream.data.uncorrectable,
    );
    final failedMedia = counter(
      'media_failure',
      amount: Const(1),
      enable: accepted & this.upstream.data.mediaFailure,
    );
    final retries = counter(
      'total_retries',
      amount: this.upstream.data.retryLevelUsed,
      enable: accepted,
    );
    final iterations = counter(
      'total_iterations',
      amount: this.upstream.data.iterationsUsed,
      enable: accepted,
    );

    addOutput('completedBlocks', width: counterWidth) <= completed;
    addOutput('correctedBlocks', width: counterWidth) <= corrected;
    addOutput('retriedBlocks', width: counterWidth) <= retried;
    addOutput('uncorrectableBlocks', width: counterWidth) <= uncorrectable;
    addOutput('mediaFailures', width: counterWidth) <= failedMedia;
    addOutput('totalRetries', width: counterWidth) <= retries;
    addOutput('totalIterations', width: counterWidth) <= iterations;
    final maximumRetry = addOutput(
      'maximumRetryLevel',
      width: this.upstream.data.retryLevelWidth,
    );
    final maximumIteration = addOutput(
      'maximumIterations',
      width: this.upstream.data.iterationWidth,
    );
    final acceptedSuccess = accepted &
        ~this.upstream.data.uncorrectable &
        ~this.upstream.data.mediaFailure;
    final retryThresholdReached =
        this.upstream.data.retryLevelUsed.gte(refreshRetryThreshold);
    final iterationThresholdReached =
        this.upstream.data.iterationsUsed.gte(refreshIterationThreshold);
    addOutput('refreshRecommended') <=
        acceptedSuccess & (retryThresholdReached | iterationThresholdReached);
    addOutput('relocationRecommended') <=
        accepted &
            (this.upstream.data.uncorrectable |
                this.upstream.data.mediaFailure);

    Sequential(localClk, reset: localReset, resetValues: {
      maximumRetry: 0,
      maximumIteration: 0,
    }, [
      If(localClear, then: [
        maximumRetry < 0,
        maximumIteration < 0,
      ], orElse: [
        If(
          accepted & maximumRetry.lt(this.upstream.data.retryLevelUsed),
          then: [
            maximumRetry < this.upstream.data.retryLevelUsed,
          ],
        ),
        If(
          accepted & maximumIteration.lt(this.upstream.data.iterationsUsed),
          then: [
            maximumIteration < this.upstream.data.iterationsUsed,
          ],
        ),
      ]),
    ]);
  }
}
