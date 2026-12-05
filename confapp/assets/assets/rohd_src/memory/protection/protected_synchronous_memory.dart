// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// protected_synchronous_memory.dart
// Implementation of Protected Synchronous Memory.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/memory/contracts/legacy_names.dart';

/// Backing-independent protected-memory state image.
///
/// The payload contains logical words rather than encoded physical words.
/// Optional correction metadata is carried separately so ECC/parity status
/// remains independent of the selected storage technology.
class ProtectedMemoryStateImage<DataType extends Object,
    MetadataType extends Object> {
  /// Stable image schema version.
  static const version = 1;

  /// Stable image schema identifier.
  static const kind = 'rohd_hcl.protected_memory';

  /// Logical payload image.
  final AddressedMemoryImage<DataType> payload;

  /// Optional per-address correction metadata.
  final Map<int, MetadataType> correctionMetadata;

  /// Creates a protected-memory state image.
  ProtectedMemoryStateImage({
    required this.payload,
    Map<int, MetadataType> correctionMetadata = const {},
  }) : correctionMetadata = Map.unmodifiable(correctionMetadata) {
    if (this
        .correctionMetadata
        .keys
        .any((address) => address < 0 || address >= payload.depth)) {
      throw ArgumentError(
          'Correction metadata must address words within the payload depth.');
    }
  }
}

/// Registry adapter for a protected logical state endpoint.
class ProtectedMemoryStateSnapshotParticipant<DataType extends Object,
        MetadataType extends Object>
    extends TypedStateSnapshotParticipant<
        ProtectedMemoryStateImage<DataType, MetadataType>> {
  /// Creates a participant for a protected state endpoint.
  ProtectedMemoryStateSnapshotParticipant({
    required super.path,
    required super.endpoint,
    super.configurationIdentity,
    super.dependencies,
  }) : super(
          schemaKind: ProtectedMemoryStateImage.kind,
          schemaVersion: ProtectedMemoryStateImage.version,
        );
}

/// A synchronous memory adapter that stores protected, encoded words.
///
/// The caller must prevent overlapping read-modify-write requests to the same
/// address. Each request port serializes its own read and write sequence.
/// {@category Memory}
class ProtectedSynchronousMemory extends Module {
  /// Resolved backing-memory binding.
  late final SynchronousMemoryBinding memoryBinding;

  /// Selected backing-memory implementation.
  final SynchronousMemoryFunctor memoryFunctor;

  /// Creates a protected synchronous memory around an existing memory functor.
  ///
  /// Declared logical word schemas must agree across the read and write
  /// ports and any read-modify-write requests. The backing stores packed,
  /// encoded words and need not implement those schemas or the ECC codec.
  factory ProtectedSynchronousMemory({
    required Logic clk,
    required Logic reset,
    required List<DataPortInterface> writePorts,
    required List<SynchronousReadDataPortInterface> readPorts,
    required ProtectedMemoryLayout layout,
    int? entryCount,
    @Deprecated('Use entryCount instead.') int? depth,
    SynchronousMemoryFunctor? memoryFunctor,
    MemoryConfiguration? memoryConfiguration,
    int readLatency = 1,
    SynchronousRamReadUnderWrite readUnderWrite =
        SynchronousRamReadUnderWrite.readFirst,
    SynchronousMemoryResetBehavior requiredResetBehavior =
        SynchronousMemoryResetBehavior.none,
    List<ReadyValidInterface<ProtectedMemoryWriteRequest>>? rmwWriteRequests,
    String name = 'protected_synchronous_memory',
  }) {
    final rmwRequests = rmwWriteRequests ?? const [];
    final portShapes = [
      for (final port in [...writePorts, ...readPorts])
        (addrWidth: port.addrWidth, word: port.data),
      for (final request in rmwRequests)
        (addrWidth: request.data.addrWidth, word: request.data.data),
    ];
    if (portShapes.isEmpty) {
      throw ArgumentError('At least one read or write port is required.');
    }
    final addrWidth = portShapes.first.addrWidth;
    final words = portShapes.map((shape) => shape.word);
    if (portShapes.any((shape) => shape.addrWidth != addrWidth) ||
        words.any((word) => word.width != layout.logicalWidth) ||
        !rohdPayloadsCompatible(words, allowRenamedClones: true)) {
      throw ArgumentError(
          'Memory ports must share an address width and logical word schema.');
    }

    if (layout.partialWritePolicy ==
        ProtectedPartialWritePolicy.readModifyWrite) {
      if (rmwRequests.isEmpty) {
        throw ArgumentError(
            'Read-modify-write layouts require at least one ready/valid '
            'protected write request.');
      }
      if (writePorts.isNotEmpty) {
        throw ArgumentError(
            'Raw write ports cannot be combined with read-modify-write '
            'requests.');
      }
      if (readLatency != 1) {
        throw ArgumentError(
            'Protected read-modify-write currently requires one-cycle reads.');
      }
    } else if (rmwRequests.isNotEmpty) {
      throw ArgumentError(
          'Read-modify-write requests require the readModifyWrite policy.');
    }
    final hasMaskedWrites =
        writePorts.any((port) => port is MaskedDataPortInterface);
    if (hasMaskedWrites &&
        (layout.partialWritePolicy !=
                ProtectedPartialWritePolicy.independentLanes ||
            layout.laneCodec.logicalWidth != 8 ||
            layout.laneCodec.protectedWidth % 8 != 0)) {
      throw ArgumentError(
          'Masked ports require independent 8-bit logical lanes and '
          'byte-granular protected lanes.');
    }

    final backingRequest = SynchronousMemoryRequest(
      dataWidth: layout.protectedWidth,
      addrWidth: addrWidth,
      entryCount:
          resolveRenamedArgument(entryCount, depth, 'entryCount', 'depth'),
      writePortCount: writePorts.length + rmwRequests.length,
      readPortCount: readPorts.length + rmwRequests.length,
      maskedWritePorts: [
        for (final port in writePorts) port is MaskedDataPortInterface,
        // The controller implements partial writes using full physical writes.
        for (final _ in rmwRequests) false,
      ],
      readLatency: readLatency,
      readUnderWrite: readUnderWrite,
      requiredResetBehavior: requiredResetBehavior,
      protectedPartialWritePolicy: hasMaskedWrites
          ? ProtectedPartialWritePolicy.independentLanes
          : ProtectedPartialWritePolicy.none,
    );
    return ProtectedSynchronousMemory._(
      clk: clk,
      reset: reset,
      writePorts: writePorts,
      readPorts: readPorts,
      rmwRequests: rmwRequests,
      layout: layout,
      backingRequest: backingRequest,
      memoryFunctor: memoryFunctor ??
          resolveMemoryConfiguration(memoryConfiguration)
              .selectFunctor(backingRequest),
      name: name,
    );
  }

  ProtectedSynchronousMemory._({
    required Logic clk,
    required Logic reset,
    required List<DataPortInterface> writePorts,
    required List<SynchronousReadDataPortInterface> readPorts,
    required List<ReadyValidInterface<ProtectedMemoryWriteRequest>> rmwRequests,
    required ProtectedMemoryLayout layout,
    required SynchronousMemoryRequest backingRequest,
    required this.memoryFunctor,
    required super.name,
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            'ProtectedSynchronousMemory_W${layout.logicalWidth}_'
            'P${layout.protectedWidth}_L${layout.laneCount}_'
            'E${backingRequest.entryCount}_A${backingRequest.addrWidth}_'
            'R${backingRequest.readLatency}_'
            '${backingRequest.readUnderWrite.name}_'
            '${backingRequest.requiredResetBehavior.name}_'
            'S${memoryFunctor.identity}_'
            'C${readableSchemaName(layout.laneCodec.identity)}_'
            'M${backingRequest.maskedWritePorts.map((m) => m ? 1 : 0).join()}_'
            'U${rmwRequests.length}_'
            '${readPorts.map(_readStatusIdentity).join('_')}_',
            [
              for (final port in writePorts) port.data,
              for (final port in readPorts) port.data,
              for (final request in rmwRequests) request.data,
            ],
          ),
        ) {
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final protectedWrites = <DataPortInterface>[];
    final protectedReads = <SynchronousReadDataPortInterface>[];

    for (var index = 0; index < writePorts.length; index++) {
      final external = addInterface(writePorts[index],
          inputTags: {DataPortGroup.control, DataPortGroup.data},
          outputTags: <DataPortGroup>{},
          uniquify: (original) => 'write_${original}_$index');
      final protectedPort = external is MaskedDataPortInterface
          ? MaskedDataPortInterface(layout.protectedWidth, external.addrWidth)
          : DataPortInterface(layout.protectedWidth, external.addrWidth);
      protectedPort.en <= external.en;
      protectedPort.addr <= external.addr;
      protectedPort.data <= layout.encodeWord(external.data);
      if (protectedPort is MaskedDataPortInterface &&
          external is MaskedDataPortInterface) {
        protectedPort.mask <=
            _expandMask(external.mask, layout.laneCount,
                layout.laneCodec.protectedWidth ~/ 8);
      }
      protectedWrites.add(protectedPort);
    }

    for (var index = 0; index < readPorts.length; index++) {
      final external = addInterface(readPorts[index],
          inputTags: {DataPortGroup.control},
          outputTags: {DataPortGroup.data},
          uniquify: (original) => 'read_${original}_$index');
      final protectedPort = SynchronousReadDataPortInterface(
          layout.protectedWidth, external.addrWidth);
      protectedPort.en <= external.en;
      protectedPort.addr <= external.addr;
      external.valid <= protectedPort.valid;
      final status = external is ProtectedSynchronousReadDataPortInterface
          ? layout.decodeWordStatus(protectedPort.data)
          : null;
      connectPackedPayload(
          external.data, status?.data ?? layout.decodeWord(protectedPort.data));
      if (external is ProtectedSynchronousReadDataPortInterface) {
        final statusPort = external;
        if (status == null) {
          statusPort.errorDetected <= Const(0);
          statusPort.corrected <= Const(0);
          statusPort.uncorrectable <= Const(0);
          statusPort.syndrome <= Const(0, width: statusPort.syndrome.width);
          statusPort.correctionCount <=
              Const(0, width: statusPort.correctionCount.width);
        } else {
          statusPort.errorDetected <= status.errorDetected;
          statusPort.corrected <= status.corrected;
          statusPort.uncorrectable <= status.uncorrectable;
          if (statusPort.syndrome.width < status.syndrome.width ||
              statusPort.correctionCount.width < status.correctionCount.width) {
            throw ArgumentError(
                'Read status widths must fit the syndrome and count.');
          }
          statusPort.syndrome <=
              status.syndrome.zeroExtend(statusPort.syndrome.width);
          statusPort.correctionCount <=
              status.correctionCount
                  .zeroExtend(statusPort.correctionCount.width);
        }
      }
      protectedReads.add(protectedPort);
    }

    for (final (index, external) in rmwRequests.indexed) {
      final request = addPairInterface(external, PairRole.consumer,
          uniquify: (original) => 'rmw_${original}_$index');
      final requestAddressWidth = request.data.addrWidth;
      final memoryRead = SynchronousReadDataPortInterface(
          layout.protectedWidth, requestAddressWidth);
      final memoryWrite =
          DataPortInterface(layout.protectedWidth, requestAddressWidth);
      ProtectedMemoryRmwController(
        clk: localClk,
        reset: localReset,
        request: request,
        memoryRead: memoryRead,
        memoryWrite: memoryWrite,
        layout: layout,
        readLatency: backingRequest.readLatency,
        name: '${name}_rmw_$index',
      );
      protectedReads.add(memoryRead);
      protectedWrites.add(memoryWrite);
    }

    memoryBinding = memoryFunctor(
      clk: localClk,
      reset: localReset,
      writePorts: protectedWrites,
      readPorts: protectedReads,
      entryCount: backingRequest.entryCount,
      readLatency: backingRequest.readLatency,
      readUnderWrite: backingRequest.readUnderWrite,
      requiredResetBehavior: backingRequest.requiredResetBehavior,
      protectedPartialWritePolicy: backingRequest.protectedPartialWritePolicy,
      name: '${name}_storage',
    );
  }

  static String _readStatusIdentity(SynchronousReadDataPortInterface read) =>
      read is ProtectedSynchronousReadDataPortInterface
          ? 'S${read.syndrome.width}C${read.correctionCount.width}'
          : 'N';

  static Logic _expandMask(
      Logic logicalMask, int laneCount, int protectedBytesPerLane) {
    if (logicalMask.width != laneCount) {
      throw ArgumentError('Logical mask width must equal the lane count.');
    }
    final bits = <Logic>[];
    for (var lane = 0; lane < laneCount; lane++) {
      for (var byte = 0; byte < protectedBytesPerLane; byte++) {
        bits.add(logicalMask[lane]);
      }
    }
    return bits.reversed.toList().concat();
  }
}
