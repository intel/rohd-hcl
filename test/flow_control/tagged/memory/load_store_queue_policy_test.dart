// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// load_store_queue_policy_test.dart
// Tests for Load Store Queue Policy.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('blocks unresolved stores then forwards youngest full coverage',
      () async {
    final fixture = _PolicyFixture();
    await fixture.build();
    fixture
      ..clear()
      ..occupiedLoads.inject(1)
      ..occupiedStores.inject(3)
      ..driveLoad(0, sequence: 3, address: 0x100, byteEnable: 0xf)
      ..driveStore(
        0,
        sequence: 1,
        address: 0x100,
        byteEnable: 0xf,
        data: 0x11111111,
        addressValid: false,
      )
      ..driveStore(
        1,
        sequence: 2,
        address: 0x100,
        byteEnable: 0xf,
        data: 0x22222222,
      );
    await Simulator.tick();
    expect(fixture.dut.unresolvedOlderStoreLoads.value.toInt(), 1);
    expect(fixture.dut.selectedLoadValid.value, LogicValue.zero);

    fixture.stores[0].addressValid.inject(1);
    await Simulator.tick();
    expect(fixture.dut.selectedLoadValid.value, LogicValue.one);
    expect(fixture.dut.selectedLoadTag.value.toInt(), 0);
    expect(fixture.dut.selectedLoad.forwarded.value, LogicValue.one);
    expect(fixture.dut.selectedLoad.data.value.toInt(), 0x22222222,
        reason: 'The youngest older covering store must provide the value.');
  });

  test('marks partial overlap for replay instead of forwarding', () async {
    final fixture = _PolicyFixture();
    await fixture.build();
    fixture
      ..clear()
      ..occupiedLoads.inject(1)
      ..occupiedStores.inject(1)
      ..driveLoad(0, sequence: 2, address: 0x100, byteEnable: 0xf)
      ..driveStore(
        0,
        sequence: 1,
        address: 0x100,
        byteEnable: 0x3,
        data: 0xbeef,
      );
    await Simulator.tick();

    expect(fixture.dut.partialOverlapLoads.value.toInt(), 1);
    expect(fixture.dut.selectedLoadValid.value, LogicValue.zero);
  });

  test('prevents a committed younger store from bypassing the oldest',
      () async {
    final fixture = _PolicyFixture();
    await fixture.build();
    fixture
      ..clear()
      ..occupiedStores.inject(3)
      ..driveStore(
        0,
        sequence: 1,
        address: 0x100,
        byteEnable: 0xf,
        data: 1,
        committed: false,
      )
      ..driveStore(
        1,
        sequence: 2,
        address: 0x104,
        byteEnable: 0xf,
        data: 2,
      );
    await Simulator.tick();
    expect(fixture.dut.selectedStoreValid.value, LogicValue.zero);

    fixture.stores[0].committed.inject(1);
    await Simulator.tick();
    expect(fixture.dut.selectedStoreValid.value, LogicValue.one);
    expect(fixture.dut.selectedStoreTag.value.toInt(), 0);
    expect(fixture.dut.selectedStore.data.value.toInt(), 1);
  });

  for (final count in [1, 2, 3, 4]) {
    for (final masked in [false, true]) {
      // Shuffle physical identities independently of a bounded wrapping window.
      test('matches scalar reference at capacity $count, masked=$masked',
          () async {
        final fixture =
            _PolicyFixture(count: count, withCandidateMasks: masked);
        await fixture.build();
        final random = Random(0x51 + count);
        for (var cycle = 0; cycle < 96; cycle++) {
          fixture.clear();
          final sequences = List.generate(2 * count, (index) => index)
            ..shuffle(random);
          fixture.occupiedLoads.inject(random.nextInt(1 << count));
          fixture.occupiedStores.inject(random.nextInt(1 << count));
          for (var index = 0; index < count; index++) {
            fixture.driveLoad(
              index,
              sequence: (cycle + sequences[index]) & 31,
              address: 0x100 + 4 * random.nextInt(3),
              byteEnable: random.nextInt(16),
            );
            fixture.loads[index]
              ..addressValid.inject(random.nextInt(4) == 0 ? 0 : 1)
              ..executed.inject(random.nextInt(8) == 0 ? 1 : 0)
              ..waitingForMiss.inject(random.nextInt(8) == 0 ? 1 : 0);
            fixture.driveStore(
              index,
              sequence: (cycle + sequences[count + index]) & 31,
              address: 0x100 + 4 * random.nextInt(3),
              byteEnable: random.nextInt(16),
              data: cycle * 16 + index,
              addressValid: random.nextBool(),
              dataValid: random.nextBool(),
              committed: random.nextBool(),
            );
            fixture.storeCandidateMasks?[index]
                .inject(random.nextInt(1 << count));
          }
          await Simulator.tick();
          fixture.expectReference(reason: 'count=$count cycle=$cycle');
        }
      });
    }

    // A snapshot bit cannot admit an inactive or younger reused store slot.
    test('intersects snapshots with live wrapping ages at capacity $count',
        () async {
      final fixture = _PolicyFixture(count: count, withCandidateMasks: true);
      await fixture.build();
      fixture
        ..clear()
        ..occupiedLoads.inject(1)
        ..occupiedStores.inject(1 << (count - 1))
        ..driveLoad(0, sequence: 31, address: 0x100, byteEnable: 0xf)
        ..driveStore(count - 1,
            sequence: 30,
            address: 0x100,
            byteEnable: 0xf,
            data: 0x12345678,
            addressValid: false);
      fixture.storeCandidateMasks!.first.inject(0);
      await Simulator.tick();
      fixture.expectReference(reason: 'snapshot excludes older store');
      expect(fixture.dut.selectedLoadValid.value, LogicValue.one);

      fixture.storeCandidateMasks!.first.inject(1 << (count - 1));
      await Simulator.tick();
      fixture.expectReference(reason: 'snapshot includes unresolved store');
      expect(fixture.dut.unresolvedOlderStoreLoads.value.toInt(), 1);

      fixture.occupiedStores.inject(0);
      await Simulator.tick();
      fixture.expectReference(reason: 'released store remains in snapshot');
      expect(fixture.dut.selectedLoadValid.value, LogicValue.one);

      fixture.occupiedStores.inject(1 << (count - 1));
      fixture.stores.last.memorySequence.inject(0);
      await Simulator.tick();
      fixture.expectReference(reason: 'reused tag is younger across rollover');
      expect(fixture.dut.selectedLoadValid.value, LogicValue.one);

      fixture.stores.last
        ..memorySequence.inject(30)
        ..addressValid.inject(1);
      await Simulator.tick();
      fixture.expectReference(reason: 'resolved older store forwards');
      expect(fixture.dut.selectedLoad.forwarded.value, LogicValue.one);
    });
  }

  test('rejects malformed candidate mask shapes', () {
    final fixture = _PolicyFixture();
    for (final masks in [
      <Logic>[],
      [Logic(width: 2)],
      [Logic(), Logic(width: 2)],
    ]) {
      expect(
        () => LoadStoreQueuePolicy(
          occupiedLoads: fixture.occupiedLoads,
          occupiedStores: fixture.occupiedStores,
          loadEntries: fixture.loads,
          storeEntries: fixture.stores,
          maximumLiveEntries: 4,
          storeCandidateMasks: masks,
        ),
        throwsArgumentError,
      );
    }
  });
}

class _PolicyFixture {
  final int count;
  final Logic occupiedLoads;
  final Logic occupiedStores;
  final List<Logic>? storeCandidateMasks;
  late final List<LoadQueueEntry<Logic>> loads;
  late final List<StoreQueueEntry<Logic>> stores;
  late final LoadStoreQueuePolicy<Logic> dut;

  _PolicyFixture({this.count = 2, bool withCandidateMasks = false})
      : occupiedLoads = Logic(width: count),
        occupiedStores = Logic(width: count),
        storeCandidateMasks = withCandidateMasks
            ? List.generate(count, (_) => Logic(width: count))
            : null {
    loads = [
      for (var index = 0; index < count; index++)
        LoadQueueEntry(
          Logic(width: 4),
          addressWidth: 16,
          byteCount: 4,
          memorySequenceWidth: 5,
          loadSequenceWidth: 5,
          destinationTagWidth: 4,
        ),
    ];
    stores = [
      for (var index = 0; index < count; index++)
        StoreQueueEntry(
          Logic(width: 4),
          dataWidth: 32,
          addressWidth: 16,
          byteCount: 4,
          memorySequenceWidth: 5,
          storeSequenceWidth: 5,
        ),
    ];
    dut = LoadStoreQueuePolicy(
      occupiedLoads: occupiedLoads,
      occupiedStores: occupiedStores,
      loadEntries: loads,
      storeEntries: stores,
      maximumLiveEntries: 2 * count,
      storeCandidateMasks: storeCandidateMasks,
    );
  }

  Future<void> build() => dut.build();

  void clear() {
    occupiedLoads.inject(0);
    occupiedStores.inject(0);
    for (final load in loads) {
      load.inject(0);
    }
    for (final store in stores) {
      store.inject(0);
    }
    for (final mask in storeCandidateMasks ?? <Logic>[]) {
      mask.inject((1 << count) - 1);
    }
  }

  void driveLoad(
    int index, {
    required int sequence,
    required int address,
    required int byteEnable,
  }) {
    loads[index]
      ..memorySequence.inject(sequence)
      ..loadSequence.inject(sequence)
      ..address.inject(address)
      ..byteEnable.inject(byteEnable)
      ..addressValid.inject(1);
  }

  void driveStore(
    int index, {
    required int sequence,
    required int address,
    required int byteEnable,
    required int data,
    bool addressValid = true,
    bool dataValid = true,
    bool committed = true,
  }) {
    stores[index]
      ..memorySequence.inject(sequence)
      ..storeSequence.inject(sequence)
      ..address.inject(address)
      ..byteEnable.inject(byteEnable)
      ..data.inject(data)
      ..addressValid.inject(addressValid ? 1 : 0)
      ..dataValid.inject(dataValid ? 1 : 0)
      ..committed.inject(committed ? 1 : 0);
  }

  static bool _older(int candidate, int selected) {
    final distance = (selected - candidate) & 31;
    return distance != 0 && distance < 16;
  }

  void expectReference({required String reason}) {
    final liveLoads = occupiedLoads.value.toInt();
    final liveStores = occupiedStores.value.toInt();
    var unresolved = 0;
    var partial = 0;
    var dataWait = 0;
    int? selectedLoad;
    int? selectedForward;
    for (var load = 0; load < count; load++) {
      final entry = loads[load];
      if ((liveLoads & (1 << load)) == 0 ||
          !entry.addressValid.value.toBool() ||
          entry.executed.value.toBool() ||
          entry.waitingForMiss.value.toBool()) {
        continue;
      }
      final candidates =
          storeCandidateMasks?[load].value.toInt() ?? (1 << count) - 1;
      var blocked = false;
      int? youngest;
      for (var store = 0; store < count; store++) {
        final candidate = stores[store];
        if ((liveStores & candidates & (1 << store)) == 0 ||
            !_older(candidate.memorySequence.value.toInt(),
                entry.memorySequence.value.toInt())) {
          continue;
        }
        if (!candidate.addressValid.value.toBool()) {
          blocked = true;
          continue;
        }
        if (candidate.address.value != entry.address.value ||
            (candidate.byteEnable.value.toInt() &
                    entry.byteEnable.value.toInt()) ==
                0) {
          continue;
        }
        if (youngest == null ||
            _older(stores[youngest].memorySequence.value.toInt(),
                candidate.memorySequence.value.toInt())) {
          youngest = store;
        }
      }
      if (blocked) {
        unresolved |= 1 << load;
        continue;
      }
      if (youngest != null) {
        final candidate = stores[youngest];
        final requested = entry.byteEnable.value.toInt();
        if ((candidate.byteEnable.value.toInt() & requested) != requested) {
          partial |= 1 << load;
          continue;
        }
        if (!candidate.dataValid.value.toBool()) {
          dataWait |= 1 << load;
          continue;
        }
      }
      if (selectedLoad == null ||
          _older(entry.memorySequence.value.toInt(),
              loads[selectedLoad].memorySequence.value.toInt())) {
        selectedLoad = load;
        selectedForward = youngest;
      }
    }
    int? oldestStore;
    for (var store = 0; store < count; store++) {
      if ((liveStores & (1 << store)) != 0 &&
          (oldestStore == null ||
              _older(stores[store].memorySequence.value.toInt(),
                  stores[oldestStore].memorySequence.value.toInt()))) {
        oldestStore = store;
      }
    }
    expect(dut.unresolvedOlderStoreLoads.value.toInt(), unresolved,
        reason: reason);
    expect(dut.partialOverlapLoads.value.toInt(), partial, reason: reason);
    expect(dut.forwardingDataWaitLoads.value.toInt(), dataWait, reason: reason);
    expect(dut.selectedLoadValid.value.toBool(), selectedLoad != null,
        reason: reason);
    expect(dut.selectedLoadTag.value.toInt(), selectedLoad ?? 0,
        reason: reason);
    if (selectedLoad != null) {
      expect(dut.selectedLoad.entry.value, loads[selectedLoad].value,
          reason: reason);
      expect(dut.selectedLoad.forwarded.value.toBool(), selectedForward != null,
          reason: reason);
      if (selectedForward != null) {
        expect(dut.selectedLoad.data.value, stores[selectedForward].data.value,
            reason: reason);
      }
    }
    final drainable = oldestStore != null &&
        stores[oldestStore].committed.value.toBool() &&
        stores[oldestStore].addressValid.value.toBool() &&
        stores[oldestStore].dataValid.value.toBool();
    expect(dut.selectedStoreValid.value.toBool(), drainable, reason: reason);
    expect(dut.selectedStoreTag.value.toInt(), oldestStore ?? 0,
        reason: reason);
    if (oldestStore != null) {
      expect(dut.selectedStore.value, stores[oldestStore].value,
          reason: reason);
    }
  }
}
