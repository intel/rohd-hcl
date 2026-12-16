// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ordered_bipartite_capacity_arbiter.dart
// Ordered multi-transfer matching over physical input and output capacities.
//
// 2026 September 8
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Matches ordered input lanes to outputs with explicit per-port capacity.
///
/// [requests], [committed], and [grant] are lane-major matrices. Crosspoint
/// `lane * inputCount * outputCount + input * outputCount + output` represents
/// one input-lane request. Each lane round reuses [IterativeBipartiteArbiter],
/// allowing every physical input and output to receive at most one additional
/// grant in that round.
///
/// Lane zero is considered first. A later lane from an input participates only
/// when every earlier lane from that input received a grant. Grants are
/// therefore always a leading input-lane prefix and can directly drive a
/// counted queue dequeue. Every output may receive up to [capacity] grants.
///
/// Commit remains a separate transport decision and advances each round's
/// policy only for accepted transfers. [nonPrefixCommit] diagnoses a transport
/// that commits a later input lane without committing all earlier granted
/// lanes.
/// {@category Flow Control}
class OrderedBipartiteCapacityArbiter extends Module {
  /// Number of physical requester inputs.
  final int inputCount;

  /// Number of physical resource outputs.
  final int outputCount;

  /// Maximum grants per physical input and output.
  final int capacity;

  /// Number of iterations performed within each lane round.
  final int iterationCount;

  /// Selection policy used by every lane-round matcher.
  final IterativeBipartiteArbiterPolicy policy;

  /// Lane-major input request tensor.
  Logic get requests => input('requests');

  /// Lane-major committed-transfer tensor.
  Logic get committed => input('committed');

  /// Lane-major ordered grant tensor.
  Logic get grant => output('grant');

  /// Committed crosspoints outside the current grant.
  Logic get invalidCommit => output('invalidCommit');

  /// One bit per input with a non-prefix committed lane set.
  Logic get nonPrefixCommit => output('nonPrefixCommit');

  /// Requested crosspoints not selected.
  Logic get ungrantedRequests => output('ungrantedRequests');

  /// Number of granted leading lanes for every physical input.
  late final List<Logic> inputGrantCounts;

  /// Number of grants targeting every physical output.
  late final List<Logic> outputGrantCounts;

  /// Creates an ordered capacity-aware bipartite arbiter.
  OrderedBipartiteCapacityArbiter({
    required Logic clk,
    required Logic reset,
    required Logic requests,
    required Logic committed,
    required this.inputCount,
    required this.outputCount,
    required this.capacity,
    int? iterationCount,
    this.policy = IterativeBipartiteArbiterPolicy.fixedPriority,
    super.name = 'ordered_bipartite_capacity_arbiter',
  })  : iterationCount = iterationCount ?? min(inputCount, outputCount),
        super(
          definitionName: 'OrderedBipartiteCapacityArbiter_'
              'I${inputCount}_O${outputCount}_C${capacity}_'
              'N${iterationCount ?? min(inputCount, outputCount)}_'
              '${policy.name}',
        ) {
    if (inputCount < 1 || outputCount < 1 || capacity < 1) {
      throw ArgumentError(
          'Input count, output count, and capacity must be positive.');
    }
    if (this.iterationCount < 1) {
      throw ArgumentError('iterationCount must be positive.');
    }
    final roundWidth = inputCount * outputCount;
    final tensorWidth = capacity * roundWidth;
    if (requests.width != tensorWidth || committed.width != tensorWidth) {
      throw ArgumentError(
          'Request and commit tensors must both be $tensorWidth bits.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localRequests = addInput('requests', requests, width: tensorWidth);
    final localCommitted = addInput('committed', committed, width: tensorWidth);
    addOutput('grant', width: tensorWidth);
    addOutput('invalidCommit', width: tensorWidth);
    addOutput('nonPrefixCommit', width: inputCount);
    addOutput('ungrantedRequests', width: tensorWidth);
    final countWidth = max(1, (capacity + 1).log2Ceil);
    inputGrantCounts = UnmodifiableListView([
      for (var input = 0; input < inputCount; input++)
        addOutput('inputGrantCount$input', width: countWidth),
    ]);
    outputGrantCounts = UnmodifiableListView([
      for (var output = 0; output < outputCount; output++)
        addOutput('outputGrantCount$output', width: countWidth),
    ]);

    var prefixEligible = <Logic>[
      for (var input = 0; input < inputCount; input++) Const(1),
    ];
    final roundGrants = <Logic>[];
    for (var lane = 0; lane < capacity; lane++) {
      final roundRequests = Logic(
        name: '${name}_lane_${lane}_requests',
        width: roundWidth,
      );
      roundRequests <=
          [
            for (var input = 0; input < inputCount; input++)
              for (var output = 0; output < outputCount; output++)
                localRequests[
                        lane * roundWidth + input * outputCount + output] &
                    prefixEligible[input],
          ].reversed.toList(growable: false).concat();
      final roundCommitted = Logic(
        name: '${name}_lane_${lane}_committed',
        width: roundWidth,
      );
      roundCommitted <=
          localCommitted.getRange(lane * roundWidth, (lane + 1) * roundWidth);
      final matcher = IterativeBipartiteArbiter(
        clk: localClk,
        reset: localReset,
        requests: roundRequests,
        committed: roundCommitted,
        inputCount: inputCount,
        outputCount: outputCount,
        iterationCount: this.iterationCount,
        policy: policy,
        name: '${name}_lane_$lane',
      );
      roundGrants.add(matcher.grant);
      prefixEligible = [
        for (var input = 0; input < inputCount; input++)
          prefixEligible[input] & matcher.matchedInputs[input],
      ];
    }

    grant <=
        [
          for (var lane = 0; lane < capacity; lane++)
            for (var crosspoint = 0; crosspoint < roundWidth; crosspoint++)
              roundGrants[lane][crosspoint],
        ].reversed.toList(growable: false).concat();
    invalidCommit <= localCommitted & ~grant;
    ungrantedRequests <= localRequests & ~grant;

    final nonPrefixBits = <Logic>[];
    for (var input = 0; input < inputCount; input++) {
      Logic earlierMissing = Const(0);
      Logic invalidPrefix = Const(0);
      final grantedLanes = <Logic>[];
      for (var lane = 0; lane < capacity; lane++) {
        final laneGrant = [
          for (var output = 0; output < outputCount; output++)
            roundGrants[lane][input * outputCount + output],
        ].rconcat().or();
        final laneCommit = [
          for (var output = 0; output < outputCount; output++)
            localCommitted[lane * roundWidth + input * outputCount + output],
        ].rconcat().or();
        invalidPrefix = invalidPrefix | (laneCommit & earlierMissing);
        earlierMissing = earlierMissing | (laneGrant & ~laneCommit);
        grantedLanes.add(laneGrant);
      }
      nonPrefixBits.add(invalidPrefix);
      inputGrantCounts[input] <= _sumBits(grantedLanes, width: countWidth);
    }
    nonPrefixCommit <= nonPrefixBits.rconcat();

    for (var output = 0; output < outputCount; output++) {
      outputGrantCounts[output] <=
          _sumBits(
            [
              for (var lane = 0; lane < capacity; lane++)
                for (var input = 0; input < inputCount; input++)
                  roundGrants[lane][input * outputCount + output],
            ],
            width: countWidth,
          );
    }
  }

  static Logic _sumBits(List<Logic> bits, {required int width}) {
    Logic sum = Const(0, width: width);
    for (final bit in bits) {
      sum = sum + bit.zeroExtend(width);
    }
    return sum;
  }
}
