// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synchronous_memory.dart
// Synchronous read-response memory abstractions and flop-backed implementation.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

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

  /// Creates a synchronous memory.
  SynchronousMemory(
    super.clk,
    super.reset,
    super.writePorts,
    List<SynchronousReadDataPortInterface<LogicType>> super.readPorts, {
    required this.readUnderWrite,
    super.name = 'synchronous_memory',
    super.reserveName,
    super.reserveDefinitionName,
    super.definitionName,
  });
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
  modulo
}

/// Resolves flat addresses into physical bank and row coordinates.
class SynchronousMemoryBankTopology {
  /// Number of physical banks.
  final int bankCount;

  /// Address-to-bank mapping.
  final SynchronousMemoryBankMapping mapping;

  /// Creates a validated bank topology.
  const SynchronousMemoryBankTopology({
    required this.bankCount,
    required this.mapping,
  }) : assert(bankCount > 0, 'Bank count must be positive.');

  /// Returns the physical bank selected by [address].
  int bankForAddress(int address) {
    if (address < 0) {
      throw RangeError.value(address, 'address');
    }
    return switch (mapping) {
      SynchronousMemoryBankMapping.lowAddressBits =>
        _lowBitsBank(address, bankCount),
      SynchronousMemoryBankMapping.modulo => address % bankCount,
    };
  }

  /// Returns the bank-local row for [address].
  int rowForAddress(int address) => switch (mapping) {
        SynchronousMemoryBankMapping.lowAddressBits => address ~/ bankCount,
        SynchronousMemoryBankMapping.modulo => address ~/ bankCount,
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
      this.bankMapping = SynchronousMemoryBankMapping.lowAddressBits})
      : maskedWritePorts = List.unmodifiable(maskedWritePorts) {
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
          ProtectedPartialWritePolicy.none}) {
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
        protectedPartialWritePolicy: protectedPartialWritePolicy);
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
      bankMapping == other.bankMapping;

  static bool _sameElements(List<bool> left, List<bool> right) {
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
          int? maximumBankCount,
          Set<SynchronousMemoryBankMapping> supportedBankMappings = const {
            SynchronousMemoryBankMapping.lowAddressBits
          },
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
          implementationKind: implementationKind,
          stateTransactions: stateTransactions);

  /// Creates capabilities from values already known to be immutable.
  const SynchronousMemoryCapabilities.immutable(
      {required this.supportsMaskedWrites,
      required this.supportedReadUnderWrite,
      required this.resetBehavior,
      required this.implementationKind,
      this.supportedBankConflictPolicies = const {
        SynchronousMemoryBankConflictPolicy.disallow
      },
      this.minimumBankCount = 1,
      this.maximumBankCount,
      this.supportedBankMappings = const {
        SynchronousMemoryBankMapping.lowAddressBits
      },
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
        supportedBankMappings.isEmpty) {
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

  /// Stable SystemVerilog-safe implementation identity.
  String get identity => implementation.identity;

  /// Instantiates this binding on ports matching [request].
  void instantiate(
      {required Logic clk,
      required Logic reset,
      required List<DataPortInterface> writePorts,
      required List<SynchronousReadDataPortInterface> readPorts,
      required String name}) {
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
        bankMapping: request.bankMapping);
    if (!request._hasSameShape(actualRequest)) {
      throw ArgumentError('Bound memory ports do not match the resolved '
          'request shape.');
    }
    implementation._build(
        clk: clk,
        reset: reset,
        writePorts: writePorts,
        readPorts: readPorts,
        entryCount: request.entryCount,
        readLatency: contract.readLatency,
        writeLatency: contract.writeLatency,
        readUnderWrite: contract.readUnderWrite,
        name: name);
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

  /// Creates a synchronous-memory implementation descriptor.
  const SynchronousMemoryFunctor(
      {required this.identity,
      required this.capabilities,
      required SynchronousMemoryBuilder build,
      SynchronousMemoryContractResolver? resolve})
      : _build = build,
        _resolve = resolve;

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
          ProtectedPartialWritePolicy.none}) {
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
        protectedPartialWritePolicy: protectedPartialWritePolicy);
    final binding = resolve(request);
    if (binding.contract.readLatency != request.readLatency ||
        binding.contract.writeLatency != request.writeLatency ||
        binding.contract.readUnderWrite != request.readUnderWrite) {
      throw StateError('Memory implementation $identity resolved timing or '
          'collision behavior different from the controller request. Resolve '
          'the binding before composing controller timing.');
    }
    binding.instantiate(
        clk: clk,
        reset: reset,
        writePorts: writePorts,
        readPorts: readPorts,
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
    name: name,
  );
}

/// Flop-backed backing-store functor.
const synchronousRegisterFileFunctor = SynchronousMemoryFunctor(
    identity: 'registers',
    capabilities: SynchronousMemoryCapabilities.immutable(
        supportsMaskedWrites: true,
        supportedReadUnderWrite: {SynchronousRamReadUnderWrite.readFirst},
        resetBehavior: SynchronousMemoryResetBehavior.clearToZero,
        implementationKind: SynchronousMemoryImplementationKind.synthesizable),
    build: synchronousRegisterFileBuilder);

/// A synthesizable flop-backed synchronous memory.
///
/// This implementation has [SynchronousRamReadUnderWrite.readFirst] behavior:
/// a same-address write and read return the value stored before the write.
/// It is useful as a portable simulation and small-memory implementation for
/// clients that later bind the same port contract to an SRAM.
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
    super.name = 'synchronous_register_file',
  })  : assert(entryCount > 0, 'entry count must be positive'),
        assert(readLatency > 0, 'readLatency must be positive'),
        super(
          readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
          definitionName: 'SynchronousRegisterFile'
              '_WP${writePorts.length}'
              '_RP${readPorts.length}'
              '_D$entryCount'
              '_L$readLatency',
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
        delayedValid = flop(clk, delayedValid, reset: reset);
        delayedData = flop(clk, delayedData, reset: reset);
      }
      read.valid <= delayedValid;
      read.data <= delayedData;
    }
  }
}
