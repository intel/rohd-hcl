// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// typed_tagged_storage_test.dart
// Tests typed payloads in tagged memory state and response routing.
//
// 2026 November 16
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Domain extends Logic implements PayloadShapeMetadata {
  @override
  final String payloadShapeMetadata;

  _Domain(this.payloadShapeMetadata, {super.name}) : super(width: 8);

  @override
  _Domain clone({String? name}) =>
      _Domain(payloadShapeMetadata, name: name ?? this.name);
}

class _BadClone extends Logic implements PayloadShapeMetadata {
  @override
  final String payloadShapeMetadata;

  _BadClone(this.payloadShapeMetadata, {super.name}) : super(width: 8);

  @override
  _BadClone clone({String? name}) =>
      _BadClone('changed', name: name ?? this.name);
}

class _Payload extends LogicStructure {
  _Payload({String? name})
      : super([Logic(name: 'low', width: 4), Logic(name: 'high', width: 4)],
            name: name ?? 'data');

  @override
  _Payload clone({String? name}) => _Payload(name: name ?? this.name);
}

ReadyValidInterface<TagRelease> _release() =>
    ReadyAndValidInterface(TagRelease(tagWidth: 1));

Module _taggedTable(Logic payload, {required bool synchronous}) {
  final write = ReadyAndValidInterface(Tagged<Logic>(payload, tagWidth: 1));
  if (synchronous) {
    return TaggedStateTable<Logic>(
      clk: Logic(),
      reset: Logic(),
      write: write,
      release: _release(),
      lookupEnable: Logic(),
      lookupTag: Logic(),
      capacity: 2,
    );
  }
  return CombinationalTaggedStateTable<Logic>(
    clk: Logic(),
    reset: Logic(),
    write: write,
    release: _release(),
    lookupTag: Logic(),
    capacity: 2,
  );
}

Module _missTable(Logic metadata, {required bool synchronous}) {
  final acquire = ReadyAndValidInterface(MissStatusEntry<Logic>(
    metadata,
    lineAddressWidth: 4,
    transactionTagWidth: 2,
    mergeCountWidth: 2,
  ));
  if (synchronous) {
    return MissStatusTable<Logic>(
      clk: Logic(),
      reset: Logic(),
      acquire: acquire,
      release: _release(),
      issue: _release(),
      complete: _release(),
      lookupEnable: Logic(),
      lookupLineAddress: Logic(width: 4),
      capacity: 2,
      maximumMerges: 2,
    );
  }
  return CombinationalMissStatusTable<Logic>(
    clk: Logic(),
    reset: Logic(),
    acquire: acquire,
    release: _release(),
    issue: _release(),
    complete: _release(),
    lookupLineAddress: Logic(width: 4),
    capacity: 2,
    maximumMerges: 2,
  );
}

class _TaggedTableHarness extends Module {
  _TaggedTableHarness() {
    final write =
        ReadyAndValidInterface(Tagged<Logic>(_Payload(), tagWidth: 1));
    write.valid <= addInput('valid', Logic());
    write.data.tag <= addInput('writeTag', Logic());
    write.data.data <= addInput('dataIn', Logic(width: 8), width: 8);
    final release = _release();
    release.valid <= Const(0);
    release.data.tag <= Const(0);
    final table = CombinationalTaggedStateTable<Logic>(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      write: write,
      release: release,
      lookupTag: addInput('lookupTag', Logic()),
      capacity: 2,
    );
    addOutput('dataOut', width: 8) <= table.lookupData;
    addOutput('lookupValid') <= table.lookupValid;
  }
}

class _MissTableHarness extends Module {
  _MissTableHarness() {
    final acquire = ReadyAndValidInterface(MissStatusEntry<Logic>(
      _Payload(),
      lineAddressWidth: 4,
      transactionTagWidth: 2,
      mergeCountWidth: 2,
    ));
    acquire.valid <= addInput('valid', Logic());
    acquire.data.metadata <= addInput('dataIn', Logic(width: 8), width: 8);
    acquire.data.lineAddress <= Const(5, width: 4);
    acquire.data.transactionTag <= Const(0, width: 2);
    acquire.data.mergeCount <= Const(0, width: 2);
    acquire.data.issued <= Const(0);
    acquire.data.completed <= Const(0);
    ReadyValidInterface<TagRelease> inactiveRelease() {
      final channel = _release();
      channel.valid <= Const(0);
      channel.data.tag <= Const(0);
      return channel;
    }

    final table = CombinationalMissStatusTable<Logic>(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      acquire: acquire,
      release: inactiveRelease(),
      issue: inactiveRelease(),
      complete: inactiveRelease(),
      lookupLineAddress: Const(5, width: 4),
      capacity: 2,
      maximumMerges: 2,
    );
    addOutput('ready') <= acquire.ready;
    addOutput('dataOut', width: 8) <= table.lookupState.metadata;
    addOutput('lookupHit') <= table.lookupHit;
  }
}

ReadyValidMemoryPortArbiter _arbiter(Logic response,
        {int addressWidth = 2, Logic? secondResponse}) =>
    ReadyValidMemoryPortArbiter(
      clk: Logic(),
      reset: Logic(),
      readRequests: [
        ReadyAndValidInterface<Logic>(Logic(width: addressWidth)),
        if (secondResponse != null)
          ReadyAndValidInterface<Logic>(Logic(width: addressWidth)),
      ],
      readResponses: [
        ReadyAndValidInterface<Logic>(response),
        if (secondResponse != null)
          ReadyAndValidInterface<Logic>(secondResponse),
      ],
      writeRequests: [],
      depth: 2,
      maximumOutstandingReads: 1,
    );

void main() {
  tearDown(Simulator.reset);

  for (final synchronous in [false, true]) {
    test('tagged and miss tables preserve payload schemas: sync=$synchronous',
        () async {
      for (final create in [
        (Logic value) => _taggedTable(value, synchronous: synchronous),
        (Logic value) => _missTable(value, synchronous: synchronous),
      ]) {
        expect(() => create(_BadClone('a', name: 'data')),
            throwsA(isA<Exception>()));
        final first = create(_Domain('a', name: 'data'));
        final second = create(_Domain('b', name: 'data'));
        expect(first.definitionName, isNot(second.definitionName));
        final structured = create(_Payload());
        if (structured is TaggedStateTable<Logic>) {
          expect(structured.lookupData, isA<_Payload>());
        } else if (structured is CombinationalTaggedStateTable<Logic>) {
          expect(structured.lookupData, isA<_Payload>());
        } else if (structured is MissStatusTable<Logic>) {
          expect(structured.lookupState.metadata, isA<_Payload>());
        } else if (structured is CombinationalMissStatusTable<Logic>) {
          expect(structured.lookupState.metadata, isA<_Payload>());
        }
        await structured.build();
        SimCompare.checkIverilogVector(structured, [], buildOnly: true);
      }
    });
  }

  test('tagged state preserves four-state structured data in RTL', () async {
    final dut = _TaggedTableHarness();
    await dut.build();
    final value = LogicValue.ofString('10xz0101');
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'valid': 0,
        'writeTag': 1,
        'lookupTag': 1,
        'dataIn': 0,
      }, {}),
      Vector({'clk': 1}, {'lookupValid': 0}),
      Vector({'clk': 0, 'reset': 0, 'valid': 1, 'dataIn': value}, {}),
      Vector({'clk': 1}, {'lookupValid': 1, 'dataOut': value}),
      Vector({'clk': 0, 'valid': 0, 'dataIn': 0}, {'dataOut': value}),
      Vector({'clk': 1}, {'lookupValid': 1, 'dataOut': value}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('miss metadata preserves four-state structured data in RTL', () async {
    final dut = _MissTableHarness();
    await dut.build();
    final value = LogicValue.ofString('10xz0101');
    final vectors = [
      Vector({'clk': 0, 'reset': 1, 'valid': 0, 'dataIn': 0}, {}),
      Vector({'clk': 1}, {'lookupHit': 0}),
      Vector({'clk': 0, 'reset': 0, 'valid': 1, 'dataIn': value}, {'ready': 1}),
      Vector({'clk': 1}, {'lookupHit': 1, 'dataOut': value}),
      Vector({'clk': 0, 'valid': 0, 'dataIn': 0}, {'dataOut': value}),
      Vector({'clk': 1}, {'lookupHit': 1, 'dataOut': value}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('memory arbiter identifies widths and response schemas', () async {
    expect(_arbiter(_Domain('a', name: 'data')).definitionName,
        isNot(_arbiter(_Domain('b', name: 'data')).definitionName));
    expect(_arbiter(Logic(width: 8)).definitionName,
        isNot(_arbiter(Logic(width: 8), addressWidth: 3).definitionName));
    expect(_arbiter(Logic(width: 8)).definitionName,
        isNot(_arbiter(Logic(width: 9)).definitionName));
    expect(() => _arbiter(_BadClone('a', name: 'data')),
        throwsA(isA<Exception>()));
    final structured = _arbiter(_Payload());
    await structured.build();
    SimCompare.checkIverilogVector(structured, [], buildOnly: true);
    // Clients read the same stored words, so their schemas must agree.
    expect(
        () => _arbiter(_Domain('a', name: 'data'),
            secondResponse: _Domain('b', name: 'data')),
        throwsArgumentError);
    final shared = _arbiter(_Domain('a', name: 'data'),
        secondResponse: _Domain('a', name: 'data'));
    await shared.build();
    SimCompare.checkIverilogVector(shared, [], buildOnly: true);
  });
}
