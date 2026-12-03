// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// serialization_transport_matrix_example.dart
// Demonstration of serialization transport matrix.
//
// 2026 October 11
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Checked result from the credited-ingress ReadyValid-egress serializer path.
class SerializationTransportSummary {
  /// Serialized elements in transfer order.
  final List<int> elements;

  /// Whether the retained wide-frame credit returned after final emission.
  final bool frameCreditReturned;

  /// Creates a checked serializer example result.
  const SerializationTransportSummary({
    required this.elements,
    required this.frameCreditReturned,
  });
}

/// Runs a Credit-to-ReadyValid serialization transport-matrix path.
Future<SerializationTransportSummary> runSerializationTransportMatrixExample({
  bool noPrint = false,
}) async {
  await Simulator.reset();
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final upstream = CreditInterface<TypedLogicArray<Logic, LogicValue>>(
    TypedLogicArray<Logic, LogicValue>(
      [2],
      ({name}) => Logic(name: name, width: 8),
      name: 'wide_input',
    ),
    contract: const CreditContract(initialCredits: 1, maximumCredits: 1),
  );
  final downstream = ReadyAndValidInterface<Logic>(
    Logic(name: 'element_output', width: 8),
  );
  final serializer = CreditToReadyValidSerializer<Logic>(
    clk: clk,
    reset: reset,
    upstream: upstream,
    downstream: downstream,
  );
  await serializer.build();
  unawaited(Simulator.run());
  reset.inject(1);
  upstream.valid.inject(0);
  downstream.ready.inject(0);
  await clk.nextPosedge;
  reset.inject(0);

  upstream.data.arrayElements[0].inject(0x31);
  upstream.data.arrayElements[1].inject(0x32);
  upstream.valid.inject(1);
  await clk.nextPosedge;
  upstream.valid.inject(0);
  if (downstream.valid.value != LogicValue.one ||
      downstream.data.value != LogicValue.ofInt(0x31, 8)) {
    throw StateError('The first serialized element was not retained.');
  }

  final elements = <int>[];
  downstream.ready.inject(1);
  await Simulator.tick();
  if (downstream.valid.value != LogicValue.one) {
    throw StateError('The first ReadyValid transfer was not offered.');
  }
  elements.add(downstream.data.value.toInt());
  await clk.nextPosedge;
  await Simulator.tick();
  if (downstream.valid.value != LogicValue.one ||
      downstream.data.value != LogicValue.ofInt(0x32, 8)) {
    throw StateError('The second serialized element was lost or reordered.');
  }
  elements.add(downstream.data.value.toInt());
  final frameCreditReturned = upstream.creditReturn.value == LogicValue.one;
  if (!frameCreditReturned) {
    throw StateError(
        'The input frame credit did not return on final emission.');
  }
  for (var edge = 0;
      edge < 2 && serializer.active.value != LogicValue.zero;
      edge++) {
    await clk.nextPosedge;
  }
  await Simulator.tick();
  downstream.ready.inject(0);
  if (serializer.active.value != LogicValue.zero ||
      elements[0] != 0x31 ||
      elements[1] != 0x32) {
    throw StateError(
      'The serialization transport path did not finish in order '
      '(active=${serializer.active.value}, elements=$elements).',
    );
  }
  if (!noPrint) {
    stdout.writeln('Credit→RV serializer emitted 0x31, 0x32.');
  }
  await Simulator.endSimulation();
  return SerializationTransportSummary(
    elements: elements,
    frameCreditReturned: frameCreditReturned,
  );
}

/// Runs the serialization transport-matrix example.
Future<void> main({bool noPrint = false}) async {
  await runSerializationTransportMatrixExample(noPrint: noPrint);
}
