// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// logical_state_images.dart
// Stable logical state images for tagged and associative tables.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

/// Encodes one caller-defined state-image value as JSON-compatible data.
typedef StateValueEncoder<ValueType extends Object> = Object? Function(
    ValueType value);

/// Decodes one caller-defined image value from JSON-compatible data.
typedef StateValueDecoder<ValueType extends Object> = ValueType Function(
    Object? encoded);

void _validateHeader(
    Map<String, Object?> json, String expectedKind, int expectedVersion) {
  if (json['kind'] != expectedKind || json['version'] != expectedVersion) {
    throw FormatException(
        'Expected $expectedKind state image version $expectedVersion.');
  }
}

int _positiveInt(Map<String, Object?> json, String field) {
  final value = json[field];
  if (value is! int || value <= 0) {
    throw FormatException('$field must be a positive integer.');
  }
  return value;
}

List<Object?> _entryList(Map<String, Object?> json) {
  final entries = json['entries'];
  if (entries is! List<Object?>) {
    throw const FormatException('entries must be a list.');
  }
  return entries;
}

Map<String, Object?> _entryMap(Object? encoded) {
  if (encoded is! Map<String, Object?>) {
    throw const FormatException('Each state entry must be an object.');
  }
  return encoded;
}

int _entryIndex(Map<String, Object?> entry, int capacity) {
  final index = entry['index'];
  if (index is! int || index < 0 || index >= capacity) {
    throw FormatException('Entry index must be between 0 and ${capacity - 1}.');
  }
  return index;
}

void _validateTags(Set<int> tags, int capacity, String field) {
  if (tags.any((tag) => tag < 0 || tag >= capacity)) {
    throw ArgumentError('$field contains an out-of-range tag.');
  }
}

Set<int> _decodeTagSet(Map<String, Object?> json, String field, int capacity) {
  final encoded = json[field];
  if (encoded is! List<Object?>) {
    throw FormatException('$field must be a list.');
  }
  final decoded = <int>{};
  for (final value in encoded) {
    if (value is! int || value < 0 || value >= capacity) {
      throw FormatException('$field contains an invalid tag.');
    }
    if (!decoded.add(value)) {
      throw FormatException('Duplicate tag $value in $field.');
    }
  }
  return decoded;
}

/// A stable logical image of a direct-index tagged-state table.
///
/// List position is the public transaction tag. A `null` entry is unallocated;
/// stale payload bits from an invalid hardware slot are intentionally omitted.
/// {@category Memory}
class TaggedStateTableImage<DataType extends Object> {
  /// Current schema version.
  static const version = 1;

  /// Stable schema identifier.
  static const kind = 'rohd_hcl.combinational_tagged_state_table';

  /// Logical payload at each tag, or `null` when unallocated.
  final List<DataType?> entries;

  /// Creates a tagged-state image.
  TaggedStateTableImage(Iterable<DataType?> entries)
      : entries = List.unmodifiable(entries) {
    if (this.entries.isEmpty) {
      throw ArgumentError.value(entries, 'entries', 'Must not be empty.');
    }
  }

  /// Number of addressable tags.
  int get capacity => entries.length;

  /// Number of allocated tags.
  int get allocatedCount => entries.whereType<DataType>().length;

  /// Allocated physical tags.
  Iterable<int> get allocatedTags sync* {
    for (var index = 0; index < capacity; index++) {
      if (entries[index] != null) {
        yield index;
      }
    }
  }

  /// Encodes this image without exposing an implementation's private layout.
  Map<String, Object?> toJson(StateValueEncoder<DataType> encodeData) => {
        'kind': kind,
        'version': version,
        'capacity': capacity,
        'entries': [
          for (final index in allocatedTags)
            {'index': index, 'data': encodeData(entries[index]!)},
        ],
      };

  /// Decodes a tagged-state image.
  static TaggedStateTableImage<DataType> fromJson<DataType extends Object>(
    Map<String, Object?> json,
    StateValueDecoder<DataType> decodeData,
  ) {
    _validateHeader(json, kind, version);
    final capacity = _positiveInt(json, 'capacity');
    final decoded = List<DataType?>.filled(capacity, null);
    for (final encoded in _entryList(json)) {
      final entry = _entryMap(encoded);
      final index = _entryIndex(entry, capacity);
      if (decoded[index] != null) {
        throw FormatException('Duplicate state entry index $index.');
      }
      decoded[index] = decodeData(entry['data']);
    }
    return TaggedStateTableImage(decoded);
  }
}

/// A tagged-state image with payload and allocation sidecar regions explicit.
///
/// The payload list may contain stale or omitted values for unallocated tags,
/// but every allocated tag must have a payload. This keeps the indexed payload
/// binding separate from the validity sidecar while preserving one logical
/// snapshot boundary.
/// {@category Memory}
class TaggedStatePayloadSidecarImage<DataType extends Object> {
  /// Current schema version.
  static const version = 1;

  /// Stable schema identifier.
  static const kind = 'rohd_hcl.tagged_state_payload_sidecar';

  /// Payload value at each physical tag.
  final List<DataType?> payloads;

  /// Tags marked allocated by the validity sidecar.
  final Set<int> allocatedTags;

  /// Creates an explicit payload and allocation-sidecar image.
  TaggedStatePayloadSidecarImage({
    required Iterable<DataType?> payloads,
    required Iterable<int> allocatedTags,
  })  : payloads = List.unmodifiable(payloads),
        allocatedTags = Set.unmodifiable(allocatedTags) {
    if (this.payloads.isEmpty ||
        this
            .allocatedTags
            .any((tag) => tag < 0 || tag >= this.payloads.length)) {
      throw ArgumentError('Payloads and allocated tags must share a '
          'positive, in-range capacity.');
    }

    if (this.allocatedTags.any((tag) => this.payloads[tag] == null)) {
      throw ArgumentError('Every allocated tag must have a non-null payload.');
    }
  }

  /// Number of addressable tags.
  int get capacity => payloads.length;

  /// Number of allocated tags.
  int get allocatedCount => allocatedTags.length;

  /// Encodes payload and sidecar regions independently.
  Map<String, Object?> toJson(StateValueEncoder<DataType> encodeData) => {
        'kind': kind,
        'version': version,
        'capacity': capacity,
        'allocatedTags': allocatedTags.toList()..sort(),
        'payloads': [
          for (var index = 0; index < capacity; index++)
            if (allocatedTags.contains(index))
              {'index': index, 'data': encodeData(payloads[index]!)},
        ],
      };

  /// Decodes an explicit payload and allocation-sidecar image.
  static TaggedStatePayloadSidecarImage<DataType>
      fromJson<DataType extends Object>(
    Map<String, Object?> json,
    StateValueDecoder<DataType> decodeData,
  ) {
    _validateHeader(json, kind, version);
    final capacity = _positiveInt(json, 'capacity');
    final encodedTags = json['allocatedTags'];
    if (encodedTags is! List<Object?>) {
      throw const FormatException('allocatedTags must be a list.');
    }
    final allocated = <int>{};
    for (final encoded in encodedTags) {
      if (encoded is! int || encoded < 0 || encoded >= capacity) {
        throw const FormatException('allocatedTags contains an invalid tag.');
      }
      if (!allocated.add(encoded)) {
        throw FormatException('Duplicate allocated tag $encoded.');
      }
    }
    final payloads = List<DataType?>.filled(capacity, null);
    for (final encoded in _entryList({'entries': json['payloads']})) {
      final entry = _entryMap(encoded);
      final index = _entryIndex(entry, capacity);
      if (payloads[index] != null) {
        throw FormatException('Duplicate payload index $index.');
      }
      payloads[index] = decodeData(entry['data']);
    }
    return TaggedStatePayloadSidecarImage(
      payloads: payloads,
      allocatedTags: allocated,
    );
  }
}

/// A replay-buffer image with payload and scheduling sidecars explicit.
///
/// Payloads and reasons are retained independently from occupancy, eligibility,
/// and backoff state. Unoccupied entries may contain stale or omitted payloads,
/// but every occupied tag must have both payload and reason state.
/// {@category Memory}
class TaggedReplayBufferImage<DataType extends Object> {
  /// Current schema version.
  static const version = 1;

  /// Stable schema identifier.
  static const kind = 'rohd_hcl.tagged_replay_buffer';

  /// Payload value at each replay tag.
  final List<DataType?> payloads;

  /// Replay reason at each tag.
  final List<int?> reasons;

  /// Tags with retained replay payloads.
  final Set<int> occupiedTags;

  /// Occupied tags currently eligible for selection.
  final Set<int> eligibleTags;

  /// Remaining backoff cycles at each tag.
  final List<int> backoffRemaining;

  /// Creates an explicit replay payload and sidecar image.
  TaggedReplayBufferImage({
    required Iterable<DataType?> payloads,
    required Iterable<int?> reasons,
    required Iterable<int> occupiedTags,
    required Iterable<int> eligibleTags,
    required Iterable<int> backoffRemaining,
  })  : payloads = List.unmodifiable(payloads),
        reasons = List.unmodifiable(reasons),
        occupiedTags = Set.unmodifiable(occupiedTags),
        eligibleTags = Set.unmodifiable(eligibleTags),
        backoffRemaining = List.unmodifiable(backoffRemaining) {
    final capacity = this.payloads.length;
    if (capacity == 0 ||
        this.reasons.length != capacity ||
        this.backoffRemaining.length != capacity) {
      throw ArgumentError('Replay payload and sidecar regions must share '
          'a positive capacity.');
    }
    _validateTags(this.occupiedTags, capacity, 'occupiedTags');
    _validateTags(this.eligibleTags, capacity, 'eligibleTags');
    if (this.eligibleTags.difference(this.occupiedTags).isNotEmpty) {
      throw ArgumentError('eligibleTags must be a subset of occupiedTags.');
    }
    if (this.backoffRemaining.any((cycles) => cycles < 0)) {
      throw ArgumentError('Backoff cycles must not be negative.');
    }
    for (final tag in this.occupiedTags) {
      if (this.payloads[tag] == null || this.reasons[tag] == null) {
        throw ArgumentError(
            'Every occupied tag must have payload and reason state.');
      }
    }
  }

  /// Number of addressable replay tags.
  int get capacity => payloads.length;

  /// Number of retained replay entries.
  int get occupancy => occupiedTags.length;

  /// Encodes payload and scheduling sidecars independently.
  Map<String, Object?> toJson(StateValueEncoder<DataType> encodeData) => {
        'kind': kind,
        'version': version,
        'capacity': capacity,
        'occupiedTags': occupiedTags.toList()..sort(),
        'eligibleTags': eligibleTags.toList()..sort(),
        'payloads': [
          for (var index = 0; index < capacity; index++)
            if (occupiedTags.contains(index))
              {
                'index': index,
                'data': encodeData(payloads[index]!),
                'reason': reasons[index],
              },
        ],
        'backoffRemaining': backoffRemaining,
      };

  /// Decodes an explicit replay payload and sidecar image.
  static TaggedReplayBufferImage<DataType> fromJson<DataType extends Object>(
    Map<String, Object?> json,
    StateValueDecoder<DataType> decodeData,
  ) {
    _validateHeader(json, kind, version);
    final capacity = _positiveInt(json, 'capacity');
    final occupied = _decodeTagSet(json, 'occupiedTags', capacity);
    final eligible = _decodeTagSet(json, 'eligibleTags', capacity);
    final encodedBackoff = json['backoffRemaining'];
    if (encodedBackoff is! List<Object?> ||
        encodedBackoff.length != capacity ||
        encodedBackoff.any((value) => value is! int || value < 0)) {
      throw const FormatException(
          'backoffRemaining must contain non-negative values for every tag.');
    }
    final payloads = List<DataType?>.filled(capacity, null);
    final reasons = List<int?>.filled(capacity, null);
    for (final encoded in _entryList({'entries': json['payloads']})) {
      final entry = _entryMap(encoded);
      final index = _entryIndex(entry, capacity);
      if (payloads[index] != null || reasons[index] != null) {
        throw FormatException('Duplicate replay payload index $index.');
      }
      final reason = entry['reason'];
      if (reason is! int) {
        throw const FormatException('Replay reason must be an integer.');
      }
      payloads[index] = decodeData(entry['data']);
      reasons[index] = reason;
    }
    return TaggedReplayBufferImage(
      payloads: payloads,
      reasons: reasons,
      occupiedTags: occupied,
      eligibleTags: eligible,
      backoffRemaining: encodedBackoff.cast<int>(),
    );
  }
}

/// Logical ownership state of a bounded index allocator.
///
/// The image records which physical indices are owned without exposing whether
/// hardware tracks that state as a bitmap, free list, ring, or memory.
/// {@category Memory}
class IndexAllocatorOwnershipImage {
  /// Current schema version.
  static const version = 1;

  /// Stable schema identifier.
  static const kind = 'rohd_hcl.index_allocator_ownership';

  /// Number of managed physical indices.
  final int capacity;

  /// Physical indices currently owned by clients.
  final Set<int> allocatedIndices;

  /// Creates an allocator ownership image.
  IndexAllocatorOwnershipImage({
    required this.capacity,
    required Iterable<int> allocatedIndices,
  }) : allocatedIndices = Set.unmodifiable(allocatedIndices) {
    if (capacity <= 0 ||
        this.allocatedIndices.any((index) => index < 0 || index >= capacity)) {
      throw ArgumentError(
          'Allocator capacity must be positive and contain every index.');
    }
  }

  /// Number of currently owned indices.
  int get allocatedCount => allocatedIndices.length;

  /// Physical indices currently available for allocation.
  Iterable<int> get freeIndices sync* {
    for (var index = 0; index < capacity; index++) {
      if (!allocatedIndices.contains(index)) {
        yield index;
      }
    }
  }

  /// Encodes ownership independently of allocator implementation.
  Map<String, Object?> toJson() => {
        'kind': kind,
        'version': version,
        'capacity': capacity,
        'allocatedIndices': allocatedIndices.toList()..sort(),
      };

  /// Decodes allocator ownership.
  factory IndexAllocatorOwnershipImage.fromJson(Map<String, Object?> json) {
    _validateHeader(json, kind, version);
    final capacity = _positiveInt(json, 'capacity');
    final encoded = json['allocatedIndices'];
    if (encoded is! List<Object?> || encoded.any((index) => index is! int)) {
      throw const FormatException('allocatedIndices must be an integer list.');
    }
    final indices = encoded.cast<int>();
    if (indices.toSet().length != indices.length) {
      throw const FormatException('allocatedIndices must not contain repeats.');
    }
    return IndexAllocatorOwnershipImage(
      capacity: capacity,
      allocatedIndices: indices,
    );
  }
}

/// One allocated entry in a reference-counted associative table image.
/// {@category Memory}
class ReferenceCountedAssociativeEntryImage<KeyType extends Object> {
  /// Associative key stored at this physical index.
  final KeyType key;

  /// Number of live references.
  final int referenceCount;

  /// Creates an allocated reference-counted entry.
  const ReferenceCountedAssociativeEntryImage({
    required this.key,
    required this.referenceCount,
  }) : assert(referenceCount > 0, 'referenceCount must be positive');
}

/// Logical state of a reference-counted associative table.
///
/// List position preserves physical allocation ownership while avoiding any
/// dependence on the implementation's free-list representation.
/// {@category Memory}
class ReferenceCountedAssociativeTableImage<KeyType extends Object> {
  /// Current schema version.
  static const version = 1;

  /// Stable schema identifier.
  static const kind = 'rohd_hcl.reference_counted_associative_table';

  /// Allocated entries by physical index.
  final List<ReferenceCountedAssociativeEntryImage<KeyType>?> entries;

  /// Creates a reference-counted associative image.
  ReferenceCountedAssociativeTableImage(
      Iterable<ReferenceCountedAssociativeEntryImage<KeyType>?> entries)
      : entries = List.unmodifiable(entries) {
    if (this.entries.isEmpty) {
      throw ArgumentError.value(entries, 'entries', 'Must not be empty.');
    }
    final keys = <KeyType>{};
    for (final entry in this
        .entries
        .whereType<ReferenceCountedAssociativeEntryImage<KeyType>>()) {
      if (entry.referenceCount <= 0) {
        throw ArgumentError('Allocated reference counts must be positive.');
      }
      if (!keys.add(entry.key)) {
        throw ArgumentError('Associative image keys must be unique.');
      }
    }
  }

  /// Number of physical entries.
  int get capacity => entries.length;

  /// Number of allocated entries.
  int get allocatedCount => entries
      .whereType<ReferenceCountedAssociativeEntryImage<KeyType>>()
      .length;

  /// Physical indices owned by allocated entries.
  Iterable<int> get allocatedIndices sync* {
    for (var index = 0; index < capacity; index++) {
      if (entries[index] != null) {
        yield index;
      }
    }
  }

  /// Physical indices available for allocation.
  Iterable<int> get freeIndices sync* {
    for (var index = 0; index < capacity; index++) {
      if (entries[index] == null) {
        yield index;
      }
    }
  }

  /// Encodes this image in physical-index order.
  Map<String, Object?> toJson(StateValueEncoder<KeyType> encodeKey) => {
        'kind': kind,
        'version': version,
        'capacity': capacity,
        'entries': [
          for (final index in allocatedIndices)
            {
              'index': index,
              'key': encodeKey(entries[index]!.key),
              'referenceCount': entries[index]!.referenceCount,
            },
        ],
      };

  /// Decodes a reference-counted associative image.
  static ReferenceCountedAssociativeTableImage<KeyType>
      fromJson<KeyType extends Object>(
    Map<String, Object?> json,
    StateValueDecoder<KeyType> decodeKey,
  ) {
    _validateHeader(json, kind, version);
    final capacity = _positiveInt(json, 'capacity');
    final decoded =
        List<ReferenceCountedAssociativeEntryImage<KeyType>?>.filled(
            capacity, null);
    for (final encoded in _entryList(json)) {
      final entry = _entryMap(encoded);
      final index = _entryIndex(entry, capacity);
      final referenceCount = entry['referenceCount'];
      if (decoded[index] != null) {
        throw FormatException('Duplicate state entry index $index.');
      }
      if (referenceCount is! int || referenceCount <= 0) {
        throw const FormatException(
            'referenceCount must be a positive integer.');
      }
      decoded[index] = ReferenceCountedAssociativeEntryImage(
        key: decodeKey(entry['key']),
        referenceCount: referenceCount,
      );
    }
    return ReferenceCountedAssociativeTableImage(decoded);
  }
}

/// One allocated miss-status entry.
/// {@category Memory}
class MissStatusEntryImage<LineAddressType extends Object,
    TransactionTagType extends Object, MetadataType extends Object> {
  /// Cache-line address used for associative lookup.
  final LineAddressType lineAddress;

  /// Transaction tag owning the external miss.
  final TransactionTagType transactionTag;

  /// Caller-defined miss metadata.
  final MetadataType metadata;

  /// Number of merged requests.
  final int mergeCount;

  /// Whether the external request has issued.
  final bool issued;

  /// Whether the external response has completed.
  final bool completed;

  /// Creates one allocated miss-status entry.
  const MissStatusEntryImage({
    required this.lineAddress,
    required this.transactionTag,
    required this.metadata,
    required this.mergeCount,
    required this.issued,
    required this.completed,
  }) : assert(mergeCount > 0, 'mergeCount must be positive');
}

/// Logical state of a miss-status table.
///
/// The image includes lifecycle state and physical ownership but not the
/// implementation's associative tags, free list, or storage partitioning.
/// {@category Memory}
class MissStatusTableImage<LineAddressType extends Object,
    TransactionTagType extends Object, MetadataType extends Object> {
  /// Current schema version.
  static const version = 1;

  /// Stable schema identifier.
  static const kind = 'rohd_hcl.combinational_miss_status_table';

  /// Allocated misses by physical index.
  final List<
      MissStatusEntryImage<LineAddressType, TransactionTagType,
          MetadataType>?> entries;

  /// Creates a miss-status image.
  MissStatusTableImage(
      Iterable<
              MissStatusEntryImage<LineAddressType, TransactionTagType,
                  MetadataType>?>
          entries)
      : entries = List.unmodifiable(entries) {
    if (this.entries.isEmpty) {
      throw ArgumentError.value(entries, 'entries', 'Must not be empty.');
    }
    final lines = <LineAddressType>{};
    for (final entry in this.entries.whereType<
        MissStatusEntryImage<LineAddressType, TransactionTagType,
            MetadataType>>()) {
      if (entry.mergeCount <= 0) {
        throw ArgumentError('Allocated merge counts must be positive.');
      }
      if (!lines.add(entry.lineAddress)) {
        throw ArgumentError('Miss-status line addresses must be unique.');
      }
    }
  }

  /// Number of physical miss entries.
  int get capacity => entries.length;

  /// Number of allocated line misses.
  int get allocatedCount => entries
      .whereType<
          MissStatusEntryImage<LineAddressType, TransactionTagType,
              MetadataType>>()
      .length;

  /// Physical indices owned by allocated misses.
  Iterable<int> get allocatedIndices sync* {
    for (var index = 0; index < capacity; index++) {
      if (entries[index] != null) {
        yield index;
      }
    }
  }

  /// Physical indices available for allocation.
  Iterable<int> get freeIndices sync* {
    for (var index = 0; index < capacity; index++) {
      if (entries[index] == null) {
        yield index;
      }
    }
  }

  /// Encodes this image in physical-index order.
  Map<String, Object?> toJson({
    required StateValueEncoder<LineAddressType> encodeLineAddress,
    required StateValueEncoder<TransactionTagType> encodeTransactionTag,
    required StateValueEncoder<MetadataType> encodeMetadata,
  }) =>
      {
        'kind': kind,
        'version': version,
        'capacity': capacity,
        'entries': [
          for (final index in allocatedIndices)
            {
              'index': index,
              'lineAddress': encodeLineAddress(entries[index]!.lineAddress),
              'transactionTag':
                  encodeTransactionTag(entries[index]!.transactionTag),
              'metadata': encodeMetadata(entries[index]!.metadata),
              'mergeCount': entries[index]!.mergeCount,
              'issued': entries[index]!.issued,
              'completed': entries[index]!.completed,
            },
        ],
      };

  /// Decodes a miss-status image.
  static MissStatusTableImage<LineAddressType, TransactionTagType, MetadataType>
      fromJson<LineAddressType extends Object,
          TransactionTagType extends Object, MetadataType extends Object>(
    Map<String, Object?> json, {
    required StateValueDecoder<LineAddressType> decodeLineAddress,
    required StateValueDecoder<TransactionTagType> decodeTransactionTag,
    required StateValueDecoder<MetadataType> decodeMetadata,
  }) {
    _validateHeader(json, kind, version);
    final capacity = _positiveInt(json, 'capacity');
    final decoded = List<
        MissStatusEntryImage<LineAddressType, TransactionTagType,
            MetadataType>?>.filled(capacity, null);
    for (final encoded in _entryList(json)) {
      final entry = _entryMap(encoded);
      final index = _entryIndex(entry, capacity);
      final mergeCount = entry['mergeCount'];
      final issued = entry['issued'];
      final completed = entry['completed'];
      if (decoded[index] != null) {
        throw FormatException('Duplicate state entry index $index.');
      }
      if (mergeCount is! int || mergeCount <= 0) {
        throw const FormatException('mergeCount must be a positive integer.');
      }
      if (issued is! bool || completed is! bool) {
        throw const FormatException('Lifecycle fields must be booleans.');
      }
      decoded[index] = MissStatusEntryImage(
        lineAddress: decodeLineAddress(entry['lineAddress']),
        transactionTag: decodeTransactionTag(entry['transactionTag']),
        metadata: decodeMetadata(entry['metadata']),
        mergeCount: mergeCount,
        issued: issued,
        completed: completed,
      );
    }
    return MissStatusTableImage(decoded);
  }
}

/// A logical image of set-associative tags, payloads, and validity sidecars.
///
/// Entries are flattened in set-major order. Invalid entries are omitted from
/// [allocatedSlots], so stale payload and tag bits are not part of the logical
/// cache state.
class SetAssociativeCacheSidecarImage<DataType extends Object> {
  /// Current schema version.
  static const version = 1;

  /// Stable schema identifier.
  static const kind = 'rohd_hcl.set_associative_cache_sidecar';

  /// Number of cache sets.
  final int setCount;

  /// Number of ways per set.
  final int wayCount;

  /// Tag at each flattened slot.
  final List<int?> tags;

  /// Payload at each flattened slot.
  final List<DataType?> payloads;

  /// Valid flattened slots.
  final Set<int> allocatedSlots;

  /// Creates a validated set-associative cache image.
  SetAssociativeCacheSidecarImage({
    required this.setCount,
    required this.wayCount,
    required Iterable<int?> tags,
    required Iterable<DataType?> payloads,
    required Iterable<int> allocatedSlots,
  })  : tags = List.unmodifiable(tags),
        payloads = List.unmodifiable(payloads),
        allocatedSlots = Set.unmodifiable(allocatedSlots) {
    if (setCount <= 0 || wayCount <= 0) {
      throw ArgumentError('Set and way counts must be positive.');
    }
    final capacity = setCount * wayCount;
    if (this.tags.length != capacity || this.payloads.length != capacity) {
      throw ArgumentError('Tags and payloads must match cache capacity.');
    }
    if (this.allocatedSlots.any((slot) => slot < 0 || slot >= capacity)) {
      throw ArgumentError('Allocated slot is outside cache capacity.');
    }
    for (final slot in this.allocatedSlots) {
      if (this.tags[slot] == null || this.payloads[slot] == null) {
        throw ArgumentError('Allocated slots must contain tag and payload.');
      }
    }
  }

  /// Number of flattened cache slots.
  int get capacity => setCount * wayCount;

  /// Converts a set/way pair into a flattened slot.
  int slot(int set, int way) {
    if (set < 0 || set >= setCount || way < 0 || way >= wayCount) {
      throw RangeError('Set/way pair is outside cache geometry.');
    }
    return set * wayCount + way;
  }

  /// Encodes this image as JSON-compatible data.
  Map<String, Object?> toJson(StateValueEncoder<DataType> encodeData) => {
        'kind': kind,
        'version': version,
        'setCount': setCount,
        'wayCount': wayCount,
        'entries': [
          for (final index in allocatedSlots.toList()..sort())
            {
              'slot': index,
              'tag': tags[index],
              'data': encodeData(payloads[index]!),
            },
        ],
      };

  /// Decodes a set-associative cache image.
  static SetAssociativeCacheSidecarImage<DataType>
      fromJson<DataType extends Object>(
    Map<String, Object?> json,
    StateValueDecoder<DataType> decodeData,
  ) {
    _validateHeader(json, kind, version);
    final setCount = _positiveInt(json, 'setCount');
    final wayCount = _positiveInt(json, 'wayCount');
    final capacity = setCount * wayCount;
    final tags = List<int?>.filled(capacity, null);
    final payloads = List<DataType?>.filled(capacity, null);
    final allocated = <int>{};
    for (final encoded in _entryList(json)) {
      final entry = _entryMap(encoded);
      final slot = entry['slot'];
      final tag = entry['tag'];
      if (slot is! int || slot < 0 || slot >= capacity || tag is! int) {
        throw const FormatException('Cache entry has an invalid slot or tag.');
      }
      if (!allocated.add(slot)) {
        throw FormatException('Duplicate cache entry slot $slot.');
      }
      tags[slot] = tag;
      payloads[slot] = decodeData(entry['data']);
    }
    return SetAssociativeCacheSidecarImage(
      setCount: setCount,
      wayCount: wayCount,
      tags: tags,
      payloads: payloads,
      allocatedSlots: allocated,
    );
  }
}
