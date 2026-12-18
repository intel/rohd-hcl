// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// banked_memory_layout.dart
// Compile-time flat-address mapping for banked and hierarchical memories.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd_hcl/src/memory/contracts/synchronous_memory.dart';

/// Policy mapping a flat entry index into a memory bank and bank-local row.
enum MemoryBankingPolicy {
  /// Consecutive flat indices remain together within one bank.
  contiguous,

  /// Consecutive flat indices rotate across banks before advancing rows.
  interleaved,

  /// Consecutive indices use power-of-two-sized contiguous banks.
  ///
  /// This matches [SynchronousMemoryBankMapping.highAddressBits]. Only the
  /// last bank may be partial, and every bank must contain at least one entry.
  highAddressBits
}

/// One bank-local coordinate in a [BankedMemoryLayout].
@immutable
class BankedMemoryCoordinate {
  /// Selected bank.
  final int bank;

  /// Entry row local to [bank].
  final int row;

  /// Creates one immutable bank coordinate.
  const BankedMemoryCoordinate({required this.bank, required this.row});

  @override
  bool operator ==(Object other) =>
      other is BankedMemoryCoordinate && bank == other.bank && row == other.row;

  @override
  int get hashCode => Object.hash(bank, row);

  @override
  String toString() => 'BankedMemoryCoordinate(bank: $bank, row: $row)';
}

/// Compile-time geometry for a flat address space partitioned into banks.
///
/// For [MemoryBankingPolicy.contiguous] and [MemoryBankingPolicy.interleaved],
/// uneven capacities assign one extra entry to the first banks. For
/// [MemoryBankingPolicy.highAddressBits], banks have power-of-two capacities
/// except for a possibly shorter last bank. A layout may be applied
/// recursively to a bank-local row space to describe tiles without changing
/// the flat external identity domain.
/// {@category Memory}
class BankedMemoryLayout {
  /// Number of flat addressable entries.
  final int entryCount;

  /// Number of independently addressable banks.
  final int bankCount;

  /// Flat-to-bank mapping policy.
  final MemoryBankingPolicy policy;

  late final SynchronousMemoryBankTopology? _highAddressTopology;

  /// Creates a validated bank geometry.
  BankedMemoryLayout(
      {required this.entryCount,
      required this.bankCount,
      this.policy = MemoryBankingPolicy.interleaved}) {
    if (entryCount < 1 || bankCount < 1 || bankCount > entryCount) {
      throw ArgumentError(
          'Entry and bank counts must be positive, with banks at most '
          'entries.');
    }
    _highAddressTopology = policy == MemoryBankingPolicy.highAddressBits
        ? (SynchronousMemoryBankTopology(
            bankCount: bankCount,
            entryCount: entryCount,
            mapping: SynchronousMemoryBankMapping.highAddressBits)
          ..validate())
        : null;
  }

  /// Number of local rows in [bank].
  int bankEntryCount(int bank) {
    _validateBank(bank);
    if (_highAddressTopology case final topology?) {
      return topology.bankEntryCount(bank);
    }
    final baseEntryCount = entryCount ~/ bankCount;
    final extraBanks = entryCount % bankCount;
    return baseEntryCount + (bank < extraBanks ? 1 : 0);
  }

  /// Converts one flat [index] into a bank-local coordinate.
  BankedMemoryCoordinate coordinateOf(int index) {
    _validateIndex(index);
    return switch (policy) {
      MemoryBankingPolicy.interleaved => BankedMemoryCoordinate(
          bank: index % bankCount,
          row: index ~/ bankCount,
        ),
      MemoryBankingPolicy.contiguous => _contiguousCoordinateOf(index),
      MemoryBankingPolicy.highAddressBits => BankedMemoryCoordinate(
          bank: _highAddressTopology!.bankForAddress(index),
          row: _highAddressTopology.rowForAddress(index),
        ),
    };
  }

  /// Converts a [bank] and local [row] back into one flat index.
  int flatIndex({required int bank, required int row}) {
    _validateBank(bank);
    if (row < 0 || row >= bankEntryCount(bank)) {
      throw RangeError.range(row, 0, bankEntryCount(bank) - 1, 'row');
    }
    return switch (policy) {
      MemoryBankingPolicy.interleaved => row * bankCount + bank,
      MemoryBankingPolicy.contiguous => _contiguousBankBase(bank) + row,
      MemoryBankingPolicy.highAddressBits => (bank <<
              SynchronousMemoryBankTopology.highAddressRowBits(
                  entryCount: entryCount, bankCount: bankCount)) +
          row,
    };
  }

  /// Flat indices belonging to [bank], in bank-local row order.
  List<int> indicesInBank(int bank) => [
        for (var row = 0; row < bankEntryCount(bank); row++)
          flatIndex(bank: bank, row: row)
      ];

  BankedMemoryCoordinate _contiguousCoordinateOf(int index) {
    for (var bank = 0; bank < bankCount; bank++) {
      final base = _contiguousBankBase(bank);
      final entryCount = bankEntryCount(bank);
      if (index >= base && index < base + entryCount) {
        return BankedMemoryCoordinate(bank: bank, row: index - base);
      }
    }
    throw StateError('Validated index $index was not assigned to a bank.');
  }

  int _contiguousBankBase(int bank) {
    final baseEntryCount = entryCount ~/ bankCount;
    final extraBanks = entryCount % bankCount;
    return bank * baseEntryCount + (bank < extraBanks ? bank : extraBanks);
  }

  void _validateBank(int bank) {
    if (bank < 0 || bank >= bankCount) {
      throw RangeError.range(bank, 0, bankCount - 1, 'bank');
    }
  }

  void _validateIndex(int index) {
    if (index < 0 || index >= entryCount) {
      throw RangeError.range(index, 0, entryCount - 1, 'index');
    }
  }
}
