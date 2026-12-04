// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// recovery_barrier_core.dart
// Protocol-neutral sequencing of a coordinated multi-participant recovery.
//
// 2026 December 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A protocol-neutral sequencer for a multi-participant recovery transaction.
///
/// The parent owns both actions. Asserting `request` while [canRequest] is
/// high latches `requestContext` and the current `participantFailed` bits and
/// begins a transaction. Asserting `complete` while [completionValid] is high
/// ends the transaction and returns the barrier to idle. An action offered
/// while its condition is low is ignored, so a parent may drive `request` and
/// `complete` from a boundary's valid and ready signals.
///
/// A transaction passes through three phases after the request is taken:
///
/// - While quiescing, the barrier waits for every `participantReady` bit to be
///   high in the same cycle. [start] is high in that cycle.
/// - While recovering, [active] is high and each `participantDone` bit is
///   accumulated independently, so participants may finish in different
///   cycles. Done bits presented in the [start] cycle are counted.
/// - While completing, [completionValid] offers [context] until `complete` is
///   taken.
///
/// [canRequest] and [completionValid] depend only on registered state, and
/// [canRequest] is low for the whole transaction, so a `complete` never admits
/// a `request` in the same cycle. [quiesce] is high for the whole transaction
/// and also, combinationally, in the cycle a `request` is offered. [start]
/// depends combinationally on `participantReady`, [failedParticipants] on
/// `participantFailed`, and [completedParticipants] on `participantDone`.
///
/// `participantFailed` bits are accumulated from the taken request until
/// `complete` is taken. [failedParticipants] and [completedParticipants] are
/// zero while idle.
///
/// [context] holds the latched context from the cycle after the request is
/// taken and keeps it after the transaction until the next request is taken.
/// Synchronous reset returns the barrier to idle and clears the context and
/// the accumulated participant bits.
///
/// The barrier deliberately does not define participant actions. A parent can
/// compose cancellation, order-window rewind, map replay, allocator restore,
/// cache invalidation, or other independently implemented recovery mechanisms.
///
/// `ReadyValidRecoveryBarrier` attaches this core to ready/valid boundaries.
/// {@category Flow Control}
class RecoveryBarrier<ContextType extends Logic> extends Module {
  /// Number of coordinated participants.
  final int participantCount;

  /// High while idle, when `request` would begin a transaction.
  Logic get canRequest => output('canRequest');

  /// High while the finished transaction awaits `complete`.
  Logic get completionValid => output('completionValid');

  /// Latched request context, offered with [completionValid].
  late final ContextType context;

  /// High from an offered request through the taken completion.
  Logic get quiesce => output('quiesce');

  /// One-cycle pulse starting every ready participant.
  Logic get start => output('start');

  /// High after start while participant completion is pending.
  Logic get active => output('active');

  /// High in any non-idle recovery phase.
  Logic get busy => output('busy');

  /// Accumulated participant failure bits for the current transaction.
  Logic get failedParticipants => output('failedParticipants');

  /// Participants whose done indication has been observed.
  Logic get completedParticipants => output('completedParticipants');

  /// Creates a recovery barrier driven by `request` and `complete` actions.
  RecoveryBarrier({
    required Logic clk,
    required Logic reset,
    required Logic request,
    required ContextType requestContext,
    required Logic participantReady,
    required Logic participantDone,
    required Logic participantFailed,
    required Logic complete,
    super.name = 'recovery_barrier',
  })  : participantCount = participantReady.width,
        super(
          definitionName: 'RecoveryBarrier_'
              'P${participantReady.width}_W${requestContext.width}_'
              '${payloadShapesIdentity([requestContext])}',
        ) {
    if (participantCount < 1 ||
        participantDone.width != participantCount ||
        participantFailed.width != participantCount) {
      throw ArgumentError(
          'Participant vectors must have the same positive width.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localRequest = addInput('request', request);
    final localRequestContext = addTypedInput('requestContext', requestContext);
    final localParticipantReady =
        addInput('participantReady', participantReady, width: participantCount);
    final localParticipantDone =
        addInput('participantDone', participantDone, width: participantCount);
    final localParticipantFailed = addInput(
        'participantFailed', participantFailed,
        width: participantCount);
    final localComplete = addInput('complete', complete);
    addOutput('canRequest');
    addOutput('completionValid');
    context =
        addTypedPayloadOutput(this, 'recoveryContext', localRequestContext);
    addOutput('quiesce');
    addOutput('start');
    addOutput('active');
    addOutput('busy');
    addOutput('failedParticipants', width: participantCount);
    addOutput('completedParticipants', width: participantCount);

    const idle = 0;
    const quiescing = 1;
    const recovering = 2;
    const completing = 3;
    final phase = Logic(name: '${name}_phase', width: 2);
    final retainedContext =
        localRequestContext.cloneTyped(name: '${name}_retained_context');
    final failures = Logic(name: '${name}_failures', width: participantCount);
    final completed = Logic(name: '${name}_completed', width: participantCount);
    final isIdle = phase.eq(idle);
    final isQuiescing = phase.eq(quiescing);
    final isRecovering = phase.eq(recovering);
    final isCompleting = phase.eq(completing);
    final allReady = localParticipantReady.and();
    final completedAfterUpdates = completed | localParticipantDone;
    final allDone = completedAfterUpdates.and();
    final startNow = isQuiescing & allReady;
    final requestTaken = localRequest & isIdle;
    final completeTaken = localComplete & isCompleting;

    canRequest <= isIdle;
    completionValid <= isCompleting;
    context <= retainedContext;
    // A request offered while busy is ignored, and quiesce is already high.
    quiesce <= ~isIdle | localRequest;
    start <= startNow;
    active <= isRecovering;
    busy <= ~isIdle;
    failedParticipants <=
        mux(isIdle, Const(0, width: participantCount),
            failures | localParticipantFailed);
    completedParticipants <=
        mux(isIdle, Const(0, width: participantCount), completedAfterUpdates);

    Sequential(localClk, reset: localReset, resetValues: {
      phase: idle,
      retainedContext: 0,
      failures: 0,
      completed: 0
    }, [
      If(requestTaken, then: [
        retainedContext < localRequestContext,
        failures < localParticipantFailed,
        completed < 0,
        phase < quiescing
      ]),
      If(isQuiescing, then: [
        failures < failures | localParticipantFailed,
        If(allReady,
            then: [completed < localParticipantDone, phase < recovering])
      ]),
      If(isRecovering, then: [
        failures < failures | localParticipantFailed,
        completed < completedAfterUpdates,
        If(allDone, then: [phase < completing])
      ]),
      If(isCompleting, then: [failures < failures | localParticipantFailed]),
      If(completeTaken, then: [phase < idle, failures < 0, completed < 0])
    ]);
  }
}
