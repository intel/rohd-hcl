// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../../environment/icarus_test_utils.dart';

class _Domain extends Logic implements PayloadShapeMetadata {
  @override
  final String payloadShapeMetadata;
  final bool badClone;

  _Domain(this.payloadShapeMetadata, {this.badClone = false, super.name})
      : super(width: 4);

  @override
  _Domain clone({String? name}) =>
      _Domain(badClone ? 'changed' : payloadShapeMetadata,
          name: name ?? this.name);
}

class _Context extends LogicStructure {
  _Context(Logic data, {String? name})
      : super([data, Logic(name: 'tag', width: 4)], name: name ?? 'context');

  @override
  _Context clone({String? name}) =>
      _Context(elements[0].cloneTyped(), name: name ?? this.name);
}

ReadyValidRecoveryBarrier<Logic> _barrier(Logic request, Logic completion) =>
    ReadyValidRecoveryBarrier<Logic>(
      clk: Logic(),
      reset: Logic(),
      request: ReadyAndValidInterface(request),
      participantReady: Logic(),
      participantDone: Logic(),
      participantFailed: Logic(),
      completion: ReadyAndValidInterface(completion),
    );

class _BarrierHarness extends Module {
  _BarrierHarness(
      {required bool unpacked,
      required bool requestPacked,
      required bool completionPacked}) {
    Logic payload() => unpacked
        ? TypedLogicArray<Logic, LogicValue>(
            [2], ({name}) => Logic(width: 4, name: name),
            name: 'context', numUnpackedDimensions: 1)
        : _Context(_Domain('a', name: 'data'));
    final request = ReadyAndValidInterface<Logic>(
        requestPacked ? Logic(width: 8, name: 'data') : payload());
    final completion = ReadyAndValidInterface<Logic>(
        completionPacked ? Logic(width: 8, name: 'data') : payload());
    request.data <= addInput('dataIn', Logic(width: 8), width: 8);
    request.valid <= addInput('requestValid', Logic());
    completion.ready <= addInput('completionReady', Logic());
    final barrier = ReadyValidRecoveryBarrier<Logic>(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      request: request,
      participantReady: addInput('participantReady', Logic()),
      participantDone: addInput('participantDone', Logic()),
      participantFailed: addInput('participantFailed', Logic()),
      completion: completion,
    );
    addOutput('requestReady') <= request.ready;
    addOutput('completionValid') <= completion.valid;
    addOutput('dataOut', width: 8) <= completion.data;
    addOutput('contextOut', width: 8) <= barrier.context;
    addOutput('busy') <= barrier.busy;
    addOutput('start') <= barrier.start;
    addOutput('failures') <= barrier.failedParticipants;
  }
}

void main() {
  tearDown(Simulator.reset);

  test('barrier validates and identifies context schemas', () {
    Logic schema(String domain) => _Context(_Domain(domain, name: 'data'));
    Logic packed() => Logic(width: 8, name: 'context');
    expect(() => _barrier(schema('a'), schema('b')), throwsArgumentError);
    expect(() => _barrier(schema('a'), packed()), returnsNormally);
    expect(() => _barrier(packed(), schema('b')), returnsNormally);
    expect(
        () => _barrier(
            _Context(_Domain('a', name: 'data', badClone: true)), packed()),
        throwsA(isA<Exception>()));
    expect(_barrier(schema('a'), packed()).definitionName,
        equals(_barrier(schema('b'), packed()).definitionName));
    expect(_barrier(packed(), schema('a')).definitionName,
        equals(_barrier(packed(), schema('b')).definitionName));
    expect(_barrier(Const(0, width: 8), packed()).context.width, 8);
  });

  for (final (unpacked, requestPacked, completionPacked) in [
    (false, false, false),
    (true, false, false),
    (false, true, false),
    (false, false, true),
  ]) {
    test(
        'barrier retains stalled four-state context unpacked=$unpacked '
        'requestPacked=$requestPacked completionPacked=$completionPacked',
        () async {
      final dut = _BarrierHarness(
          unpacked: unpacked,
          requestPacked: requestPacked,
          completionPacked: completionPacked);
      await dut.build();
      final value = LogicValue.ofString('10xz01z1');
      final vectors = [
        Vector({
          'clk': 0,
          'reset': 1,
          'requestValid': 0,
          'completionReady': 0,
          'participantReady': 0,
          'participantDone': 0,
          'participantFailed': 0,
          'dataIn': 0,
        }, {}),
        Vector({'clk': 1}, {'requestReady': 1, 'busy': 0}),
        Vector({'clk': 0, 'reset': 0, 'requestValid': 1, 'dataIn': value}, {}),
        Vector({'clk': 1}, {'requestReady': 0, 'busy': 1, 'contextOut': value}),
        Vector({
          'clk': 0,
          'requestValid': 0,
          'dataIn': 0,
          'participantReady': 1,
          'participantFailed': 1,
        }, {
          'start': 1
        }),
        Vector({'clk': 1}, {'start': 0, 'failures': 1}),
        Vector({'clk': 0, 'participantDone': 1, 'participantFailed': 0}, {}),
        Vector({'clk': 1},
            {'completionValid': 1, 'dataOut': value, 'failures': 1}),
        Vector({'clk': 0, 'participantDone': 0}, {'dataOut': value}),
        Vector({'clk': 1}, {'completionValid': 1, 'dataOut': value}),
        Vector({'clk': 0, 'completionReady': 1}, {'dataOut': value}),
        Vector(
            {'clk': 1}, {'completionValid': 0, 'busy': 0, 'requestReady': 1}),
      ];
      await SimCompare.checkFunctionalVector(dut, vectors);
      checkIverilogVector(dut, vectors);
    });
  }
}
