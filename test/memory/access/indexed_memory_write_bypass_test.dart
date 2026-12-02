// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// indexed_memory_write_bypass_test.dart
// Tests pending-write bypass selection for indexed memories.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

Future<IndexedMemoryWriteBypass> _buildAndRun({
  required int readAddress,
  required int backingData,
  required int backingValid,
  required int pendingValidMask,
  required List<(int, int)> writes,
  AssociativeMatchSelection matchSelection =
      AssociativeMatchSelection.highestIndex,
}) async {
  final address = Logic(width: 3)..inject(readAddress);
  final backing = Logic(width: 8)..inject(backingData);
  final backingIsValid = Logic()..inject(backingValid);
  final validMask = Logic(width: writes.length)..inject(pendingValidMask);
  final pendingWrites = [
    for (final (writeAddress, writeData) in writes)
      MemoryWriteRequest(dataWidth: 8, addrWidth: 3)
        ..addr.inject(writeAddress)
        ..data.inject(writeData),
  ];
  final dut = IndexedMemoryWriteBypass(
    readAddress: address,
    backingData: backing,
    backingValid: backingIsValid,
    pendingWrites: pendingWrites,
    pendingValidMask: validMask,
    matchSelection: matchSelection,
  );
  await dut.build();
  await Simulator.run();
  return dut;
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('youngest matching pending write bypasses backing data', () async {
    final dut = await _buildAndRun(
      readAddress: 2,
      backingData: 0x99,
      backingValid: 1,
      pendingValidMask: 0x7,
      writes: const [(2, 0x11), (5, 0x22), (2, 0x33)],
    );

    expect(dut.dataValid.value.toInt(), 1);
    expect(dut.bypassed.value.toInt(), 1);
    expect(dut.data.value.toInt(), 0x33);
    expect(dut.pendingIndex.value.toInt(), 2);
    expect(dut.matchVector.value.toInt(), 0x5);
  });

  test('selection policy can prefer the oldest matching write', () async {
    final dut = await _buildAndRun(
      readAddress: 2,
      backingData: 0,
      backingValid: 0,
      pendingValidMask: 0x7,
      writes: const [(2, 0x11), (5, 0x22), (2, 0x33)],
      matchSelection: AssociativeMatchSelection.lowestIndex,
    );

    expect(dut.dataValid.value.toInt(), 1);
    expect(dut.data.value.toInt(), 0x11);
    expect(dut.pendingIndex.value.toInt(), 0);
  });

  test('backing result passes through when pending writes do not match',
      () async {
    final dut = await _buildAndRun(
      readAddress: 6,
      backingData: 0x5a,
      backingValid: 1,
      pendingValidMask: 0x3,
      writes: const [(2, 0x11), (5, 0x22)],
    );

    expect(dut.dataValid.value.toInt(), 1);
    expect(dut.bypassed.value.toInt(), 0);
    expect(dut.data.value.toInt(), 0x5a);
    expect(dut.pendingIndex.value.toInt(), 0);
    expect(dut.matchVector.value.toInt(), 0);
  });
}
