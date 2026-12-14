// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// retirement_selector_core_test.dart
// Tests direct and ready/valid ordered retirement and prefix capture.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../../environment/icarus_test_utils.dart';

const _laneCount = 3;

LogicStructure _word(String name) => LogicStructure([
      Logic(name: 'value', width: 4),
      Logic(name: 'status', width: 4),
    ], name: name);

class _Domain extends Logic implements PayloadShapeMetadata {
  @override
  final String payloadShapeMetadata;

  _Domain(this.payloadShapeMetadata, {super.name}) : super(width: 8);

  @override
  _Domain clone({String? name}) =>
      _Domain(payloadShapeMetadata, name: name ?? this.name);
}

class _JoinHarness extends Module {
  _JoinHarness({required bool readyValid}) {
    final orderValid = addInput('orderValid', Logic());
    final orderTag = addInput('orderTag', Logic(width: 2), width: 2);
    final completionValid = addInput('completionValid', Logic());
    final retire = addInput('retire', Logic());
    final beat = TaggedCompletion<Logic>(_word('word'), tagWidth: 2);
    beat.data <= addInput('dataIn', Logic(width: 8), width: 8);
    beat.tag <= addInput('tagIn', Logic(width: 2), width: 2);
    beat.finalBeat <= addInput('finalIn', Logic());

    final Module selector;
    final Logic retirementValid;
    final Logic canTakeCompletion;
    final Logic canReleaseOrder;
    final TaggedCompletion<Logic> retirement;
    if (readyValid) {
      final order = IrrevocableReadyValidInterface<Logic>(
          Logic(name: 'oldestTag', width: 2));
      order.valid <= orderValid;
      order.data <= orderTag;
      final completion = IrrevocableReadyValidInterface(beat);
      completion.valid <= completionValid;
      final downstream = ReadyAndValidInterface(
          TaggedCompletion<Logic>(Logic(width: 8), tagWidth: 2));
      downstream.ready <= retire;
      selector = ReadyValidRetirementSelector(
          order: order, completion: completion, downstream: downstream);
      retirementValid = downstream.valid;
      canTakeCompletion = completion.ready;
      canReleaseOrder = order.ready;
      retirement = downstream.data;
    } else {
      final core = RetirementSelector(
        orderValid: orderValid,
        orderTag: orderTag,
        completionValid: completionValid,
        completion: beat,
        retire: retire,
      );
      selector = core;
      retirementValid = core.retirementValid;
      canTakeCompletion = core.canTakeCompletion;
      canReleaseOrder = core.canReleaseOrder;
      retirement = core.retirement;
    }

    addOutput('retirementValid') <= retirementValid;
    addOutput('canTakeCompletion') <= canTakeCompletion;
    addOutput('canReleaseOrder') <= canReleaseOrder;
    addOutput('dataOut', width: 8) <= retirement.data;
    addOutput('tagOut', width: 2) <= retirement.tag;
    addOutput('finalOut') <= retirement.finalBeat;
    for (final name in ['completionWithoutOrder', 'tagMismatch']) {
      addOutput(name) <= selector.output(name);
    }
  }
}

class _PrefixHarness extends Module {
  _PrefixHarness({required bool readyValid, bool connectDownstream = true}) {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final quiesce = addInput('quiesce', Logic());
    final retire = addInput('retire', Logic());
    final completionValid = addInput(
        'completionValid', Logic(width: _laneCount),
        width: _laneCount);
    final retirementAllowed = addInput(
        'retirementAllowed', Logic(width: _laneCount),
        width: _laneCount);
    final head = CompactedLanes(
      TypedLogicArray<Logic, LogicValue>(
          [_laneCount], ({name}) => Logic(name: name, width: 2)),
      countWidth: 2,
    );
    head.validCount <= addInput('headCount', Logic(width: 2), width: 2);
    head.consumedMask <= Const(0, width: _laneCount);
    final completionData = <Logic>[];
    for (var lane = 0; lane < _laneCount; lane++) {
      head.lanes.arrayElements[lane] <=
          addInput('tag$lane', Logic(width: 2), width: 2);
      completionData.add(_word('word$lane')
        ..gets(addInput('data$lane', Logic(width: 8), width: 8)));
    }
    CompactedLanes<Tagged<Logic>> bundle() => CompactedLanes(
          TypedLogicArray<Tagged<Logic>, LogicValue>(
              [_laneCount],
              ({name}) => Tagged(Logic(name: 'data', width: 8),
                  tagWidth: 2, name: name)),
          countWidth: 2,
        );

    final Module selector;
    final Logic retirementValid;
    final CompactedLanes<Tagged<Logic>> retirement;
    if (readyValid) {
      final downstream = ReadyAndValidInterface(bundle());
      downstream.ready <= retire;
      final shell = ReadyValidMultiRetirementSelector(
        clk: clk,
        reset: reset,
        quiesce: quiesce,
        headWindow: head,
        completionValid: completionValid,
        completionData: completionData,
        retirementAllowed: retirementAllowed,
        downstream: downstream,
        connectDownstream: connectDownstream,
      );
      selector = shell;
      final offer = connectDownstream ? downstream : shell.downstream;
      retirementValid = offer.valid;
      retirement = offer.data;
      addOutput('busy') <= shell.busy;
    } else {
      final core = MultiRetirementSelector(
        clk: clk,
        reset: reset,
        quiesce: quiesce,
        headWindow: head,
        completionValid: completionValid,
        completionData: completionData,
        retirementAllowed: retirementAllowed,
        retirementSchema: bundle(),
        retire: retire,
      );
      selector = core;
      retirementValid = core.retirementValid;
      retirement = core.retirement;
    }

    addOutput('retirementValid') <= retirementValid;
    addOutput('count', width: 2) <= retirement.validCount;
    addOutput('mask', width: _laneCount) <= retirement.consumedMask;
    for (var lane = 0; lane < _laneCount; lane++) {
      final retired = retirement.lanes.arrayElements[lane];
      addOutput('tagOut$lane', width: 2) <= retired.tag;
      addOutput('dataOut$lane', width: 8) <= retired.data;
    }
    for (final name in ['proposedCount', 'proposedMask', 'quiesced']) {
      final status = selector.output(name);
      addOutput(name, width: status.width) <= status;
    }
  }
}

void main() {
  tearDown(Simulator.reset);

  for (final readyValid in [false, true]) {
    final boundary = readyValid ? 'ready/valid' : 'direct';

    test('$boundary join releases the oldest tag only with a final beat',
        () async {
      final dut = _JoinHarness(readyValid: readyValid);
      await dut.build();
      final fourState = LogicValue.ofString('10xz0101');
      final vectors = [
        Vector({
          'orderValid': 0,
          'orderTag': 1,
          'completionValid': 0,
          'tagIn': 1,
          'dataIn': 0x31,
          'finalIn': 0,
          'retire': 0,
        }, {
          'retirementValid': 0,
          'canTakeCompletion': 0,
          'canReleaseOrder': 0,
          'completionWithoutOrder': 0,
          'tagMismatch': 0,
        }),
        Vector({
          'orderValid': 1,
          'completionValid': 1
        }, {
          'retirementValid': 1,
          'dataOut': 0x31,
          'tagOut': 1,
          'finalOut': 0,
          'canTakeCompletion': 0,
          'canReleaseOrder': 0,
        }),
        Vector({
          'retire': 1
        }, {
          'retirementValid': 1,
          'canTakeCompletion': 1,
          'canReleaseOrder': 0
        }),
        Vector({
          'dataIn': fourState,
          'finalIn': 1
        }, {
          'retirementValid': 1,
          'dataOut': fourState,
          'finalOut': 1,
          'canTakeCompletion': 1,
          'canReleaseOrder': 1,
        }),
        // A retire offered without a matching completion takes nothing.
        Vector({
          'tagIn': 2
        }, {
          'retirementValid': 0,
          'canTakeCompletion': 0,
          'canReleaseOrder': 0,
          'tagMismatch': 1,
          'completionWithoutOrder': 0,
        }),
        Vector({
          'orderValid': 0,
          'tagIn': 1
        }, {
          'retirementValid': 0,
          'canTakeCompletion': 0,
          'canReleaseOrder': 0,
          'tagMismatch': 0,
          'completionWithoutOrder': 1,
        }),
        // The completion condition does not wait for a presented completion.
        Vector({
          'orderValid': 1,
          'completionValid': 0
        }, {
          'retirementValid': 0,
          'canTakeCompletion': 1,
          'canReleaseOrder': 0,
          'completionWithoutOrder': 0,
        }),
      ];
      await SimCompare.checkFunctionalVector(dut, vectors);
      checkIverilogVector(dut, vectors);
    });

    test('$boundary prefix capture retains, yields an edge, and quiesces',
        () async {
      final dut = _PrefixHarness(readyValid: readyValid);
      await dut.build();
      final vectors = [
        Vector({
          'clk': 0,
          'reset': 1,
          'quiesce': 0,
          'retire': 0,
          'headCount': 0,
          'tag0': 0,
          'tag1': 0,
          'tag2': 0,
          'completionValid': 0,
          'retirementAllowed': 7,
          'data0': 0x10,
          'data1': 0x20,
          'data2': 0x30,
        }, {}),
        Vector({'clk': 1}, {'retirementValid': 0, 'quiesced': 0, 'count': 0}),
        // A missing oldest completion blocks younger lanes, and a retire
        // offered with nothing retained is ignored.
        Vector({
          'clk': 0,
          'reset': 0,
          'retire': 1,
          'headCount': 3,
          'tag0': 1,
          'tag1': 2,
          'tag2': 3,
          'completionValid': 6,
        }, {
          'proposedCount': 0,
          'proposedMask': 0,
          'retirementValid': 0
        }),
        Vector({'clk': 1}, {'retirementValid': 0}),
        Vector({
          'clk': 0,
          'retire': 0,
          'completionValid': 3,
          'tag2': LogicValue.ofString('xz'),
          'data2': LogicValue.ofString('1010xz01'),
        }, {
          'proposedCount': 2,
          'proposedMask': 3,
          'retirementValid': 0,
        }),
        Vector({
          'clk': 1
        }, {
          'retirementValid': 1,
          'count': 2,
          'mask': 3,
          'tagOut0': 1,
          'tagOut1': 2,
          'tagOut2': 0,
          'dataOut0': 0x10,
          'dataOut1': 0x20,
          'dataOut2': 0,
        }),
        // Inputs change while the bundle waits.
        Vector({
          'clk': 0,
          'tag0': 3,
          'tag1': 0,
          'tag2': 1,
          'completionValid': 7,
          'data0': 0xa1,
          'data2': 0x30,
        }, {
          'proposedCount': 3,
          'proposedMask': 7,
          'retirementValid': 1,
          'count': 2,
          'tagOut0': 1,
          'dataOut0': 0x10,
        }),
        Vector({
          'clk': 1
        }, {
          'retirementValid': 1,
          'count': 2,
          'mask': 3,
          'tagOut0': 1,
          'tagOut1': 2,
          'dataOut0': 0x10,
          'dataOut1': 0x20,
        }),
        // The edge that takes a bundle does not capture the waiting prefix.
        Vector({'clk': 0, 'retire': 1}, {'retirementValid': 1}),
        Vector({'clk': 1}, {'retirementValid': 0, 'proposedCount': 3}),
        // Every lane is captured; the still-offered retire cannot stop it.
        Vector({'clk': 0}, {'retirementValid': 0}),
        Vector({
          'clk': 1
        }, {
          'retirementValid': 1,
          'count': 3,
          'mask': 7,
          'tagOut0': 3,
          'tagOut1': 0,
          'tagOut2': 1,
          'dataOut0': 0xa1,
          'dataOut1': 0x20,
          'dataOut2': 0x30,
        }),
        // Quiesce does not revoke the bundle or block its retire.
        Vector({
          'clk': 0,
          'quiesce': 1,
          'retirementAllowed': 5
        }, {
          'proposedCount': 1,
          'proposedMask': 1,
          'retirementValid': 1,
          'quiesced': 0,
        }),
        Vector({'clk': 1}, {'retirementValid': 0, 'quiesced': 1}),
        Vector({'clk': 0, 'retire': 0}, {'proposedCount': 1, 'quiesced': 1}),
        Vector({'clk': 1}, {'retirementValid': 0, 'quiesced': 1}),
        // A disallowed lane stops the prefix and all younger lanes.
        Vector({'clk': 0, 'quiesce': 0}, {'quiesced': 0}),
        Vector({'clk': 1},
            {'retirementValid': 1, 'count': 1, 'mask': 1, 'tagOut0': 3}),
        Vector({'clk': 0, 'reset': 1}, {'retirementValid': 1}),
        Vector({'clk': 1}, {'retirementValid': 0, 'count': 0, 'mask': 0}),
      ];
      await SimCompare.checkFunctionalVector(dut, vectors);
      checkIverilogVector(dut, vectors);
    });
  }

  test('a detached retirement offer stays live until reset', () async {
    final dut = _PrefixHarness(readyValid: true, connectDownstream: false);
    await dut.build();
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'quiesce': 0,
        'retire': 1,
        'headCount': 1,
        'tag0': 1,
        'tag1': 2,
        'tag2': 3,
        'completionValid': 7,
        'retirementAllowed': 7,
        'data0': 0x10,
        'data1': 0x20,
        'data2': 0x30,
      }, {}),
      Vector({'clk': 1}, {'retirementValid': 0, 'busy': 0}),
      Vector({'clk': 0, 'reset': 0}, {}),
      Vector({'clk': 1},
          {'retirementValid': 1, 'busy': 1, 'count': 1, 'dataOut0': 0x10}),
      Vector({'clk': 0, 'data0': 0xa1, 'quiesce': 1}, {}),
      Vector({
        'clk': 1
      }, {
        'retirementValid': 1,
        'busy': 1,
        'quiesced': 0,
        'dataOut0': 0x10,
      }),
      Vector({'clk': 0, 'reset': 1}, {}),
      Vector({'clk': 1}, {'retirementValid': 0, 'busy': 0, 'quiesced': 1}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    checkIverilogVector(dut, vectors);
  });

  test('cores reject mismatched tag widths and lane schemas', () {
    expect(
        () => RetirementSelector<Logic>(
              orderValid: Logic(),
              orderTag: Logic(width: 3),
              completionValid: Logic(),
              completion: TaggedCompletion(Logic(width: 8), tagWidth: 2),
              retire: Logic(),
            ),
        throwsArgumentError);

    MultiRetirementSelector<Logic> create(String youngestDomain) =>
        MultiRetirementSelector<Logic>(
          clk: Logic(),
          reset: Logic(),
          quiesce: Logic(),
          headWindow: CompactedLanes(
            TypedLogicArray<Logic, LogicValue>(
                [2], ({name}) => Logic(name: name)),
            countWidth: 2,
          ),
          completionValid: Logic(width: 2),
          completionData: [
            _Domain('a', name: 'data'),
            _Domain('b', name: 'data')
          ],
          retirementAllowed: Logic(width: 2),
          retirementSchema: CompactedLanes(
            TypedLogicArray<Tagged<Logic>, LogicValue>(
                [2],
                ({name}) => Tagged<Logic>(
                    _Domain(name!.endsWith('0') ? 'a' : youngestDomain,
                        name: 'data'),
                    tagWidth: 1,
                    name: name)),
            countWidth: 2,
          ),
          retire: Logic(),
        );
    expect(() => create('c'), throwsArgumentError);
    expect(create('b').retirement.lanes.arrayElements, hasLength(2));
  });
}
