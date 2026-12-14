// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// multi_metadata_table_core_test.dart
// Tests direct and ready/valid metadata writes, masks, and lookups.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../../environment/icarus_test_utils.dart';

class _Metadata extends LogicStructure {
  _Metadata({String name = 'metadata'})
      : super([
          Logic(name: 'payload', width: 4),
          Logic(name: 'state'),
        ], name: name);

  _Metadata._clone(super.elements, {required super.name});

  @override
  _Metadata clone({String? name}) =>
      _Metadata._clone(elements.map((element) => element.clone()),
          name: name ?? this.name);
}

class _DomainLogic extends Logic implements PayloadShapeMetadata {
  @override
  final String payloadShapeMetadata;

  _DomainLogic(this.payloadShapeMetadata, {super.name = 'data'})
      : super(width: 5);

  @override
  _DomainLogic clone({String? name}) =>
      _DomainLogic(payloadShapeMetadata, name: name ?? this.name);
}

class _MetadataHarness extends Module {
  _MetadataHarness({required bool readyValid})
      : super(
            definitionName:
                'MultiMetadataTableHarness_${readyValid ? 'RV' : 'Core'}') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final writes = [
      for (var lane = 0; lane < 2; lane++) addInput('write$lane', Logic()),
    ];
    final writeData = [
      for (var lane = 0; lane < 2; lane++)
        Tagged(_Metadata(name: 'metadata$lane'), tagWidth: 2),
    ];
    for (var lane = 0; lane < 2; lane++) {
      writeData[lane].tag <= addInput('tag$lane', Logic(width: 2), width: 2);
      writeData[lane].data <= addInput('data$lane', Logic(width: 5), width: 5);
    }
    final lookupTags = [addInput('lookupTag', Logic(width: 2), width: 2)];
    final masks = [LogicValue.ofInt(0x0f, 5), LogicValue.ofInt(0x1f, 5)];
    final resetValue = LogicValue.ofInt(9, 5);

    final Module table;
    final Logic alwaysReady;
    final _Metadata lookup;
    final _Metadata registeredLookup;
    final _Metadata entry;
    final _Metadata registeredEntry;
    if (readyValid) {
      final channels = [
        for (var lane = 0; lane < 2; lane++)
          ReadyAndValidInterface(writeData[lane])..valid.gets(writes[lane]),
      ];
      final shell = ReadyValidMultiMetadataTable<_Metadata>(
        clk: clk,
        reset: reset,
        writes: channels,
        lookupTags: lookupTags,
        capacity: 3,
        writeMasks: masks,
        resetValue: resetValue,
      );
      table = shell;
      alwaysReady = channels[0].ready & channels[1].ready;
      lookup = shell.lookupData.single;
      registeredLookup = shell.registeredLookupData.single;
      entry = shell.entryData[1];
      registeredEntry = shell.registeredEntryData[1];
    } else {
      final core = MultiMetadataTable<_Metadata>(
        clk: clk,
        reset: reset,
        writes: writes,
        writeData: writeData,
        lookupTags: lookupTags,
        capacity: 3,
        writeMasks: masks,
        resetValue: resetValue,
      );
      table = core;
      // The core's writes have no admission condition.
      alwaysReady = Const(1);
      lookup = core.lookupData.single;
      registeredLookup = core.registeredLookupData.single;
      entry = core.entryData[1];
      registeredEntry = core.registeredEntryData[1];
    }

    addOutput('alwaysReady') <= alwaysReady;
    addOutput('lookupPayload', width: 4) <= lookup.elements[0];
    addOutput('lookupState') <= lookup.elements[1];
    addOutput('registeredLookup', width: 5) <= registeredLookup;
    addOutput('entry1', width: 5) <= entry;
    addOutput('registeredEntry1', width: 5) <= registeredEntry;
    for (final name in ['invalidWrites', 'invalidLookups']) {
      final status = table.output(name);
      addOutput(name, width: status.width) <= status;
    }
  }
}

void main() {
  tearDown(Simulator.reset);

  for (final readyValid in [false, true]) {
    final boundary = readyValid ? 'ready/valid' : 'direct actions';
    test('$boundary apply masked writes in lane order', () async {
      final dut = _MetadataHarness(readyValid: readyValid);
      await dut.build();
      final unknown = LogicValue.ofString('1x0z1');
      final vectors = [
        Vector({
          'clk': 0,
          'reset': 1,
          'write0': 0,
          'tag0': 1,
          'data0': 0x13,
          'write1': 0,
          'tag1': 1,
          'data1': 0x1c,
          'lookupTag': 1,
        }, {}),
        Vector({'clk': 1}, {'registeredLookup': 9, 'entry1': 9}),
        // The later lane replaces the earlier lane's write to the same tag.
        Vector({
          'clk': 0,
          'reset': 0,
          'write0': 1,
          'write1': 1
        }, {
          'alwaysReady': 1,
          'lookupPayload': 0xc,
          'lookupState': 1,
          'entry1': 0x1c,
          'registeredLookup': 9,
          'registeredEntry1': 9,
          'invalidWrites': 0,
        }),
        Vector({'clk': 1}, {'registeredLookup': 0x1c}),
        // A lane's mask keeps the bits it does not select.
        Vector({'clk': 0, 'write1': 0, 'data0': 0x05},
            {'lookupPayload': 5, 'lookupState': 1, 'registeredEntry1': 0x1c}),
        Vector({'clk': 1}, {'registeredLookup': 0x15}),
        // An out-of-range write is reported and changes no entry.
        Vector({
          'clk': 0,
          'tag0': 3,
          'data0': 0x0a,
          'lookupTag': 3
        }, {
          'alwaysReady': 1,
          'invalidWrites': 1,
          'invalidLookups': 1,
          'lookupPayload': 0,
          'entry1': 0x15,
        }),
        Vector({'clk': 1}, {'registeredEntry1': 0x15}),
        // The last entry stores a payload with unknown bits.
        Vector({
          'clk': 0,
          'write0': 0,
          'write1': 1,
          'tag1': 2,
          'data1': unknown,
          'lookupTag': 2,
        }, {
          'invalidWrites': 0,
          'invalidLookups': 0,
          'registeredLookup': 9,
        }),
        Vector({'clk': 1}, {'registeredLookup': LogicValue.ofString('1x0x1')}),
        Vector({'clk': 0, 'write1': 0, 'reset': 1}, {}),
        Vector({'clk': 1}, {'registeredLookup': 9, 'registeredEntry1': 9}),
      ];
      await SimCompare.checkFunctionalVector(dut, vectors);
      checkIverilogVector(dut, vectors);
    });
  }

  test('rejects mismatched lanes and incompatible same-width schemas', () {
    MultiMetadataTable<Logic> create(List<Logic> payloads,
            {int? actions, List<LogicValue>? writeMasks}) =>
        MultiMetadataTable<Logic>(
          clk: Logic(),
          reset: Logic(),
          writes: List.generate(actions ?? payloads.length, (_) => Logic()),
          writeData: [
            for (final payload in payloads) Tagged<Logic>(payload, tagWidth: 1),
          ],
          lookupTags: [Logic()],
          capacity: 2,
          writeMasks: writeMasks,
        );
    Logic packed() => Logic(name: 'data', width: 5);

    expect(() => create([_DomainLogic('a'), packed()]), returnsNormally);
    expect(() => create([_DomainLogic('a'), packed(), _DomainLogic('b')]),
        throwsArgumentError);
    expect(() => create([packed()], actions: 2), throwsArgumentError);
    expect(() => create([packed()], writeMasks: [LogicValue.ofInt(1, 4)]),
        throwsArgumentError);
    expect(create([packed(), _DomainLogic('a')]).definitionName,
        create([packed(), _DomainLogic('b')]).definitionName);
  });
}
