// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// wrapping_age_mask_test.dart
// Tests per-entry wrapping-age relation masks.
//
// 2026 August 31
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('classifies ages across sequence wraparound', () async {
    final valid = Logic(width: 6);
    final ages = List.generate(6, (index) => Logic(width: 4));
    final reference = Logic(width: 4);
    final mask = WrappingAgeMask(
        validEntries: valid,
        entryAges: ages,
        referenceAge: reference,
        maximumLiveEntries: 6);
    await mask.build();

    valid.inject(0x1f);
    for (final (index, age) in [12, 14, 15, 0, 1, 8].indexed) {
      ages[index].inject(age);
    }
    reference.inject(14);
    await Simulator.tick();

    expect(mask.olderEntries.value.toInt(), 0x01);
    expect(mask.equalEntries.value.toInt(), 0x02);
    expect(mask.youngerEntries.value.toInt(), 0x1c);
    expect(mask.equalOrYoungerEntries.value.toInt(), 0x1e);
  });

  test('rejects an ambiguous live-window configuration', () {
    expect(
        () => WrappingAgeMask(
            validEntries: Logic(width: 4),
            entryAges: List.generate(4, (_) => Logic(width: 3)),
            referenceAge: Logic(width: 3),
            maximumLiveEntries: 4),
        throwsArgumentError);
  });
}
