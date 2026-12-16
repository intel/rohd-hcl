// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// multi_port_synchronous_memory.dart
// Portable generalized multi-read/multi-write synchronous memory.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/memory/storage/register_file_bank.dart';

/// Portable register-backed memory with independently connected read and write
/// ports.
///
/// Word and address widths are taken from the connected ports. Every port
/// payload must share one declared schema; a packed [Logic] port is an
/// intentional bridge to that schema. Storage preserves the schema.
class MultiPortSynchronousMemory<LogicType extends Logic> extends Module {
  /// Stored word width.
  final int dataWidth;

  /// Address width.
  final int addrWidth;

  /// Number of stored words.
  final int entryCount;

  /// Read response latency.
  final int readLatency;

  /// Same-address write conflict behavior.
  final SynchronousMemoryBankConflictPolicy conflictPolicy;

  /// Read/write collision behavior.
  final SynchronousRamReadUnderWrite readUnderWrite;

  /// Connected write ports.
  late final List<DataPortInterface<LogicType>> writePorts;

  /// Connected read ports.
  late final List<SynchronousReadDataPortInterface<LogicType>> readPorts;

  /// Admission grant for each write port.
  late final List<Logic> writeGrants;

  /// Creates a generalized synchronous memory.
  ///
  /// [storageImplementation] or [memoryConfiguration] selects word storage
  /// (see `resolveRegisterFileImplementation`) while preserving this
  /// module's port arbitration and synchronous read behavior.
  MultiPortSynchronousMemory({
    required Logic clk,
    required Logic reset,
    required List<DataPortInterface<LogicType>> writePorts,
    required List<SynchronousReadDataPortInterface<LogicType>> readPorts,
    required this.entryCount,
    this.readLatency = 1,
    this.conflictPolicy = SynchronousMemoryBankConflictPolicy.disallow,
    this.readUnderWrite = SynchronousRamReadUnderWrite.readFirst,
    RegisterFileFunctor? storageImplementation,
    MemoryConfiguration? memoryConfiguration,
    super.name = 'multi_port_synchronous_memory',
  })  : dataWidth = _firstPort(writePorts, readPorts).dataWidth,
        addrWidth = _firstPort(writePorts, readPorts).addrWidth,
        super(
          definitionName: 'MultiPortSynchronousMemory'
              '_W${writePorts.length}'
              '_R${readPorts.length}'
              '_D$entryCount'
              '_B${_firstPort(writePorts, readPorts).dataWidth}'
              '_A${_firstPort(writePorts, readPorts).addrWidth}'
              '_L$readLatency'
              '_C${conflictPolicy.name}'
              '_U${readUnderWrite.name}'
              '${_storageSuffix(storageImplementation, memoryConfiguration)}',
        ) {
    final storageFunctor = resolveRegisterFileImplementation(
        memoryConfiguration: memoryConfiguration,
        implementation: storageImplementation);
    if (entryCount < 1 || dataWidth < 1 || addrWidth < 1 || readLatency < 1) {
      throw ArgumentError('Memory geometry and latency must be positive.');
    }
    if ((BigInt.one << addrWidth) < BigInt.from(entryCount)) {
      throw ArgumentError('Address width cannot represent memory entry count.');
    }
    final allPorts = <DataPortInterface<LogicType>>[
      ...writePorts,
      ...readPorts
    ];
    if (allPorts.any((port) => port.addrWidth != addrWidth)) {
      throw ArgumentError(
          'All memory ports must have matching address widths.');
    }
    if (!rohdPayloadsCompatible(allPorts.map((port) => port.data))) {
      throw ArgumentError('All memory ports must share one payload schema.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.writePorts = [
      for (var index = 0; index < writePorts.length; index++)
        addInterface<DataPortInterface<LogicType>, DataPortGroup>(
          writePorts[index],
          inputTags: {DataPortGroup.control, DataPortGroup.data},
          outputTags: const {},
          uniquify: (original) => 'write_${index}_$original',
        ),
    ];
    this.readPorts = [
      for (var index = 0; index < readPorts.length; index++)
        addInterface<SynchronousReadDataPortInterface<LogicType>,
            DataPortGroup>(
          readPorts[index],
          inputTags: {DataPortGroup.control},
          outputTags: {DataPortGroup.data},
          uniquify: (original) => 'read_${index}_$original',
        ),
    ];

    writeGrants = [
      for (var index = 0; index < this.writePorts.length; index++)
        addOutput('writeGrant_$index'),
    ];
    final allConflicts = [
      for (var left = 0; left < this.writePorts.length; left++)
        for (var right = left + 1; right < this.writePorts.length; right++)
          this.writePorts[left].en &
              this.writePorts[right].en &
              this.writePorts[left].addr.eq(this.writePorts[right].addr)
    ];
    final globalConflict =
        allConflicts.isEmpty ? Const(0) : allConflicts.concat().or();
    for (var index = 0; index < this.writePorts.length; index++) {
      final priorConflicts = [
        for (var previous = 0; previous < index; previous++)
          this.writePorts[previous].en &
              this.writePorts[index].en &
              this.writePorts[previous].addr.eq(this.writePorts[index].addr)
      ];
      final laterConflicts = [
        for (var later = index + 1; later < this.writePorts.length; later++)
          this.writePorts[later].en &
              this.writePorts[index].en &
              this.writePorts[later].addr.eq(this.writePorts[index].addr)
      ];
      final priorConflict =
          priorConflicts.isEmpty ? Const(0) : priorConflicts.concat().or();
      final anyConflict = [
        ...priorConflicts,
        ...laterConflicts,
      ].isEmpty
          ? Const(0)
          : [...priorConflicts, ...laterConflicts].concat().or();
      writeGrants[index] <=
          switch (conflictPolicy) {
            SynchronousMemoryBankConflictPolicy.disallow => ~anyConflict,
            SynchronousMemoryBankConflictPolicy.lowestPortWins =>
              ~priorConflict,
            SynchronousMemoryBankConflictPolicy.stall => ~globalConflict,
          };
    }

    final prototype = allPorts.first.data;
    final indexedModel = isIndexedRegisterFileModel(storageFunctor);
    final storage = [
      for (var index = 0; !indexedModel && index < entryCount; index++)
        prototype.cloneTyped(name: 'storage_$index')
    ];
    final nextStorage = storageFunctor == null
        ? storage
        : [
            for (var index = 0; !indexedModel && index < entryCount; index++)
              prototype.cloneTyped(name: 'next_storage_$index')
          ];
    final writes = [
      for (var entry = 0; !indexedModel && entry < entryCount; entry++)
        for (var port = 0; port < this.writePorts.length; port++)
          If(
            this.writePorts[port].en &
                writeGrants[port] &
                this.writePorts[port].addr.eq(entry),
            then: [
              nextStorage[entry] <
                  _mergeWrite(storage[entry], this.writePorts[port]),
            ],
          ),
    ];
    if (storageFunctor == null) {
      Sequential(localClk, [
        If(localReset,
            then: [
              ...storage.map((entry) => entry < Const(0, width: dataWidth)),
            ],
            orElse: writes),
      ]);
    } else if (!indexedModel) {
      Combinational([
        for (var entry = 0; entry < entryCount; entry++)
          nextStorage[entry] < storage[entry],
        ...writes,
      ]);
      connectRegisterFileBank(
        clk: localClk,
        reset: localReset,
        current: storage,
        next: nextStorage,
        resetValues: List.filled(
            entryCount, LogicValue.filled(dataWidth, LogicValue.zero)),
        implementation: storageFunctor,
        name: '${name}_storage',
      );
    }
    final indexedReads = indexedModel
        ? connectIndexedRegisterFile(
            clk: localClk,
            reset: localReset,
            writePorts: this.writePorts,
            writeEnables: [
              for (var writer = 0; writer < this.writePorts.length; writer++)
                this.writePorts[writer].en & writeGrants[writer],
            ],
            readAddresses: [for (final read in this.readPorts) read.addr],
            prototype: prototype,
            entryCount: entryCount,
            name: '${name}_storage',
          )
        : null;

    for (var port = 0; port < this.readPorts.length; port++) {
      final read = this.readPorts[port];
      final requestData =
          Logic(name: 'read_${port}_data_at_request', width: dataWidth);
      final acceptedWrites = [
        for (var writer = 0; writer < this.writePorts.length; writer++)
          this.writePorts[writer].en &
              writeGrants[writer] &
              this.writePorts[writer].addr.eq(read.addr),
      ];
      Conditional selectWord(Logic word) => readUnderWrite ==
              SynchronousRamReadUnderWrite.noChange
          ? If(
              acceptedWrites.isEmpty ? Const(0) : acceptedWrites.concat().or(),
              then: [requestData < read.data],
              orElse: [requestData < word],
            )
          : readUnderWrite == SynchronousRamReadUnderWrite.writeFirst
              ? If.block([
                  for (var writer = 0;
                      writer < this.writePorts.length;
                      writer++)
                    Iff(acceptedWrites[writer], [
                      requestData < _mergeWrite(word, this.writePorts[writer]),
                    ]),
                  Else([requestData < word]),
                ])
              : requestData < word;
      Combinational([
        If(~read.en, then: [
          requestData < Const(0, width: dataWidth),
        ], orElse: [
          if (indexedReads != null)
            If(indexedMemoryAddressValid(read.addr, entryCount),
                then: [selectWord(indexedReads[port])],
                orElse: [requestData < Const(0, width: dataWidth)])
          else
            Case(read.addr, [
              for (var entry = 0; entry < entryCount; entry++)
                CaseItem(Const(entry, width: addrWidth), [
                  selectWord(storage[entry]),
                ]),
            ], defaultItem: [
              requestData < Const(0, width: dataWidth)
            ]),
        ]),
      ]);
      var valid = read.en;
      var data = requestData;
      for (var cycle = 0; cycle < readLatency; cycle++) {
        valid = flop(localClk, valid, reset: localReset);
        data = flop(localClk, data, reset: localReset);
      }
      read.valid <= valid;
      read.data <= data;
    }
  }

  static DataPortInterface<LogicType> _firstPort<LogicType extends Logic>(
      List<DataPortInterface<LogicType>> writePorts,
      List<DataPortInterface<LogicType>> readPorts) {
    if (writePorts.isEmpty && readPorts.isEmpty) {
      throw ArgumentError('At least one read or write port is required.');
    }
    return writePorts.isNotEmpty ? writePorts.first : readPorts.first;
  }

  Logic _mergeWrite(Logic oldData, DataPortInterface<LogicType> port) {
    if (port is! MaskedDataPortInterface<LogicType>) {
      return port.data;
    }
    final byteCount = port.mask.width;
    final segmentWidth = dataWidth ~/ byteCount;
    final bytes = [
      for (var index = 0; index < byteCount; index++)
        mux(
          port.mask[index],
          port.data.slice((index + 1) * segmentWidth - 1, index * segmentWidth),
          oldData.slice((index + 1) * segmentWidth - 1, index * segmentWidth),
        )
    ];
    return bytes.reversed.toList().concat();
  }
}

String _storageSuffix(
    RegisterFileFunctor? implementation, MemoryConfiguration? configuration) {
  final functor = resolveRegisterFileImplementation(
      memoryConfiguration: configuration, implementation: implementation);
  return functor == null ? '' : '_${functor.identity}';
}
