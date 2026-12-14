// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ooo_memory_transport_simcompare_test.dart
// Tests for out-of-order memory transport simcompare.
//
// 2026 October 9
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../../environment/icarus_test_utils.dart';

class _ReplayReleaseHarness extends Module {
  _ReplayReleaseHarness() : super(name: 'replay_release_harness') {
    final input = ReadyAndValidInterface(OutOfOrderMemoryReplayRequest(
      operationTagWidth: 4,
      missIndexWidth: 2,
      lineAddressWidth: 8,
      recoveryEpochWidth: 2,
      reasonWidth: 2,
    ));
    final replay = ReadyAndValidInterface(input.data.clone());
    final release = ReadyAndValidInterface(TagRelease(tagWidth: 2));
    input.valid <= addInput('inputValid', Logic());
    input.data.operationTag <= Const(9, width: 4);
    input.data.missIndex <= addInput('missIndex', Logic(width: 2), width: 2);
    input.data.lineAddress <= Const(0xa5, width: 8);
    input.data.recoveryEpoch <= Const(3, width: 2);
    input.data.reason <= Const(1, width: 2);
    replay.ready <= addInput('replayReady', Logic());
    release.ready <= addInput('releaseReady', Logic());

    OutOfOrderMemoryReplayReferenceRelease(
        input: input, downstream: replay, missRelease: release);

    addOutput('inputReady') <= input.ready;
    addOutput('replayValid') <= replay.valid;
    addOutput('releaseValid') <= release.valid;
    addOutput('replayMissIndex', width: 2) <= replay.data.missIndex;
    addOutput('releasedMissIndex', width: 2) <= release.data.tag;
    addOutput('operationTag', width: 4) <= replay.data.operationTag;
    addOutput('lineAddress', width: 8) <= replay.data.lineAddress;
    addOutput('recoveryEpoch', width: 2) <= replay.data.recoveryEpoch;
    addOutput('reason', width: 2) <= replay.data.reason;
  }
}

void main() {
  tearDown(Simulator.reset);

  // Exercise both boundary directions under a parent, including repeated
  // one-sided stalls, and compare the synthesized handshake with simulation.
  test('atomic replay release matches RTL inside a parent harness', () async {
    final harness = _ReplayReleaseHarness();
    await harness.build();
    final vectors = [
      for (final valid in [0, 1])
        for (final replayReady in [0, 1])
          for (final releaseReady in [0, 1])
            for (var cycle = 0; cycle < 3; cycle++)
              Vector({
                'inputValid': valid,
                'replayReady': replayReady,
                'releaseReady': releaseReady,
                'missIndex': 2,
              }, {
                'inputReady': replayReady & releaseReady,
                'replayValid': valid & replayReady & releaseReady,
                'releaseValid': valid & replayReady & releaseReady,
                'replayMissIndex': 2,
                'releasedMissIndex': 2,
                'operationTag': 9,
                'lineAddress': 0xa5,
                'recoveryEpoch': 3,
                'reason': 1,
              }),
    ];
    await SimCompare.checkFunctionalVector(harness, vectors);
    checkIverilogVector(harness, vectors);
  });
}
