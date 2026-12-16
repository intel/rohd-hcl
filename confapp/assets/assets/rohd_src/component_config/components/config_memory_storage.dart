// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// config_memory_storage.dart
// Configurators for synchronous memory storage, access, and action cores.
//
// 2026 November 30
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

int _addressWidth(int depth) => max(1, depth.log2Ceil);

/// A runtime consume action named [name] when [retain] is set, or the
/// scheduled form, for which a core generates no input.
StaticOrRuntimeParameter? _consumeControl(
        ToggleConfigKnob retain, String name) =>
    retain.value
        ? StaticOrRuntimeParameter.runtime(Logic(name: name), name: name)
        : null;

/// A [Configurator] for [BankedSynchronousMemory].
/// {@category Component Config}
class BankedSynchronousMemoryConfigurator extends Configurator {
  /// Number of logical words.
  final IntConfigKnob depthKnob = IntConfigKnob(value: 8);

  /// Number of physical banks.
  final IntConfigKnob bankCountKnob = IntConfigKnob(value: 2);

  /// Stored word width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  /// Number of write ports.
  final IntConfigKnob writePortsKnob = IntConfigKnob(value: 1);

  /// Number of read ports.
  final IntConfigKnob readPortsKnob = IntConfigKnob(value: 2);

  /// Resolution of same-bank requests.
  final conflictPolicyKnob = ChoiceConfigKnob(
      SynchronousMemoryBankConflictPolicy.values,
      value: SynchronousMemoryBankConflictPolicy.lowestPortWins);

  @override
  ComponentCategory get category => ComponentCategory.memory;

  @override
  String get subcategory => 'storage';

  @override
  String get name => 'Banked Synchronous Memory';

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Depth': depthKnob,
        'Banks': bankCountKnob,
        'Data Width': dataWidthKnob,
        'Write Ports': writePortsKnob,
        'Read Ports': readPortsKnob,
        'Conflict Policy': conflictPolicyKnob,
      };

  @override
  Module createModule() {
    final depth = max(1, depthKnob.value);
    final banks = 1 << max(0, min(bankCountKnob.value, depth).log2Ceil);
    final dataWidth = max(1, dataWidthKnob.value);
    final addrWidth = _addressWidth(depth);
    return BankedSynchronousMemory(
      Logic(name: 'clk'),
      Logic(name: 'reset'),
      [
        for (var port = 0; port < max(0, writePortsKnob.value); port++)
          DataPortInterface(dataWidth, addrWidth),
      ],
      [
        for (var port = 0; port < max(1, readPortsKnob.value); port++)
          SynchronousReadDataPortInterface(dataWidth, addrWidth),
      ],
      entryCount: depth,
      bankCount: min(banks, depth),
      bankConflictPolicy: conflictPolicyKnob.value,
      multiPortMemoryFunctor: multiPortSynchronousMemoryFunctor,
    );
  }
}

/// A [Configurator] for [TrueDualPortSynchronousMemory].
/// {@category Component Config}
class TrueDualPortSynchronousMemoryConfigurator extends Configurator {
  /// Number of words.
  final IntConfigKnob depthKnob = IntConfigKnob(value: 8);

  /// Stored word width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  /// Read response latency.
  final IntConfigKnob readLatencyKnob = IntConfigKnob(value: 1);

  /// Same-address write conflict policy.
  final conflictPolicyKnob = ChoiceConfigKnob(
      TrueDualPortWriteConflictPolicy.values,
      value: TrueDualPortWriteConflictPolicy.port0Wins);

  @override
  ComponentCategory get category => ComponentCategory.memory;

  @override
  String get subcategory => 'storage';

  @override
  String get name => 'True Dual-Port Synchronous Memory';

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Depth': depthKnob,
        'Data Width': dataWidthKnob,
        'Read Latency': readLatencyKnob,
        'Write Conflict Policy': conflictPolicyKnob,
      };

  @override
  Module createModule() {
    final depth = max(1, depthKnob.value);
    return TrueDualPortSynchronousMemory(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      ports: [
        for (var port = 0; port < 2; port++)
          TrueDualPortMemoryPort(
              max(1, dataWidthKnob.value), _addressWidth(depth)),
      ],
      entryCount: depth,
      readLatency: max(1, readLatencyKnob.value),
      writeConflictPolicy: conflictPolicyKnob.value,
    );
  }
}

/// A [Configurator] for [SynchronousReadOnlyMemory].
/// {@category Component Config}
class SynchronousReadOnlyMemoryConfigurator extends Configurator {
  /// Number of words.
  final IntConfigKnob depthKnob = IntConfigKnob(value: 8);

  /// Word width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  /// Number of independent read ports.
  final IntConfigKnob readPortsKnob = IntConfigKnob(value: 2);

  @override
  ComponentCategory get category => ComponentCategory.memory;

  @override
  String get subcategory => 'storage';

  @override
  String get name => 'Synchronous Read-Only Memory';

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Depth': depthKnob,
        'Data Width': dataWidthKnob,
        'Read Ports': readPortsKnob,
      };

  @override
  Module createModule() {
    final depth = max(1, depthKnob.value);
    final dataWidth = max(1, min(dataWidthKnob.value, 32));
    final mask = (1 << dataWidth) - 1;
    return SynchronousReadOnlyMemory(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      readPorts: [
        for (var port = 0; port < max(1, readPortsKnob.value); port++)
          SynchronousReadDataPortInterface(dataWidth, _addressWidth(depth)),
      ],
      entryCount: depth,
      initialWords: [for (var word = 0; word < depth; word++) word & mask],
    );
  }
}

/// A [Configurator] for [BankAddressMapper].
/// {@category Component Config}
class BankAddressMapperConfigurator extends Configurator {
  /// Flat logical depth.
  final IntConfigKnob depthKnob = IntConfigKnob(value: 12);

  /// Number of banks; need not be a power of two.
  final IntConfigKnob bankCountKnob = IntConfigKnob(value: 3);

  @override
  ComponentCategory get category => ComponentCategory.memory;

  @override
  String get subcategory => 'access';

  @override
  String get name => 'Bank Address Mapper';

  @override
  Map<String, ConfigKnob<dynamic>> get knobs =>
      {'Depth': depthKnob, 'Banks': bankCountKnob};

  @override
  Module createModule() {
    final depth = max(1, depthKnob.value);
    return BankAddressMapper(
      Logic(name: 'address', width: _addressWidth(depth)),
      bankCount: max(1, min(bankCountKnob.value, depth)),
      entryCount: depth,
    );
  }
}

/// A [Configurator] for [ReadyValidMemoryPortArbiter] and [MemoryPortArbiter].
/// {@category Component Config}
class MemoryPortArbiterConfigurator extends Configurator {
  /// Selects the action core or its ready/valid shell.
  final boundaryKnob = ChoiceConfigKnob(ConfiguratorBoundary.values,
      value: ConfiguratorBoundary.readyValid);

  /// Whether the action core retains each result until it is consumed, or
  /// presents it for one cycle to a scheduled consumer.
  final ToggleConfigKnob retainResultsKnob = ToggleConfigKnob(value: true);

  /// Number of read clients.
  final IntConfigKnob readClientsKnob = IntConfigKnob(value: 2);

  /// Number of write clients.
  final IntConfigKnob writeClientsKnob = IntConfigKnob(value: 1);

  /// Number of memory words.
  final IntConfigKnob depthKnob = IntConfigKnob(value: 8);

  /// Memory word width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  @override
  ComponentCategory get category => ComponentCategory.memory;

  @override
  String get subcategory => 'access';

  @override
  String get name => 'Memory Port Arbiter';

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Boundary': boundaryKnob,
        'Retain Results': retainResultsKnob,
        'Read Clients': readClientsKnob,
        'Write Clients': writeClientsKnob,
        'Depth': depthKnob,
        'Data Width': dataWidthKnob,
      };

  @override
  Module createModule() {
    final readClients = max(1, readClientsKnob.value);
    final writeClients = max(0, writeClientsKnob.value);
    final depth = max(1, depthKnob.value);
    final dataWidth = max(1, dataWidthKnob.value);
    final addrWidth = _addressWidth(depth);
    if (boundaryKnob.value == ConfiguratorBoundary.actions) {
      return MemoryPortArbiter(
        clk: Logic(name: 'clk'),
        reset: Logic(name: 'reset'),
        readOffers: [
          for (var client = 0; client < readClients; client++)
            Logic(name: 'readOffer_$client'),
        ],
        readAddresses: [
          for (var client = 0; client < readClients; client++)
            Logic(name: 'readAddress_$client', width: addrWidth),
        ],
        consumeResponses: retainResultsKnob.value
            ? [
                for (var client = 0; client < readClients; client++)
                  StaticOrRuntimeParameter.runtime(
                      Logic(name: 'consumeResponse_$client'),
                      name: 'consumeResponse_$client'),
              ]
            : null,
        writeOffers: [
          for (var client = 0; client < writeClients; client++)
            Logic(name: 'writeOffer_$client'),
        ],
        writeRequests: [
          for (var client = 0; client < writeClients; client++)
            MemoryWriteRequest(dataWidth: dataWidth, addrWidth: addrWidth),
        ],
        responseSchema: Logic(name: 'response', width: dataWidth),
        depth: depth,
        maximumOutstandingReads: readClients,
        memoryFunctor: synchronousRegisterFileFunctor,
      );
    }
    return ReadyValidMemoryPortArbiter(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      readRequests: [
        for (var client = 0; client < readClients; client++)
          ReadyAndValidInterface<Logic>(Logic(width: addrWidth)),
      ],
      readResponses: [
        for (var client = 0; client < readClients; client++)
          ReadyAndValidInterface<Logic>(Logic(width: dataWidth)),
      ],
      writeRequests: [
        for (var client = 0; client < writeClients; client++)
          ReadyAndValidInterface<MemoryWriteRequest>(
              MemoryWriteRequest(dataWidth: dataWidth, addrWidth: addrWidth)),
      ],
      depth: depth,
      maximumOutstandingReads: readClients,
      memoryFunctor: synchronousRegisterFileFunctor,
    );
  }
}

/// A [Configurator] for [SynchronousScanAssociativeMemory].
/// {@category Component Config}
class SynchronousScanAssociativeMemoryConfigurator extends Configurator {
  /// Selects the action core or its ready/valid shell.
  final boundaryKnob = ChoiceConfigKnob(ConfiguratorBoundary.values,
      value: ConfiguratorBoundary.readyValid);

  /// Whether the action core retains each result until it is consumed, or
  /// presents it for one cycle to a scheduled consumer.
  final ToggleConfigKnob retainResultsKnob = ToggleConfigKnob(value: true);

  /// Number of stored keys.
  final IntConfigKnob entryCountKnob = IntConfigKnob(value: 4);

  /// Key width.
  final IntConfigKnob keyWidthKnob = IntConfigKnob(value: 8);

  /// Key-store read latency.
  final IntConfigKnob readLatencyKnob = IntConfigKnob(value: 1);

  /// Duplicate-match selection.
  final selectionKnob = ChoiceConfigKnob(AssociativeMatchSelection.values,
      value: AssociativeMatchSelection.lowestIndex);

  @override
  ComponentCategory get category => ComponentCategory.memory;

  @override
  String get subcategory => 'associative';

  @override
  String get name => 'SRAM Scan Associative Memory';

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Boundary': boundaryKnob,
        'Retain Results': retainResultsKnob,
        'Entries': entryCountKnob,
        'Key Width': keyWidthKnob,
        'Read Latency': readLatencyKnob,
        'Match Selection': selectionKnob,
      };

  @override
  Module createModule() {
    final entryCount = max(1, entryCountKnob.value);
    final keyWidth = max(1, keyWidthKnob.value);
    final indexWidth = scheduledAssociativeIndexWidth(entryCount);
    if (boundaryKnob.value == ConfiguratorBoundary.readyValid) {
      return ReadyValidSynchronousScanAssociativeMemory(
        clk: Logic(name: 'clk'),
        reset: Logic(name: 'reset'),
        lookupRequest:
            ReadyValidInterface(AssociativeLookupRequest(keyWidth: keyWidth)),
        updateRequest: ReadyValidInterface(AssociativeUpdateRequest(
            keyWidth: keyWidth, indexWidth: indexWidth)),
        lookupResponse: IrrevocableReadyValidInterface(
            AssociativeLookupResponse(
                indexWidth: indexWidth, entryCount: entryCount)),
        entryCount: entryCount,
        readLatency: max(1, readLatencyKnob.value),
        matchSelection: selectionKnob.value,
        memoryFunctor: synchronousRegisterFileFunctor,
      );
    }
    return SynchronousScanAssociativeMemory(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      update: Logic(name: 'update'),
      updateRequest:
          AssociativeUpdateRequest(keyWidth: keyWidth, indexWidth: indexWidth),
      lookup: Logic(name: 'lookup'),
      lookupRequest: AssociativeLookupRequest(keyWidth: keyWidth),
      consumeResponse: _consumeControl(retainResultsKnob, 'consumeResponse'),
      entryCount: entryCount,
      readLatency: max(1, readLatencyKnob.value),
      matchSelection: selectionKnob.value,
      memoryFunctor: synchronousRegisterFileFunctor,
    );
  }
}

/// A [Configurator] for [AssociativeInvalidator].
/// {@category Component Config}
class AssociativeInvalidatorConfigurator extends Configurator {
  /// Selects the action core or its ready/valid shell.
  final boundaryKnob = ChoiceConfigKnob(ConfiguratorBoundary.values,
      value: ConfiguratorBoundary.readyValid);

  /// Whether the action core retains each result until it is consumed, or
  /// presents it for one cycle to a scheduled consumer.
  final ToggleConfigKnob retainResultsKnob = ToggleConfigKnob(value: true);

  /// Number of entries covered by an invalidation mask.
  final IntConfigKnob entryCountKnob = IntConfigKnob(value: 8);

  @override
  ComponentCategory get category => ComponentCategory.memory;

  @override
  String get subcategory => 'associative';

  @override
  String get name => 'Associative Invalidator';

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Boundary': boundaryKnob,
        'Retain Results': retainResultsKnob,
        'Entries': entryCountKnob,
      };

  @override
  Module createModule() {
    final entryCount = max(1, entryCountKnob.value);
    if (boundaryKnob.value == ConfiguratorBoundary.readyValid) {
      return ReadyValidAssociativeInvalidator(
        clk: Logic(name: 'clk'),
        reset: Logic(name: 'reset'),
        request: ReadyValidInterface(
            AssociativeInvalidationRequest(entryCount: entryCount)),
        updates: IrrevocableReadyValidInterface(AssociativeUpdateRequest(
            keyWidth: 1,
            indexWidth: scheduledAssociativeIndexWidth(entryCount))),
        completion: IrrevocableReadyValidInterface(Logic(name: 'completion')),
        entryCount: entryCount,
        keyWidth: 1,
      );
    }
    return AssociativeInvalidator(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      load: Logic(name: 'load'),
      request: AssociativeInvalidationRequest(entryCount: entryCount),
      advance: _consumeControl(retainResultsKnob, 'advance'),
      consumeCompletion:
          _consumeControl(retainResultsKnob, 'consumeCompletion'),
    );
  }
}

/// A [Configurator] for [KvCacheBlockTable].
/// {@category Component Config}
class KvCacheBlockTableConfigurator extends Configurator {
  /// Selects the action core or its ready/valid shell.
  final boundaryKnob = ChoiceConfigKnob(ConfiguratorBoundary.values,
      value: ConfiguratorBoundary.readyValid);

  /// Whether the action core retains each result until it is consumed, or
  /// presents it for one cycle to a scheduled consumer.
  final ToggleConfigKnob retainResultsKnob = ToggleConfigKnob(value: true);

  /// Number of block-table entries.
  final IntConfigKnob entryCountKnob = IntConfigKnob(value: 4);

  /// Sequence identifier width.
  final IntConfigKnob sequenceIdWidthKnob = IntConfigKnob(value: 2);

  /// Logical block number width.
  final IntConfigKnob logicalBlockWidthKnob = IntConfigKnob(value: 3);

  /// Physical block number width.
  final IntConfigKnob physicalBlockWidthKnob = IntConfigKnob(value: 4);

  /// Reference count width.
  final IntConfigKnob referenceCountWidthKnob = IntConfigKnob(value: 2);

  @override
  ComponentCategory get category => ComponentCategory.memory;

  @override
  String get subcategory => 'cache';

  @override
  String get name => 'KV-Cache Block Table';

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Boundary': boundaryKnob,
        'Retain Results': retainResultsKnob,
        'Entries': entryCountKnob,
        'Sequence ID Width': sequenceIdWidthKnob,
        'Logical Block Width': logicalBlockWidthKnob,
        'Physical Block Width': physicalBlockWidthKnob,
        'Reference Count Width': referenceCountWidthKnob,
      };

  @override
  Module createModule() {
    final entryCount = max(1, entryCountKnob.value);
    final sequenceIdWidth = max(1, sequenceIdWidthKnob.value);
    final logicalBlockWidth = max(1, logicalBlockWidthKnob.value);
    final physicalBlockWidth = max(1, physicalBlockWidthKnob.value);
    final referenceCountWidth = max(1, referenceCountWidthKnob.value);
    KvCacheBlockBinding binding() => KvCacheBlockBinding(
          entryCount: entryCount,
          sequenceIdWidth: sequenceIdWidth,
          logicalBlockWidth: logicalBlockWidth,
          physicalBlockWidth: physicalBlockWidth,
          referenceCountWidth: referenceCountWidth,
        );
    KvCacheBlockLookup lookupRequest() => KvCacheBlockLookup(
        sequenceIdWidth: sequenceIdWidth, logicalBlockWidth: logicalBlockWidth);
    if (boundaryKnob.value == ConfiguratorBoundary.readyValid) {
      return ReadyValidKvCacheBlockTable(
        clk: Logic(name: 'clk'),
        reset: Logic(name: 'reset'),
        bindings: ReadyValidInterface(binding()),
        lookups: ReadyValidInterface(lookupRequest()),
        lookupResults: ReadyValidInterface(KvCacheBlockLookupResult(
            entryCount: entryCount,
            physicalBlockWidth: physicalBlockWidth,
            referenceCountWidth: referenceCountWidth)),
        invalidations: ReadyValidInterface(
            AssociativeInvalidationRequest(entryCount: entryCount)),
        invalidationCompletions:
            ReadyValidInterface(Logic(name: 'invalidationCompletion')),
        entryCount: entryCount,
        sequenceIdWidth: sequenceIdWidth,
        logicalBlockWidth: logicalBlockWidth,
        physicalBlockWidth: physicalBlockWidth,
        referenceCountWidth: referenceCountWidth,
      );
    }
    return KvCacheBlockTable(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      install: Logic(name: 'install'),
      binding: binding(),
      lookup: Logic(name: 'lookup'),
      lookupRequest: lookupRequest(),
      consumeResult: _consumeControl(retainResultsKnob, 'consumeResult'),
      invalidate: Logic(name: 'invalidate'),
      invalidation: AssociativeInvalidationRequest(entryCount: entryCount),
      consumeInvalidationCompletion:
          _consumeControl(retainResultsKnob, 'consumeInvalidationCompletion'),
    );
  }
}

/// A [Configurator] for [TappedDelayLine] and [SlidingWindow].
/// {@category Component Config}
class TappedDelayLineConfigurator extends Configurator {
  /// Sample width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  /// Number of contiguous samples, including the current input.
  final IntConfigKnob windowLengthKnob = IntConfigKnob(value: 3);

  /// Exposes only the current input and the oldest sample when disabled.
  final ToggleConfigKnob contiguousKnob = ToggleConfigKnob(value: true);

  @override
  ComponentCategory get category => ComponentCategory.memory;

  @override
  String get subcategory => 'sequential';

  @override
  String get name => 'Tapped Delay Line';

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Data Width': dataWidthKnob,
        'Window Length': windowLengthKnob,
        'Contiguous Window': contiguousKnob,
      };

  @override
  Module createModule() {
    final dataIn = Logic(name: 'data', width: max(1, dataWidthKnob.value));
    final length = max(1, windowLengthKnob.value);
    final clk = Logic(name: 'clk');
    if (contiguousKnob.value) {
      return SlidingWindow(dataIn, clk: clk, windowLength: length);
    }
    return TappedDelayLine(dataIn,
        clk: clk, tapDelays: {0, length - 1}.toList());
  }
}
