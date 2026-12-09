// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// state_snapshot_registry.dart
// Registration and orchestration for heterogeneous memory state images.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/src/memory/state/addressed_memory_image.dart';
import 'package:rohd_hcl/src/memory/state/state_transactions.dart';

/// One registered logical state participant in a design snapshot.
abstract interface class StateSnapshotParticipant {
  /// Stable logical path of the participant.
  String get path;

  /// Stable image schema identifier.
  String get schemaKind;

  /// Version of the participant image schema.
  int get schemaVersion;

  /// Stable identity for logical geometry and configuration.
  String get configurationIdentity;

  /// Capability advertised by the participant endpoint.
  StateTransactionCapabilities get capabilities;

  /// Captures this participant's image.
  Object snapshot({required int transactionId, required bool quiescent});

  /// Restores this participant from a validated image.
  void restore({
    required int transactionId,
    required Object image,
    required bool quiescent,
  });
}

/// Optional dependency metadata for deterministic snapshot ordering.
abstract interface class StateSnapshotOrdering {
  /// Logical paths that must be processed before this participant.
  List<String> get dependencies;
}

/// Lifecycle hooks used by coordinated hardware snapshot transactions.
abstract interface class StateSnapshotLifecycle {
  /// Stops new activity for [transactionId].
  void quiesce(int transactionId);

  /// Drains accepted activity before state is accessed.
  void drain(int transactionId);

  /// Makes the transaction visible and releases the participant.
  void commit(int transactionId);

  /// Aborts the transaction and releases any temporary state.
  void abort(int transactionId);
}

/// Phase at which a coordinated snapshot transaction is executing.
enum StateSnapshotTransactionPhase {
  /// Establishing quiescence.
  quiescing,

  /// Draining in-flight activity.
  draining,

  /// Capturing or restoring logical images.
  transferring,

  /// Committing the coordinated boundary.
  committing,
}

/// Failure from a coordinated snapshot transaction.
class StateSnapshotTransactionException implements Exception {
  /// Phase at which the transaction failed.
  final StateSnapshotTransactionPhase phase;

  /// Logical participant involved in the failure, when known.
  final String? path;

  /// Original failure.
  final Object cause;

  /// Creates a transaction failure.
  const StateSnapshotTransactionException({
    required this.phase,
    required this.cause,
    this.path,
  });

  @override
  String toString() => 'State snapshot transaction failed during ${phase.name}'
      '${path == null ? '' : ' for $path'}: $cause';
}

/// Adapts a typed state endpoint to the heterogeneous snapshot registry.
class TypedStateSnapshotParticipant<ImageType extends Object>
    implements StateSnapshotParticipant, StateSnapshotOrdering {
  @override
  final String path;

  @override
  final String schemaKind;

  @override
  final int schemaVersion;

  @override
  final String configurationIdentity;

  /// Typed transaction endpoint owned by this participant.
  final StateTransactionEndpoint<ImageType> endpoint;

  @override
  final List<String> dependencies;

  /// Creates a participant around a typed state endpoint.
  TypedStateSnapshotParticipant({
    required this.path,
    required this.schemaKind,
    required this.schemaVersion,
    required this.endpoint,
    this.configurationIdentity = '',
    List<String> dependencies = const [],
  }) : dependencies = List.unmodifiable(dependencies);

  @override
  StateTransactionCapabilities get capabilities => endpoint.capabilities;

  @override
  Object snapshot({
    required int transactionId,
    required bool quiescent,
  }) {
    final completion = endpoint.transact(
      StateTransactionRequest<ImageType>.snapshot(
        transactionId: transactionId,
      ),
      quiescent: quiescent,
    );
    final image = completion.image;
    if (completion.transactionId != transactionId ||
        completion.operation != StateTransactionOperation.snapshot ||
        image == null) {
      throw StateError(
          'Snapshot endpoint returned an invalid completion for $path.');
    }
    return image;
  }

  @override
  void restore({
    required int transactionId,
    required Object image,
    required bool quiescent,
  }) {
    final completion = endpoint.transact(
      StateTransactionRequest<ImageType>.restore(
        transactionId: transactionId,
        image: image as ImageType,
      ),
      quiescent: quiescent,
    );
    if (completion.transactionId != transactionId ||
        completion.operation != StateTransactionOperation.restore ||
        completion.image != null) {
      throw StateError(
          'Restore endpoint returned an invalid completion for $path.');
    }
  }
}

/// Adapts an acknowledged addressed-image chunk endpoint to the registry.
class ChunkedStateSnapshotParticipant<DataType extends Object>
    implements StateSnapshotParticipant {
  @override
  final String path;

  @override
  final String schemaKind;

  @override
  final int schemaVersion;

  @override
  final String configurationIdentity;

  /// Maximum number of entries sent in each restore chunk.
  final int maxEntriesPerChunk;

  /// Acknowledged chunk endpoint.
  final StateTransactionChunkEndpoint<AddressedMemoryImageChunk<DataType>>
      endpoint;

  /// Creates a chunked addressed-image participant.
  ChunkedStateSnapshotParticipant({
    required this.path,
    required this.schemaKind,
    required this.schemaVersion,
    required this.endpoint,
    required this.maxEntriesPerChunk,
    this.configurationIdentity = '',
  }) {
    if (maxEntriesPerChunk <= 0) {
      throw ArgumentError.value(
        maxEntriesPerChunk,
        'maxEntriesPerChunk',
        'Must be positive.',
      );
    }
  }

  @override
  StateTransactionCapabilities get capabilities => endpoint.capabilities;

  @override
  Object snapshot({
    required int transactionId,
    required bool quiescent,
  }) {
    final chunks = <AddressedMemoryImageChunk<DataType>>[];
    var count = 1;
    for (var index = 0; index < count; index++) {
      final completion = endpoint.transactChunk(
        StateTransactionChunkRequest<AddressedMemoryImageChunk<DataType>>(
          transactionId: transactionId,
          operation: StateTransactionChunkOperation.snapshot,
          index: index,
          count: count,
        ),
        quiescent: quiescent,
      );
      if (completion.transactionId != transactionId ||
          completion.operation != StateTransactionChunkOperation.snapshot ||
          completion.index != index ||
          completion.count <= index ||
          completion.complete != (index == completion.count - 1) ||
          completion.chunk == null) {
        throw StateError('Chunk endpoint returned an invalid completion for '
            '$path.');
      }
      count = completion.count;
      chunks.add(completion.chunk!);
    }
    return AddressedMemoryImage.fromChunks(chunks);
  }

  @override
  void restore({
    required int transactionId,
    required Object image,
    required bool quiescent,
  }) {
    final logicalImage = image as AddressedMemoryImage<DataType>;
    final chunks = logicalImage.chunks(maxEntries: maxEntriesPerChunk);
    for (var index = 0; index < chunks.length; index++) {
      final completion = endpoint.transactChunk(
        StateTransactionChunkRequest<AddressedMemoryImageChunk<DataType>>(
          transactionId: transactionId,
          operation: StateTransactionChunkOperation.restore,
          index: index,
          count: chunks.length,
          chunk: chunks[index],
        ),
        quiescent: quiescent,
      );
      _validateCompletion(
        completion,
        transactionId: transactionId,
        index: index,
        count: chunks.length,
        operation: StateTransactionChunkOperation.restore,
      );
    }
  }

  void _validateCompletion(
    StateTransactionChunkCompletion<AddressedMemoryImageChunk<DataType>>
        completion, {
    required int transactionId,
    required int index,
    required int count,
    required StateTransactionChunkOperation operation,
  }) {
    if (completion.transactionId != transactionId ||
        completion.operation != operation ||
        completion.index != index ||
        completion.count != count ||
        completion.complete != (index == count - 1)) {
      throw StateError('Chunk endpoint returned an invalid completion for '
          '$path.');
    }
  }
}

/// One participant image stored in a complete design snapshot.
class StateSnapshotRecord {
  /// Stable logical path of the participant.
  final String path;

  /// Stable image schema identifier.
  final String schemaKind;

  /// Image schema version.
  final int schemaVersion;

  /// Stable identity for logical geometry and configuration.
  final String configurationIdentity;

  /// Logical state image.
  final Object image;

  /// Creates a snapshot record.
  const StateSnapshotRecord({
    required this.path,
    required this.schemaKind,
    required this.schemaVersion,
    required this.image,
    this.configurationIdentity = '',
  });
}

/// A complete ordered collection of participant images.
class StateSnapshot {
  /// Participant images in dependency order.
  final List<StateSnapshotRecord> records;

  /// Creates a complete state snapshot.
  StateSnapshot(Iterable<StateSnapshotRecord> records)
      : records = List.unmodifiable(records);
}

/// Image containing the coordinated state of a composite participant.
class CompositeStateSnapshotImage {
  /// Child images in deterministic child order.
  final List<StateSnapshotRecord> records;

  /// Creates a composite image.
  CompositeStateSnapshotImage(Iterable<StateSnapshotRecord> records)
      : records = List.unmodifiable(records);
}

/// Groups sidecar and payload participants under one logical boundary.
class CompositeStateSnapshotParticipant
    implements
        StateSnapshotParticipant,
        StateSnapshotOrdering,
        StateSnapshotLifecycle {
  @override
  final String path;

  @override
  final String schemaKind;

  @override
  final int schemaVersion;

  @override
  final String configurationIdentity;

  @override
  final List<String> dependencies;

  /// Child regions captured as one logical participant.
  final List<StateSnapshotParticipant> children;

  /// Creates a composite participant from non-empty child regions.
  CompositeStateSnapshotParticipant({
    required this.path,
    required this.schemaKind,
    required this.schemaVersion,
    required Iterable<StateSnapshotParticipant> children,
    this.configurationIdentity = '',
    this.dependencies = const [],
  }) : children = List.unmodifiable(children) {
    if (this.children.isEmpty) {
      throw ArgumentError.value(children, 'children', 'Must not be empty.');
    }
    final paths = <String>{};
    for (final child in this.children) {
      if (!paths.add(child.path)) {
        throw ArgumentError('Duplicate composite child path ${child.path}.');
      }
    }
  }

  /// Creates a composite with one payload region and one or more sidecars.
  ///
  /// The payload is ordered first in the composite manifest; sidecars retain
  /// the order supplied by [sidecars].
  factory CompositeStateSnapshotParticipant.payloadWithSidecars({
    required String path,
    required String schemaKind,
    required int schemaVersion,
    required StateSnapshotParticipant payload,
    required Iterable<StateSnapshotParticipant> sidecars,
    String configurationIdentity = '',
    List<String> dependencies = const [],
  }) =>
      CompositeStateSnapshotParticipant(
        path: path,
        schemaKind: schemaKind,
        schemaVersion: schemaVersion,
        configurationIdentity: configurationIdentity,
        dependencies: dependencies,
        children: [payload, ...sidecars],
      );

  @override
  StateTransactionCapabilities get capabilities {
    final childCapabilities =
        children.map((child) => child.capabilities).toList(growable: false);
    return StateTransactionCapabilities(
      transport: childCapabilities.any((capability) =>
              capability.transport == StateTransactionTransport.hardware)
          ? StateTransactionTransport.hardware
          : StateTransactionTransport.software,
      supportsSnapshot:
          childCapabilities.every((capability) => capability.supportsSnapshot),
      supportsRestore:
          childCapabilities.every((capability) => capability.supportsRestore),
      snapshotQuiescence: childCapabilities.any((capability) =>
              capability.requiresQuiescence(StateTransactionOperation.snapshot))
          ? StateTransactionQuiescence.required
          : StateTransactionQuiescence.none,
      restoreQuiescence: childCapabilities.any((capability) =>
              capability.requiresQuiescence(StateTransactionOperation.restore))
          ? StateTransactionQuiescence.required
          : StateTransactionQuiescence.none,
      completionMode: childCapabilities.any((capability) =>
              capability.completionMode ==
              StateTransactionCompletionMode.acknowledged)
          ? StateTransactionCompletionMode.acknowledged
          : StateTransactionCompletionMode.immediate,
      atomicRestore:
          childCapabilities.every((capability) => capability.atomicRestore),
    );
  }

  @override
  Object snapshot({
    required int transactionId,
    required bool quiescent,
  }) {
    final records = <StateSnapshotRecord>[];
    for (var index = 0; index < children.length; index++) {
      final child = children[index];
      child.capabilities.validateRequest(
        StateTransactionOperation.snapshot,
        quiescent: quiescent,
      );
      records.add(StateSnapshotRecord(
        path: child.path,
        schemaKind: child.schemaKind,
        schemaVersion: child.schemaVersion,
        configurationIdentity: child.configurationIdentity,
        image: child.snapshot(
          transactionId: transactionId + index,
          quiescent: quiescent,
        ),
      ));
    }
    return CompositeStateSnapshotImage(records);
  }

  @override
  void restore({
    required int transactionId,
    required Object image,
    required bool quiescent,
  }) {
    final compositeImage = image as CompositeStateSnapshotImage;
    if (compositeImage.records.length != children.length) {
      throw ArgumentError('Composite snapshot child count does not match.');
    }
    final recordsByPath = {
      for (final record in compositeImage.records) record.path: record,
    };
    for (var index = 0; index < children.length; index++) {
      final child = children[index];
      final record = recordsByPath[child.path];
      if (record == null ||
          record.schemaKind != child.schemaKind ||
          record.schemaVersion != child.schemaVersion ||
          record.configurationIdentity != child.configurationIdentity) {
        throw ArgumentError(
            'Composite snapshot manifest does not match ${child.path}.');
      }
      child.capabilities.validateRequest(
        StateTransactionOperation.restore,
        quiescent: quiescent,
      );
      child.restore(
        transactionId: transactionId + index,
        image: record.image,
        quiescent: quiescent,
      );
    }
  }

  @override
  void quiesce(int transactionId) {
    for (final child in children) {
      if (child case final StateSnapshotLifecycle lifecycle) {
        lifecycle.quiesce(transactionId);
      }
    }
  }

  @override
  void drain(int transactionId) {
    for (final child in children) {
      if (child case final StateSnapshotLifecycle lifecycle) {
        lifecycle.drain(transactionId);
      }
    }
  }

  @override
  void commit(int transactionId) {
    for (final child in children) {
      if (child case final StateSnapshotLifecycle lifecycle) {
        lifecycle.commit(transactionId);
      }
    }
  }

  @override
  void abort(int transactionId) {
    for (final child in children.reversed) {
      if (child case final StateSnapshotLifecycle lifecycle) {
        lifecycle.abort(transactionId);
      }
    }
  }
}

/// Coordinates snapshots and restores for registered state participants.
class StateSnapshotRegistry {
  final List<StateSnapshotParticipant> _participants = [];

  /// Participants in deterministic registration order.
  List<StateSnapshotParticipant> get participants =>
      List.unmodifiable(_participants);

  /// Participants in dependency order, stable by registration order.
  List<StateSnapshotParticipant> get orderedParticipants =>
      List.unmodifiable(_orderedParticipants);

  List<StateSnapshotParticipant> get _orderedParticipants {
    final byPath = {
      for (final participant in _participants) participant.path: participant,
    };
    final visiting = <String>{};
    final visited = <String>{};
    final ordered = <StateSnapshotParticipant>[];

    void visit(StateSnapshotParticipant participant) {
      if (visited.contains(participant.path)) {
        return;
      }
      if (!visiting.add(participant.path)) {
        throw ArgumentError(
            'Snapshot participant dependencies contain a cycle at '
            '${participant.path}.');
      }
      final dependencies = participant is StateSnapshotOrdering
          ? (participant as StateSnapshotOrdering).dependencies
          : const <String>[];
      for (final dependency in dependencies) {
        final dependencyParticipant = byPath[dependency];
        if (dependencyParticipant == null) {
          throw ArgumentError(
              'Snapshot participant ${participant.path} depends on '
              'unregistered participant $dependency.');
        }
        visit(dependencyParticipant);
      }
      visiting.remove(participant.path);
      visited.add(participant.path);
      ordered.add(participant);
    }

    _participants.forEach(visit);
    return ordered;
  }

  /// Validates a complete snapshot manifest without mutating participants.
  void validateRestore(StateSnapshot snapshot, {bool quiescent = false}) {
    if (snapshot.records.length != _participants.length) {
      throw ArgumentError('Snapshot participant count does not match the '
          'registered design.');
    }
    final recordsByPath = <String, StateSnapshotRecord>{};
    for (final record in snapshot.records) {
      if (recordsByPath.putIfAbsent(record.path, () => record) != record) {
        throw ArgumentError('Snapshot contains duplicate participant '
            '${record.path}.');
      }
    }
    for (final participant in _orderedParticipants) {
      final record = recordsByPath[participant.path];
      if (record == null) {
        throw ArgumentError(
            'Snapshot is missing participant ${participant.path}.');
      }
      if (record.path != participant.path ||
          record.schemaKind != participant.schemaKind ||
          record.schemaVersion != participant.schemaVersion ||
          record.configurationIdentity != participant.configurationIdentity) {
        throw ArgumentError('Snapshot manifest does not match participant '
            '${participant.path}.');
      }
      participant.capabilities.validateRequest(
        StateTransactionOperation.restore,
        quiescent: quiescent,
      );
    }
  }

  /// Registers a participant under a unique logical path.
  void register(StateSnapshotParticipant participant) {
    if (participant.path.isEmpty) {
      throw ArgumentError.value(participant.path, 'path', 'Must not be empty.');
    }
    if (participant.schemaVersion <= 0) {
      throw ArgumentError.value(
          participant.schemaVersion, 'schemaVersion', 'Must be positive.');
    }
    if (_participants.any((existing) => existing.path == participant.path)) {
      throw ArgumentError('Duplicate snapshot participant path '
          '${participant.path}.');
    }
    _participants.add(participant);
  }

  /// Captures all registered participants in dependency order.
  StateSnapshot snapshot({bool quiescent = false}) {
    final records = <StateSnapshotRecord>[];
    final orderedParticipants = _orderedParticipants;
    for (var index = 0; index < orderedParticipants.length; index++) {
      final participant = orderedParticipants[index];
      participant.capabilities.validateRequest(
        StateTransactionOperation.snapshot,
        quiescent: quiescent,
      );
      records.add(StateSnapshotRecord(
        path: participant.path,
        schemaKind: participant.schemaKind,
        schemaVersion: participant.schemaVersion,
        configurationIdentity: participant.configurationIdentity,
        image: participant.snapshot(
          transactionId: index,
          quiescent: quiescent,
        ),
      ));
    }
    return StateSnapshot(records);
  }

  /// Validates and then restores all registered participants.
  void restore(StateSnapshot snapshot, {bool quiescent = false}) {
    validateRestore(snapshot, quiescent: quiescent);
    final recordsByPath = {
      for (final record in snapshot.records) record.path: record,
    };
    for (var index = 0; index < _orderedParticipants.length; index++) {
      final participant = _orderedParticipants[index];
      participant.restore(
        transactionId: index,
        image: recordsByPath[participant.path]!.image,
        quiescent: quiescent,
      );
    }
  }
}

/// Coordinates quiescence, transfer, and commit for a snapshot registry.
class StateSnapshotCoordinator {
  /// Registry containing the logical participants.
  final StateSnapshotRegistry registry;

  /// Creates a coordinator for [registry].
  const StateSnapshotCoordinator(this.registry);

  /// Captures a snapshot across all participants as one lifecycle transaction.
  StateSnapshot snapshot() {
    const transactionId = 0;
    final lifecycleParticipants = _lifecycleParticipants;
    try {
      _runPhase(
        StateSnapshotTransactionPhase.quiescing,
        transactionId,
        lifecycleParticipants,
        (participant) => participant.quiesce(transactionId),
      );
      _runPhase(
        StateSnapshotTransactionPhase.draining,
        transactionId,
        lifecycleParticipants,
        (participant) => participant.drain(transactionId),
      );
      final result = registry.snapshot(quiescent: true);
      _runPhase(
        StateSnapshotTransactionPhase.committing,
        transactionId,
        lifecycleParticipants,
        (participant) => participant.commit(transactionId),
      );
      return result;
    } catch (error) {
      _abort(transactionId, lifecycleParticipants);
      rethrow;
    }
  }

  /// Restores [snapshot] across all participants as one lifecycle transaction.
  void restore(StateSnapshot snapshot) {
    registry.validateRestore(snapshot, quiescent: true);
    const transactionId = 0;
    final lifecycleParticipants = _lifecycleParticipants;
    try {
      _runPhase(
        StateSnapshotTransactionPhase.quiescing,
        transactionId,
        lifecycleParticipants,
        (participant) => participant.quiesce(transactionId),
      );
      _runPhase(
        StateSnapshotTransactionPhase.draining,
        transactionId,
        lifecycleParticipants,
        (participant) => participant.drain(transactionId),
      );
      registry.restore(snapshot, quiescent: true);
      _runPhase(
        StateSnapshotTransactionPhase.committing,
        transactionId,
        lifecycleParticipants,
        (participant) => participant.commit(transactionId),
      );
    } catch (error) {
      _abort(transactionId, lifecycleParticipants);
      rethrow;
    }
  }

  List<StateSnapshotLifecycle> get _lifecycleParticipants => [
        for (final participant in registry.orderedParticipants)
          if (participant is StateSnapshotLifecycle)
            participant as StateSnapshotLifecycle,
      ];

  void _runPhase(
    StateSnapshotTransactionPhase phase,
    int transactionId,
    List<StateSnapshotLifecycle> participants,
    void Function(StateSnapshotLifecycle) action,
  ) {
    for (final participant in participants) {
      try {
        action(participant);
      } catch (error) {
        throw StateSnapshotTransactionException(
          phase: phase,
          cause: error,
          path: _pathOf(participant),
        );
      }
    }
  }

  void _abort(int transactionId, List<StateSnapshotLifecycle> participants) {
    for (final participant in participants.reversed) {
      try {
        participant.abort(transactionId);
      } on Object {
        // Preserve the original transaction failure.
      }
    }
  }

  String? _pathOf(StateSnapshotLifecycle lifecycle) {
    for (final participant in registry.participants) {
      if (identical(participant, lifecycle)) {
        return participant.path;
      }
    }
    return null;
  }
}
