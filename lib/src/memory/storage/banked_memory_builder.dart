// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// banked_memory_builder.dart
// Shared construction of a flat synchronous memory from banks.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// How the ports of a flat memory reach the ports of each bank, and which
/// same-bank requests compete for them.
class BankPortPlan {
  /// Write ports of the flat memory.
  final int writePorts;

  /// Read ports of the flat memory.
  final int readPorts;

  /// Write ports of each bank: every flat port, or one that they share.
  final int bankWritePorts;

  /// Read ports of each bank: every flat port, or one that they share.
  final int bankReadPorts;

  /// Whether two writes to one bank compete.
  final bool writesCompete;

  /// Whether two reads of one bank compete.
  final bool readsCompete;

  /// Whether a read and a write to one bank compete.
  final bool sharedPort;

  /// Plans [writePorts] and [readPorts] onto banks with [capabilities].
  ///
  /// A bank receives every port of a kind when it accepts that many, and one
  /// shared port when it accepts only one. [independentReadWritePorts]
  /// overrides whether a read and a write compete for a bank; by default they
  /// compete only when a bank serves one access in a cycle.
  factory BankPortPlan(
    SynchronousMemoryCapabilities capabilities, {
    required int writePorts,
    required int readPorts,
    bool? independentReadWritePorts,
  }) {
    int bankPorts(String kind, int ports, int? maximum) {
      if (maximum == null || maximum >= ports) {
        return ports;
      }
      if (maximum == 1) {
        return 1;
      }
      throw ArgumentError('A bank with $maximum $kind ports cannot serve '
          '$ports: each bank needs every $kind port or exactly one.');
    }

    bool competes(String kind, int ports, int bankPorts, int? concurrent) {
      if (concurrent != null && concurrent != 1 && concurrent < ports) {
        throw ArgumentError('A bank that serves $concurrent $kind in one '
            'cycle cannot be shared by $ports ports.');
      }
      return bankPorts < ports || (concurrent == 1 && ports > 1);
    }

    final bankWrites =
        bankPorts('write', writePorts, capabilities.maximumWritePorts);
    final bankReads =
        bankPorts('read', readPorts, capabilities.maximumReadPorts);
    final accesses = capabilities.maximumConcurrentAccesses;
    if (accesses != null &&
        accesses != 1 &&
        accesses < writePorts + readPorts) {
      throw ArgumentError('A bank that serves $accesses accesses in one '
          'cycle cannot be shared by ${writePorts + readPorts} ports.');
    }
    if ((independentReadWritePorts ?? false) && accesses == 1) {
      throw ArgumentError('The bank serves one access in a cycle, so its '
          'read and write ports are not independent.');
    }
    return BankPortPlan._(
      writePorts,
      readPorts,
      bankWrites,
      bankReads,
      writesCompete: competes('writes', writePorts, bankWrites,
          capabilities.maximumConcurrentWrites),
      readsCompete: competes(
          'reads', readPorts, bankReads, capabilities.maximumConcurrentReads),
      sharedPort: !(independentReadWritePorts ?? accesses != 1) &&
          writePorts + readPorts > 1,
    );
  }

  BankPortPlan._(
      this.writePorts, this.readPorts, this.bankWritePorts, this.bankReadPorts,
      {required this.writesCompete,
      required this.readsCompete,
      required this.sharedPort});

  /// Whether any two requests to one bank compete.
  bool get competes => sharedPort || writesCompete || readsCompete;

  /// One conflict group per write port followed by each read port, or null
  /// when every request competes with every other.
  List<int?>? get conflictGroups => sharedPort
      ? null
      : [
          ...List.filled(writePorts, writesCompete ? 0 : null),
          ...List.filled(readPorts, readsCompete ? 1 : null),
        ];

  /// What admission guarantees about the accesses to one bank in a cycle.
  SynchronousMemoryAccess get bankAccess => SynchronousMemoryAccess.atMost(
        reads: sharedPort || readsCompete ? 1 : null,
        writes: sharedPort || writesCompete ? 1 : null,
        accesses: sharedPort ? 1 : null,
      );

  /// Whether a client that keeps [access] never causes competing requests
  /// in a memory of [bankCount] banks under [mapping].
  bool satisfiedBy(SynchronousMemoryAccess access,
      {required int bankCount, required SynchronousMemoryBankMapping mapping}) {
    final demand = access.demand(readPorts: readPorts, writePorts: writePorts);
    final withinLimits = (!sharedPort || demand.accesses <= 1) &&
        (!writesCompete || demand.writes <= 1) &&
        (!readsCompete || demand.reads <= 1);
    final distinct = access.distinctBankCount == bankCount &&
        access.distinctBankMapping == mapping &&
        (!sharedPort || access.distinctAcrossReadsAndWrites);
    return !competes || withinLimits || distinct;
  }
}

/// Builds one bank on its row-addressed ports.
typedef BankBuilder = void Function({
  required List<DataPortInterface> writePorts,
  required List<SynchronousReadDataPortInterface> readPorts,
  required int entryCount,
  required String name,
});

Logic _any(List<Logic> conditions) =>
    conditions.reduce((left, right) => left | right);

// At most one select is high, so no priority is needed.
Logic _selected(List<Logic> selects, List<Logic> values) => [
      for (final (index, value) in values.indexed)
        value & selects[index].replicate(value.width),
    ].reduce((left, right) => left | right);

Logic _delayed(Logic clk, Logic reset, Logic signal, int stages) {
  var delayed = signal;
  for (var stage = 0; stage < stages; stage++) {
    delayed = flop(clk, delayed, reset: reset);
  }
  return delayed;
}

/// Builds a flat memory from banks and connects [readPorts]' responses.
///
/// Returns one admission grant for each write port followed by each read
/// port. A request that is not granted does not reach its bank. With
/// [reportDenied], the client has promised that requests never compete: a
/// denied request is reported as a violation, and a denied read returns X
/// with `valid` asserted. Otherwise a denied read returns no response.
List<Logic> buildBankedMemory({
  required Logic clk,
  required Logic reset,
  required List<DataPortInterface> writePorts,
  required List<SynchronousReadDataPortInterface> readPorts,
  required int entryCount,
  required int bankCount,
  required SynchronousMemoryBankMapping mapping,
  required SynchronousMemoryBankConflictPolicy policy,
  required BankPortPlan plan,
  required int bankReadLatency,
  required BankBuilder buildBank,
  required String name,
  int outputStages = 0,
  bool reportDenied = false,
  void Function(String message)? onViolation,
}) {
  final topology = SynchronousMemoryBankTopology(
      bankCount: bankCount, mapping: mapping, entryCount: entryCount)
    ..validate();
  final rowWidth = topology.rowAddressWidth;
  final ports = <DataPortInterface>[...writePorts, ...readPorts];
  final mappers = [
    for (final (index, port) in ports.indexed)
      BankAddressMapper(port.addr,
          bankCount: bankCount,
          entryCount: entryCount,
          mapping: mapping,
          name: '${name}_bank_map_$index'),
  ];
  Logic row(int port) => mappers[port].row.getRange(0, rowWidth);

  final grants = plan.competes
      ? MemoryBankAdmission(
          clk: clk,
          reset: reset,
          requestValid: [for (final port in ports) port.en],
          addresses: [for (final port in ports) port.addr],
          bankCount: bankCount,
          policy: policy,
          mapping: mapping,
          entryCount: entryCount,
          conflictGroups: plan.conflictGroups,
          name: '${name}_admission',
        ).grants
      : [for (final port in ports) port.en];

  final writeMasks = {
    for (final port in writePorts)
      if (port is MaskedDataPortInterface) port.segmentWidth,
  };
  if (plan.bankWritePorts < writePorts.length && writeMasks.length > 1) {
    throw ArgumentError('Write ports that share a bank port must use one '
        'mask segment width.');
  }

  // For each bank and flat read port, whether the port's read went there.
  final readSelects = <List<Logic>>[];
  final bankReads = <List<SynchronousReadDataPortInterface>>[];
  for (var bank = 0; bank < bankCount; bank++) {
    Logic selects(int port) =>
        grants[port] &
        mappers[port].bank.eq(Const(bank, width: mappers[port].bank.width));

    final writeSelects = [
      for (var port = 0; port < writePorts.length; port++) selects(port),
    ];
    final writes = <DataPortInterface>[];
    if (plan.bankWritePorts == writePorts.length) {
      for (final (port, source) in writePorts.indexed) {
        final target = source is MaskedDataPortInterface
            ? (MaskedDataPortInterface<Logic>.typed(source.data, rowWidth,
                segmentWidth: source.segmentWidth)
              ..mask.gets(source.mask))
            : DataPortInterface<Logic>.typed(source.data, rowWidth);
        target.en <= writeSelects[port];
        target.addr <= row(port);
        target.data <= source.data;
        writes.add(target);
      }
    } else {
      final first = writePorts.first;
      final DataPortInterface target;
      if (writeMasks.isEmpty) {
        target = DataPortInterface<Logic>.typed(first.data, rowWidth);
      } else {
        final masked = MaskedDataPortInterface<Logic>.typed(
            first.data, rowWidth,
            segmentWidth: writeMasks.single);
        masked.mask <=
            _selected(writeSelects, [
              for (final source in writePorts)
                if (source is MaskedDataPortInterface)
                  source.mask
                else
                  Const(LogicValue.filled(masked.mask.width, LogicValue.one)),
            ]);
        target = masked;
      }
      target.en <= _any(writeSelects);
      target.addr <=
          _selected(writeSelects,
              [for (var port = 0; port < writePorts.length; port++) row(port)]);
      target.data <=
          _selected(writeSelects,
              [for (final source in writePorts) source.data.packed]);
      writes.add(target);
    }

    final selectsOfReads = [
      for (var port = 0; port < readPorts.length; port++)
        selects(writePorts.length + port),
    ];
    final reads = <SynchronousReadDataPortInterface>[];
    if (plan.bankReadPorts == readPorts.length) {
      for (final (port, source) in readPorts.indexed) {
        reads.add(
            SynchronousReadDataPortInterface<Logic>.typed(source.data, rowWidth)
              ..en.gets(selectsOfReads[port])
              ..addr.gets(row(writePorts.length + port)));
      }
    } else {
      reads.add(SynchronousReadDataPortInterface<Logic>.typed(
          readPorts.first.data, rowWidth)
        ..en.gets(_any(selectsOfReads))
        ..addr.gets(_selected(selectsOfReads, [
          for (var port = 0; port < readPorts.length; port++)
            row(writePorts.length + port),
        ])));
    }

    buildBank(
        writePorts: writes,
        readPorts: reads,
        entryCount: topology.bankEntryCount(bank),
        name: '${name}_bank_$bank');
    readSelects.add(selectsOfReads);
    bankReads.add(reads);
  }

  final violations = <String, Logic>{};
  if (reportDenied && plan.competes) {
    for (final (index, port) in ports.indexed) {
      final kind = index < writePorts.length ? 'write' : 'read';
      final number =
          index < writePorts.length ? index : index - writePorts.length;
      violations['$kind port $number addresses a bank that another access '
          'uses in the same cycle'] = port.en & ~grants[index];
    }
    MemoryAccessViolationReporter(clk, reset, violations,
        onViolation: onViolation, name: '${name}_violations');
  }

  final sharedRead = plan.bankReadPorts < readPorts.length;
  for (final (port, read) in readPorts.indexed) {
    // Whether each bank's response belongs to this flat port.
    final responds = [
      for (var bank = 0; bank < bankCount; bank++)
        if (sharedRead)
          bankReads[bank].single.valid &
              _delayed(clk, reset, readSelects[bank][port], bankReadLatency)
        else
          bankReads[bank][port].valid,
    ];
    var valid = _any(responds);
    var data = _selected(responds, [
      for (var bank = 0; bank < bankCount; bank++)
        bankReads[bank][sharedRead ? 0 : port].data.packed,
    ]);
    if (violations.isNotEmpty) {
      final grant = grants[writePorts.length + port];
      final denied = _delayed(clk, reset, read.en & ~grant, bankReadLatency);
      valid = valid | denied;
      data = mux(
          denied, Const(LogicValue.filled(read.dataWidth, LogicValue.x)), data);
    }
    for (var stage = 0; stage < outputStages; stage++) {
      valid = flop(clk, valid, reset: reset);
      data = flop(clk, data);
    }
    read.valid <= valid;
    read.data <= data;
  }
  return grants;
}
