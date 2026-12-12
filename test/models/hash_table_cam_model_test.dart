// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// hash_table_cam_model_test.dart
// Checks bounded probing, collision failure, and vacancy reuse.
//
// 2026 December 11
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('wraps within its probe bound without evicting or relocating keys', () {
    final cam = HashTableCamModel(
      entryCount: 5,
      keyWidth: 96,
      maximumProbeCount: 2,
    );
    final first = LogicValue.ofInt(4, 96);
    final wideKey = (BigInt.from(5) << 80) + BigInt.from(4);
    final second = LogicValue.ofBigInt(wideKey, 96);
    final third = LogicValue.ofInt(9, 96);
    const inserted = HashTableCamInsertStatus.inserted;

    expect(cam.insert(first), (status: inserted, index: 4));
    expect(cam.insert(second), (status: inserted, index: 0));
    expect(cam.insert(third),
        (status: HashTableCamInsertStatus.probeLimitReached, index: null));
    expect(cam.lookup(first), 4);
    expect(cam.lookup(second), 0);
    expect(cam.lookup(third), isNull);

    expect(cam.remove(first), 4);
    expect(cam.lookup(second), 0);
    expect(cam.insert(second),
        (status: HashTableCamInsertStatus.alreadyPresent, index: 0));
    expect(cam.insert(third), (status: inserted, index: 4));

    cam.reset();
    expect(cam.lookup(second), isNull);
    expect(cam.lookup(third), isNull);
    expect(cam.insert(second), (status: inserted, index: 4));
  });

  test('one-slot tables reject collisions and invalid keys', () {
    final cam = HashTableCamModel(
      entryCount: 1,
      keyWidth: 2,
      maximumProbeCount: 1,
    );
    final zero = LogicValue.ofInt(0, 2);
    final one = LogicValue.ofInt(1, 2);
    expect(cam.insert(zero),
        (status: HashTableCamInsertStatus.inserted, index: 0));
    expect(cam.insert(one),
        (status: HashTableCamInsertStatus.probeLimitReached, index: null));
    expect(() => cam.insert(LogicValue.ofString('1x')), throwsArgumentError);
    expect(() => cam.remove(LogicValue.zero), throwsArgumentError);
    expect(cam.lookup(zero), 0);
    expect(cam.remove(zero), 0);
    expect(
        cam.insert(one), (status: HashTableCamInsertStatus.inserted, index: 0));
  });
}
