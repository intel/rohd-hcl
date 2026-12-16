// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// external_synchronous_ram.dart
// Late-bound 1R1W synchronous SRAM external-module adapter.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// A parameterized 1R1W synchronous RAM implemented outside generated RTL.
///
/// This is the ROHD late-binding equivalent of a technology-independent SRAM
/// declaration. Generated SystemVerilog instantiates [definitionName] with
/// [parameters] but does not define it. The target synthesis or simulation
/// flow supplies a compatible module, allowing the same FIFO controller to use
/// a foundry macro, FPGA memory wrapper, or an inferred-memory implementation.
///
/// This is an external implementation boundary, not a generated replacement:
/// a replacement is elaborated and defined by the generated RTL, whereas this
/// adapter deliberately leaves the implementation below the boundary to the
/// target flow.
///
/// A read request samples the `read` port's `en` and `addr` at a rising edge.
/// Its response becomes valid after [readLatency] cycles. [readUnderWrite]
/// declares same-address collision behavior for the target implementation.
/// A masked port adds `write_mask` and the integer `MASK_WIDTH` parameter.
/// {@category Memory}
class ExternalSynchronousRam extends ExternalSystemVerilogModule {
  /// Number of addressable words.
  final int entryCount;

  /// Number of cycles between an enabled read and its returned data.
  final int readLatency;

  /// Writes commit at their sampling edge.
  final int writeLatency = 0;

  /// Required same-address read/write collision behavior.
  final SynchronousRamReadUnderWrite readUnderWrite;

  /// Creates a late-bound synchronous RAM instance.
  ExternalSynchronousRam(
      {required Logic clk,
      required DataPortInterface write,
      required SynchronousReadDataPortInterface read,
      required this.entryCount,
      required super.definitionName,
      this.readLatency = 1,
      this.readUnderWrite = SynchronousRamReadUnderWrite.undefined,
      Map<String, String>? parameters,
      super.name = 'external_synchronous_ram'})
      : super(parameters: {
          'DEPTH': '$entryCount',
          'WIDTH': '${write.dataWidth}',
          'READ_LATENCY': '$readLatency',
          'READ_UNDER_WRITE': '"${readUnderWrite.systemVerilogParameter}"',
          if (write is MaskedDataPortInterface)
            'MASK_WIDTH': '${write.mask.width}',
          ...?parameters,
        }) {
    if (entryCount < 1 || readLatency < 1) {
      throw ArgumentError('Entry count and readLatency must be positive.');
    }
    if (write.addrWidth != read.addrWidth ||
        !rohdPayloadsCompatible([write.data, read.data])) {
      throw ArgumentError('Read and write port shapes must match.');
    }
    addInput('clk', clk);
    addInterface(write,
        inputTags: {DataPortGroup.control, DataPortGroup.data},
        outputTags: <DataPortGroup>{},
        uniquify: (original) => 'write_$original');
    addInterface(read,
        inputTags: {DataPortGroup.control},
        outputTags: {DataPortGroup.data},
        uniquify: (original) => 'read_$original');
  }
}

/// Creates a 1R1W [SynchronousMemoryFunctor] for a named technology SRAM macro.
///
/// The returned builder can be supplied to a memory-using controller after the
/// target flow chooses a macro, inferred-memory wrapper, or simulation model.
/// Set [maskSegmentWidth] to the number of data bits per mask bit (typically
/// eight) for a macro with `write_mask` and `MASK_WIDTH`. An unmasked write is
/// adapted by driving every mask bit high. Masked ports must use the configured
/// segment width. With no segment width, the original unmasked interface is
/// retained and masked requests are rejected.
SynchronousMemoryFunctor externalSynchronousRamFunctor({
  required String definitionName,
  required Set<SynchronousRamReadUnderWrite> supportedReadUnderWrite,
  String? identity,
  int minimumEntryCount = 1,
  int? maximumEntryCount,
  int minimumDataWidth = 1,
  int? maximumDataWidth,
  int minimumReadLatency = 1,
  int? maximumReadLatency,
  int? maskSegmentWidth,
  Map<String, String>? parameters,
}) {
  if (maskSegmentWidth != null && maskSegmentWidth < 1) {
    throw ArgumentError.value(maskSegmentWidth, 'maskSegmentWidth',
        'The mask segment width must be positive.');
  }
  return SynchronousMemoryFunctor(
      identity: identity ?? definitionName,
      capabilities: SynchronousMemoryCapabilities(
          minimumWritePorts: 1,
          maximumWritePorts: 1,
          minimumReadPorts: 1,
          maximumReadPorts: 1,
          supportsMaskedWrites: maskSegmentWidth != null,
          minimumEntryCount: minimumEntryCount,
          maximumEntryCount: maximumEntryCount,
          minimumDataWidth: minimumDataWidth,
          maximumDataWidth: maximumDataWidth,
          minimumReadLatency: minimumReadLatency,
          maximumReadLatency: maximumReadLatency,
          supportedReadUnderWrite: supportedReadUnderWrite,
          resetBehavior: SynchronousMemoryResetBehavior.none,
          implementationKind: SynchronousMemoryImplementationKind.external),
      resolve: maskSegmentWidth == null
          ? null
          : (request) {
              if (request.dataWidth % maskSegmentWidth != 0) {
                throw ArgumentError('Memory data width must be divisible by '
                    'the mask segment width $maskSegmentWidth.');
              }
              return SynchronousMemoryContract(
                readLatency: request.readLatency,
                writeLatency: 0,
                readUnderWrite: request.readUnderWrite,
                bankConflictPolicy: request.bankConflictPolicy,
                bankCount: request.bankCount,
                bankMapping: request.bankMapping,
                resetBehavior: SynchronousMemoryResetBehavior.none,
                implementationKind:
                    SynchronousMemoryImplementationKind.external,
              );
            },
      build: (
          {required clk,
          required reset,
          required writePorts,
          required readPorts,
          required entryCount,
          required readLatency,
          required writeLatency,
          required readUnderWrite,
          required name}) {
        final originalWrite = writePorts.single;
        final DataPortInterface write;
        if (maskSegmentWidth != null &&
            originalWrite is MaskedDataPortInterface &&
            originalWrite.segmentWidth != maskSegmentWidth) {
          throw ArgumentError('Write port mask segment width must be '
              '$maskSegmentWidth.');
        }
        if (maskSegmentWidth != null &&
            originalWrite is! MaskedDataPortInterface) {
          final masked = MaskedDataPortInterface<Logic>.typed(
              originalWrite.data, originalWrite.addrWidth,
              segmentWidth: maskSegmentWidth);
          masked.en <= originalWrite.en;
          masked.addr <= originalWrite.addr;
          masked.data <= originalWrite.data;
          masked.mask <=
              Const(LogicValue.filled(masked.mask.width, LogicValue.one));
          write = masked;
        } else {
          write = originalWrite;
        }
        ExternalSynchronousRam(
          clk: clk,
          write: write,
          read: readPorts.single,
          entryCount: entryCount,
          readLatency: readLatency,
          readUnderWrite: readUnderWrite,
          definitionName: definitionName,
          parameters: parameters,
          name: name,
        );
      });
}
