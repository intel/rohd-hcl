// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// counted_speedup_switch_example.dart
// End-to-end counted switch speedup over banked synchronous storage.
//
// 2026 September 8
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// One routed word used by the counted speedup-switch example.
class ExampleRoutedWord extends LogicStructure {
  /// Application payload.
  Logic get payload => elements[0];

  /// Physical output destination.
  Logic get destination => elements[1];

  /// Creates an example routed word.
  ExampleRoutedWord({String? name})
      : super(
          [
            Logic(name: 'payload', width: 8),
            Logic(name: 'destination'),
          ],
          name: name ?? 'exampleRoutedWord',
        );

  ExampleRoutedWord._clone(ExampleRoutedWord original, {String? name})
      : super(
          original.elements.map((element) => element.clone()).toList(),
          name: name ?? original.name,
        );

  @override
  ExampleRoutedWord clone({String? name}) =>
      ExampleRoutedWord._clone(this, name: name);
}

CompactedLanes<ExampleRoutedWord> _routedLanes(String name) => CompactedLanes(
      TypedLogicArray<ExampleRoutedWord, LogicValue>(
        [2],
        ({name}) => ExampleRoutedWord(name: name),
        name: name,
      ),
      countWidth: 2,
      name: name,
    );

/// Runs a 2x2, speedup-two switch that transfers four words concurrently.
Future<void> main({bool noPrint = false}) async {
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final inputs = [
    for (var input = 0; input < 2; input++)
      ReadyAndValidInterface(_routedLanes('input${input}Lanes')),
  ];
  final outputs = [
    for (var output = 0; output < 2; output++)
      ReadyAndValidInterface(_routedLanes('output${output}Lanes')),
  ];
  final topology = CountedQueueBankingTopology(
    capacity: 4,
    laneCount: 2,
    bankCount: 2,
  );
  final switchModule = ReadyValidCountedSpeedupSwitch<ExampleRoutedWord>(
    clk: clk,
    reset: reset,
    upstreams: inputs,
    downstreams: outputs,
    inputCapacity: 4,
    speedup: 2,
    iterationCount: 2,
    arbiterPolicy: IterativeBipartiteArbiterPolicy.fixedPriority,
    destinationGenerator: (word) => word.destination,
    inputStorageImplementation:
        readyValidSynchronousPrefetchedCountedQueueFunctor<ExampleRoutedWord>(
      bankingTopology: topology,
      memoryFunctor: synchronousRegisterFileFunctor,
    ),
  );
  await switchModule.build();
  unawaited(Simulator.run());

  reset.inject(1);
  for (final input in inputs) {
    input
      ..valid.inject(0)
      ..data.validCount.inject(0);
    for (final lane in input.data.lanes.arrayElements) {
      lane
        ..payload.inject(0)
        ..destination.inject(0);
    }
  }
  for (final output in outputs) {
    output.ready.inject(1);
  }
  await clk.nextPosedge;
  reset.inject(0);

  // Round zero routes input 0 to output 0 and input 1 to output 1. Round one
  // concurrently routes each input's second lane to the opposite output.
  final vectors = [
    [(0xa0, 0), (0xa1, 1)],
    [(0xb1, 1), (0xb0, 0)],
  ];
  for (var input = 0; input < 2; input++) {
    inputs[input]
      ..valid.inject(1)
      ..data.validCount.inject(2);
    for (var lane = 0; lane < 2; lane++) {
      inputs[input].data.lanes.arrayElements[lane]
        ..payload.inject(vectors[input][lane].$1)
        ..destination.inject(vectors[input][lane].$2);
    }
  }
  await clk.nextPosedge;
  for (final input in inputs) {
    input.valid.inject(0);
  }

  for (var cycle = 0;
      cycle < 12 &&
          outputs.any((output) => output.valid.value != LogicValue.one);
      cycle++) {
    await clk.nextPosedge;
    await clk.nextNegedge;
  }
  if (!noPrint) {
    for (var output = 0; output < 2; output++) {
      // Intentionally emit simulated payloads for this executable example.
      // ignore: avoid_print
      print('output $output: '
          '${outputs[output].data.lanes.arrayElements.map(
                (word) => word.payload.value.toInt(),
              ).toList()}');
    }
  }
  await Simulator.endSimulation();
}
