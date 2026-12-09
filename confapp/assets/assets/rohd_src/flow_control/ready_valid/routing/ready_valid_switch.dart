// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_switch.dart
// Multi-input, multi-output ready/valid switching.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Extracts an output destination from one switch input payload.
typedef ReadyValidDestinationGenerator<LogicType extends Logic> = Logic
    Function(LogicType data);

/// Generates one-hot input grants for one output of [ReadyValidSwitch].
typedef ReadyValidSwitchGrantGenerator = List<Logic> Function(
    {required List<Logic> requests,
    required Logic transferReady,
    required Logic clk,
    required Logic reset,
    required String name});

/// Creates fixed-priority, lowest-index-first switch grants.
List<Logic> priorityReadyValidSwitchGrantGenerator(
    {required List<Logic> requests,
    required Logic transferReady,
    required Logic clk,
    required Logic reset,
    required String name}) {
  final grants =
      List.generate(requests.length, (index) => Logic(name: '${name}_$index'));
  Combinational([
    CaseZ(requests.rconcat(), conditionalType: ConditionalType.priority, [
      for (var index = 0; index < requests.length; index++)
        CaseItem(
            Const(LogicValue.filled(requests.length, LogicValue.z)
                .withSet(index, LogicValue.one)),
            [
              for (var grantIndex = 0;
                  grantIndex < requests.length;
                  grantIndex++)
                grants[grantIndex] < (grantIndex == index ? 1 : 0)
            ])
    ], defaultItem: [
      for (final grant in grants) grant < 0
    ])
  ]);
  return grants;
}

/// Creates transfer-gated round-robin switch grants.
List<Logic> roundRobinReadyValidSwitchGrantGenerator(
    {required List<Logic> requests,
    required Logic transferReady,
    required Logic clk,
    required Logic reset,
    required String name}) {
  final requestMask = List.generate(
      requests.length, (index) => Logic(name: '${name}_mask_$index'));
  final maskedRequests = List.generate(
      requests.length, (index) => Logic(name: '${name}_masked_$index'));
  final grants = List.generate(
      requests.length, (index) => Logic(name: '${name}_grant_$index'));
  Combinational([
    for (var index = 0; index < requests.length; index++)
      maskedRequests[index] < requestMask[index] & requests[index],
    CaseZ(maskedRequests.rconcat(), conditionalType: ConditionalType.priority, [
      for (var index = 0; index < requests.length; index++)
        CaseItem(
            Const(LogicValue.filled(requests.length, LogicValue.z)
                .withSet(index, LogicValue.one)),
            [
              for (var grantIndex = 0;
                  grantIndex < requests.length;
                  grantIndex++)
                grants[grantIndex] < (grantIndex == index ? 1 : 0)
            ])
    ], defaultItem: [
      CaseZ(requests.rconcat(), conditionalType: ConditionalType.priority, [
        for (var index = 0; index < requests.length; index++)
          CaseItem(
              Const(LogicValue.filled(requests.length, LogicValue.z)
                  .withSet(index, LogicValue.one)),
              [
                for (var grantIndex = 0;
                    grantIndex < requests.length;
                    grantIndex++)
                  grants[grantIndex] < (grantIndex == index ? 1 : 0)
              ])
      ], defaultItem: [
        for (final grant in grants) grant < 0
      ])
    ])
  ]);
  Sequential(clk, reset: reset, resetValues: {
    for (final maskBit in requestMask) maskBit: 1
  }, [
    If(transferReady & grants.rconcat().or(), then: [
      Case(grants.rconcat(), conditionalType: ConditionalType.unique, [
        for (var index = 0; index < requests.length; index++)
          CaseItem(
              Const(LogicValue.filled(requests.length, LogicValue.zero)
                  .withSet(index, LogicValue.one)),
              [
                for (var maskIndex = 0;
                    maskIndex < requests.length;
                    maskIndex++)
                  requestMask[maskIndex] < (maskIndex > index ? 1 : 0)
              ])
      ])
    ])
  ]);
  return grants;
}

/// A destination-routed ready/valid switch with per-output arbitration.
///
/// Every valid input selects one output through `destinationGenerator`. Inputs
/// targeting distinct outputs may transfer concurrently. Inputs colliding on
/// one output are arbitrated independently; the default round-robin policy
/// advances only after that output accepts a transfer. Invalid destinations
/// are backpressured and reported through [invalidRoute].
/// {@category Flow Control}
class ReadyValidSwitch<LogicType extends Logic> extends Module {
  /// Number of switch inputs.
  final int inputCount;

  /// Number of switch outputs.
  final int outputCount;

  /// Routed input interfaces.
  late final List<ReadyValidInterface<LogicType>> upstreams;

  /// Arbitrated output interfaces.
  late final List<ReadyValidInterface<LogicType>> downstreams;

  /// Input-major one-hot crossbar grant matrix.
  Logic get grant => output('grant');

  /// One bit per input reporting an out-of-range destination.
  Logic get invalidRoute => output('invalidRoute');

  /// Creates a destination-routed switch.
  ReadyValidSwitch(
      {required Logic clk,
      required Logic reset,
      required List<ReadyValidInterface<LogicType>> upstreams,
      required List<ReadyValidInterface<LogicType>> downstreams,
      required ReadyValidDestinationGenerator<LogicType> destinationGenerator,
      ReadyValidSwitchGrantGenerator grantGenerator =
          roundRobinReadyValidSwitchGrantGenerator,
      super.name = 'ready_valid_switch'})
      : inputCount = upstreams.length,
        outputCount = downstreams.length,
        super(
            definitionName: 'ReadyValidSwitch_N${upstreams.length}'
                'x${downstreams.length}_'
                '${upstreams.isEmpty ? 'empty' : upstreams.first.data.name}') {
    if (upstreams.isEmpty || downstreams.isEmpty) {
      throw ArgumentError('Upstream and downstream lists must not be empty.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.upstreams = UnmodifiableListView([
      for (var input = 0; input < inputCount; input++)
        addPairInterface(upstreams[input], PairRole.consumer,
            uniquify: (original) => 'upstream_${input}_$original')
    ]);
    this.downstreams = UnmodifiableListView([
      for (var output = 0; output < outputCount; output++)
        addPairInterface(downstreams[output], PairRole.provider,
            uniquify: (original) => 'downstream_${output}_$original')
    ]);
    final grantMatrix =
        Logic(name: '${name}_grant_matrix', width: inputCount * outputCount);
    addOutput('grant', width: grantMatrix.width) <= grantMatrix;
    addOutput('invalidRoute', width: inputCount);
    final destinationWidth = max(1, outputCount.log2Ceil);
    final destinations = <Logic>[];
    for (var input = 0; input < inputCount; input++) {
      final destination = destinationGenerator(this.upstreams[input].data);
      if (destination.width != destinationWidth) {
        throw ArgumentError.value(destination, 'destinationGenerator',
            'Must produce a $destinationWidth-bit destination.');
      }
      destinations.add(destination.named('${name}_destination_$input'));
    }
    final outputCountIsPowerOfTwo = (outputCount & (outputCount - 1)) == 0;
    final routeKnown = List.generate(
        inputCount,
        (input) => (outputCountIsPowerOfTwo
                ? Const(1)
                : destinations[input]
                    .lt(Const(outputCount, width: destinationWidth)))
            .named('${name}_route_known_$input'));
    invalidRoute <=
        List.generate(inputCount,
                (input) => this.upstreams[input].valid & ~routeKnown[input])
            .rconcat();

    final grantsByOutput = <List<Logic>>[];
    for (var output = 0; output < outputCount; output++) {
      final requests = List.generate(
          inputCount,
          (input) => (this.upstreams[input].valid &
                  destinations[input]
                      .eq(Const(output, width: destinationWidth)))
              .named('${name}_request_${input}_to_$output'));
      final outputGrants = grantGenerator(
          requests: requests,
          transferReady: this.downstreams[output].ready,
          clk: localClk,
          reset: localReset,
          name: '${name}_output_$output');
      if (outputGrants.length != inputCount) {
        throw ArgumentError.value(grantGenerator, 'grantGenerator',
            'Must produce one grant bit for every switch input.');
      }
      grantsByOutput.add(outputGrants);
    }
    grantMatrix <=
        [
          for (var input = 0; input < inputCount; input++)
            for (var output = 0; output < outputCount; output++)
              grantsByOutput[output][input]
        ].reversed.toList().concat();

    for (var output = 0; output < outputCount; output++) {
      Logic outputValid = Const(0);
      Logic selectedData = this.upstreams.last.data;
      for (var input = inputCount - 1; input >= 0; input--) {
        final crosspoint = grantMatrix[input * outputCount + output];
        outputValid = (outputValid | (crosspoint & this.upstreams[input].valid))
            .named('${name}_output_${output}_valid_through_$input');
        if (input < inputCount - 1) {
          selectedData =
              mux(crosspoint, this.upstreams[input].data, selectedData)
                  .named('${name}_output_${output}_data_through_$input');
        }
      }
      this.downstreams[output].valid <= outputValid;
      this.downstreams[output].data <= selectedData;
    }
    for (var input = 0; input < inputCount; input++) {
      Logic inputReady = Const(0);
      for (var output = 0; output < outputCount; output++) {
        inputReady = inputReady |
            (grantMatrix[input * outputCount + output] &
                this.downstreams[output].ready);
      }
      this.upstreams[input].ready <= inputReady;
    }
  }
}

/// A destination-routed switch that retains input-to-output ownership per
/// frame.
///
/// An output arbitrates at a frame boundary. After accepting a non-final beat,
/// it retains that input until an accepted beat with `Frame.last`.
/// The locked input is excluded from every other output, even if the payload's
/// destination changes while the frame is in progress. Round-robin preference
/// therefore advances once per completed frame rather than once per beat.
/// {@category Flow Control}
class ReadyValidFrameSwitch<LogicType extends Logic> extends Module {
  static String _definitionName<LogicType extends Logic>(
      List<ReadyValidInterface<Frame<LogicType>>> upstreams,
      List<ReadyValidInterface<Frame<LogicType>>> downstreams) {
    final payloadName =
        upstreams.isEmpty ? 'empty' : upstreams.first.data.data.name;
    return 'ReadyValidFrameSwitch_N${upstreams.length}'
        'x${downstreams.length}_$payloadName';
  }

  /// Number of switch inputs.
  final int inputCount;

  /// Number of switch outputs.
  final int outputCount;

  /// Routed framed input interfaces.
  late final List<ReadyValidInterface<Frame<LogicType>>> upstreams;

  /// Arbitrated framed output interfaces.
  late final List<ReadyValidInterface<Frame<LogicType>>> downstreams;

  /// Input-major one-hot crossbar grant matrix.
  Logic get grant => output('grant');

  /// One bit per unlocked input reporting an out-of-range destination.
  Logic get invalidRoute => output('invalidRoute');

  /// Creates a frame-aware destination-routed switch.
  ReadyValidFrameSwitch(
      {required Logic clk,
      required Logic reset,
      required List<ReadyValidInterface<Frame<LogicType>>> upstreams,
      required List<ReadyValidInterface<Frame<LogicType>>> downstreams,
      required ReadyValidDestinationGenerator<LogicType> destinationGenerator,
      super.name = 'ready_valid_frame_switch'})
      : inputCount = upstreams.length,
        outputCount = downstreams.length,
        super(definitionName: _definitionName(upstreams, downstreams)) {
    if (upstreams.isEmpty || downstreams.isEmpty) {
      throw ArgumentError('Upstream and downstream lists must not be empty.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.upstreams = UnmodifiableListView([
      for (var input = 0; input < inputCount; input++)
        addPairInterface(upstreams[input], PairRole.consumer,
            uniquify: (original) => 'upstream_${input}_$original')
    ]);
    this.downstreams = UnmodifiableListView([
      for (var output = 0; output < outputCount; output++)
        addPairInterface(downstreams[output], PairRole.provider,
            uniquify: (original) => 'downstream_${output}_$original')
    ]);
    final destinationWidth = max(1, outputCount.log2Ceil);
    final destinations = <Logic>[];
    for (var input = 0; input < inputCount; input++) {
      final destination = destinationGenerator(this.upstreams[input].data.data);
      if (destination.width != destinationWidth) {
        throw ArgumentError.value(destination, 'destinationGenerator',
            'Must produce a $destinationWidth-bit destination.');
      }
      destinations.add(destination);
    }
    final outputCountIsPowerOfTwo = (outputCount & (outputCount - 1)) == 0;
    final routeKnown = List.generate(
        inputCount,
        (input) => (outputCountIsPowerOfTwo
                ? Const(1)
                : destinations[input]
                    .lt(Const(outputCount, width: destinationWidth)))
            .named('${name}_route_known_$input'));

    final lockedGrants = List.generate(
        outputCount,
        (output) => List.generate(inputCount,
            (input) => Logic(name: '${name}_locked_${output}_$input'),
            growable: false),
        growable: false);
    final arbiters = <PolicyArbiter>[];
    for (var output = 0; output < outputCount; output++) {
      final lockedElsewhere = List.generate(inputCount, (input) {
        Logic locked = Const(0);
        for (var otherOutput = 0; otherOutput < outputCount; otherOutput++) {
          if (otherOutput != output) {
            locked = (locked | lockedGrants[otherOutput][input])
                .named('${name}_input_${input}_locked_through_$otherOutput');
          }
        }
        return locked;
      });
      final requests = List.generate(
          inputCount,
          (input) => (this.upstreams[input].valid &
                  (lockedGrants[output][input] |
                      (routeKnown[input] &
                          destinations[input]
                              .eq(Const(output, width: destinationWidth)) &
                          ~lockedElsewhere[input])))
              .named('${name}_request_${input}_to_$output'));
      final arbiter = PolicyArbiter(requests,
          clk: localClk,
          reset: localReset,
          policy: roundRobinArbitrationPolicy,
          advanceMode: ArbitrationAdvanceMode.onCompletion,
          retentionPolicy: ArbitrationRetentionPolicy.lockUntilRelease,
          accepted: this.downstreams[output].ready,
          complete: this.downstreams[output].accepted &
              this.downstreams[output].data.last,
          captureOwner: this.downstreams[output].accepted &
              ~this.downstreams[output].data.last,
          releaseOwner: this.downstreams[output].accepted &
              this.downstreams[output].data.last,
          name: '${name}_output_$output');
      arbiters.add(arbiter);
      for (var input = 0; input < inputCount; input++) {
        lockedGrants[output][input] <=
            arbiter.locked & arbiter.retainedOwner[input];
      }
    }

    final lockedByAnyOutput = List.generate(inputCount, (input) {
      Logic locked = Const(0);
      for (var output = 0; output < outputCount; output++) {
        locked = (locked | lockedGrants[output][input])
            .named('${name}_input_${input}_locked_through_$output');
      }
      return locked;
    });
    addOutput('invalidRoute', width: inputCount) <=
        List.generate(
            inputCount,
            (input) =>
                this.upstreams[input].valid &
                ~routeKnown[input] &
                ~lockedByAnyOutput[input]).rconcat();
    final grantMatrix =
        Logic(name: '${name}_grant_matrix', width: inputCount * outputCount);
    addOutput('grant', width: grantMatrix.width) <= grantMatrix;
    grantMatrix <=
        [
          for (var input = 0; input < inputCount; input++)
            for (var output = 0; output < outputCount; output++)
              arbiters[output].grants[input]
        ].reversed.toList().concat();

    for (var output = 0; output < outputCount; output++) {
      Logic outputValid = Const(0);
      Logic selectedData = this.upstreams.last.data;
      for (var input = inputCount - 1; input >= 0; input--) {
        final crosspoint = arbiters[output].grants[input];
        outputValid = (outputValid | (crosspoint & this.upstreams[input].valid))
            .named('${name}_output_${output}_valid_through_$input');
        if (input < inputCount - 1) {
          selectedData =
              mux(crosspoint, this.upstreams[input].data, selectedData)
                  .named('${name}_output_${output}_data_through_$input');
        }
      }
      this.downstreams[output].valid <= outputValid;
      this.downstreams[output].data <= selectedData;
    }
    for (var input = 0; input < inputCount; input++) {
      Logic inputReady = Const(0);
      for (var output = 0; output < outputCount; output++) {
        inputReady = (inputReady |
                (arbiters[output].grants[input] &
                    this.downstreams[output].ready))
            .named('${name}_input_${input}_ready_through_$output');
      }
      this.upstreams[input].ready <= inputReady;
    }
  }
}
