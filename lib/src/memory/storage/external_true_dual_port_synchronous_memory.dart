// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// external_true_dual_port_synchronous_memory.dart
// Late-bound true dual-port synchronous memory adapter.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/memory/storage/external_sram_pins.dart';

/// A true dual-port synchronous memory implemented by an external macro.
///
/// The generated SystemVerilog instantiates [definitionName] and leaves its
/// implementation to the target technology flow.
class ExternalTrueDualPortSynchronousMemory
    extends ExternalSystemVerilogModule {
  /// Number of addressable words.
  final int entryCount;

  /// Stored word width.
  final int dataWidth;

  /// Address width.
  final int addrWidth;

  /// Read response latency.
  final int readLatency;

  /// Same-address write conflict policy.
  final TrueDualPortWriteConflictPolicy writeConflictPolicy;

  /// Read/write collision behavior.
  final SynchronousRamReadUnderWrite readUnderWrite;

  /// Creates a late-bound true dual-port memory instance.
  ExternalTrueDualPortSynchronousMemory({
    required Logic clk,
    required Logic reset,
    required List<TrueDualPortMemoryPort> ports,
    required this.entryCount,
    required super.definitionName,
    this.readLatency = 1,
    this.writeConflictPolicy = TrueDualPortWriteConflictPolicy.disallow,
    this.readUnderWrite = SynchronousRamReadUnderWrite.readFirst,
    Map<String, String>? parameters,
    super.name = 'external_true_dual_port_synchronous_memory',
  })  : dataWidth = ports.isEmpty ? 0 : ports.first.dataWidth,
        addrWidth = ports.isEmpty ? 0 : ports.first.addrWidth,
        super(parameters: {
          'DEPTH': '$entryCount',
          'WIDTH': '${ports.isEmpty ? 0 : ports.first.dataWidth}',
          'ADDR_WIDTH': '${ports.isEmpty ? 0 : ports.first.addrWidth}',
          'READ_LATENCY': '$readLatency',
          'WRITE_CONFLICT_POLICY': '"${writeConflictPolicy.name}"',
          'READ_UNDER_WRITE': '"${readUnderWrite.systemVerilogParameter}"',
          ...?parameters,
        }) {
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
    final maskWidths = ports.map((port) => port.maskWidth).toSet();
    if (maskWidths.length != 1) {
      throw ArgumentError('All true dual-port ports must have matching masks.');
    }

    addInput('clk', clk);
    addInput('reset', reset);
    for (var index = 0; index < 2; index++) {
      addInterface(
        ports[index],
        inputTags: {
          TrueDualPortMemoryGroup.request,
          TrueDualPortMemoryGroup.writeData,
        },
        outputTags: {TrueDualPortMemoryGroup.response},
        uniquify: (original) => '${original}_$index',
      );
    }
  }
}

/// A late-bound external true dual-port memory implementation.
class TrueDualPortMemoryFunctor {
  /// Stable implementation identity.
  final String identity;

  /// Builds the external memory module.
  final Module Function({
    required Logic clk,
    required Logic reset,
    required List<TrueDualPortMemoryPort> ports,
    required int entryCount,
    required int readLatency,
    required TrueDualPortWriteConflictPolicy writeConflictPolicy,
    required SynchronousRamReadUnderWrite readUnderWrite,
    required String name,
  }) build;

  /// Creates an external true dual-port implementation descriptor.
  const TrueDualPortMemoryFunctor({
    required this.identity,
    required this.build,
  });

  /// Instantiates the external implementation.
  Module call({
    required Logic clk,
    required Logic reset,
    required List<TrueDualPortMemoryPort> ports,
    required int entryCount,
    required int readLatency,
    required TrueDualPortWriteConflictPolicy writeConflictPolicy,
    required SynchronousRamReadUnderWrite readUnderWrite,
    required String name,
  }) =>
      build(
        clk: clk,
        reset: reset,
        ports: ports,
        entryCount: entryCount,
        readLatency: readLatency,
        writeConflictPolicy: writeConflictPolicy,
        readUnderWrite: readUnderWrite,
        name: name,
      );
}

/// True dual-port memory with simulation-only sparse word storage.
///
/// Port arbitration and read pipelines remain structural, but word storage
/// does not elaborate per-entry signals, write conditions, or read cases.
const trueDualPortMemoryModelFunctor = TrueDualPortMemoryFunctor(
  identity: 'trueDualPortModel',
  build: _buildTrueDualPortMemoryModel,
);

Module _buildTrueDualPortMemoryModel({
  required Logic clk,
  required Logic reset,
  required List<TrueDualPortMemoryPort> ports,
  required int entryCount,
  required int readLatency,
  required TrueDualPortWriteConflictPolicy writeConflictPolicy,
  required SynchronousRamReadUnderWrite readUnderWrite,
  required String name,
}) =>
    TrueDualPortSynchronousMemory(
      clk: clk,
      reset: reset,
      ports: ports,
      entryCount: entryCount,
      readLatency: readLatency,
      writeConflictPolicy: writeConflictPolicy,
      readUnderWrite: readUnderWrite,
      storageImplementation: registerFileModelFunctor,
      name: name,
    );

/// Creates a descriptor for an external true dual-port macro.
TrueDualPortMemoryFunctor externalTrueDualPortMemoryFunctor({
  required String definitionName,
  String? identity,
  int? maskWidth,
  Map<String, String>? parameters,
}) =>
    TrueDualPortMemoryFunctor(
      identity: identity ?? definitionName,
      build: ({
        required clk,
        required reset,
        required ports,
        required entryCount,
        required readLatency,
        required writeConflictPolicy,
        required readUnderWrite,
        required name,
      }) {
        if (maskWidth != null &&
            ports.any((port) => port.maskWidth != maskWidth)) {
          throw ArgumentError(
              'External macro mask width does not match ports.');
        }
        return ExternalTrueDualPortSynchronousMemory(
          clk: clk,
          reset: reset,
          ports: ports,
          entryCount: entryCount,
          readLatency: readLatency,
          writeConflictPolicy: writeConflictPolicy,
          readUnderWrite: readUnderWrite,
          definitionName: definitionName,
          parameters: parameters,
          name: name,
        );
      },
    );

/// Verilog pin names for one bidirectional SRAM port.
class SramReadWritePins {
  /// Word address input.
  final String address;

  /// Write data input.
  final String writeData;

  /// Read data output. No response-valid pin is needed.
  final String readData;

  /// Write enable, or the write-mode select when using a shared [enable].
  final SramControlPin writeEnable;

  /// Separate read enable, if available.
  final SramControlPin? readEnable;

  /// Shared port enable for macros that use a write-mode select.
  final SramControlPin? enable;

  /// Optional write mask.
  final SramControlPin? writeMask;

  /// Optional per-port clock pin, driven from the logical RAM clock.
  final String? clock;

  /// Describes one port. Supply at least one of [readEnable] and [enable].
  const SramReadWritePins({
    required this.address,
    required this.writeData,
    required this.readData,
    required this.writeEnable,
    this.readEnable,
    this.enable,
    this.writeMask,
    this.clock,
  });
}

/// Adapts an external macro with two shared read/write ports to the common
/// synchronous-memory contract.
///
/// Up to two logical read ports and two logical write ports can be connected,
/// but the client must promise at most two operations total per cycle. Each
/// enabled operation gets a separate physical port. Same-address writes
/// are blocked and reported, even with disjoint masks. If more than two
/// operations remain, none reach the macro and enabled reads return X at the
/// requested latency. Both violations call [onViolation] in Dart simulation.
///
/// By default this expects an [ExternalTrueDualPortSynchronousMemory] wrapper.
/// Supply [portPins] to bind the vendor's exact pin names and polarities
/// instead. Extra input pins can be driven by [tieOffs].
/// A named clock is shared; set [clockPin] to null when both port clocks are
/// named in [portPins]. For a fixed macro with no reset pin, set [resetPin]
/// to null. With explicit [portPins], only [parameters] are passed and the
/// wrapper generates response validity from the accepted read.
///
/// The macro must implement [supportedReadUnderWrite] across its physical
/// ports, including for masked writes.
/// [SynchronousRamReadUnderWrite.noChange] is not supported: holding a
/// physical output would not necessarily hold the
/// previous output of the logical read port. Writes commit on the sampling
/// edge and reset does not clear stored words. The simulation model applies
/// the same routing and guards to a [SynchronousRamModel].
///
/// Set [maskSegmentWidth] to the number of bits written by each mask bit on
/// both physical ports. Unmasked writes drive all mask bits high.
/// {@category Memory}
SynchronousMemoryFunctor externalTrueDualPortRamFunctor({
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
  List<SramReadWritePins>? portPins,
  String? clockPin = 'clk',
  SramControlPin? resetPin = const SramControlPin('reset'),
  Map<String, LogicValue> tieOffs = const {},
  Map<String, String>? parameters,
  void Function(String message)? onViolation,
}) {
  if (supportedReadUnderWrite.isEmpty ||
      supportedReadUnderWrite.contains(SynchronousRamReadUnderWrite.noChange)) {
    throw ArgumentError.value(
        supportedReadUnderWrite,
        'supportedReadUnderWrite',
        'Declare cross-port collision behavior other than noChange.');
  }
  if (maskSegmentWidth != null && maskSegmentWidth < 1) {
    throw ArgumentError.value(maskSegmentWidth, 'maskSegmentWidth',
        'The mask segment width must be positive.');
  }
  final macroParameters =
      Map<String, String>.unmodifiable(parameters ?? const <String, String>{});
  if (portPins == null &&
      macroParameters.keys.any(const {
        'DEPTH',
        'WIDTH',
        'ADDR_WIDTH',
        'READ_LATENCY',
        'WRITE_CONFLICT_POLICY',
        'READ_UNDER_WRITE',
      }.contains)) {
    throw ArgumentError('Macro parameters cannot override the bound contract.');
  }
  final pins = portPins == null ? null : List<SramReadWritePins>.of(portPins);
  final tieInputs = Map<String, LogicValue>.unmodifiable(tieOffs);
  if (pins != null) {
    if (pins.length != 2 ||
        pins.any((pin) =>
            pin.readEnable == null && pin.enable == null ||
            clockPin == null && pin.clock == null ||
            (pin.writeMask == null) != (maskSegmentWidth == null))) {
      throw ArgumentError('Two SRAM ports need clock and read controls and '
          'must match the declared mask geometry.');
    }
    NamedExternalSram.validatePins(
        definitionName,
        [
          if (clockPin != null) clockPin,
          if (resetPin != null) resetPin.name,
          for (final pin in pins) ...[
            pin.address,
            pin.writeData,
            pin.readData,
            pin.writeEnable.name,
            if (pin.readEnable case final read?) read.name,
            if (pin.enable case final enable?) enable.name,
            if (pin.writeMask case final mask?) mask.name,
            if (pin.clock case final clock?) clock,
          ],
        ],
        tieInputs);
  } else if (tieInputs.isNotEmpty ||
      clockPin != 'clk' ||
      resetPin?.name != 'reset' ||
      resetPin!.activeLow) {
    throw ArgumentError('Custom clock, reset or tie-offs require portPins.');
  }
  final capabilities = SynchronousMemoryCapabilities(
      maximumWritePorts: 2,
      maximumReadPorts: 2,
      maximumConcurrentAccesses: 2,
      supportsMaskedWrites: maskSegmentWidth != null,
      maskSegmentWidth: maskSegmentWidth,
      minimumEntryCount: minimumEntryCount,
      maximumEntryCount: maximumEntryCount,
      minimumDataWidth: minimumDataWidth,
      maximumDataWidth: maximumDataWidth,
      minimumReadLatency: minimumReadLatency,
      maximumReadLatency: maximumReadLatency,
      supportedReadUnderWrite: supportedReadUnderWrite,
      resetBehavior: SynchronousMemoryResetBehavior.none,
      implementationKind: SynchronousMemoryImplementationKind.external);

  SynchronousMemoryFunctor adapter({required bool model}) {
    final kind = model
        ? SynchronousMemoryImplementationKind.simulationOnly
        : SynchronousMemoryImplementationKind.external;
    return SynchronousMemoryFunctor(
        identity: '${identity ?? definitionName}${model ? '_model' : ''}',
        capabilities: capabilities.withImplementationKind(kind),
        simulationModel: model ? null : () => adapter(model: true),
        resolve: (request) {
          if (maskSegmentWidth != null &&
              request.dataWidth % maskSegmentWidth != 0) {
            throw ArgumentError('Memory data width must be divisible by the '
                'mask segment width $maskSegmentWidth.');
          }
          if (request.protectedPartialWritePolicy !=
              ProtectedPartialWritePolicy.none) {
            throw ArgumentError(
                'The macro does not implement protected partial writes.');
          }
          return SynchronousMemoryContract(
              readLatency: request.readLatency,
              writeLatency: request.writeLatency,
              readUnderWrite: request.readUnderWrite,
              resetBehavior: SynchronousMemoryResetBehavior.none,
              implementationKind: kind);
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
          final ports = [...writePorts, ...readPorts];
          if (!rohdPayloadsCompatible(ports.map((port) => port.data))) {
            throw ArgumentError(
                'All memory ports must share one payload schema.');
          }
          final prototype = ports.first;
          final addrWidth = prototype.addrWidth;
          final dataWidth = prototype.dataWidth;
          final maskWidth =
              maskSegmentWidth == null ? null : dataWidth ~/ maskSegmentWidth;
          if (maskSegmentWidth != null &&
              writePorts
                  .whereType<MaskedDataPortInterface>()
                  .any((port) => port.segmentWidth != maskSegmentWidth)) {
            throw ArgumentError('Write port mask segment width must be '
                '$maskSegmentWidth.');
          }

          // Choose the first and second active operations, not fixed pairs:
          // either logical read must be able to coexist with either write.
          final choices = <List<Logic>>[[], []];
          Logic one = Const(0);
          Logic two = Const(0);
          Logic overflow = Const(0);
          for (final port in ports) {
            choices[0].add(port.en & ~one);
            choices[1].add(port.en & one & ~two);
            overflow |= two & port.en;
            two |= one & port.en;
            one |= port.en;
          }
          MemoryAccessViolationReporter(
              clk,
              reset,
              {
                'more than two operations enabled on two shared ports': overflow
              },
              onViolation: onViolation,
              name: '${name}_port_conflicts');
          final admit = ~(reset | overflow);

          final physical = [
            for (var index = 0; index < 2; index++)
              TrueDualPortMemoryPort<Logic>.typed(prototype.data, addrWidth,
                  maskWidth: maskWidth),
          ];
          Logic select(
              Iterable<Logic> values, Iterable<Logic> enabled, int width) {
            Logic result = Const(0, width: width);
            for (final (index, value) in values.indexed) {
              result |= value & enabled.elementAt(index).replicate(width);
            }
            return result;
          }

          Logic any(Iterable<Logic> enables) =>
              enables.fold<Logic>(Const(0), (result, en) => result | en);
          for (final (index, port) in physical.indexed) {
            final chosen = choices[index];
            final writes = chosen.take(writePorts.length);
            final reads = chosen.skip(writePorts.length);
            port.writeEn <= admit & any(writes);
            port.readEn <= admit & any(reads);
            port.addr <=
                select(ports.map((port) => port.addr), chosen, addrWidth);
            port.writeData <=
                select(writePorts.map((write) => write.data.packed), writes,
                    dataWidth);
            if (maskWidth != null) {
              port.writeMask! <=
                  select(
                      writePorts.map((write) => write is MaskedDataPortInterface
                          ? write.mask
                          : Const(
                              LogicValue.filled(maskWidth, LogicValue.one))),
                      writes,
                      maskWidth);
            }
          }

          Logic delay(Logic signal) {
            for (var stage = 0; stage < readLatency; stage++) {
              signal = flop(clk, signal, reset: reset);
            }
            return signal;
          }

          if (model) {
            _buildSharedTrueDualPortRamModel(clk, reset, physical,
                entryCount: entryCount,
                readLatency: readLatency,
                readUnderWrite: readUnderWrite,
                maskSegmentWidth: maskSegmentWidth,
                name: name);
          } else if (pins == null) {
            ExternalTrueDualPortSynchronousMemory(
                clk: clk,
                reset: reset,
                ports: physical,
                entryCount: entryCount,
                readLatency: readLatency,
                readUnderWrite: readUnderWrite,
                definitionName: definitionName,
                parameters: macroParameters,
                name: name);
          } else {
            final signals = <String, Logic>{
              if (clockPin != null) clockPin: clk,
              if (resetPin != null) resetPin.name: resetPin.drive(reset),
              for (final tie in tieInputs.entries) tie.key: Const(tie.value),
            };
            final results = <String, Logic>{};
            for (final (index, pin) in pins.indexed) {
              final port = physical[index];
              signals.addAll({
                if (pin.clock case final clock?) clock: clk,
                pin.address: port.addr,
                pin.writeData: port.writeData.packed,
                pin.writeEnable.name: pin.writeEnable.drive(port.writeEn),
                if (pin.readEnable case final read?)
                  read.name: read.drive(port.readEn),
                if (pin.enable case final enable?)
                  enable.name: enable.drive(port.readEn | port.writeEn),
                if (pin.writeMask case final mask?)
                  mask.name: mask.drive(port.writeMask!),
              });
              results[pin.readData] = port.readData;
            }
            NamedExternalSram(
                definitionName: definitionName,
                name: name,
                signals: signals,
                results: results,
                parameters: macroParameters);
          }

          for (final (index, read) in readPorts.indexed) {
            final operation = writePorts.length + index;
            final from = [
              for (final (index, chosen) in choices.indexed)
                delay(chosen[operation] & admit) &
                    (pins == null && !model
                        ? physical[index].readValid
                        : Const(1)),
            ];
            final rejected = delay(read.en & overflow);
            read.valid <= rejected | any(from);
            read.data <=
                mux(
                    rejected,
                    Const(LogicValue.filled(dataWidth, LogicValue.x)),
                    select(physical.map((port) => port.readData.packed), from,
                        dataWidth));
          }
        });
  }

  return adapter(model: false)
      .withDistinctWriteAddresses(onViolation: onViolation);
}

void _buildSharedTrueDualPortRamModel(
    Logic clk, Logic reset, List<TrueDualPortMemoryPort<Logic>> physical,
    {required int entryCount,
    required int readLatency,
    required SynchronousRamReadUnderWrite readUnderWrite,
    required int? maskSegmentWidth,
    required String name}) {
  final writes = <DataPortInterface<Logic>>[];
  final reads = <SynchronousReadDataPortInterface<Logic>>[];
  for (final port in physical) {
    final write = maskSegmentWidth == null
        ? DataPortInterface<Logic>.typed(port.writeData, port.addrWidth)
        : (MaskedDataPortInterface<Logic>.typed(port.writeData, port.addrWidth,
            segmentWidth: maskSegmentWidth)
          ..mask.gets(port.writeMask!));
    writes.add(write
      ..en.gets(port.writeEn)
      ..addr.gets(port.addr)
      ..data.gets(port.writeData));
    final read = SynchronousReadDataPortInterface<Logic>.typed(
        port.readData, port.addrWidth)
      ..en.gets(port.readEn)
      ..addr.gets(port.addr);
    reads.add(read);
    port.readData <= read.data;
  }
  final model = SynchronousRamModel(clk, reset, writes, reads,
      entryCount: entryCount,
      readLatency: readLatency,
      readUnderWrite: readUnderWrite,
      name: name);
  SynchronousMemoryBuildScope.publishContents(model.contents);
}
