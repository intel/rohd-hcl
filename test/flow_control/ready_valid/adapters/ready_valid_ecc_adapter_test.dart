// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_ecc_adapter_test.dart
// Tests for Ready Valid Ecc Adapter.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('protects ready/valid payloads and preserves backpressure', () async {
    final inputData = Logic(width: 8);
    final errorMask = Logic(width: 13);
    final upstream = ReadyAndValidInterface(inputData);
    final downstream = ReadyAndValidInterface(Logic(width: 8));
    final adapter = ReadyValidHammingEccAdapter(
      upstream: upstream,
      downstream: downstream,
      errorMask: errorMask,
    );
    await adapter.build();
    unawaited(Simulator.run());

    upstream.valid.inject(1);
    inputData.inject(0xa5);
    errorMask.inject(0);
    downstream.ready.inject(0);
    await Simulator.tick();
    expect(downstream.valid.value, LogicValue.one);
    expect(upstream.ready.value, LogicValue.zero);

    downstream.ready.inject(1);
    errorMask.inject(1 << 3);
    await Simulator.tick();
    expect(upstream.ready.value, LogicValue.one);
    expect(downstream.data.value.toInt(), 0xa5,
        reason: 'single-bit transport corruption must be corrected');
    expect(adapter.decodeStatus.corrected.value, LogicValue.one);
    expect(adapter.decodeStatus.uncorrectable.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('reports a double-bit transport fault without changing handshake',
      () async {
    final inputData = Logic(width: 4);
    final errorMask = Logic(width: 8);
    final upstream = ReadyAndValidInterface(inputData);
    final downstream = ReadyAndValidInterface(Logic(width: 4));
    final adapter = ReadyValidHammingEccAdapter(
      upstream: upstream,
      downstream: downstream,
      errorMask: errorMask,
    );
    await adapter.build();
    unawaited(Simulator.run());

    upstream.valid.inject(1);
    inputData.inject(0x9);
    downstream.ready.inject(1);
    errorMask.inject(0x3);
    await Simulator.tick();

    expect(downstream.valid.value, LogicValue.one);
    expect(upstream.ready.value, LogicValue.one);
    expect(adapter.decodeStatus.uncorrectable.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('rejects a ready/valid dependency cycle', () {
    expect(
      () => ReadyValidHammingEccAdapter(
        upstream: ReadyThenValidInterface(Logic(width: 4)),
        downstream: ValidThenReadyInterface(Logic(width: 4)),
        errorMask: Logic(width: 8),
      ),
      throwsArgumentError,
    );
  });

  test('corrects a symbol fault through the Reed-Solomon adapter', () async {
    final code = ReedSolomonCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('1011'),
      ),
      length: 7,
      messageSymbols: 3,
    );
    final upstream = ReadyAndValidInterface(Logic(width: 9));
    final downstream = ReadyAndValidInterface(Logic(width: 9));
    final errorMask = Logic(width: 21);
    final adapter = ReadyValidReedSolomonEccAdapter(
      code: code,
      correctionCapacity: 2,
      upstream: upstream,
      downstream: downstream,
      errorMask: errorMask,
    );
    await adapter.build();
    unawaited(Simulator.run());

    upstream.valid.inject(1);
    upstream.data.inject(1 | (2 << 3) | (4 << 6));
    downstream.ready.inject(1);
    errorMask.inject((3 << 3) | (5 << 12));
    await Simulator.tick();

    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value.toInt(), equals(1 | (2 << 3) | (4 << 6)));
    expect(adapter.decodeStatus.errorDetected.value, LogicValue.one);
    expect(adapter.decodeStatus.corrected.value, LogicValue.one);
    expect(adapter.decodeStatus.uncorrectable.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('corrects independent packed lane faults and reports lane masks',
      () async {
    final upstream = ReadyAndValidInterface(Logic(width: 16));
    final downstream = ReadyAndValidInterface(Logic(width: 16));
    final errorMask = Logic(width: 26);
    final adapter = ReadyValidPackedLaneHammingAdapter(
      laneCount: 2,
      laneWidth: 8,
      hammingType: HammingType.secded,
      upstream: upstream,
      downstream: downstream,
      errorMask: errorMask,
    );
    await adapter.build();
    unawaited(Simulator.run());

    upstream.valid.inject(1);
    upstream.data.inject(0x3412);
    downstream.ready.inject(1);
    errorMask.inject(1 << 13);
    await Simulator.tick();

    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value.toInt(), equals(0x3412));
    expect(adapter.errorDetectedMask.value.toInt(), equals(2));
    expect(adapter.correctedMask.value.toInt(), equals(2));
    expect(adapter.uncorrectableMask.value.toInt(), equals(0));
    expect(adapter.anyError.value.toInt(), equals(1));
    expect(adapter.anyUncorrectable.value.toInt(), equals(0));
    await Simulator.endSimulation();
  });

  test('preserves independent typed lanes and their status order', () async {
    TypedLogicArray<Logic, LogicValue> lanes(String name) => TypedLogicArray(
          [2],
          ({name}) => Logic(name: name, width: 8),
          valueCodec: LogicValueCodec.logicValue,
          name: name,
        );
    final upstream = ReadyAndValidInterface(lanes('source'));
    final downstream = ReadyAndValidInterface(lanes('sink'));
    final adapter = ReadyValidPackedLaneHammingAdapter.typed(
      upstream: upstream,
      downstream: downstream,
      errorMask: Const(1 << 13, width: 26),
    );
    await adapter.build();
    upstream.data.arrayElements[0].put(0x12);
    upstream.data.arrayElements[1].put(0x34);
    upstream.valid.put(1);
    downstream.ready.put(1);
    expect(downstream.data.arrayElements[0].value.toInt(), 0x12);
    expect(downstream.data.arrayElements[1].value.toInt(), 0x34);
    expect(adapter.correctedMask.value.toInt(), 2);
  });
}
