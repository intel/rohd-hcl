// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// external_single_port_synchronous_ram.dart
// Late-bound single-port synchronous SRAM external-module adapter.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// A single-port synchronous RAM implemented outside generated RTL.
///
/// The port performs one read or one write in a cycle. Generated
/// SystemVerilog instantiates [definitionName] with `DEPTH`, `WIDTH` and
/// `READ_LATENCY` parameters, and `MASK_WIDTH` when it has a write mask, but
/// does not define it; the target flow supplies the module.
///
/// `en` enables the port and `write_en` selects a write of `write_data` to
/// `addr`, limited to the segments enabled by `write_mask` when present.
/// With `write_en` low, `read_data` returns the word at `addr` after
/// [readLatency] cycles.
/// {@category Memory}
class ExternalSinglePortSynchronousRam extends ExternalSystemVerilogModule {
  /// Number of addressable words.
  final int entryCount;

  /// Number of cycles between an enabled read and its returned data.
  final int readLatency;

  /// Data returned by a read.
  Logic get readData => output('read_data');

  /// Creates a late-bound single-port RAM instance.
  ExternalSinglePortSynchronousRam({
    required Logic clk,
    required Logic en,
    required Logic writeEn,
    required Logic addr,
    required Logic writeData,
    required this.entryCount,
    required super.definitionName,
    Logic? writeMask,
    this.readLatency = 1,
    Map<String, String>? parameters,
    super.name = 'external_single_port_synchronous_ram',
  }) : super(parameters: {
          'DEPTH': '$entryCount',
          'WIDTH': '${writeData.width}',
          'READ_LATENCY': '$readLatency',
          if (writeMask != null) 'MASK_WIDTH': '${writeMask.width}',
          ...?parameters,
        }) {
    if (entryCount < 1 ||
        BigInt.from(entryCount) > (BigInt.one << addr.width) ||
        readLatency < 1) {
      throw ArgumentError('Entry count must fit the address width, and read '
          'latency must be positive.');
    }
    addInput('clk', clk);
    addInput('en', en);
    addInput('write_en', writeEn);
    addInput('addr', addr, width: addr.width);
    addInput('write_data', writeData, width: writeData.width);
    if (writeMask != null) {
      addInput('write_mask', writeMask, width: writeMask.width);
    }
    addOutput('read_data', width: writeData.width);
  }
}

/// Creates a [SynchronousMemoryFunctor] for a single-port SRAM macro.
///
/// The functor binds one write and one read port to the macro's shared port.
/// It advertises that it serves one access in a cycle, so it accepts a
/// request only when the request's [SynchronousMemoryAccess] promises at most
/// one, as [SynchronousMemoryAccess.exclusive] does. Because a read and a
/// write never share a cycle, every read-under-write policy is accepted.
///
/// A cycle that enables both ports breaks that promise. Neither access then
/// reaches the macro: the write is dropped, the read returns X with `valid`
/// asserted, and the violation is reported through a
/// [MemoryAccessViolationReporter], which calls [onViolation] in Dart
/// simulation. The functor's `simulationModel` applies the same rule around a
/// [SynchronousRamModel].
///
/// Set [maskSegmentWidth] for a macro with `write_mask`; an unmasked write
/// then drives every mask bit high.
SynchronousMemoryFunctor externalSinglePortRamFunctor({
  required String definitionName,
  String? identity,
  int minimumEntryCount = 1,
  int? maximumEntryCount,
  int minimumDataWidth = 1,
  int? maximumDataWidth,
  int minimumReadLatency = 1,
  int? maximumReadLatency,
  int? maskSegmentWidth,
  Map<String, String>? parameters,
  void Function(String message)? onViolation,
}) {
  if (maskSegmentWidth != null && maskSegmentWidth < 1) {
    throw ArgumentError.value(maskSegmentWidth, 'maskSegmentWidth',
        'The mask segment width must be positive.');
  }
  SynchronousMemoryCapabilities capabilities(
          SynchronousMemoryImplementationKind kind) =>
      SynchronousMemoryCapabilities(
          minimumWritePorts: 1,
          maximumWritePorts: 1,
          minimumReadPorts: 1,
          maximumReadPorts: 1,
          maximumConcurrentAccesses: 1,
          supportsMaskedWrites: maskSegmentWidth != null,
          maskSegmentWidth: maskSegmentWidth,
          minimumEntryCount: minimumEntryCount,
          maximumEntryCount: maximumEntryCount,
          minimumDataWidth: minimumDataWidth,
          maximumDataWidth: maximumDataWidth,
          minimumReadLatency: minimumReadLatency,
          maximumReadLatency: maximumReadLatency,
          supportedReadUnderWrite: SynchronousRamReadUnderWrite.values.toSet(),
          resetBehavior: SynchronousMemoryResetBehavior.none,
          implementationKind: kind);
  SynchronousMemoryContractResolver resolver(
          SynchronousMemoryImplementationKind kind) =>
      (request) {
        if (maskSegmentWidth != null &&
            request.dataWidth % maskSegmentWidth != 0) {
          throw ArgumentError('Memory data width must be divisible by the '
              'mask segment width $maskSegmentWidth.');
        }
        return SynchronousMemoryContract(
          readLatency: request.readLatency,
          writeLatency: 0,
          readUnderWrite: request.readUnderWrite,
          resetBehavior: SynchronousMemoryResetBehavior.none,
          implementationKind: kind,
        );
      };

  // Keeps a cycle with both ports enabled from the storage built by [leaf],
  // which returns the read data and its valid.
  SynchronousMemoryBuilder guarded(
          ({Logic data, Logic valid}) Function({
            required Logic clk,
            required Logic reset,
            required DataPortInterface write,
            required Logic writeEn,
            required SynchronousReadDataPortInterface read,
            required Logic readEn,
            required int entryCount,
            required int readLatency,
            required String name,
          }) leaf) =>
      (
          {required clk,
          required reset,
          required writePorts,
          required readPorts,
          required entryCount,
          required readLatency,
          required writeLatency,
          required readUnderWrite,
          required name}) {
        final write = writePorts.single;
        final read = readPorts.single;
        if (writeLatency != 0) {
          throw ArgumentError.value(writeLatency, 'writeLatency',
              'Only edge-committed writes are supported.');
        }
        if (maskSegmentWidth != null &&
            write is MaskedDataPortInterface &&
            write.segmentWidth != maskSegmentWidth) {
          throw ArgumentError('Write port mask segment width must be '
              '$maskSegmentWidth.');
        }
        final violation = write.en & read.en;
        MemoryAccessViolationReporter(
            clk,
            reset,
            {
              'a read and a write are enabled in one cycle on a memory with '
                  'one shared port': violation
            },
            onViolation: onViolation,
            name: '${name}_violations');
        final response = leaf(
            clk: clk,
            reset: reset,
            write: write,
            writeEn: write.en & ~violation,
            read: read,
            readEn: read.en & ~violation,
            entryCount: entryCount,
            readLatency: readLatency,
            name: name);
        var violated = violation;
        for (var stage = 0; stage < readLatency; stage++) {
          violated = flop(clk, violated, reset: reset);
        }
        read.valid <= response.valid | violated;
        read.data <=
            mux(
                violated,
                Const(LogicValue.filled(read.dataWidth, LogicValue.x)),
                response.data);
      };

  const external = SynchronousMemoryImplementationKind.external;
  const simulation = SynchronousMemoryImplementationKind.simulationOnly;
  return SynchronousMemoryFunctor(
      identity: identity ?? definitionName,
      capabilities: capabilities(external),
      resolve: resolver(external),
      simulationModel: () => SynchronousMemoryFunctor(
          identity: '${identity ?? definitionName}_model',
          capabilities: capabilities(simulation),
          resolve: resolver(simulation),
          build: guarded((
              {required clk,
              required reset,
              required write,
              required writeEn,
              required read,
              required readEn,
              required entryCount,
              required readLatency,
              required name}) {
            final modelWrite = write is MaskedDataPortInterface
                ? (MaskedDataPortInterface<Logic>.typed(
                    write.data, write.addrWidth,
                    segmentWidth: write.segmentWidth)
                  ..mask.gets(write.mask))
                : DataPortInterface<Logic>.typed(write.data, write.addrWidth);
            modelWrite.en <= writeEn;
            modelWrite.addr <= write.addr;
            modelWrite.data <= write.data;
            final modelRead = SynchronousReadDataPortInterface<Logic>.typed(
                read.data, read.addrWidth)
              ..en.gets(readEn)
              ..addr.gets(read.addr);
            SynchronousRamModel(clk, reset, [modelWrite], [modelRead],
                entryCount: entryCount, readLatency: readLatency, name: name);
            return (data: modelRead.data.packed, valid: modelRead.valid);
          })),
      build: guarded((
          {required clk,
          required reset,
          required write,
          required writeEn,
          required read,
          required readEn,
          required entryCount,
          required readLatency,
          required name}) {
        final macro = ExternalSinglePortSynchronousRam(
          clk: clk,
          en: writeEn | readEn,
          writeEn: writeEn,
          addr: mux(writeEn, write.addr, read.addr),
          writeData: write.data.packed,
          writeMask: maskSegmentWidth == null
              ? null
              : write is MaskedDataPortInterface
                  ? write.mask
                  : Const(LogicValue.filled(
                      write.dataWidth ~/ maskSegmentWidth, LogicValue.one)),
          entryCount: entryCount,
          readLatency: readLatency,
          definitionName: definitionName,
          parameters: parameters,
          name: name,
        );
        // The macro returns no valid, so it follows the accepted read.
        var valid = readEn;
        for (var stage = 0; stage < readLatency; stage++) {
          valid = flop(clk, valid, reset: reset);
        }
        return (data: macro.readData, valid: valid);
      }));
}
