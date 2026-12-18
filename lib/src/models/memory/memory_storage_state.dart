// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_storage_state.dart
// State adapter for existing memory storage.
//
// 2026 October 16
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/memory/state/stored_value.dart';

/// Immutable sparse state containing explicit words and symbolic writes.
///
/// Symbolic writes represent uncertainty at potentially unallocated words.
class MemoryStorageImage {
  /// Uniform value of absent words within [defaultEntryCount].
  final LogicValue? defaultValue;

  /// Nonuniform baseline, used instead of [defaultValue].
  final List<LogicValue>? defaultValues;

  /// Number of words covered by a baseline, or null for absent storage.
  final int? defaultEntryCount;

  /// Explicitly stored words.
  final Map<BigInt, LogicValue> entries;

  /// Uncertain-address writes retained by the snapshot.
  final List<UncertainMemoryWrite> uncertainWrites;

  /// Address-mapping identity when [uncertainWrites] is nonempty.
  final String? symbolicAddressMappingId;

  /// Creates a detached image.
  MemoryStorageImage(Map<int, LogicValue> entries,
      {Iterable<UncertainMemoryWrite> uncertainWrites = const [],
      this.defaultValue,
      Iterable<LogicValue>? defaultValues,
      this.defaultEntryCount,
      this.symbolicAddressMappingId})
      : entries = Map.unmodifiable(
            entries.map((key, value) => MapEntry(BigInt.from(key), value))),
        defaultValues =
            defaultValues == null ? null : List.unmodifiable(defaultValues),
        uncertainWrites = List.unmodifiable(uncertainWrites) {
    _validateSymbolicMapping();
  }

  /// Creates an image with arbitrary-width addresses.
  MemoryStorageImage.wide(Map<BigInt, LogicValue> entries,
      {Iterable<UncertainMemoryWrite> uncertainWrites = const [],
      this.defaultValue,
      Iterable<LogicValue>? defaultValues,
      this.defaultEntryCount,
      this.symbolicAddressMappingId})
      : entries = Map.unmodifiable(entries),
        defaultValues =
            defaultValues == null ? null : List.unmodifiable(defaultValues),
        uncertainWrites = List.unmodifiable(uncertainWrites) {
    _validateSymbolicMapping();
  }

  void _validateSymbolicMapping() {
    if (defaultEntryCount == null
        ? defaultValue != null || defaultValues != null
        : defaultEntryCount! < 1 ||
            (defaultValue == null) == (defaultValues == null) ||
            (defaultValues != null &&
                defaultValues!.length != defaultEntryCount)) {
      throw ArgumentError('Invalid memory image baseline.');
    }
    if (uncertainWrites.isNotEmpty &&
        (symbolicAddressMappingId == null ||
            symbolicAddressMappingId!.isEmpty)) {
      throw ArgumentError('Symbolic writes require an address-mapping ID.');
    }
  }
}

/// Raw state adapter for existing storage without changing its legacy API.
///
/// Addresses are storage words. This bypasses address-alignment and invalid
/// transaction callbacks; absent entries remain absent unless an image supplies
/// a reset baseline, distinct from explicitly stored X.
/// It does not provide RAM timing or a behavioral SystemC memory engine.
class MemoryStorageState implements MemoryStateAccess<MemoryStorageImage> {
  /// Existing storage whose state is accessed.
  final MemoryStorage storage;

  /// Whether raw state writes pass high-impedance bits through to [storage].
  final bool preserveHighImpedance;

  /// Wraps [storage] without constructing or modifying hardware.
  MemoryStorageState(this.storage, {this.preserveHighImpedance = false});

  LogicValue _storedValue(LogicValue value) =>
      preserveHighImpedance ? value : normalizeStoredValue(value);

  LogicValue _address(BigInt address) {
    if (address.isNegative || address >= BigInt.one << storage.addrWidth) {
      throw RangeError('Address $address is outside storage geometry.');
    }
    return LogicValue.ofBigInt(address, storage.addrWidth);
  }

  void _validate(BigInt address, LogicValue value) {
    _address(address);
    if (value.width != storage.dataWidth) {
      throw ArgumentError('Memory value width does not match storage.');
    }
  }

  @override
  LogicValue? peek(int address) => peekBigInt(BigInt.from(address));

  @override
  LogicValue? peekBigInt(BigInt address) => storage.getData(_address(address));

  @override
  void poke(int address, LogicValue value) =>
      pokeBigInt(BigInt.from(address), value);

  @override
  void pokeBigInt(BigInt address, LogicValue value) {
    _validate(address, value);
    storage.setData(_address(address), _storedValue(value));
  }

  @override
  MemoryStorageImage snapshot() {
    final target = storage;
    final symbolic = target is SymbolicMemoryStorage
        ? target as SymbolicMemoryStorage
        : null;
    final writes = symbolic?.uncertainWrites ?? const [];
    final sparse =
        storage is SparseMemoryStorage ? storage as SparseMemoryStorage : null;
    return MemoryStorageImage.wide(
      {
        for (final address in storage.addresses)
          address.toBigInt(): storage.getData(address) ??
              (throw StateError('Storage enumerated an absent address.')),
      },
      uncertainWrites: writes,
      defaultValue: sparse?.defaultValue,
      defaultValues: sparse?.defaultValues,
      defaultEntryCount: sparse?.defaultEntryCount,
      symbolicAddressMappingId:
          writes.isEmpty ? null : symbolic!.symbolicAddressMappingId,
    );
  }

  @override
  void load(MemoryStorageImage image, {bool replace = false}) {
    for (final entry in image.entries.entries) {
      _validate(entry.key, entry.value);
    }
    if (image.defaultEntryCount != null) {
      final target = storage;
      if (!replace || target is! SparseMemoryStorage) {
        throw UnsupportedError(
            'Restoring a baseline requires replacing sparse storage.');
      }
      if (BigInt.from(image.defaultEntryCount!) >
              BigInt.one << storage.addrWidth ||
          (image.defaultValue != null &&
              image.defaultValue!.width != storage.dataWidth) ||
          (image.defaultValues
                  ?.any((value) => value.width != storage.dataWidth) ??
              false)) {
        throw ArgumentError('Memory baseline does not match storage geometry.');
      }
    }
    if (image.uncertainWrites.isNotEmpty) {
      final target = storage;
      if (target is! SymbolicMemoryStorage) {
        throw UnsupportedError(
            'This storage cannot restore symbolic uncertain writes.');
      }
      final symbolic = target as SymbolicMemoryStorage;
      if (symbolic.symbolicAddressMappingId != image.symbolicAddressMappingId) {
        throw ArgumentError('Symbolic address mappings do not match.');
      }
      if (image.uncertainWrites.any((write) =>
          write.address.width != storage.addrWidth ||
          write.address.isValid ||
          write.affectedBits.width != storage.dataWidth ||
          !write.affectedBits.isValid)) {
        throw ArgumentError('Invalid uncertain memory write geometry or bits.');
      }
      for (final write in image.uncertainWrites) {
        if (write is SimultaneousMemoryWrite) {
          write.validate(storage.addrWidth, storage.dataWidth);
        }
      }
      if (image.defaultEntryCount != null) {
        (storage as SparseMemoryStorage).resetToDefault(
          entryCount: image.defaultEntryCount!,
          value: image.defaultValue == null
              ? null
              : _storedValue(image.defaultValue!),
          values: image.defaultValues == null
              ? null
              : List.unmodifiable(image.defaultValues!.map(_storedValue)),
        );
      } else if (replace) {
        storage.reset();
      }
      symbolic.loadSymbolicState(
        {
          for (final entry in image.entries.entries)
            _address(entry.key): entry.value
        },
        image.uncertainWrites,
        replace: replace,
      );
      return;
    }
    if (replace) {
      if (image.defaultEntryCount != null) {
        (storage as SparseMemoryStorage).resetToDefault(
          entryCount: image.defaultEntryCount!,
          value: image.defaultValue == null
              ? null
              : _storedValue(image.defaultValue!),
          values: image.defaultValues == null
              ? null
              : List.unmodifiable(image.defaultValues!.map(_storedValue)),
        );
      } else {
        storage.reset();
      }
    }
    for (final entry in image.entries.entries) {
      storage.setData(_address(entry.key), _storedValue(entry.value));
    }
  }
}
