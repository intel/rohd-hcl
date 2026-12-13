// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// protected_hamming_status_test.dart
// Tests for Protected Hamming Status.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('connects a Hamming codec to a status-capable protected read port',
      () async {
    final codec = hammingProtectionCodec(8);
    final layout = ProtectedMemoryLayout(
      laneCodec: codec,
      laneCount: 1,
      partialWritePolicy: ProtectedPartialWritePolicy.none,
    );
    final read = ProtectedSynchronousReadDataPortInterface(
      layout.logicalWidth,
      2,
      syndromeWidth: 4,
    );
    final write = DataPortInterface(layout.logicalWidth, 2);
    final memory = ProtectedSynchronousMemory(
      clk: Logic(),
      reset: Logic(),
      writePorts: [write],
      readPorts: [read],
      entryCount: 4,
      layout: layout,
      memoryFunctor: synchronousRegisterFileFunctor,
    );

    await memory.build();
    expect(read.syndrome.width, 4);
    expect(read.uncorrectable.width, 1);
  });

  test('sums corrected lanes and reports mixed faults as uncorrectable', () {
    final layout = ProtectedMemoryLayout(
      laneCodec: hammingProtectionCodec(4),
      laneCount: 2,
      partialWritePolicy: ProtectedPartialWritePolicy.none,
    );
    final mask = Logic(width: layout.protectedWidth);
    final status = layout
        .decodeWordStatus(layout.encodeWord(Const(0xa5, width: 8)) ^ mask)!;

    mask.put(0x0101);
    expect(status.data.value.toInt(), 0xa5);
    expect(status.corrected.value, LogicValue.one);
    expect(status.correctionCount.value.toInt(), 2);

    mask.put(0x0301);
    expect(status.errorDetected.value, LogicValue.one);
    expect(status.uncorrectable.value, LogicValue.one);
    expect(status.corrected.value, LogicValue.zero);
    expect(status.correctionCount.value.toInt(), 0);
  });
}
