// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// iterative_bipartite_arbiter.dart
// Multi-iteration legal matching between requesters and resources.
//
// 2026 September 8
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';

/// Selection policy used by [IterativeBipartiteArbiter].
enum IterativeBipartiteArbiterPolicy {
  /// Selects the lowest-index eligible candidate in every arbitration.
  fixedPriority,

  /// Uses independent commit-gated rotating priorities for inputs and outputs.
  iSlip,
}

/// Produces a legal bipartite matching through repeated grant/accept phases.
///
/// [requests] and [committed] are input-major matrices. Bit
/// `input * outputCount + output` represents one crosspoint. Every iteration
/// lets each unmatched output nominate one unmatched requester and then lets
/// each unmatched input accept one nomination. Accepted pairs are removed from
/// later iterations, so [grant] contains at most one bit in every row and
/// column.
///
/// [committed] is supplied by the transport and must be a subset of the current
/// [grant]. Policy state changes only for committed pairs. Under [policy]
/// [IterativeBipartiteArbiterPolicy.iSlip], priorities update only for
/// first-iteration matches, matching the iSLIP update rule while keeping
/// downstream readiness and transfer semantics outside the arbiter.
///
/// The default [iterationCount] is the smaller matrix dimension, which is
/// sufficient to discover the maximum possible number of pairs but does not
/// guarantee a maximum-cardinality matching for every request graph.
/// {@category Flow Control}
class IterativeBipartiteArbiter extends Module {
  /// Number of requester rows.
  final int inputCount;

  /// Number of resource columns.
  final int outputCount;

  /// Number of combinational grant/accept iterations.
  final int iterationCount;

  /// Selection policy used by every grant and accept phase.
  final IterativeBipartiteArbiterPolicy policy;

  /// Input-major request matrix.
  Logic get requests => input('requests');

  /// Input-major accepted-transfer matrix.
  Logic get committed => input('committed');

  /// Input-major legal matching accumulated across all iterations.
  Logic get grant => output('grant');

  /// Grant bits selected during the first iteration.
  Logic get firstIterationGrant => output('firstIterationGrant');

  /// Committed bits that were not granted in the same cycle.
  Logic get invalidCommit => output('invalidCommit');

  /// Requested crosspoints not selected by the final matching.
  Logic get ungrantedRequests => output('ungrantedRequests');

  /// One bit per input that receives a grant.
  Logic get matchedInputs => output('matchedInputs');

  /// One bit per output that receives a grant.
  Logic get matchedOutputs => output('matchedOutputs');

  /// Inputs with at least one request and no grant.
  Logic get unmatchedInputs => output('unmatchedInputs');

  /// Outputs with at least one request and no grant.
  Logic get unmatchedOutputs => output('unmatchedOutputs');

  /// Creates a fixed-depth iterative bipartite arbiter.
  IterativeBipartiteArbiter({
    required Logic clk,
    required Logic reset,
    required Logic requests,
    required Logic committed,
    required this.inputCount,
    required this.outputCount,
    int? iterationCount,
    this.policy = IterativeBipartiteArbiterPolicy.fixedPriority,
    super.name = 'iterative_bipartite_arbiter',
  })  : iterationCount = iterationCount ?? min(inputCount, outputCount),
        super(
          definitionName: 'IterativeBipartiteArbiter_'
              'I${inputCount}_O${outputCount}_'
              'N${iterationCount ?? min(inputCount, outputCount)}_'
              '${policy.name}',
        ) {
    if (inputCount < 1 || outputCount < 1) {
      throw ArgumentError('inputCount and outputCount must be positive.');
    }
    if (this.iterationCount < 1) {
      throw ArgumentError('iterationCount must be positive.');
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
    addOutput('firstIterationGrant', width: matrixWidth);
    addOutput('invalidCommit', width: matrixWidth);
    addOutput('ungrantedRequests', width: matrixWidth);
    addOutput('matchedInputs', width: inputCount);
    addOutput('matchedOutputs', width: outputCount);
    addOutput('unmatchedInputs', width: inputCount);
    addOutput('unmatchedOutputs', width: outputCount);

    final inputPointerWidth = max(1, (outputCount - 1).bitLength);
    final outputPointerWidth = max(1, (inputCount - 1).bitLength);
    final inputPointers = [
      for (var input = 0; input < inputCount; input++)
        Logic(
            name: '${name}_input_${input}_priority', width: inputPointerWidth),
    ];
    final outputPointers = [
      for (var output = 0; output < outputCount; output++)
        Logic(
            name: '${name}_output_${output}_priority',
            width: outputPointerWidth),
    ];

    var availableInputs = <Logic>[
      for (var input = 0; input < inputCount; input++) Const(1),
    ];
    var availableOutputs = <Logic>[
      for (var output = 0; output < outputCount; output++) Const(1),
    ];
    var accumulated = <Logic>[
      for (var crosspoint = 0; crosspoint < matrixWidth; crosspoint++) Const(0),
    ];
    late List<Logic> firstIteration;

    for (var iteration = 0; iteration < this.iterationCount; iteration++) {
      final nominations = [
        for (var crosspoint = 0; crosspoint < matrixWidth; crosspoint++)
          Logic(name: '${name}_iteration_${iteration}_nomination_$crosspoint'),
      ];
      for (var output = 0; output < outputCount; output++) {
        final candidates = [
          for (var input = 0; input < inputCount; input++)
            localRequests[input * outputCount + output] &
                availableInputs[input] &
                availableOutputs[output],
        ];
        final selected = _select(
          candidates,
          pointer: outputPointers[output],
        );
        for (var input = 0; input < inputCount; input++) {
          nominations[input * outputCount + output] <= selected[input];
        }
      }

      final accepted = [
        for (var crosspoint = 0; crosspoint < matrixWidth; crosspoint++)
          Logic(name: '${name}_iteration_${iteration}_accepted_$crosspoint'),
      ];
      for (var input = 0; input < inputCount; input++) {
        final candidates = [
          for (var output = 0; output < outputCount; output++)
            nominations[input * outputCount + output],
        ];
        final selected = _select(
          candidates,
          pointer: inputPointers[input],
        );
        for (var output = 0; output < outputCount; output++) {
          accepted[input * outputCount + output] <= selected[output];
        }
      }

      if (iteration == 0) {
        firstIteration = accepted;
      }
      accumulated = [
        for (var crosspoint = 0; crosspoint < matrixWidth; crosspoint++)
          accumulated[crosspoint] | accepted[crosspoint],
      ];
      availableInputs = [
        for (var input = 0; input < inputCount; input++)
          availableInputs[input] &
              ~[
                for (var output = 0; output < outputCount; output++)
                  accepted[input * outputCount + output],
              ].rconcat().or(),
      ];
      availableOutputs = [
        for (var output = 0; output < outputCount; output++)
          availableOutputs[output] &
              ~[
                for (var input = 0; input < inputCount; input++)
                  accepted[input * outputCount + output],
              ].rconcat().or(),
      ];
    }

    grant <= accumulated.reversed.toList(growable: false).concat();
    firstIterationGrant <=
        firstIteration.reversed.toList(growable: false).concat();
    invalidCommit <= localCommitted & ~grant;
    ungrantedRequests <= localRequests & ~grant;

    final inputHasRequest = [
      for (var input = 0; input < inputCount; input++)
        [
          for (var output = 0; output < outputCount; output++)
            localRequests[input * outputCount + output],
        ].rconcat().or(),
    ];
    final inputHasGrant = [
      for (var input = 0; input < inputCount; input++)
        [
          for (var output = 0; output < outputCount; output++)
            grant[input * outputCount + output],
        ].rconcat().or(),
    ];
    final outputHasRequest = [
      for (var output = 0; output < outputCount; output++)
        [
          for (var input = 0; input < inputCount; input++)
            localRequests[input * outputCount + output],
        ].rconcat().or(),
    ];
    final outputHasGrant = [
      for (var output = 0; output < outputCount; output++)
        [
          for (var input = 0; input < inputCount; input++)
            grant[input * outputCount + output],
        ].rconcat().or(),
    ];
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

    if (policy == IterativeBipartiteArbiterPolicy.iSlip) {
      final firstIterationCommitted = [
        for (var crosspoint = 0; crosspoint < matrixWidth; crosspoint++)
          localCommitted[crosspoint] & firstIteration[crosspoint],
      ];
      Sequential(localClk, reset: localReset, resetValues: {
        for (final pointer in inputPointers) pointer: 0,
        for (final pointer in outputPointers) pointer: 0,
      }, [
        for (var input = 0; input < inputCount; input++)
          for (var output = 0; output < outputCount; output++)
            If(firstIterationCommitted[input * outputCount + output], then: [
              inputPointers[input] <
                  Const((output + 1) % outputCount, width: inputPointerWidth),
              outputPointers[output] <
                  Const((input + 1) % inputCount, width: outputPointerWidth),
            ]),
      ]);
    } else {
      for (final pointer in [...inputPointers, ...outputPointers]) {
        pointer <= Const(0, width: pointer.width);
      }
    }
  }

  List<Logic> _select(
    List<Logic> candidates, {
    required Logic pointer,
  }) {
    if (policy == IterativeBipartiteArbiterPolicy.fixedPriority) {
      Logic earlier = Const(0);
      final selected = <Logic>[];
      for (final candidate in candidates) {
        selected.add(candidate & ~earlier);
        earlier = earlier | candidate;
      }
      return selected;
    }

    final selected = <Logic>[];
    for (var candidate = 0; candidate < candidates.length; candidate++) {
      final alternatives = <Logic>[];
      for (var start = 0; start < candidates.length; start++) {
        Logic earlier = Const(0);
        for (var offset = 0; offset < candidates.length; offset++) {
          final index = (start + offset) % candidates.length;
          if (index == candidate) {
            break;
          }
          earlier = earlier | candidates[index];
        }
        alternatives.add(
          pointer.eq(start) & candidates[candidate] & ~earlier,
        );
      }
      selected.add(alternatives.rconcat().or());
    }
    return selected;
  }
}
