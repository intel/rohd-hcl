// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_composition_icarus_test.dart
// RTL comparison for contract-derived credited transport composition.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _ContractFifoHarness extends Module {
  _ContractFifoHarness()
      : super(definitionName: 'ContractDerivedCreditFifoHarness') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final upstream = CreditInterface<Logic>(
      Logic(name: 'payload', width: 8),
      contract: const CreditContract(initialCredits: 1, maximumCredits: 1),
    );
    upstream.valid <= addInput('inputValid', Logic());
    upstream.data <= addInput('inputData', Logic(width: 8), width: 8);
    final downstream = CreditInterface<Logic>(
      Logic(name: 'payload', width: 8),
      contract: const CreditContract(initialCredits: 0, maximumCredits: 1),
    );
    downstream.creditReturn <= addInput('outputReturn', Logic());
    final fifo = CreditFifo<Logic>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      depth: 1,
    );
    addOutput('inputReturn') <= upstream.creditReturn;
    addOutput('outputValid') <= downstream.valid;
    addOutput('outputData', width: 8) <= downstream.data;
    addOutput('overflow') <= fifo.overflow;
  }
}

class _CreditMuxHarness extends Module {
  _CreditMuxHarness() : super(definitionName: 'CreditRoundRobinMuxHarness') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final upstreams = [
      for (var index = 0; index < 2; index++)
        CreditInterface<Logic>(
          Logic(name: 'payload', width: 8),
          contract: const CreditContract(initialCredits: 1, maximumCredits: 1),
        ),
    ];
    for (var index = 0; index < upstreams.length; index++) {
      upstreams[index].valid <= addInput('input${index}Valid', Logic());
      upstreams[index].data <=
          addInput('input${index}Data', Logic(width: 8), width: 8);
    }
    final downstream = CreditInterface<Logic>(
      Logic(name: 'payload', width: 8),
      contract: const CreditContract(initialCredits: 0, maximumCredits: 1),
    );
    downstream.creditReturn <= addInput('outputReturn', Logic());
    final mux = CreditRoundRobinMux<Logic>(
      clk: clk,
      reset: reset,
      upstreams: upstreams,
      downstream: downstream,
    );
    for (var index = 0; index < upstreams.length; index++) {
      addOutput('input${index}Return') <= upstreams[index].creditReturn;
    }
    addOutput('outputValid') <= downstream.valid;
    addOutput('outputData', width: 8) <= downstream.data;
    addOutput('grant', width: 2) <= mux.grant;
  }
}

class _CreditForkHarness extends Module {
  _CreditForkHarness() : super(definitionName: 'CreditSelectiveForkHarness') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final upstream = CreditInterface<Logic>(
      Logic(name: 'payload', width: 8),
      contract: const CreditContract(initialCredits: 1, maximumCredits: 1),
    );
    upstream.valid <= addInput('inputValid', Logic());
    upstream.data <= addInput('inputData', Logic(width: 8), width: 8);
    final selection = addInput('selection', Logic(width: 2), width: 2);
    final downstreams = [
      for (var index = 0; index < 2; index++)
        CreditInterface<Logic>(
          Logic(name: 'payload', width: 8),
          contract: const CreditContract(initialCredits: 0, maximumCredits: 1),
        ),
    ];
    for (var index = 0; index < downstreams.length; index++) {
      downstreams[index].creditReturn <=
          addInput('output${index}Return', Logic());
    }
    final fork = CreditSelectiveFork<Logic>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstreams: downstreams,
      selection: selection,
    );
    addOutput('inputReturn') <= upstream.creditReturn;
    for (var index = 0; index < downstreams.length; index++) {
      addOutput('output${index}Valid') <= downstreams[index].valid;
      addOutput('output${index}Data', width: 8) <= downstreams[index].data;
    }
    addOutput('emitted', width: 2) <= fork.emitted;
  }
}

void main() {
  tearDown(Simulator.reset);

  test('nested credited composition generates Icarus-compatible RTL', () async {
    final modules = <Module>[
      _ContractFifoHarness(),
      _CreditMuxHarness(),
      _CreditForkHarness(),
    ];
    final directory = Directory('build/credit_composition_icarus');
    if (directory.existsSync()) {
      directory.deleteSync(recursive: true);
    }
    directory.createSync(recursive: true);
    try {
      for (final (index, module) in modules.indexed) {
        await module.build();
        final systemVerilog = module.dumpSystemVerilog();
        expect(systemVerilog, isNotEmpty);
        final source = File('${directory.path}/composition_$index.sv')
          ..writeAsStringSync(systemVerilog);
        final result = Process.runSync('iverilog', [
          '-g2012',
          '-tnull',
          source.path,
        ]);
        expect(
          result.exitCode,
          0,
          reason: '${result.stdout}\n${result.stderr}',
        );
      }
    } finally {
      directory.deleteSync(recursive: true);
    }
  }, skip: _iverilogUnavailableReason());

  test('contract-derived FIFO matches generated RTL', () async {
    final harness = _ContractFifoHarness();
    await harness.build();
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'inputValid': 0,
        'inputData': 0,
        'outputReturn': 0,
      }, {}),
      Vector({
        'clk': 1,
        'reset': 1,
        'inputValid': 0,
        'inputData': 0,
        'outputReturn': 0,
      }, {}),
      Vector(
        {
          'clk': 0,
          'reset': 0,
          'inputValid': 1,
          'inputData': 0x11,
          'outputReturn': 0,
        },
        {'outputValid': 0, 'overflow': 0},
      ),
      Vector({
        'clk': 1,
        'reset': 0,
        'inputValid': 1,
        'inputData': 0x11,
        'outputReturn': 0,
      }, {}),
      Vector(
        {
          'clk': 0,
          'reset': 0,
          'inputValid': 0,
          'inputData': 0,
          'outputReturn': 1,
        },
        {'inputReturn': 1, 'outputValid': 1, 'outputData': 0x11},
      ),
      Vector({
        'clk': 1,
        'reset': 0,
        'inputValid': 0,
        'inputData': 0,
        'outputReturn': 1,
      }, {}),
      Vector(
        {
          'clk': 0,
          'reset': 0,
          'inputValid': 0,
          'inputData': 0,
          'outputReturn': 0,
        },
        {'inputReturn': 0, 'outputValid': 0},
      ),
    ];
    await SimCompare.checkFunctionalVector(harness, vectors);
    SimCompare.checkIverilogVector(harness, vectors);
  }, skip: _iverilogUnavailableReason());

  test('credited round-robin mux matches generated RTL', () async {
    final harness = _CreditMuxHarness();
    await harness.build();
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'input0Valid': 0,
        'input0Data': 0,
        'input1Valid': 0,
        'input1Data': 0,
        'outputReturn': 0,
      }, {}),
      Vector({
        'clk': 1,
        'reset': 1,
        'input0Valid': 0,
        'input0Data': 0,
        'input1Valid': 0,
        'input1Data': 0,
        'outputReturn': 0,
      }, {}),
      Vector(
        {
          'clk': 0,
          'reset': 0,
          'input0Valid': 1,
          'input0Data': 0x21,
          'input1Valid': 1,
          'input1Data': 0x22,
          'outputReturn': 0,
        },
        {'outputValid': 0},
      ),
      Vector({
        'clk': 1,
        'reset': 0,
        'input0Valid': 1,
        'input0Data': 0x21,
        'input1Valid': 1,
        'input1Data': 0x22,
        'outputReturn': 0,
      }, {}),
      Vector(
        {
          'clk': 0,
          'reset': 0,
          'input0Valid': 0,
          'input0Data': 0,
          'input1Valid': 0,
          'input1Data': 0,
          'outputReturn': 1,
        },
        {
          'input0Return': 1,
          'input1Return': 0,
          'outputValid': 1,
          'outputData': 0x21,
          'grant': 1,
        },
      ),
      Vector({
        'clk': 1,
        'reset': 0,
        'input0Valid': 0,
        'input0Data': 0,
        'input1Valid': 0,
        'input1Data': 0,
        'outputReturn': 1,
      }, {}),
      Vector(
        {
          'clk': 0,
          'reset': 0,
          'input0Valid': 0,
          'input0Data': 0,
          'input1Valid': 0,
          'input1Data': 0,
          'outputReturn': 1,
        },
        {
          'input0Return': 0,
          'input1Return': 1,
          'outputValid': 1,
          'outputData': 0x22,
          'grant': 2,
        },
      ),
    ];
    await SimCompare.checkFunctionalVector(harness, vectors);
    SimCompare.checkIverilogVector(harness, vectors);
  }, skip: _iverilogUnavailableReason());

  test('credited selective fork matches generated RTL', () async {
    final harness = _CreditForkHarness();
    await harness.build();
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'inputValid': 0,
        'inputData': 0,
        'selection': 0,
        'output0Return': 0,
        'output1Return': 0,
      }, {}),
      Vector({
        'clk': 1,
        'reset': 1,
        'inputValid': 0,
        'inputData': 0,
        'selection': 0,
        'output0Return': 0,
        'output1Return': 0,
      }, {}),
      Vector(
        {
          'clk': 0,
          'reset': 0,
          'inputValid': 1,
          'inputData': 0x31,
          'selection': 3,
          'output0Return': 0,
          'output1Return': 0,
        },
        {'inputReturn': 0, 'emitted': 0},
      ),
      Vector({
        'clk': 1,
        'reset': 0,
        'inputValid': 1,
        'inputData': 0x31,
        'selection': 3,
        'output0Return': 0,
        'output1Return': 0,
      }, {}),
      Vector(
        {
          'clk': 0,
          'reset': 0,
          'inputValid': 0,
          'inputData': 0,
          'selection': 0,
          'output0Return': 1,
          'output1Return': 0,
        },
        {
          'inputReturn': 0,
          'output0Valid': 1,
          'output0Data': 0x31,
          'output1Valid': 0,
          'emitted': 1,
        },
      ),
      Vector({
        'clk': 1,
        'reset': 0,
        'inputValid': 0,
        'inputData': 0,
        'selection': 0,
        'output0Return': 1,
        'output1Return': 0,
      }, {}),
      Vector(
        {
          'clk': 0,
          'reset': 0,
          'inputValid': 1,
          'inputData': 0x32,
          'selection': 1,
          'output0Return': 0,
          'output1Return': 1,
        },
        {
          'inputReturn': 1,
          'output0Valid': 0,
          'output1Valid': 1,
          'output1Data': 0x31,
          'emitted': 2,
        },
      ),
      Vector({
        'clk': 1,
        'reset': 0,
        'inputValid': 1,
        'inputData': 0x32,
        'selection': 1,
        'output0Return': 0,
        'output1Return': 1,
      }, {}),
      Vector(
        {
          'clk': 0,
          'reset': 0,
          'inputValid': 1,
          'inputData': 0x33,
          'selection': 0,
          'output0Return': 1,
          'output1Return': 0,
        },
        {
          'inputReturn': 1,
          'output0Valid': 1,
          'output0Data': 0x32,
          'output1Valid': 0,
          'emitted': 1,
        },
      ),
      Vector({
        'clk': 1,
        'reset': 0,
        'inputValid': 1,
        'inputData': 0x33,
        'selection': 0,
        'output0Return': 1,
        'output1Return': 0,
      }, {}),
      Vector(
        {
          'clk': 0,
          'reset': 0,
          'inputValid': 0,
          'inputData': 0,
          'selection': 0,
          'output0Return': 0,
          'output1Return': 0,
        },
        {'inputReturn': 1, 'output0Valid': 0, 'output1Valid': 0, 'emitted': 0},
      ),
      Vector({
        'clk': 1,
        'reset': 0,
        'inputValid': 0,
        'inputData': 0,
        'selection': 0,
        'output0Return': 0,
        'output1Return': 0,
      }, {}),
      Vector(
        {
          'clk': 0,
          'reset': 0,
          'inputValid': 0,
          'inputData': 0,
          'selection': 0,
          'output0Return': 0,
          'output1Return': 0,
        },
        {'inputReturn': 0, 'emitted': 0},
      ),
    ];
    await SimCompare.checkFunctionalVector(harness, vectors);
    SimCompare.checkIverilogVector(harness, vectors);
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
