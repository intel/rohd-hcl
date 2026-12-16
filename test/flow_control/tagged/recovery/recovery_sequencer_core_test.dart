// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// recovery_sequencer_core_test.dart
// Protocol-neutral recovery serialization and ready/valid shell tests.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  for (final entryCount in [1, 2, 4]) {
    test('scheduled recovery core handles $entryCount indexed entries',
        () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final load = Logic();
      final advance = Logic();
      final entries = [
        for (var index = 0; index < entryCount; index++) Logic(width: 8),
      ];
      final harness = _RecoveryCoreHarness(
        clk,
        reset,
        load,
        advance,
        entries,
      );
      await harness.build();
      unawaited(Simulator.run());

      reset.inject(1);
      load.inject(0);
      advance.inject(0);
      for (var index = 0; index < entryCount; index++) {
        entries[index].inject(0x20 + index);
      }
      await clk.nextPosedge;
      reset.inject(0);

      load.inject(1);
      await clk.nextPosedge;
      load.inject(0);
      for (final entry in entries) {
        entry.inject(0xff);
      }
      await clk.nextNegedge;

      expect(harness.output('active').value, LogicValue.one);
      expect(harness.output('index').value.toInt(), 0);
      expect(harness.output('data').value.toInt(), 0x20);
      expect(
        harness.output('finalEntry').value.toInt(),
        entryCount == 1 ? 1 : 0,
      );
      expect(harness.output('writeEnable').value, LogicValue.one);

      await clk.nextPosedge;
      await clk.nextNegedge;
      expect(harness.output('index').value.toInt(), 0);
      expect(harness.output('data').value.toInt(), 0x20,
          reason: 'Caller-owned stalls must not advance captured state.');

      advance.inject(1);
      for (var index = 0; index < entryCount; index++) {
        expect(harness.output('active').value, LogicValue.one);
        expect(harness.output('index').value.toInt(), index);
        expect(harness.output('data').value.toInt(), 0x20 + index);
        expect(
          harness.output('finalEntry').value.toInt(),
          index == entryCount - 1 ? 1 : 0,
        );
        await clk.nextPosedge;
        if (index != entryCount - 1) {
          await clk.nextNegedge;
        }
      }
      advance.inject(0);
      await clk.nextNegedge;
      expect(harness.output('active').value, LogicValue.zero);
      await Simulator.endSimulation();
    });

    test('ready-valid recovery shell preserves $entryCount-entry timing',
        () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final start = ReadyAndValidInterface<Logic>(Logic());
      final events = ReadyAndValidInterface<RecoveryEvent<Logic>>(
        RecoveryEvent(
          Logic(name: 'restoredState', width: 8),
          indexWidth: widthFor(entryCount),
        ),
      );
      final entries = [
        for (var index = 0; index < entryCount; index++) Logic(width: 8),
      ];
      final dut = ReadyValidRecoverySequencer<Logic>(
        clk: clk,
        reset: reset,
        start: start,
        events: events,
        sourceEntries: entries,
      );
      await dut.build();
      unawaited(Simulator.run());

      reset.inject(1);
      start.valid.inject(0);
      start.data.inject(0);
      events.ready.inject(0);
      for (var index = 0; index < entryCount; index++) {
        entries[index].inject(0x40 + index);
      }
      await clk.nextPosedge;
      reset.inject(0);
      await clk.nextNegedge;
      expect(start.ready.value, LogicValue.one);

      start.valid.inject(1);
      await clk.nextPosedge;
      start.valid.inject(0);
      for (final entry in entries) {
        entry.inject(0);
      }
      await clk.nextNegedge;
      expect(dut.busy.value, LogicValue.one);
      expect(start.ready.value, LogicValue.zero);
      expect(events.valid.value, LogicValue.one);
      expect(events.data.index.value.toInt(), 0);
      expect(events.data.data.value.toInt(), 0x40);
      expect(dut.done.value, LogicValue.zero);

      await clk.nextPosedge;
      await clk.nextNegedge;
      expect(events.data.index.value.toInt(), 0);
      expect(events.data.data.value.toInt(), 0x40);

      events.ready.inject(1);
      for (var index = 0; index < entryCount; index++) {
        expect(events.data.index.value.toInt(), index);
        expect(events.data.data.value.toInt(), 0x40 + index);
        expect(
          events.data.finalEntry.value.toInt(),
          index == entryCount - 1 ? 1 : 0,
        );
        expect(events.data.writeEnable.value, LogicValue.one);
        await clk.nextPosedge;
        expect(
          dut.done.previousValue!.toInt(),
          index == entryCount - 1 ? 1 : 0,
          reason: 'done must qualify the accepted final event only.',
        );
        if (index != entryCount - 1) {
          await clk.nextNegedge;
        }
      }
      events.ready.inject(0);
      await clk.nextNegedge;
      expect(dut.busy.value, LogicValue.zero);
      expect(dut.done.value, LogicValue.zero);
      expect(start.ready.value, LogicValue.one);
      await Simulator.endSimulation();
    });
  }

  test('ready-valid recovery preserves structured payload identity', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final start = ReadyAndValidInterface<Logic>(Logic());
    final events = ReadyAndValidInterface<RecoveryEvent<_RecoveryState>>(
      RecoveryEvent(_RecoveryState(), indexWidth: 1),
    );
    final entries = [
      _RecoveryState(name: 'source0'),
      _RecoveryState(name: 'source1'),
    ];
    final dut = ReadyValidRecoverySequencer<_RecoveryState>(
      clk: clk,
      reset: reset,
      start: start,
      events: events,
      sourceEntries: entries,
    );
    await dut.build();
    unawaited(Simulator.run());

    reset.inject(1);
    start.valid.inject(0);
    start.data.inject(0);
    events.ready.inject(0);
    entries[0].opcode.inject(3);
    entries[0].operand.inject(0xa5);
    entries[1].opcode.inject(6);
    entries[1].operand.inject(0x5a);
    await clk.nextPosedge;
    reset.inject(0);
    start.valid.inject(1);
    await clk.nextPosedge;
    start.valid.inject(0);
    entries[0].inject(0);
    entries[1].inject(0);
    await clk.nextNegedge;

    expect(events.data.data.opcode.value.toInt(), 3);
    expect(events.data.data.operand.value.toInt(), 0xa5);
    events.ready.inject(1);
    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(events.data.data.opcode.value.toInt(), 6);
    expect(events.data.data.operand.value.toInt(), 0x5a);
    await clk.nextPosedge;
    await Simulator.endSimulation();
  });

  test('recovery core hierarchy emits compilable SystemVerilog', () async {
    final harness = _RecoveryCoreHarness(
      Logic(),
      Logic(),
      Logic(),
      Logic(),
      [for (var index = 0; index < 4; index++) Logic(width: 8)],
    );
    await harness.build();
    final systemVerilog = harness.dumpSystemVerilog();
    expect(
      systemVerilog,
      contains('module ScheduledSerializerEngine_L4_W8'),
    );
    expect(
      systemVerilog,
      contains('module IndexedRecoveryEventDecorator_E4_W8'),
    );
    _expectIcarusCompile(systemVerilog, 'recovery_core');
  });
}

class _RecoveryState extends LogicStructure {
  Logic get opcode => elements[0];

  Logic get operand => elements[1];

  _RecoveryState({String? name})
      : super(
          [
            Logic(name: 'opcode', width: 3),
            Logic(name: 'operand', width: 8),
          ],
          name: name ?? 'recoveryState',
        );

  _RecoveryState._clone(LogicStructure original, {String? name})
      : super(
          original.elements.map((element) => element.clone()).toList(),
          name: name ?? original.name,
        );

  @override
  _RecoveryState clone({String? name}) =>
      _RecoveryState._clone(this, name: name);
}

class _RecoveryCoreHarness extends Module {
  _RecoveryCoreHarness(
    Logic clk,
    Logic reset,
    Logic load,
    Logic advance,
    List<Logic> entries,
  ) : super(definitionName: 'RecoveryCoreHarness_E${entries.length}') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    load = addInput('load', load);
    advance = addInput('advance', advance);
    final localEntries = [
      for (var index = 0; index < entries.length; index++)
        addInput('entry$index', entries[index], width: entries[index].width),
    ];
    final loadData =
        LogicArray([entries.length], entries.first.width, name: 'loadData');
    for (var index = 0; index < entries.length; index++) {
      loadData.elements[index] <= localEntries[index];
    }
    final engine = ScheduledSerializerEngine<Logic>(
      clk: clk,
      reset: reset,
      loadData: loadData,
      load: load,
      advance: advance,
      clear: Const(0),
      name: 'serializer',
    );
    final decorator = IndexedRecoveryEventDecorator<Logic>(
      data: engine.data,
      index: engine.index,
      entryCount: entries.length,
      name: 'decorator',
    );

    addOutput('active') <= engine.active;
    addOutput('index', width: engine.index.width) <= engine.index;
    addOutput('data', width: entries.first.width) <= decorator.event.data;
    addOutput('finalEntry') <= decorator.event.finalEntry;
    addOutput('writeEnable') <= decorator.event.writeEnable;
  }
}

void _expectIcarusCompile(String systemVerilog, String stem) {
  final directory = Directory(
    '.dart_tool/p09_${stem}_${DateTime.now().microsecondsSinceEpoch}',
  )..createSync(recursive: true);
  final source = File('${directory.path}/$stem.sv');
  try {
    source.writeAsStringSync(systemVerilog);
    if (!SimCompare.canRunIcarus(buildOnly: true)) {
      return;
    }
    final result =
        Process.runSync('iverilog', ['-g2012', '-tnull', source.path]);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  } finally {
    directory.deleteSync(recursive: true);
  }
}
