// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// sparse_table_models_test.dart
// Checks sparse capacity, allocation, and reuse in software table models.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  const largeCapacity = 1 << 40;

  test('exact-key models support sparse capacity and lowest-index reuse', () {
    final references = ReferenceCountedAssociativeTableModel<String>(
        capacity: largeCapacity, maximumReferences: 2);
    final misses = MissStatusTableModel<String, int, int>(
        capacity: largeCapacity, maximumMerges: 2);
    for (final (index, key) in ['a', 'b', 'c'].indexed) {
      expect(references.applyCycle(acquireKey: key).acquireIndex, index);
      expect(
          misses
              .acquire(MissStatusModelAcquire(
                  lineAddress: key, transactionTag: index, metadata: index))
              .index,
          index);
    }
    expect(references.applyCycle(acquireKey: 'b').acquireExisting, isTrue);
    expect(references.lookup('b')?.referenceCount, 2);
    expect(references.applyCycle(acquireKey: 'b').referenceOverflow, isTrue);
    references
      ..applyCycle(releaseIndex: 2)
      ..applyCycle(releaseIndex: 0);
    misses
      ..release(2)
      ..release(0);
    expect(references.applyCycle(acquireKey: 'd').acquireIndex, 0);
    expect(
        misses
            .acquire(const MissStatusModelAcquire(
                lineAddress: 'd', transactionTag: 5, metadata: 6))
            .index,
        0);
    expect(misses.issue(0), isTrue);
    expect(misses.complete(0), isTrue);
    expect(misses.lookup('d')?.entry.completed, isTrue);
    references.reset();
    misses.reset();
    expect(references.lookup('b'), isNull);
    expect(misses.lookup('d'), isNull);
    expect(references.allocatedCount, 0);
    expect(misses.allocatedCount, 0);
    expect(references.applyCycle(acquireKey: 'e').acquireIndex, 0);
  });

  test('table images restore exact-key directories and free-index order', () {
    final references = ReferenceCountedAssociativeTableModel<String>(
        capacity: 4, maximumReferences: 3)
      ..load(ReferenceCountedAssociativeTableImage([
        null,
        const ReferenceCountedAssociativeEntryImage(
            key: 'saved', referenceCount: 2),
        null,
        const ReferenceCountedAssociativeEntryImage(
            key: 'last', referenceCount: 1),
      ]));
    final snapshot = references.image;
    expect(references.lookup('saved'), (index: 1, referenceCount: 2));
    expect(references.applyCycle(acquireKey: 'new').acquireIndex, 0);
    expect(references.applyCycle(acquireKey: 'next').acquireIndex, 2);
    expect(snapshot.entries[0], isNull);
    references
      ..load(snapshot)
      ..applyCycle(releaseIndex: 3);
    expect(references.lookup('last'), isNull);
    expect(references.applyCycle(acquireKey: 'last').acquireIndex, 0);

    final misses =
        MissStatusTableModel<String, int, int>(capacity: 3, maximumMerges: 2)
          ..load(MissStatusTableImage([
            null,
            const MissStatusEntryImage(
                lineAddress: 'saved',
                transactionTag: 7,
                metadata: 9,
                mergeCount: 1,
                issued: true,
                completed: false),
            null,
          ]));
    expect(misses.lookup('saved')?.index, 1);
    expect(
        misses
            .acquire(const MissStatusModelAcquire(
                lineAddress: 'saved', transactionTag: 0, metadata: 0))
            .existing,
        isTrue);
    expect(misses.lookup('saved')?.entry.metadata, 9);
    expect(
        misses
            .acquire(const MissStatusModelAcquire(
                lineAddress: 'new', transactionTag: 0, metadata: 0))
            .index,
        0);
  });

  test('sparse sidecars preserve duplicate priority and invalid payloads', () {
    final sidecar = SetAssociativeCacheSidecarModel<int>(
        setCount: largeCapacity, wayCount: 4)
      ..update(set: largeCapacity - 1, way: 3, tag: 7, data: 30, valid: true)
      ..update(set: largeCapacity - 1, way: 1, tag: 7, data: 10, valid: true);
    expect(sidecar.lookup(set: largeCapacity - 1, tag: 7),
        (hit: true, way: 1, data: 10));
    sidecar.invalidate(set: largeCapacity - 1, way: 1);
    expect(sidecar.lookup(set: largeCapacity - 1, tag: 7).way, 3);
    sidecar.update(
        set: largeCapacity - 1, way: 3, tag: 8, data: 40, valid: false);
    expect(sidecar.lookup(set: largeCapacity - 1, tag: 7).hit, isFalse);
    sidecar.reset();
    expect(sidecar.lookup(set: largeCapacity - 1, tag: 8).hit, isFalse);

    final small = SetAssociativeCacheSidecarModel<int>(setCount: 1, wayCount: 2)
      ..update(set: 0, way: 1, tag: 9, data: 99, valid: false);
    final image = small.image;
    small
      ..reset()
      ..load(image);
    expect(small.image.tags, [null, 9]);
    expect(small.image.payloads, [null, 99]);
    expect(small.lookup(set: 0, tag: 9).hit, isFalse);
  });

  test('tagged state, replay and queues do not allocate unused capacity', () {
    final tagged = TaggedStateTableModel<int>(capacity: largeCapacity)
      ..applyCycle(
          write: const TaggedStateModelWrite(tag: largeCapacity - 1, data: 12));
    expect(tagged.lookup(largeCapacity - 1), 12);
    expect(tagged.allocatedCount, 1);
    tagged.reset();
    expect(tagged.lookup(largeCapacity - 1), isNull);

    final replay =
        TaggedReplayBufferModel<int>(tagCount: largeCapacity, backoffCycles: 2);
    expect(replay.offer(largeCapacity - 1, 23, 4), isTrue);
    replay.tick();
    expect(replay.select(largeCapacity - 1), isNull);
    replay.tick();
    expect(replay.select(largeCapacity - 1)?.data, 23);
    replay.reset();
    expect(replay.select(largeCapacity - 1), isNull);

    final queues =
        SharedMultiQueueModel<int>(queueCount: largeCapacity, capacity: 1);
    expect(queues.enqueue(largeCapacity - 1, 45),
        SharedMultiQueueOperationStatus.accepted);
    expect(queues.enqueue(0, 67), SharedMultiQueueOperationStatus.full);
    expect(queues.dequeue(largeCapacity - 1).data, 45);
    expect(queues.occupancy, 0);
    queues
      ..enqueue(1, 89)
      ..reset();
    expect(queues.dequeue(1).status, SharedMultiQueueOperationStatus.empty);
  });

  test('index allocator lazily replays reset order before returned indices',
      () {
    final allocator = IndexAllocatorModel(capacity: largeCapacity);
    expect(allocator.allocate(), 0);
    expect(allocator.release(0).accepted, isTrue);
    expect(allocator.release(0).doubleRelease, isTrue);
    expect(allocator.allocate(), 1);
    expect(allocator.availableCount, largeCapacity - 1);
    allocator.reset();
    expect(allocator.allocate(), 0);

    final custom =
        IndexAllocatorModel(capacity: 4, initiallyAvailableIndices: [3, 1]);
    expect(custom.release(0).accepted, isTrue);
    expect(custom.allocate(), 3);
    expect(custom.allocate(), 1);
    expect(custom.allocate(), 0);
    expect(custom.allocate(), isNull);
    custom.reset();
    expect(custom.offeredIndex, 3);
  });
}
