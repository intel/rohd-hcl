// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// precise_commit.dart
// Typed precise retirement side effects and trap normalization.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/tagged_lifecycle.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Side effects and recovery metadata for one precisely retired operation.
///
/// The flags identify independently consumed effects. Payload fields remain
/// policy-neutral so integer, floating-point, vector, CSR, and memory domains
/// can share one ordered commit contract.
class PreciseCommitEvent<MetadataType extends Logic> extends LogicStructure {
  /// Caller-defined retired-operation metadata.
  MetadataType get metadata => elements[0] as MetadataType;

  /// High when the architectural rename map must be updated.
  Logic get architecturalWrite => elements[1];

  /// Logical destination of [architecturalWrite].
  Logic get logicalDestination => elements[2];

  /// New physical destination of [architecturalWrite].
  Logic get physicalDestination => elements[3];

  /// Previous physical destination eligible for release.
  Logic get stalePhysicalDestination => elements[4];

  /// High when [stalePhysicalDestination] must be released.
  Logic get staleRelease => elements[5];

  /// High when an ordered store becomes committed.
  Logic get storeCommit => elements[6];

  /// Store queue or memory-order identity.
  Logic get storeTag => elements[7];

  /// Caller-defined architectural status domains to update.
  Logic get statusWriteMask => elements[8];

  /// High when a synchronous precise trap is taken.
  Logic get trap => elements[9];

  /// High when an interrupt is taken between retired operations.
  Logic get interrupt => elements[10];

  /// Trap or interrupt cause.
  Logic get cause => elements[11];

  /// Trap value or exception-specific payload.
  Logic get trapValue => elements[12];

  /// High when control flow redirects after this event.
  Logic get redirect => elements[13];

  /// Redirect target address.
  Logic get redirectTarget => elements[14];

  /// Width of [logicalDestination].
  final int logicalDestinationWidth;

  /// Width of physical destination fields.
  final int physicalDestinationWidth;

  /// Width of [storeTag].
  final int storeTagWidth;

  /// Width of [statusWriteMask].
  final int statusDomainCount;

  /// Width of [cause].
  final int causeWidth;

  /// Width of [trapValue] and [redirectTarget].
  final int addressWidth;

  /// Creates a precise commit event.
  PreciseCommitEvent(
    MetadataType metadata, {
    required this.logicalDestinationWidth,
    required this.physicalDestinationWidth,
    required this.storeTagWidth,
    required this.statusDomainCount,
    required this.causeWidth,
    required this.addressWidth,
    String? name,
  }) : super([
          metadata,
          Logic(name: 'architecturalWrite'),
          Logic(name: 'logicalDestination', width: logicalDestinationWidth),
          Logic(name: 'physicalDestination', width: physicalDestinationWidth),
          Logic(
              name: 'stalePhysicalDestination',
              width: physicalDestinationWidth),
          Logic(name: 'staleRelease'),
          Logic(name: 'storeCommit'),
          Logic(name: 'storeTag', width: storeTagWidth),
          Logic(name: 'statusWriteMask', width: statusDomainCount),
          Logic(name: 'trap'),
          Logic(name: 'interrupt'),
          Logic(name: 'cause', width: causeWidth),
          Logic(name: 'trapValue', width: addressWidth),
          Logic(name: 'redirect'),
          Logic(name: 'redirectTarget', width: addressWidth),
        ], name: name ?? '${metadata.name}_precise_commit') {
    if (logicalDestinationWidth < 1 ||
        physicalDestinationWidth < 1 ||
        storeTagWidth < 1 ||
        statusDomainCount < 1 ||
        causeWidth < 1 ||
        addressWidth < 1) {
      throw ArgumentError('Precise commit widths must be positive.');
    }
  }

  PreciseCommitEvent._clone(
    LogicStructure original,
    this.logicalDestinationWidth,
    this.physicalDestinationWidth,
    this.storeTagWidth,
    this.statusDomainCount,
    this.causeWidth,
    this.addressWidth,
    String? name,
  ) : super(original.elements.map((element) => element.cloneTyped()).toList(),
            name: name ?? original.name);

  @override
  PreciseCommitEvent<MetadataType> clone({String? name}) =>
      PreciseCommitEvent<MetadataType>._clone(
        this,
        logicalDestinationWidth,
        physicalDestinationWidth,
        storeTagWidth,
        statusDomainCount,
        causeWidth,
        addressWidth,
        name,
      );
}

/// Suppresses normal side effects when a precise trap or interrupt is taken.
///
/// Trap metadata, redirect state, and caller metadata pass through unchanged.
/// This gate does not choose causes or redirect targets; it only enforces that
/// a faulting event cannot also update rename, free-list, store, or status
/// state.
class PreciseCommitEffectGate<MetadataType extends Logic> extends Module {
  /// Commit event with precise side-effect suppression applied.
  late final PreciseCommitEvent<MetadataType> normalized;

  /// High when normal effects are suppressed.
  Logic get suppressNormalEffects => output('suppressNormalEffects');

  /// Creates a precise commit side-effect gate.
  PreciseCommitEffectGate(
    PreciseCommitEvent<MetadataType> candidate, {
    super.name = 'precise_commit_effect_gate',
  }) : super(
          definitionName: 'PreciseCommitEffectGate_'
              'M${candidate.metadata.width}_'
              'L${candidate.logicalDestinationWidth}_'
              'P${candidate.physicalDestinationWidth}_'
              'S${candidate.storeTagWidth}_D${candidate.statusDomainCount}_'
              'C${candidate.causeWidth}_A${candidate.addressWidth}_'
              '${payloadShapeIdentity(candidate)}',
        ) {
    final localCandidate = addTypedInput('candidate', candidate);
    normalized = addTypedPayloadOutput(this, 'normalized', localCandidate);
    addOutput('suppressNormalEffects');

    final suppress = localCandidate.trap | localCandidate.interrupt;
    suppressNormalEffects <= suppress;
    normalized.metadata <= localCandidate.metadata;
    normalized.architecturalWrite <=
        localCandidate.architecturalWrite & ~suppress;
    normalized.logicalDestination <= localCandidate.logicalDestination;
    normalized.physicalDestination <= localCandidate.physicalDestination;
    normalized.stalePhysicalDestination <=
        localCandidate.stalePhysicalDestination;
    normalized.staleRelease <= localCandidate.staleRelease & ~suppress;
    normalized.storeCommit <= localCandidate.storeCommit & ~suppress;
    normalized.storeTag <= localCandidate.storeTag;
    normalized.statusWriteMask <=
        mux(suppress, Const(0, width: localCandidate.statusWriteMask.width),
            localCandidate.statusWriteMask);
    normalized.trap <= localCandidate.trap;
    normalized.interrupt <= localCandidate.interrupt;
    normalized.cause <= localCandidate.cause;
    normalized.trapValue <= localCandidate.trapValue;
    normalized.redirect <= localCandidate.redirect | suppress;
    normalized.redirectTarget <= localCandidate.redirectTarget;
  }
}

/// Authorizes store-queue commit only for an accepted precise store effect.
///
/// The caller supplies `isStore` because execution-class policy belongs to the
/// architecture. This boundary owns the transport invariant that a trap or
/// interrupt cannot authorize an external store and that retirement waits for
/// the selected store-queue consumer exactly when a store commit is required.
class PreciseStoreCommitBoundary<MetadataType extends Logic> extends Module {
  /// Precise retirement event consumed by this boundary.
  late final ReadyValidInterface<PreciseCommitEvent<MetadataType>> commit;

  /// Store queue identity authorized to drain.
  late final ReadyValidInterface<TagRelease> storeCommit;

  /// Normalizes side effects before evaluating the store policy.
  late final PreciseCommitEffectGate<MetadataType> effectGate;

  /// High for an accepted store-commit request rejected by `isStore`.
  Logic get invalidStoreCommit => output('invalidStoreCommit');

  /// Creates a precise retirement to store-commit adapter.
  ///
  /// [storePredicateName] identifies the hardware generated by [isStore].
  PreciseStoreCommitBoundary({
    required ReadyValidInterface<PreciseCommitEvent<MetadataType>> commit,
    required ReadyValidInterface<TagRelease> storeCommit,
    required Logic Function(PreciseCommitEvent<MetadataType> normalized)
        isStore,
    required String storePredicateName,
    super.name = 'precise_store_commit_boundary',
  }) : super(
          definitionName: 'PreciseStoreCommitBoundary_'
              'M${commit.data.metadata.width}_S${commit.data.storeTagWidth}_'
              '${readableSchemaName(storePredicateName)}_'
              '${payloadShapesIdentity([commit.data, storeCommit.data])}',
        ) {
    if (storePredicateName.trim().isEmpty) {
      throw ArgumentError.value(storePredicateName, 'storePredicateName',
          'A store predicate needs a nonempty name.');
    }
    if (storeCommit.data.tag.width != commit.data.storeTagWidth) {
      throw ArgumentError(
          'Store-commit tag width must match the precise event store tag.');
    }
    this.commit = addPairInterface(commit, PairRole.consumer,
        uniquify: (original) => 'commit_$original');
    this.storeCommit = addPairInterface(storeCommit, PairRole.provider,
        uniquify: (original) => 'storeCommit_$original');
    final invalidStoreCommitOutput = addOutput('invalidStoreCommit');

    effectGate = PreciseCommitEffectGate<MetadataType>(
      this.commit.data,
      name: 'precise_store_commit_effect_gate',
    );
    final normalized = effectGate.normalized;
    final storeOperation = isStore(normalized);
    final commitRequired = normalized.storeCommit & storeOperation;
    this.commit.ready <= mux(commitRequired, this.storeCommit.ready, Const(1));
    this.storeCommit.valid <= this.commit.valid & commitRequired;
    this.storeCommit.data.tag <= normalized.storeTag;
    invalidStoreCommitOutput <=
        this.commit.accepted & normalized.storeCommit & ~storeOperation;
  }
}

/// Context retained while speculative recovery progresses.
class SpeculativeRecoveryContext extends LogicStructure {
  /// High when [checkpoint] selects a captured state snapshot.
  Logic get checkpointValid => elements[0];

  /// Checkpoint identity selected for restoration.
  Logic get checkpoint => elements[1];

  /// Youngest retained order tag after suffix cancellation.
  Logic get retainedTail => elements[2];

  /// Redirect target address.
  Logic get redirectTarget => elements[3];

  /// Trap, interrupt, or redirect cause.
  Logic get cause => elements[4];

  /// Trap value or redirect-specific payload.
  Logic get trapValue => elements[5];

  /// High when recovery was initiated by a synchronous trap.
  Logic get trap => elements[6];

  /// High when recovery was initiated by an interrupt.
  Logic get interrupt => elements[7];

  /// Width of [checkpoint].
  final int checkpointWidth;

  /// Width of [retainedTail].
  final int orderTagWidth;

  /// Width of addresses and [trapValue].
  final int addressWidth;

  /// Width of [cause].
  final int causeWidth;

  /// Creates speculative recovery context.
  SpeculativeRecoveryContext({
    required this.checkpointWidth,
    required this.orderTagWidth,
    required this.addressWidth,
    required this.causeWidth,
    String? name,
  }) : super([
          Logic(name: 'checkpointValid'),
          Logic(name: 'checkpoint', width: checkpointWidth),
          Logic(name: 'retainedTail', width: orderTagWidth),
          Logic(name: 'redirectTarget', width: addressWidth),
          Logic(name: 'cause', width: causeWidth),
          Logic(name: 'trapValue', width: addressWidth),
          Logic(name: 'trap'),
          Logic(name: 'interrupt'),
        ], name: name ?? 'speculative_recovery_context') {
    if (checkpointWidth < 1 ||
        orderTagWidth < 1 ||
        addressWidth < 1 ||
        causeWidth < 1) {
      throw ArgumentError('Recovery context widths must be positive.');
    }
  }

  SpeculativeRecoveryContext._clone(
    LogicStructure original,
    this.checkpointWidth,
    this.orderTagWidth,
    this.addressWidth,
    this.causeWidth,
    String? name,
  ) : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  SpeculativeRecoveryContext clone({String? name}) =>
      SpeculativeRecoveryContext._clone(
        this,
        checkpointWidth,
        orderTagWidth,
        addressWidth,
        causeWidth,
        name,
      );
}
