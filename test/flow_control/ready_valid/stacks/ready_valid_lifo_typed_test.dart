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

class _StackHarness extends Module {
  _StackHarness({required bool ram, required bool packedOutput}) {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final upstream = ReadyValidInterface<Logic>(_Word());
    final downstream = ReadyValidInterface<Logic>(
        packedOutput ? Logic(name: 'data', width: 8) : _Word());
    upstream.data <= addInput('data', Logic(width: 8), width: 8);
    upstream.valid <= addInput('valid', Logic());
    downstream.ready <= addInput('ready', Logic());
    if (ram) {
      ReadyValidRamLifo<Logic>(
          clk: clk,
          reset: reset,
          upstream: upstream,
          downstream: downstream,
          depth: 2);
    } else {
      ReadyValidLifo<Logic>(
          clk: clk,
          reset: reset,
          upstream: upstream,
          downstream: downstream,
          depth: 2);
    }
    addOutput('out', width: 8) <= downstream.data;
    addOutput('outValid') <= downstream.valid;
    addOutput('inReady') <= upstream.ready;
  }
}

class _CoreHarness extends Module {
  _CoreHarness() {
    final push = _Word()..gets(addInput('data', Logic(width: 8), width: 8));
    final stack = Lifo<Logic>(
      addInput('clk', Logic()),
      addInput('reset', Logic()),
      pushEnable: addInput('push', Logic()),
      pushData: push,
      popEnable: addInput('pop', Logic()),
      replaceTopEnable: addInput('replace', Logic()),
      replaceTopData: addInput('replacement', Logic(width: 8), width: 8),
      depth: 2,
    );
    addOutput('out', width: 8) <= stack.topData;
    addOutput('empty') <= stack.empty;
  }
}

void main() {
  tearDown(Simulator.reset);

  Logic domain(String value) => _Domain(value, name: 'data');
  Logic packed() => Logic(name: 'data', width: 8);
  ReadyValidInterface<Logic> channel(Logic payload) =>
      ReadyValidInterface<Logic>(payload);

  Lifo<Logic> core(Logic push, Logic replacement) => Lifo<Logic>(
        Logic(),
        Logic(),
        pushEnable: Logic(),
        pushData: push,
        popEnable: Logic(),
        replaceTopEnable: Logic(),
        replaceTopData: replacement,
        depth: 2,
      );

  ReadyValidLifo<Logic> stack(Logic input, Logic output) =>
      ReadyValidLifo<Logic>(
        clk: Logic(),
        reset: Logic(),
        upstream: channel(input),
        downstream: channel(output),
        depth: 2,
      );

  ReadyValidRamLifo<Logic> ramStack(Logic input, Logic output,
          {Logic? replacement}) =>
      ReadyValidRamLifo<Logic>(
        clk: Logic(),
        reset: Logic(),
        upstream: channel(input),
        downstream: channel(output),
        replaceTop: replacement == null ? null : channel(replacement),
        depth: 2,
      );

  test('LIFO validates schemas and shares names across equal widths', () {
    expect(() => core(domain('a'), domain('b')), throwsArgumentError);
    expect(() => stack(domain('a'), domain('b')), throwsA(isA<Exception>()));
    expect(() => ramStack(domain('a'), packed(), replacement: domain('b')),
        throwsArgumentError);
    expect(() => ramStack(packed(), domain('a'), replacement: domain('b')),
        throwsArgumentError);
    expect(() => core(_BadClone(name: 'data'), packed()),
        throwsA(isA<Exception>()));
    expect(() => stack(_BadClone(name: 'data'), packed()),
        throwsA(isA<Exception>()));
    expect(() => ramStack(_BadClone(name: 'data'), packed()),
        throwsA(isA<Exception>()));
    expect(core(domain('a'), packed()).definitionName,
        equals(core(domain('b'), packed()).definitionName));
    expect(stack(packed(), domain('a')).definitionName,
        equals(stack(packed(), domain('b')).definitionName));
    expect(ramStack(packed(), domain('a')).definitionName,
        equals(ramStack(packed(), domain('b')).definitionName));
    expect(
        ramStack(packed(), packed()).definitionName,
        isNot(ramStack(packed(), packed(), replacement: packed())
            .definitionName));
  });

  test('LIFO accepts packed replacement for a structured push', () async {
    final dut = _CoreHarness();
    await dut.build();
    final replacement = LogicValue.ofString('10xz0101');
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'push': 0,
        'pop': 0,
        'replace': 0,
        'data': 0,
        'replacement': replacement
      }, {}),
      Vector({'clk': 1}, {'empty': 1}),
      Vector({'clk': 0, 'reset': 0, 'push': 1, 'data': 0x12}, {}),
      Vector({'clk': 1}, {'empty': 0, 'out': 0x12}),
      Vector({'clk': 0, 'push': 0, 'replace': 1}, {}),
      Vector({'clk': 1}, {'empty': 0, 'out': replacement}),
      Vector({'clk': 0, 'replace': 0}, {'out': replacement}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    checkIverilogVector(dut, vectors);
  });

  for (final ram in [false, true]) {
    for (final packedOutput in [false, true]) {
      test(
          'stack ram=$ram packed=$packedOutput retains stalled four-state data',
          () async {
        final dut = _StackHarness(ram: ram, packedOutput: packedOutput);
        await dut.build();
        final value = LogicValue.ofString('10xz0101');
        final vectors = [
          Vector({'clk': 0, 'reset': 1, 'data': 0, 'valid': 0, 'ready': 0}, {}),
          Vector({'clk': 1}, {'outValid': 0}),
          Vector({'clk': 0, 'reset': 0, 'data': value, 'valid': 1},
              {'inReady': 1}),
          Vector({'clk': 1}, {'outValid': 1, 'out': value}),
          Vector(
              {'clk': 0, 'valid': 0, 'data': 0}, {'outValid': 1, 'out': value}),
          Vector({'clk': 1}, {'outValid': 1, 'out': value}),
          Vector({'clk': 0, 'ready': 1}, {'outValid': 1, 'out': value}),
          Vector({'clk': 1}, {'outValid': 0}),
        ];
        await SimCompare.checkFunctionalVector(dut, vectors);
        checkIverilogVector(dut, vectors);
      });
    }
  }
}
