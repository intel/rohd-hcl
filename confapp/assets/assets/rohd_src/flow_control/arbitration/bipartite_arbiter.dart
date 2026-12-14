// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bipartite_arbiter.dart
// Legal single-pass matching between requesters and resources.
//
// 2026 September 8
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Arbitration policy used for each phase of a bipartite allocation.
enum BipartiteArbiterPolicy {
  /// Lowest-index-first output nomination and input acceptance.
  fixedPriority,

  /// Transfer-gated round-robin output nomination and input acceptance.
  roundRobin,
}

/// Produces a legal input-to-output matching from a request matrix.
///
/// [requests] and [committed] are input-major matrices. Bit
/// `input * outputCount + output` describes one crosspoint. Allocation uses a
/// separable single pass:
///
/// 1. each output nominates at most one requesting input;
/// 2. each input accepts at most one output nomination.
///
/// The resulting [grant] therefore contains at most one bit in every input row
/// and output column and can directly drive a `ReadyValidCrossbar`.
///
/// The caller must assert [committed] only for accepted bits of the current
/// [grant]. Stateful policies advance from committed rows and columns. A
/// commitment outside the current grant violates that contract and is reported
/// through [invalidCommit].
/// {@category Flow Control}
class BipartiteArbiter extends Module {
  /// Number of requester rows.
  final int inputCount;

  /// Number of resource columns.
  final int outputCount;

  /// Policy used by both nomination and acceptance phases.
  final BipartiteArbiterPolicy policy;

  /// Input-major request matrix.
  Logic get requests => input('requests');

  /// Input-major accepted-transfer matrix.
  Logic get committed => input('committed');

  /// Input-major legal grant matrix.
  Logic get grant => output('grant');

  /// Committed bits that were not granted in the same cycle.
  Logic get invalidCommit => output('invalidCommit');

  /// Requested crosspoints not selected by the single-pass matching.
  Logic get ungrantedRequests => output('ungrantedRequests');

  /// One bit per input that receives a grant.
  Logic get matchedInputs => output('matchedInputs');

  /// One bit per output that receives a grant.
  Logic get matchedOutputs => output('matchedOutputs');

  /// Inputs with at least one request and no grant.
  Logic get unmatchedInputs => output('unmatchedInputs');

  /// Outputs with at least one request and no grant.
  Logic get unmatchedOutputs => output('unmatchedOutputs');

  /// Creates a legal single-pass bipartite arbiter.
  BipartiteArbiter({
    required Logic clk,
    required Logic reset,
    required Logic requests,
    required Logic committed,
    required this.inputCount,
    required this.outputCount,
    this.policy = BipartiteArbiterPolicy.fixedPriority,
    super.name = 'bipartite_arbiter',
  }) : super(
          definitionName: 'BipartiteArbiter_'
              'I${inputCount}_O${outputCount}_${policy.name}',
        ) {
    if (inputCount < 1 || outputCount < 1) {
      throw ArgumentError('inputCount and outputCount must be positive.');
    }
    final matrixWidth = inputCount * outputCount;
    if (requests.width != matrixWidth || committed.width != matrixWidth) {
      throw ArgumentError(
          'Request and commit matrices must both be $matrixWidth bits.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localRequests = addInput('requests', requests, width: matrixWidth);
    final localCommitted = addInput('committed', committed, width: matrixWidth);
    addOutput('grant', width: matrixWidth);
    addOutput('invalidCommit', width: matrixWidth);
    addOutput('ungrantedRequests', width: matrixWidth);
    addOutput('matchedInputs', width: inputCount);
    addOutput('matchedOutputs', width: outputCount);
    addOutput('unmatchedInputs', width: inputCount);
    addOutput('unmatchedOutputs', width: outputCount);

    final nominated = List.generate(
      matrixWidth,
      (crosspoint) => Logic(name: '${name}_nominated_$crosspoint'),
    );
    for (var output = 0; output < outputCount; output++) {
      final outputRequests = [
        for (var input = 0; input < inputCount; input++)
          localRequests[input * outputCount + output],
      ];
      final outputCommit = [
        for (var input = 0; input < inputCount; input++)
          localCommitted[input * outputCount + output] &
              localRequests[input * outputCount + output],
      ].rconcat().or();
      final arbiter = _buildArbiter(
        requests: outputRequests,
        advance: outputCommit,
        clk: localClk,
        reset: localReset,
        name: '${name}_output_$output',
      );
      for (var input = 0; input < inputCount; input++) {
        nominated[input * outputCount + output] <= arbiter.grants[input];
      }
    }

    final granted = List.generate(
      matrixWidth,
      (crosspoint) => Logic(name: '${name}_granted_$crosspoint'),
    );
    for (var input = 0; input < inputCount; input++) {
      final inputNominations = [
        for (var output = 0; output < outputCount; output++)
          nominated[input * outputCount + output],
      ];
      final inputCommit = [
        for (var output = 0; output < outputCount; output++)
          localCommitted[input * outputCount + output] &
              localRequests[input * outputCount + output],
      ].rconcat().or();
      final arbiter = _buildArbiter(
        requests: inputNominations,
        advance: inputCommit,
        clk: localClk,
        reset: localReset,
        name: '${name}_input_$input',
      );
      for (var output = 0; output < outputCount; output++) {
        granted[input * outputCount + output] <= arbiter.grants[output];
      }
    }
    grant <= granted.reversed.toList(growable: false).concat();
    invalidCommit <= localCommitted & ~grant;
    ungrantedRequests <= localRequests & ~grant;

    final inputHasRequest = <Logic>[];
    final inputHasGrant = <Logic>[];
    for (var input = 0; input < inputCount; input++) {
      inputHasRequest.add([
        for (var output = 0; output < outputCount; output++)
          localRequests[input * outputCount + output],
      ].rconcat().or());
      inputHasGrant.add([
        for (var output = 0; output < outputCount; output++)
          grant[input * outputCount + output],
      ].rconcat().or());
    }
    final outputHasRequest = <Logic>[];
    final outputHasGrant = <Logic>[];
    for (var output = 0; output < outputCount; output++) {
      outputHasRequest.add([
        for (var input = 0; input < inputCount; input++)
          localRequests[input * outputCount + output],
      ].rconcat().or());
      outputHasGrant.add([
        for (var input = 0; input < inputCount; input++)
          grant[input * outputCount + output],
      ].rconcat().or());
    }
    matchedInputs <= inputHasGrant.rconcat();
    matchedOutputs <= outputHasGrant.rconcat();
    unmatchedInputs <=
        [
          for (var input = 0; input < inputCount; input++)
            inputHasRequest[input] & ~inputHasGrant[input],
        ].rconcat();
    unmatchedOutputs <=
        [
          for (var output = 0; output < outputCount; output++)
            outputHasRequest[output] & ~outputHasGrant[output],
        ].rconcat();
  }

  Arbiter _buildArbiter({
    required List<Logic> requests,
    required Logic advance,
    required Logic clk,
    required Logic reset,
    required String name,
  }) =>
      switch (policy) {
        BipartiteArbiterPolicy.fixedPriority =>
          PriorityArbiter(requests, name: name),
        BipartiteArbiterPolicy.roundRobin => PolicyArbiter(
            requests,
            clk: clk,
            reset: reset,
            policy: roundRobinArbitrationPolicy,
            advanceMode: ArbitrationAdvanceMode.onAccepted,
            accepted: advance,
            name: name,
          ),
      };
}
