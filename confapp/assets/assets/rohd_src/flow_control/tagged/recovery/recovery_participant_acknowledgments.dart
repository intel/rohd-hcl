// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// recovery_participant_acknowledgments.dart
// Typed composition of phased recovery participant acknowledgments.
//
// 2026 September 6
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// One participant's acknowledgments for a phased recovery transaction.
///
/// [quiesced] indicates that the participant has stopped accepting speculative
/// work, [canceled] indicates that the selected speculative state is gone, and
/// [restored] indicates that checkpointed state has been applied. [failed] is
/// an optional diagnostic indication for recovery compositions that surface
/// participant failures.
class RecoveryParticipantStatus extends LogicStructure {
  /// Acknowledgment that speculative work has quiesced.
  Logic get quiesced => elements[0];

  /// Acknowledgment that speculative state cancellation has completed.
  Logic get canceled => elements[1];

  /// Acknowledgment that checkpointed state restoration has completed.
  Logic get restored => elements[2];

  /// Participant recovery failure indication.
  Logic get failed => elements[3];

  /// Creates one phased recovery participant status.
  RecoveryParticipantStatus({
    required Logic quiesced,
    required Logic canceled,
    required Logic restored,
    Logic? failed,
    String name = 'recoveryParticipant',
  }) : super(
          [
            quiesced,
            canceled,
            restored,
            failed ?? Logic(name: '${name}_failed'),
          ],
          name: name,
        ) {
    if ([quiesced, canceled, restored, failed]
        .whereType<Logic>()
        .any((signal) => signal.width != 1)) {
      throw ArgumentError(
          'Recovery participant acknowledgments must be one bit.');
    }
    if (failed == null) {
      this.failed <= Const(0);
    }
  }

  RecoveryParticipantStatus._clone(LogicStructure original, String? name)
      : super(
          original.elements.map((element) => element.cloneTyped()).toList(),
          name: name ?? original.name,
        );

  @override
  RecoveryParticipantStatus clone({String? name}) =>
      RecoveryParticipantStatus._clone(this, name);
}

/// Collects typed phased recovery participant statuses into acknowledgment
/// masks.
///
/// The component is combinational and does not prescribe participant state
/// transitions. It only establishes a stable participant ordering and exposes
/// masks suitable for [PhasedRecoveryCoordinator] or backend diagnostics.
///
/// {@category Flow Control}
class RecoveryParticipantAcknowledgmentBoundary extends Module {
  /// Number of participants represented by the masks.
  final int participantCount;

  /// Participant inputs in mask-bit order.
  late final List<RecoveryParticipantStatus> participants;

  /// Quiesce acknowledgments in participant order.
  Logic get quiescedMask => output('quiescedMask');

  /// Cancellation acknowledgments in participant order.
  Logic get canceledMask => output('canceledMask');

  /// Restore acknowledgments in participant order.
  Logic get restoredMask => output('restoredMask');

  /// Failure indications in participant order.
  Logic get failedMask => output('failedMask');

  /// Creates a typed participant acknowledgment boundary.
  RecoveryParticipantAcknowledgmentBoundary({
    required List<RecoveryParticipantStatus> participants,
    super.name = 'recovery_participant_acknowledgments',
  })  : participantCount = participants.length,
        super(
          definitionName: 'RecoveryParticipantAcknowledgments_'
              'P${participants.length}_${payloadShapesIdentity(participants)}',
        ) {
    if (participants.isEmpty) {
      throw ArgumentError.value(
          participants, 'participants', 'Must not be empty.');
    }
    this.participants = [
      for (var index = 0; index < participants.length; index++)
        addTypedInput(
          'participant$index',
          participants[index],
        ),
    ];
    addOutput('quiescedMask', width: participantCount);
    addOutput('canceledMask', width: participantCount);
    addOutput('restoredMask', width: participantCount);
    addOutput('failedMask', width: participantCount);
    quiescedMask <=
        [for (final participant in this.participants) participant.quiesced]
            .rconcat();
    canceledMask <=
        [for (final participant in this.participants) participant.canceled]
            .rconcat();
    restoredMask <=
        [for (final participant in this.participants) participant.restored]
            .rconcat();
    failedMask <=
        [for (final participant in this.participants) participant.failed]
            .rconcat();
  }
}
