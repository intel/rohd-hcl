// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// mixed_protocol_fanout_example.dart
// Demonstration of mixed protocol fanout.
//
// 2026 October 10
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Checked delivery summary from the mixed fan-out example.
class MixedProtocolFanoutSummary {
  /// Deliveries per Credit-to-ReadyValid destination.
  final List<int> creditToReadyDeliveries;

  /// Deliveries per ReadyValid-to-Credit destination.
  final List<int> readyToCreditDeliveries;

  /// Creates a checked summary.
  const MixedProtocolFanoutSummary({
    required this.creditToReadyDeliveries,
    required this.readyToCreditDeliveries,
  });
}

/// Runs skewed mixed selective forks and validates exactly-once delivery.
Future<MixedProtocolFanoutSummary> runMixedProtocolFanoutExample({
  bool noPrint = false,
}) async {
  await Simulator.reset();
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final selection = Logic(width: 2);
  final creditIn = CreditInterface<Logic>(
    Logic(name: 'credit_in', width: 8),
    contract: const CreditContract(initialCredits: 1, maximumCredits: 1),
  );
  final readyOutputs = List.generate(
    2,
    (index) => ValidThenReadyInterface<Logic>(
      Logic(name: 'ready_output_$index', width: 8),
    ),
  );
  final creditToReady = CreditToReadyValidSelectiveFork<Logic>(
    clk: clk,
    reset: reset,
    upstream: creditIn,
    downstreams: readyOutputs,
    selection: selection,
  );
  final readyIn = ReadyAndValidInterface<Logic>(
    Logic(name: 'ready_in', width: 8),
  );
  final creditOutputs = List.generate(
    2,
    (index) => CreditInterface<Logic>(
      Logic(name: 'credit_output_$index', width: 8),
      contract: const CreditContract(initialCredits: 0, maximumCredits: 1),
    ),
  );
  final readyToCredit = ReadyValidToCreditSelectiveFork<Logic>(
    clk: clk,
    reset: reset,
    upstream: readyIn,
    downstreams: creditOutputs,
    selection: selection,
  );
  await creditToReady.build();
  await readyToCredit.build();
  unawaited(Simulator.run());
  reset.inject(1);
  creditIn.valid.inject(0);
  readyIn.valid.inject(0);
  selection.inject(0);
  for (var index = 0; index < 2; index++) {
    readyOutputs[index].ready.inject(0);
    creditOutputs[index].creditReturn.inject(0);
  }
  await clk.nextPosedge;
  reset.inject(0);
  selection.inject(3);
  creditIn.valid.inject(1);
  creditIn.data.inject(0x51);
  readyIn.valid.inject(1);
  readyIn.data.inject(0x61);
  await clk.nextPosedge;
  creditIn.valid.inject(0);
  readyIn.valid.inject(0);
  final c2r = [0, 0];
  final r2c = [0, 0];
  for (final (readyIndex, creditIndex) in [(0, 1), (1, 0)]) {
    readyOutputs[readyIndex].ready.inject(1);
    creditOutputs[creditIndex].creditReturn.inject(1);
    await Simulator.tick();
    if (readyOutputs[readyIndex].valid.value == LogicValue.one) {
      c2r[readyIndex]++;
      if (readyOutputs[readyIndex].data.value.toInt() != 0x51) {
        throw StateError('Credit→RV fan-out payload changed.');
      }
    }
    if (creditOutputs[creditIndex].valid.value == LogicValue.one) {
      r2c[creditIndex]++;
      if (creditOutputs[creditIndex].data.value.toInt() != 0x61) {
        throw StateError('RV→Credit fan-out payload changed.');
      }
    }
    await clk.nextPosedge;
    readyOutputs[readyIndex].ready.inject(0);
    creditOutputs[creditIndex].creditReturn.inject(0);
  }
  if (c2r.any((count) => count != 1) || r2c.any((count) => count != 1)) {
    throw StateError('Mixed fan-out was not exactly once per destination.');
  }
  final summary = MixedProtocolFanoutSummary(
    creditToReadyDeliveries: List.unmodifiable(c2r),
    readyToCreditDeliveries: List.unmodifiable(r2c),
  );
  if (!noPrint) {
    stdout.writeln('Skewed fan-out delivered once to every destination.');
  }
  await Simulator.endSimulation();
  return summary;
}

/// Runs the mixed fan-out example.
Future<void> main({bool noPrint = false}) async {
  await runMixedProtocolFanoutExample(noPrint: noPrint);
}
