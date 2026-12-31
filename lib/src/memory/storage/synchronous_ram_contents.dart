// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synchronous_ram_contents.dart
// Logical contents of flat and tiled synchronous RAM models.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/memory/contracts/synchronous_memory.dart';
import 'package:rohd_hcl/src/memory/state/state_transactions.dart';
import 'package:rohd_hcl/src/models/sparse_memory_storage.dart';

typedef _Region = ({LogicValue pattern, LogicValue value, bool explicit});

/// A detached Dart image of RAM contents, not of its read pipeline.
class SynchronousRamContentsImage {
  /// Logical depth, independent of the mapping.
  final int entryCount;

  /// Logical word width, independent of the mapping.
  final int dataWidth;

  final SynchronousMemoryResetBehavior _reset;
  final List<({int base, int depth, int low, int width, List<_Region> regions})>
      _parts;

  SynchronousRamContentsImage._(
      this.entryCount, this.dataWidth, this._reset, this._parts);
}

/// Logical backdoor for a synchronous RAM model, possibly tiled.
///
/// Use between settled simulator ticks. This accesses words, not read
/// outputs or in-flight responses.
class SynchronousRamContents
    with SoftwareStateTransactionEndpoint<SynchronousRamContentsImage> {
  /// Logical depth.
  final int entryCount;

  /// Logical word width.
  final int dataWidth;

  final SynchronousMemoryResetBehavior _reset;
  final List<_Part> _parts;

  SynchronousRamContents._(
      this.entryCount, this.dataWidth, this._reset, this._parts);

  bool get _tracksWritten => _reset == SynchronousMemoryResetBehavior.none;

  void _checkAddress(int address) =>
      RangeError.checkValueInInterval(address, 0, entryCount - 1, 'address');

  /// Reads the effective stored word at [address], including unknown bits.
  LogicValue peek(int address) {
    _checkAddress(address);
    final parts = _parts.where((part) => part.contains(address)).toList()
      ..sort((left, right) => left.low.compareTo(right.low));
    return [
      for (final part in parts)
        _decode(part.trim(part.read(address), tracked: _tracksWritten)),
    ].rconcat();
  }

  LogicValue _decode(LogicValue raw) {
    if (!_tracksWritten) {
      return raw;
    }
    final width = raw.width ~/ 2;
    final written = raw.getRange(width);
    return (raw.getRange(0, width) & written) |
        (LogicValue.filled(width, LogicValue.x) & ~written);
  }

  /// Replaces the word at [address] without using the clocked ports.
  void poke(int address, LogicValue value) {
    _checkAddress(address);
    if (value.width != dataWidth) {
      throw ArgumentError.value(
          value.width, 'value.width', 'Expected $dataWidth.');
    }
    for (final part in _parts.where((part) => part.contains(address))) {
      final bits = value
          .getRange(part.low, part.low + part.width)
          .zeroExtend(part.physicalWidth);
      part.storage.setData(
          part.address(address),
          _tracksWritten
              ? [LogicValue.filled(bits.width, LogicValue.one), bits].concat()
              : bits);
    }
  }

  /// Saves contents without enumerating the configured address space.
  SynchronousRamContentsImage snapshot() =>
      SynchronousRamContentsImage._(entryCount, dataWidth, _reset, [
        for (final part in _parts)
          (
            base: part.base,
            depth: part.depth,
            low: part.low,
            width: part.width,
            regions: part.regions(tracked: _tracksWritten),
          )
      ]);

  /// Restores an image from the same logical geometry and storage reset policy.
  ///
  /// The physical depth and width tilings need not match.
  void restore(SynchronousRamContentsImage image) {
    if (image.entryCount != entryCount ||
        image.dataWidth != dataWidth ||
        image._reset != _reset) {
      throw ArgumentError(
          'RAM contents image geometry or reset policy differs.');
    }
    final plans = [
      for (final part in _parts) part.prepare(image, tracked: _tracksWritten),
    ];
    for (final (index, part) in _parts.indexed) {
      final plan = plans[index];
      part.storage.loadSymbolicState(plan.entries, plan.writes, replace: true);
    }
  }

  @override
  SynchronousRamContentsImage get image => snapshot();

  @override
  void load(SynchronousRamContentsImage image) => restore(image);
}

/// Internal bridge from a model builder to its binding's logical backdoor.
abstract final class RamContentsBuilder {
  /// Wraps a single RAM model.
  ///
  /// [unwritten] is the raw word of an address [storage] holds no data for,
  /// in place of its `onInvalidRead` result.
  static SynchronousRamContents leaf({
    required int entryCount,
    required int dataWidth,
    required SynchronousMemoryResetBehavior reset,
    required SparseMemoryStorage storage,
    LogicValue? unwritten,
  }) =>
      SynchronousRamContents._(entryCount, dataWidth, reset, [
        _Part(storage, 0, entryCount, 0, dataWidth, dataWidth, unwritten),
      ]);

  /// Places each child into a rectangle of the logical memory.
  static SynchronousRamContents? tile({
    required int entryCount,
    required int dataWidth,
    required List<({int base, int low, SynchronousRamContents? contents})>
        children,
  }) {
    if (children.any((child) => child.contents == null)) {
      return null;
    }
    return SynchronousRamContents._(
        entryCount, dataWidth, children.first.contents!._reset, [
      for (final child in children)
        for (final part in child.contents!._parts)
          if (child.base + part.base < entryCount &&
              child.low + part.low < dataWidth)
            _Part(
                part.storage,
                child.base + part.base,
                min(part.depth, entryCount - child.base - part.base),
                child.low + part.low,
                min(part.width, dataWidth - child.low - part.low),
                part.physicalWidth,
                part.unwritten),
    ]);
  }
}

class _Part {
  final SparseMemoryStorage storage;
  final int base;
  final int depth;
  final int low;
  final int width;
  final int physicalWidth;
  final LogicValue? unwritten;

  _Part(this.storage, this.base, this.depth, this.low, this.width,
      this.physicalWidth, this.unwritten);

  bool contains(int address) => address >= base && address - base < depth;

  LogicValue address(int index) =>
      LogicValue.ofInt(index - base, storage.addrWidth);

  LogicValue read(int index) => unwritten == null
      ? storage.readData(address(index))
      : storage.getData(address(index)) ?? unwritten!;

  LogicValue get _fallback =>
      unwritten ?? storage.onInvalidRead(address(base), storage.dataWidth);

  LogicValue trim(LogicValue raw, {required bool tracked}) => tracked
      ? [
          raw.getRange(physicalWidth, physicalWidth + width),
          raw.getRange(0, width)
        ].concat()
      : raw.getRange(0, width);

  List<_Region> regions({required bool tracked}) => [
        for (final region in storage.implicitWordRegions(
            pattern: LogicValue.filled(storage.addrWidth, LogicValue.x),
            entryCount: depth,
            fallback: _fallback,
            splitOverrides: false))
          (
            pattern: region.pattern,
            value: trim(region.value, tracked: tracked),
            explicit: false,
          ),
        for (final row in storage.addresses)
          if (row.toBigInt() < BigInt.from(depth))
            (
              pattern: row,
              value: trim(storage.getData(row)!, tracked: tracked),
              explicit: true,
            ),
      ];

  ({Map<LogicValue, LogicValue> entries, List<SimultaneousMemoryWrite> writes})
      prepare(SynchronousRamContentsImage image, {required bool tracked}) {
    final result = <SimultaneousMemoryWrite>[];
    final overrides = <LogicValue, Map<int, LogicValue>>{};
    for (final source in image._parts) {
      final firstBit = max(low, source.low);
      final endBit = min(low + width, source.low + source.width);
      final firstAddress = max(base, source.base);
      final endAddress = min(base + depth, source.base + source.depth);
      if (firstBit >= endBit || firstAddress >= endAddress) {
        continue;
      }

      final writes = <MemoryWriteTransform>[];
      for (final region in source.regions) {
        LogicValue bitValue(int offset, {required bool written}) =>
            region.value[(written ? source.width : 0) + offset - source.low];
        if (region.explicit) {
          final index = source.base + region.pattern.toInt();
          if (index >= firstAddress && index < endAddress) {
            final bits = overrides.putIfAbsent(address(index), () => {});
            for (var offset = firstBit; offset < endBit; offset++) {
              bits[offset - low] = bitValue(offset, written: false);
              if (tracked) {
                bits[physicalWidth + offset - low] =
                    bitValue(offset, written: true);
              }
            }
          }
          continue;
        }

        LogicValue table(LogicValue unchanged) {
          final bits = List.filled(storage.dataWidth, unchanged);
          for (var offset = firstBit; offset < endBit; offset++) {
            bits[offset - low] = bitValue(offset, written: false);
            if (tracked) {
              bits[physicalWidth + offset - low] =
                  bitValue(offset, written: true);
            }
          }
          return bits.rconcat();
        }

        final patterns =
            _project(region.pattern, source.base, firstAddress, endAddress);
        for (final pattern in patterns) {
          writes.add(MemoryWriteTransform(pattern,
              zero: table(LogicValue.zero),
              one: table(LogicValue.one),
              unknown: table(LogicValue.x),
              highImpedance: table(LogicValue.z)));
        }
      }
      if (writes.isNotEmpty) {
        result.add(SimultaneousMemoryWrite(
            addrWidth: storage.addrWidth,
            entryCount: depth,
            fallback: _fallback,
            writes: writes)
          ..validate(storage.addrWidth, storage.dataWidth));
      }
    }
    final entries = <LogicValue, LogicValue>{};
    if (overrides.isNotEmpty) {
      final implicit = SparseMemoryStorage(
          addrWidth: storage.addrWidth,
          dataWidth: storage.dataWidth,
          preserveHighImpedance: true,
          onInvalidRead: (_, __) => _fallback)
        ..loadSymbolicState({}, result);
      for (final entry in overrides.entries) {
        final old = implicit.readData(entry.key);
        entries[entry.key] = [
          for (var bit = 0; bit < storage.dataWidth; bit++)
            entry.value[bit] ?? old[bit],
        ].rconcat();
      }
    }
    return (entries: entries, writes: result);
  }

  // Both tile origins are aligned to their power-of-two row capacity.
  // Cover their intersection with aligned blocks so only wildcard low bits
  // survive rebasing and a short final tile never imports padding.
  Iterable<LogicValue> _project(
      LogicValue pattern, int sourceBase, int start, int end) sync* {
    while (start < end) {
      final alignment = start == 0 ? end - start : start & -start;
      final wildcard = min(alignment, end - start).bitLength - 1;
      final sourceRow = start - sourceBase;
      var matches = true;
      for (var bit = wildcard; bit < pattern.width; bit++) {
        if (pattern[bit].isValid &&
            pattern[bit].toInt() != ((sourceRow >> bit) & 1)) {
          matches = false;
          break;
        }
      }
      if (matches) {
        final row = address(start);
        yield [
          for (var bit = 0; bit < row.width; bit++)
            if (bit < wildcard && bit < pattern.width)
              pattern[bit]
            else
              row[bit],
        ].rconcat();
      }
      start += 1 << wildcard;
    }
  }
}
