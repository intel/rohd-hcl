// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tagged_state_table_test.dart
// Tests fixed-latency and externally bound tagged state storage.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _PairPayload extends LogicStructure {
  late final Logic first;
  late final Logic second;

  _PairPayload({String name = 'pairPayload'})
      : super([
          Logic(name: 'first', width: 4),
          Logic(name: 'second', width: 4),
        ], name: name) {
    first = elements[0];
    second = elements[1];
  }

  _PairPayload._clone(super.elements, {required super.name}) {
    first = elements[0];
    second = elements[1];
  }

  @override
  _PairPayload clone({String? name}) =>
      _PairPayload._clone(elements.map((element) => element.clone()),
          name: name ?? this.name);
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('returns tagged state after the configured register-backed latency',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final write = ReadyAndValidInterface<Tagged<Logic>>(
        Tagged(Logic(name: 'data', width: 16), tagWidth: 2));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final lookupEnable = Logic();
    final lookupTag = Logic(width: 2);
    final table = TaggedStateTable(
      clk: clk,
      reset: reset,
      write: write,
      release: release,
      lookupEnable: lookupEnable,
      lookupTag: lookupTag,
      capacity: 3,
      readLatency: 2,
    );
    await table.build();
    unawaited(Simulator.run());

    reset.inject(1);
    write.valid.inject(0);
    release.valid.inject(0);
    lookupEnable.inject(0);
    lookupTag.inject(1);
    await clk.nextPosedge;
    reset.inject(0);

    write.valid.inject(1);
    write.data.tag.inject(1);
    write.data.data.inject(0x1234);
    await clk.nextPosedge;
    write.valid.inject(0);
    expect(table.allocatedCount.value.toInt(), 1);
    expect(table.allocatedTags.value.toInt(), 0x2,
        reason: 'the sidecar bitmap must identify the allocated tag');

    write.valid.inject(1);
    write.data.data.inject(0x5678);
    lookupEnable.inject(1);
    await clk.nextPosedge;
    write.valid.inject(0);
    lookupEnable.inject(0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(table.lookupResponseValid.value, LogicValue.one);
    expect(table.lookupValid.value, LogicValue.one);
    expect(table.lookupData.value.toInt(), 0x1234,
        reason: 'register-backed storage declares read-first collisions');

    lookupEnable.inject(1);
    await clk.nextPosedge;
    lookupEnable.inject(0);
    expect(table.lookupResponseValid.value, LogicValue.zero);
    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(table.lookupResponseValid.value, LogicValue.one);
    expect(table.lookupValid.value, LogicValue.one);
    expect(table.lookupData.value.toInt(), 0x5678);

    lookupEnable.inject(1);
    lookupTag.inject(2);
    await clk.nextPosedge;
    lookupEnable.inject(0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(table.lookupResponseValid.value, LogicValue.one);
    expect(table.lookupValid.value, LogicValue.zero);

    release.valid.inject(1);
    release.data.tag.inject(1);
    await clk.nextPosedge;
    release.valid.inject(0);
    expect(table.allocatedTags.value.toInt(), 0,
        reason: 'releasing a tag must clear the allocation sidecar');
    lookupEnable.inject(1);
    lookupTag.inject(1);
    await clk.nextPosedge;
    lookupEnable.inject(0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(table.lookupResponseValid.value, LogicValue.one);
    expect(table.lookupValid.value, LogicValue.zero,
        reason: 'a lookup after release must mask stale SRAM payload data');

    lookupEnable.inject(1);
    lookupTag.inject(3);
    await Simulator.tick();
    expect(table.invalidLookup.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('packs and returns a typed payload through synchronous storage',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final write = ReadyAndValidInterface<Tagged<_PairPayload>>(
        Tagged(_PairPayload(), tagWidth: 1));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 1));
    final lookupEnable = Logic();
    final lookupTag = Logic();
    final table = TaggedStateTable<_PairPayload>(
      clk: clk,
      reset: reset,
      write: write,
      release: release,
      lookupEnable: lookupEnable,
      lookupTag: lookupTag,
      capacity: 2,
    );
    await table.build();
    unawaited(Simulator.run());

    reset.inject(1);
    write.valid.inject(0);
    release.valid.inject(0);
    lookupEnable.inject(0);
    lookupTag.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    write.valid.inject(1);
    write.data.tag.inject(0);
    write.data.data.first.inject(3);
    write.data.data.second.inject(12);
    await clk.nextPosedge;
    write.valid.inject(0);
    lookupEnable.inject(1);
    await clk.nextPosedge;
    lookupEnable.inject(0);
    await clk.nextNegedge;
    expect(table.lookupResponseValid.value, LogicValue.one);
    expect(table.lookupValid.value, LogicValue.one);
    expect(table.lookupData.first.value.toInt(), 3);
    expect(table.lookupData.second.value.toInt(), 12);
    await Simulator.endSimulation();
  });

  test('binds the same tagged controller to an external 1R1W SRAM', () async {
    final write = ReadyAndValidInterface<Tagged<Logic>>(
        Tagged(Logic(name: 'data', width: 32), tagWidth: 4));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 4));
    final table = TaggedStateTable(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      write: write,
      release: release,
      lookupEnable: Logic(name: 'lookupEnable'),
      lookupTag: Logic(name: 'lookupTag', width: 4),
      capacity: 16,
      memoryFunctor: externalSynchronousRamFunctor(
          definitionName: 'target_tagged_state_sram_1r1w',
          supportedReadUnderWrite: const {
            SynchronousRamReadUnderWrite.readFirst
          }),
    );
    await table.build();

    final systemVerilog = table.dumpSystemVerilog();
    expect(systemVerilog, contains('target_tagged_state_sram_1r1w #('));
    expect(systemVerilog, contains('.DEPTH(16)'));
    expect(systemVerilog, contains('.WIDTH(32)'));
    expect(systemVerilog, contains('.READ_LATENCY(1)'));
    expect(
        RegExp(r'module\s+target_tagged_state_sram_1r1w')
            .hasMatch(systemVerilog),
        isFalse);
  });

  test('derives storage identity from a custom implementation', () async {
    final write = ReadyAndValidInterface<Tagged<Logic>>(
        Tagged(Logic(name: 'data', width: 8), tagWidth: 1));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 1));
    final table = TaggedStateTable(
        clk: Logic(),
        reset: Logic(),
        write: write,
        release: release,
        lookupEnable: Logic(),
        lookupTag: Logic(),
        capacity: 2,
        memoryFunctor: externalSynchronousRamFunctor(
            definitionName: 'target_sram',
            supportedReadUnderWrite: const {
              SynchronousRamReadUnderWrite.readFirst
            }));
    await table.build();

    expect(table.definitionName, contains('_Starget_sram'));
    expect(table.memoryBinding.identity, 'target_sram');
  });
}
