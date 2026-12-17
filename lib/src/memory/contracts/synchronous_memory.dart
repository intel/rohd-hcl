// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synchronous_memory.dart
// Synchronous read-response memory abstractions and flop-backed implementation.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Behavior requested for a read and write of the same address on one edge.
///
/// [undefined] matches the portable synchronous-memory contract used by
/// Chisel's `SyncReadMem`: clients needing a defined bypass or old-data policy
/// must supply it outside the RAM. Other values name the implementation
/// contract required from a target macro or wrapper.
enum SynchronousRamReadUnderWrite {
  /// Returned data is unspecified for a same-address collision.
  undefined,

  /// Return the data stored before the write edge.
  readFirst,

  /// Return the data accepted by the concurrent write.
  writeFirst,

  /// Retain the previous read-port data on a collision.
  noChange
}

/// SystemVerilog parameter spelling for [SynchronousRamReadUnderWrite].
extension SynchronousRamReadUnderWriteParameter
    on SynchronousRamReadUnderWrite {
  /// Returns the SystemVerilog parameter value for this collision policy.
  String get systemVerilogParameter => switch (this) {
        SynchronousRamReadUnderWrite.undefined => 'UNDEFINED',
        SynchronousRamReadUnderWrite.readFirst => 'READ_FIRST',
        SynchronousRamReadUnderWrite.writeFirst => 'WRITE_FIRST',
        SynchronousRamReadUnderWrite.noChange => 'NO_CHANGE',
      };
}

/// A [Memory] with explicit valid signals on all read responses.
///
/// All reads have a positive, fixed [readLatency]. A request presented through
/// a [SynchronousReadDataPortInterface] returns data with `valid` asserted
/// after that latency.
/// {@category Memory}
abstract class SynchronousMemory<LogicType extends Logic>
    extends Memory<LogicType> {
  /// The declared collision behavior for a read and write of one address.
  final SynchronousRamReadUnderWrite readUnderWrite;

  /// Whether read ports are sampled on a clock separate from the write
  /// clock.
  final bool hasSeparateReadClock;

  /// The clock that samples read requests and returns read responses.
  ///
  /// This is the `rd_clk` input with a separate read clock, and the write
  /// clock otherwise.
  @protected
  Logic get readClk => hasSeparateReadClock ? input('rd_clk') : clk;

  /// The reset of the read path, in the [readClk] domain.
  @protected
  Logic get readReset => hasSeparateReadClock ? input('rd_reset') : reset;

  /// Creates a synchronous memory.
  ///
  /// With [readClk] and [readReset], read ports are sampled on that clock,
  /// and `clk` and `reset` serve the write ports. Both must be given
  /// together.
  SynchronousMemory(
    super.clk,
    super.reset,
    super.writePorts,
    List<SynchronousReadDataPortInterface<LogicType>> super.readPorts, {
    required this.readUnderWrite,
    Logic? readClk,
    Logic? readReset,
    super.name = 'synchronous_memory',
    super.reserveName,
    super.reserveDefinitionName,
    super.definitionName,
  }) : hasSeparateReadClock = readClk != null {
    if ((readClk == null) != (readReset == null)) {
      throw ArgumentError(
          'A read clock and a read reset must be given together.');
    }
    if (readClk != null) {
      addInput('rd_clk', readClk);
      addInput('rd_reset', readReset!);
    }
  }
}

/// How a synchronous-memory implementation participates in generated RTL.
enum SynchronousMemoryImplementationKind {
  /// The implementation emits synthesizable storage logic.
  synthesizable,

  /// The implementation is available only to software simulation.
  simulationOnly,

  /// The implementation instantiates a module supplied by the target flow.
  external
}

/// Reset behavior provided or required by synchronous memory storage.
enum SynchronousMemoryResetBehavior {
  /// Reset does not initialize stored words.
  none,

  /// Reset clears every stored word to zero.
  clearToZero
}

/// Resolution required when concurrent ports target one physical bank.
enum SynchronousMemoryBankConflictPolicy {
  /// The binding must provide enough banking or ports to avoid conflicts.
  disallow,

  /// The lowest-numbered conflicting port is serviced.
  lowestPortWins,

  /// Conflicting requests are stalled until a bank is available.
  stall
}

/// Address mapping used to select a physical memory bank.
enum SynchronousMemoryBankMapping {
  /// Use the low address bits as the bank index.
  lowAddressBits,

  /// Use address modulo the bank count as the bank index.
  modulo,

  /// Use the high address bits as the bank index.
  ///
  /// Each bank holds a contiguous address range of a power-of-two number of
  /// rows, so consecutive addresses stay in one bank and only the last bank
  /// can be shorter.
  highAddressBits
}

/// Resolves flat addresses into physical bank and row coordinates.
class SynchronousMemoryBankTopology {
  /// Number of physical banks.
  final int bankCount;

  /// Address-to-bank mapping.
  final SynchronousMemoryBankMapping mapping;

  /// Number of addressable entries, when known.
  ///
  /// [SynchronousMemoryBankMapping.highAddressBits] and the bank geometry
  /// require it.
  final int? entryCount;

  /// Creates a bank topology.
  const SynchronousMemoryBankTopology({
    required this.bankCount,
    required this.mapping,
    this.entryCount,
  })  : assert(bankCount > 0, 'Bank count must be positive.'),
        assert(
            mapping != SynchronousMemoryBankMapping.highAddressBits ||
                entryCount != null,
            'A high-address-bit mapping requires the entry count.');

  /// Row-address bits of a bank under
  /// [SynchronousMemoryBankMapping.highAddressBits].
  ///
  /// A bank holds two to this power rows, the smallest power of two that
  /// lets [bankCount] banks cover [entryCount] entries.
  static int highAddressRowBits(
          {required int entryCount, required int bankCount}) =>
      ((entryCount + bankCount - 1) ~/ bankCount - 1).bitLength;

  int get _rowBits =>
      highAddressRowBits(entryCount: _entryCount, bankCount: bankCount);

  int get _entryCount =>
      entryCount ??
      (throw StateError('This bank topology has no entry count.'));

  /// Throws unless every bank holds at least one entry and the mapping
  /// supports [bankCount].
  void validate() {
    if (_entryCount < 1 || bankCount < 1 || bankCount > _entryCount) {
      throw ArgumentError(
          'Entry and bank counts must be positive, with banks at most '
          'entries.');
    }
    if (mapping == SynchronousMemoryBankMapping.lowAddressBits &&
        (bankCount & (bankCount - 1)) != 0) {
      throw ArgumentError('Bank count must be a power of two for low-bit '
          'address mapping.');
    }
    if (bankEntryCount(bankCount - 1) < 1) {
      throw ArgumentError('$bankCount banks of ${1 << _rowBits} rows leave '
          'the last bank without any of $_entryCount entries.');
    }
  }

  /// Number of rows in [bank].
  int bankEntryCount(int bank) {
    if (bank < 0 || bank >= bankCount) {
      throw RangeError.range(bank, 0, bankCount - 1, 'bank');
    }
    if (mapping == SynchronousMemoryBankMapping.highAddressBits) {
      final rows = 1 << _rowBits;
      final remaining = _entryCount - bank * rows;
      return remaining > rows ? rows : remaining;
    }
    return _entryCount ~/ bankCount + (bank < _entryCount % bankCount ? 1 : 0);
  }

  /// Address width that reaches every row of the deepest bank.
  int get rowAddressWidth {
    final bits = (bankEntryCount(0) - 1).bitLength;
    return bits == 0 ? 1 : bits;
  }

  /// Returns the physical bank selected by [address].
  int bankForAddress(int address) {
    if (address < 0) {
      throw RangeError.value(address, 'address');
    }
    return switch (mapping) {
      SynchronousMemoryBankMapping.lowAddressBits =>
        _lowBitsBank(address, bankCount),
      SynchronousMemoryBankMapping.modulo => address % bankCount,
      SynchronousMemoryBankMapping.highAddressBits => address >> _rowBits,
    };
  }

  /// Returns the bank-local row for [address].
  int rowForAddress(int address) => switch (mapping) {
        SynchronousMemoryBankMapping.lowAddressBits => address ~/ bankCount,
        SynchronousMemoryBankMapping.modulo => address ~/ bankCount,
        SynchronousMemoryBankMapping.highAddressBits =>
          address & ((1 << _rowBits) - 1),
      };

  static int _lowBitsBank(int address, int bankCount) {
    if ((bankCount & (bankCount - 1)) != 0) {
      return address % bankCount;
    }
    return address & (bankCount - 1);
  }
}

/// Resolves one cycle of banked requests according to a declared policy.
class SynchronousMemoryBankConflictResolver {
  /// Topology used to classify each request.
  final SynchronousMemoryBankTopology topology;

  /// Conflict policy applied to the request ports.
  final SynchronousMemoryBankConflictPolicy policy;

  /// Creates a bank-conflict resolver.
  const SynchronousMemoryBankConflictResolver({
    required this.topology,
    required this.policy,
  });

  /// Returns one admission bit per request port.
  ///
  /// For [SynchronousMemoryBankConflictPolicy.disallow], conflicting requests
  /// are rejected. For [SynchronousMemoryBankConflictPolicy.lowestPortWins],
  /// the first request to each bank is admitted. For
  /// [SynchronousMemoryBankConflictPolicy.stall], the complete cycle is
  /// rejected when any bank conflicts.
  List<bool> resolve(List<int> addresses) {
    final admitted = List<bool>.filled(addresses.length, true);
    final owners = <int, int>{};
    for (var port = 0; port < addresses.length; port++) {
      final bank = topology.bankForAddress(addresses[port]);
      final owner = owners[bank];
      if (owner == null) {
        owners[bank] = port;
        continue;
      }
      switch (policy) {
        case SynchronousMemoryBankConflictPolicy.disallow:
          admitted[owner] = false;
          admitted[port] = false;
        case SynchronousMemoryBankConflictPolicy.lowestPortWins:
          admitted[port] = false;
        case SynchronousMemoryBankConflictPolicy.stall:
          return List<bool>.filled(addresses.length, false);
      }
    }
    return admitted;
  }
}

/// A validated one-cycle routing and admission plan for a banked memory.
class SynchronousMemoryBankedRequestPlan {
  /// Bank selected for each request.
  final List<int> banks;

  /// Bank-local row selected for each request.
  final List<int> rows;

  /// Whether each request is admitted this cycle.
  final List<bool> admitted;

  /// Builds a routing plan for [addresses].
  factory SynchronousMemoryBankedRequestPlan({
    required SynchronousMemoryBankTopology topology,
    required SynchronousMemoryBankConflictPolicy policy,
    required List<int> addresses,
  }) {
    final resolver = SynchronousMemoryBankConflictResolver(
      topology: topology,
      policy: policy,
    );
    return SynchronousMemoryBankedRequestPlan._(
      banks: List.unmodifiable(
        addresses.map(topology.bankForAddress),
      ),
      rows: List.unmodifiable(
        addresses.map(topology.rowForAddress),
      ),
      admitted: List.unmodifiable(resolver.resolve(addresses)),
    );
  }

  const SynchronousMemoryBankedRequestPlan._({
    required this.banks,
    required this.rows,
    required this.admitted,
  });
}

/// What a client promises about the accesses it enables in one cycle.
///
/// An implementation with fewer independent ports than the client has
/// accepts a request only when this promise keeps the client within its
/// limits. An implementation that relies on the promise reports an access
/// that breaks it; see `MemoryAccessViolationReporter`.
@immutable
class SynchronousMemoryAccess {
  /// Most reads enabled in one cycle, or null for every read port.
  final int? maximumReads;

  /// Most writes enabled in one cycle, or null for every write port.
  final int? maximumWrites;

  /// Most reads and writes enabled in one cycle, or null for every port.
  final int? maximumAccesses;

  /// Number of banks that same-cycle accesses keep apart, or null.
  final int? distinctBankCount;

  /// Address-to-bank mapping that [distinctBankCount] refers to.
  final SynchronousMemoryBankMapping distinctBankMapping;

  /// Whether a read and a write in one cycle also address different banks.
  final bool distinctAcrossReadsAndWrites;

  /// Any port may be enabled in any cycle, at any address.
  const SynchronousMemoryAccess.unrestricted()
      : maximumReads = null,
        maximumWrites = null,
        maximumAccesses = null,
        distinctBankCount = null,
        distinctBankMapping = SynchronousMemoryBankMapping.lowAddressBits,
        distinctAcrossReadsAndWrites = false;

  /// At most the given numbers of [reads], [writes] and total [accesses]
  /// are enabled in one cycle.
  const SynchronousMemoryAccess.atMost({int? reads, int? writes, int? accesses})
      : assert((reads ?? 0) >= 0 && (writes ?? 0) >= 0 && (accesses ?? 0) >= 0,
            'Access limits cannot be negative.'),
        maximumReads = reads,
        maximumWrites = writes,
        maximumAccesses = accesses,
        distinctBankCount = null,
        distinctBankMapping = SynchronousMemoryBankMapping.lowAddressBits,
        distinctAcrossReadsAndWrites = false;

  /// At most one read or write is enabled in one cycle.
  const SynchronousMemoryAccess.exclusive() : this.atMost(accesses: 1);

  /// No two writes and no two reads enabled in one cycle address the same
  /// of [bankCount] banks under [mapping].
  ///
  /// With [acrossReadsAndWrites], a read and a write enabled in one cycle
  /// also address different banks, as a bank with one shared port requires.
  const SynchronousMemoryAccess.distinctBanks(
    int bankCount, {
    SynchronousMemoryBankMapping mapping =
        SynchronousMemoryBankMapping.lowAddressBits,
    bool acrossReadsAndWrites = false,
  })  : assert(bankCount > 0, 'Bank count must be positive.'),
        maximumReads = null,
        maximumWrites = null,
        maximumAccesses = null,
        distinctBankCount = bankCount,
        distinctBankMapping = mapping,
        distinctAcrossReadsAndWrites = acrossReadsAndWrites;

  const SynchronousMemoryAccess._limits(
      this.maximumReads, this.maximumWrites, this.maximumAccesses)
      : distinctBankCount = null,
        distinctBankMapping = SynchronousMemoryBankMapping.lowAddressBits,
        distinctAcrossReadsAndWrites = false;

  /// The limits of this promise without its bank guarantee.
  ///
  /// A mapping that changes addresses passes this to the memory below.
  SynchronousMemoryAccess get limitsOnly => distinctBankCount == null
      ? this
      : SynchronousMemoryAccess._limits(
          maximumReads, maximumWrites, maximumAccesses);

  /// Most reads, writes and total accesses a client with this promise can
  /// enable in one cycle on the given numbers of ports.
  ({int reads, int writes, int accesses}) demand(
      {required int readPorts, required int writePorts}) {
    int least(int ports, int? limit) =>
        limit == null || limit > ports ? ports : limit;
    final accesses = least(readPorts + writePorts, maximumAccesses);
    final reads = least(least(readPorts, maximumReads), accesses);
    final writes = least(least(writePorts, maximumWrites), accesses);
    return (
      reads: reads,
      writes: writes,
      accesses: least(reads + writes, accesses),
    );
  }

  /// A sentence describing this promise, or null when unrestricted.
  String? get description {
    final limits = [
      if (maximumReads != null) '$maximumReads read(s)',
      if (maximumWrites != null) '$maximumWrites write(s)',
      if (maximumAccesses != null) '$maximumAccesses access(es) in total',
    ];
    final banks = distinctBankCount == null
        ? null
        : 'no two ${distinctAcrossReadsAndWrites ? 'accesses' : 'writes '
                'and no two reads'} in one cycle address the same of '
            '$distinctBankCount ${distinctBankMapping.name} bank(s)';
    if (limits.isEmpty && banks == null) {
      return null;
    }
    return [
      if (limits.isNotEmpty) 'at most ${limits.join(', ')} per cycle',
      if (banks != null) banks,
    ].join(', and ');
  }

  @override
  bool operator ==(Object other) =>
      other is SynchronousMemoryAccess &&
      maximumReads == other.maximumReads &&
      maximumWrites == other.maximumWrites &&
      maximumAccesses == other.maximumAccesses &&
      distinctBankCount == other.distinctBankCount &&
      distinctBankMapping == other.distinctBankMapping &&
      distinctAcrossReadsAndWrites == other.distinctAcrossReadsAndWrites;

  @override
  int get hashCode => Object.hash(maximumReads, maximumWrites, maximumAccesses,
      distinctBankCount, distinctBankMapping, distinctAcrossReadsAndWrites);

  @override
  String toString() =>
      'SynchronousMemoryAccess(${description ?? 'unrestricted'})';
}

/// The request whose hardware is currently being built.
///
/// A builder runs inside the binding that resolved its request. A mapping
/// functor reads the client's [SynchronousMemoryAccess] here and passes the
/// applicable part to the memory it builds on.
final class SynchronousMemoryBuildScope {
  static final Object _zoneKey = Object();

  SynchronousMemoryBuildScope._(this._request, this._readClk, this._readReset);

  final SynchronousMemoryRequest _request;
  final Logic? _readClk;
  final Logic? _readReset;
  SynchronousRamContents? _contents;

  static SynchronousMemoryBuildScope? get _current =>
      Zone.current[_zoneKey] as SynchronousMemoryBuildScope?;

  /// The innermost request being instantiated, or null outside a build.
  static SynchronousMemoryRequest? get request => _current?._request;

  /// The access promise of [request], or unrestricted outside a build.
  static SynchronousMemoryAccess get access =>
      request?.access ?? const SynchronousMemoryAccess.unrestricted();

  /// The clock that samples the read ports of the memory being built, or
  /// null when they use the write clock.
  ///
  /// A builder that declares
  /// [SynchronousMemoryCapabilities.supportsSeparateReadClock] clocks its
  /// read path with this and resets it with [readReset].
  static Logic? get readClock => _current?._readClk;

  /// The reset of the read-clock domain, or null without a [readClock].
  static Logic? get readReset => _current?._readReset;

  /// Publishes an optional logical backdoor for this build, not its parent.
  static void publishContents(SynchronousRamContents? contents) {
    final scope = _current;
    if (scope == null || contents == null) {
      return;
    }
    if (scope._contents != null) {
      throw StateError('A memory build may publish only one contents handle.');
    }
    scope._contents = contents;
  }

  static SynchronousRamContents? _run(
      SynchronousMemoryRequest request, void Function() build,
      {Logic? readClk, Logic? readReset}) {
    final scope = SynchronousMemoryBuildScope._(request, readClk, readReset);
    runZoned(build, zoneValues: {_zoneKey: scope});
    return scope._contents;
  }
}

/// An immutable requested synchronous-memory shape and timing contract.
class SynchronousMemoryRequest {
  /// Width of one stored word.
  final int dataWidth;

  /// Width of each memory address.
  final int addrWidth;

  /// Number of addressable words.
  final int entryCount;

  /// Number of independent write ports.
  final int writePortCount;

  /// Number of independent read ports.
  final int readPortCount;

  /// One entry per write port indicating whether it carries a write mask.
  final List<bool> maskedWritePorts;

  /// Requested enabled-read to response-valid latency.
  final int readLatency;

  /// Requested write sampling-edge to commit latency.
  final int writeLatency;

  /// Required same-address read/write behavior.
  final SynchronousRamReadUnderWrite readUnderWrite;

  /// Minimum reset behavior required by the controller.
  final SynchronousMemoryResetBehavior requiredResetBehavior;

  /// How partial writes are applied when the stored word is protected.
  final ProtectedPartialWritePolicy protectedPartialWritePolicy;

  /// Required behavior for concurrent requests targeting one bank.
  final SynchronousMemoryBankConflictPolicy bankConflictPolicy;

  /// Number of physical banks required by the request.
  final int bankCount;

  /// Address-to-bank mapping required by the request.
  final SynchronousMemoryBankMapping bankMapping;

  /// What the client promises about its accesses in one cycle.
  final SynchronousMemoryAccess access;

  /// Whether read ports are sampled on a clock separate from the write
  /// clock.
  ///
  /// A read and a write of one word from different clocks cannot be
  /// ordered, so such a request must ask for
  /// [SynchronousRamReadUnderWrite.undefined], and its [access] promise
  /// cannot relate reads to writes.
  final bool separateReadClock;

  /// Data bits per mask bit of each write port, with null for an unmasked
  /// port, or null when the widths are not known until ports are bound.
  final List<int?>? maskSegmentWidths;

  /// Creates a synchronous-memory request.
  SynchronousMemoryRequest(
      {required this.dataWidth,
      required this.addrWidth,
      required this.entryCount,
      required this.writePortCount,
      required this.readPortCount,
      required List<bool> maskedWritePorts,
      required this.readLatency,
      required this.readUnderWrite,
      this.writeLatency = 0,
      this.requiredResetBehavior = SynchronousMemoryResetBehavior.none,
      this.protectedPartialWritePolicy = ProtectedPartialWritePolicy.none,
      this.bankConflictPolicy = SynchronousMemoryBankConflictPolicy.disallow,
      this.bankCount = 1,
      this.bankMapping = SynchronousMemoryBankMapping.lowAddressBits,
      this.access = const SynchronousMemoryAccess.unrestricted(),
      this.separateReadClock = false,
      List<int?>? maskSegmentWidths})
      : maskedWritePorts = List.unmodifiable(maskedWritePorts),
        maskSegmentWidths = maskSegmentWidths == null
            ? null
            : List.unmodifiable(maskSegmentWidths) {
    if (dataWidth < 1 || addrWidth < 1 || entryCount < 1) {
      throw ArgumentError(
          'Memory width, address width, and entry count must be '
          'positive.');
    }
    if (bankCount < 1) {
      throw ArgumentError.value(bankCount, 'bankCount', 'Must be positive.');
    }
    if (writePortCount < 0 ||
        readPortCount < 0 ||
        writePortCount + readPortCount == 0) {
      throw ArgumentError('A memory request requires at least one port.');
    }
    if (this.maskedWritePorts.length != writePortCount) {
      throw ArgumentError('maskedWritePorts must describe every write port.');
    }
    final segments = this.maskSegmentWidths;
    if (segments != null &&
        (segments.length != writePortCount ||
            segments.indexed.any((entry) =>
                (entry.$2 != null) != this.maskedWritePorts[entry.$1] ||
                (entry.$2 != null &&
                    (entry.$2! < 1 || dataWidth % entry.$2! != 0))))) {
      throw ArgumentError('maskSegmentWidths must give a width that divides '
          'the data width for each masked write port, and null otherwise.');
    }
    if (readLatency < 1 || writeLatency < 0) {
      throw ArgumentError('Read latency must be positive and write latency '
          'must not be negative.');
    }
    if ((BigInt.one << addrWidth) < BigInt.from(entryCount)) {
      throw ArgumentError(
          'Address width $addrWidth cannot represent entry count '
          '$entryCount.');
    }
    if (protectedPartialWritePolicy != ProtectedPartialWritePolicy.none &&
        !maskedWritePorts.contains(true)) {
      throw ArgumentError(
          'A protected partial-write policy requires a masked write port.');
    }
    if (separateReadClock) {
      if (readUnderWrite != SynchronousRamReadUnderWrite.undefined) {
        throw ArgumentError.value(
            readUnderWrite,
            'readUnderWrite',
            'A read and a write of one word from separate clocks are not '
                'ordered; request SynchronousRamReadUnderWrite.undefined.');
      }
      if (access.maximumAccesses != null ||
          access.distinctAcrossReadsAndWrites) {
        throw ArgumentError.value(access, 'access',
            'A promise cannot relate reads to writes on a separate clock.');
      }
    }
  }

  /// Creates a request from concrete memory ports.
  factory SynchronousMemoryRequest.fromPorts(
      {required List<DataPortInterface> writePorts,
      required List<SynchronousReadDataPortInterface> readPorts,
      required int entryCount,
      required int readLatency,
      required SynchronousRamReadUnderWrite readUnderWrite,
      int writeLatency = 0,
      SynchronousMemoryResetBehavior requiredResetBehavior =
          SynchronousMemoryResetBehavior.none,
      SynchronousMemoryBankConflictPolicy bankConflictPolicy =
          SynchronousMemoryBankConflictPolicy.disallow,
      int bankCount = 1,
      SynchronousMemoryBankMapping bankMapping =
          SynchronousMemoryBankMapping.lowAddressBits,
      ProtectedPartialWritePolicy protectedPartialWritePolicy =
          ProtectedPartialWritePolicy.none,
      SynchronousMemoryAccess access =
          const SynchronousMemoryAccess.unrestricted(),
      bool separateReadClock = false}) {
    final allPorts = <DataPortInterface>[...writePorts, ...readPorts];
    if (allPorts.isEmpty) {
      throw ArgumentError('A memory request requires at least one port.');
    }
    final dataWidth = allPorts.first.dataWidth;
    final addrWidth = allPorts.first.addrWidth;
    if (allPorts.any(
        (port) => port.dataWidth != dataWidth || port.addrWidth != addrWidth)) {
      throw ArgumentError('All memory ports must have matching shapes.');
    }
    return SynchronousMemoryRequest(
        dataWidth: dataWidth,
        addrWidth: addrWidth,
        entryCount: entryCount,
        writePortCount: writePorts.length,
        readPortCount: readPorts.length,
        maskedWritePorts: [
          for (final port in writePorts) port is MaskedDataPortInterface
        ],
        readLatency: readLatency,
        writeLatency: writeLatency,
        readUnderWrite: readUnderWrite,
        requiredResetBehavior: requiredResetBehavior,
        bankConflictPolicy: bankConflictPolicy,
        bankCount: bankCount,
        bankMapping: bankMapping,
        protectedPartialWritePolicy: protectedPartialWritePolicy,
        access: access,
        separateReadClock: separateReadClock,
        maskSegmentWidths: [
          for (final port in writePorts)
            if (port is MaskedDataPortInterface) port.segmentWidth else null,
        ]);
  }

  bool _hasSameShape(SynchronousMemoryRequest other) =>
      dataWidth == other.dataWidth &&
      addrWidth == other.addrWidth &&
      entryCount == other.entryCount &&
      writePortCount == other.writePortCount &&
      readPortCount == other.readPortCount &&
      _sameElements(maskedWritePorts, other.maskedWritePorts) &&
      protectedPartialWritePolicy == other.protectedPartialWritePolicy &&
      bankConflictPolicy == other.bankConflictPolicy &&
      bankCount == other.bankCount &&
      bankMapping == other.bankMapping &&
      access == other.access &&
      separateReadClock == other.separateReadClock &&
      (maskSegmentWidths == null ||
          other.maskSegmentWidths == null ||
          _sameElements(maskSegmentWidths!, other.maskSegmentWidths!));

  static bool _sameElements(List<Object?> left, List<Object?> right) {
    if (left.length != right.length) {
      return false;
    }
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) {
        return false;
      }
    }
    return true;
  }
}

/// Static capabilities advertised by a synchronous-memory implementation.
class SynchronousMemoryCapabilities {
  /// Fewest write ports accepted by the implementation.
  final int minimumWritePorts;

  /// Most write ports accepted, or `null` when unbounded.
  final int? maximumWritePorts;

  /// Fewest read ports accepted by the implementation.
  final int minimumReadPorts;

  /// Most read ports accepted, or `null` when unbounded.
  final int? maximumReadPorts;

  /// Whether masked write ports are accepted.
  final bool supportsMaskedWrites;

  /// Data bits per mask bit that a masked write must use, or `null` when
  /// any segment width that divides the word is accepted.
  final int? maskSegmentWidth;

  /// Smallest supported memory entry count.
  final int minimumEntryCount;

  /// Largest supported memory entry count, or `null` when unbounded.
  final int? maximumEntryCount;

  /// Smallest supported word width.
  final int minimumDataWidth;

  /// Largest supported word width, or `null` when unbounded.
  final int? maximumDataWidth;

  /// Smallest supported read-response latency.
  final int minimumReadLatency;

  /// Largest supported read-response latency, or `null` when unbounded.
  final int? maximumReadLatency;

  /// Sampling-edge to commit latency provided for writes.
  final int writeLatency;

  /// Supported same-address collision policies.
  final Set<SynchronousRamReadUnderWrite> supportedReadUnderWrite;

  /// Reset behavior provided by the implementation.
  final SynchronousMemoryResetBehavior resetBehavior;

  /// Supported bank-conflict policies.
  final Set<SynchronousMemoryBankConflictPolicy> supportedBankConflictPolicies;

  /// Smallest supported bank count.
  final int minimumBankCount;

  /// Largest supported bank count, or `null` when unbounded.
  final int? maximumBankCount;

  /// Supported address-to-bank mappings.
  final Set<SynchronousMemoryBankMapping> supportedBankMappings;

  /// How the implementation participates in generated RTL.
  final SynchronousMemoryImplementationKind implementationKind;

  /// Snapshot and restore behavior provided outside the storage data ports.
  final StateTransactionCapabilities stateTransactions;

  /// Most reads served in one cycle, or `null` for every read port.
  final int? maximumConcurrentReads;

  /// Most writes served in one cycle, or `null` for every write port.
  final int? maximumConcurrentWrites;

  /// Most reads and writes served in one cycle, or `null` for every port.
  ///
  /// A memory whose read and write ports share one physical port sets this
  /// to one. A request is then accepted only when its
  /// [SynchronousMemoryAccess] promises to stay within the limit.
  final int? maximumConcurrentAccesses;

  /// Whether writes enabled in one cycle must address different words.
  ///
  /// An implementation that sets this drops and reports simultaneous
  /// writes to one word, even when their masks are disjoint.
  final bool distinctWriteAddresses;

  /// Whether read ports can be sampled on a clock separate from the write
  /// clock.
  final bool supportsSeparateReadClock;

  /// Creates an implementation capability declaration.
  factory SynchronousMemoryCapabilities(
          {required bool supportsMaskedWrites,
          required Set<SynchronousRamReadUnderWrite> supportedReadUnderWrite,
          required SynchronousMemoryResetBehavior resetBehavior,
          required SynchronousMemoryImplementationKind implementationKind,
          Set<SynchronousMemoryBankConflictPolicy>
              supportedBankConflictPolicies = const {
            SynchronousMemoryBankConflictPolicy.disallow
          },
          int minimumBankCount = 1,
          int? maximumBankCount = 1,
          Set<SynchronousMemoryBankMapping> supportedBankMappings = const {
            SynchronousMemoryBankMapping.lowAddressBits
          },
          int? maximumConcurrentReads,
          int? maximumConcurrentWrites,
          int? maximumConcurrentAccesses,
          bool distinctWriteAddresses = false,
          bool supportsSeparateReadClock = false,
          int? maskSegmentWidth,
          int minimumWritePorts = 0,
          int? maximumWritePorts,
          int minimumReadPorts = 0,
          int? maximumReadPorts,
          int minimumEntryCount = 1,
          int? maximumEntryCount,
          int minimumDataWidth = 1,
          int? maximumDataWidth,
          int minimumReadLatency = 1,
          int? maximumReadLatency,
          int writeLatency = 0,
          StateTransactionCapabilities stateTransactions =
              StateTransactionCapabilities.unsupported}) =>
      SynchronousMemoryCapabilities.immutable(
          minimumWritePorts: minimumWritePorts,
          maximumWritePorts: maximumWritePorts,
          minimumReadPorts: minimumReadPorts,
          maximumReadPorts: maximumReadPorts,
          supportsMaskedWrites: supportsMaskedWrites,
          minimumEntryCount: minimumEntryCount,
          maximumEntryCount: maximumEntryCount,
          minimumDataWidth: minimumDataWidth,
          maximumDataWidth: maximumDataWidth,
          minimumReadLatency: minimumReadLatency,
          maximumReadLatency: maximumReadLatency,
          writeLatency: writeLatency,
          supportedReadUnderWrite: Set.unmodifiable(supportedReadUnderWrite),
          resetBehavior: resetBehavior,
          supportedBankConflictPolicies:
              Set.unmodifiable(supportedBankConflictPolicies),
          minimumBankCount: minimumBankCount,
          maximumBankCount: maximumBankCount,
          supportedBankMappings: Set.unmodifiable(supportedBankMappings),
          maximumConcurrentReads: maximumConcurrentReads,
          maximumConcurrentWrites: maximumConcurrentWrites,
          maximumConcurrentAccesses: maximumConcurrentAccesses,
          distinctWriteAddresses: distinctWriteAddresses,
          supportsSeparateReadClock: supportsSeparateReadClock,
          maskSegmentWidth: maskSegmentWidth,
          implementationKind: implementationKind,
          stateTransactions: stateTransactions);

  /// Creates capabilities from values already known to be immutable.
  ///
  /// An implementation serves one bank unless it declares otherwise; pass a
  /// null `maximumBankCount` for an unbounded count.
  const SynchronousMemoryCapabilities.immutable(
      {required this.supportsMaskedWrites,
      required this.supportedReadUnderWrite,
      required this.resetBehavior,
      required this.implementationKind,
      this.supportedBankConflictPolicies = const {
        SynchronousMemoryBankConflictPolicy.disallow
      },
      this.minimumBankCount = 1,
      this.maximumBankCount = 1,
      this.supportedBankMappings = const {
        SynchronousMemoryBankMapping.lowAddressBits
      },
      this.maximumConcurrentReads,
      this.maximumConcurrentWrites,
      this.maximumConcurrentAccesses,
      this.distinctWriteAddresses = false,
      this.supportsSeparateReadClock = false,
      this.maskSegmentWidth,
      this.stateTransactions = StateTransactionCapabilities.unsupported,
      this.minimumWritePorts = 0,
      this.maximumWritePorts,
      this.minimumReadPorts = 0,
      this.maximumReadPorts,
      this.minimumEntryCount = 1,
      this.maximumEntryCount,
      this.minimumDataWidth = 1,
      this.maximumDataWidth,
      this.minimumReadLatency = 1,
      this.maximumReadLatency,
      this.writeLatency = 0});

  /// These capabilities with a different [implementationKind].
  ///
  /// A simulation model of an implementation advertises the same limits, so
  /// both accept and refuse the same requests.
  SynchronousMemoryCapabilities withImplementationKind(
          SynchronousMemoryImplementationKind kind) =>
      _copy(implementationKind: kind);

  /// These capabilities with [distinctWriteAddresses] set.
  SynchronousMemoryCapabilities withDistinctWriteAddresses() =>
      _copy(distinctWriteAddresses: true);

  SynchronousMemoryCapabilities _copy(
          {SynchronousMemoryImplementationKind? implementationKind,
          bool? distinctWriteAddresses}) =>
      SynchronousMemoryCapabilities.immutable(
          minimumWritePorts: minimumWritePorts,
          maximumWritePorts: maximumWritePorts,
          minimumReadPorts: minimumReadPorts,
          maximumReadPorts: maximumReadPorts,
          supportsMaskedWrites: supportsMaskedWrites,
          minimumEntryCount: minimumEntryCount,
          maximumEntryCount: maximumEntryCount,
          minimumDataWidth: minimumDataWidth,
          maximumDataWidth: maximumDataWidth,
          minimumReadLatency: minimumReadLatency,
          maximumReadLatency: maximumReadLatency,
          writeLatency: writeLatency,
          supportedReadUnderWrite: supportedReadUnderWrite,
          resetBehavior: resetBehavior,
          supportedBankConflictPolicies: supportedBankConflictPolicies,
          minimumBankCount: minimumBankCount,
          maximumBankCount: maximumBankCount,
          supportedBankMappings: supportedBankMappings,
          maximumConcurrentReads: maximumConcurrentReads,
          maximumConcurrentWrites: maximumConcurrentWrites,
          maximumConcurrentAccesses: maximumConcurrentAccesses,
          distinctWriteAddresses:
              distinctWriteAddresses ?? this.distinctWriteAddresses,
          supportsSeparateReadClock: supportsSeparateReadClock,
          maskSegmentWidth: maskSegmentWidth,
          implementationKind: implementationKind ?? this.implementationKind,
          stateTransactions: stateTransactions);

  /// Whether [request] can be implemented as requested.
  bool supports(SynchronousMemoryRequest request) =>
      incompatibilityReason(request) == null;

  /// Why [request] is unsupported, or `null` when it is supported.
  String? incompatibilityReason(SynchronousMemoryRequest request) {
    _validateDeclaration();
    if (request.writePortCount < minimumWritePorts ||
        maximumWritePorts != null &&
            request.writePortCount > maximumWritePorts!) {
      return 'requires ${request.writePortCount} write ports; supported range '
          'is $minimumWritePorts..${maximumWritePorts ?? 'unbounded'}';
    }
    if (request.readPortCount < minimumReadPorts ||
        maximumReadPorts != null && request.readPortCount > maximumReadPorts!) {
      return 'requires ${request.readPortCount} read ports; supported range '
          'is $minimumReadPorts..${maximumReadPorts ?? 'unbounded'}';
    }
    if (!supportsMaskedWrites && request.maskedWritePorts.contains(true)) {
      return 'requires masked writes';
    }
    final required = maskSegmentWidth;
    final segments = request.maskSegmentWidths;
    if (required != null && segments != null) {
      for (final segment in segments) {
        if (segment != null && segment != required) {
          return 'requires $segment-bit mask segments; the implementation '
              'uses $required-bit segments';
        }
      }
    }
    if (request.entryCount < minimumEntryCount ||
        maximumEntryCount != null && request.entryCount > maximumEntryCount!) {
      return 'requires entry count ${request.entryCount}; supported range is '
          '$minimumEntryCount..${maximumEntryCount ?? 'unbounded'}';
    }
    if (request.dataWidth < minimumDataWidth ||
        maximumDataWidth != null && request.dataWidth > maximumDataWidth!) {
      return 'requires data width ${request.dataWidth}; supported range is '
          '$minimumDataWidth..${maximumDataWidth ?? 'unbounded'}';
    }
    if (request.readLatency < minimumReadLatency ||
        maximumReadLatency != null &&
            request.readLatency > maximumReadLatency!) {
      return 'requires read latency ${request.readLatency}; supported range '
          'is $minimumReadLatency..${maximumReadLatency ?? 'unbounded'}';
    }
    if (request.writeLatency != writeLatency) {
      return 'requires write latency ${request.writeLatency}; implementation '
          'provides $writeLatency';
    }
    if (!supportedReadUnderWrite.contains(request.readUnderWrite)) {
      return 'does not support ${request.readUnderWrite.name} read-under-write';
    }
    if (!supportedBankConflictPolicies.contains(request.bankConflictPolicy)) {
      return 'does not support ${request.bankConflictPolicy.name} '
          'bank conflicts';
    }
    if (request.bankCount < minimumBankCount ||
        maximumBankCount != null && request.bankCount > maximumBankCount!) {
      return 'requires ${request.bankCount} banks; supported range is '
          '$minimumBankCount..${maximumBankCount ?? 'unbounded'}';
    }
    if (!supportedBankMappings.contains(request.bankMapping)) {
      return 'does not support ${request.bankMapping.name} bank mapping';
    }
    if (request.requiredResetBehavior ==
            SynchronousMemoryResetBehavior.clearToZero &&
        resetBehavior != SynchronousMemoryResetBehavior.clearToZero) {
      return 'does not clear storage to zero on reset';
    }
    if (request.separateReadClock && !supportsSeparateReadClock) {
      return 'does not support a separate read clock';
    }
    final demand = request.access.demand(
        readPorts: request.readPortCount, writePorts: request.writePortCount);
    for (final (kind, needed, limit) in [
      ('reads', demand.reads, maximumConcurrentReads),
      ('writes', demand.writes, maximumConcurrentWrites),
      ('accesses', demand.accesses, maximumConcurrentAccesses),
    ]) {
      if (limit != null && needed > limit) {
        return 'serves $limit $kind in one cycle, and the request may enable '
            '$needed; promise fewer with the request access';
      }
    }
    return null;
  }

  void _validateDeclaration() {
    if (minimumWritePorts < 0 ||
        maximumWritePorts != null && maximumWritePorts! < minimumWritePorts ||
        minimumReadPorts < 0 ||
        maximumReadPorts != null && maximumReadPorts! < minimumReadPorts ||
        minimumEntryCount < 1 ||
        maximumEntryCount != null && maximumEntryCount! < minimumEntryCount ||
        minimumDataWidth < 1 ||
        maximumDataWidth != null && maximumDataWidth! < minimumDataWidth ||
        minimumReadLatency < 1 ||
        maximumReadLatency != null &&
            maximumReadLatency! < minimumReadLatency ||
        writeLatency < 0 ||
        supportedReadUnderWrite.isEmpty ||
        supportedBankConflictPolicies.isEmpty ||
        minimumBankCount < 1 ||
        maximumBankCount != null && maximumBankCount! < minimumBankCount ||
        supportedBankMappings.isEmpty ||
        (maximumConcurrentReads ?? 0) < 0 ||
        (maximumConcurrentWrites ?? 0) < 0 ||
        (maximumConcurrentAccesses ?? 1) < 1 ||
        (maskSegmentWidth ?? 1) < 1) {
      throw StateError('Invalid synchronous-memory capability declaration.');
    }
  }
}

/// Timing and behavior actually selected for one memory binding.
class SynchronousMemoryContract {
  /// Effective enabled-read to response-valid latency.
  final int readLatency;

  /// Effective write sampling-edge to commit latency.
  final int writeLatency;

  /// Effective same-address collision behavior.
  final SynchronousRamReadUnderWrite readUnderWrite;

  /// Effective bank-conflict behavior.
  final SynchronousMemoryBankConflictPolicy bankConflictPolicy;

  /// Effective physical bank count.
  final int bankCount;

  /// Effective address-to-bank mapping.
  final SynchronousMemoryBankMapping bankMapping;

  /// Reset behavior provided by the selected implementation.
  final SynchronousMemoryResetBehavior resetBehavior;

  /// How the selected implementation participates in generated RTL.
  final SynchronousMemoryImplementationKind implementationKind;

  /// Creates a resolved synchronous-memory contract.
  const SynchronousMemoryContract(
      {required this.readLatency,
      required this.writeLatency,
      required this.readUnderWrite,
      required this.resetBehavior,
      required this.implementationKind,
      this.bankConflictPolicy = SynchronousMemoryBankConflictPolicy.disallow,
      this.bankCount = 1,
      this.bankMapping = SynchronousMemoryBankMapping.lowAddressBits});

  /// This contract with a different [implementationKind].
  SynchronousMemoryContract withImplementationKind(
          SynchronousMemoryImplementationKind kind) =>
      SynchronousMemoryContract(
          readLatency: readLatency,
          writeLatency: writeLatency,
          readUnderWrite: readUnderWrite,
          resetBehavior: resetBehavior,
          implementationKind: kind,
          bankConflictPolicy: bankConflictPolicy,
          bankCount: bankCount,
          bankMapping: bankMapping);
}

/// Builds a synchronous memory implementation for a shared port contract.
///
/// Controllers such as FIFOs can accept this type to choose a flop-backed
/// implementation for simulation, a behavioral SRAM model, or a target macro
/// without changing their request/response logic.
typedef SynchronousMemoryBuilder = void Function({
  required Logic clk,
  required Logic reset,
  required List<DataPortInterface> writePorts,
  required List<SynchronousReadDataPortInterface> readPorts,
  required int entryCount,
  required int readLatency,
  required int writeLatency,
  required SynchronousRamReadUnderWrite readUnderWrite,
  required String name,
});

/// Resolves the effective timing and behavior for a memory request.
typedef SynchronousMemoryContractResolver = SynchronousMemoryContract Function(
    SynchronousMemoryRequest request);

/// A resolved implementation that can be instantiated on matching ports.
class SynchronousMemoryBinding {
  /// Implementation that owns this binding.
  final SynchronousMemoryFunctor implementation;

  /// Request from which this binding was resolved.
  final SynchronousMemoryRequest request;

  /// Effective implementation contract.
  final SynchronousMemoryContract contract;

  SynchronousMemoryBinding._(this.implementation, this.request, this.contract);

  SynchronousRamContents? _contents;

  /// Logical backdoor for a supported model built by calling the functor.
  ///
  /// When using [instantiate] directly, use its return value instead.
  SynchronousRamContents? get contents => _contents;

  /// Stable SystemVerilog-safe implementation identity.
  String get identity => implementation.identity;

  /// The rules a client of this memory must respect, one per entry.
  ///
  /// The list depends only on the request and the resolved contract. An
  /// implementation and its
  /// [SynchronousMemoryFunctor.simulationModel] therefore report the same
  /// restrictions.
  List<String> get restrictions {
    final geometry = 'Geometry: ${request.entryCount} entries of '
        '${request.dataWidth} bits on ${request.writePortCount} write and '
        '${request.readPortCount} read port(s).';
    final addresses = 'Addresses: an enabled access at or above '
        '${request.entryCount} is outside the contract.';
    final twoClocks = request.separateReadClock;
    const clocks = 'Clocks: reads are sampled and returned on a read clock '
        'that needs no relation to the write clock.';
    final readLatency = 'Read latency: data and valid follow an enabled '
        'read by ${contract.readLatency} '
        '${twoClocks ? 'read-clock ' : ''}cycle(s).';
    final writeLatency = 'Write latency: a write commits '
        '${contract.writeLatency} cycle(s) after its sampling edge.';
    final collision = twoClocks
        ? 'Collisions: a read sampled while a write to its word is enabled '
        : 'Collisions: a read of an address written in the same cycle ';
    final collisions = collision +
        switch (contract.readUnderWrite) {
          SynchronousRamReadUnderWrite.undefined =>
            'returns unknown data in the written bits.',
          SynchronousRamReadUnderWrite.readFirst =>
            'returns the data stored before the write.',
          SynchronousRamReadUnderWrite.writeFirst =>
            'returns the written data.',
          SynchronousRamReadUnderWrite.noChange =>
            'repeats the previous read data.',
        };
    final reset = switch (contract.resetBehavior) {
      SynchronousMemoryResetBehavior.none =>
        'Reset: stored words are unknown until written and are kept through '
            'reset.',
      SynchronousMemoryResetBehavior.clearToZero =>
        'Reset: every stored word is cleared to zero.',
    };
    final promise = request.access.description;
    return List.unmodifiable([
      geometry,
      if (BigInt.from(request.entryCount) < (BigInt.one << request.addrWidth))
        addresses,
      if (promise != null) 'Accesses: the client enables $promise.',
      if (implementation.capabilities.distinctWriteAddresses &&
          request.writePortCount > 1)
        'Writes: writes enabled in one cycle address different words.',
      if (twoClocks) clocks,
      readLatency,
      writeLatency,
      collisions,
      reset,
      if (request.maskedWritePorts.contains(true))
        'Masks: a masked write updates only its enabled segments.',
    ]);
  }

  /// A multi-line description of [identity] and its [restrictions].
  String describe() {
    final heading = 'Memory implementation $identity '
        '(${contract.implementationKind.name}):';
    return [
      heading,
      for (final restriction in restrictions) '  $restriction',
    ].join('\n');
  }

  /// Instantiates this binding on ports matching [request].
  ///
  /// A request with a separate read clock needs [readClk] and [readReset];
  /// both default to those of the memory being built when this is called
  /// from its builder. Returns a logical contents handle if the backing
  /// provides one.
  SynchronousRamContents? instantiate(
      {required Logic clk,
      required Logic reset,
      required List<DataPortInterface> writePorts,
      required List<SynchronousReadDataPortInterface> readPorts,
      required String name,
      Logic? readClk,
      Logic? readReset}) {
    if (request.separateReadClock) {
      readClk ??= SynchronousMemoryBuildScope.readClock;
      readReset ??= SynchronousMemoryBuildScope.readReset;
    }
    if (request.separateReadClock != (readClk != null) ||
        (readClk == null) != (readReset == null)) {
      throw ArgumentError('A memory bound with a separate read clock needs a '
          'read clock and a read reset, and no other memory accepts them.');
    }
    final actualRequest = SynchronousMemoryRequest.fromPorts(
        writePorts: writePorts,
        readPorts: readPorts,
        entryCount: request.entryCount,
        readLatency: request.readLatency,
        writeLatency: request.writeLatency,
        readUnderWrite: request.readUnderWrite,
        requiredResetBehavior: request.requiredResetBehavior,
        protectedPartialWritePolicy: request.protectedPartialWritePolicy,
        bankConflictPolicy: request.bankConflictPolicy,
        bankCount: request.bankCount,
        bankMapping: request.bankMapping,
        access: request.access,
        separateReadClock: request.separateReadClock);
    if (!request._hasSameShape(actualRequest)) {
      throw ArgumentError('Bound memory ports do not match the resolved '
          'request shape.');
    }
    return SynchronousMemoryBuildScope._run(
        request,
        () => implementation._build(
            clk: clk,
            reset: reset,
            writePorts: writePorts,
            readPorts: readPorts,
            entryCount: request.entryCount,
            readLatency: contract.readLatency,
            writeLatency: contract.writeLatency,
            readUnderWrite: contract.readUnderWrite,
            name: name),
        readClk: readClk,
        readReset: readReset);
  }
}

/// A callable backing-store implementation for a synchronous memory.
///
/// [capabilities] and [resolve] support compatibility checks before hardware is
/// instantiated. Calling the functor is shorthand for resolving an exact
/// contract and instantiating it on the supplied ports; callers that can adapt
/// to an implementation-selected latency should resolve first and instantiate
/// the returned [SynchronousMemoryBinding] after composing their timing.
/// {@category Memory}
class SynchronousMemoryFunctor {
  final SynchronousMemoryBuilder _build;

  final SynchronousMemoryContractResolver? _resolve;

  /// Stable SystemVerilog-safe implementation identity.
  final String identity;

  /// Static implementation capabilities available before elaboration.
  final SynchronousMemoryCapabilities capabilities;

  final SynchronousMemoryFunctor Function()? _simulationModel;

  /// Creates a synchronous-memory implementation descriptor.
  ///
  /// [simulationModel] supplies a software model with the same limits and
  /// behavior. Omit it to use a [SynchronousRamModel] that follows
  /// [capabilities] and the optional [resolve] rules. A mapping functor
  /// supplies one so that its model keeps the same mapping.
  const SynchronousMemoryFunctor(
      {required this.identity,
      required this.capabilities,
      required SynchronousMemoryBuilder build,
      SynchronousMemoryContractResolver? resolve,
      SynchronousMemoryFunctor Function()? simulationModel})
      : _build = build,
        _resolve = resolve,
        _simulationModel = simulationModel;

  /// A software model that accepts, refuses and behaves as this functor does.
  ///
  /// The model advertises the same [capabilities], so a design that
  /// elaborates against the model also elaborates against this functor. Its
  /// read latency, collision behavior and storage reset follow the resolved
  /// contract. A functor that is already simulation-only is its own model.
  SynchronousMemoryFunctor get simulationModel {
    final supplied = _simulationModel;
    if (supplied != null) {
      return supplied();
    }
    if (capabilities.implementationKind ==
        SynchronousMemoryImplementationKind.simulationOnly) {
      return this;
    }
    const kind = SynchronousMemoryImplementationKind.simulationOnly;
    final resolver = _resolve;
    final storageReset = capabilities.resetBehavior;
    return SynchronousMemoryFunctor(
        identity: '${identity}_model',
        capabilities: capabilities.withImplementationKind(kind),
        resolve: resolver == null
            ? null
            : (request) => resolver(request).withImplementationKind(kind),
        build: (
                {required clk,
                required reset,
                required writePorts,
                required readPorts,
                required entryCount,
                required readLatency,
                required writeLatency,
                required readUnderWrite,
                required name}) =>
            SynchronousMemoryBuildScope.publishContents(SynchronousRamModel(
                    clk, reset, writePorts, readPorts,
                    entryCount: entryCount,
                    readLatency: readLatency,
                    writeLatency: writeLatency,
                    readUnderWrite: readUnderWrite,
                    storageReset: storageReset,
                    readClk: SynchronousMemoryBuildScope.readClock,
                    readReset: SynchronousMemoryBuildScope.readReset,
                    name: name)
                .contents));
  }

  /// Resolves [request] without instantiating hardware.
  SynchronousMemoryBinding resolve(SynchronousMemoryRequest request) {
    if (!RegExp(r'^[A-Za-z][A-Za-z0-9_]*$').hasMatch(identity)) {
      throw ArgumentError.value(identity, 'identity',
          'Must be a valid SystemVerilog identifier fragment.');
    }
    final incompatibility = capabilities.incompatibilityReason(request);
    if (incompatibility != null) {
      throw ArgumentError('Memory implementation $identity $incompatibility.');
    }
    final contract = _resolve?.call(request) ??
        SynchronousMemoryContract(
            readLatency: request.readLatency,
            writeLatency: capabilities.writeLatency,
            readUnderWrite: request.readUnderWrite,
            bankConflictPolicy: request.bankConflictPolicy,
            bankCount: request.bankCount,
            bankMapping: request.bankMapping,
            resetBehavior: capabilities.resetBehavior,
            implementationKind: capabilities.implementationKind);
    if (contract.readLatency < capabilities.minimumReadLatency ||
        capabilities.maximumReadLatency != null &&
            contract.readLatency > capabilities.maximumReadLatency! ||
        contract.writeLatency != capabilities.writeLatency ||
        !capabilities.supportedReadUnderWrite
            .contains(contract.readUnderWrite) ||
        !capabilities.supportedBankConflictPolicies
            .contains(contract.bankConflictPolicy) ||
        contract.bankCount < capabilities.minimumBankCount ||
        capabilities.maximumBankCount != null &&
            contract.bankCount > capabilities.maximumBankCount! ||
        !capabilities.supportedBankMappings.contains(contract.bankMapping) ||
        contract.resetBehavior != capabilities.resetBehavior ||
        contract.implementationKind != capabilities.implementationKind) {
      throw StateError('Memory implementation $identity resolved a contract '
          'outside its advertised capabilities.');
    }
    return SynchronousMemoryBinding._(this, request, contract);
  }

  /// Creates storage for the requested ports or throws if unsupported.
  ///
  /// With [readClk] and [readReset], the read ports are sampled on that
  /// clock and [clk] and [reset] serve the write ports. A functor called
  /// while another memory is being built uses that memory's read clock
  /// unless it is given one.
  SynchronousMemoryBinding call(
      {required Logic clk,
      required Logic reset,
      required List<DataPortInterface> writePorts,
      required List<SynchronousReadDataPortInterface> readPorts,
      required int entryCount,
      required int readLatency,
      required SynchronousRamReadUnderWrite readUnderWrite,
      required String name,
      int writeLatency = 0,
      SynchronousMemoryResetBehavior requiredResetBehavior =
          SynchronousMemoryResetBehavior.none,
      SynchronousMemoryBankConflictPolicy bankConflictPolicy =
          SynchronousMemoryBankConflictPolicy.disallow,
      int bankCount = 1,
      SynchronousMemoryBankMapping bankMapping =
          SynchronousMemoryBankMapping.lowAddressBits,
      ProtectedPartialWritePolicy protectedPartialWritePolicy =
          ProtectedPartialWritePolicy.none,
      SynchronousMemoryAccess access =
          const SynchronousMemoryAccess.unrestricted(),
      Logic? readClk,
      Logic? readReset}) {
    readClk ??= SynchronousMemoryBuildScope.readClock;
    readReset ??= SynchronousMemoryBuildScope.readReset;
    final request = SynchronousMemoryRequest.fromPorts(
        writePorts: writePorts,
        readPorts: readPorts,
        entryCount: entryCount,
        readLatency: readLatency,
        writeLatency: writeLatency,
        readUnderWrite: readUnderWrite,
        requiredResetBehavior: requiredResetBehavior,
        bankConflictPolicy: bankConflictPolicy,
        bankCount: bankCount,
        bankMapping: bankMapping,
        protectedPartialWritePolicy: protectedPartialWritePolicy,
        access: access,
        separateReadClock: readClk != null);
    final binding = resolve(request);
    if (binding.contract.readLatency != request.readLatency ||
        binding.contract.writeLatency != request.writeLatency ||
        binding.contract.readUnderWrite != request.readUnderWrite) {
      throw StateError('Memory implementation $identity resolved timing or '
          'collision behavior different from the controller request. Resolve '
          'the binding before composing controller timing.');
    }
    binding._contents = binding.instantiate(
        clk: clk,
        reset: reset,
        writePorts: writePorts,
        readPorts: readPorts,
        readClk: readClk,
        readReset: readReset,
        name: name);
    return binding;
  }
}

/// Builds a [SynchronousRegisterFile] through [SynchronousMemoryBuilder].
void synchronousRegisterFileBuilder({
  required Logic clk,
  required Logic reset,
  required List<DataPortInterface> writePorts,
  required List<SynchronousReadDataPortInterface> readPorts,
  required int entryCount,
  required int readLatency,
  required int writeLatency,
  required SynchronousRamReadUnderWrite readUnderWrite,
  required String name,
}) {
  SynchronousRegisterFile(
    clk,
    reset,
    writePorts,
    readPorts,
    entryCount: entryCount,
    readLatency: readLatency,
    readClk: SynchronousMemoryBuildScope.readClock,
    readReset: SynchronousMemoryBuildScope.readReset,
    name: name,
  );
}

/// Flop-backed backing-store functor.
const synchronousRegisterFileFunctor = SynchronousMemoryFunctor(
    identity: 'registers',
    capabilities: SynchronousMemoryCapabilities.immutable(
        supportsMaskedWrites: true,
        // Returning the stored word is one outcome of an undefined collision.
        supportedReadUnderWrite: {
          SynchronousRamReadUnderWrite.readFirst,
          SynchronousRamReadUnderWrite.undefined,
        },
        supportsSeparateReadClock: true,
        resetBehavior: SynchronousMemoryResetBehavior.clearToZero,
        implementationKind: SynchronousMemoryImplementationKind.synthesizable),
    build: synchronousRegisterFileBuilder);

/// A synthesizable flop-backed synchronous memory.
///
/// This implementation has [SynchronousRamReadUnderWrite.readFirst] behavior:
/// a same-address write and read return the value stored before the write.
/// It is useful as a portable simulation and small-memory implementation for
/// clients that later bind the same port contract to an SRAM.
///
/// With a read clock, the storage is written on the write clock and each
/// read is sampled by flops on the read clock. A read sampled while its
/// word is being written is a collision whose data is undefined; the
/// client's protocol must exclude it.
/// {@category Memory}
class SynchronousRegisterFile<LogicType extends Logic>
    extends SynchronousMemory<LogicType> {
  /// Number of addressable entries.
  final int entryCount;

  @override
  final int readLatency;

  /// Fixed write sampling-edge to commit latency.
  final int writeLatency = 0;

  /// Creates a flop-backed synchronous memory.
  SynchronousRegisterFile(
    super.clk,
    super.reset,
    super.writePorts,
    super.readPorts, {
    required this.entryCount,
    this.readLatency = 1,
    super.readClk,
    super.readReset,
    super.name = 'synchronous_register_file',
  })  : assert(entryCount > 0, 'entry count must be positive'),
        assert(readLatency > 0, 'readLatency must be positive'),
        super(
          readUnderWrite: readClk == null
              ? SynchronousRamReadUnderWrite.readFirst
              : SynchronousRamReadUnderWrite.undefined,
          definitionName: 'SynchronousRegisterFile'
              '_WP${writePorts.length}'
              '_RP${readPorts.length}'
              '_D$entryCount'
              '_L$readLatency'
              '${readClk == null ? '' : '_RC'}',
        ) {
    _buildLogic();
  }

  void _buildLogic() {
    final prototype = (wrPorts.isNotEmpty ? wrPorts.first : rdPorts.first).data;
    final storageBank = TypedLogicArray<LogicType, LogicValue>(
        [entryCount], prototype.cloneTyped,
        name: 'storage');
    final storage = [
      for (var entry = 0; entry < entryCount; entry++) storageBank.at([entry]),
    ];

    Sequential(clk, [
      If(reset, then: [
        ...storage.map((entry) => entry < Const(0, width: dataWidth)),
      ], orElse: [
        for (var entry = 0; entry < entryCount; entry++)
          ...wrPorts.map(
            (write) => If(write.en & write.addr.eq(entry), then: [
              storage[entry] <
                  (write is MaskedDataPortInterface<LogicType>
                      ? [
                          for (var byteIndex = 0;
                              byteIndex < write.mask.width;
                              byteIndex++)
                            mux(
                              write.mask[byteIndex],
                              write.data.getRange(
                                byteIndex * write.segmentWidth,
                                (byteIndex + 1) * write.segmentWidth,
                              ),
                              storage[entry].packed.getRange(
                                    byteIndex * write.segmentWidth,
                                    (byteIndex + 1) * write.segmentWidth,
                                  ),
                            ),
                        ].rconcat()
                      : write.data),
            ]),
          ),
      ]),
    ]);

    for (final read
        in rdPorts.cast<SynchronousReadDataPortInterface<LogicType>>()) {
      final dataAtRequest = Logic(
        name: 'readDataAtRequest',
        width: dataWidth,
      );
      Combinational([
        If(~read.en, then: [
          dataAtRequest < Const(0, width: dataWidth),
        ], orElse: [
          Case(read.addr, [
            for (var entry = 0; entry < entryCount; entry++)
              CaseItem(Const(entry, width: addrWidth), [
                dataAtRequest < storage[entry].packed,
              ]),
          ], defaultItem: [
            dataAtRequest < Const(0, width: dataWidth),
          ]),
        ]),
      ]);

      var delayedValid = read.en;
      var delayedData = dataAtRequest;
      for (var stage = 0; stage < readLatency; stage++) {
        delayedValid = flop(readClk, delayedValid, reset: readReset);
        delayedData = flop(readClk, delayedData, reset: readReset);
      }
      read.valid <= delayedValid;
      read.data <= delayedData;
    }
  }
}
