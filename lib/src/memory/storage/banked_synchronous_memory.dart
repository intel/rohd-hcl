// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// banked_synchronous_memory.dart
// Banked composition of synchronous register-file backings.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/memory/storage/banked_memory_builder.dart';

/// A flat synchronous memory composed from independently addressed banks.
///
/// [bankMapping] selects a bank from the low address bits or the address
/// modulo the bank count, which interleaves consecutive addresses across
/// banks, or from the high address bits, which gives each bank a contiguous
/// address range. Each bank receives only its row address.
///
/// Requests are admitted by [MemoryBankAdmission] under
/// [bankConflictPolicy], and [admissionGrants] exposes the per-port grant so
/// callers can retain denied requests. By default any two requests to one
/// bank compete. With [independentReadWritePorts], a bank's read and write
/// ports are separate: only two writes, or two reads, to one bank compete,
/// and a read of the address being written follows `readUnderWrite`. A
/// memory with one write and one read port then never denies a request.
///
/// A bank is given every port of a kind when its backing accepts that many.
/// When the backing accepts only one, the ports share it, which admission
/// makes safe: banks with one write and one read port can then back a memory
/// with several of each.
///
/// [outputStages] registers the selected read data and `valid`, and
/// [readLatency] is the bank latency plus those stages.
/// {@category Memory}
class BankedSynchronousMemory<LogicType extends Logic>
    extends SynchronousMemory<LogicType> {
  /// Flat logical entry count.
  final int entryCount;

  /// Number of physical banks.
  final int bankCount;

  /// Bank conflict policy.
  final SynchronousMemoryBankConflictPolicy bankConflictPolicy;

  /// Address mapping used by the composition.
  final SynchronousMemoryBankMapping bankMapping;

  /// Whether a read and a write to one bank proceed in the same cycle.
  final bool independentReadWritePorts;

  /// Register stages after the read-data selection.
  final int outputStages;

  /// Read latency of each bank.
  final int bankReadLatency;

  /// Backing functor used independently by each bank.
  late final SynchronousMemoryFunctor memoryFunctor;

  /// Generalized backing functor used independently by each bank.
  final MultiPortSynchronousMemoryFunctor? multiPortMemoryFunctor;

  @override
  int get readLatency => bankReadLatency + outputStages;

  /// Admission grant for each write port followed by each read port.
  late final List<Logic> admissionGrants;

  /// Creates a banked synchronous memory.
  ///
  /// [readLatency] is the read latency of each bank; the memory's own
  /// [BankedSynchronousMemory.readLatency] adds [outputStages].
  BankedSynchronousMemory(
    Logic clk,
    Logic reset,
    List<DataPortInterface<LogicType>> writePorts,
    List<SynchronousReadDataPortInterface<LogicType>> readPorts, {
    required this.entryCount,
    required this.bankCount,
    this.bankConflictPolicy = SynchronousMemoryBankConflictPolicy.disallow,
    this.bankMapping = SynchronousMemoryBankMapping.lowAddressBits,
    this.independentReadWritePorts = false,
    this.outputStages = 0,
    SynchronousRamReadUnderWrite readUnderWrite =
        SynchronousRamReadUnderWrite.readFirst,
    SynchronousMemoryFunctor? memoryFunctor,
    this.multiPortMemoryFunctor,
    MemoryConfiguration? memoryConfiguration,
    int readLatency = 1,
    super.name = 'banked_synchronous_memory',
  })  : bankReadLatency = readLatency,
        super(
          clk,
          reset,
          writePorts,
          readPorts,
          readUnderWrite: readUnderWrite,
          definitionName: 'BankedSynchronousMemory'
              '_WP${writePorts.length}_RP${readPorts.length}'
              '_D$entryCount'
              '_B$bankCount'
              '_C${bankConflictPolicy.name}'
              '_M${bankMapping.name}'
              '_L$readLatency'
              '${independentReadWritePorts ? '_I' : ''}'
              '${outputStages == 0 ? '' : '_S$outputStages'}',
        ) {
    if (outputStages < 0) {
      throw ArgumentError.value(
          outputStages, 'outputStages', 'Cannot be negative.');
    }
    final topology = SynchronousMemoryBankTopology(
        bankCount: bankCount, mapping: bankMapping, entryCount: entryCount)
      ..validate();

    BankPortPlan planFor(SynchronousMemoryCapabilities capabilities) =>
        BankPortPlan(capabilities,
            writePorts: numWrites,
            readPorts: numReads,
            independentReadWritePorts: independentReadWritePorts);
    // The request one bank must satisfy under [plan].
    SynchronousMemoryRequest bankRequest(BankPortPlan plan) =>
        SynchronousMemoryRequest(
          dataWidth: dataWidth,
          addrWidth: topology.rowAddressWidth,
          entryCount: topology.bankEntryCount(0),
          writePortCount: plan.bankWritePorts,
          readPortCount: plan.bankReadPorts,
          maskedWritePorts: plan.bankWritePorts == numWrites
              ? [
                  for (final port in writePorts)
                    port is MaskedDataPortInterface,
                ]
              : [writePorts.any((port) => port is MaskedDataPortInterface)],
          readLatency: bankReadLatency,
          readUnderWrite: readUnderWrite,
          access: plan.bankAccess,
        );

    final BankPortPlan plan;
    if (multiPortMemoryFunctor != null) {
      this.memoryFunctor = memoryFunctor ?? synchronousRegisterFileFunctor;
      plan = planFor(multiPortMemoryFunctor!.capabilities);
    } else if (memoryFunctor != null) {
      this.memoryFunctor = memoryFunctor;
      plan = planFor(memoryFunctor.capabilities);
    } else {
      // The configured backing serves one bank, not the whole memory.
      final selected = resolveMemoryConfiguration(memoryConfiguration).functor;
      final reason = selected.capabilities
          .incompatibilityReason(bankRequest(planFor(selected.capabilities)));
      if (reason != null) {
        throw ArgumentError(
            'Memory backing ${selected.identity} $reason for each bank.');
      }
      this.memoryFunctor = selected;
      plan = planFor(selected.capabilities);
    }

    final grants = buildBankedMemory(
      clk: this.clk,
      reset: this.reset,
      writePorts: wrPorts,
      readPorts: rdPorts.cast<SynchronousReadDataPortInterface<LogicType>>(),
      entryCount: entryCount,
      bankCount: bankCount,
      mapping: bankMapping,
      policy: bankConflictPolicy,
      plan: plan,
      bankReadLatency: bankReadLatency,
      outputStages: outputStages,
      name: 'banked_synchronous_memory',
      buildBank: (
          {required writePorts,
          required readPorts,
          required entryCount,
          required name}) {
        if (multiPortMemoryFunctor != null) {
          multiPortMemoryFunctor!.call(
            clk: this.clk,
            reset: this.reset,
            writePorts: writePorts,
            readPorts: readPorts,
            entryCount: entryCount,
            readLatency: bankReadLatency,
            readUnderWrite: readUnderWrite,
            name: name,
          );
        } else {
          this.memoryFunctor.call(
                clk: this.clk,
                reset: this.reset,
                writePorts: writePorts,
                readPorts: readPorts,
                entryCount: entryCount,
                readLatency: bankReadLatency,
                readUnderWrite: readUnderWrite,
                access: plan.bankAccess,
                name: name,
              );
        }
      },
    );
    admissionGrants = [
      for (final (index, grant) in grants.indexed)
        addOutput('admissionGrant_$index')..gets(grant),
    ];
  }
}
