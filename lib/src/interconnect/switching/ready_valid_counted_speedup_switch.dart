// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_counted_speedup_switch.dart
// Counted input-queued switch with capacity-aware ordered matching.
//
// 2026 September 8
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// An end-to-end counted input-queued switch with explicit speedup.
///
/// Every physical input is a [CountedWideQueue]. Its visible ordered head lanes
/// request outputs through the configured destination generator.
/// [OrderedBipartiteCapacityArbiter] performs one ordinary iterative match per
/// lane round, so each input and output can transfer up to [speedup] items
/// while every input's selected lanes remain a dequeueable prefix.
///
/// Each output compacts its grants into a dense counted bundle and enters a
/// [ReadyValidRegisterSlice]. The slice makes output offers irrevocable and
/// provides grant eligibility independent of external downstream `ready`.
/// Therefore every granted lane commits atomically into output storage, and
/// downstream backpressure cannot create a non-prefix input dequeue.
///
/// Storage remains late-bound. Supplying
/// [readyValidSynchronousPrefetchedCountedQueueFunctor] demonstrates the full
/// conflict-checked banked SRAM/macro prefetch path; portable register-backed
/// queues remain valid for small instances.
/// {@category Interconnect}
class ReadyValidCountedSpeedupSwitch<LogicType extends Logic> extends Module {
  /// Number of physical switch inputs.
  final int inputCount;

  /// Number of physical switch outputs.
  final int outputCount;

  /// Maximum transfers per physical input and output in one cycle.
  final int speedup;

  /// Capacity of each physical input queue.
  final int inputCapacity;

  /// Iterations performed by each ordered lane-round matcher.
  final int iterationCount;

  /// Matcher selection policy.
  final IterativeBipartiteArbiterPolicy arbiterPolicy;

  /// Counted ingress bundles.
  late final List<ReadyValidInterface<CompactedLanes<LogicType>>> upstreams;

  /// Counted irrevocable egress bundles.
  late final List<IrrevocableReadyValidInterface<CompactedLanes<LogicType>>>
      downstreams;

  /// Lane-major input/output grant tensor.
  Logic get grant => output('grant');

  /// Lane-major accepted-transfer tensor.
  Logic get committed => output('committed');

  /// One bit per input lane reporting an out-of-range destination.
  Logic get invalidDestination => output('invalidDestination');

  /// One bit per input reporting a non-prefix transport commit.
  Logic get nonPrefixCommit => output('nonPrefixCommit');

  /// Number of lanes dequeued from every physical input.
  late final List<Logic> inputTransferCounts;

  /// Number of lanes offered into every physical output slice.
  late final List<Logic> outputTransferCounts;

  /// Creates a counted speedup switch.
  ReadyValidCountedSpeedupSwitch({
    required Logic clk,
    required Logic reset,
    required List<ReadyValidInterface<CompactedLanes<LogicType>>> upstreams,
    required List<ReadyValidInterface<CompactedLanes<LogicType>>> downstreams,
    required ReadyValidDestinationGenerator<LogicType> destinationGenerator,
    required this.inputCapacity,
    required this.speedup,
    CountedWideQueueFunctor<LogicType>? inputStorageImplementation,
    int? iterationCount,
    this.arbiterPolicy = IterativeBipartiteArbiterPolicy.iSlip,
    Logic? flush,
    Logic? outputEnable,
    super.name = 'ready_valid_counted_speedup_switch',
  })  : inputCount = upstreams.length,
        outputCount = downstreams.length,
        iterationCount =
            iterationCount ?? min(upstreams.length, downstreams.length),
        super(
          definitionName: 'ReadyValidCountedSpeedupSwitch_'
              'I${upstreams.length}_O${downstreams.length}_S${speedup}_'
              'C${inputCapacity}_'
              'N${iterationCount ?? min(upstreams.length, downstreams.length)}_'
              '${arbiterPolicy.name}_'
              '${inputStorageImplementation?.identity ?? 'registerRing'}_'
              '${payloadShapesIdentity([
                ...upstreams.map((port) => port.data),
                ...downstreams.map((port) => port.data)
              ])}',
        ) {
    if (inputCount < 1 || outputCount < 1 || speedup < 1 || inputCapacity < 1) {
      throw ArgumentError(
          'Input count, output count, speedup, and capacity must be positive.');
    }
    if (this.iterationCount < 1) {
      throw ArgumentError('iterationCount must be positive.');
    }
    if (upstreams.any((port) => port.data.laneCount != speedup) ||
        downstreams.any((port) => port.data.laneCount != speedup)) {
      throw ArgumentError(
          'Every input and output must expose exactly $speedup lanes.');
    }
    final inputLanes = [
      for (final port in upstreams) ...port.data.lanes.arrayElements,
    ];
    if (!rohdPayloadsCompatible(inputLanes, ignoreConstantNames: true) ||
        downstreams.any((port) => port.data.lanes.arrayElements.any((output) =>
            inputLanes.any((input) => !rohdPayloadsCompatible([output, input],
                ignoreConstantNames: true))))) {
      throw ArgumentError('Every switch lane must have a compatible payload.');
    }
    if (outputEnable != null && outputEnable.width != outputCount) {
      throw ArgumentError(
          'outputEnable must contain one bit per physical output.');
    }
    final destinationWidth = max(1, outputCount.log2Ceil);
    for (final upstream in upstreams) {
      for (final lane in upstream.data.lanes.arrayElements) {
        if (destinationGenerator(lane).width != destinationWidth) {
          throw ArgumentError(
              'destinationGenerator must produce $destinationWidth bits.');
        }
      }
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localFlush = flush == null ? Const(0) : addInput('flush', flush);
    final localOutputEnable = outputEnable == null
        ? Const(-1, width: outputCount)
        : addInput('outputEnable', outputEnable, width: outputCount);
    this.upstreams = UnmodifiableListView([
      for (var input = 0; input < inputCount; input++)
        addPairInterface(
          upstreams[input],
          PairRole.consumer,
          uniquify: (original) => 'upstream_${input}_$original',
        ),
    ]);
    this.downstreams = UnmodifiableListView([
      for (var output = 0; output < outputCount; output++)
        addPairInterfaceFrom(
          IrrevocableReadyValidInterface<CompactedLanes<LogicType>>(
            downstreams[output].data.cloneTyped(),
          ),
          downstreams[output],
          PairRole.provider,
          uniquify: (original) => 'downstream_${output}_$original',
        ),
    ]);

    final tensorWidth = speedup * inputCount * outputCount;
    addOutput('grant', width: tensorWidth);
    addOutput('committed', width: tensorWidth);
    addOutput('invalidDestination', width: inputCount * speedup);
    addOutput('nonPrefixCommit', width: inputCount);
    final countWidth = max(1, (speedup + 1).log2Ceil);
    inputTransferCounts = UnmodifiableListView([
      for (var input = 0; input < inputCount; input++)
        addOutput('inputTransferCount$input', width: countWidth),
    ]);
    outputTransferCounts = UnmodifiableListView([
      for (var output = 0; output < outputCount; output++)
        addOutput('outputTransferCount$output', width: countWidth),
    ]);

    final storageBuilder = inputStorageImplementation ??
        readyValidCountedQueueFunctor<LogicType>();
    final queueOutputs = <ReadyValidInterface<CompactedLanes<LogicType>>>[];
    final queueDequeueCounts = <Logic>[];
    final queues = <CountedWideQueue<LogicType>>[];
    for (var input = 0; input < inputCount; input++) {
      final queueOutput = ReadyAndValidInterface(
        this
            .upstreams[input]
            .data
            .cloneTyped(name: '${name}_input_${input}_head'),
      );
      final dequeueCount = Logic(
        name: '${name}_input_${input}_dequeue_count',
        width: this.upstreams[input].data.countWidth,
      );
      queueOutputs.add(queueOutput);
      queueDequeueCounts.add(dequeueCount);
      queues.add(storageBuilder(
        clk: localClk,
        reset: localReset,
        flush: localFlush,
        upstream: this.upstreams[input],
        downstream: queueOutput,
        dequeueCount: dequeueCount,
        capacity: inputCapacity,
        almostFullThreshold: inputCapacity,
        almostEmptyThreshold: 0,
        name: '${name}_input_${input}_queue',
      ));
    }

    final switchOutputs = <ReadyValidInterface<CompactedLanes<LogicType>>>[];
    final outputSlices = <ReadyValidRegisterSlice<CompactedLanes<LogicType>>>[];
    for (var output = 0; output < outputCount; output++) {
      final switchOutput = ReadyAndValidInterface(
        this
            .downstreams[output]
            .data
            .cloneTyped(name: '${name}_output_${output}_switch'),
      );
      switchOutputs.add(switchOutput);
      outputSlices.add(ReadyValidRegisterSlice(
        clk: localClk,
        reset: localReset,
        flush: localFlush,
        upstream: switchOutput,
        downstream: this.downstreams[output],
        name: '${name}_output_${output}_slice',
      ));
    }

    final destinations = <List<Logic>>[];
    final laneValid = <List<Logic>>[];
    final invalidDestinationBits = <Logic>[];
    for (var input = 0; input < inputCount; input++) {
      final inputDestinations = <Logic>[];
      final inputLaneValid = <Logic>[];
      for (var lane = 0; lane < speedup; lane++) {
        final destination = destinationGenerator(
          queueOutputs[input].data.lanes.arrayElements[lane],
        ).named('${name}_input_${input}_lane_${lane}_destination');
        final valid = queueOutputs[input].valid &
            Const(lane, width: queueOutputs[input].data.validCount.width)
                .lt(queueOutputs[input].data.validCount);
        inputDestinations.add(destination);
        inputLaneValid.add(valid);
        final destinationInRange = outputCount == 1 << destinationWidth
            ? Const(1)
            : destination.lt(Const(outputCount, width: destinationWidth));
        invalidDestinationBits.add(valid & ~destinationInRange);
      }
      destinations.add(inputDestinations);
      laneValid.add(inputLaneValid);
    }
    invalidDestination <=
        invalidDestinationBits.reversed.toList(growable: false).concat();

    final requestBits = [
      for (var lane = 0; lane < speedup; lane++)
        for (var input = 0; input < inputCount; input++)
          for (var output = 0; output < outputCount; output++)
            laneValid[input][lane] &
                destinations[input][lane].eq(output) &
                switchOutputs[output].ready &
                localOutputEnable[output] &
                ~localFlush &
                ~localReset,
    ];
    final requests = Logic(name: '${name}_requests', width: tensorWidth)
      ..gets(requestBits.reversed.toList(growable: false).concat());
    final commits = Logic(name: '${name}_commits', width: tensorWidth);
    final matcher = OrderedBipartiteCapacityArbiter(
      clk: localClk,
      reset: localReset,
      requests: requests,
      committed: commits,
      inputCount: inputCount,
      outputCount: outputCount,
      capacity: speedup,
      iterationCount: this.iterationCount,
      policy: arbiterPolicy,
      name: '${name}_matcher',
    );
    grant <= matcher.grant;
    commits <= matcher.grant;
    committed <= commits;
    nonPrefixCommit <= matcher.nonPrefixCommit;

    for (var input = 0; input < inputCount; input++) {
      queueDequeueCounts[input] <= matcher.inputGrantCounts[input];
      queueOutputs[input].ready <= matcher.inputGrantCounts[input].neq(0);
      inputTransferCounts[input] <= matcher.inputGrantCounts[input];
    }

    for (var output = 0; output < outputCount; output++) {
      final transferCount = matcher.outputGrantCounts[output];
      outputTransferCounts[output] <= transferCount;
      switchOutputs[output].valid <= transferCount.neq(0);
      switchOutputs[output].data.validCount <= transferCount;
      switchOutputs[output].data.consumedMask <=
          [
            for (var lane = 0; lane < speedup; lane++)
              Const(lane, width: countWidth).lt(transferCount),
          ].reversed.toList(growable: false).concat();

      final earlierOutputGrants = <Logic>[Const(0, width: countWidth)];
      for (var lane = 0; lane < speedup; lane++) {
        final roundHasGrant = [
          for (var input = 0; input < inputCount; input++)
            matcher.grant[
                lane * inputCount * outputCount + input * outputCount + output],
        ].rconcat().or();
        earlierOutputGrants.add(
          earlierOutputGrants.last + roundHasGrant.zeroExtend(countWidth),
        );
      }
      for (var outputLane = 0; outputLane < speedup; outputLane++) {
        var selected = queueOutputs.first.data.lanes.arrayElements.first
            .cloneTyped(name: '${name}_output_${output}_lane_$outputLane');
        selected <= Const(0, width: selected.width);
        for (var lane = speedup - 1; lane >= 0; lane--) {
          for (var input = inputCount - 1; input >= 0; input--) {
            final selectedCrosspoint = matcher.grant[
                    lane * inputCount * outputCount +
                        input * outputCount +
                        output] &
                earlierOutputGrants[lane].eq(outputLane);
            selected = mux(
              selectedCrosspoint,
              queueOutputs[input].data.lanes.arrayElements[lane],
              selected,
            );
          }
        }
        switchOutputs[output].data.lanes.arrayElements[outputLane] <= selected;
      }
    }
  }
}
