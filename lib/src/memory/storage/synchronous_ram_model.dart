// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synchronous_ram_model.dart
// Simulation model of a synchronous RAM with a declared contract.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/memory/storage/synchronous_ram_contents.dart';

/// A simulation-only synchronous RAM that follows a declared contract.
///
/// Use this model in place of a RAM whose implementation is supplied by the
/// target flow. It reproduces the behavior a client can observe, so a design
/// that works with the model does not depend on behavior the RAM lacks:
///
/// - Read data and `valid` follow an enabled read by [readLatency] cycles.
/// - A read of an address written in the same cycle follows [readUnderWrite].
///   For [SynchronousRamReadUnderWrite.undefined] the written bits read as X,
///   and for [SynchronousRamReadUnderWrite.noChange] the read data repeats
///   its previous value.
/// - With [SynchronousMemoryResetBehavior.none], bits read as X until they
///   are written, and stored words are kept through reset. With
///   [SynchronousMemoryResetBehavior.clearToZero], reset clears every word.
/// - An enabled read at or above [entryCount] returns X with `valid`
///   asserted, and such a write is ignored.
/// - With an [access] promise, [distinctWriteAddresses] or
///   [reportsUnusedAddresses], a [SynchronousRamAccessChecker] reports each
///   access that breaks a rule. In a cycle that breaks the promise every
///   write is dropped and every read returns X with `valid` asserted, and
///   writes to one word are dropped.
///
/// Words are held in a sparse [MemoryModel], so the configured depth does not
/// affect elaboration. The behavior around it is structural, and therefore
/// identical in Dart simulation and in generated Verilog.
///
/// The model also exports SystemC through [generateSystemC]. Its four-state
/// form reproduces the X values. In a two-state hierarchy, select this
/// module as a behavioral leaf: unknown read data is then reported as an
/// error while `valid` is high.
/// {@category Memory}
class SynchronousRamModel<LogicType extends Logic>
    extends SynchronousMemory<LogicType>
    implements ComponentModel, ComponentModelProvider {
  /// Number of addressable words.
  final int entryCount;

  @override
  final int readLatency;

  /// Whether reset clears stored words or leaves them unchanged.
  final SynchronousMemoryResetBehavior storageReset;

  /// What the client promises about the accesses it enables in one cycle.
  final SynchronousMemoryAccess access;

  /// Whether writes enabled in one cycle must address different words.
  final bool distinctWriteAddresses;

  /// Whether an enabled access at or above [entryCount] is reported.
  final bool reportsUnusedAddresses;

  /// Called with each reported violation in Dart simulation, in place of
  /// the default of [MemoryAccessViolationReporter].
  final void Function(String message)? onViolation;

  /// The checker of the rules above, or null when there are none.
  @protected
  late final SynchronousRamAccessChecker? accessChecker;

  late final MemoryModel<Logic> _storage;

  /// Logical Dart contents, separate from the clocked read state.
  late final SynchronousRamContents contents = RamContentsBuilder.leaf(
      entryCount: entryCount,
      dataWidth: dataWidth,
      reset: storageReset,
      storage: _storage.storage as SparseMemoryStorage);

  @override
  late final SynchronousRamModelDescription description =
      SynchronousRamModelDescription(
          addrWidth: addrWidth,
          dataWidth: dataWidth,
          entryCount: entryCount,
          readLatency: readLatency,
          readUnderWrite: readUnderWrite,
          storageReset: storageReset,
          writeMaskSegmentWidths: [
            for (final port in wrPorts)
              if (port is MaskedDataPortInterface<LogicType>)
                port.segmentWidth
              else
                null,
          ],
          readPortCount: numReads,
          storage: _storage.description);

  @override
  ComponentModel get componentModel => this;

  @override
  String generateSystemC({
    required String className,
    SystemCModelOptions options = const SystemCModelOptions(),
  }) =>
      description.generateSystemC(className: className, options: options);

  /// Creates a model of a RAM with the given contract.
  ///
  /// Only edge-committed writes are modeled, so [writeLatency] must be zero.
  /// [definitionPrefix] starts the generated definition name.
  SynchronousRamModel(
    super.clk,
    super.reset,
    super.writePorts,
    super.readPorts, {
    required this.entryCount,
    this.readLatency = 1,
    int writeLatency = 0,
    super.readUnderWrite = SynchronousRamReadUnderWrite.readFirst,
    this.storageReset = SynchronousMemoryResetBehavior.none,
    this.access = const SynchronousMemoryAccess.unrestricted(),
    this.distinctWriteAddresses = false,
    bool reportUnusedAddresses = false,
    this.onViolation,
    super.name = 'synchronous_ram_model',
    String definitionPrefix = 'SynchronousRamModel',
  })  : reportsUnusedAddresses = reportUnusedAddresses,
        super(
          definitionName: '$definitionPrefix'
              '_WP${writePorts.length}'
              '_RP${readPorts.length}'
              '_D$entryCount'
              '_L$readLatency'
              '_U${readUnderWrite.name}'
              '_S${storageReset.name}'
              '${_maskSuffix(writePorts)}',
        ) {
    if (entryCount < 1 ||
        BigInt.from(entryCount) > (BigInt.one << addrWidth) ||
        readLatency < 1) {
      throw ArgumentError('Entry count must fit the address width, and read '
          'latency must be positive.');
    }
    if (writeLatency != 0) {
      throw ArgumentError.value(writeLatency, 'writeLatency',
          'Only edge-committed writes are modeled.');
    }
    _build();
  }

  static String _maskSuffix(List<DataPortInterface> writePorts) {
    final segments = [
      for (final port in writePorts)
        if (port is MaskedDataPortInterface) '${port.segmentWidth}' else 'n',
    ];
    return segments.every((segment) => segment == 'n')
        ? ''
        : '_M${segments.join('_')}';
  }

  /// One select bit for each data bit written by [port].
  Logic _writtenBits(DataPortInterface<LogicType> port) =>
      port is MaskedDataPortInterface<LogicType>
          ? [
              for (var segment = 0; segment < port.mask.width; segment++)
                port.mask[segment].replicate(port.segmentWidth),
            ].rconcat()
          : Const(LogicValue.filled(dataWidth, LogicValue.one));

  Logic _delay(Logic signal) {
    var delayed = signal;
    for (var stage = 0; stage < readLatency; stage++) {
      delayed = flop(clk, delayed, reset: reset);
    }
    return delayed;
  }

  void _build() {
    // When reset leaves the words alone, each stored word carries one
    // written flag per data bit so that unwritten bits can read as X.
    final tracksWritten = storageReset == SynchronousMemoryResetBehavior.none;
    final storedWidth = tracksWritten ? 2 * dataWidth : dataWidth;
    final allWritten = Const(LogicValue.filled(dataWidth, LogicValue.one));

    accessChecker = SynchronousRamAccessChecker.hasRules(
            addrWidth: addrWidth,
            entryCount: entryCount,
            writePorts: numWrites,
            readPorts: numReads,
            access: access,
            distinctWriteAddresses: distinctWriteAddresses,
            reportUnusedAddresses: reportsUnusedAddresses)
        ? SynchronousRamAccessChecker(clk, reset,
            writes: [
              for (final port in wrPorts) (en: port.en, addr: port.addr)
            ],
            reads: [for (final port in rdPorts) (en: port.en, addr: port.addr)],
            entryCount: entryCount,
            access: access,
            distinctWriteAddresses: distinctWriteAddresses,
            reportUnusedAddresses: reportsUnusedAddresses,
            onViolation: onViolation,
            reportedName: '${name}_violations',
            name: 'access_checker')
        : null;
    // The writes that reach storage.
    final writeEnables = [
      for (final (port, write) in wrPorts.indexed)
        if (accessChecker case final checker?)
          write.en & ~checker.writeBlocked(port)
        else
          write.en,
    ];

    final storageWrites = <DataPortInterface<Logic>>[];
    for (final (port, write) in wrPorts.indexed) {
      final DataPortInterface<Logic> target;
      if (write is MaskedDataPortInterface<LogicType>) {
        final masked = MaskedDataPortInterface<Logic>(storedWidth, addrWidth,
            segmentWidth: tracksWritten ? 1 : write.segmentWidth);
        final written = _writtenBits(write);
        masked.mask <=
            (tracksWritten ? [written, written].concat() : write.mask);
        target = masked;
      } else {
        target = DataPortInterface<Logic>(storedWidth, addrWidth);
      }
      target.en <= writeEnables[port];
      target.addr <= write.addr;
      target.data <=
          (tracksWritten
              ? [allWritten, write.data.packed].concat()
              : write.data.packed);
      storageWrites.add(target);
    }
    final storageReads = [
      for (final read in rdPorts)
        SynchronousReadDataPortInterface<Logic>(storedWidth, addrWidth)
          ..en.gets(read.en)
          ..addr.gets(read.addr),
    ];
    _storage = MemoryModel<Logic>(
      clk,
      reset,
      storageWrites,
      storageReads,
      synchronousEntryCount: entryCount,
      readLatency: readLatency,
      asyncReset: false,
      synchronousReadValidity: true,
      readBeforeWrites:
          readUnderWrite != SynchronousRamReadUnderWrite.writeFirst,
      resetPolicy: tracksWritten
          ? MemoryModelResetPolicy.retain
          : MemoryModelResetPolicy.clear,
      name: '${name}_storage',
    );

    final unknown = Const(LogicValue.filled(dataWidth, LogicValue.x));
    final hasUnusedAddresses =
        BigInt.from(entryCount) < (BigInt.one << addrWidth);
    for (var index = 0; index < rdPorts.length; index++) {
      final read =
          rdPorts[index] as SynchronousReadDataPortInterface<LogicType>;
      final stored = storageReads[index];
      var data = stored.data.getRange(0, dataWidth);
      if (tracksWritten) {
        final written = stored.data.getRange(dataWidth);
        data = (data & written) | (unknown & ~written);
      }

      final collisions = [
        for (final (port, write) in wrPorts.indexed)
          writeEnables[port] & read.en & write.addr.eq(read.addr),
      ];
      if (collisions.isNotEmpty &&
          readUnderWrite == SynchronousRamReadUnderWrite.undefined) {
        final writtenNow = _delay([
          for (var writer = 0; writer < wrPorts.length; writer++)
            collisions[writer].replicate(dataWidth) &
                _writtenBits(wrPorts[writer]),
        ].reduce((left, right) => left | right));
        data = (data & ~writtenNow) | (unknown & writtenNow);
      } else if (collisions.isNotEmpty &&
          readUnderWrite == SynchronousRamReadUnderWrite.noChange) {
        final collided = _delay(collisions.concat().or());
        final previous =
            Logic(name: 'read_${index}_previous', width: dataWidth);
        data = mux(collided, previous, data);
        previous <= flop(clk, data, reset: reset);
      }

      final unreliable = [
        if (hasUnusedAddresses)
          read.addr.gte(Const(entryCount, width: addrWidth)),
        if (accessChecker != null) accessChecker!.corruptReads,
      ];
      if (unreliable.isNotEmpty) {
        data = mux(_delay(read.en & unreliable.reduce((a, b) => a | b)),
            unknown, data);
      }
      read.data <= data;
      read.valid <= stored.valid;
    }
  }
}
