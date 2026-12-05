// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// recovery_participant_boundary.dart
// Protocol-neutral recovery participant status composition.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// One participant's status for a recovery barrier.
///
/// The fields retain the barrier's ready, done, and failure semantics without
/// imposing any policy on how a participant reaches those states.
class RecoveryBarrierParticipantStatus extends LogicStructure {
  /// Indicates that the participant can begin recovery.
  Logic get ready => elements[0];

  /// Indicates that the participant has completed recovery.
  Logic get done => elements[1];

  /// Indicates that the participant failed during recovery.
  Logic get failed => elements[2];

  /// Creates one recovery participant status.
  RecoveryBarrierParticipantStatus({
    required Logic ready,
    required Logic done,
    required Logic failed,
    String name = 'recoveryParticipant',
  }) : super([ready, done, failed], name: name) {
    if ([ready, done, failed].any((signal) => signal.width != 1)) {
      throw ArgumentError(
        'Recovery participant status signals must be one bit.',
      );
    }
  }

  RecoveryBarrierParticipantStatus._clone(
    LogicStructure original,
    String? name,
  ) : super(
          original.elements.map((element) => element.cloneTyped()).toList(),
          name: name ?? original.name,
        );

  @override
  RecoveryBarrierParticipantStatus clone({String? name}) =>
      RecoveryBarrierParticipantStatus._clone(this, name);
}

/// Packs typed recovery participant statuses into ordered masks.
///
/// This combinational boundary establishes participant ordering and keeps a
/// parent module from hand-building parallel ready, done, and failure vectors.
/// It retains no status and imposes no transport protocol.
///
/// {@category Flow Control}
class RecoveryParticipantBoundary extends Module {
  /// Number of participants represented by the masks.
  final int participantCount;

  /// Participant input ports in mask-bit order.
  late final List<RecoveryBarrierParticipantStatus> participants;

  /// Ready indications in participant order.
  Logic get participantReady => output('participantReady');

  /// Done indications in participant order.
  Logic get participantDone => output('participantDone');

  /// Failure indications in participant order.
  Logic get participantFailed => output('participantFailed');

  /// Creates a protocol-neutral participant status boundary.
  RecoveryParticipantBoundary({
    required List<RecoveryBarrierParticipantStatus> participants,
    super.name = 'recovery_participants',
  })  : participantCount = participants.length,
        super(
          definitionName: 'RecoveryParticipantBoundary_'
              'P${participants.length}_${payloadShapesIdentity(participants)}',
        ) {
    if (participants.isEmpty) {
      throw ArgumentError.value(
        participants,
        'participants',
        'Must not be empty.',
      );
    }
    this.participants = [
      for (var index = 0; index < participants.length; index++)
        addTypedInput('participant$index', participants[index]),
    ];
    addOutput('participantReady', width: participantCount);
    addOutput('participantDone', width: participantCount);
    addOutput('participantFailed', width: participantCount);
    participantReady <=
        [for (final participant in this.participants) participant.ready]
            .rconcat();
    participantDone <=
        [for (final participant in this.participants) participant.done]
            .rconcat();
    participantFailed <=
        [for (final participant in this.participants) participant.failed]
            .rconcat();
  }
}
