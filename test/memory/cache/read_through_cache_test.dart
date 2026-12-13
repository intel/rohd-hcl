// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// read_through_cache_test.dart
// Tests for read-through cache refills, hits, and invalidation.
//
// 2026 December 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  for (final onReturn in [false, true]) {
    test('invalidate ${onReturn ? "on" : "before"} delayed refill', () async {
      final clk = Logic()..put(0);
      final reset = Logic()..put(1);
      final invalidate = Logic()..put(0);
      final reader = SynchronousReadDataPortInterface<Logic>(12, 4);
      final backing = reader.clone();
      final cache = ReadThroughCache(
          clk: clk,
          reset: reset,
          invalidate: invalidate,
          client: reader,
          backing: backing,
          setCount: 2);
      await cache.build();
      Future<void> edge() async {
        clk.inject(1);
        await Simulator.tick();
        clk.inject(0);
        await Simulator.tick();
      }

      backing.valid.put(0);
      reader.addr.put(3);
      reader.en.put(1);
      await edge();
      reset.put(0);
      expect(backing.en.value, LogicValue.one);
      await edge();
      invalidate.put(1);
      expect(cache.requestReady.value, LogicValue.zero);
      if (!onReturn) {
        await edge();
        invalidate.put(0);
        await edge();
      }
      backing.data.put(0xabc);
      backing.valid.put(1);
      expect(reader.valid.value, LogicValue.one);
      expect(reader.data.value.toInt(), 0xabc);
      expect(cache.protocolError.value, LogicValue.zero);
      await edge();
      backing.valid.put(0);
      invalidate.put(0);
      expect(reader.valid.value, LogicValue.zero);
      expect(backing.en.value, LogicValue.one); // Same address must miss.
      await edge();
      backing.data.put(0x123);
      backing.valid.put(1);
      expect(reader.valid.value, LogicValue.one);
      expect(reader.data.value.toInt(), 0x123);
      await edge();
      backing.valid.put(0);
      expect(backing.en.value, LogicValue.zero); // New copy is resident.
      await edge();
      expect(reader.valid.value, LogicValue.one);
      expect(reader.data.value.toInt(), 0x123);
    });
  }

  test('read-only coefficient table: delayed refill then pipelined hits',
      () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(1);
    final row = JoinedPayload(
        Logic(name: 'gain', width: 12), Logic(name: 'shift', width: 3));
    final reader = SynchronousReadDataPortInterface.typed(row, 5);
    final table = reader.clone();
    final cache = ReadThroughCache(
        clk: clk,
        reset: reset,
        client: reader,
        backing: table,
        setCount: 2,
        waysPerSet: 2);
    await cache.build();
    Future<void> edge() async {
      clk.inject(1);
      await Simulator.tick();
      clk.inject(0);
      await Simulator.tick();
    }

    reader.en.put(0);
    table.valid.put(0);
    await edge();
    reset.put(0);
    // Both rows map to the same set; both must remain resident.
    for (final (index, gain, shift) in [(3, 0xabc, 5), (7, 0x135, 2)]) {
      reader.addr.put(index);
      reader.en.put(1);
      expect(cache.requestReady.value, LogicValue.one);
      expect(table.en.value, LogicValue.one);
      expect(table.addr.value.toInt(), index);
      await edge();
      reader.addr.put(1); // Not the outstanding fill address.
      expect(cache.requestReady.value, LogicValue.zero);
      expect(table.en.value, LogicValue.zero);
      expect(reader.valid.value, LogicValue.zero);
      await edge();
      table.data.first.put(gain);
      table.data.second.put(shift);
      table.valid.put(1);
      expect(cache.requestReady.value, LogicValue.zero);
      expect(reader.valid.value, LogicValue.one);
      expect(reader.data.first.value.toInt(), gain);
      expect(reader.data.second.value.toInt(), shift);
      expect(cache.protocolError.value, LogicValue.zero);
      await edge();
      table.valid.put(0);
    }
    for (final (index, gain, shift) in [(7, 0x135, 2), (3, 0xabc, 5)]) {
      reader.addr.put(index);
      expect(cache.requestReady.value, LogicValue.one);
      expect(table.en.value, LogicValue.zero);
      await edge();
      expect(reader.valid.value, LogicValue.one);
      expect(reader.data.first.value.toInt(), gain);
      expect(reader.data.second.value.toInt(), shift);
    }
    reader.en.put(0);
    await edge();
    table.valid.put(1);
    expect(cache.protocolError.value, LogicValue.one);
    expect(reader.valid.value, LogicValue.zero);
    expect(cache.dumpSystemVerilog(), contains('ReadThroughCache'));
  });
}
