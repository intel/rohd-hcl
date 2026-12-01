// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_recovery_barrier.dart
// Quiesce, start, completion, and acknowledgement for coordinated recovery.
//
// 2026 August 31
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Coordinates a multi-participant recovery transaction.
///
/// An accepted [request] latches its context and holds [quiesce] high. Once all
/// `participantReady` bits are high, [start] pulses for one cycle. [active]
/// remains high until every `participantDone` bit has been observed. Done bits
/// are accumulated independently, so participants may finish in different
/// cycles. [completion] then offers the original context irrevocably and
/// quiesce remains asserted until that completion is accepted.
///
/// The barrier deliberately does not define participant actions. A backend can
/// compose cancellation, order-window rewind, map replay, allocator restore,
/// cache invalidation, or other independently implemented recovery mechanisms.
/// {@category Flow Control}
class ReadyValidRecoveryBarrier<ContextType extends Logic> extends Module {
  /// Number of coordinated participants.
  final int participantCount;

  /// Recovery request and associated policy-defined context.
  late final ReadyValidInterface<ContextType> request;

  /// Acknowledged completion carrying the original request context.
  late final IrrevocableReadyValidInterface<ContextType> completion;

  /// Latched context visible throughout quiesce and recovery.
  late final ContextType context;

  /// High from a pending request through accepted completion.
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

  /// Creates a coordinated recovery barrier.
  ReadyValidRecoveryBarrier(
      {required Logic clk,
      required Logic reset,
      required ReadyValidInterface<ContextType> request,
      required Logic participantReady,
      required Logic participantDone,
      required Logic participantFailed,
      required ReadyValidInterface<ContextType> completion,
      super.name = 'ready_valid_recovery_barrier'})
      : participantCount = participantReady.width,
        super(
            definitionName: 'ReadyValidRecoveryBarrier_'
                'P${participantReady.width}_W${request.data.width}_'
                '${request.data.name}_'
                '${payloadShapesIdentity([request.data, completion.data])}') {
    if (participantCount < 1 ||
        participantDone.width != participantCount ||
        participantFailed.width != participantCount ||
        completion.data.width != request.data.width) {
      throw ArgumentError(
          'Participant vectors and request/completion contexts must match.');
    }
    if (!rohdPayloadsCompatible([request.data, completion.data],
        ignoreConstantNames: true)) {
      throw ArgumentError(
          'Request and completion contexts must be compatible.');
    }
    request.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    completion.requireConsumerComposableWith(ReadyValidContract.irrevocable,
        providerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localParticipantReady =
        addInput('participantReady', participantReady, width: participantCount);
    final localParticipantDone =
        addInput('participantDone', participantDone, width: participantCount);
    final localParticipantFailed = addInput(
        'participantFailed', participantFailed,
        width: participantCount);
    this.request = addPairInterface(request, PairRole.consumer,
        uniquify: (original) => 'request_$original');
    this.completion = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<ContextType>(
          cloneInterfacePayload(completion.data)),
      completion,
      PairRole.provider,
      uniquify: (original) => 'completion_$original',
    );
    context = addTypedPayloadOutput(this, 'recoveryContext', this.request.data);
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
        this.request.data.cloneTyped(name: '${name}_retained_context');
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

    this.request.ready <= isIdle;
    this.completion.valid <= isCompleting;
    this.completion.data <= retainedContext;
    context <= retainedContext;
    quiesce <= ~isIdle | this.request.valid;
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
      If(this.request.accepted, then: [
        retainedContext < this.request.data,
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
      If(this.completion.accepted,
          then: [phase < idle, failures < 0, completed < 0])
    ]);
  }
}
