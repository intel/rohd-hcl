// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// protocol_core_functor_icarus_test.dart
// RTL checks for nested protocol-neutral cores and protocol shells.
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

class _ProtocolPilotHarness extends Module {
  _ProtocolPilotHarness()
      : super(definitionName: 'ProtocolPilotHierarchyHarness') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());

    final fifoEnqueue = addInput('fifoEnqueue', Logic());
    final fifoDequeue = addInput('fifoDequeue', Logic());
    final fifoPayload = addInput('fifoPayload', Logic(width: 8), width: 8);
    final fifo =
        FifoCoreFunctor<Logic>(depth: 2, generateOccupancy: true).construct(
      FifoCoreRequest<Logic>(
        clk: clk,
        reset: reset,
        enqueue: fifoEnqueue,
        dequeue: fifoDequeue,
        payload: fifoPayload,
      ),
      name: 'fifo_core',
    );
    addOutput('fifoValid') <= fifo.outputValid;
    addOutput('fifoData', width: 8) <= fifo.output;

    final muxRequests = addInput('muxRequests', Logic(width: 2), width: 2);
    final muxService = addInput('muxService', Logic());
    final muxPayload0 = addInput('muxPayload0', Logic(width: 8), width: 8);
    final muxPayload1 = addInput('muxPayload1', Logic(width: 8), width: 8);
    final mux = PolicyMuxCoreFunctor<Logic>(
      inputCount: 2,
      policy: roundRobinArbitrationPolicy,
    ).construct(
      PolicyMuxCoreRequest<Logic>(
        clk: clk,
        reset: reset,
        payloads: [muxPayload0, muxPayload1],
        requests: muxRequests.elements,
        service: muxService,
      ),
      name: 'policy_mux_core',
    );
    addOutput('muxGrant', width: 2) <= mux.grant;
    addOutput('muxData', width: 8) <= mux.selectedData;

    final forkPayload = addInput('forkPayload', Logic(width: 8), width: 8);
    final forkSelection = addInput('forkSelection', Logic(width: 2), width: 2);
    final forkLoad = addInput('forkLoad', Logic());
    final forkAdvance = addInput('forkAdvance', Logic(width: 2), width: 2);
    final fork = SelectiveForkCoreFunctor<Logic>(outputCount: 2).construct(
      SelectiveForkCoreRequest<Logic>(
        clk: clk,
        reset: reset,
        payload: forkPayload,
        selection: forkSelection,
        load: forkLoad,
        advance: forkAdvance,
      ),
      name: 'selective_fork_core',
    );
    addOutput('forkValidMask', width: 2) <= fork.outputValidMask;
    addOutput('forkData', width: 8) <= fork.retainedPayload;

    final creditUpstream = CreditInterface<Logic>(
      Logic(name: 'payload', width: 8),
    );
    creditUpstream.valid <= addInput('creditUpValid', Logic());
    creditUpstream.data <= addInput('creditUpData', Logic(width: 8), width: 8);
    final creditDownstream = CreditInterface<Logic>(
      Logic(name: 'payload', width: 8),
    );
    creditDownstream.creditReturn <= addInput('creditDownReturn', Logic());
    final creditFifo = CreditFifo<Logic>(
      clk: clk,
      reset: reset,
      upstream: creditUpstream,
      downstream: creditDownstream,
      depth: 2,
      initialDownstreamCredits: 1,
    );
    addOutput('creditUpReturn') <= creditUpstream.creditReturn;
    addOutput('creditDownValid') <= creditDownstream.valid;
    addOutput('creditDownData', width: 8) <= creditDownstream.data;
    addOutput('creditOverflow') <= creditFifo.overflow;
  }
}

class _FifoSimCompareHarness extends Module {
  _FifoSimCompareHarness()
      : super(definitionName: 'FifoFunctorSimCompareHarness') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final enqueue = addInput('enqueue', Logic());
    final dequeue = addInput('dequeue', Logic());
    final payload = addInput('payload', Logic(width: 8), width: 8);
    final fifo = FifoCoreFunctor<Logic>(depth: 1).construct(
      FifoCoreRequest<Logic>(
        clk: clk,
        reset: reset,
        enqueue: enqueue,
        dequeue: dequeue,
        payload: payload,
      ),
      name: 'fifo_core',
    );
    addOutput('canEnqueue') <= fifo.canEnqueue;
    addOutput('valid') <= fifo.outputValid;
    addOutput('data', width: 8) <= fifo.output;
    addOutput('full') <= fifo.full;
    addOutput('slotReleased') <= fifo.slotReleased;
  }
}

class _CreditFifoAtomicSimCompareHarness extends Module {
  _CreditFifoAtomicSimCompareHarness()
      : super(definitionName: 'CreditFifoAtomicSimCompareHarness') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final upstream = CreditInterface<Logic>(Logic(name: 'payload', width: 8));
    upstream.valid <= addInput('upValid', Logic());
    upstream.data <= addInput('upData', Logic(width: 8), width: 8);
    final downstream = CreditInterface<Logic>(Logic(name: 'payload', width: 8));
    downstream.creditReturn <= addInput('downReturn', Logic());
    final fifo = CreditFifo<Logic>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      depth: 1,
      initialDownstreamCredits: 0,
    );

    addOutput('upReturn') <= upstream.creditReturn;
    addOutput('downValid') <= downstream.valid;
    addOutput('downData', width: 8) <= downstream.data;
    addOutput('overflow') <= fifo.overflow;
    addOutput('full') <= fifo.full;
    addOutput('occupancy') <= fifo.occupancy;
    addOutput('credits') <= fifo.downstreamCredits;
    addOutput('creditOverflow') <= fifo.downstreamCreditOverflow;
  }
}

void main() {
  tearDown(Simulator.reset);

  test(
    'nested functors and credit shell generate Icarus-compatible RTL',
    () async {
      final harness = _ProtocolPilotHarness();
      await harness.build();
      final systemVerilog = harness.dumpSystemVerilog();
      expect(systemVerilog, contains('PolicyMuxCore_policy_mux_core'));
      expect(systemVerilog, contains('SelectiveForkCore_selective_fork_core'));
      expect(systemVerilog, contains('CreditFifo_fifo_core'));

      final directory = Directory('build/protocol_core_functor_icarus');
      if (directory.existsSync()) {
        directory.deleteSync(recursive: true);
      }
      directory.createSync(recursive: true);
      final source = File('${directory.path}/protocol_pilot.sv');
      try {
        source.writeAsStringSync(systemVerilog);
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
      } finally {
        directory.deleteSync(recursive: true);
      }
    },
    skip: _iverilogUnavailableReason(),
  );

  test('FIFO functor replacement behavior matches generated RTL', () async {
    final harness = _FifoSimCompareHarness();
    await harness.build();
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'enqueue': 0,
        'dequeue': 0,
        'payload': 0,
      }, {}),
      Vector({
        'clk': 1,
        'reset': 1,
        'enqueue': 0,
        'dequeue': 0,
        'payload': 0,
      }, {}),
      Vector(
        {'clk': 0, 'reset': 0, 'enqueue': 1, 'dequeue': 0, 'payload': 0x11},
        {'full': 0, 'valid': 0, 'canEnqueue': 1},
      ),
      Vector({
        'clk': 1,
        'reset': 0,
        'enqueue': 1,
        'dequeue': 0,
        'payload': 0x11,
      }, {}),
      Vector(
        {'clk': 0, 'reset': 0, 'enqueue': 1, 'dequeue': 1, 'payload': 0x22},
        {
          'full': 1,
          'valid': 1,
          'data': 0x11,
          'canEnqueue': 1,
          'slotReleased': 1,
        },
      ),
      Vector({
        'clk': 1,
        'reset': 0,
        'enqueue': 1,
        'dequeue': 1,
        'payload': 0x22,
      }, {}),
      Vector(
        {'clk': 0, 'reset': 0, 'enqueue': 0, 'dequeue': 1, 'payload': 0},
        {'full': 1, 'valid': 1, 'data': 0x22, 'slotReleased': 1},
      ),
      Vector({
        'clk': 1,
        'reset': 0,
        'enqueue': 0,
        'dequeue': 1,
        'payload': 0,
      }, {}),
      Vector(
        {'clk': 0, 'reset': 0, 'enqueue': 0, 'dequeue': 0, 'payload': 0},
        {'full': 0, 'valid': 0, 'canEnqueue': 1},
      ),
    ];

    await SimCompare.checkFunctionalVector(harness, vectors);
    SimCompare.checkIverilogVector(harness, vectors);
  }, skip: _iverilogUnavailableReason());

  test('nested atomic credit FIFO reuse matches generated RTL', () async {
    final harness = _CreditFifoAtomicSimCompareHarness();
    await harness.build();
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'upValid': 0,
        'upData': 0,
        'downReturn': 0,
      }, {}),
      Vector({
        'clk': 1,
        'reset': 1,
        'upValid': 0,
        'upData': 0,
        'downReturn': 0,
      }, {}),
      Vector(
        {'clk': 0, 'reset': 0, 'upValid': 1, 'upData': 0x11, 'downReturn': 0},
        {'downValid': 0, 'upReturn': 0, 'full': 0, 'credits': 0},
      ),
      Vector({
        'clk': 1,
        'reset': 0,
        'upValid': 1,
        'upData': 0x11,
        'downReturn': 0,
      }, {}),
      Vector(
        {'clk': 0, 'reset': 0, 'upValid': 1, 'upData': 0x22, 'downReturn': 1},
        {
          'downValid': 1,
          'downData': 0x11,
          'upReturn': 1,
          'overflow': 0,
          'full': 1,
          'occupancy': 1,
          'credits': 0,
          'creditOverflow': 0,
        },
      ),
      Vector({
        'clk': 1,
        'reset': 0,
        'upValid': 1,
        'upData': 0x22,
        'downReturn': 1,
      }, {}),
      Vector(
        {'clk': 0, 'reset': 0, 'upValid': 0, 'upData': 0, 'downReturn': 0},
        {
          'downValid': 0,
          'upReturn': 0,
          'full': 1,
          'occupancy': 1,
          'credits': 0,
        },
      ),
      Vector(
        {'clk': 0, 'reset': 0, 'upValid': 0, 'upData': 0, 'downReturn': 1},
        {
          'downValid': 1,
          'downData': 0x22,
          'upReturn': 1,
          'full': 1,
          'occupancy': 1,
          'credits': 0,
          'creditOverflow': 0,
        },
      ),
      Vector({
        'clk': 1,
        'reset': 0,
        'upValid': 0,
        'upData': 0,
        'downReturn': 1,
      }, {}),
      Vector(
        {'clk': 0, 'reset': 0, 'upValid': 0, 'upData': 0, 'downReturn': 0},
        {
          'downValid': 0,
          'upReturn': 0,
          'full': 0,
          'occupancy': 0,
          'credits': 0,
        },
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
