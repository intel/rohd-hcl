// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bank_address_mapper.dart
// Flat-address to bank and row coordinates.
//
// 2026 November 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/memory/contracts/synchronous_memory.dart';

/// Splits a flat address into a bank index and a bank-local row.
///
/// With an interleaved [mapping], [bank] is `address % bankCount` and [row]
/// is `address ~/ bankCount`, the same coordinates as
/// `SynchronousMemoryBankTopology`. A power-of-two bank count uses the low
/// address bits and a shift; any other count uses constant modulo and
/// division.
///
/// With [SynchronousMemoryBankMapping.highAddressBits], [bank] is the high
/// address bits and [row] the low bits, so each bank holds a contiguous range
/// of a power-of-two number of rows. This mapping requires `entryCount`, and
/// [bank] is then wide enough for every address bit above the row so that an
/// address outside the memory selects no bank.
///
/// [inRange] is high when the address is below the optional `entryCount`,
/// and always high otherwise.
/// {@category Memory}
class BankAddressMapper extends Module {
  /// Number of banks.
  final int bankCount;

  /// Number of addressable entries, if bounded below the address range.
  final int? entryCount;

  /// Address-to-bank mapping.
  final SynchronousMemoryBankMapping mapping;

  static String _mappingSuffix(SynchronousMemoryBankMapping mapping) =>
      mapping == SynchronousMemoryBankMapping.highAddressBits ? '_high' : '';

  /// Selected bank index.
  Logic get bank => output('bank');

  /// Row within the selected bank, as wide as the address.
  Logic get row => output('row');

  /// High when the address is below `entryCount`.
  Logic get inRange => output('inRange');

  /// Creates a mapper for [address] across [bankCount] banks.
  BankAddressMapper(
    Logic address, {
    required this.bankCount,
    this.entryCount,
    this.mapping = SynchronousMemoryBankMapping.lowAddressBits,
    super.name = 'bank_address_mapper',
  }) : super(
          definitionName: 'BankAddressMapper_A${address.width}_B$bankCount'
              '${entryCount == null ? '' : '_D$entryCount'}'
              '${_mappingSuffix(mapping)}',
        ) {
    if (bankCount < 1) {
      throw ArgumentError.value(bankCount, 'bankCount', 'Must be positive.');
    }
    if (entryCount != null && entryCount! < 1) {
      throw ArgumentError.value(entryCount, 'entryCount', 'Must be positive.');
    }
    address = addInput('address', address, width: address.width);
    final bankWidth = max(1, bankCount.log2Ceil);
    final addressWidth = address.width;

    if (mapping == SynchronousMemoryBankMapping.highAddressBits) {
      if (entryCount == null) {
        throw ArgumentError(
            'A high-address-bit mapping requires the entry count.');
      }
      final rowBits = SynchronousMemoryBankTopology.highAddressRowBits(
          entryCount: entryCount!, bankCount: bankCount);
      final bankBits = max(bankWidth, addressWidth - rowBits);
      addOutput('bank', width: bankBits) <=
          (rowBits < addressWidth
              ? address.getRange(rowBits).zeroExtend(bankBits)
              : Const(0, width: bankBits));
      addOutput('row', width: addressWidth) <=
          (rowBits == 0
              ? Const(0, width: addressWidth)
              : rowBits < addressWidth
                  ? address.getRange(0, rowBits).zeroExtend(addressWidth)
                  : address);
    } else if (bankCount == 1) {
      addOutput('bank', width: bankWidth) <= Const(0, width: bankWidth);
      addOutput('row', width: addressWidth) <= address;
    } else if (bankCount & (bankCount - 1) == 0) {
      final shift = bankCount.log2Ceil;
      addOutput('bank', width: bankWidth) <=
          (shift <= addressWidth
              ? address.getRange(0, shift)
              : address.zeroExtend(bankWidth));
      addOutput('row', width: addressWidth) <=
          (shift < addressWidth
              ? address.getRange(shift).zeroExtend(addressWidth)
              : Const(0, width: addressWidth));
    } else {
      final width = max(addressWidth, bankCount.bitLength);
      final wide = address.zeroExtend(width);
      final count = Const(bankCount, width: width);
      addOutput('bank', width: bankWidth) <=
          (wide % count).getRange(0, bankWidth);
      addOutput('row', width: addressWidth) <=
          (wide / count).getRange(0, addressWidth);
    }

    final bounded = entryCount != null &&
        BigInt.from(entryCount!) < (BigInt.one << addressWidth);
    addOutput('inRange') <=
        (bounded
            ? address.lt(Const(entryCount, width: addressWidth))
            : Const(1));
  }
}
