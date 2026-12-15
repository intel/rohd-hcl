// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// resource_classifier_test.dart
// Protocol-neutral resource classification and ready/valid shell tests.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  for (final resourceCount in [1, 2, 4]) {
    test('selection encoder handles $resourceCount-resource masks', () async {
      final selectionMask = Logic(width: resourceCount);
      final harness = _ResourceSelectionHarness(selectionMask, resourceCount);
      await harness.build();

      selectionMask.inject(0);
      await Simulator.tick();
      expect(harness.output('selected').value, LogicValue.zero);
      expect(harness.output('resource').value.toInt(), 0);
      expect(harness.output('noMatch').value, LogicValue.one);
      expect(harness.output('multipleMatch').value, LogicValue.zero);

      for (var index = 0; index < resourceCount; index++) {
        selectionMask.inject(1 << index);
        await Simulator.tick();
        expect(harness.output('selected').value, LogicValue.one);
        expect(harness.output('resource').value.toInt(), index);
        expect(harness.output('noMatch').value, LogicValue.zero);
        expect(harness.output('multipleMatch').value, LogicValue.zero);
      }

      if (resourceCount > 1) {
        selectionMask.inject(1 | (1 << (resourceCount - 1)));
        await Simulator.tick();
        expect(harness.output('resource').value.toInt(), 0,
            reason: 'Multi-hit masks retain lowest-index priority.');
        expect(harness.output('multipleMatch').value, LogicValue.one);
        expect(harness.output('selected').value, LogicValue.one);
      }
    });
  }

  test('typed classifier exposes its generated mask and diagnostics', () async {
    final request = Logic(width: 4);
    final harness = _ResourceClassifierHarness(request);
    await harness.build();

    request.inject(0);
    await Simulator.tick();
    expect(harness.output('selectionMask').value.toInt(), 0);
    expect(harness.output('resource').value.toInt(), 0);
    expect(harness.output('noMatch').value, LogicValue.one);

    request.inject(0xc);
    await Simulator.tick();
    expect(harness.output('selectionMask').value.toInt(), 0xc);
    expect(harness.output('resource').value.toInt(), 2);
    expect(harness.output('selected').value, LogicValue.one);
    expect(harness.output('multipleMatch').value, LogicValue.one);
  });

  test('typed classifier rejects incomplete selection generators', () {
    expect(
      () => ResourceClassifier<Logic>(
        request: Logic(width: 2),
        resourceCount: 2,
        selectionName: 'incomplete',
        selectionGenerator: ({
          required request,
          required resourceCount,
          required name,
        }) =>
            [request[0]],
      ),
      throwsArgumentError,
    );
  });

  test('ready-valid classifier is a transparent handshake shell', () async {
    final upstream = ReadyAndValidInterface<Tagged<Logic>>(
      Tagged(Logic(name: 'request', width: 8), tagWidth: 3),
    );
    final downstream = ReadyAndValidInterface<ResourceTransaction<Logic>>(
      ResourceTransaction(
        Logic(name: 'classifiedRequest', width: 8),
        tagWidth: 3,
        resourceCount: 4,
      ),
    );
    final dut = ReadyValidResourceClassifier<Logic>(
      name: 'external_classifier_instance',
      upstream: upstream,
      downstream: downstream,
      resourceCount: 4,
      selectionGenerator: _lowNibbleSelections,
      selectionName: 'lowNibble',
    );
    await dut.build();

    upstream.valid.inject(0);
    upstream.data.data.inject(0x80);
    upstream.data.tag.inject(5);
    downstream.ready.inject(0);
    await Simulator.tick();
    expect(upstream.ready.value, LogicValue.zero);
    expect(downstream.valid.value, LogicValue.zero);
    expect(dut.noMatch.value, LogicValue.zero);

    upstream.valid.inject(1);
    upstream.data.data.inject(0x84);
    await Simulator.tick();
    expect(upstream.ready.value, LogicValue.zero);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.data.value.toInt(), 0x84);
    expect(downstream.data.tag.value.toInt(), 5);
    expect(downstream.data.resource.value.toInt(), 2);
    expect(dut.noMatch.value, LogicValue.zero);
    expect(dut.multipleMatch.value, LogicValue.zero);

    downstream.ready.inject(1);
    await Simulator.tick();
    expect(upstream.ready.value, LogicValue.one);
    expect(downstream.data.data.value.toInt(), 0x84);
    expect(downstream.data.tag.value.toInt(), 5);

    upstream.data.data.inject(0x89);
    await Simulator.tick();
    expect(downstream.data.data.value.toInt(), 0x89);
    expect(downstream.data.resource.value.toInt(), 0);
    expect(dut.multipleMatch.value, LogicValue.one);

    upstream.data.data.inject(0x80);
    await Simulator.tick();
    expect(downstream.data.resource.value.toInt(), 0);
    expect(dut.noMatch.value, LogicValue.one);
    expect(dut.multipleMatch.value, LogicValue.zero);

    final systemVerilog = dut.dumpSystemVerilog();
    expect(
        dut.definitionName, 'ReadyValidResourceClassifier_N4_W8_T3_lowNibble');
    expect(systemVerilog, isNot(contains('external_classifier_instance_')));
    expect(systemVerilog, contains('module ResourceClassifier_N4_W8'));
    expect(systemVerilog, contains('module ResourceSelectionEncoder_N4'));
    _expectIcarusCompile(systemVerilog, 'resource_classifier');
  });
}

List<Logic> _lowNibbleSelections({
  required Logic request,
  required int resourceCount,
  required String name,
}) {
  if (resourceCount != 4) {
    throw ArgumentError.value(resourceCount, 'resourceCount', 'Must be four.');
  }
  return [for (var index = 0; index < resourceCount; index++) request[index]];
}

class _ResourceSelectionHarness extends Module {
  _ResourceSelectionHarness(
    Logic selectionMask,
    int resourceCount,
  ) : super(definitionName: 'ResourceSelectionHarness_N$resourceCount') {
    selectionMask =
        addInput('selectionMask', selectionMask, width: resourceCount);
    final encoder = ResourceSelectionEncoder(
      selectionMask: selectionMask,
    );
    addOutput('resource', width: encoder.resource.width) <= encoder.resource;
    addOutput('selected') <= encoder.selected;
    addOutput('noMatch') <= encoder.noMatch;
    addOutput('multipleMatch') <= encoder.multipleMatch;
  }
}

class _ResourceClassifierHarness extends Module {
  _ResourceClassifierHarness(Logic request)
      : super(definitionName: 'ResourceClassifierHarness') {
    request = addInput('request', request, width: 4);
    final classifier = ResourceClassifier<Logic>(
      request: request,
      resourceCount: 4,
      selectionGenerator: _lowNibbleSelections,
      selectionName: 'lowNibble',
    );
    addOutput('selectionMask', width: 4) <= classifier.selectionMask;
    addOutput('resource', width: classifier.resource.width) <=
        classifier.resource;
    addOutput('selected') <= classifier.selected;
    addOutput('noMatch') <= classifier.noMatch;
    addOutput('multipleMatch') <= classifier.multipleMatch;
  }
}

void _expectIcarusCompile(String systemVerilog, String stem) {
  final directory = Directory(
    '.dart_tool/p09_${stem}_${DateTime.now().microsecondsSinceEpoch}',
  )..createSync(recursive: true);
  final source = File('${directory.path}/$stem.sv');
  try {
    source.writeAsStringSync(systemVerilog);
    if (!SimCompare.canRunIcarus(buildOnly: true)) {
      return;
    }
    final result =
        Process.runSync('iverilog', ['-g2012', '-tnull', source.path]);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  } finally {
    directory.deleteSync(recursive: true);
  }
}
