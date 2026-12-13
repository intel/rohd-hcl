// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// recovery_participant_boundary_test.dart
// Tests protocol-neutral recovery participant status composition.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _StatusBit extends Logic implements PayloadShapeMetadata {
  @override
  final String payloadShapeMetadata;
  final bool badClone;

  _StatusBit(this.payloadShapeMetadata, {this.badClone = false, super.name});

  @override
  _StatusBit clone({String? name}) =>
      _StatusBit(badClone ? 'changed' : payloadShapeMetadata,
          name: name ?? this.name);
}

void main() {
  tearDown(Simulator.reset);

  test('packs participant status in stable order', () async {
    final first = RecoveryBarrierParticipantStatus(
      ready: Logic(name: 'firstReady'),
      done: Logic(name: 'firstDone'),
      failed: Logic(name: 'firstFailed'),
      name: 'firstParticipant',
    );
    final second = RecoveryBarrierParticipantStatus(
      ready: Logic(name: 'secondReady'),
      done: Logic(name: 'secondDone'),
      failed: Logic(name: 'secondFailed'),
      name: 'secondParticipant',
    );
    final boundary = RecoveryParticipantBoundary(
      participants: [first, second],
    );
    await boundary.build();

    first.ready.inject(1);
    first.done.inject(0);
    first.failed.inject(1);
    second.ready.inject(0);
    second.done.inject(1);
    second.failed.inject(0);
    await Simulator.tick();

    expect(boundary.participantCount, 2);
    expect(boundary.participantReady.value.toInt(), 1);
    expect(boundary.participantDone.value.toInt(), 2);
    expect(boundary.participantFailed.value.toInt(), 1);
  });

  test('rejects non-scalar participant status signals', () {
    expect(
      () => RecoveryBarrierParticipantStatus(
        ready: Logic(width: 2),
        done: Logic(),
        failed: Logic(),
      ),
      throwsArgumentError,
    );
  });

  test('status clones and boundary identities preserve field schemas', () {
    RecoveryBarrierParticipantStatus status(String domain,
            {bool badClone = false}) =>
        RecoveryBarrierParticipantStatus(
          ready: _StatusBit(domain, name: 'ready', badClone: badClone),
          done: Logic(name: 'done'),
          failed: Logic(name: 'failed'),
        );
    expect(status('a').clone().ready, isA<_StatusBit>());
    expect(
        () => status('a', badClone: true).clone(), throwsA(isA<Exception>()));
    expect(
        RecoveryParticipantBoundary(participants: [status('a')]).definitionName,
        equals(RecoveryParticipantBoundary(participants: [status('b')])
            .definitionName));
  });

  test('builds beneath a parent-owned hardware boundary', () async {
    final harness = _RecoveryParticipantHarness(
      Logic(),
      Logic(),
      Logic(),
      Logic(),
      Logic(),
      Logic(),
    );
    await harness.build();

    expect(
      harness.outputs.keys,
      containsAll(['participantReady', 'participantDone', 'participantFailed']),
    );
    expect(
      harness.dumpSystemVerilog(),
      contains('module RecoveryParticipantBoundary_P2'),
    );
  });
}

class _RecoveryParticipantHarness extends Module {
  _RecoveryParticipantHarness(
    Logic ready0,
    Logic done0,
    Logic failed0,
    Logic ready1,
    Logic done1,
    Logic failed1,
  ) : super(definitionName: 'RecoveryParticipantHarness') {
    ready0 = addInput('ready0', ready0);
    done0 = addInput('done0', done0);
    failed0 = addInput('failed0', failed0);
    ready1 = addInput('ready1', ready1);
    done1 = addInput('done1', done1);
    failed1 = addInput('failed1', failed1);
    final boundary = RecoveryParticipantBoundary(
      participants: [
        RecoveryBarrierParticipantStatus(
          ready: ready0,
          done: done0,
          failed: failed0,
          name: 'participant0',
        ),
        RecoveryBarrierParticipantStatus(
          ready: ready1,
          done: done1,
          failed: failed1,
          name: 'participant1',
        ),
      ],
    );
    addOutput('participantReady', width: 2) <= boundary.participantReady;
    addOutput('participantDone', width: 2) <= boundary.participantDone;
    addOutput('participantFailed', width: 2) <= boundary.participantFailed;
  }
}
