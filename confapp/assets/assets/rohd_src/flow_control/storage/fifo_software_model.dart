// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// fifo_software_model.dart
// Software model of the synchronous Fifo control and storage.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

/// A software model of a `Fifo` without bypass.
///
/// Matches pointer wrap, full tracking, stale read data when empty, and the
/// pointer movement that the hardware performs on overflow and underflow.
class FifoSoftwareModel<T> {
  /// Number of entries.
  final int depth;

  /// Values loaded into the first entries on reset.
  final List<T> initialValues;

  /// Value loaded into the remaining entries on reset.
  final T resetFill;

  late final List<T> _storage = List<T>.filled(depth, resetFill);
  int _writePointer = 0;
  int _readPointer = 0;
  bool _full = false;

  /// Creates a FIFO model.
  FifoSoftwareModel(
    this.depth, {
    required this.resetFill,
    this.initialValues = const [],
  });

  /// The value presented at the read pointer.
  T get readData => _storage[_readPointer];

  /// Whether no entries are stored.
  bool get empty => _writePointer == _readPointer && !_full;

  /// Whether every entry is stored.
  bool get full => _full;

  /// Number of stored entries.
  int get occupancy => _full ? depth : (_writePointer - _readPointer) % depth;

  /// Resets storage and pointers as the hardware does.
  void reset() {
    for (var i = 0; i < depth; i++) {
      _storage[i] = i < initialValues.length ? initialValues[i] : resetFill;
    }
    _writePointer = initialValues.length % depth;
    _readPointer = 0;
    _full = initialValues.length == depth;
  }

  int _increment(int pointer) => pointer == depth - 1 ? 0 : pointer + 1;

  /// Applies one clock edge.
  void commit({required bool write, required bool read, T? writeData}) {
    final nextFull = (_full && write == read) ||
        (_readPointer == _increment(_writePointer) && write && !read);
    if (write) {
      _storage[_writePointer] = writeData as T;
      _writePointer = _increment(_writePointer);
    }
    if (read) {
      _readPointer = _increment(_readPointer);
    }
    _full = nextFull;
  }
}
