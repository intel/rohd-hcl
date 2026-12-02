// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// mixed_protocol_fifo_example.dart
// Demonstration of mixed protocol FIFO.
//
// 2026 October 10
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Checked transfer summary from the mixed straight-path example.
class MixedProtocolFifoSummary {
  /// Payload transferred from Credit to ReadyValid.
  final int creditToReadyPayload;

  /// Payload transferred from ReadyValid to Credit.
  final int readyToCreditPayload;

  /// Whether the credited source received its exact release.
  final bool sourceCreditReturned;

  /// Creates a checked summary.
  const MixedProtocolFifoSummary({
    required this.creditToReadyPayload,
    required this.readyToCreditPayload,
    required this.sourceCreditReturned,
  });
}

/// Runs both mixed straight paths and validates actual transfers.
Future<MixedProtocolFifoSummary> runMixedProtocolFifoExample({
  bool noPrint = false,
}) async {
  await Simulator.reset();
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final creditIn = CreditInterface<Logic>(
    Logic(name: 'credit_in_data', width: 8),
    contract: const CreditContract(initialCredits: 2, maximumCredits: 2),
  );
  final readyOut = ReadyAndValidInterface<Logic>(
    Logic(name: 'ready_out_data', width: 8),
  );
  final creditToReady = CreditToReadyValidAdapter<Logic>(
    clk: clk,
    reset: reset,
    upstream: creditIn,
    downstream: readyOut,
    depth: 2,
  );
  final readyIn = ReadyAndValidInterface<Logic>(
    Logic(name: 'ready_in_data', width: 8),
  );
  final creditOut = CreditInterface<Logic>(
    Logic(name: 'credit_out_data', width: 8),
    contract: const CreditContract(initialCredits: 0, maximumCredits: 1),
  );
  final readyToCredit = ReadyValidToCreditAdapter<Logic>(
    clk: clk,
    reset: reset,
    upstream: readyIn,
    downstream: creditOut,
    depth: 2,
  );
  await creditToReady.build();
  await readyToCredit.build();
  unawaited(Simulator.run());
  reset.inject(1);
  creditIn.valid.inject(0);
  readyOut.ready.inject(0);
  readyIn.valid.inject(0);
  creditOut.creditReturn.inject(0);
  await clk.nextPosedge;
  reset.inject(0);
  creditIn.valid.inject(1);
  creditIn.data.inject(0x11);
  readyIn.valid.inject(1);
  readyIn.data.inject(0x22);
  await clk.nextPosedge;
  creditIn.valid.inject(0);
  readyIn.valid.inject(0);
  readyOut.ready.inject(1);
  creditOut.creditReturn.inject(1);
  await Simulator.tick();
  final creditToReadyTransfer = readyOut.valid.value == LogicValue.one &&
      readyOut.ready.value == LogicValue.one;
  final readyToCreditTransfer = creditOut.valid.value == LogicValue.one;
  final sourceCreditReturned = creditIn.creditReturn.value == LogicValue.one;
  if (!creditToReadyTransfer ||
      !readyToCreditTransfer ||
      !sourceCreditReturned) {
    throw StateError('Expected mixed FIFO transfers did not occur.');
  }
  final summary = MixedProtocolFifoSummary(
    creditToReadyPayload: readyOut.data.value.toInt(),
    readyToCreditPayload: creditOut.data.value.toInt(),
    sourceCreditReturned: sourceCreditReturned,
  );
  if (summary.creditToReadyPayload != 0x11 ||
      summary.readyToCreditPayload != 0x22) {
    throw StateError('Mixed FIFO payload ordering changed.');
  }
  if (!noPrint) {
    stdout.writeln('Credit→RV: 0x11, RV→Credit: 0x22');
  }
  await Simulator.endSimulation();
  return summary;
}

/// Runs the mixed straight-path example.
Future<void> main({bool noPrint = false}) async {
  await runMixedProtocolFifoExample(noPrint: noPrint);
}
