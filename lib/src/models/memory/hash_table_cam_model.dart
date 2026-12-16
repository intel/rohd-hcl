// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// hash_table_cam_model.dart
// Software reference for bounded linear-probe CAM storage.
//
// 2026 December 11
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

/// Outcome of an insertion into a [HashTableCamModel].
enum HashTableCamInsertStatus {
  /// Stored in the first free slot of the probe window.
  inserted,

  /// Already present at the returned index; nothing changed.
  alreadyPresent,

  /// No free or matching slot within the probe window; nothing changed.
  probeLimitReached,
}

/// An insertion outcome and its slot index, if the key is present.
typedef HashTableCamInsertResult = ({
  HashTableCamInsertStatus status,
  int? index,
});

/// Software reference for key-addressed insertion and bounded CAM lookup.
///
/// The first candidate is `unsignedKey % entryCount`. Subsequent probes
/// advance by one slot, wrapping at [entryCount], and examine at most
/// [maximumProbeCount] distinct slots. Full keys are compared; equal hashes
/// do not imply a match. Removal never moves another key, so lookup and
/// duplicate detection continue past holes.
/// A hash index accelerates matching without walking empty probe slots;
/// insertion still chooses the first vacancy within the same bounded window.
///
/// A bounded window can fill even while the table has free slots elsewhere.
/// A failed insertion reports that case without evicting an entry. Operations
/// are immediate Dart calls with no RTL or native timing contract. This is
/// not a replacement for the indexed, clock-stepped `AssociativeModel`.
class HashTableCamModel {
  /// Number of physical slots.
  final int entryCount;

  /// Width of each unsigned key. Keys must be fully known.
  final int keyWidth;

  /// Maximum number of distinct slots examined by one operation.
  final int maximumProbeCount;

  final _keysByIndex = <int, LogicValue>{};
  final _indicesByKey = <LogicValue, int>{};

  /// Creates an empty table with an explicit probe bound.
  HashTableCamModel({
    required this.entryCount,
    required this.keyWidth,
    required this.maximumProbeCount,
  }) {
    if (entryCount < 1 || keyWidth < 1) {
      throw ArgumentError('Entry count and key width must be positive.');
    }
    if (maximumProbeCount < 1 || maximumProbeCount > entryCount) {
      throw RangeError.range(
        maximumProbeCount,
        1,
        entryCount,
        'maximumProbeCount',
      );
    }
  }

  /// Returns the key's physical slot, or `null` on a bounded lookup miss.
  int? lookup(LogicValue key) {
    _validateKey(key);
    return _indicesByKey[key];
  }

  /// Tries to insert a key without changing the slots of existing keys.
  HashTableCamInsertResult insert(LogicValue key) {
    final match = lookup(key);
    if (match != null) {
      return (status: HashTableCamInsertStatus.alreadyPresent, index: match);
    }
    var index = (key.toBigInt() % BigInt.from(entryCount)).toInt();
    for (var probe = 0; probe < maximumProbeCount; probe++) {
      if (!_keysByIndex.containsKey(index)) {
        _keysByIndex[index] = key;
        _indicesByKey[key] = index;
        return (status: HashTableCamInsertStatus.inserted, index: index);
      }
      index = index + 1 == entryCount ? 0 : index + 1;
    }
    return (status: HashTableCamInsertStatus.probeLimitReached, index: null);
  }

  /// Removes a key and returns its former slot, or `null` if absent.
  int? remove(LogicValue key) {
    final index = lookup(key);
    if (index != null) {
      _keysByIndex.remove(index);
      _indicesByKey.remove(key);
    }
    return index;
  }

  /// Invalidates all slots.
  void reset() {
    _keysByIndex.clear();
    _indicesByKey.clear();
  }

  void _validateKey(LogicValue key) {
    if (key.width != keyWidth || !key.isValid) {
      throw ArgumentError.value(key, 'key', 'Expected $keyWidth known bits.');
    }
  }
}
