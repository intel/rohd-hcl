// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// deserialization_transport_matrix_example.dart
// Demonstration of deserialization transport matrix.
//
// 2026 October 11
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Checked result from the credited-ingress ReadyValid-egress deserializer.
class DeserializationTransportSummary {
  /// Collected output-frame elements.
  final List<int> elements;

  /// Whether at least one input-buffer slot release returned a credit.
  final bool inputCreditReturned;

  /// Creates a checked deserializer example result.
  const DeserializationTransportSummary({
    required this.elements,
    required this.inputCreditReturned,
  });
}

/// Runs a Credit-to-ReadyValid deserialization transport-matrix path.
Future<DeserializationTransportSummary>
    runDeserializationTransportMatrixExample({bool noPrint = false}) async {
  await Simulator.reset();
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final upstream = CreditInterface<Logic>(
    Logic(name: 'element_input', width: 8),
    contract: const CreditContract(initialCredits: 2, maximumCredits: 2),
  );
  final downstream = ReadyAndValidInterface<TypedLogicArray<Logic, LogicValue>>(
    TypedLogicArray<Logic, LogicValue>(
      [2],
      ({name}) => Logic(name: name, width: 8),
      name: 'wide_output',
    ),
  );
  final deserializer = CreditToReadyValidDeserializer<Logic>(
    clk: clk,
    reset: reset,
    upstream: upstream,
    downstream: downstream,
    length: 2,
    inputBufferDepth: 2,
  );
  await deserializer.build();
  unawaited(Simulator.run());
  reset.inject(1);
  upstream.valid.inject(0);
  downstream.ready.inject(0);
  await clk.nextPosedge;
  reset.inject(0);

  var inputCreditReturned = false;
  for (final value in [0x41, 0x42]) {
    upstream.data.inject(value);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    await Simulator.tick();
    inputCreditReturned |= upstream.creditReturn.value == LogicValue.one;
    await clk.nextPosedge;
  }
  if (downstream.valid.value != LogicValue.one) {
    throw StateError(
        'A completed frame was not retained for ReadyValid egress.');
  }
  final elements = downstream.data.arrayElements
      .map((element) => element.value.toInt())
      .toList(growable: false);
  if (elements[0] != 0x41 || elements[1] != 0x42) {
    throw StateError('The deserialized frame did not preserve input order.');
  }
  await clk.nextPosedge;
  if (downstream.valid.value != LogicValue.one ||
      downstream.data.arrayElements[0].value.toInt() != 0x41) {
    throw StateError(
        'The completed ReadyValid frame was not stable while stalled.');
  }
  downstream.ready.inject(1);
  await clk.nextPosedge;
  if (deserializer.outputOccupied.value != LogicValue.zero) {
    throw StateError('The completed frame did not release after acceptance.');
  }
  if (!inputCreditReturned) {
    throw StateError('No released input FIFO slot returned its source credit.');
  }
  if (!noPrint) {
    stdout.writeln('Credit→RV deserializer collected 0x41, 0x42.');
  }
  await Simulator.endSimulation();
  return DeserializationTransportSummary(
    elements: elements,
    inputCreditReturned: inputCreditReturned,
  );
}

/// Runs the deserialization transport-matrix example.
Future<void> main({bool noPrint = false}) async {
  await runDeserializationTransportMatrixExample(noPrint: noPrint);
}
