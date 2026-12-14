// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// decode_status_test.dart
// Tests for shared decoder status contracts.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../environment/icarus_test_utils.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('block status preserves shape through typed RTL ports', () async {
    final status = BlockDecodeStatus(
      Logic(name: 'data', width: 8),
      syndromeWidth: 4,
      correctionCountWidth: 3,
    );
    final fixture = _BlockStatusPassthrough(status);
    await fixture.build();

    expect(fixture.status.syndromeWidth, 4);
    expect(fixture.status.correctionCountWidth, 3);
    expect(fixture.status.clone(name: 'clone').name, 'clone');

    final vectors = [
      Vector({'status': 0}, {'statusOut': 0}),
      Vector({'status': 0x1ffff}, {'statusOut': 0x1ffff}),
      Vector({'status': 0x12a55}, {'statusOut': 0x12a55}),
    ];
    await SimCompare.checkFunctionalVector(fixture, vectors);
    checkIverilogVector(fixture, vectors);
  });

  test('iterative status preserves shape through typed RTL ports', () async {
    final status = IterativeDecodeStatus(iterationCountWidth: 5);
    final fixture = _IterativeStatusPassthrough(status);
    await fixture.build();

    expect(fixture.status.iterationCountWidth, 5);
    expect(fixture.status.clone().iterationCountWidth, 5);

    final vectors = [
      Vector({'status': 0}, {'statusOut': 0}),
      Vector({'status': 0xff}, {'statusOut': 0xff}),
      Vector({'status': 0x45}, {'statusOut': 0x45}),
    ];
    await SimCompare.checkFunctionalVector(fixture, vectors);
    checkIverilogVector(fixture, vectors);
  });

  test('status widths must be positive', () {
    expect(
      () => BlockDecodeStatus(
        Logic(width: 8),
        syndromeWidth: 0,
        correctionCountWidth: 1,
      ),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => BlockDecodeStatus(
        Logic(width: 8),
        syndromeWidth: 1,
        correctionCountWidth: 0,
      ),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => IterativeDecodeStatus(iterationCountWidth: 0),
      throwsA(isA<RohdHclException>()),
    );
  });

  test('Hamming receiver exposes the shared block status view', () async {
    final transmitter = HammingEccTransmitter(
      Logic(width: 4)..put(0xb),
      hammingType: HammingType.secded,
    );
    final receiver = HammingEccReceiver(
      transmitter.transmission ^ Const(1, width: 8),
      hammingType: HammingType.secded,
    );
    await receiver.build();

    expect(receiver.originalData.value.toInt(), 0xa);
    expect(receiver.decodeStatus.data, isNot(same(receiver.correctedData)));
    expect(receiver.decodeStatus.data.value.toInt(), 0xb);
    expect(receiver.decodeStatus.data.value, receiver.correctedData!.value);
    expect(receiver.decodeStatus.syndrome.value, receiver.syndrome.value);
    expect(receiver.decodeStatus.errorDetected.value.toBool(), isTrue);
    expect(receiver.decodeStatus.corrected.value.toBool(), isTrue);
    expect(receiver.decodeStatus.uncorrectable.value.toBool(), isFalse);
    expect(receiver.decodeStatus.correctionCount.value.toInt(), 1);
  });

  test('typed Hamming status and mask cross a nested adapter boundary',
      () async {
    final fixture = _TypedHammingLink();
    await fixture.build();
    final vectors = [
      Vector(
        {'word': 0x96, 'mask': 0x1, 'readyIn': 0},
        {'result': 0x96, 'corrected': 1, 'readyOut': 0, 'validOut': 1},
      ),
      Vector(
        {'word': 0x96, 'mask': 0, 'readyIn': 1},
        {'result': 0x96, 'corrected': 0, 'readyOut': 1, 'validOut': 1},
      ),
    ];
    await SimCompare.checkFunctionalVector(fixture, vectors);
    checkIverilogVector(fixture, vectors);
  });
}

class _Word extends LogicStructure {
  Logic get low => elements[0];
  Logic get high => elements[1];

  _Word({String name = 'word'})
      : super([Logic(name: 'low', width: 4), Logic(name: 'high', width: 4)],
            name: name);

  @override
  _Word clone({String? name}) => _Word(name: name ?? this.name);
}

class _TypedHammingLink extends Module {
  _TypedHammingLink() {
    final word = addTypedInput('word', _Word());
    final mask = addInput('mask', Logic(width: 13), width: 13);
    final ready = addInput('readyIn', Logic());
    final input = ReadyAndValidInterface(word)..valid.gets(Const(1));
    final output = ReadyAndValidInterface(_Word(name: 'outputWord'))
      ..ready.gets(ready);
    final adapter = ReadyValidHammingEccAdapter<_Word>(
      upstream: input,
      downstream: output,
      errorMask: mask,
    );
    final statusData = adapter.decodeStatus.data;
    addOutput('result', width: 8) <=
        [statusData.low, statusData.high].rconcat();
    addOutput('corrected') <= adapter.decodeStatus.corrected;
    addOutput('readyOut') <= input.ready;
    addOutput('validOut') <= output.valid;
  }
}

class _BlockStatusPassthrough extends Module {
  late final BlockDecodeStatus status;

  _BlockStatusPassthrough(BlockDecodeStatus status)
      : super(
          definitionName: 'BlockStatusPassthrough_S${status.syndromeWidth}_'
              'C${status.correctionCountWidth}_D${status.data.width}',
        ) {
    final localStatus = addTypedInput('status', status);
    this.status = addTypedOutput('statusOut', status.clone);
    this.status <= localStatus;
  }
}

class _IterativeStatusPassthrough extends Module {
  late final IterativeDecodeStatus status;

  _IterativeStatusPassthrough(IterativeDecodeStatus status)
      : super(
          definitionName:
              'IterativeStatusPassthrough_I${status.iterationCountWidth}',
        ) {
    final localStatus = addTypedInput('status', status);
    this.status = addTypedOutput('statusOut', status.clone);
    this.status <= localStatus;
  }
}
