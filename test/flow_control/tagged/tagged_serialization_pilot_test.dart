// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tagged_serialization_pilot_test.dart
// Tests a tagged frame over credit ingress and ready/valid egress.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../environment/icarus_test_utils.dart';

class _TaggedSerializerHarness extends Module {
  _TaggedSerializerHarness() {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final upstream = CreditInterface(
      Tagged(
        TypedLogicArray<Logic, LogicValue>(
          [2],
          ({name}) => Logic(name: name, width: 8),
          name: 'wide_frame',
        ),
        tagWidth: 2,
      ),
      contract: const CreditContract(initialCredits: 1, maximumCredits: 1),
    );
    upstream.valid <= addInput('validIn', Logic());
    upstream.data.tag <= addInput('tagIn', Logic(width: 2), width: 2);
    for (var index = 0; index < 2; index++) {
      upstream.data.data.arrayElements[index] <=
          addInput('word$index', Logic(width: 8), width: 8);
    }

    final frame = upstream.data.cloneTyped();
    final load = Logic(name: 'load');
    final advance = Logic(name: 'advance');
    final core = ScheduledSerializerCore(
      clk: clk,
      reset: reset,
      loadData: frame.data,
      load: load,
      advance: advance,
      clear: Const(0),
    );
    CreditIngressAttachmentPolicy<Tagged<TypedLogicArray<Logic, LogicValue>>>(
      capacity: 1,
    ).attach(
      upstream: upstream,
      canAccept: core.canLoad,
      slotReleased: core.frameReleased,
      accept: load,
      payload: frame,
      overflow: addOutput('overflow'),
      name: name,
    );
    addOutput('creditReturn') <= upstream.creditReturn;

    final completion =
        TaggedCompletion(core.data.cloneTyped(), tagWidth: frame.tagWidth);
    completion.data <= core.data;
    completion.tag <= flop(clk, frame.tag, en: core.loadAccepted, reset: reset);
    completion.finalBeat <= core.last;
    final downstream = IrrevocableReadyValidInterface(completion.cloneTyped());
    downstream.ready <= addInput('readyOut', Logic());
    ReadyValidEgressAttachmentPolicy<TaggedCompletion<Logic>>(
      coreGatesTransfer: true,
    ).attach(
      downstream: downstream,
      offerValid: core.active,
      payload: completion,
      transfer: advance,
    );
    addOutput('validOut') <= downstream.valid;
    addOutput('wordOut', width: 8) <= downstream.data.data;
    addOutput('tagOut', width: 2) <= downstream.data.tag;
    addOutput('finalBeat') <= downstream.data.finalBeat;
  }
}

void main() {
  tearDown(Simulator.reset);

  test('tagged serialization retains frame identity until final transfer',
      () async {
    final dut = _TaggedSerializerHarness();
    await dut.build();
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'validIn': 0,
        'tagIn': 1,
        'word0': 0x31,
        'word1': 0x32,
        'readyOut': 0,
      }, {}),
      Vector({'clk': 1}, {'validOut': 0, 'creditReturn': 0}),
      Vector({'clk': 0, 'reset': 0, 'validIn': 1}, {'overflow': 0}),
      Vector({'clk': 1},
          {'validOut': 1, 'wordOut': 0x31, 'tagOut': 1, 'finalBeat': 0}),
      Vector({'clk': 0, 'validIn': 0, 'readyOut': 1}, {'creditReturn': 0}),
      Vector({'clk': 1},
          {'validOut': 1, 'wordOut': 0x32, 'tagOut': 1, 'finalBeat': 1}),
      Vector({
        'clk': 0,
        'readyOut': 0,
        'validIn': 1,
        'tagIn': 3,
        'word0': 0xde,
        'word1': 0xad,
      }, {
        'creditReturn': 0,
        'overflow': 1
      }),
      Vector({
        'clk': 1
      }, {
        'validOut': 1,
        'wordOut': 0x32,
        'tagOut': 1,
        'finalBeat': 1,
        'creditReturn': 0,
      }),
      Vector({
        'clk': 0,
        'readyOut': 1,
        'tagIn': 2,
        'word0': 0x41,
        'word1': 0x42,
      }, {
        'creditReturn': 1,
        'overflow': 0,
        'wordOut': 0x32,
        'tagOut': 1
      }),
      Vector({'clk': 1},
          {'validOut': 1, 'wordOut': 0x41, 'tagOut': 2, 'finalBeat': 0}),
      Vector({'clk': 0, 'validIn': 0}, {'creditReturn': 0}),
      Vector({'clk': 1},
          {'validOut': 1, 'wordOut': 0x42, 'tagOut': 2, 'finalBeat': 1}),
      Vector({'clk': 0}, {'creditReturn': 1}),
      Vector({'clk': 1}, {'validOut': 0, 'creditReturn': 0}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    checkIverilogVector(dut, vectors);
  });
}
