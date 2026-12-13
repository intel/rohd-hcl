// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// counted_speedup_qualification_test.dart
// Compares a counted switch with an ordinary switch on the same traffic.
//
// 2026 December 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../../../example/counted_speedup_switch_example.dart';

CompactedLanes<ExampleRoutedWord> _lanes(String name) => CompactedLanes(
      TypedLogicArray<ExampleRoutedWord, LogicValue>(
        [2],
        ({name}) => ExampleRoutedWord(name: name),
        name: name,
      ),
      countWidth: 2,
      name: name,
    );

void main() {
  tearDown(Simulator.reset);

  for (final (outputCount, destination, invalid) in [
    (1, 0, false),
    (1, 1, true),
    (3, 2, false),
    (3, 3, true),
  ]) {
    test('destination $destination with $outputCount outputs', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      CompactedLanes<Logic> lanes(String name) => CompactedLanes(
            TypedLogicArray<Logic, LogicValue>(
              [1],
              ({name}) => Logic(width: 2, name: name),
              name: name,
            ),
            countWidth: 1,
            name: name,
          );
      final input = ReadyAndValidInterface(lanes('input'));
      final outputs = [
        for (var output = 0; output < outputCount; output++)
          ReadyAndValidInterface(lanes('output$output')),
      ];
      final dut = ReadyValidCountedSpeedupSwitch<Logic>(
        clk: clk,
        reset: reset,
        upstreams: [input],
        downstreams: outputs,
        inputCapacity: 2,
        speedup: 1,
        destinationGenerator: (word) => outputCount == 1 ? word[0] : word,
      );
      await dut.build();
      unawaited(Simulator.run());
      reset.inject(1);
      input.valid.inject(0);
      input.data.validCount.inject(1);
      input.data.lanes.arrayElements[0].inject(destination);
      for (final output in outputs) {
        output.ready.inject(1);
      }
      await clk.nextPosedge;
      reset.inject(0);
      await clk.nextNegedge;
      input.valid.inject(1);
      await Simulator.tick();
      expect(input.ready.value, LogicValue.one);
      await clk.nextPosedge;
      input.valid.inject(0);
      var observed = false;
      for (var cycle = 0; cycle < 20; cycle++) {
        await clk.nextNegedge;
        if (invalid && dut.invalidDestination.value == LogicValue.one) {
          observed = true;
          break;
        }
        if (!invalid && outputs[destination].accepted.value == LogicValue.one) {
          expect(dut.invalidDestination.value, LogicValue.zero);
          observed = true;
          break;
        }
        await clk.nextPosedge;
      }
      expect(observed, isTrue);
      await Simulator.endSimulation();
    });
  }

  test('two banked lanes deliver the same burst in fewer output cycles',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final countedInputs = [
      for (var input = 0; input < 2; input++)
        ReadyAndValidInterface(_lanes('countedInput$input')),
    ];
    final countedOutputs = [
      for (var output = 0; output < 2; output++)
        ReadyAndValidInterface(_lanes('countedOutput$output')),
    ];
    final scalarInputs = [
      for (var input = 0; input < 2; input++)
        ReadyAndValidInterface(ExampleRoutedWord(name: 'scalarInput$input')),
    ];
    final scalarOutputs = [
      for (var output = 0; output < 2; output++)
        ReadyAndValidInterface(ExampleRoutedWord(name: 'scalarOutput$output')),
    ];
    final counted = ReadyValidCountedSpeedupSwitch<ExampleRoutedWord>(
      clk: clk,
      reset: reset,
      upstreams: countedInputs,
      downstreams: countedOutputs,
      inputCapacity: 4,
      speedup: 2,
      iterationCount: 2,
      arbiterPolicy: IterativeBipartiteArbiterPolicy.fixedPriority,
      destinationGenerator: (word) => word.destination,
      inputStorageImplementation:
          readyValidSynchronousPrefetchedCountedQueueFunctor<ExampleRoutedWord>(
        bankingTopology: CountedQueueBankingTopology(
          capacity: 4,
          laneCount: 2,
          bankCount: 2,
        ),
        memoryFunctor: synchronousRegisterFileFunctor,
      ),
    );
    final scalar = ReadyValidSwitch<ExampleRoutedWord>(
      clk: clk,
      reset: reset,
      upstreams: scalarInputs,
      downstreams: scalarOutputs,
      destinationGenerator: (word) => word.destination,
    );
    await counted.build();
    await scalar.build();
    SimCompare.checkIverilogVector(counted, [], buildOnly: true);
    unawaited(Simulator.run());
    reset.inject(1);
    for (final input in countedInputs) {
      input.valid.inject(0);
      input.data.validCount.inject(0);
      for (final lane in input.data.lanes.arrayElements) {
        lane.payload.inject(0);
        lane.destination.inject(0);
      }
    }
    for (final input in scalarInputs) {
      input.valid.inject(0);
      input.data.payload.inject(0);
      input.data.destination.inject(0);
    }
    for (final output in [...countedOutputs, ...scalarOutputs]) {
      output.ready.inject(1);
    }
    await clk.nextPosedge;
    reset.inject(0);

    final traffic = [
      [(0xa0, 0), (0xa1, 0)],
      [(0xb0, 1), (0xb1, 1)],
    ];
    final scalarSent = [0, 0];
    final countedSent = [false, false];
    final scalarReceived = [<int>[], <int>[]];
    final countedReceived = [<int>[], <int>[]];
    var scalarActiveCycles = 0;
    var countedActiveCycles = 0;
    var scalarPeak = 0;
    var countedPeak = 0;
    for (var cycle = 0; cycle < 30; cycle++) {
      await clk.nextNegedge;
      for (var input = 0; input < 2; input++) {
        final index = scalarSent[input];
        scalarInputs[input].valid.inject(index < 2 ? 1 : 0);
        if (index < 2) {
          scalarInputs[input].data.payload.inject(traffic[input][index].$1);
          scalarInputs[input].data.destination.inject(traffic[input][index].$2);
        }
        countedInputs[input].valid.inject(countedSent[input] ? 0 : 1);
        countedInputs[input].data.validCount.inject(2);
        for (var lane = 0; lane < 2; lane++) {
          countedInputs[input]
              .data
              .lanes
              .arrayElements[lane]
              .payload
              .inject(traffic[input][lane].$1);
          countedInputs[input]
              .data
              .lanes
              .arrayElements[lane]
              .destination
              .inject(traffic[input][lane].$2);
        }
      }
      await Simulator.tick();
      expect(counted.invalidDestination.value.toInt(), 0);
      expect(counted.nonPrefixCommit.value.toInt(), 0);
      for (var input = 0; input < 2; input++) {
        if (scalarInputs[input].accepted.value == LogicValue.one) {
          scalarSent[input]++;
        }
        if (countedInputs[input].accepted.value == LogicValue.one) {
          countedSent[input] = true;
        }
      }
      var scalarCycle = 0;
      var countedCycle = 0;
      for (var output = 0; output < 2; output++) {
        if (scalarOutputs[output].accepted.value == LogicValue.one) {
          scalarReceived[output]
              .add(scalarOutputs[output].data.payload.value.toInt());
          scalarCycle++;
        }
        if (countedOutputs[output].accepted.value == LogicValue.one) {
          final bundle = countedOutputs[output].data;
          final count = bundle.validCount.value.toInt();
          for (var lane = 0; lane < count; lane++) {
            countedReceived[output]
                .add(bundle.lanes.arrayElements[lane].payload.value.toInt());
          }
          countedCycle += count;
        }
      }
      if (scalarCycle > 0) {
        scalarActiveCycles++;
      }
      if (countedCycle > 0) {
        countedActiveCycles++;
      }
      if (scalarCycle > scalarPeak) {
        scalarPeak = scalarCycle;
      }
      if (countedCycle > countedPeak) {
        countedPeak = countedCycle;
      }
      await clk.nextPosedge;
      if (scalarReceived.every((output) => output.length == 2) &&
          countedReceived.every((output) => output.length == 2)) {
        break;
      }
    }
    for (var output = 0; output < 2; output++) {
      expect(scalarReceived[output], [
        traffic[output][0].$1,
        traffic[output][1].$1,
      ]);
      expect(countedReceived[output], scalarReceived[output]);
      expect(countedReceived[output].length, 2);
      expect(scalarReceived[output].length, 2);
    }
    expect(scalarPeak, 2);
    expect(countedPeak, 4);
    expect(scalarActiveCycles, 2);
    expect(countedActiveCycles, 1);
    await Simulator.endSimulation();
  });
}
