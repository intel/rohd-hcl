// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_multi_metadata_table_test.dart
// Tests ordered direct-index typed metadata storage.
//
// 2026 September 24
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Metadata extends LogicStructure {
  late final Logic payload;
  late final Logic state;

  _Metadata({String name = 'metadata'})
      : super([
          Logic(name: 'payload', width: 4),
          Logic(name: 'state'),
        ], name: name) {
    payload = elements[0];
    state = elements[1];
  }

  _Metadata._clone(super.elements, {required super.name}) {
    payload = elements[0];
    state = elements[1];
  }

  @override
  _Metadata clone({String? name}) =>
      _Metadata._clone(elements.map((element) => element.clone()),
          name: name ?? this.name);
}

class _MetadataTableHarness extends Module {
  _MetadataTableHarness(
    Logic clk,
    Logic reset,
    List<ReadyValidInterface<Tagged<_Metadata>>> writes,
    List<Logic> lookupTags,
  ) : super(name: 'metadataTableHarness') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    final localLookupTags = [
      for (var port = 0; port < lookupTags.length; port++)
        addInput('lookupTag$port', lookupTags[port], width: 2),
    ];
    final table = ReadyValidMultiMetadataTable<_Metadata>(
      clk: clk,
      reset: reset,
      writes: writes,
      lookupTags: localLookupTags,
      capacity: 3,
    );
    final lookup = addTypedOutput(
      'lookup',
      ({name = 'lookup'}) => _Metadata(name: name),
    );
    lookup <= table.lookupData.first;
    final registeredEntry = addTypedOutput(
      'registeredEntry',
      ({name = 'registeredEntry'}) => _Metadata(name: name),
    );
    registeredEntry <= table.registeredEntryData[1];
  }
}

void main() {
  tearDown(Simulator.reset);

  test('model-backed metadata matches four-state flop behavior', () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(0);
    final enables = List.generate(2, (_) => Logic()..put(0));
    final tags = List.generate(2, (_) => Logic(width: 2)..put(0));
    final data = List.generate(2, (_) => Logic(width: 5)..put(0));
    final lookup = Logic(width: 2)..put(0);
    ReadyValidMultiMetadataTable<_Metadata> build(
        RegisterFileFunctor? storage) {
      final writes = List.generate(2, (lane) {
        final write = ReadyAndValidInterface(
            Tagged(_Metadata(name: 'input$lane'), tagWidth: 2));
        write.valid <= enables[lane];
        write.data.tag <= tags[lane];
        write.data.data <= data[lane];
        return write;
      });
      return ReadyValidMultiMetadataTable(
        clk: clk,
        reset: reset,
        writes: writes,
        lookupTags: [lookup],
        capacity: 3,
        writeMasks: [LogicValue.ofInt(15, 5), LogicValue.ofInt(31, 5)],
        resetValue: LogicValue.ofInt(9, 5),
        storageImplementation: storage,
      );
    }

    final flop = build(null);
    final model = build(registerFileModelFunctor);
    await flop.build();
    await model.build();
    void compare(int cycle, String phase) {
      for (var index = 0; index < 3; index++) {
        expect(model.registeredEntryData[index].value,
            flop.registeredEntryData[index].value,
            reason: '$cycle $phase registered entry $index');
        expect(model.entryData[index].value, flop.entryData[index].value,
            reason: '$cycle $phase forwarded entry $index');
      }
      expect(model.lookupData.single.value, flop.lookupData.single.value,
          reason: '$cycle $phase lookup');
      expect(model.registeredLookupData.single.value,
          flop.registeredLookupData.single.value,
          reason: '$cycle $phase registered lookup');
      expect(model.invalidWrites.value, flop.invalidWrites.value);
      expect(model.invalidLookups.value, flop.invalidLookups.value);
    }

    final random = Random(1977);
    final bits = ['0', '1', 'x', 'z'];
    final addresses = ['00', '01', '10', '11', '0x', 'z0'];
    final values = ['00000', '01001', '10110', '10x1z'];
    for (var cycle = 0; cycle < 80; cycle++) {
      final time = 2 + cycle * 5;
      Simulator.registerAction(time, () {
        reset.put(cycle == 0 ? 1 : 0);
        for (var lane = 0; lane < 2; lane++) {
          enables[lane].put(LogicValue.ofString(
              bits[cycle == 0 ? 0 : random.nextInt(bits.length)]));
          tags[lane].put(
              LogicValue.ofString(addresses[random.nextInt(addresses.length)]));
          data[lane]
              .put(LogicValue.ofString(values[random.nextInt(values.length)]));
        }
        lookup.put(
            LogicValue.ofString(addresses[random.nextInt(addresses.length)]));
      });
      Simulator.registerAction(time + 1, () {
        compare(cycle, 'before');
        clk.put(1);
      });
      Simulator.registerAction(time + 2, () {
        compare(cycle, 'after');
        clk.put(0);
      });
    }
    await Simulator.run();
  });

  test('builds inside a parent harness with typed lookup output', () async {
    final harness = _Fixture().harness;
    await harness.build();

    expect(harness.inputs.containsKey('clk'), isTrue);
    expect(harness.outputs.containsKey('lookup'), isTrue);
    expect(harness.outputs.containsKey('registeredEntry'), isTrue);
  });

  for (final (label, storage) in [
    ('flops', null),
    ('model', registerFileModelFunctor),
  ]) {
    test(
        'applies writes in lane order and exposes same-cycle metadata '
        'with $label', () async {
      final fixture = _Fixture(storageImplementation: storage);
      await fixture.buildAndReset();
      if (storage == null) {
        expect(fixture.table.dumpSystemVerilog(),
            contains('module ReadyValidMultiMetadataTable_'));
      }

      fixture
        ..offer(0, tag: 1, value: 3, state: 0)
        ..offer(1, tag: 1, value: 12, state: 1)
        ..lookupTags[0].inject(1);
      await Simulator.tick();
      expect(fixture.table.lookupData[0].payload.value,
          equals(LogicValue.ofInt(12, 4)));
      expect(fixture.table.lookupData[0].state.value, equals(LogicValue.one));
      expect(fixture.table.registeredLookupData[0].payload.value,
          equals(LogicValue.ofInt(9, 4)));
      expect(fixture.table.entryData[1].payload.value,
          equals(LogicValue.ofInt(12, 4)));
      expect(fixture.table.registeredEntryData[1].payload.value,
          equals(LogicValue.ofInt(9, 4)));

      await fixture.clk.nextPosedge;
      fixture.clearOffers();
      await fixture.clk.nextNegedge;
      expect(fixture.table.lookupData[0].payload.value,
          equals(LogicValue.ofInt(12, 4)));
      expect(fixture.table.lookupData[0].state.value, equals(LogicValue.one));
      expect(fixture.table.registeredEntryData[1].payload.value,
          equals(LogicValue.ofInt(12, 4)));

      fixture
        ..offer(0, tag: 1, value: 5, state: 0)
        ..lookupTags[0].inject(1);
      await Simulator.tick();
      expect(fixture.table.lookupData[0].payload.value,
          equals(LogicValue.ofInt(5, 4)));
      expect(fixture.table.lookupData[0].state.value, equals(LogicValue.one),
          reason: 'The lane mask preserves the unselected state bit.');

      fixture
        ..offer(0, tag: 3, value: 1, state: 0)
        ..lookupTags[1].inject(3);
      await Simulator.tick();
      expect(fixture.table.invalidWrites.value[0], LogicValue.one);
      expect(fixture.table.invalidLookups.value[1], LogicValue.one);
      await Simulator.endSimulation();
    });
  }
}

class _Fixture {
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final writes = List.generate(
    2,
    (lane) => ReadyAndValidInterface<Tagged<_Metadata>>(
      Tagged(_Metadata(name: 'writeData$lane'), tagWidth: 2),
    ),
  );
  final lookupTags = List.generate(2, (_) => Logic(width: 2));
  late final ReadyValidMultiMetadataTable<_Metadata> table;
  late final _MetadataTableHarness harness;

  _Fixture({RegisterFileFunctor? storageImplementation}) {
    table = ReadyValidMultiMetadataTable<_Metadata>(
      clk: clk,
      reset: reset,
      writes: writes,
      lookupTags: lookupTags,
      capacity: 3,
      storageImplementation: storageImplementation,
      writeMasks: [
        LogicValue.ofInt(0x0f, 5),
        LogicValue.ofInt(0x1f, 5),
      ],
      resetValue: LogicValue.ofInt(9, 5),
    );
    harness = _MetadataTableHarness(
      Logic(),
      Logic(),
      List.generate(
        2,
        (lane) => ReadyAndValidInterface<Tagged<_Metadata>>(
          Tagged(_Metadata(name: 'harnessWrite$lane'), tagWidth: 2),
        ),
      ),
      List.generate(2, (_) => Logic(width: 2)),
    );
  }

  Future<void> buildAndReset() async {
    await table.build();
    unawaited(Simulator.run());
    reset.inject(1);
    clearOffers();
    for (final tag in lookupTags) {
      tag.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);
  }

  void offer(int lane,
      {required int tag, required int value, required int state}) {
    writes[lane]
      ..valid.inject(1)
      ..data.tag.inject(tag)
      ..data.data.payload.inject(value)
      ..data.data.state.inject(state);
  }

  void clearOffers() {
    for (final write in writes) {
      write
        ..valid.inject(0)
        ..data.tag.inject(0)
        ..data.data.payload.inject(0)
        ..data.data.state.inject(0);
    }
  }
}
