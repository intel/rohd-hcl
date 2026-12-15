// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synchronous_parallel_associative_memory.dart
// Fixed-latency parallel-flop associative memory.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/memory/associative/associative_memory.dart';
import 'package:rohd_hcl/src/memory/associative/associative_memory_contract.dart';
import 'package:rohd_hcl/src/memory/associative/synchronous_associative_memory_model.dart';
import 'package:rohd_hcl/src/memory/associative/typed_parallel_associative_memory.dart'
    as typed;

/// A fixed-latency associative memory backed by parallel flop storage.
///
/// Lookup-before-update captures the combinational result on the request edge.
/// Lookup-after-update first registers the request, allowing storage updates
/// from that edge to become visible before matching. Additional pipeline stages
/// preserve one lookup per port per cycle at any positive fixed latency.
/// {@category Memory}
class SynchronousParallelAssociativeMemory<KeyType extends Logic>
    extends SynchronousAssociativeMemory<KeyType> {
  /// Parallel storage and combinational matching implementation.
  late final typed.ParallelAssociativeMemory<KeyType> storage;

  /// Creates a fixed-latency parallel-flop associative memory.
  SynchronousParallelAssociativeMemory({
    required super.clk,
    required super.reset,
    required List<AssociativeUpdatePortInterface> updatePorts,
    required List<SynchronousAssociativeLookupPortInterface> lookupPorts,
    required super.entryCount,
    required super.contract,
    super.name = 'synchronous_parallel_associative_memory',
  }) : super(
          updatePorts: updatePorts,
          lookupPorts: lookupPorts,
          definitionName: 'SynchronousParallelAssociativeMemory_'
              'U${updatePorts.length}_Q${lookupPorts.length}_E${entryCount}_'
              'K${lookupPorts.first.keyWidth}_L${contract.lookupLatency}_'
              '${contract.lookupUpdatePolicy.name}_'
              '${contract.matchSelection.name}_'
              '${contract.updateCollisionPolicy.name}_'
              '${contract.resultShape.name}',
        ) {
    if (contract.implementationKind !=
        AssociativeMemoryImplementationKind.synthesizable) {
      throw ArgumentError('SynchronousParallelAssociativeMemory requires a '
          'synthesizable contract.');
    }
    if (updateLatency != 0) {
      throw ArgumentError('SynchronousParallelAssociativeMemory commits '
          'updates on the sampling edge.');
    }
    if (contract.duplicateKeyPolicy != AssociativeDuplicateKeyPolicy.allow) {
      throw ArgumentError('SynchronousParallelAssociativeMemory does not '
          'enforce unique keys.');
    }
    if (contract.lookupUpdatePolicy ==
        AssociativeLookupUpdatePolicy.undefined) {
      throw ArgumentError('SynchronousParallelAssociativeMemory requires an '
          'explicit lookup/update policy.');
    }
    if (contract.updateCollisionPolicy ==
        AssociativeUpdateCollisionPolicy.disallow) {
      throw ArgumentError('SynchronousParallelAssociativeMemory requires '
          'deterministic update-port precedence.');
    }
    if (contract.resetBehavior !=
        AssociativeMemoryResetBehavior.clearValidity) {
      throw ArgumentError('SynchronousParallelAssociativeMemory clears entry '
          'validity on reset.');
    }

    _buildLogic();
  }

  Logic _delay(Logic signal, int cycles, String signalName) {
    var delayed = signal;
    for (var stage = 0; stage < cycles; stage++) {
      delayed =
          flop(clk, delayed, reset: reset).named('${signalName}_stage_$stage');
    }
    return delayed;
  }

  void _buildLogic() {
    final combinationalLookups = <AssociativeLookupPortInterface>[];
    final lookupAfterUpdate = contract.lookupUpdatePolicy ==
        AssociativeLookupUpdatePolicy.lookupAfterUpdate;

    for (var index = 0; index < localLookups.length; index++) {
      final lookup =
          localLookups[index] as SynchronousAssociativeLookupPortInterface;
      // Preserve the caller's key schema at the inner storage boundary.
      final combinationalLookup = TypedAssociativeLookupPortInterface(
        lookup.key,
        indexWidth: indexWidth,
        matchEntryCount: contract.resultShape ==
                AssociativeResultShape.matchVectorAndSelectedIndex
            ? entryCount
            : null,
      );
      combinationalLookup.en <=
          (lookupAfterUpdate
              ? _delay(lookup.en, 1, '${name}_lookup_${index}_request_valid')
              : lookup.en);
      combinationalLookup.key <=
          (lookupAfterUpdate
              ? _delay(lookup.key, 1, '${name}_lookup_${index}_request_key')
              : lookup.key);
      combinationalLookups.add(combinationalLookup);
    }

    final combinationalContract = AssociativeMemoryContract(
      lookupLatency: 0,
      updateLatency: 0,
      duplicateKeyPolicy: contract.duplicateKeyPolicy,
      matchSelection: contract.matchSelection,
      resultShape: contract.resultShape,
      lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
      updateCollisionPolicy: contract.updateCollisionPolicy,
      resetBehavior: contract.resetBehavior,
      implementationKind: contract.implementationKind,
    );
    storage = typed.ParallelAssociativeMemory<KeyType>(
      clk: clk,
      reset: reset,
      updatePorts: localUpdates,
      lookupPorts: combinationalLookups,
      entryCount: entryCount,
      contract: combinationalContract,
      name: '${name}_storage',
    );

    final responseDelay = lookupLatency - (lookupAfterUpdate ? 1 : 0);
    for (var index = 0; index < localLookups.length; index++) {
      final lookup =
          localLookups[index] as SynchronousAssociativeLookupPortInterface;
      final combinationalLookup = combinationalLookups[index];
      lookup.valid <=
          _delay(lookup.en, lookupLatency, '${name}_lookup_${index}_valid');
      lookup.hit <=
          _delay(combinationalLookup.hit, responseDelay,
              '${name}_lookup_${index}_hit');
      lookup.index <=
          _delay(combinationalLookup.index, responseDelay,
              '${name}_lookup_${index}_index');
      if (contract.resultShape ==
          AssociativeResultShape.matchVectorAndSelectedIndex) {
        lookup.matchVector!.gets(_delay(
          combinationalLookup.matchVector!,
          responseDelay,
          '${name}_lookup_${index}_match_vector',
        ));
      } else {
        lookup.matchVector?.gets(Const(0, width: lookup.matchEntryCount));
      }
    }
  }
}

/// Builds a [SynchronousParallelAssociativeMemory] for a resolved contract.
AssociativeMemory synchronousParallelAssociativeMemoryBuilder({
  required Logic clk,
  required Logic reset,
  required List<AssociativeUpdatePortInterface> updatePorts,
  required List<AssociativeLookupPortInterface> lookupPorts,
  required AssociativeMemoryRequest request,
  required AssociativeMemoryContract contract,
  required String name,
}) {
  if (lookupPorts
      .any((lookup) => lookup is! SynchronousAssociativeLookupPortInterface)) {
    throw ArgumentError('Positive-latency parallel associative memory requires '
        'synchronous lookup ports.');
  }
  return SynchronousParallelAssociativeMemory(
    clk: clk,
    reset: reset,
    updatePorts: updatePorts,
    lookupPorts: lookupPorts.cast<SynchronousAssociativeLookupPortInterface>(),
    entryCount: request.entryCount,
    contract: contract,
    name: name,
  );
}

/// Synthesizable fixed-latency parallel-flop associative-memory functor.
const synchronousParallelAssociativeMemoryFunctor = AssociativeMemoryFunctor(
  identity: 'synchronousParallelFlops',
  modelImplementation: synchronousAssociativeMemoryModelFunctor,
  capabilities: AssociativeMemoryCapabilities.immutable(
    minimumLookupLatency: 1,
    supportedDuplicateKeyPolicies: {AssociativeDuplicateKeyPolicy.allow},
    supportedMatchSelections: {
      AssociativeMatchSelection.lowestIndex,
      AssociativeMatchSelection.highestIndex
    },
    supportedResultShapes: {
      AssociativeResultShape.selectedIndex,
      AssociativeResultShape.matchVectorAndSelectedIndex
    },
    supportedLookupUpdatePolicies: {
      AssociativeLookupUpdatePolicy.lookupBeforeUpdate,
      AssociativeLookupUpdatePolicy.lookupAfterUpdate
    },
    supportedUpdateCollisionPolicies: {
      AssociativeUpdateCollisionPolicy.lowestPortWins,
      AssociativeUpdateCollisionPolicy.highestPortWins
    },
    resetBehavior: AssociativeMemoryResetBehavior.clearValidity,
    implementationKind: AssociativeMemoryImplementationKind.synthesizable,
    sustainsOneLookupPerPortPerCycle: true,
  ),
  build: synchronousParallelAssociativeMemoryBuilder,
);
