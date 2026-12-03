// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// recovery_participant_acknowledgments_test.dart
// Tests for Recovery Participant Acknowledgments.
//
// 2026 September 6
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('packs phased participant acknowledgments in stable order', () async {
    final first = RecoveryParticipantStatus(
      quiesced: Logic(name: 'firstQuiesced'),
      canceled: Logic(name: 'firstCanceled'),
      restored: Logic(name: 'firstRestored'),
      failed: Logic(name: 'firstFailed'),
      name: 'firstParticipant',
    );
    final second = RecoveryParticipantStatus(
      quiesced: Logic(name: 'secondQuiesced'),
      canceled: Logic(name: 'secondCanceled'),
      restored: Logic(name: 'secondRestored'),
      name: 'secondParticipant',
    );
    final boundary = RecoveryParticipantAcknowledgmentBoundary(
      participants: [first, second],
    );
    await boundary.build();

    first.quiesced.inject(1);
    first.canceled.inject(0);
    first.restored.inject(1);
    first.failed.inject(1);
    second.quiesced.inject(0);
    second.canceled.inject(1);
    second.restored.inject(1);
    await Simulator.tick();

    expect(boundary.participantCount, 2);
    expect(boundary.quiescedMask.value.toInt(), 1);
    expect(boundary.canceledMask.value.toInt(), 2);
    expect(boundary.restoredMask.value.toInt(), 3);
    expect(boundary.failedMask.value.toInt(), 1);
  });

  test('rejects non-scalar participant acknowledgments', () {
    expect(
      () => RecoveryParticipantStatus(
        quiesced: Logic(width: 2),
        canceled: Logic(),
        restored: Logic(),
      ),
      throwsArgumentError,
    );
  });
}
