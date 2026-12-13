// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// control_cores_icarus_test.dart
// Icarus hierarchy check for protocol-neutral control cores.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('nested neutral control cores compile in Icarus', () async {
    final harness = _ControlCoresIcarusHarness();
    await harness.build();

    final directory = Directory('build/p08_control_cores_icarus');
    if (directory.existsSync()) {
      directory.deleteSync(recursive: true);
    }
    directory.createSync(recursive: true);
    final source = File('${directory.path}/control_cores.sv');
    try {
      source.writeAsStringSync(harness.dumpSystemVerilog());
      final result = Process.runSync('iverilog', [
        '-g2012',
        '-tnull',
        source.path,
      ]);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    } finally {
      directory.deleteSync(recursive: true);
    }
  }, skip: _iverilogUnavailableReason());
}

String? _iverilogUnavailableReason() {
  try {
    final result = Process.runSync('iverilog', const ['-V']);
    return result.exitCode == 0 ? null : 'Icarus Verilog is unavailable.';
  } on ProcessException {
    return 'Icarus Verilog is not installed.';
  }
}

class _ControlCoresIcarusHarness extends Module {
  _ControlCoresIcarusHarness()
      : super(definitionName: 'ControlCoresIcarusHarness') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final issue = addInput('issue', Logic());
    final retireCount = addInput('retireCount', Logic(width: 2), width: 2);
    final requirement0 = addInput('requirement0', Logic(width: 2), width: 2);
    final requirement1 = addInput('requirement1', Logic(width: 2), width: 2);
    final commit = addInput('commit', Logic());
    final return0 = addInput('return0', Logic(width: 2), width: 2);
    final return1 = addInput('return1', Logic(width: 2), width: 2);

    final window = InFlightWindowCore(
      clk: clk,
      reset: reset,
      issue: issue,
      retireCount: retireCount,
      maximumInFlight: 4,
    );
    final credits = MultiPoolCreditAdmissionController(
      clk: clk,
      reset: reset,
      requirements: [requirement0, requirement1],
      commit: commit,
      creditReturnCounts: [return0, return1],
      maximumCredits: const [2, 4],
      initialCredits: const [2, 4],
      sameCyclePolicy: CreditSameCyclePolicy.atomicNet,
    );

    addOutput('occupancy', width: window.occupancy.width) <= window.occupancy;
    addOutput('canAccept') <= window.canAccept;
    addOutput('canCommit') <= credits.canCommit;
    addOutput('credit0', width: credits.credits.elementWidth) <=
        credits.credits.arrayElements[0];
    addOutput('credit1', width: credits.credits.elementWidth) <=
        credits.credits.arrayElements[1];
  }
}
