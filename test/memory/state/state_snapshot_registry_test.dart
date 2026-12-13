// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// state_snapshot_registry_test.dart
// Tests heterogeneous memory snapshot registration and orchestration.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('snapshots and restores registered model state by logical path', () {
    final memory = MemoryModel<Logic>(
      Logic(),
      Logic(),
      [DataPortInterface(8, 2)],
      [],
    );
    final address = LogicValue.ofInt(1, 2);
    final data = LogicValue.ofInt(0x5a, 8);
    memory.storage.setData(address, data);

    final registry = StateSnapshotRegistry()
      ..register(TypedStateSnapshotParticipant(
        path: 'system.memory',
        schemaKind: AddressedMemoryImage.kind,
        schemaVersion: AddressedMemoryImage.version,
        configurationIdentity: 'depth=4;dataWidth=8',
        endpoint: memory.stateTransactions,
      ));

    final snapshot = registry.snapshot();
    memory.storage.reset();
    registry.restore(snapshot);

    expect(memory.storage.getData(address), data);
    expect(registry.participants.single.path, 'system.memory');
  });

  test('restores tagged payload and validity sidecars atomically', () {
    final tagged = TaggedStatePayloadSidecarModel<int>(capacity: 3)
      ..applyCycle(
        write: const TaggedStateModelWrite(tag: 1, data: 0x55),
      );
    final registry = StateSnapshotRegistry()
      ..register(TypedStateSnapshotParticipant(
        path: 'system.tagged',
        schemaKind: TaggedStatePayloadSidecarImage.kind,
        schemaVersion: TaggedStatePayloadSidecarImage.version,
        configurationIdentity: 'capacity=3;payloadWidth=8',
        endpoint: tagged.stateTransactions,
      ));

    final snapshot = registry.snapshot();
    tagged.applyCycle(
      write: const TaggedStateModelWrite(tag: 2, data: 0xaa),
      releaseTag: 1,
    );
    registry.restore(snapshot);

    expect(tagged.image.payloads, [null, 0x55, null]);
    expect(tagged.image.allocatedTags, {1});
  });

  test('validates the complete manifest before restoring', () {
    final registry = StateSnapshotRegistry();
    final memory = MemoryModel<Logic>(
      Logic(),
      Logic(),
      [DataPortInterface(8, 1)],
      [],
    );
    registry.register(TypedStateSnapshotParticipant(
      path: 'system.memory',
      schemaKind: AddressedMemoryImage.kind,
      schemaVersion: AddressedMemoryImage.version,
      configurationIdentity: 'depth=2;dataWidth=8',
      endpoint: memory.stateTransactions,
    ));

    final invalid = StateSnapshot([
      const StateSnapshotRecord(
        path: 'system.memory',
        schemaKind: AddressedMemoryImage.kind,
        schemaVersion: AddressedMemoryImage.version,
        configurationIdentity: 'depth=4;dataWidth=8',
        image: 'not-an-image',
      ),
    ]);

    expect(() => registry.restore(invalid), throwsArgumentError);
  });

  test('rejects an invalid endpoint completion', () {
    final registry = StateSnapshotRegistry()
      ..register(TypedStateSnapshotParticipant(
        path: 'system.invalid',
        schemaKind: AddressedMemoryImage.kind,
        schemaVersion: AddressedMemoryImage.version,
        configurationIdentity: 'depth=2;dataWidth=8',
        endpoint: _InvalidCompletionEndpoint(),
      ));

    expect(registry.snapshot, throwsStateError);
  });

  test('coordinates lifecycle phases around snapshot and restore', () {
    final memory = MemoryModel<Logic>(
      Logic(),
      Logic(),
      [DataPortInterface(8, 1)],
      [],
    );
    final lifecycle = _LifecycleParticipant(
      path: 'system.memory',
      endpoint: memory.stateTransactions,
    );
    final registry = StateSnapshotRegistry()..register(lifecycle);
    final coordinator = StateSnapshotCoordinator(registry);

    final snapshot = coordinator.snapshot();
    coordinator.restore(snapshot);

    expect(lifecycle.events, [
      'quiesce',
      'drain',
      'commit',
      'quiesce',
      'drain',
      'commit',
    ]);
  });

  test('aborts all lifecycle participants when a phase fails', () {
    final memory = MemoryModel<Logic>(
      Logic(),
      Logic(),
      [DataPortInterface(8, 1)],
      [],
    );
    final lifecycle = _LifecycleParticipant(
      path: 'system.memory',
      endpoint: memory.stateTransactions,
      failOnDrain: true,
    );
    final coordinator =
        StateSnapshotCoordinator(StateSnapshotRegistry()..register(lifecycle));

    expect(
      coordinator.snapshot,
      throwsA(isA<StateSnapshotTransactionException>()),
    );
    expect(lifecycle.events, ['quiesce', 'drain', 'abort']);
  });

  test('orders dependent participants independently of registration order', () {
    final first = _LifecycleParticipant(
      path: 'payload',
      endpoint: _MemoryEndpoint(),
    );
    final second = _LifecycleParticipant(
      path: 'sidecar',
      endpoint: _MemoryEndpoint(),
      dependencies: ['payload'],
    );
    final registry = StateSnapshotRegistry()
      ..register(second)
      ..register(first);

    expect(
      registry.orderedParticipants.map((participant) => participant.path),
      ['payload', 'sidecar'],
    );
  });

  test('rejects missing and cyclic snapshot dependencies', () {
    final missing = StateSnapshotRegistry()
      ..register(_LifecycleParticipant(
        path: 'sidecar',
        endpoint: _MemoryEndpoint(),
        dependencies: ['payload'],
      ));
    expect(
      () => missing.orderedParticipants,
      throwsA(isA<ArgumentError>()),
    );

    final cyclic = StateSnapshotRegistry()
      ..register(_LifecycleParticipant(
        path: 'a',
        endpoint: _MemoryEndpoint(),
        dependencies: ['b'],
      ))
      ..register(_LifecycleParticipant(
        path: 'b',
        endpoint: _MemoryEndpoint(),
        dependencies: ['a'],
      ));
    expect(
      () => cyclic.orderedParticipants,
      throwsA(isA<ArgumentError>()),
    );
  });

  test('adapts acknowledged addressed-image chunks through the registry', () {
    final endpoint = _ChunkEndpoint(
      AddressedMemoryImage<LogicValue>(
        depth: 8,
        dataWidth: 8,
        entries: {
          1: LogicValue.ofInt(0x11, 8),
          3: LogicValue.ofInt(0x33, 8),
          6: LogicValue.ofInt(0x66, 8),
        },
      ),
    );
    final registry = StateSnapshotRegistry()
      ..register(ChunkedStateSnapshotParticipant(
        path: 'system.payload',
        schemaKind: AddressedMemoryImage.kind,
        schemaVersion: AddressedMemoryImage.version,
        endpoint: endpoint,
        maxEntriesPerChunk: 2,
        configurationIdentity: 'depth=8;dataWidth=8',
      ));

    final snapshot = registry.snapshot(quiescent: true);
    registry.restore(snapshot, quiescent: true);

    final snapshotImage =
        snapshot.records.single.image as AddressedMemoryImage<LogicValue>;
    expect(endpoint.restored?.entries, snapshotImage.entries);
  });

  test('groups sidecar and payload state under one participant', () {
    final sidecar = _LifecycleParticipant(
      path: 'sidecar',
      endpoint: _MemoryEndpoint(),
    );
    final payload = _LifecycleParticipant(
      path: 'payload',
      endpoint: _MemoryEndpoint(),
    );
    final composite = CompositeStateSnapshotParticipant(
      path: 'system.memory',
      schemaKind: 'system.memory',
      schemaVersion: 1,
      children: [sidecar, payload],
    );
    final registry = StateSnapshotRegistry()..register(composite);

    final coordinator = StateSnapshotCoordinator(registry);
    final snapshot = coordinator.snapshot();

    expect(snapshot.records.single.path, 'system.memory');
    final image = snapshot.records.single.image as CompositeStateSnapshotImage;
    expect(image.records.map((record) => record.path), ['sidecar', 'payload']);
    coordinator.restore(snapshot);
    expect(sidecar.events,
        ['quiesce', 'drain', 'commit', 'quiesce', 'drain', 'commit']);
    expect(payload.events, sidecar.events);
  });

  test('declares payload before sidecar regions', () {
    final payload = _LifecycleParticipant(
      path: 'payload',
      endpoint: _MemoryEndpoint(),
    );
    final sidecar = _LifecycleParticipant(
      path: 'sidecar',
      endpoint: _MemoryEndpoint(),
    );
    final composite = CompositeStateSnapshotParticipant.payloadWithSidecars(
      path: 'system.memory',
      schemaKind: 'system.memory',
      schemaVersion: 1,
      payload: payload,
      sidecars: [sidecar],
    );

    final snapshot = (StateSnapshotRegistry()..register(composite))
        .snapshot(quiescent: true);
    final image = snapshot.records.single.image as CompositeStateSnapshotImage;
    expect(image.records.map((record) => record.path), ['payload', 'sidecar']);
  });

  test('restores mixed software and chunked backings and resumes operations',
      () {
    final model = MemoryModel<Logic>(
      Logic(),
      Logic(),
      [DataPortInterface(8, 2)],
      [],
    );
    final modelAddress = LogicValue.ofInt(0, 2);
    final modelValue = LogicValue.ofInt(0xa5, 8);
    model.storage.setData(modelAddress, modelValue);

    final payloadImage = AddressedMemoryImage<LogicValue>(
      depth: 8,
      dataWidth: 8,
      entries: {2: LogicValue.ofInt(0x22, 8)},
    );
    final payloadEndpoint = _ChunkEndpoint(payloadImage);
    final registry = StateSnapshotRegistry()
      ..register(TypedStateSnapshotParticipant(
        path: 'system.model',
        schemaKind: AddressedMemoryImage.kind,
        schemaVersion: AddressedMemoryImage.version,
        configurationIdentity: 'depth=4;dataWidth=8',
        endpoint: model.stateTransactions,
      ))
      ..register(ChunkedStateSnapshotParticipant(
        path: 'system.payload',
        schemaKind: AddressedMemoryImage.kind,
        schemaVersion: AddressedMemoryImage.version,
        configurationIdentity: 'depth=8;dataWidth=8',
        endpoint: payloadEndpoint,
        maxEntriesPerChunk: 1,
      ));
    final coordinator = StateSnapshotCoordinator(registry);
    final snapshot = coordinator.snapshot();

    model.storage.reset();
    coordinator.restore(snapshot);

    expect(model.storage.getData(modelAddress), modelValue);
    expect(
      payloadEndpoint.restored?.entries,
      payloadImage.entries,
    );

    final resumedAddress = LogicValue.ofInt(1, 2);
    final resumedValue = LogicValue.ofInt(0x5c, 8);
    model.storage.setData(resumedAddress, resumedValue);
    expect(model.storage.getData(resumedAddress), resumedValue);
    expect(model.storage.getData(modelAddress), modelValue);
  });

  test('rejects a physical binding mismatch while preserving logical images',
      () {
    const sourceBinding = MemoryBindingIdentity(
      technology: 'macro_1r1w',
      bankCount: 2,
    );
    const targetBinding = MemoryBindingIdentity(
      technology: 'macro_1r1w',
      bankCount: 4,
    );
    final image = AddressedMemoryImage<int>(
      depth: 4,
      dataWidth: 8,
      entries: const {1: 0x44},
    );
    final source = StateSnapshot([
      StateSnapshotRecord(
        path: 'payload',
        schemaKind: AddressedMemoryImage.kind,
        schemaVersion: AddressedMemoryImage.version,
        configurationIdentity: sourceBinding.identity,
        image: image,
      ),
    ]);
    final registry = StateSnapshotRegistry()
      ..register(TypedStateSnapshotParticipant(
        path: 'payload',
        schemaKind: AddressedMemoryImage.kind,
        schemaVersion: AddressedMemoryImage.version,
        configurationIdentity: targetBinding.identity,
        endpoint: _IntegerEndpoint(image),
      ));

    expect(() => registry.restore(source), throwsArgumentError);
  });
}

class _InvalidCompletionEndpoint
    implements StateTransactionEndpoint<AddressedMemoryImage<LogicValue>> {
  @override
  StateTransactionCapabilities get capabilities =>
      StateTransactionCapabilities.software;

  @override
  StateTransactionCompletion<AddressedMemoryImage<LogicValue>> transact(
    StateTransactionRequest<AddressedMemoryImage<LogicValue>> request, {
    bool quiescent = false,
  }) =>
      const StateTransactionCompletion.restore(transactionId: -1);
}

class _LifecycleParticipant<ImageType extends Object>
    extends TypedStateSnapshotParticipant<ImageType>
    implements StateSnapshotLifecycle {
  final List<String> events = [];
  final bool failOnDrain;

  _LifecycleParticipant({
    required super.path,
    required super.endpoint,
    this.failOnDrain = false,
    super.dependencies = const [],
  }) : super(
          schemaKind: 'rohd_hcl.lifecycle',
          schemaVersion: 1,
          configurationIdentity: 'depth=2;dataWidth=8',
        );

  @override
  void quiesce(int transactionId) => events.add('quiesce');

  @override
  void drain(int transactionId) {
    events.add('drain');
    if (failOnDrain) {
      throw StateError('drain failed');
    }
  }

  @override
  void commit(int transactionId) => events.add('commit');

  @override
  void abort(int transactionId) => events.add('abort');
}

class _MemoryEndpoint
    implements StateTransactionEndpoint<AddressedMemoryImage<LogicValue>> {
  @override
  StateTransactionCapabilities get capabilities =>
      StateTransactionCapabilities.software;

  @override
  StateTransactionCompletion<AddressedMemoryImage<LogicValue>> transact(
    StateTransactionRequest<AddressedMemoryImage<LogicValue>> request, {
    bool quiescent = false,
  }) {
    if (request.operation == StateTransactionOperation.snapshot) {
      return StateTransactionCompletion.snapshot(
        transactionId: request.transactionId,
        image: AddressedMemoryImage<LogicValue>(
          depth: 2,
          dataWidth: 8,
          entries: const <int, LogicValue>{},
        ),
      );
    }

    return StateTransactionCompletion.restore(
      transactionId: request.transactionId,
    );
  }
}

class _ChunkEndpoint
    implements
        StateTransactionChunkEndpoint<AddressedMemoryImageChunk<LogicValue>> {
  final AddressedMemoryImage<LogicValue> source;
  AddressedMemoryImage<LogicValue>? restored;
  final List<AddressedMemoryImageChunk<LogicValue>> _restoreChunks = [];

  _ChunkEndpoint(this.source);

  @override
  StateTransactionCapabilities get capabilities => StateTransactionCapabilities(
        transport: StateTransactionTransport.hardware,
        supportsSnapshot: true,
        supportsRestore: true,
        snapshotQuiescence: StateTransactionQuiescence.required,
        restoreQuiescence: StateTransactionQuiescence.required,
        completionMode: StateTransactionCompletionMode.acknowledged,
        atomicRestore: true,
      );

  @override
  StateTransactionChunkCompletion<AddressedMemoryImageChunk<LogicValue>>
      transactChunk(
    StateTransactionChunkRequest<AddressedMemoryImageChunk<LogicValue>>
        request, {
    bool quiescent = false,
  }) {
    capabilities.validateRequest(
      request.operation == StateTransactionChunkOperation.snapshot
          ? StateTransactionOperation.snapshot
          : StateTransactionOperation.restore,
      quiescent: quiescent,
    );
    if (request.operation == StateTransactionChunkOperation.snapshot) {
      final chunks = source.chunks(maxEntries: 2);
      return StateTransactionChunkCompletion(
        transactionId: request.transactionId,
        operation: request.operation,
        index: request.index,
        count: chunks.length,
        complete: request.index == chunks.length - 1,
        chunk: chunks[request.index],
      );
    }

    _restoreChunks.add(request.chunk!);
    if (request.index == request.count - 1) {
      restored = AddressedMemoryImage.fromChunks(_restoreChunks);
      _restoreChunks.clear();
    }
    return StateTransactionChunkCompletion(
      transactionId: request.transactionId,
      operation: request.operation,
      index: request.index,
      count: request.count,
      complete: request.index == request.count - 1,
    );
  }
}

class _IntegerEndpoint
    implements StateTransactionEndpoint<AddressedMemoryImage<int>> {
  final AddressedMemoryImage<int> image;

  _IntegerEndpoint(this.image);

  @override
  StateTransactionCapabilities get capabilities =>
      StateTransactionCapabilities.software;

  @override
  StateTransactionCompletion<AddressedMemoryImage<int>> transact(
    StateTransactionRequest<AddressedMemoryImage<int>> request, {
    bool quiescent = false,
  }) =>
      request.operation == StateTransactionOperation.snapshot
          ? StateTransactionCompletion.snapshot(
              transactionId: request.transactionId,
              image: image,
            )
          : StateTransactionCompletion.restore(
              transactionId: request.transactionId,
            );
}
