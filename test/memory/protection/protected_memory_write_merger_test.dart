// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// protected_memory_write_merger_test.dart
// Tests for Protected Memory Write Merger.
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

  test('merges selected logical lanes for read-modify-write', () async {
    final oldData = Logic(width: 32);
    final newData = Logic(width: 32);
    final laneMask = Logic(width: 4);
    final merger = ProtectedMemoryWriteMerger(
      oldData: oldData,
      newData: newData,
      laneMask: laneMask,
      laneWidth: 8,
    );
    await merger.build();
    unawaited(Simulator.run());

    oldData.inject(0x11223344);
    newData.inject(0xaabbccdd);
    laneMask.inject(0x5);
    await Future<void>.delayed(Duration.zero);

    expect(merger.result.value.toInt(), 0x11bb33dd);
  });

  test('rejects masks that do not select complete lanes', () {
    expect(
      () => ProtectedMemoryWriteMerger(
        oldData: Logic(width: 32),
        newData: Logic(width: 32),
        laneMask: Logic(width: 2),
        laneWidth: 8,
      ),
      throwsArgumentError,
    );
  });
}
