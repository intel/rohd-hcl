// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synchronous_ram_access_checker.dart
// Checks the accesses of a synchronous memory against its contract.
//
// 2026 December 17
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// The enable and address of one memory port, as a checker samples them.
typedef SynchronousRamAccess = ({Logic en, Logic addr});

/// Checks each cycle of accesses to a synchronous memory against the rules
/// its client must respect, without reference to an implementation.
///
/// The checker reports, through a [MemoryAccessViolationReporter]:
///
/// - an enabled access at or above the entry count, when
///   `reportUnusedAddresses` is set;
/// - more reads, writes or accesses in one cycle than the
///   [SynchronousMemoryAccess] promises;
/// - two accesses to one bank that the promise keeps apart; and
/// - two writes to one word, when `distinctWriteAddresses` is set.
///
/// [corruptReads] is high in a cycle that breaks the promise, when no
/// access can be relied on. [writeBlocked] is high for each write that must
/// not reach storage: every write of such a cycle, and writes to one word.
/// {@category Memory}
class SynchronousRamAccessChecker extends Module {
  /// Whether write port [port] must be dropped in this cycle.
  Logic writeBlocked(int port) => output('wr_blocked_$port');

  /// Whether the reads of this cycle must return unknown data.
  ///
  /// A checker of no read port does not have this output.
  Logic get corruptReads => output('rd_corrupt');

  /// Whether a memory with these properties has any rule to check.
  static bool hasRules(
          {required int addrWidth,
          required int entryCount,
          required int writePorts,
          required int readPorts,
          SynchronousMemoryAccess access =
              const SynchronousMemoryAccess.unrestricted(),
          bool distinctWriteAddresses = false,
          bool reportUnusedAddresses = false}) =>
      reportUnusedAddresses &&
          BigInt.from(entryCount) < BigInt.one << addrWidth ||
      (access.maximumReads ?? readPorts) < readPorts ||
      (access.maximumWrites ?? writePorts) < writePorts ||
      (access.maximumAccesses ?? readPorts + writePorts) <
          readPorts + writePorts ||
      access.distinctBankCount != null &&
          (writePorts > 1 ||
              readPorts > 1 ||
              access.distinctAcrossReadsAndWrites &&
                  writePorts > 0 &&
                  readPorts > 0) ||
      distinctWriteAddresses && writePorts > 1;

  /// Creates a checker of the given write and read requests.
  ///
  /// Dart violations are reported as [reportedName], which defaults to
  /// `<name>_violations`. Throws unless [hasRules] holds for the same
  /// properties.
  SynchronousRamAccessChecker(
    Logic clk,
    Logic reset, {
    required List<SynchronousRamAccess> writes,
    required List<SynchronousRamAccess> reads,
    required int entryCount,
    SynchronousMemoryAccess access =
        const SynchronousMemoryAccess.unrestricted(),
    bool distinctWriteAddresses = false,
    bool reportUnusedAddresses = false,
    void Function(String message)? onViolation,
    String? reportedName,
    super.name = 'synchronous_ram_access_checker',
  }) : super(
            // A generated memory definition instantiates this by name.
            reserveDefinitionName: true,
            definitionName: [
              'SynchronousRamAccessChecker',
              'WP${writes.length}',
              'RP${reads.length}',
              'A${[...writes, ...reads].first.addr.width}',
              'D$entryCount',
              if (access.maximumReads case final limit?) 'R$limit',
              if (access.maximumWrites case final limit?) 'W$limit',
              if (access.maximumAccesses case final limit?) 'T$limit',
              if (access.distinctBankCount case final banks?) ...[
                'B$banks',
                access.distinctBankMapping.name,
                if (access.distinctAcrossReadsAndWrites) 'all',
              ],
              if (distinctWriteAddresses) 'words',
              if (reportUnusedAddresses) 'range',
            ].join('_')) {
    final addrWidth = [...writes, ...reads].first.addr.width;
    if (!hasRules(
        addrWidth: addrWidth,
        entryCount: entryCount,
        writePorts: writes.length,
        readPorts: reads.length,
        access: access,
        distinctWriteAddresses: distinctWriteAddresses,
        reportUnusedAddresses: reportUnusedAddresses)) {
      throw ArgumentError('The memory has no access rule to check.');
    }
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    final ports = [
      for (final (write, requests) in [(true, writes), (false, reads)])
        for (final (port, request) in requests.indexed)
          (
            name: '${write ? 'write' : 'read'} port $port',
            write: write,
            en: addInput('${write ? 'wr' : 'rd'}_en_$port', request.en),
            addr: addInput('${write ? 'wr' : 'rd'}_addr_$port', request.addr,
                width: addrWidth),
          ),
    ];

    final violations = <String, Logic>{};
    Logic broken = Const(0);
    final blocked = List<Logic>.filled(writes.length, Const(0));

    if (reportUnusedAddresses &&
        BigInt.from(entryCount) < BigInt.one << addrWidth) {
      for (final port in ports) {
        violations['${port.name} addresses a word at or above $entryCount'] =
            port.en & port.addr.gte(Const(entryCount, width: addrWidth));
      }
    }

    for (final (kind, counted, limit) in [
      ('read(s)', ports.where((port) => !port.write), access.maximumReads),
      ('write(s)', ports.where((port) => port.write), access.maximumWrites),
      ('access(es)', ports, access.maximumAccesses),
    ]) {
      if (limit != null && limit < counted.length) {
        final width = (counted.length + 1).bitLength;
        final exceeded = counted
            .map((port) => port.en.zeroExtend(width))
            .reduce((sum, enable) => sum + enable)
            .gt(Const(limit, width: width));
        violations['more than $limit $kind enabled in one cycle'] = exceeded;
        broken |= exceeded;
      }
    }

    if (access.distinctBankCount case final banks?) {
      Logic bank(Logic address) => switch (access.distinctBankMapping) {
            SynchronousMemoryBankMapping.highAddressBits => address >>>
                SynchronousMemoryBankTopology.highAddressRowBits(
                    entryCount: entryCount, bankCount: banks),
            SynchronousMemoryBankMapping.lowAddressBits ||
            SynchronousMemoryBankMapping.modulo =>
              address.zeroExtend(addrWidth + 1) %
                  Const(banks, width: addrWidth + 1),
          };
      for (var left = 0; left < ports.length; left++) {
        for (var right = left + 1; right < ports.length; right++) {
          final a = ports[left];
          final b = ports[right];
          if (a.write == b.write || access.distinctAcrossReadsAndWrites) {
            final shared = a.en & b.en & bank(a.addr).eq(bank(b.addr));
            violations['${a.name} and ${b.name} address the same bank in '
                'one cycle'] = shared;
            broken |= shared;
          }
        }
      }
    }

    if (distinctWriteAddresses) {
      for (var left = 0; left < writes.length; left++) {
        for (var right = left + 1; right < writes.length; right++) {
          final a = ports[left];
          final b = ports[right];
          final shared = a.en & b.en & a.addr.eq(b.addr);
          violations['write ports $left and $right address the same word in '
              'one cycle'] = shared;
          blocked[left] |= shared;
          blocked[right] |= shared;
        }
      }
    }

    if (reads.isNotEmpty) {
      addOutput('rd_corrupt') <= broken;
    }
    for (var port = 0; port < writes.length; port++) {
      addOutput('wr_blocked_$port') <= broken | blocked[port];
    }
    // The instance name is fixed so that equal checkers share a definition.
    MemoryAccessViolationReporter(clk, reset, violations,
        onViolation: onViolation,
        reportedName: reportedName ?? '${name}_violations',
        name: 'violations');
  }
}
