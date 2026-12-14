// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_metadata_adapter_test.dart
// Tests typed ready/valid metadata transformations.
//
// 2026 November 16
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart' show SimCompare, Vector;
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../../environment/icarus_test_utils.dart';

class _Domain extends Logic implements PayloadShapeMetadata {
  @override
  final String payloadShapeMetadata;

  _Domain(this.payloadShapeMetadata, {super.name}) : super(width: 8);

  @override
  _Domain clone({String? name}) =>
      _Domain(payloadShapeMetadata, name: name ?? this.name);
}

class _BadClone extends Logic implements PayloadShapeMetadata {
  @override
  final String payloadShapeMetadata;

  _BadClone(this.payloadShapeMetadata, {super.name}) : super(width: 8);

  @override
  _BadClone clone({String? name}) =>
      _BadClone('changed', name: name ?? this.name);
}

class _Record extends LogicStructure {
  _Record({String? name})
      : super([Logic(name: 'low', width: 4), Logic(name: 'high', width: 4)],
            name: name ?? 'data');

  @override
  _Record clone({String? name}) => _Record(name: name ?? this.name);
}

class _TransformHarness extends Module {
  _TransformHarness({required bool buffered, bool filter = false}) {
    final inputData = _Record()
      ..gets(addInput('dataIn', Logic(width: 8), width: 8));
    final input = ReadyAndValidInterface(inputData);
    input.valid <= addInput('validIn', Logic());
    final output = ReadyAndValidInterface(_Record());
    output.ready <= addInput('readyOut', Logic());
    if (buffered) {
      ReadyValidBufferedMetadataAdapter<_Record, _Record>(
        clk: addInput('clk', Logic()),
        reset: addInput('reset', Logic()),
        upstream: input,
        downstream: output,
        transform: (value) => value,
        transformName: 'identity',
      );
    } else {
      ReadyValidMetadataAdapter<_Record, _Record>(
        upstream: input,
        downstream: output,
        transform: (value) => value,
        transformName: 'identity',
        predicate: filter ? (value) => value.elements.first[0] : null,
        predicateName: filter ? 'odd' : null,
      );
    }
    addOutput('readyIn') <= input.ready;
    addOutput('validOut') <= output.valid;
    addOutput('dataOut', width: 8) <= output.data;
  }
}

class _UnpackedTransformHarness extends Module {
  _UnpackedTransformHarness({required bool buffered, required bool reverse}) {
    final input =
        ReadyAndValidInterface(addInput('dataIn', Logic(width: 16), width: 16));
    input.valid <= addInput('validIn', Logic());
    final schema = TypedLogicArray<Logic, LogicValue>(
        [2], ({name}) => Logic(width: 8, name: name),
        numUnpackedDimensions: 1, name: 'lanes');
    final output = ReadyAndValidInterface(schema);
    output.ready <= addInput('readyOut', Logic());
    TypedLogicArray<Logic, LogicValue> transform(Logic value) {
      final result = schema.cloneTyped();
      for (var index = 0; index < 2; index++) {
        final sourceIndex = reverse ? 1 - index : index;
        result.arrayElements[index] <=
            value.getRange(sourceIndex * 8, sourceIndex * 8 + 8);
      }
      return result;
    }

    if (buffered) {
      ReadyValidBufferedMetadataAdapter<Logic,
          TypedLogicArray<Logic, LogicValue>>(
        clk: addInput('clk', Logic()),
        reset: addInput('reset', Logic()),
        upstream: input,
        downstream: output,
        transform: transform,
        transformName: reverse ? 'reverse' : 'split',
      );
    } else {
      ReadyValidMetadataAdapter<Logic, TypedLogicArray<Logic, LogicValue>>(
        upstream: input,
        downstream: output,
        transform: transform,
        transformName: reverse ? 'reverse' : 'split',
      );
    }
    addOutput('readyIn') <= input.ready;
    addOutput('validOut') <= output.valid;
    addOutput('out0', width: 8) <= output.data.arrayElements[0];
    addOutput('out1', width: 8) <= output.data.arrayElements[1];
  }
}

void main() {
  tearDown(Simulator.reset);

  test('metadata adapters validate transform output and definitions', () {
    Logic transform(Logic value) => _Domain('a', name: 'data')..gets(value);
    Module create(Logic destination,
        {required bool buffered, String transformName = 'policy'}) {
      final input = ReadyAndValidInterface(Logic(width: 8));
      final output = ReadyAndValidInterface(destination);
      return buffered
          ? ReadyValidBufferedMetadataAdapter<Logic, Logic>(
              clk: Logic(),
              reset: Logic(),
              upstream: input,
              downstream: output,
              transform: transform,
              transformName: transformName,
            )
          : ReadyValidMetadataAdapter<Logic, Logic>(
              upstream: input,
              downstream: output,
              transform: transform,
              transformName: transformName,
            );
    }

    for (final buffered in [false, true]) {
      expect(() => create(_Domain('b', name: 'data'), buffered: buffered),
          throwsArgumentError);
      expect(() => create(_Domain('a', name: 'data'), buffered: buffered),
          returnsNormally);
      expect(
          () => create(Logic(width: 8), buffered: buffered), returnsNormally);
      expect(
          () => create(Logic(width: 8),
              buffered: buffered, transformName: 'bad-name'),
          throwsArgumentError);
      expect(
          create(Logic(width: 8), buffered: buffered).definitionName,
          isNot(create(Logic(width: 8),
                  buffered: buffered, transformName: 'other')
              .definitionName));
      expect(
          create(Logic(width: 8), buffered: buffered).definitionName,
          equals(create(_Domain('a', name: 'data'), buffered: buffered)
              .definitionName));
      expect(() => create(_BadClone('a', name: 'data'), buffered: buffered),
          throwsA(isA<Exception>()));
    }
  });

  test('combinational transform retains typed four-state values', () async {
    final dut = _TransformHarness(buffered: false);
    await dut.build();
    final value = LogicValue.ofString('10xz0101');
    final vectors = [
      Vector({'validIn': 1, 'readyOut': 0, 'dataIn': value},
          {'validOut': 1, 'readyIn': 0, 'dataOut': value}),
      Vector({'readyOut': 1}, {'validOut': 1, 'readyIn': 1, 'dataOut': value}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    checkIverilogVector(dut, vectors);
  });

  test('predicate drops nonmatches and backpressures matches', () async {
    final dut = _TransformHarness(buffered: false, filter: true);
    await dut.build();
    final vectors = [
      Vector({'validIn': 1, 'readyOut': 0, 'dataIn': 0x20},
          {'validOut': 0, 'readyIn': 1}),
      Vector({'dataIn': 0x21}, {'validOut': 1, 'readyIn': 0, 'dataOut': 0x21}),
      Vector({'readyOut': 1}, {'validOut': 1, 'readyIn': 1, 'dataOut': 0x21}),
      Vector({'dataIn': 0x22}, {'validOut': 0, 'readyIn': 1}),
      Vector({'dataIn': 0x23, 'validIn': 0}, {'validOut': 0}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    checkIverilogVector(dut, vectors);
  });

  test('predicate requires a one-bit result and a stable identity', () {
    Module create({Logic Function(Logic)? predicate, String? predicateName}) =>
        ReadyValidMetadataAdapter<Logic, Logic>(
          upstream: ReadyAndValidInterface(Logic(width: 8)),
          downstream: ReadyAndValidInterface(Logic(width: 8)),
          transform: (value) => value,
          transformName: 'identity',
          predicate: predicate,
          predicateName: predicateName,
        );
    Logic odd(Logic data) => data[0];
    expect(() => create(predicate: odd), throwsArgumentError);
    expect(() => create(predicateName: 'odd'), throwsArgumentError);
    expect(() => create(predicate: odd, predicateName: 'bad-name'),
        throwsArgumentError);
    expect(() => create(predicate: (value) => value, predicateName: 'wide'),
        throwsArgumentError);
    expect({
      create().definitionName,
      create(predicate: odd, predicateName: 'odd').definitionName,
      create(predicate: (value) => ~odd(value), predicateName: 'even')
          .definitionName,
    }, hasLength(3));
  });

  test('buffered transform holds and replaces typed four-state values',
      () async {
    final dut = _TransformHarness(buffered: true);
    await dut.build();
    final first = LogicValue.ofString('10xz0101');
    final second = LogicValue.ofString('1z0x1100');
    final vectors = [
      Vector(
          {'clk': 0, 'reset': 1, 'validIn': 0, 'readyOut': 0, 'dataIn': 0}, {}),
      Vector({'clk': 1}, {'validOut': 0, 'readyIn': 1}),
      Vector({'clk': 0, 'reset': 0, 'validIn': 1, 'dataIn': first}, {}),
      Vector({'clk': 1}, {'validOut': 1, 'dataOut': first, 'readyIn': 0}),
      Vector({'clk': 0, 'dataIn': second}, {}),
      Vector({'clk': 1}, {'validOut': 1, 'dataOut': first, 'readyIn': 0}),
      Vector({'clk': 0, 'readyOut': 1}, {'readyIn': 1}),
      Vector({'clk': 1}, {'validOut': 1, 'dataOut': second}),
      Vector({'clk': 0, 'validIn': 0}, {}),
      Vector({'clk': 1}, {'validOut': 0}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    checkIverilogVector(dut, vectors);
  });

  for (final buffered in [false, true]) {
    for (final reverse in [false, true]) {
      test('unpacked output transform buffered=$buffered reverse=$reverse',
          () async {
        final dut =
            _UnpackedTransformHarness(buffered: buffered, reverse: reverse);
        await dut.build();
        final first = LogicValue.ofString('1z0x110010xz0101');
        final second = LogicValue.ofString('0x111z00101z001x');
        Map<String, LogicValue> lanes(LogicValue input) => {
              'out0': input.getRange(reverse ? 8 : 0, reverse ? 16 : 8),
              'out1': input.getRange(reverse ? 0 : 8, reverse ? 8 : 16),
            };
        final vectors = buffered
            ? [
                Vector({
                  'clk': 0,
                  'reset': 1,
                  'validIn': 0,
                  'readyOut': 0,
                  'dataIn': 0
                }, {}),
                Vector({'clk': 1}, {'validOut': 0, 'readyIn': 1}),
                Vector(
                    {'clk': 0, 'reset': 0, 'validIn': 1, 'dataIn': first}, {}),
                Vector(
                    {'clk': 1}, {'validOut': 1, 'readyIn': 0, ...lanes(first)}),
                Vector({'clk': 0, 'dataIn': second}, {...lanes(first)}),
                Vector({'clk': 1}, {'validOut': 1, ...lanes(first)}),
                Vector({'clk': 0, 'readyOut': 1}, {'readyIn': 1}),
                Vector({'clk': 1}, {'validOut': 1, ...lanes(second)}),
              ]
            : [
                Vector({'validIn': 1, 'readyOut': 0, 'dataIn': first},
                    {'validOut': 1, 'readyIn': 0, ...lanes(first)}),
                Vector({'readyOut': 1, 'dataIn': second},
                    {'validOut': 1, 'readyIn': 1, ...lanes(second)}),
              ];
        await SimCompare.checkFunctionalVector(dut, vectors);
        checkIverilogVector(dut, vectors);
      });
    }
  }
}
