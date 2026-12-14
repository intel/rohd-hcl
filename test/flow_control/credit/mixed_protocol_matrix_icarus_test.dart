// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// mixed_protocol_matrix_icarus_test.dart
// Tests for mixed protocol matrix Icarus.
//
// 2026 October 10
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../environment/icarus_test_utils.dart';

class _MixedMatrixHarness extends Module {
  _MixedMatrixHarness() : super(definitionName: 'MixedProtocolMatrixHarness') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());

    final straightRv = ReadyAndValidInterface<Logic>(
      Logic(name: 'payload', width: 8),
    );
    straightRv.valid <= addInput('straightRvValid', Logic());
    straightRv.data <= addInput('straightRvData', Logic(width: 8), width: 8);
    final straightCredit = CreditInterface<Logic>(
      Logic(name: 'payload', width: 8),
      contract: const CreditContract(initialCredits: 0, maximumCredits: 1),
    );
    straightCredit.creditReturn <= addInput('straightCreditReturn', Logic());
    ReadyValidToCreditAdapter<Logic>(
      clk: clk,
      reset: reset,
      upstream: straightRv,
      downstream: straightCredit,
      depth: 1,
    );
    addOutput('straightRvReady') <= straightRv.ready;
    addOutput('straightCreditValid') <= straightCredit.valid;
    addOutput('straightCreditData', width: 8) <= straightCredit.data;

    final creditMuxIn = CreditInterface<Logic>(
      Logic(name: 'payload', width: 8),
      contract: const CreditContract(initialCredits: 1, maximumCredits: 1),
    );
    creditMuxIn.valid <= addInput('creditMuxValid', Logic());
    creditMuxIn.data <= addInput('creditMuxData', Logic(width: 8), width: 8);
    final readyMuxOut = ReadyAndValidInterface<Logic>(
      Logic(name: 'payload', width: 8),
    );
    readyMuxOut.ready <= addInput('readyMuxReady', Logic());
    CreditToReadyValidRoundRobinMux<Logic>(
      clk: clk,
      reset: reset,
      upstreams: [creditMuxIn],
      downstream: readyMuxOut,
    );
    addOutput('creditMuxReturn') <= creditMuxIn.creditReturn;
    addOutput('readyMuxValid') <= readyMuxOut.valid;
    addOutput('readyMuxData', width: 8) <= readyMuxOut.data;

    final readyMuxIn = ReadyAndValidInterface<Logic>(
      Logic(name: 'payload', width: 8),
    );
    readyMuxIn.valid <= addInput('readyMuxValidIn', Logic());
    readyMuxIn.data <= addInput('readyMuxDataIn', Logic(width: 8), width: 8);
    final creditMuxOut = CreditInterface<Logic>(
      Logic(name: 'payload', width: 8),
      contract: const CreditContract(initialCredits: 0, maximumCredits: 1),
    );
    creditMuxOut.creditReturn <= addInput('creditMuxReturnIn', Logic());
    ReadyValidToCreditRoundRobinMux<Logic>(
      clk: clk,
      reset: reset,
      upstreams: [readyMuxIn],
      downstream: creditMuxOut,
    );
    addOutput('readyMuxReadyIn') <= readyMuxIn.ready;
    addOutput('creditMuxValidOut') <= creditMuxOut.valid;
    addOutput('creditMuxDataOut', width: 8) <= creditMuxOut.data;

    final forkSelection = addInput('forkSelection', Logic());
    final creditForkIn = CreditInterface<Logic>(
      Logic(name: 'payload', width: 8),
      contract: const CreditContract(initialCredits: 1, maximumCredits: 1),
    );
    creditForkIn.valid <= addInput('creditForkValid', Logic());
    creditForkIn.data <= addInput('creditForkData', Logic(width: 8), width: 8);
    final readyForkOut = ReadyAndValidInterface<Logic>(
      Logic(name: 'payload', width: 8),
    );
    readyForkOut.ready <= addInput('readyForkReady', Logic());
    CreditToReadyValidSelectiveFork<Logic>(
      clk: clk,
      reset: reset,
      upstream: creditForkIn,
      downstreams: [readyForkOut],
      selection: forkSelection,
    );
    addOutput('creditForkReturn') <= creditForkIn.creditReturn;
    addOutput('readyForkValid') <= readyForkOut.valid;
    addOutput('readyForkData', width: 8) <= readyForkOut.data;

    final readyForkIn = ReadyAndValidInterface<Logic>(
      Logic(name: 'payload', width: 8),
    );
    readyForkIn.valid <= addInput('readyForkValidIn', Logic());
    readyForkIn.data <= addInput('readyForkDataIn', Logic(width: 8), width: 8);
    final creditForkOut = CreditInterface<Logic>(
      Logic(name: 'payload', width: 8),
      contract: const CreditContract(initialCredits: 0, maximumCredits: 1),
    );
    creditForkOut.creditReturn <= addInput('creditForkReturnIn', Logic());
    ReadyValidToCreditSelectiveFork<Logic>(
      clk: clk,
      reset: reset,
      upstream: readyForkIn,
      downstreams: [creditForkOut],
      selection: forkSelection,
    );
    addOutput('readyForkReadyIn') <= readyForkIn.ready;
    addOutput('creditForkValidOut') <= creditForkOut.valid;
    addOutput('creditForkDataOut', width: 8) <= creditForkOut.data;
  }
}

void main() {
  tearDown(Simulator.reset);

  test('all mixed cells match generated RTL', () async {
    final harness = _MixedMatrixHarness();
    await harness.build();
    final zeroInputs = <String, dynamic>{
      'straightRvValid': 0,
      'straightRvData': 0,
      'straightCreditReturn': 0,
      'creditMuxValid': 0,
      'creditMuxData': 0,
      'readyMuxReady': 0,
      'readyMuxValidIn': 0,
      'readyMuxDataIn': 0,
      'creditMuxReturnIn': 0,
      'forkSelection': 0,
      'creditForkValid': 0,
      'creditForkData': 0,
      'readyForkReady': 0,
      'readyForkValidIn': 0,
      'readyForkDataIn': 0,
      'creditForkReturnIn': 0,
    };
    final offered = <String, dynamic>{
      ...zeroInputs,
      'straightRvValid': 1,
      'straightRvData': 0x11,
      'creditMuxValid': 1,
      'creditMuxData': 0x21,
      'readyMuxValidIn': 1,
      'readyMuxDataIn': 0x31,
      'forkSelection': 1,
      'creditForkValid': 1,
      'creditForkData': 0x41,
      'readyForkValidIn': 1,
      'readyForkDataIn': 0x51,
    };
    final released = <String, dynamic>{
      ...zeroInputs,
      'straightCreditReturn': 1,
      'readyMuxReady': 1,
      'readyMuxValidIn': 1,
      'readyMuxDataIn': 0x31,
      'creditMuxReturnIn': 1,
      'forkSelection': 1,
      'readyForkReady': 1,
      'creditForkReturnIn': 1,
    };
    final vectors = [
      Vector({'clk': 0, 'reset': 1, ...zeroInputs}, {}),
      Vector({'clk': 1, 'reset': 1, ...zeroInputs}, {}),
      Vector({'clk': 0, 'reset': 0, ...offered}, {}),
      Vector({'clk': 1, 'reset': 0, ...offered}, {}),
      Vector(
        {'clk': 0, 'reset': 0, ...released},
        {
          'straightCreditValid': 1,
          'straightCreditData': 0x11,
          'readyMuxValid': 1,
          'readyMuxData': 0x21,
          'creditMuxValidOut': 1,
          'creditMuxDataOut': 0x31,
          'readyForkValid': 1,
          'readyForkData': 0x41,
          'creditForkValidOut': 1,
          'creditForkDataOut': 0x51,
        },
      ),
    ];
    await SimCompare.checkFunctionalVector(harness, vectors);
    checkIverilogVector(harness, vectors);

    final directory = Directory('build/mixed_protocol_matrix_icarus');
    if (directory.existsSync()) {
      directory.deleteSync(recursive: true);
    }
    directory.createSync(recursive: true);
    try {
      final source = File('${directory.path}/mixed_matrix.sv')
        ..writeAsStringSync(harness.dumpSystemVerilog());
      if (!canRunIcarus(buildOnly: true)) {
        return;
      }
      final result = Process.runSync('iverilog', [
        '-g2012',
        '-tnull',
        source.path,
      ]);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    } finally {
      directory.deleteSync(recursive: true);
    }
  });
}
