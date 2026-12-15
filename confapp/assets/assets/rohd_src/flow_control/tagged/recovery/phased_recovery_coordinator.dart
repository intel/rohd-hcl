// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// phased_recovery_coordinator.dart
// Reusable participant-acknowledged speculative recovery sequencing.
//
// 2026 September 4
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Recovery phases emitted by [PhasedRecoveryCoordinator].
enum RecoveryPhase {
  /// No recovery is active.
  idle,

  /// Participants must stop accepting new speculative work and drain.
  quiescing,

  /// Participants must cancel the selected speculative suffix.
  canceling,

  /// Participants must restore checkpointed state.
  restoring,

  /// One-cycle completion phase before returning to [RecoveryPhase.idle].
  resuming,
}

String _phasedRecoveryDefinitionName(int participantCount) =>
    'PhasedRecoveryCoordinator_P$participantCount';

/// Coordinates quiesce, cancellation, restoration, and resume phases.
///
/// Each phase advances only after every participant asserts the corresponding
/// acknowledgment mask. This module does not calculate cancellation ranges or
/// restore data; those remain policies of the participating indexed windows,
/// rename maps, allocators, and recovery sequencers.
/// {@category Flow Control}
class PhasedRecoveryCoordinator extends Module {
  /// Number of independently acknowledging participants.
  final int participantCount;

  /// Recovery request.
  late final ReadyValidInterface<Logic> start;

  /// Participant quiesce acknowledgments.
  late final Logic quiescedMask;

  /// Participant cancellation acknowledgments.
  late final Logic canceledMask;

  /// Participant restoration acknowledgments.
  late final Logic restoredMask;

  /// Current recovery phase.
  Logic get phase => output('phase');

  /// High while any recovery phase is active.
  Logic get busy => output('busy');

  /// High while participants must quiesce.
  Logic get quiesce => output('quiesce');

  /// High while participants must cancel speculative state.
  Logic get cancel => output('cancel');

  /// High while participants must restore checkpointed state.
  Logic get restore => output('restore');

  /// High during the one-cycle resume phase.
  Logic get resume => output('resume');

  /// High for the resume completion cycle.
  Logic get done => output('done');

  /// Creates a participant-acknowledged recovery coordinator.
  PhasedRecoveryCoordinator({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<Logic> start,
    required Logic quiescedMask,
    required Logic canceledMask,
    required Logic restoredMask,
    required this.participantCount,
    super.name = 'phased_recovery_coordinator',
  }) : super(
          definitionName: _phasedRecoveryDefinitionName(participantCount),
        ) {
    if (participantCount < 1 ||
        quiescedMask.width != participantCount ||
        canceledMask.width != participantCount ||
        restoredMask.width != participantCount) {
      throw ArgumentError(
          'Participant acknowledgments must match a positive participant '
          'count.');
    }
    start.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.start = addPairInterface(start, PairRole.consumer,
        uniquify: (original) => 'start_$original');
    this.quiescedMask =
        addInput('quiescedMask', quiescedMask, width: participantCount);
    this.canceledMask =
        addInput('canceledMask', canceledMask, width: participantCount);
    this.restoredMask =
        addInput('restoredMask', restoredMask, width: participantCount);

    addOutput('phase', width: max(1, RecoveryPhase.values.length.log2Ceil));
    addOutput('busy');
    addOutput('quiesce');
    addOutput('cancel');
    addOutput('restore');
    addOutput('resume');
    addOutput('done');

    final phaseState = Logic(
        name: '${name}_state',
        width: max(1, RecoveryPhase.values.length.log2Ceil));
    final idle = Const(RecoveryPhase.idle.index, width: phaseState.width);
    final quiescing =
        Const(RecoveryPhase.quiescing.index, width: phaseState.width);
    final canceling =
        Const(RecoveryPhase.canceling.index, width: phaseState.width);
    final restoring =
        Const(RecoveryPhase.restoring.index, width: phaseState.width);
    final resuming =
        Const(RecoveryPhase.resuming.index, width: phaseState.width);
    final allParticipants = Const(
        LogicValue.filled(participantCount, LogicValue.one),
        width: participantCount);
    final allQuiesced = this.quiescedMask.eq(allParticipants);
    final allCanceled = this.canceledMask.eq(allParticipants);
    final allRestored = this.restoredMask.eq(allParticipants);

    this.start.ready <= phaseState.eq(idle);
    phase <= phaseState;
    busy <= ~phaseState.eq(idle);
    quiesce <= phaseState.eq(quiescing);
    cancel <= phaseState.eq(canceling);
    restore <= phaseState.eq(restoring);
    resume <= phaseState.eq(resuming);
    done <= phaseState.eq(resuming);

    var nextState = phaseState;
    nextState =
        mux(phaseState.eq(idle) & this.start.accepted, quiescing, nextState);
    nextState =
        mux(phaseState.eq(quiescing) & allQuiesced, canceling, nextState);
    nextState =
        mux(phaseState.eq(canceling) & allCanceled, restoring, nextState);
    nextState =
        mux(phaseState.eq(restoring) & allRestored, resuming, nextState);
    nextState = mux(phaseState.eq(resuming), idle, nextState);

    Sequential(localClk, reset: localReset, resetValues: {
      phaseState: 0
    }, [
      phaseState < nextState,
    ]);
  }
}
