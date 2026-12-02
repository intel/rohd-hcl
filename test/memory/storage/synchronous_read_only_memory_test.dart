// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synchronous_read_only_memory_test.dart
// Tests for synchronous read only memory.
//
// 2026 October 9
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('portable ROM returns initialized and default-filled words', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final read = SynchronousReadDataPortInterface(8, 2)..en.put(0);
    final rom = SynchronousReadOnlyMemory(
      clk: clk,
      reset: reset,
      readPorts: [read],
      entryCount: 4,
      initialWords: const [0xa5],
    );

    await rom.build();
    unawaited(Simulator.run());

    reset.put(0);
    read
      ..en.put(1)
      ..addr.put(0);
    await clk.nextPosedge;
    expect(read.valid.value.toInt(), equals(1));
    expect(read.data.value.toInt(), equals(0xa5));

    read.addr.put(3);
    await clk.nextPosedge;
    expect(read.valid.value.toInt(), equals(1));
    expect(read.data.value.toInt(), equals(0));

    await Simulator.endSimulation();
  });

  test('software ROM returns the configured image', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final read = SynchronousReadDataPortInterface(8, 2)..en.put(0);
    final rom = SynchronousReadOnlyMemory(
      clk: clk,
      reset: reset,
      readPorts: [read],
      entryCount: 4,
      initialWords: const [0, 0x5a],
      memoryConfiguration:
          const MemoryConfiguration(backing: MemoryBacking.model),
    );

    await rom.build();
    unawaited(Simulator.run());

    reset.put(0);
    read
      ..en.put(1)
      ..addr.put(1);
    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(read.valid.value.toInt(), equals(1));
    expect(read.data.value.toInt(), equals(0x5a));

    await Simulator.endSimulation();
  });

  for (final latency in [1, 2, 3]) {
    test('software ROM matches RTL pipelines at latency $latency', () async {
      final clk = Logic()..put(0);
      final reset = Logic()..put(0);
      final addresses = [Logic(width: 80)..put(0), Logic(width: 80)..put(0)];
      final enables = [Logic()..put(0), Logic()..put(0)];
      List<SynchronousReadDataPortInterface> ports() => [
            for (var i = 0; i < addresses.length; i++)
              SynchronousReadDataPortInterface(8, 80)
                ..addr.gets(addresses[i])
                ..en.gets(enables[i])
          ];
      final rtlPorts = ports();
      final modelPorts = ports();
      SynchronousReadOnlyMemory create(
              List<SynchronousReadDataPortInterface> reads,
              MemoryBacking backing) =>
          SynchronousReadOnlyMemory(
            clk: clk,
            reset: reset,
            readPorts: reads,
            entryCount: 3,
            initialWords: const [0xa5, 0x5a],
            readLatency: latency,
            memoryConfiguration: MemoryConfiguration(backing: backing),
          );
      final rtl = create(rtlPorts, MemoryBacking.flop);
      final model = create(modelPorts, MemoryBacking.model);
      await rtl.build();
      await model.build();

      Future<void> cycle(LogicValue rst, LogicValue en0, LogicValue addr0,
          LogicValue en1, LogicValue addr1) async {
        reset.inject(rst);
        enables[0].inject(en0);
        enables[1].inject(en1);
        addresses[0].inject(addr0);
        addresses[1].inject(addr1);
        await Simulator.tick();
        clk.inject(1);
        await Simulator.tick();
        for (var i = 0; i < rtlPorts.length; i++) {
          expect(modelPorts[i].data.value, rtlPorts[i].data.value,
              reason: 'port $i data');
          expect(modelPorts[i].valid.value, rtlPorts[i].valid.value,
              reason: 'port $i valid');
        }
        clk.inject(0);
        await Simulator.tick();
      }

      LogicValue addr(BigInt value) => LogicValue.ofBigInt(value, 80);
      final zero = addr(BigInt.zero);
      final one = addr(BigInt.one);
      final high = addr((BigInt.one << 75) | BigInt.one);
      final unknown = LogicValue.filled(80, LogicValue.x);
      await cycle(LogicValue.zero, LogicValue.one, zero, LogicValue.one, one);
      await cycle(LogicValue.one, LogicValue.one, zero, LogicValue.zero, one);
      await cycle(LogicValue.zero, LogicValue.one, zero, LogicValue.zero, one);
      await cycle(LogicValue.zero, LogicValue.zero, one, LogicValue.one, high);
      await cycle(LogicValue.zero, LogicValue.one, unknown, LogicValue.x, zero);
      await cycle(LogicValue.one, LogicValue.one, one, LogicValue.one, one);
      await cycle(LogicValue.zero, LogicValue.zero, zero, LogicValue.zero, one);
      await cycle(LogicValue.x, LogicValue.one, one, LogicValue.one, zero);
      for (var i = 0; i < latency + 1; i++) {
        await cycle(
            LogicValue.zero, LogicValue.zero, zero, LogicValue.one, one);
      }
      final before = modelPorts.map((read) => read.data.value).toList();
      Simulator.injectAction(() {
        clk
          ..put(1)
          ..put(0);
      });
      await Simulator.tick();
      for (var i = 0; i < rtlPorts.length; i++) {
        expect(modelPorts[i].data.value, before[i]);
        expect(modelPorts[i].data.value, rtlPorts[i].data.value);
        expect(modelPorts[i].valid.value, rtlPorts[i].valid.value);
      }
      expect(model.dumpSystemVerilog(), contains('initial begin'));
      expect(rtl.dumpSystemVerilog(), contains('module'));
    });
  }

  test('software ROM matches RTL with a derived clock', () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(1);
    final derivedClock = Logic();
    final address = Logic(width: 2);
    Sequential(clk, reset: reset, resetValues: {
      derivedClock: 0,
      address: 0,
    }, [
      derivedClock < 1,
      address < 1,
    ]);
    final rtlRead = SynchronousReadDataPortInterface(8, 2)
      ..en.put(1)
      ..addr.gets(address);
    final modelRead = SynchronousReadDataPortInterface(8, 2)
      ..en.put(1)
      ..addr.gets(address);
    SynchronousReadOnlyMemory create(
            SynchronousReadDataPortInterface port, MemoryBacking kind) =>
        SynchronousReadOnlyMemory(
          clk: derivedClock,
          reset: reset,
          readPorts: [port],
          entryCount: 2,
          initialWords: const [0xa5, 0x5a],
          memoryConfiguration: MemoryConfiguration(backing: kind),
        );
    final rtl = create(rtlRead, MemoryBacking.flop);
    final model = create(modelRead, MemoryBacking.model);
    await rtl.build();
    await model.build();
    Simulator.registerAction(1, () => clk.put(1));
    Simulator.registerAction(2, () {
      clk.put(0);
      reset.put(0);
    });
    Simulator.registerAction(3, () => clk.put(1));
    Simulator.registerAction(4, () {
      expect(rtlRead.data.value, LogicValue.ofInt(0x5a, 8));
      expect(modelRead.data.value, rtlRead.data.value);
      expect(modelRead.valid.value, rtlRead.valid.value);
    });
    await Simulator.run();
  });

  test('external ROM exposes the target definition and initialization params',
      () async {
    final rom = SynchronousReadOnlyMemory(
      clk: Logic(),
      reset: Logic(),
      readPorts: [SynchronousReadDataPortInterface(16, 3)],
      entryCount: 8,
      initialWords: const [],
      externalDefinitionName: 'target_rom',
      externalParameters: const {'INIT_FILE': '"firmware.hex"'},
    );

    await rom.build();
    final generated = rom.dumpSystemVerilog();
    expect(generated, contains('target_rom'));
    expect(generated, contains('INIT_FILE'));
  });
}
