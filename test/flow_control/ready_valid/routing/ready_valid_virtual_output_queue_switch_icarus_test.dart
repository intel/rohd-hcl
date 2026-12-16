// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_virtual_output_queue_switch_icarus_test.dart
// Compiles the VOQ reference switch with Icarus Verilog.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:rohd_hcl/src/test/icarus_test_utils.dart'
    show checkPackedIcarusVectors;
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test(
    'uses available output capacity despite an eligible stalled sink',
    () async {
      final fixture = _BackpressuredSwitch();
      await fixture.build();
      final vectors = <Vector>[];

      void cycle(
        Map<String, int> inputs, {
        Map<String, int> before = const {},
        Map<String, int> after = const {},
      }) {
        vectors
          ..add(Vector({'clk': 0, ...inputs}, before))
          ..add(Vector({'clk': 1}, after));
      }

      cycle(
        {
          'reset': 1,
          'flush': 0,
          'enableOutputs': 3,
          'sourceValid': 0,
          'sourcePool': 0,
          'sourceData': 0,
          'slowReady': 0,
          'fastReady': 1,
        },
        after: {'sourceReady': 0, 'slowValid': 0, 'fastValid': 0},
      );
      cycle(
        {'reset': 0, 'sourceValid': 1, 'sourceData': 0xa0},
        before: {'sourceReady': 1},
      );
      cycle({'sourceData': 0xa1}, after: {'slowValid': 1, 'slowData': 0xa0});
      cycle({'sourceData': 0xa2}, after: {'slowValid': 1, 'slowData': 0xa0});
      cycle(
        {'sourcePool': 1, 'sourceData': 0xb0},
        after: {'slowValid': 1, 'slowData': 0xa0, 'crosspoint': 2},
      );
      cycle(
        {'sourceData': 0xb1},
        after: {'fastValid': 1, 'fastData': 0xb0, 'slowData': 0xa0},
      );
      cycle(
        {'sourceValid': 0},
        after: {'fastValid': 1, 'fastData': 0xb1, 'slowData': 0xa0},
      );
      cycle({}, after: {'fastValid': 0, 'slowData': 0xa0});

      cycle(
        {'slowReady': 1},
        before: {'slowValid': 1, 'slowData': 0xa0},
        after: {'slowValid': 1, 'slowData': 0xa1, 'crosspoint': 1},
      );
      cycle(
        {},
        before: {'slowValid': 1, 'slowData': 0xa1},
        after: {'slowValid': 1, 'slowData': 0xa2},
      );
      cycle(
        {'slowReady': 0, 'enableOutputs': 0},
        after: {'crosspoint': 0, 'slowValid': 1, 'slowData': 0xa2},
      );
      cycle(
        {'flush': 1, 'slowReady': 1, 'sourceValid': 1},
        before: {'slowValid': 0, 'sourceReady': 0},
        after: {'slowValid': 0, 'fastValid': 0},
      );
      cycle(
        {'flush': 0, 'enableOutputs': 3, 'sourceValid': 0},
        after: {'slowValid': 0, 'fastValid': 0, 'crosspoint': 0},
      );

      await SimCompare.checkFunctionalVector(fixture, vectors);
      await checkPackedIcarusVectors(fixture, vectors);
    },
  );

  test('shared-capacity iSLIP VOQ switch compiles in Icarus', () async {
    if (!SimCompare.canRunIcarus(buildOnly: true)) {
      return;
    }
    final upstreams = [
      for (var input = 0; input < 3; input++)
        ReadyAndValidInterface(
          PoolRequest(
            Logic(width: 16, name: 'input${input}Data'),
            poolCount: 3,
          ),
        ),
    ];
    final downstreams = [
      for (var output = 0; output < 3; output++)
        ReadyValidInterface(Logic(width: 16, name: 'output${output}Data')),
    ];
    final voqSwitch = ReadyValidVirtualOutputQueueSwitch(
      clk: Logic(),
      reset: Logic(),
      flush: Logic(),
      outputEnable: Logic(width: 3),
      upstreams: upstreams,
      downstreams: downstreams,
      inputCapacity: 8,
      iterationCount: 3,
    );
    await voqSwitch.build();
    final directory = Directory.systemTemp.createTempSync(
      'rohd_hcl_voq_switch_',
    );
    final sourcePath = '${directory.path}/voq_switch.sv';
    try {
      File(sourcePath).writeAsStringSync(voqSwitch.dumpSystemVerilog());
      final result = Process.runSync('iverilog', [
        '-g2012',
        '-tnull',
        sourcePath,
      ]);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    } finally {
      directory.deleteSync(recursive: true);
    }
  });

  test(
    'action ingress to buffered ready/valid egress replays in Icarus',
    () async {
      final fixture = _ActionToReadyValidSwitch();
      await fixture.build();
      final vectors = <Vector>[];

      void cycle(
        Map<String, int> inputs, {
        Map<String, int> before = const {},
        Map<String, int> after = const {},
      }) {
        vectors
          ..add(Vector({'clk': 0, ...inputs}, before))
          ..add(Vector({'clk': 1}, after));
      }

      cycle(
        {'reset': 1, 'flush': 0, 'offer': 0, 'data': 0, 'ready': 0},
        after: {'valid': 0},
      );
      cycle({'reset': 0, 'offer': 1, 'data': 0x42}, before: {'canEnqueue': 1});
      cycle({'offer': 0}, after: {'valid': 1, 'outputData': 0x42});
      cycle({}, after: {'valid': 1, 'outputData': 0x42});
      cycle(
        {'ready': 1},
        before: {'valid': 1, 'outputData': 0x42},
        after: {'valid': 0},
      );
      cycle({'offer': 1, 'data': 0x55});
      cycle({'offer': 0, 'flush': 1}, after: {'valid': 0});
      cycle({'flush': 0}, after: {'valid': 0});

      await SimCompare.checkFunctionalVector(fixture, vectors);
      await checkPackedIcarusVectors(fixture, vectors);
    },
  );
}

class _ActionToReadyValidSwitch extends Module {
  _ActionToReadyValidSwitch() : super(definitionName: 'ActionToReadyValidVoq') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final flush = addInput('flush', Logic());
    final offer = addInput('offer', Logic());
    final data = PoolRequest(Logic(width: 8), poolCount: 1);
    data.pool <= Const(0);
    data.data <= addInput('data', Logic(width: 8), width: 8);
    final sliceInput = ReadyAndValidInterface(Logic(width: 8));
    final sliceOutput = ReadyValidInterface(Logic(width: 8));
    sliceOutput.ready <= addInput('ready', Logic());
    final core = VirtualOutputQueueSwitch(
      clk: clk,
      reset: reset,
      flush: flush,
      enqueue: [offer],
      enqueueData: [data],
      outputServices: [sliceInput.ready],
      outputPayloads: [sliceInput.data],
      inputCapacity: 2,
    );
    sliceInput.valid <= core.outputSelected[0];
    sliceInput.data <= core.outputData[0];
    ReadyValidRegisterSlice(
      clk: clk,
      reset: reset,
      flush: flush,
      upstream: sliceInput,
      downstream: sliceOutput,
    );
    addOutput('canEnqueue') <= core.canEnqueue[0];
    addOutput('valid') <= sliceOutput.valid & ~(reset | flush);
    addOutput('outputData', width: 8) <= sliceOutput.data;
  }
}

class _BackpressuredSwitch extends Module {
  _BackpressuredSwitch() : super(definitionName: 'BackpressuredVoqSwitch') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final flush = addInput('flush', Logic());
    final enable = addInput('enableOutputs', Logic(width: 2), width: 2);
    final source = ReadyAndValidInterface(
      PoolRequest(Logic(width: 8), poolCount: 2),
    );
    source.valid <= addInput('sourceValid', Logic());
    source.data.pool <= addInput('sourcePool', Logic());
    source.data.data <= addInput('sourceData', Logic(width: 8), width: 8);
    final sinks = [
      for (var i = 0; i < 2; i++) ValidThenReadyInterface(Logic(width: 8)),
    ];
    sinks[0].ready <= addInput('slowReady', Logic()) & sinks[0].valid;
    sinks[1].ready <= addInput('fastReady', Logic()) & sinks[1].valid;
    final fabric = ReadyValidVirtualOutputQueueSwitch(
      clk: clk,
      reset: reset,
      flush: flush,
      outputEnable: enable,
      upstreams: [source],
      downstreams: sinks,
      inputCapacity: 4,
      arbiterPolicy: IterativeBipartiteArbiterPolicy.fixedPriority,
    );
    addOutput('sourceReady') <= source.ready;
    addOutput('crosspoint', width: 2) <= fabric.committed;
    for (final (index, name) in ['slow', 'fast'].indexed) {
      addOutput('${name}Valid') <= sinks[index].valid;
      addOutput('${name}Data', width: 8) <= sinks[index].data;
    }
  }
}
