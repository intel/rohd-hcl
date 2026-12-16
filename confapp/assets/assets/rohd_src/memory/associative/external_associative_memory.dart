// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// external_associative_memory.dart
// Late-bound external associative-memory macro adapter.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/memory/associative/associative_memory.dart';
import 'package:rohd_hcl/src/memory/associative/associative_memory_contract.dart';
import 'package:rohd_hcl/src/memory/contracts/memory.dart';
import 'package:rohd_hcl/src/memory/state/state_transactions.dart';

/// An external associative-memory macro with explicit timing parameters.
///
/// The macro owns physical search and storage. This adapter exposes the
/// protocol-neutral associative update and lookup ports without assuming a
/// particular SRAM, CAM, or foundry macro implementation.
class ExternalAssociativeMemory extends ExternalSystemVerilogModule {
  /// Number of searchable entries.
  final int entryCount;

  /// Associative key width.
  final int keyWidth;

  /// Width of an entry index.
  final int indexWidth;

  /// Number of lookup cycles from request to result.
  final int lookupLatency;

  /// Creates an external associative-memory macro adapter.
  ExternalAssociativeMemory({
    required Logic clk,
    required Logic reset,
    required List<AssociativeUpdatePortInterface> updatePorts,
    required List<AssociativeLookupPortInterface> lookupPorts,
    required this.entryCount,
    required this.keyWidth,
    required this.indexWidth,
    required this.lookupLatency,
    required super.definitionName,
    String? matchSelection,
    String? updateCollisionPolicy,
    String? resetBehavior,
    Map<String, String>? parameters,
    super.name = 'external_associative_memory',
  }) : super(
          parameters: {
            'ENTRY_COUNT': '$entryCount',
            'KEY_WIDTH': '$keyWidth',
            'INDEX_WIDTH': '$indexWidth',
            'UPDATE_PORTS': '${updatePorts.length}',
            'LOOKUP_PORTS': '${lookupPorts.length}',
            'LOOKUP_LATENCY': '$lookupLatency',
            if (matchSelection != null) 'MATCH_SELECTION': '"$matchSelection"',
            if (updateCollisionPolicy != null)
              'UPDATE_COLLISION_POLICY': '"$updateCollisionPolicy"',
            if (resetBehavior != null) 'RESET_BEHAVIOR': '"$resetBehavior"',
            ...?parameters,
          },
        ) {
    if (entryCount < 1 || keyWidth < 1 || indexWidth < 1 || lookupLatency < 0) {
      throw ArgumentError('Associative macro geometry must be valid.');
    }
    if (updatePorts.any((port) =>
            port.keyWidth != keyWidth || port.indexWidth != indexWidth) ||
        lookupPorts.any((port) =>
            port.keyWidth != keyWidth || port.indexWidth != indexWidth)) {
      throw ArgumentError('All associative ports must match macro geometry.');
    }
    if (lookupPorts.isEmpty) {
      throw ArgumentError('At least one lookup port is required.');
    }

    addInput('clk', clk);
    addInput('reset', reset);
    for (var index = 0; index < updatePorts.length; index++) {
      addInterface<AssociativeUpdatePortInterface, DataPortGroup>(
        updatePorts[index],
        inputTags: {DataPortGroup.control, DataPortGroup.data},
        outputTags: const {},
        uniquify: (original) => 'update_${index}_$original',
      );
    }
    for (var index = 0; index < lookupPorts.length; index++) {
      addInterface<AssociativeLookupPortInterface, DataPortGroup>(
        lookupPorts[index],
        inputTags: {DataPortGroup.control},
        outputTags: {DataPortGroup.data},
        uniquify: (original) => 'lookup_${index}_$original',
      );
    }
  }
}

class _ExternalAssociativeBindingMemory extends AssociativeMemory {
  _ExternalAssociativeBindingMemory({
    required super.clk,
    required super.reset,
    required List<AssociativeUpdatePortInterface> updatePorts,
    required List<AssociativeLookupPortInterface> lookupPorts,
    required super.entryCount,
    required super.contract,
    required String definitionName,
    required super.name,
    Map<String, String>? parameters,
  }) : super(
          updatePorts: updatePorts,
          lookupPorts: lookupPorts,
          definitionName: '${definitionName}_Binding',
        ) {
    ExternalAssociativeMemory(
      clk: input('clk'),
      reset: input('reset'),
      updatePorts: localUpdates,
      lookupPorts: localLookups,
      entryCount: entryCount,
      keyWidth: keyWidth,
      indexWidth: indexWidth,
      lookupLatency: contract.lookupLatency,
      definitionName: definitionName,
      matchSelection: contract.matchSelection.name,
      updateCollisionPolicy: contract.updateCollisionPolicy.name,
      resetBehavior: contract.resetBehavior.name,
      parameters: parameters,
    );
  }
}

/// Creates a capability-aware external associative-memory binding.
AssociativeMemoryFunctor externalAssociativeMemoryFunctor({
  required String definitionName,
  required AssociativeMemoryCapabilities capabilities,
  String? identity,
  Map<String, String>? parameters,
}) =>
    AssociativeMemoryFunctor(
      identity: identity ?? definitionName,
      capabilities: capabilities,
      build: ({
        required clk,
        required reset,
        required updatePorts,
        required lookupPorts,
        required request,
        required contract,
        required name,
      }) =>
          _ExternalAssociativeBindingMemory(
        clk: clk,
        reset: reset,
        updatePorts: updatePorts,
        lookupPorts: lookupPorts,
        entryCount: request.entryCount,
        contract: contract,
        definitionName: definitionName,
        name: name,
        parameters: {
          ..._stateTransactionParameters(capabilities.stateTransactions),
          ...?parameters,
        },
      ),
    );

Map<String, String> _stateTransactionParameters(
        StateTransactionCapabilities capabilities) =>
    {
      'SNAPSHOT_TRANSPORT': '"${capabilities.transport.name}"',
      'SNAPSHOT_SUPPORTED': capabilities.supportsSnapshot ? '1' : '0',
      'RESTORE_SUPPORTED': capabilities.supportsRestore ? '1' : '0',
      'SNAPSHOT_QUIESCENCE': '"${capabilities.snapshotQuiescence.name}"',
      'RESTORE_QUIESCENCE': '"${capabilities.restoreQuiescence.name}"',
      'SNAPSHOT_COMPLETION': '"${capabilities.completionMode.name}"',
      'ATOMIC_RESTORE': capabilities.atomicRestore ? '1' : '0',
    };

/// Creates an external parallel-search associative-memory binding.
///
/// The target macro is expected to provide one parallel search path per
/// lookup port and to implement the resolved associative contract.
AssociativeMemoryFunctor parallelSramAssociativeMemoryFunctor({
  required String definitionName,
  required AssociativeMemoryCapabilities capabilities,
  String? identity,
  Map<String, String>? parameters,
}) =>
    externalAssociativeMemoryFunctor(
      definitionName: definitionName,
      identity: identity ?? '${definitionName}_Parallel',
      capabilities: capabilities,
      parameters: {
        'SEARCH_ARCHITECTURE': '"parallel"',
        ...?parameters,
      },
    );

/// Creates an external bounded hashed/probed associative-memory binding.
///
/// The target macro must report a miss after [maximumProbeCount] unsuccessful
/// probes and must expose the selected full-table behavior through its macro
/// contract.
AssociativeMemoryFunctor hashedProbedAssociativeMemoryFunctor({
  required String definitionName,
  required AssociativeMemoryCapabilities capabilities,
  required int maximumProbeCount,
  required String fullTableBehavior,
  String? identity,
  Map<String, String>? parameters,
}) {
  if (maximumProbeCount < 1) {
    throw ArgumentError.value(
        maximumProbeCount, 'maximumProbeCount', 'Must be positive.');
  }
  if (fullTableBehavior.isEmpty) {
    throw ArgumentError.value(
        fullTableBehavior, 'fullTableBehavior', 'Must not be empty.');
  }
  return externalAssociativeMemoryFunctor(
    definitionName: definitionName,
    identity: identity ?? '${definitionName}_HashedProbed',
    capabilities: capabilities,
    parameters: {
      'SEARCH_ARCHITECTURE': '"hashedProbed"',
      'MAX_PROBES': '$maximumProbeCount',
      'FULL_TABLE_BEHAVIOR': '"$fullTableBehavior"',
      ...?parameters,
    },
  );
}
