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
import 'package:rohd_hcl/src/memory/storage/external_sram_pins.dart';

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
///
/// The module has one `clk` port. With a read clock it instead has
/// `write_clk` and `read_clk` ports: writes are sampled on the first and
/// reads are sampled, and their responses returned, on the second.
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
  ///
  /// With [readClk], the instance has `write_clk` and `read_clk` ports,
  /// driven by [clk] and [readClk], in place of `clk`.
  ExternalSynchronousRam(
      {required Logic clk,
      required DataPortInterface write,
      required SynchronousReadDataPortInterface read,
      required this.entryCount,
      required super.definitionName,
      this.readLatency = 1,
      this.readUnderWrite = SynchronousRamReadUnderWrite.undefined,
      Logic? readClk,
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
    if (readClk == null) {
      addInput('clk', clk);
    } else {
      addInput('write_clk', clk);
      addInput('read_clk', readClk);
    }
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

/// Verilog pin names for a native SRAM with independent read and write ports.
class Sram1R1WPins {
  /// Read address input.
  final String readAddress;

  /// Write address input.
  final String writeAddress;

  /// Read data output.
  final String readData;

  /// Write data input.
  final String writeData;

  /// Read enable input.
  final SramControlPin readEnable;

  /// Write enable input.
  final SramControlPin writeEnable;

  /// Optional write mask input.
  final SramControlPin? writeMask;

  /// Clock pin for reads.
  final String readClock;

  /// Clock pin for writes.
  final String writeClock;

  /// Whether reads and writes have their own clock pins.
  bool get hasSeparateClocks => readClock != writeClock;

  /// Describes a native macro. Use the same name for a shared clock pin.
  ///
  /// A macro with different [readClock] and [writeClock] pins is taken to
  /// allow unrelated clocks, and can serve a memory with a separate read
  /// clock.
  const Sram1R1WPins({
    required this.readAddress,
    required this.writeAddress,
    required this.readData,
    required this.writeData,
    required this.readEnable,
    required this.writeEnable,
    this.writeMask,
    this.readClock = 'clk',
    this.writeClock = 'clk',
  });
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
///
/// Supply [portPins] to bind directly to a native macro instead of the
/// [ExternalSynchronousRam] wrapper ABI. In this mode only [parameters] are
/// passed, [tieOffs] drive extra inputs, and the adapter generates `valid`
/// from the issued read enable. Reset suppresses accesses and clears pending
/// validity without resetting the macro's storage. A macro whose pins have
/// separate read and write clocks also serves a memory with a separate read
/// clock: the read clock drives its read clock pin and the generated
/// `valid`, and the read reset suppresses reads.
///
/// Set [separateClocks] for a macro with the wrapper interface whose module
/// has `write_clk` and `read_clk` ports in place of `clk`. It serves a
/// memory with a separate read clock, and one clock drives both ports of a
/// memory without. With [portPins], the pins name the clocks instead.
///
/// The functor's `simulationModel` is a [SynchronousRamModel] with the same
/// limits and port rules: stored bits are unknown until written, storage is
/// kept through reset, and collisions follow the requested policy.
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
  Sram1R1WPins? portPins,
  Map<String, LogicValue> tieOffs = const {},
  Map<String, String>? parameters,
  bool separateClocks = false,
}) {
  if (maskSegmentWidth != null && maskSegmentWidth < 1) {
    throw ArgumentError.value(maskSegmentWidth, 'maskSegmentWidth',
        'The mask segment width must be positive.');
  }
  final pins = portPins;
  if (pins != null && separateClocks) {
    throw ArgumentError('The SRAM pins name the clocks of a macro; '
        'separateClocks describes the wrapper interface.');
  }
  final tieInputs = Map<String, LogicValue>.unmodifiable(tieOffs);
  final macroParameters = Map<String, String>.unmodifiable(parameters ?? {});
  if (pins != null) {
    if ((pins.writeMask == null) != (maskSegmentWidth == null)) {
      throw ArgumentError(
          'The SRAM pins must match the declared mask geometry.');
    }
    NamedExternalSram.validatePins(
        definitionName,
        [
          ...{pins.readClock, pins.writeClock},
          pins.readAddress,
          pins.writeAddress,
          pins.readData,
          pins.writeData,
          pins.readEnable.name,
          pins.writeEnable.name,
          if (pins.writeMask case final mask?) mask.name,
        ],
        tieInputs);
  } else if (tieInputs.isNotEmpty) {
    throw ArgumentError('Custom tie-offs require portPins.');
  }
  SynchronousMemoryCapabilities capabilities(
          SynchronousMemoryImplementationKind kind) =>
      SynchronousMemoryCapabilities(
          minimumWritePorts: 1,
          maximumWritePorts: 1,
          minimumReadPorts: 1,
          maximumReadPorts: 1,
          supportsMaskedWrites: maskSegmentWidth != null,
          maskSegmentWidth: maskSegmentWidth,
          minimumEntryCount: minimumEntryCount,
          maximumEntryCount: maximumEntryCount,
          minimumDataWidth: minimumDataWidth,
          maximumDataWidth: maximumDataWidth,
          minimumReadLatency: minimumReadLatency,
          maximumReadLatency: maximumReadLatency,
          supportedReadUnderWrite: supportedReadUnderWrite,
          supportsSeparateReadClock: pins?.hasSeparateClocks ?? separateClocks,
          resetBehavior: SynchronousMemoryResetBehavior.none,
          implementationKind: kind);
  SynchronousMemoryContractResolver? resolver(
          SynchronousMemoryImplementationKind kind) =>
      maskSegmentWidth == null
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
                implementationKind: kind,
              );
            };
  void checkWrite(DataPortInterface write) {
    if (maskSegmentWidth != null &&
        write is MaskedDataPortInterface &&
        write.segmentWidth != maskSegmentWidth) {
      throw ArgumentError('Write port mask segment width must be '
          '$maskSegmentWidth.');
    }
  }

  const external = SynchronousMemoryImplementationKind.external;
  const simulation = SynchronousMemoryImplementationKind.simulationOnly;
  return SynchronousMemoryFunctor(
      identity: identity ?? definitionName,
      capabilities: capabilities(external),
      resolve: resolver(external),
      // The model applies the same port rules as the macro.
      simulationModel: () => SynchronousMemoryFunctor(
          identity: '${identity ?? definitionName}_model',
          capabilities: capabilities(simulation),
          resolve: resolver(simulation),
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
            checkWrite(writePorts.single);
            final model = SynchronousRamModel(clk, reset, writePorts, readPorts,
                entryCount: entryCount,
                readLatency: readLatency,
                writeLatency: writeLatency,
                readUnderWrite: readUnderWrite,
                readClk: SynchronousMemoryBuildScope.readClock,
                readReset: SynchronousMemoryBuildScope.readReset,
                name: name);
            SynchronousMemoryBuildScope.publishContents(model.contents);
          }),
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
        checkWrite(originalWrite);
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
        final read = readPorts.single;
        if (pins != null) {
          final readClk = SynchronousMemoryBuildScope.readClock ?? clk;
          final readReset = SynchronousMemoryBuildScope.readReset ?? reset;
          final readEn = read.en & ~readReset;
          NamedExternalSram(
            definitionName: definitionName,
            name: name,
            parameters: macroParameters,
            signals: {
              pins.writeClock: clk,
              if (pins.hasSeparateClocks) pins.readClock: readClk,
              for (final tie in tieInputs.entries) tie.key: Const(tie.value),
              pins.readAddress: read.addr,
              pins.writeAddress: write.addr,
              pins.writeData: write.data.packed,
              pins.readEnable.name: pins.readEnable.drive(readEn),
              pins.writeEnable.name: pins.writeEnable.drive(write.en & ~reset),
              if (pins.writeMask case final mask?)
                if (write is MaskedDataPortInterface)
                  mask.name: mask.drive(write.mask),
            },
            results: {pins.readData: read.data},
          );
          var valid = readEn;
          for (var stage = 0; stage < readLatency; stage++) {
            valid = flop(readClk, valid, reset: readReset);
          }
          read.valid <= valid;
          return;
        }
        ExternalSynchronousRam(
          clk: clk,
          // One clock drives both ports of a memory without a read clock.
          readClk: separateClocks
              ? SynchronousMemoryBuildScope.readClock ?? clk
              : null,
          write: write,
          read: read,
          entryCount: entryCount,
          readLatency: readLatency,
          readUnderWrite: readUnderWrite,
          definitionName: definitionName,
          parameters: macroParameters,
          name: name,
        );
      });
}
