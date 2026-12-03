// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// logical_state_images.dart
// Stable logical state images for memory-domain tables.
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
