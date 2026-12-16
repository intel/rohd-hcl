// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_in_order_write_coalescing_buffer_icarus_test.dart
// Cycle-by-cycle Dart and Icarus checks of write coalescing.
//
// 2026 October 30
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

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
    'scheduled single-slot core merges while full and drains on its offer',
    () async {
      final core = InOrderWriteCoalescingBuffer(
        clk: Logic(),
        reset: Logic(),
        enqueue: Logic(),
        enqueueData: ByteMaskedWriteRequest(addrWidth: 2, dataWidth: 16),
        drainEnable: Logic(),
        capacity: 1,
      );
      await core.build();
      expect(core.inputs, isNot(contains('consumeHead')));
      final a = _write(1, 0x00aa, 1);
      final b = _write(2, 0x1122, 3);
      final merged = _write(1, 0xbbaa, 3);
      final vectors = [
        ..._cycle(
          {'reset': 1, 'enqueue': 1, 'enqueueData': a, 'drainEnable': 1},
          before: {'canEnqueue': 0, 'headValid': 0},
          after: {'occupancy': 0},
        ),
        ..._cycle(
          {'reset': 0, 'drainEnable': 0},
          before: {'canEnqueue': 1, 'allocatedWrite': 1, 'headValid': 0},
          after: {'occupancy': 1, 'full': 1},
        ),
        ..._cycle(
          {'enqueueData': b},
          before: {'canEnqueue': 0, 'allocatedWrite': 0},
          after: {'occupancy': 1},
        ),
        ..._cycle(
          {'enqueueData': _write(1, 0xbb00, 2)},
          before: {'canEnqueue': 1, 'coalescedWrite': 1},
          after: {'occupancy': 1},
        ),
        ..._cycle(
          {'drainEnable': 1, 'enqueueData': b},
          before: {
            'canEnqueue': 1,
            'allocatedWrite': 1,
            'headValid': 1,
            'head': merged,
          },
          after: {'occupancy': 1, 'headValid': 1, 'head': b},
        ),
        ..._cycle({'enqueue': 0}, after: {'occupancy': 0, 'headValid': 0}),
      ];
      await SimCompare.checkFunctionalVector(core, vectors);
      await checkPackedIcarusVectors(core, vectors);
    },
  );

  test(
    'nested ready/valid shell holds a stalled head and flush cancels it',
    () async {
      final dut = _ReadyValidFixture();
      await dut.build();
      final a = _write(1, 0x00aa, 1);
      final b = _write(2, 0x1122, 3);
      final vectors = [
        ..._cycle(
          {
            'reset': 1,
            'flush': 0,
            'drainEnable': 0,
            'writeValid': 0,
            'writeRequest': a,
            'drainReady': 0,
          },
          after: {'occupancy': 0, 'drainValid': 0, 'writeReady': 0},
        ),
        ..._cycle(
          {'reset': 0, 'writeValid': 1},
          before: {'writeReady': 1, 'drainValid': 0},
          after: {'occupancy': 1},
        ),
        ..._cycle(
          {'writeValid': 0, 'drainEnable': 1},
          before: {'drainValid': 1, 'head': a},
        ),
        ..._cycle(
          {
            'drainEnable': 0,
            'writeValid': 1,
            'writeRequest': _write(1, 0xbb00, 2),
          },
          before: {
            'drainValid': 1,
            'head': a,
            'allocated': 1,
            'headBlocked': 1,
          },
          after: {'occupancy': 2, 'drainValid': 1, 'head': a},
        ),
        ..._cycle(
          {'writeRequest': _write(1, 0x00cc, 1)},
          before: {
            'writeReady': 1,
            'coalesced': 1,
            'matchMask': 3,
            'headBlocked': 1,
            'head': a,
          },
          after: {'occupancy': 2, 'head': a},
        ),
        ..._cycle(
          {'writeValid': 0, 'drainReady': 1},
          before: {'drainValid': 1, 'head': a},
          after: {'drainValid': 0, 'occupancy': 1},
        ),
        ..._cycle(
          {'drainEnable': 1, 'drainReady': 0},
          before: {'drainValid': 1, 'head': _write(1, 0xbbcc, 3)},
        ),
        ..._cycle(
          {'flush': 1, 'drainEnable': 0, 'writeValid': 1, 'writeRequest': b},
          before: {'drainValid': 0, 'writeReady': 0},
          after: {'occupancy': 0},
        ),
        ..._cycle({'flush': 0}, after: {'occupancy': 1, 'drainValid': 0}),
        ..._cycle(
          {'writeValid': 0, 'drainEnable': 1, 'drainReady': 1},
          before: {'drainValid': 1, 'head': b},
          after: {'occupancy': 0, 'drainValid': 0},
        ),
      ];
      await SimCompare.checkFunctionalVector(dut, vectors);
      await checkPackedIcarusVectors(dut, vectors);
    },
  );
}

int _write(int address, int data, int byteEnable) =>
    address | (data << 2) | (byteEnable << 18);

List<Vector> _cycle(
  Map<String, int> inputs, {
  Map<String, int> before = const {},
  Map<String, int> after = const {},
}) =>
    [
      Vector({'clk': 0, ...inputs}, before),
      Vector({'clk': 1}, after),
    ];

class _ReadyValidFixture extends Module {
  _ReadyValidFixture()
      : super(definitionName: 'ReadyValidWriteCoalescingTest') {
    final request = addTypedInput(
      'writeRequest',
      ByteMaskedWriteRequest(addrWidth: 2, dataWidth: 16),
    );
    final upstream = ReadyAndValidInterface(request)
      ..valid.gets(addInput('writeValid', Logic()));
    final downstream = ReadyAndValidInterface(request.clone())
      ..ready.gets(addInput('drainReady', Logic()));
    final buffer = ReadyValidInOrderWriteCoalescingBuffer(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      upstream: upstream,
      downstream: downstream,
      drainEnable: addInput('drainEnable', Logic()),
      capacity: 2,
      flush: addInput('flush', Logic()),
    );
    addOutput('writeReady') <= upstream.ready;
    addOutput('drainValid') <= downstream.valid;
    addOutput('head', width: request.width) <= downstream.data.packed;
    addOutput('occupancy', width: buffer.occupancy.width) <= buffer.occupancy;
    addOutput('allocated') <= buffer.allocatedWrite;
    addOutput('coalesced') <= buffer.coalescedWrite;
    addOutput('matchMask', width: buffer.capacity) <= buffer.addressMatchMask;
    addOutput('headBlocked') <= buffer.coalesceBlockedByHead;
  }
}
