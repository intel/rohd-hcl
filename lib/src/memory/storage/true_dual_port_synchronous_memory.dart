// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// true_dual_port_synchronous_memory.dart
// True dual-port synchronous memory interface and portable implementation.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/memory/storage/register_file_bank.dart';

/// Signal groups on a true dual-port memory port.
enum TrueDualPortMemoryGroup {
  /// Request controls and address.
  request,

  /// Data written on an accepted write.
  writeData,

  /// Registered read response.
  response
}

/// A port that can independently issue reads and writes.
///
/// Use [TrueDualPortMemoryPort.typed] to carry a structured word. Its
/// [writeData] and [readData] retain that schema through module boundaries,
/// and a packed [Logic] endpoint of equal width is accepted as a bridge.
class TrueDualPortMemoryPort<LogicType extends Logic>
    extends Interface<TrueDualPortMemoryGroup> {
  /// Width of one stored word.
  final int dataWidth;

  /// Width of one address.
  final int addrWidth;

  /// Number of independent write-mask segments, or `null` for an unmasked
  /// write.
  final int? maskWidth;

  /// Enables a write on this port.
  Logic get writeEn => port('writeEn');

  /// Enables a read on this port.
  Logic get readEn => port('readEn');

  /// Address used by the active operation.
  Logic get addr => port('addr');

  /// Data presented for a write.
  LogicType get writeData => port('writeData') as LogicType;

  /// One enable bit for each masked write segment.
  Logic? get writeMask => maskWidth == null ? null : port('writeMask');

  /// Valid bit for the delayed read response.
  Logic get readValid => port('readValid');

  /// Data returned by the delayed read response.
  LogicType get readData => port('readData') as LogicType;

  @override
  Map<String, TypedInterfacePortPolicy> get typedPayloadPorts => const {
        'writeData': TypedInterfacePortPolicy.packedBridge,
        'readData': TypedInterfacePortPolicy.packedBridge,
      };

  /// Creates a true dual-port memory port with a packed word.
  TrueDualPortMemoryPort(this.dataWidth, this.addrWidth, {this.maskWidth}) {
    if (LogicType != Logic) {
      throw ArgumentError(
          'Use TrueDualPortMemoryPort.typed for a specialized payload type.');
    }
    _setPorts(
        Logic.port('writeData', dataWidth), Logic.port('readData', dataWidth));
  }

  /// Creates a true dual-port memory port preserving the schema of [data].
  ///
  /// [data] is a schema, not a driver.
  TrueDualPortMemoryPort.typed(LogicType data, this.addrWidth, {this.maskWidth})
      : dataWidth = data.width {
    _setPorts(cloneTypedPayload(data, name: 'writeData'),
        cloneTypedPayload(data, name: 'readData'));
  }

  void _setPorts(Logic writeData, Logic readData) {
    if (maskWidth != null && (maskWidth! < 1 || dataWidth % maskWidth! != 0)) {
      throw ArgumentError(
          'Mask width must be positive and divide the data width.');
    }
    setPorts([
      Logic.port('writeEn'),
      Logic.port('readEn'),
      Logic.port('addr', addrWidth),
    ], [
      TrueDualPortMemoryGroup.request
    ]);
    setPorts([
      writeData,
      if (maskWidth != null) Logic.port('writeMask', maskWidth!),
    ], [
      TrueDualPortMemoryGroup.writeData
    ]);
    setPorts([
      Logic.port('readValid'),
      readData,
    ], [
      TrueDualPortMemoryGroup.response
    ]);
  }

  @override
  TrueDualPortMemoryPort<LogicType> clone() =>
      TrueDualPortMemoryPort<LogicType>.typed(writeData, addrWidth,
          maskWidth: maskWidth);
}

/// Policy for two writes accepted on the same address in one cycle.
enum TrueDualPortWriteConflictPolicy {
  /// Deny both writes and require the caller to retry.
  disallow,

  /// Admit port zero and deny port one.
  port0Wins,

  /// Admit port one and deny port zero.
  port1Wins
}

/// Portable flop-backed true dual-port synchronous memory.
///
/// Each port has independent read and write enables. Read responses have a
/// fixed positive latency and use read-first behavior. Same-address concurrent
/// writes are exposed through [writeGrants] rather than being silently lost.
/// Word and address widths come from the ports, whose payloads must share one
/// declared schema; storage preserves that schema.
class TrueDualPortSynchronousMemory<LogicType extends Logic> extends Module {
  /// Memory word width.
  final int dataWidth;

  /// Address width.
  final int addrWidth;

  /// Number of stored words.
  final int entryCount;

  /// Read response latency.
  final int readLatency;

  /// Same-address write conflict policy.
  final TrueDualPortWriteConflictPolicy writeConflictPolicy;

  /// Read/write collision behavior for each port.
  final SynchronousRamReadUnderWrite readUnderWrite;

  /// Number of write-mask segments, or `null` for unmasked writes.
  late final int? maskWidth;

  /// The two connected ports.
  late final List<TrueDualPortMemoryPort<LogicType>> ports;

  /// One grant for each write port.
  late final List<Logic> writeGrants;

  /// Creates a true dual-port synchronous memory.
  ///
  /// [storageImplementation] or [memoryConfiguration] selects word storage
  /// (see `resolveRegisterFileImplementation`) while preserving port
  /// grants, collision behavior, and read timing.
  TrueDualPortSynchronousMemory({
    required Logic clk,
    required Logic reset,
    required List<TrueDualPortMemoryPort<LogicType>> ports,
    required this.entryCount,
    this.readLatency = 1,
    this.writeConflictPolicy = TrueDualPortWriteConflictPolicy.disallow,
    this.readUnderWrite = SynchronousRamReadUnderWrite.readFirst,
    RegisterFileFunctor? storageImplementation,
    MemoryConfiguration? memoryConfiguration,
    super.name = 'true_dual_port_synchronous_memory',
  })  : dataWidth = ports.isEmpty ? 0 : ports.first.dataWidth,
        addrWidth = ports.isEmpty ? 0 : ports.first.addrWidth,
        super(
          definitionName: 'TrueDualPortSynchronousMemory'
              '_D$entryCount'
              '_W${ports.isEmpty ? 0 : ports.first.dataWidth}'
              '_A${ports.isEmpty ? 0 : ports.first.addrWidth}'
              '_L$readLatency'
              '_C${writeConflictPolicy.name}'
              '_R${readUnderWrite.name}'
              '${_storageSuffix(storageImplementation, memoryConfiguration)}',
        ) {
    final storageFunctor = resolveRegisterFileImplementation(
        memoryConfiguration: memoryConfiguration,
        implementation: storageImplementation);
    if (ports.length != 2) {
      throw ArgumentError('Exactly two true dual-port memory ports required.');
    }
    if (entryCount < 1 || dataWidth < 1 || addrWidth < 1 || readLatency < 1) {
      throw ArgumentError('Memory geometry and latency must be positive.');
    }
    if ((BigInt.one << addrWidth) < BigInt.from(entryCount)) {
      throw ArgumentError('Address width cannot represent memory entry count.');
    }
    if (ports.any((port) => port.addrWidth != addrWidth)) {
      throw ArgumentError(
          'All true dual-port ports must have matching address widths.');
    }
    if (!rohdPayloadsCompatible([
      for (final port in ports) ...[port.writeData, port.readData],
    ])) {
      throw ArgumentError(
          'All true dual-port ports must share one payload schema.');
    }
    final portMaskWidths = ports.map((port) => port.maskWidth).toSet();
    if (portMaskWidths.length != 1) {
      throw ArgumentError('All true dual-port ports must have matching masks.');
    }
    maskWidth = portMaskWidths.single;

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.ports = [
      for (var index = 0; index < 2; index++)
        addInterface(
          ports[index],
          inputTags: {
            TrueDualPortMemoryGroup.request,
            TrueDualPortMemoryGroup.writeData,
          },
          outputTags: {TrueDualPortMemoryGroup.response},
          uniquify: (original) => '${original}_$index',
        ),
    ];

    final conflict = this.ports[0].writeEn &
        this.ports[1].writeEn &
        this.ports[0].addr.eq(this.ports[1].addr);
    writeGrants = [
      addOutput('writeGrant_0'),
      addOutput('writeGrant_1'),
    ];
    switch (writeConflictPolicy) {
      case TrueDualPortWriteConflictPolicy.disallow:
        writeGrants[0] <= ~conflict;
        writeGrants[1] <= ~conflict;
      case TrueDualPortWriteConflictPolicy.port0Wins:
        writeGrants[0] <= Const(1);
        writeGrants[1] <= ~conflict;
      case TrueDualPortWriteConflictPolicy.port1Wins:
        writeGrants[0] <= ~conflict;
        writeGrants[1] <= Const(1);
    }

    final prototype = this.ports.first.writeData;
    final indexedModel = isIndexedRegisterFileModel(storageFunctor);
    final storage = List<Logic>.generate(
      indexedModel ? 0 : entryCount,
      (index) => prototype.cloneTyped(name: 'storage_$index'),
    );
    final segmentWidth =
        maskWidth == null ? dataWidth : dataWidth ~/ maskWidth!;
    final nextStorage = storageFunctor == null
        ? storage
        : [
            for (var index = 0; !indexedModel && index < entryCount; index++)
              prototype.cloneTyped(name: 'next_storage_$index')
          ];
    final writes = [
      for (var entry = 0; !indexedModel && entry < entryCount; entry++)
        for (var port = 0; port < 2; port++)
          If(
            this.ports[port].writeEn &
                writeGrants[port] &
                this.ports[port].addr.eq(entry),
            then: [
              nextStorage[entry] <
                  _maskedWrite(
                    storage[entry],
                    this.ports[port].writeData,
                    this.ports[port].writeMask,
                    segmentWidth,
                  ),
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
    List<Logic>? indexedReads;
    if (indexedModel) {
      final writes = [
        for (var index = 0; index < this.ports.length; index++)
          if (maskWidth == null)
            DataPortInterface<Logic>.typed(prototype, addrWidth)
          else
            MaskedDataPortInterface<Logic>.typed(prototype, addrWidth,
                segmentWidth: segmentWidth),
      ];
      for (var index = 0; index < writes.length; index++) {
        final write = writes[index];
        final port = this.ports[index];
        write.en <= port.writeEn;
        write.addr <= port.addr;
        write.data <= port.writeData;
        if (write is MaskedDataPortInterface<Logic>) {
          write.mask <= port.writeMask!;
        }
      }
      indexedReads = connectIndexedRegisterFile(
        clk: localClk,
        reset: localReset,
        writePorts: writes,
        writeEnables: [
          for (var index = 0; index < writes.length; index++)
            writes[index].en & writeGrants[index],
        ],
        readAddresses: [for (final port in this.ports) port.addr],
        prototype: prototype,
        entryCount: entryCount,
        name: '${name}_storage',
        bitwiseWriteMask: true,
      );
    }

    for (var portIndex = 0; portIndex < this.ports.length; portIndex++) {
      final port = this.ports[portIndex];
      final dataAtRequest =
          Logic(name: 'port${portIndex}_readDataAtRequest', width: dataWidth);
      final acceptedWrite = [
        for (var writer = 0; writer < 2; writer++)
          this.ports[writer].writeEn &
              writeGrants[writer] &
              this.ports[writer].addr.eq(port.addr)
      ];
      Conditional selectWord(Logic word) =>
          readUnderWrite == SynchronousRamReadUnderWrite.noChange
              ? If(acceptedWrite[0] | acceptedWrite[1],
                  then: [dataAtRequest < port.readData],
                  orElse: [dataAtRequest < word])
              : readUnderWrite == SynchronousRamReadUnderWrite.writeFirst
                  ? If.block([
                      for (var writer = 0; writer < 2; writer++)
                        Iff(acceptedWrite[writer], [
                          dataAtRequest <
                              _maskedWrite(
                                word,
                                this.ports[writer].writeData,
                                this.ports[writer].writeMask,
                                segmentWidth,
                              ),
                        ]),
                      Else([dataAtRequest < word]),
                    ])
                  : dataAtRequest < word;
      Combinational([
        If(~port.readEn, then: [
          dataAtRequest < Const(0, width: dataWidth),
        ], orElse: [
          if (indexedReads != null)
            If(indexedMemoryAddressValid(port.addr, entryCount),
                then: [selectWord(indexedReads[portIndex])],
                orElse: [dataAtRequest < Const(0, width: dataWidth)])
          else
            Case(port.addr, [
              for (var entry = 0; entry < entryCount; entry++)
                CaseItem(Const(entry, width: addrWidth), [
                  selectWord(storage[entry]),
                ]),
            ], defaultItem: [
              dataAtRequest < Const(0, width: dataWidth),
            ]),
        ]),
      ]);

      var delayedValid = port.readEn;
      var delayedData = dataAtRequest;
      for (var stage = 0; stage < readLatency; stage++) {
        delayedValid = flop(localClk, delayedValid, reset: localReset);
        delayedData = flop(localClk, delayedData, reset: localReset);
      }
      port.readValid <= delayedValid;
      port.readData <= delayedData;
    }
  }

  Logic _maskedWrite(
    Logic oldData,
    Logic writeData,
    Logic? writeMask,
    int segmentWidth,
  ) {
    if (writeMask == null) {
      return writeData;
    }
    final maskSegments = <Logic>[];
    for (var segment = 0; segment < maskWidth!; segment++) {
      maskSegments.add(writeMask[segment].replicate(segmentWidth));
    }
    final expandedMask = maskSegments.reversed.toList().concat();
    return (writeData & expandedMask) | (oldData & ~expandedMask);
  }
}

String _storageSuffix(
    RegisterFileFunctor? implementation, MemoryConfiguration? configuration) {
  final functor = resolveRegisterFileImplementation(
      memoryConfiguration: configuration, implementation: implementation);
  return functor == null ? '' : '_${functor.identity}';
}
