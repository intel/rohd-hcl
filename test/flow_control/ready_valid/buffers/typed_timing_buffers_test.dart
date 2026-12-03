// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

enum _Kind { registered, fallThrough, skid, slice, pipeline }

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
  String get payloadShapeMetadata => 'original';

  _BadClone({super.name}) : super(width: 8);

  @override
  _Domain clone({String? name}) => _Domain('different', name: name);
}

class _Word extends LogicStructure {
  _Word({String? name})
      : super([Logic(name: 'low', width: 4), Logic(name: 'high', width: 4)],
            name: name ?? 'data');

  @override
  _Word clone({String? name}) => _Word(name: name ?? this.name);
}

Module _buffer(_Kind kind, Logic clk, Logic reset,
    ReadyValidInterface<Logic> upstream, ReadyValidInterface<Logic> downstream,
    {Logic? control}) {
  switch (kind) {
    case _Kind.registered:
      return ReadyValidRegister<Logic>(
          clk: clk, reset: reset, upstream: upstream, downstream: downstream);
    case _Kind.fallThrough:
      return ReadyValidFallThroughBuffer<Logic>(
          clk: clk, reset: reset, upstream: upstream, downstream: downstream);
    case _Kind.skid:
      return ReadyValidSkidBuffer<Logic>(
          clk: clk,
          reset: reset,
          upstream: upstream,
          downstream: downstream,
          admission: control);
    case _Kind.slice:
      return ReadyValidRegisterSlice<Logic>(
          clk: clk,
          reset: reset,
          upstream: upstream,
          downstream: downstream,
          flush: control);
    case _Kind.pipeline:
      return ReadyValidElasticPipeline<Logic>(
          clk: clk,
          reset: reset,
          upstream: upstream,
          downstream: downstream,
          depth: 1);
  }
}

class _BufferHarness extends Module {
  _BufferHarness(_Kind kind, {required bool unpacked}) {
    final Logic payload = unpacked
        ? TypedLogicArray<Logic, LogicValue>(
            [2], ({name}) => Logic(width: 4, name: name),
            name: 'data', numUnpackedDimensions: 1)
        : _Word();
    final upstream = ReadyValidInterface<Logic>(payload);
    final downstream =
        ReadyValidInterface<Logic>(Logic(name: 'data', width: 8));
    upstream.data <= addInput('dataIn', Logic(width: 8), width: 8);
    upstream.valid <= addInput('validIn', Logic());
    downstream.ready <= addInput('readyOut', Logic());
    _buffer(kind, addInput('clk', Logic()), addInput('reset', Logic()),
        upstream, downstream);
    addOutput('readyIn') <= upstream.ready;
    addOutput('validOut') <= downstream.valid;
    addOutput('dataOut', width: 8) <= downstream.data;
  }
}

class _DelayHarness extends Module {
  _DelayHarness({required bool unpacked}) {
    final Logic payload = unpacked
        ? TypedLogicArray<Logic, LogicValue>(
            [2], ({name}) => Logic(width: 4, name: name),
            name: 'data', numUnpackedDimensions: 1)
        : _Word();
    final upstream = ValidOnlyInterface<Logic>(payload);
    final downstream = ValidOnlyInterface<Logic>(Logic(name: 'data', width: 8));
    upstream.data <= addInput('dataIn', Logic(width: 8), width: 8);
    upstream.valid <= addInput('validIn', Logic());
    ValidOnlyDelay<Logic>(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      advance: addInput('advance', Logic()),
      flush: addInput('flush', Logic()),
      upstream: upstream,
      downstream: downstream,
      latency: 2,
    );
    addOutput('validOut') <= downstream.valid;
    addOutput('dataOut', width: 8) <= downstream.data;
  }
}

class _ControlledBufferHarness extends Module {
  _ControlledBufferHarness(_Kind kind) {
    final upstream = ReadyValidInterface<Logic>(_Word());
    final downstream =
        ReadyValidInterface<Logic>(Logic(name: 'data', width: 8));
    upstream.data <= addInput('dataIn', Logic(width: 8), width: 8);
    upstream.valid <= addInput('validIn', Logic());
    downstream.ready <= addInput('readyOut', Logic());
    _buffer(kind, addInput('clk', Logic()), addInput('reset', Logic()),
        upstream, downstream,
        control: addInput('control', Logic()));
    addOutput('validOut') <= downstream.valid;
    addOutput('dataOut', width: 8) <= downstream.data;
  }
}

class _MixedSkidHarness extends Module {
  _MixedSkidHarness() {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final valid = addInput('validIn', Logic());
    final data = addInput('dataIn', Logic(width: 8), width: 8);
    final admission = addInput('admission', Logic());
    for (final unpacked in [false, true]) {
      final Logic payload = unpacked
          ? TypedLogicArray<Logic, LogicValue>(
              [2], ({name}) => Logic(width: 4, name: name),
              name: 'data', numUnpackedDimensions: 1)
          : _Word();
      final upstream = ReadyValidInterface<Logic>(payload);
      final downstream =
          ReadyValidInterface<Logic>(Logic(name: 'data', width: 8));
      upstream.valid <= valid;
      upstream.data <= data;
      downstream.ready <= Const(0);
      _buffer(_Kind.skid, clk, reset, upstream, downstream,
          control: unpacked ? admission : null);
      final suffix = unpacked ? 'array' : 'word';
      addOutput('valid_$suffix') <= downstream.valid;
      addOutput('data_$suffix', width: 8) <= downstream.data;
    }
  }
}

void main() {
  tearDown(Simulator.reset);
  Logic domain(String value) => _Domain(value, name: 'data');
  Logic packed() => Logic(name: 'data', width: 8);
  ReadyValidInterface<Logic> channel(Logic payload) =>
      ReadyValidInterface<Logic>(payload);

  for (final kind in _Kind.values) {
    test('$kind validates schemas and identifies both ports', () {
      Module create(Logic input, Logic output, {Logic? control}) =>
          _buffer(kind, Logic(), Logic(), channel(input), channel(output),
              control: control);
      expect(() => create(domain('a'), domain('b')), throwsA(isA<Exception>()));
      expect(() => create(_BadClone(name: 'data'), packed()),
          throwsA(isA<Exception>()));
      expect(create(domain('a'), packed()).definitionName,
          isNot(create(domain('b'), packed()).definitionName));
      expect(create(packed(), domain('a')).definitionName,
          isNot(create(packed(), domain('b')).definitionName));
      expect(create(packed(), Logic(name: 'other', width: 8)).definitionName,
          isNot(create(packed(), packed()).definitionName));
      if (kind == _Kind.skid || kind == _Kind.slice) {
        expect(create(packed(), packed()).definitionName,
            isNot(create(packed(), packed(), control: Logic()).definitionName));
      }
    });

    for (final unpacked in [false, true]) {
      test('$kind retains packed-bridge data while stalled unpacked=$unpacked',
          () async {
        final dut = _BufferHarness(kind, unpacked: unpacked);
        await dut.build();
        final value = LogicValue.ofString('10xz0101');
        final vectors = [
          Vector(
              {'clk': 0, 'reset': 1, 'dataIn': 0, 'validIn': 0, 'readyOut': 0},
              {}),
          Vector({'clk': 1}, {'validOut': 0}),
          Vector({'clk': 0, 'reset': 0, 'dataIn': value, 'validIn': 1},
              {'readyIn': 1}),
          Vector({'clk': 1}, {'validOut': 1, 'dataOut': value}),
          Vector({'clk': 0, 'validIn': 0, 'dataIn': 0},
              {'validOut': 1, 'dataOut': value}),
          Vector({'clk': 1}, {'validOut': 1, 'dataOut': value}),
          Vector({'clk': 0, 'readyOut': 1}, {'validOut': 1, 'dataOut': value}),
          Vector({'clk': 1}, {'validOut': 0}),
        ];
        await SimCompare.checkFunctionalVector(dut, vectors);
        SimCompare.checkIverilogVector(dut, vectors);
      });
    }
  }

  test('skid buffer retains a stalled item when admission closes', () async {
    final dut = _ControlledBufferHarness(_Kind.skid);
    await dut.build();
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'validIn': 0,
        'readyOut': 0,
        'control': 1,
        'dataIn': 0
      }, {}),
      Vector({'clk': 1}, {'validOut': 0}),
      Vector({'clk': 0, 'reset': 0, 'validIn': 1, 'dataIn': 0xa5}, {}),
      Vector({'clk': 1}, {'validOut': 1, 'dataOut': 0xa5}),
      Vector({'clk': 0, 'validIn': 0, 'control': 0}, {'validOut': 1}),
      Vector({'clk': 1}, {'validOut': 1, 'dataOut': 0xa5}),
      Vector({'clk': 0, 'readyOut': 1}, {'validOut': 1, 'dataOut': 0xa5}),
      Vector({'clk': 1}, {'validOut': 0}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('register slice flush discards a stalled item', () async {
    final dut = _ControlledBufferHarness(_Kind.slice);
    await dut.build();
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'validIn': 0,
        'readyOut': 0,
        'control': 0,
        'dataIn': 0
      }, {}),
      Vector({'clk': 1}, {'validOut': 0}),
      Vector({'clk': 0, 'reset': 0, 'validIn': 1, 'dataIn': 0xa5}, {}),
      Vector({'clk': 1}, {'validOut': 1, 'dataOut': 0xa5}),
      Vector({'clk': 0, 'validIn': 0, 'control': 1}, {'validOut': 1}),
      Vector({'clk': 1}, {'validOut': 0}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('skid buffer configurations coexist in one RTL hierarchy', () async {
    final dut = _MixedSkidHarness();
    await dut.build();
    final value = LogicValue.ofString('10xz0101');
    final vectors = [
      Vector(
          {'clk': 0, 'reset': 1, 'validIn': 0, 'admission': 0, 'dataIn': value},
          {}),
      Vector({'clk': 1}, {'valid_word': 0, 'valid_array': 0}),
      Vector({'clk': 0, 'reset': 0, 'validIn': 1},
          {'valid_word': 1, 'valid_array': 0}),
      Vector({'clk': 1}, {'valid_word': 1, 'data_word': value}),
      Vector({'clk': 0, 'admission': 1}, {'valid_array': 1}),
      Vector({
        'clk': 1
      }, {
        'valid_word': 1,
        'data_word': value,
        'valid_array': 1,
        'data_array': value
      }),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('valid-only delay checks schemas and identifies endpoints', () {
    ValidOnlyDelay<Logic> create(Logic input, Logic output) =>
        ValidOnlyDelay<Logic>(
          clk: Logic(),
          reset: Logic(),
          upstream: ValidOnlyInterface<Logic>(input),
          downstream: ValidOnlyInterface<Logic>(output),
          latency: 2,
        );
    expect(() => create(domain('a'), domain('b')), throwsArgumentError);
    expect(() => create(_BadClone(name: 'data'), packed()),
        throwsA(isA<Exception>()));
    expect(create(domain('a'), packed()).definitionName,
        isNot(create(domain('b'), packed()).definitionName));
    expect(create(packed(), domain('a')).definitionName,
        isNot(create(packed(), domain('b')).definitionName));
    expect(create(packed(), Logic(name: 'other', width: 8)).definitionName,
        isNot(create(packed(), packed()).definitionName));
  });

  for (final unpacked in [false, true]) {
    test(
        'valid-only delay retains data through stalls and flush '
        'unpacked=$unpacked', () async {
      final dut = _DelayHarness(unpacked: unpacked);
      await dut.build();
      final value = LogicValue.ofString('10xz0101');
      final vectors = [
        Vector({
          'clk': 0,
          'reset': 1,
          'advance': 0,
          'flush': 0,
          'validIn': 0,
          'dataIn': 0
        }, {}),
        Vector({'clk': 1}, {'validOut': 0}),
        Vector(
            {'clk': 0, 'reset': 0, 'advance': 1, 'validIn': 1, 'dataIn': value},
            {}),
        Vector({'clk': 1}, {'validOut': 0}),
        Vector({'clk': 0, 'advance': 0, 'validIn': 0, 'dataIn': 0}, {}),
        Vector({'clk': 1}, {'validOut': 0}),
        Vector({'clk': 0, 'advance': 1}, {}),
        Vector({'clk': 1}, {'validOut': 1, 'dataOut': value}),
        Vector({'clk': 0, 'advance': 0, 'flush': 1}, {'validOut': 1}),
        Vector({'clk': 1}, {'validOut': 0}),
      ];
      await SimCompare.checkFunctionalVector(dut, vectors);
      SimCompare.checkIverilogVector(dut, vectors);
    });
  }
}
