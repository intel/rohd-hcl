// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// set_associative_cache_sidecars_test.dart
// Tests set-associative tag/data/valid sidecars.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

class _Line extends LogicStructure {
  Logic get low => elements[0];
  Logic get high => elements[1];

  _Line({String name = 'line'})
      : super([Logic(name: 'low', width: 4), Logic(name: 'high', width: 4)],
            name: name);

  @override
  _Line clone({String? name}) => _Line(name: name ?? this.name);
}

final _layout = SetAssociativeCacheLayout(
  addrWidth: 4,
  setCount: 2,
  wayCount: 2,
  lineWidth: 8,
);

class _Rig<T extends Logic> {
  final clk = Logic(name: 'clk');
  final reset = Logic(name: 'reset');
  final update = Logic(name: 'update');
  final lookup = Logic(name: 'lookup');
  final invalidate = Logic(name: 'invalidate');
  final invalidateAll = Logic(name: 'invalidateAll');
  final SetAssociativeCacheUpdate<T> updateRequest;
  final lookupRequest = SetAssociativeCacheLookup(_layout);
  final invalidateRequest = SetAssociativeCacheSlot(_layout);
  final slotReadRequest = SetAssociativeCacheSlot(_layout);
  late final SetAssociativeCacheSidecars<T> sidecars;

  _Rig(T data, {Logic? clock, bool slotRead = false})
      : updateRequest = SetAssociativeCacheUpdate<T>(_layout, data) {
    sidecars = SetAssociativeCacheSidecars<T>(
      clk: clock ?? clk,
      reset: reset,
      update: update,
      updateRequest: updateRequest,
      lookup: lookup,
      lookupRequest: lookupRequest,
      invalidateAll: invalidateAll,
      invalidate: invalidate,
      invalidateRequest: invalidateRequest,
      slotReadRequest: slotRead ? slotReadRequest : null,
      layout: _layout,
    );
  }
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('updates and looks up a selected set and way', () async {
    final clk = SimpleClockGenerator(10).clk;
    final rig = _Rig(_Line(), clock: clk);
    final memory = rig.sidecars;
    rig.reset.inject(1);
    rig.invalidateAll.inject(0);
    rig.invalidate.inject(0);
    rig.lookup.inject(0);
    rig.update.inject(0);
    await memory.build();
    expect(memory.lookupResult.data, isA<_Line>());
    unawaited(Simulator.run());
    await clk.nextPosedge;
    await clk.nextPosedge;
    rig.reset.inject(0);
    rig.update.inject(1);
    rig.updateRequest.set.inject(1);
    rig.updateRequest.way.inject(1);
    rig.updateRequest.tag.inject(5);
    rig.updateRequest.data.low.inject(0x5);
    rig.updateRequest.data.high.inject(0xa);
    rig.updateRequest.entryValid.inject(1);
    await clk.nextPosedge;
    rig.update.inject(0);
    rig.lookup.inject(1);
    rig.lookupRequest.set.inject(1);
    rig.lookupRequest.tag.inject(5);
    await clk.nextPosedge;
    await clk.nextNegedge;

    final result = memory.lookupResult;
    expect(result.hit.value.toInt(), 1);
    expect(result.way.value.toInt(), 1);
    expect(result.data.low.value.toInt(), 0x5);
    expect(result.data.high.value.toInt(), 0xa);

    rig.invalidateRequest.set.inject(1);
    rig.invalidateRequest.way.inject(1);
    rig.invalidate.inject(1);
    await clk.nextPosedge;
    rig.invalidate.inject(0);
    await clk.nextNegedge;
    expect(result.hit.value.toInt(), 0);

    // Reinsert the entry before exercising invalidate-all.
    rig.update.inject(1);
    await clk.nextPosedge;
    rig.update.inject(0);
    await clk.nextNegedge;
    expect(result.hit.value.toInt(), 1);

    rig.invalidateAll.inject(1);
    await clk.nextPosedge;
    rig.invalidateAll.inject(0);
    await clk.nextNegedge;
    expect(result.hit.value.toInt(), 0);

    await Simulator.endSimulation();
  });

  test('matches generated RTL for reset, update, and lookup', () async {
    final rig = _Rig(Logic(width: 8));
    await rig.sidecars.build();

    // Request fields pack from the first element at the least significant bit.
    int update(int set, int way, int tag, int data, int valid) =>
        set | way << 1 | tag << 2 | data << 5 | valid << 13;
    int lookup(int set, int tag) => set | tag << 1;
    int result(int hit, int way, int data) => hit | way << 1 | data << 2;
    final idle = {
      'invalidateAll': 0,
      'invalidate': 0,
      'invalidateRequest': 0,
      'lookup': 0,
      'lookupRequest': 0,
      'update': 0,
      'updateRequest': 0,
    };
    final written = {
      ...idle,
      'update': 1,
      'updateRequest': update(1, 1, 5, 0xa5, 1),
    };
    final vectors = [
      Vector({'clk': 0, 'reset': 1, ...idle}, {'lookupResult': 0}),
      Vector({'clk': 1, 'reset': 1, ...idle}, {'lookupResult': 0}),
      Vector({'clk': 0, 'reset': 0, ...written}, {'lookupResult': 0}),
      Vector({'clk': 1, 'reset': 0, ...written}, {'lookupResult': 0}),
      Vector({
        'clk': 0,
        'reset': 0,
        ...idle,
        'lookup': 1,
        'lookupRequest': lookup(1, 5),
      }, {
        'lookupResult': result(1, 1, 0xa5),
      }),
    ];
    await SimCompare.checkFunctionalVector(rig.sidecars, vectors);
    SimCompare.checkIverilogVector(rig.sidecars, vectors);
  });

  test('reads a slot by position in simulation and generated RTL', () async {
    final rig = _Rig(Logic(width: 8), slotRead: true);
    await rig.sidecars.build();
    expect(rig.sidecars.slotContents, isNotNull);
    expect(_Rig(Logic(width: 8)).sidecars.slotContents, isNull);

    int update(int set, int way, int tag, int data, int valid) =>
        set | way << 1 | tag << 2 | data << 5 | valid << 13;
    int slot(int set, int way) => set | way << 1;
    int contents(int valid, int tag, int data) => valid | tag << 1 | data << 4;
    final idle = {
      'invalidateAll': 0,
      'invalidate': 0,
      'invalidateRequest': 0,
      'lookup': 0,
      'lookupRequest': 0,
      'update': 0,
      'updateRequest': 0,
      'slotReadRequest': slot(1, 1),
    };
    final written = {
      ...idle,
      'update': 1,
      'updateRequest': update(1, 1, 5, 0xa5, 1),
    };
    final removed = {
      ...idle,
      'invalidate': 1,
      'invalidateRequest': slot(1, 1),
    };
    final vectors = [
      // Stored state is unknown until the first reset edge.
      Vector({'clk': 0, 'reset': 1, ...idle}, {}),
      Vector({'clk': 1, 'reset': 1, ...idle}, {}),
      // The write is not visible until the following cycle.
      Vector({'clk': 0, 'reset': 0, ...written}, {'slotContents': 0}),
      Vector({'clk': 1, 'reset': 0, ...written}, {}),
      Vector({'clk': 0, ...idle}, {'slotContents': contents(1, 5, 0xa5)}),
      // Another slot of the same set is still empty.
      Vector({'slotReadRequest': slot(1, 0)}, {'slotContents': 0}),
      Vector({'clk': 0, ...removed}, {'slotContents': contents(1, 5, 0xa5)}),
      Vector({'clk': 1, ...removed}, {}),
      // Invalidation clears validity and keeps the stored tag and payload.
      Vector({'clk': 0, ...idle}, {'slotContents': contents(0, 5, 0xa5)}),
    ];
    await SimCompare.checkFunctionalVector(rig.sidecars, vectors);
    SimCompare.checkIverilogVector(rig.sidecars, vectors);
  });

  test('rejects requests that do not match the layout', () {
    final wide = SetAssociativeCacheLayout(
      addrWidth: 6,
      setCount: 4,
      wayCount: 2,
      lineWidth: 8,
    );
    expect(
        () => SetAssociativeCacheSidecars(
              clk: Logic(),
              reset: Logic(),
              update: Logic(),
              updateRequest: SetAssociativeCacheUpdate(_layout, _Line()),
              lookup: Logic(),
              lookupRequest: SetAssociativeCacheLookup(wide),
              invalidateAll: Logic(),
              layout: _layout,
            ),
        throwsArgumentError);
  });
}
