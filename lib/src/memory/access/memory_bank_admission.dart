// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_bank_admission.dart
// Explicit admission grants for banked synchronous-memory requests.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Produces one-cycle admission grants for requests targeting banked memory.
///
/// The grants are intended to gate the legacy memory port enables. Unlike
/// silently dropping a request, a caller can observe a denied grant and retain
/// the request until a later cycle. This makes
/// [SynchronousMemoryBankConflictPolicy.stall] representable without changing
/// [DataPortInterface].
/// {@category Memory}
class MemoryBankAdmission extends Module {
  /// Number of request ports.
  final int portCount;

  /// Number of physical banks.
  final int bankCount;

  /// Conflict policy used to produce grants.
  final SynchronousMemoryBankConflictPolicy policy;

  /// Address mapping used to classify requests; see [BankAddressMapper].
  final SynchronousMemoryBankMapping mapping;

  /// The conflict group of each request port, or null when every request
  /// competes with every other.
  ///
  /// Two requests to one bank conflict only when they are in the same group.
  /// A port with a null group never conflicts. Give writes one group and
  /// reads another for banks whose read and write ports are separate.
  final List<int?>? conflictGroups;

  /// One grant per request port.
  late final List<Logic> grants;

  // Only the geometry that changes the generated logic is named.
  static String _suffix(SynchronousMemoryBankMapping mapping, int? entryCount,
      List<int?>? conflictGroups) {
    final depth = mapping == SynchronousMemoryBankMapping.highAddressBits
        ? '_D$entryCount'
        : '';
    final groups = conflictGroups == null
        ? ''
        : '_G${conflictGroups.map((group) => group ?? 'n').join('_')}';
    return '$depth$groups';
  }

  /// Creates a bank-admission grant generator.
  MemoryBankAdmission({
    required Logic clk,
    required Logic reset,
    required List<Logic> requestValid,
    required List<Logic> addresses,
    required this.bankCount,
    required this.policy,
    this.mapping = SynchronousMemoryBankMapping.lowAddressBits,
    int? entryCount,
    List<int?>? conflictGroups,
    super.name = 'memory_bank_admission',
  })  : portCount = requestValid.length,
        conflictGroups =
            conflictGroups == null ? null : List.unmodifiable(conflictGroups),
        super(
          definitionName: 'MemoryBankAdmission'
              '_P${requestValid.length}_B$bankCount'
              '_M${mapping.name}_C${policy.name}'
              '${_suffix(mapping, entryCount, conflictGroups)}',
        ) {
    if (conflictGroups != null && conflictGroups.length != portCount) {
      throw ArgumentError('Every request port requires a conflict group.');
    }
    if (requestValid.isEmpty) {
      throw ArgumentError('At least one request port is required.');
    }
    if (requestValid.length != addresses.length) {
      throw ArgumentError('Every request port requires one address.');
    }
    if (bankCount < 1) {
      throw ArgumentError.value(bankCount, 'bankCount', 'Must be positive.');
    }
    if (requestValid.any((valid) => valid.width != 1)) {
      throw ArgumentError('Request-valid signals must be one bit wide.');
    }
    final addressWidth = addresses.first.width;
    if (addresses.any((address) => address.width != addressWidth)) {
      throw ArgumentError('All request addresses must have the same width.');
    }

    addInput('clk', clk);
    addInput('reset', reset);
    final localValid = [
      for (var index = 0; index < portCount; index++)
        addInput('requestValid_$index', requestValid[index]),
    ];
    final localAddresses = [
      for (var index = 0; index < portCount; index++)
        addInput('address_$index', addresses[index], width: addressWidth),
    ];
    grants = [
      for (var index = 0; index < portCount; index++) addOutput('grant_$index'),
    ];

    final banks = [
      for (var index = 0; index < portCount; index++)
        BankAddressMapper(localAddresses[index],
                bankCount: bankCount,
                // Only the contiguous mapping needs the entry count here.
                entryCount:
                    mapping == SynchronousMemoryBankMapping.highAddressBits
                        ? entryCount
                        : null,
                mapping: mapping,
                name: '${name}_bank_$index')
            .bank,
    ];
    bool competes(int index, int other) =>
        conflictGroups == null ||
        (conflictGroups[index] != null &&
            conflictGroups[index] == conflictGroups[other]);
    final conflicts = [
      for (var index = 0; index < portCount; index++)
        [
          for (var other = 0; other < portCount; other++)
            if (other != index && competes(index, other))
              localValid[other] & banks[index].eq(banks[other])
        ],
    ];
    final noConflicts = [
      for (var index = 0; index < portCount; index++)
        ~localValid[index] |
            (conflicts[index].isEmpty
                ? Const(1)
                : ~conflicts[index].concat().or()),
    ];

    for (var index = 0; index < portCount; index++) {
      final earlierConflicts = [
        for (var other = 0; other < index; other++)
          if (competes(index, other))
            localValid[other] & banks[index].eq(banks[other])
      ];
      final grant = switch (policy) {
        SynchronousMemoryBankConflictPolicy.disallow =>
          localValid[index] & noConflicts[index],
        // Port zero has no earlier competitor; reducing an empty list would
        // produce a constant reduction that the SystemC backend cannot emit.
        SynchronousMemoryBankConflictPolicy.lowestPortWins =>
          earlierConflicts.isEmpty
              ? localValid[index]
              : localValid[index] & ~earlierConflicts.concat().or(),
        SynchronousMemoryBankConflictPolicy.stall =>
          localValid[index] & noConflicts.concat().and(),
      };
      grants[index] <= grant;
    }
  }
}
