// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// protected_memory_rmw_icarus_test.dart
// Replays a protected-memory read-modify-write trace in RTL.
//
// 2026 December 4
// Author: Desmond A. Kirkpatrick and Copilot

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/test/icarus_test_utils.dart'
    show checkPackedIcarusVectors;
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test(
    'masked ECC writes stall, commit read-first, and abort on reset',
    () async {
      final dut = _ProtectedMemoryFixture();
      await dut.build();
      final vectors = <Vector>[];

      void cycle(Map<String, int> inputs, {required int ready, int? readWord}) {
        vectors
          ..add(Vector({'clk': 0, ...inputs}, {}))
          ..add(
            Vector(
              {'clk': 1},
              {
                'writeReady': ready,
                'readValid': readWord == null ? 0 : 1,
                if (readWord != null) ...{
                  'readWord': readWord,
                  'errorDetected': 0,
                },
              },
            ),
          );
      }

      cycle({
        'reset': 1,
        'writeValid': 0,
        'writeAddr': 1,
        'low': 0,
        'high': 0,
        'mask': 0,
        'readEn': 0,
        'readAddr': 1,
      }, ready: 0);

      cycle({
        'reset': 0,
        'writeValid': 1,
        'low': 0xa7,
        'high': 0x5c,
        'mask': 3,
      }, ready: 0);
      // Hold the next request while the full-word write is in flight.
      cycle({'low': 0x39, 'high': 0xe1, 'mask': 1}, ready: 0);
      cycle({}, ready: 0);
      cycle({}, ready: 1);
      cycle({'readEn': 1}, ready: 0, readWord: 0x5ca7);

      cycle({'readEn': 0, 'writeValid': 0}, ready: 0);
      cycle({}, ready: 0);
      cycle({'readEn': 1}, ready: 1, readWord: 0x5ca7);
      cycle({}, ready: 1, readWord: 0x5c39);

      // Reset after the read response but before the protected write edge.
      cycle({'readEn': 0, 'writeValid': 1, 'low': 0xff, 'mask': 1}, ready: 0);
      cycle({'writeValid': 0}, ready: 0);
      cycle({}, ready: 0);
      cycle({'reset': 1}, ready: 0);
      cycle({'reset': 0, 'readEn': 1}, ready: 1, readWord: 0);

      cycle({'readEn': 0, 'writeValid': 1, 'high': 0x42, 'mask': 2}, ready: 0);
      cycle({'writeValid': 0}, ready: 0);
      cycle({}, ready: 0);
      cycle({}, ready: 1);
      cycle({'readEn': 1}, ready: 1, readWord: 0x4200);

      await SimCompare.checkFunctionalVector(dut, vectors);
      await checkPackedIcarusVectors(dut, vectors);
    },
  );
}

class _Word extends LogicStructure {
  Logic get low => elements[0];
  Logic get high => elements[1];

  _Word({String name = 'word'})
      : super([
          Logic(name: 'low', width: 8),
          Logic(name: 'high', width: 8),
        ], name: name);

  @override
  _Word clone({String? name}) => _Word(name: name ?? this.name);
}

class _ProtectedMemoryFixture extends Module {
  _ProtectedMemoryFixture() : super(definitionName: 'ProtectedRmwFixture') {
    Logic inputPort(String name, [int width = 1]) =>
        addInput(name, Logic(width: width), width: width);

    final request = ReadyValidInterface(
      ProtectedMemoryWriteRequest.typed(_Word(), addrWidth: 2, laneCount: 2),
    );
    request.valid <= inputPort('writeValid');
    request.data.addr <= inputPort('writeAddr', 2);
    request.data.data.low <= inputPort('low', 8);
    request.data.data.high <= inputPort('high', 8);
    request.data.laneMask <= inputPort('mask', 2);

    final read = ProtectedSynchronousReadDataPortInterface.typed(
      _Word(),
      2,
      syndromeWidth: 4,
      correctionCountWidth: 2,
    );
    read.en <= inputPort('readEn');
    read.addr <= inputPort('readAddr', 2);
    ProtectedSynchronousMemory(
      clk: inputPort('clk'),
      reset: inputPort('reset'),
      writePorts: const [],
      readPorts: [read],
      entryCount: 4,
      layout: ProtectedMemoryLayout(
        laneCodec: hammingProtectionCodec(8),
        laneCount: 2,
        partialWritePolicy: ProtectedPartialWritePolicy.readModifyWrite,
      ),
      requiredResetBehavior: SynchronousMemoryResetBehavior.clearToZero,
      memoryFunctor: synchronousRegisterFileFunctor,
      rmwWriteRequests: [request],
    );

    addOutput('writeReady') <= request.ready;
    addOutput('readValid') <= read.valid;
    addOutput('readWord', width: 16) <= read.data.packed;
    addOutput('errorDetected') <= read.errorDetected;
  }
}
