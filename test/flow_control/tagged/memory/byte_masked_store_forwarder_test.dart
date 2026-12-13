// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// byte_masked_store_forwarder_test.dart
// Tests per-byte merging from ordered store candidates.
//
// 2026 October 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

TypedLogicArray<ByteMaskedStore, LogicValue> _stores(String name) =>
    TypedLogicArray<ByteMaskedStore, LogicValue>(
      [4],
      ({name}) => ByteMaskedStore(
        addressWidth: 12,
        dataWidth: 32,
        name: name,
      ),
      name: name,
    );

class _ByteMaskedStoreForwarderHarness extends Module {
  _ByteMaskedStoreForwarderHarness()
      : super(name: 'byteMaskedStoreForwarderHarness') {
    final queryAddress = addInput('queryAddress', Logic(width: 12), width: 12);
    final queryByteEnable =
        addInput('queryByteEnable', Logic(width: 4), width: 4);
    final baseData = addInput('baseData', Logic(width: 32), width: 32);
    final candidates = addTypedInput('candidates', _stores('candidates'));
    final dut = ByteMaskedStoreForwarder(
      queryAddress: queryAddress,
      queryByteEnable: queryByteEnable,
      baseData: baseData,
      candidates: candidates,
    );

    addOutput('mergedData', width: 32) <= dut.mergedData;
    addOutput('forwardedByteMask', width: 4) <= dut.forwardedByteMask;
    addOutput('anyForwarded') <= dut.anyForwarded;
    addOutput('fullCoverage') <= dut.fullCoverage;
  }
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('nested forwarding composition builds and generates hierarchy',
      () async {
    final harness = _ByteMaskedStoreForwarderHarness();
    await harness.build();

    final systemVerilog = harness.dumpSystemVerilog();
    expect(systemVerilog, contains('ByteMaskedStoreForwarder_E4_A12_D32'));
  });

  test('youngest matching stores merge independently by byte', () async {
    final queryAddress = Logic(width: 12);
    final queryByteEnable = Logic(width: 4);
    final baseData = Logic(width: 32);
    final candidates = _stores('candidateStores');
    final dut = ByteMaskedStoreForwarder(
      queryAddress: queryAddress,
      queryByteEnable: queryByteEnable,
      baseData: baseData,
      candidates: candidates,
    );
    await dut.build();
    unawaited(Simulator.run());

    queryAddress.inject(0x102);
    queryByteEnable.inject(0xf);
    baseData.inject(0x44332211);
    for (final candidate in candidates.arrayElements) {
      candidate.address.inject(0);
      candidate.data.inject(0);
      candidate.byteEnable.inject(0);
      candidate.valid.inject(0);
    }

    final values = [
      (0x100, 0x000000aa, 0x1),
      (0x101, 0x0000bb00, 0x2),
      (0x102, 0x00ccdd00, 0x6),
      (0x103, 0xee000000, 0x8),
    ];
    for (final (index, value) in values.indexed) {
      final candidate = candidates.arrayElements[index];
      candidate.address.inject(value.$1);
      candidate.data.inject(value.$2);
      candidate.byteEnable.inject(value.$3);
      candidate.valid.inject(1);
    }
    await Simulator.tick();

    expect(dut.mergedData.value.toInt(), 0xeeccddaa);
    expect(dut.forwardedByteMask.value.toInt(), 0xf);
    expect(dut.anyForwarded.value, LogicValue.one);
    expect(dut.fullCoverage.value, LogicValue.one);

    candidates.arrayElements[3].address.inject(0x104);
    await Simulator.tick();
    expect(dut.mergedData.value.toInt(), 0x44ccddaa);
    expect(dut.forwardedByteMask.value.toInt(), 0x7);
    expect(dut.fullCoverage.value, LogicValue.zero);

    queryByteEnable.inject(0x7);
    await Simulator.tick();
    expect(dut.fullCoverage.value, LogicValue.one);

    candidates.arrayElements[2].valid.inject(0);
    await Simulator.tick();
    expect(dut.mergedData.value.toInt(), 0x4433bbaa);
    expect(dut.forwardedByteMask.value.toInt(), 0x3);
    expect(dut.fullCoverage.value, LogicValue.zero);

    await Simulator.endSimulation();
  });
}
