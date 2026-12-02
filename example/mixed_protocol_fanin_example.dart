// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// mixed_protocol_fanin_example.dart
// Demonstration of mixed protocol fanin.
//
// 2026 October 10
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Checked transfer summary from the mixed fan-in example.
class MixedProtocolFaninSummary {
  /// First Credit-to-ReadyValid payload.
  final int creditToReadyPayload;

  /// First ReadyValid-to-Credit payload.
  final int readyToCreditPayload;

  /// Source receiving the Credit-to-ReadyValid release.
  final int returnedSource;

  /// Creates a checked summary.
  const MixedProtocolFaninSummary({
    required this.creditToReadyPayload,
    required this.readyToCreditPayload,
    required this.returnedSource,
  });
}

/// Runs both mixed round-robin paths and validates accepted transfers.
Future<MixedProtocolFaninSummary> runMixedProtocolFaninExample({
  bool noPrint = false,
}) async {
  await Simulator.reset();
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final creditInputs = List.generate(
    2,
    (index) => CreditInterface<Logic>(
      Logic(name: 'credit_input_$index', width: 8),
      contract: const CreditContract(initialCredits: 1, maximumCredits: 1),
    ),
  );
  final readyOutput = ReadyAndValidInterface<Logic>(
    Logic(name: 'ready_output', width: 8),
  );
  final creditToReady = CreditToReadyValidRoundRobinMux<Logic>(
    clk: clk,
    reset: reset,
    upstreams: creditInputs,
    downstream: readyOutput,
  );
  final readyInputs = List.generate(
    2,
    (index) => ValidThenReadyInterface<Logic>(
      Logic(name: 'ready_input_$index', width: 8),
    ),
  );
  final creditOutput = CreditInterface<Logic>(
    Logic(name: 'credit_output', width: 8),
    contract: const CreditContract(initialCredits: 0, maximumCredits: 1),
  );
  final readyToCredit = ReadyValidToCreditRoundRobinMux<Logic>(
    clk: clk,
    reset: reset,
    upstreams: readyInputs,
    downstream: creditOutput,
  );
  await creditToReady.build();
  await readyToCredit.build();
  unawaited(Simulator.run());
  reset.inject(1);
  readyOutput.ready.inject(0);
  creditOutput.creditReturn.inject(0);
  for (var index = 0; index < 2; index++) {
    creditInputs[index].valid.inject(0);
    readyInputs[index].valid.inject(0);
  }
  await clk.nextPosedge;
  reset.inject(0);
  for (var index = 0; index < 2; index++) {
    creditInputs[index].valid.inject(1);
    creditInputs[index].data.inject(0x30 + index);
    readyInputs[index].valid.inject(1);
    readyInputs[index].data.inject(0x40 + index);
  }
  await clk.nextPosedge;
  for (final input in creditInputs) {
    input.valid.inject(0);
  }
  readyOutput.ready.inject(1);
  creditOutput.creditReturn.inject(1);
  await Simulator.tick();
  final returned = [
    for (final input in creditInputs)
      input.creditReturn.value == LogicValue.one,
  ];
  final returnedSource = returned.indexOf(true);
  if (readyOutput.valid.value != LogicValue.one ||
      creditOutput.valid.value != LogicValue.one ||
      readyInputs[0].ready.value != LogicValue.one ||
      returned.where((value) => value).length != 1) {
    throw StateError('Mixed fan-in transfer or source attribution failed.');
  }
  final summary = MixedProtocolFaninSummary(
    creditToReadyPayload: readyOutput.data.value.toInt(),
    readyToCreditPayload: creditOutput.data.value.toInt(),
    returnedSource: returnedSource,
  );
  if (summary.creditToReadyPayload != 0x30 ||
      summary.readyToCreditPayload != 0x40 ||
      summary.returnedSource != 0) {
    throw StateError('Mixed fan-in ordering changed.');
  }
  if (!noPrint) {
    stdout.writeln('Credit→RV RR first: 0x30, RV→Credit RR first: 0x40');
  }
  await Simulator.endSimulation();
  return summary;
}

/// Runs the mixed fan-in example.
Future<void> main({bool noPrint = false}) async {
  await runMixedProtocolFaninExample(noPrint: noPrint);
}
