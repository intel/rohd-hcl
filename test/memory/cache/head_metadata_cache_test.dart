// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// head_metadata_cache_test.dart
// Tests combinational lookup and updates in the head metadata cache.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('looks up cached head metadata combinationally', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final lookupIndex = Logic(width: 2);
    final writeEnable = Logic();
    final writeIndex = Logic(width: 2);
    final writeEntry = HeadMetadataEntry(indexWidth: 2, responseLengthWidth: 5);
    final cache = HeadMetadataCache(
      clk: clk,
      reset: reset,
      lookupIndex: lookupIndex,
      writeEnable: writeEnable,
      writeIndex: writeIndex,
      writeEntry: writeEntry,
      entryCount: 4,
    );
    await cache.build();
    expect(cache.lookupEntry, isA<HeadMetadataEntry>());
    unawaited(Simulator.run());

    reset.put(1);
    writeEnable.put(0);
    lookupIndex.put(0);
    await clk.nextPosedge;
    reset.put(0);

    writeEnable.put(1);
    writeIndex.put(2);
    writeEntry.valid.put(1);
    writeEntry.nextIndex.put(1);
    writeEntry.statusReady.put(1);
    writeEntry.responseLength.put(17);
    lookupIndex.put(2);
    // A same-cycle lookup sees the value stored before the write.
    expect(cache.lookupEntry.valid.value, LogicValue.zero);
    await clk.nextPosedge;
    writeEnable.put(0);
    expect(cache.lookupEntry.valid.value, LogicValue.one);
    expect(cache.lookupEntry.nextIndex.value.toInt(), 1);
    expect(cache.lookupEntry.statusReady.value, LogicValue.one);
    expect(cache.lookupEntry.responseLength.value.toInt(), 17);

    lookupIndex.put(3);
    expect(cache.lookupEntry.valid.value, LogicValue.zero);
    expect(cache.lookupEntry.statusReady.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('stores a caller-defined entry schema with a distinct definition',
      () async {
    HeadMetadataCache<T> cache<T extends Logic>(T entry) => HeadMetadataCache(
          clk: Logic(),
          reset: Logic(),
          lookupIndex: Logic(width: 2),
          writeEnable: Logic(),
          writeIndex: Logic(width: 2),
          writeEntry: entry,
          entryCount: 3,
        );
    final structured =
        cache(HeadMetadataEntry(indexWidth: 2, responseLengthWidth: 4));
    final packed = cache(Logic(width: 8));
    expect(structured.definitionName, isNot(packed.definitionName));
    await structured.build();
    expect(structured.lookupEntry, isA<HeadMetadataEntry>());
    expect(
        () => HeadMetadataCache(
              clk: Logic(),
              reset: Logic(),
              lookupIndex: Logic(width: 3),
              writeEnable: Logic(),
              writeIndex: Logic(width: 2),
              writeEntry: Logic(width: 9),
              entryCount: 3,
            ),
        throwsArgumentError);
  });
}
