// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../environment/icarus_test_utils.dart';

class _Domain extends Logic implements PayloadShapeMetadata {
  @override
  final String payloadShapeMetadata;

  _Domain(this.payloadShapeMetadata, {super.name}) : super(width: 4);

  @override
  _Domain clone({String? name}) =>
      _Domain(payloadShapeMetadata, name: name ?? this.name);
}

class _BadDomain extends Logic implements PayloadShapeMetadata {
  @override
  String get payloadShapeMetadata => 'original';

  _BadDomain({super.name}) : super(width: 4);

  @override
  _Domain clone({String? name}) => _Domain('changed', name: name);
}

class _Metadata extends LogicStructure {
  _Metadata(Logic domain, {String? name})
      : super([domain, Logic(name: 'tag', width: 4)], name: name ?? 'metadata');

  @override
  _Metadata clone({String? name}) =>
      _Metadata(elements[0].cloneTyped(), name: name ?? this.name);
}

class _TrackerHarness extends Module {
  _TrackerHarness({required bool unpacked}) {
    final Logic schema = unpacked
        ? TypedLogicArray<Logic, LogicValue>(
            [2], ({name}) => Logic(width: 4, name: name),
            name: 'metadata', numUnpackedDimensions: 1)
        : _Metadata(_Domain('domain', name: 'value'));
    schema <= addInput('dataIn', Logic(width: 8), width: 8);
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final issued = addInput('issued', Logic());
    final response = addInput('response', Logic());
    final tracker = ReadResponseTracker<Logic>(
        clk: clk,
        reset: reset,
        requestIssued: issued,
        requestMetadata: schema,
        responseValid: response,
        maximumOutstanding: 2);
    addOutput('dataOut', width: 8) <= tracker.responseMetadata;
    addOutput('valid') <= tracker.trackedResponseValid;
    addOutput('outstanding', width: 2) <= tracker.outstanding;
    addOutput('unexpected') <= tracker.unexpectedResponse;
    addOutput('overflow') <= tracker.overflowRequest;
  }
}

void main() {
  tearDown(Simulator.reset);

  test('typed metadata ports preserve schemas independently of RTL labels',
      () async {
    ReadResponseTracker<Logic> create(Logic metadata) =>
        ReadResponseTracker<Logic>(
          clk: Logic(),
          reset: Logic(),
          requestIssued: Logic(),
          requestMetadata: metadata,
          responseValid: Logic(),
          maximumOutstanding: 2,
          name: 'caller_supplied_tracker',
        );
    final tracker = create(_Metadata(_Domain('a', name: 'value')));
    expect(tracker.input('requestMetadata'), isA<_Metadata>());
    expect(tracker.responseMetadata, isA<_Metadata>());
    expect(tracker.definitionName,
        create(_Metadata(_Domain('b', name: 'value'))).definitionName);
    expect(() => create(_Metadata(_BadDomain(name: 'value'))),
        throwsA(isA<Exception>()));
    expect(create(Const(0, width: 8)).responseMetadata.width, 8);
    await tracker.build();
    expect(tracker.dumpSystemVerilog(),
        isNot(contains('caller_supplied_tracker_')));
  });

  test('tracker configurator builds typed scalar metadata', () async {
    final config = ReadResponseTrackerConfigurator()
      ..metadataWidthKnob.value = 12
      ..maximumOutstandingKnob.value = 3;
    final tracker = config.createModule();
    expect(tracker, isA<ReadResponseTracker<Logic>>());
    await tracker.build();
    expect(tracker.input('requestMetadata').width, 12);
    expect(tracker.dumpSystemVerilog(), contains('module '));
  });

  for (final unpacked in [false, true]) {
    test(
        'ordered metadata survives full replacement and RTL '
        'unpacked=$unpacked', () async {
      final dut = _TrackerHarness(unpacked: unpacked);
      await dut.build();
      final first = LogicValue.ofString('10xz0101');
      final second = LogicValue.ofString('01z011x0');
      final third = LogicValue.ofString('11x010z1');
      final vectors = [
        Vector({'clk': 0, 'reset': 1, 'issued': 0, 'response': 0, 'dataIn': 0},
            {}),
        Vector({'clk': 1}, {'outstanding': 0, 'valid': 0}),
        Vector({'clk': 0, 'reset': 0, 'issued': 1, 'dataIn': first}, {}),
        Vector({'clk': 1}, {'outstanding': 1, 'dataOut': first}),
        Vector({'clk': 0, 'dataIn': second}, {}),
        Vector({'clk': 1}, {'outstanding': 2, 'dataOut': first}),
        Vector({'clk': 0, 'dataIn': third}, {'overflow': 1}),
        Vector({'response': 1}, {'overflow': 0, 'valid': 1, 'dataOut': first}),
        Vector({'clk': 1}, {'outstanding': 2, 'dataOut': second}),
        Vector({'clk': 0, 'issued': 0}, {'valid': 1, 'dataOut': second}),
        Vector({'clk': 1}, {'outstanding': 1, 'dataOut': third}),
        Vector({'clk': 0}, {'valid': 1, 'dataOut': third}),
        Vector({'clk': 1}, {'outstanding': 0, 'valid': 0, 'unexpected': 1}),
      ];
      await SimCompare.checkFunctionalVector(dut, vectors);
      checkIverilogVector(dut, vectors);
    });
  }
}
