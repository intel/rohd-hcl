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

/// A flat synchronous memory composed from independently addressed banks.
///
/// Requests are admitted by [MemoryBankAdmission]. Each bank uses
/// the same read latency and read-under-write behavior, while its local entry
/// count is derived from the selected address mapping. [admissionGrants]
/// exposes the per-port grant boundary so callers can retain denied requests.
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

  /// Backing functor used independently by each bank.
  late final SynchronousMemoryFunctor memoryFunctor;

  /// Generalized backing functor used independently by each bank.
  final MultiPortSynchronousMemoryFunctor? multiPortMemoryFunctor;

  @override
  final int readLatency;

  /// Admission grant for each write port followed by each read port.
  late final List<Logic> admissionGrants;

  /// Creates a banked register-backed synchronous memory.
  BankedSynchronousMemory(
    Logic clk,
    Logic reset,
    List<DataPortInterface<LogicType>> writePorts,
    List<SynchronousReadDataPortInterface<LogicType>> readPorts, {
    required this.entryCount,
    required this.bankCount,
    this.bankConflictPolicy = SynchronousMemoryBankConflictPolicy.disallow,
    this.bankMapping = SynchronousMemoryBankMapping.lowAddressBits,
    SynchronousRamReadUnderWrite readUnderWrite =
        SynchronousRamReadUnderWrite.readFirst,
    SynchronousMemoryFunctor? memoryFunctor,
    this.multiPortMemoryFunctor,
    MemoryConfiguration? memoryConfiguration,
    this.readLatency = 1,
    super.name = 'banked_synchronous_memory',
  }) : super(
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
              '_L$readLatency',
        ) {
    this.memoryFunctor = memoryFunctor ??
        resolveMemoryConfiguration(memoryConfiguration).selectFunctor(
          SynchronousMemoryRequest(
            dataWidth: dataWidth,
            addrWidth: addrWidth,
            entryCount: entryCount,
            writePortCount: writePorts.length,
            readPortCount: readPorts.length,
            maskedWritePorts: [
              for (final port in writePorts) port is MaskedDataPortInterface,
            ],
            readLatency: readLatency,
            readUnderWrite: readUnderWrite,
          ),
        );
    if (entryCount < 1 || bankCount < 1 || bankCount > entryCount) {
      throw ArgumentError(
          'Entry and bank counts must be positive, with banks at most '
          'entries.');
    }
    if (bankMapping == SynchronousMemoryBankMapping.lowAddressBits &&
        (bankCount & (bankCount - 1)) != 0) {
      throw ArgumentError('Bank count must be a power of two for low-bit '
          'address mapping.');
    }

    final requestValid = <Logic>[
      ...wrPorts.map((port) => port.en),
      ...rdPorts.map((port) => port.en),
    ];
    final addresses = <Logic>[
      ...wrPorts.map((port) => port.addr),
      ...rdPorts.map((port) => port.addr),
    ];
    final admission = MemoryBankAdmission(
      clk: this.clk,
      reset: this.reset,
      requestValid: requestValid,
      addresses: addresses,
      bankCount: bankCount,
      policy: bankConflictPolicy,
      mapping: bankMapping,
      name: '${name}_admission',
    );
    admissionGrants = [];
    for (var index = 0; index < requestValid.length; index++) {
      final grant = addOutput('admissionGrant_$index');
      grant <= admission.grants[index];
      admissionGrants.add(grant);
    }

    final layout = BankedMemoryLayout(
      entryCount: entryCount,
      bankCount: bankCount,
    );
    final bankWrites = <List<DataPortInterface<LogicType>>>[
      for (var bank = 0; bank < bankCount; bank++) []
    ];
    final bankReads = <List<SynchronousReadDataPortInterface<LogicType>>>[
      for (var bank = 0; bank < bankCount; bank++) []
    ];

    for (var bank = 0; bank < bankCount; bank++) {
      for (var index = 0; index < wrPorts.length; index++) {
        final source = wrPorts[index];
        final target = source is MaskedDataPortInterface<LogicType>
            ? MaskedDataPortInterface<LogicType>.typed(source.data, addrWidth)
            : DataPortInterface<LogicType>.typed(source.data, addrWidth);
        final grant = admission.grants[index];
        target.en <= grant & _bankEquals(source.addr, bank);
        target.addr <= _localRow(source.addr);
        target.data <= source.data;
        if (target is MaskedDataPortInterface<LogicType> &&
            source is MaskedDataPortInterface<LogicType>) {
          target.mask <= source.mask;
        }
        bankWrites[bank].add(target);
      }

      for (var index = 0; index < rdPorts.length; index++) {
        final source = rdPorts[index];
        final target = SynchronousReadDataPortInterface<LogicType>.typed(
            source.data, addrWidth);
        final grant = admission.grants[wrPorts.length + index];
        target.en <= grant & _bankEquals(source.addr, bank);
        target.addr <= _localRow(source.addr);
        bankReads[bank].add(target);
      }
    }

    for (var bank = 0; bank < bankCount; bank++) {
      if (multiPortMemoryFunctor != null) {
        multiPortMemoryFunctor!.call(
          clk: this.clk,
          reset: this.reset,
          writePorts: bankWrites[bank],
          readPorts: bankReads[bank],
          entryCount: layout.bankEntryCount(bank),
          readLatency: readLatency,
          readUnderWrite: readUnderWrite,
          name: '${name}_bank_$bank',
        );
      } else {
        this.memoryFunctor.call(
              clk: this.clk,
              reset: this.reset,
              writePorts: bankWrites[bank],
              readPorts: bankReads[bank],
              entryCount: layout.bankEntryCount(bank),
              readLatency: readLatency,
              readUnderWrite: readUnderWrite,
              name: '${name}_bank_$bank',
            );
      }
    }

    for (var read = 0; read < rdPorts.length; read++) {
      final bankResponses = [
        for (var bank = 0; bank < bankCount; bank++) bankReads[bank][read],
      ];
      final output =
          rdPorts[read] as SynchronousReadDataPortInterface<LogicType>;
      output.valid <=
          bankResponses
              .map((response) => response.valid)
              .toList()
              .concat()
              .or();
      output.data <= _selectResponseData(bankResponses);
    }
  }

  Logic _bankEquals(Logic address, int bank) {
    final mapper = _mapper(address);
    return mapper.bank.eq(Const(bank, width: mapper.bank.width));
  }

  Logic _localRow(Logic address) => _mapper(address).row;

  final Map<Logic, BankAddressMapper> _mappers = {};

  BankAddressMapper _mapper(Logic address) => _mappers.putIfAbsent(
      address,
      () => BankAddressMapper(address,
          bankCount: bankCount,
          entryCount: entryCount,
          name: '${name}_bank_map_${_mappers.length}'));

  Logic _selectResponseData(
      List<SynchronousReadDataPortInterface<LogicType>> responses) {
    Logic selected = Const(0, width: dataWidth);
    for (var bank = responses.length - 1; bank >= 0; bank--) {
      selected = mux(responses[bank].valid, responses[bank].data, selected);
    }
    return selected;
  }
}
