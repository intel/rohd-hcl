// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// addressed_memory_image.dart
// Backing-independent logical image for addressed memory contents.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

/// Backing-independent logical image of addressed memory contents.
class AddressedMemoryImage<DataType extends Object> {
  /// Current schema version.
  static const version = 1;

  /// Stable schema identifier.
  static const kind = 'rohd_hcl.addressed_memory';

  /// Number of addressable words.
  final int depth;

  /// Width of each logical data word.
  final int dataWidth;

  /// Valid logical words indexed by address.
  final Map<int, DataType> entries;

  /// Creates an addressed-memory image.
  AddressedMemoryImage({
    required this.depth,
    required this.dataWidth,
    required Map<int, DataType> entries,
  }) : entries = Map.unmodifiable(entries) {
    if (depth <= 0 || dataWidth <= 0) {
      throw ArgumentError('Memory depth and data width must be positive.');
    }
    if (this.entries.keys.any((address) => address < 0 || address >= depth)) {
      throw ArgumentError(
          'Memory entries must address words within the depth.');
    }
  }

  /// Number of valid logical words.
  int get validEntryCount => entries.length;

  /// Addresses containing valid logical words, in ascending order.
  Iterable<int> get validAddresses => entries.keys.toList()..sort();

  /// Splits this image into bounded chunks in ascending address order.
  List<AddressedMemoryImageChunk<DataType>> chunks({
    required int maxEntries,
  }) {
    if (maxEntries <= 0) {
      throw ArgumentError.value(
        maxEntries,
        'maxEntries',
        'Must be positive.',
      );
    }
    final addresses = validAddresses.toList();
    final chunkCount = addresses.isEmpty
        ? 1
        : (addresses.length + maxEntries - 1) ~/ maxEntries;
    return [
      for (var index = 0; index < chunkCount; index++)
        AddressedMemoryImageChunk(
          index: index,
          count: chunkCount,
          image: AddressedMemoryImage(
            depth: depth,
            dataWidth: dataWidth,
            entries: {
              for (final address
                  in addresses.skip(index * maxEntries).take(maxEntries))
                address: entries[address]!,
            },
          ),
        ),
    ];
  }

  /// Reassembles a complete image from validated chunks.
  static AddressedMemoryImage<DataType> fromChunks<DataType extends Object>(
    Iterable<AddressedMemoryImageChunk<DataType>> chunks,
  ) {
    final ordered = chunks.toList()
      ..sort((left, right) => left.index.compareTo(right.index));
    if (ordered.isEmpty) {
      throw ArgumentError('At least one image chunk is required.');
    }
    final first = ordered.first;
    final entries = <int, DataType>{};
    for (var index = 0; index < ordered.length; index++) {
      final chunk = ordered[index];
      if (chunk.index != index ||
          chunk.count != ordered.length ||
          chunk.image.depth != first.image.depth ||
          chunk.image.dataWidth != first.image.dataWidth) {
        throw ArgumentError('Image chunks are incomplete or incompatible.');
      }
      for (final entry in chunk.image.entries.entries) {
        if (entries.containsKey(entry.key)) {
          throw ArgumentError(
              'Image chunks contain duplicate address ${entry.key}.');
        }
        entries[entry.key] = entry.value;
      }
    }
    return AddressedMemoryImage(
      depth: first.image.depth,
      dataWidth: first.image.dataWidth,
      entries: entries,
    );
  }

  /// Encodes this image without exposing physical storage layout.
  Map<String, Object?> toJson(Object? Function(DataType value) encodeData) => {
        'kind': kind,
        'version': version,
        'depth': depth,
        'dataWidth': dataWidth,
        'entries': [
          for (final address in validAddresses)
            {'address': address, 'data': encodeData(entries[address]!)},
        ],
      };

  /// Decodes an addressed-memory image.
  factory AddressedMemoryImage.fromJson(
    Map<String, Object?> json,
    DataType Function(Object? encoded) decodeData,
  ) {
    if (json['kind'] != kind || json['version'] != version) {
      throw const FormatException(
          'Expected $kind state image version $version.');
    }
    final depth = json['depth'];
    final dataWidth = json['dataWidth'];
    final encodedEntries = json['entries'];
    if (depth is! int || depth <= 0) {
      throw const FormatException('depth must be a positive integer.');
    }
    if (dataWidth is! int || dataWidth <= 0) {
      throw const FormatException('dataWidth must be a positive integer.');
    }
    if (encodedEntries is! List<Object?>) {
      throw const FormatException('entries must be a list.');
    }

    final entries = <int, DataType>{};
    for (final encodedEntry in encodedEntries) {
      if (encodedEntry is! Map<String, Object?>) {
        throw const FormatException('Each memory entry must be an object.');
      }
      final address = encodedEntry['address'];
      if (address is! int || address < 0 || address >= depth) {
        throw FormatException(
            'Memory entry address must be between 0 and ${depth - 1}.');
      }
      if (entries.containsKey(address)) {
        throw FormatException('Duplicate memory entry address $address.');
      }
      entries[address] = decodeData(encodedEntry['data']);
    }
    return AddressedMemoryImage(
      depth: depth,
      dataWidth: dataWidth,
      entries: entries,
    );
  }
}

/// One bounded transfer unit of an [AddressedMemoryImage].
class AddressedMemoryImageChunk<DataType extends Object> {
  /// Zero-based position of this chunk.
  final int index;

  /// Number of chunks in the complete image.
  final int count;

  /// Image entries carried by this chunk.
  final AddressedMemoryImage<DataType> image;

  /// Creates an image chunk.
  AddressedMemoryImageChunk({
    required this.index,
    required this.count,
    required this.image,
  }) {
    if (index < 0 || count <= 0 || index >= count) {
      throw ArgumentError('Chunk index and count are invalid.');
    }
  }
}
