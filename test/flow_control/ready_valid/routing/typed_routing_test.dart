// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../../environment/icarus_test_utils.dart';

enum _Fanout { demux, broadcast, selective }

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

ReadyValidInterface<Logic> _channel(Logic data) =>
    ReadyAndValidInterface<Logic>(data);

Module _fanout(_Fanout kind, ReadyValidInterface<Logic> upstream,
    List<ReadyValidInterface<Logic>> downstreams,
    {Logic? clk, Logic? reset, Logic? select}) {
  switch (kind) {
    case _Fanout.demux:
      return ReadyValidDemux<Logic>(
          upstream: upstream, downstreams: downstreams, select: select!);
    case _Fanout.broadcast:
      return ReadyValidBroadcastFork<Logic>(
          upstream: upstream, downstreams: downstreams);
    case _Fanout.selective:
      return ReadyValidSelectiveFork<Logic>(
          clk: clk!,
          reset: reset!,
          upstream: upstream,
          downstreams: downstreams,
          selection: select!);
  }
}

class _FanoutHarness extends Module {
  _FanoutHarness(_Fanout kind) {
    final upstream = _channel(Logic(name: 'data', width: 8));
    final downstreams = [
      _channel(_Word()),
      _channel(_Domain('b', name: 'data'))
    ];
    upstream.data <= addInput('dataIn', Logic(width: 8), width: 8);
    upstream.valid <= addInput('validIn', Logic());
    for (var index = 0; index < downstreams.length; index++) {
      downstreams[index].ready <= addInput('ready$index', Logic());
      addOutput('valid$index') <= downstreams[index].valid;
      addOutput('data$index', width: 8) <= downstreams[index].data;
    }
    _fanout(kind, upstream, downstreams,
        clk: kind == _Fanout.selective ? addInput('clk', Logic()) : null,
        reset: kind == _Fanout.selective ? addInput('reset', Logic()) : null,
        select: kind == _Fanout.selective
            ? addInput('select', Logic(width: 2), width: 2)
            : kind == _Fanout.demux
                ? addInput('select', Logic())
                : null);
    addOutput('readyIn') <= upstream.ready;
  }
}

class _JoinHarness extends Module {
  _JoinHarness() {
    final first = _channel(Logic(name: 'first', width: 8));
    final second = _channel(_Domain('second', name: 'second'));
    final downstream = ReadyValidInterface<JoinedPayload<Logic, Logic>>(
      JoinedPayload<Logic, Logic>(
          _Word(name: 'first'), Logic(name: 'second', width: 8)),
    );
    first.data <= addInput('firstData', Logic(width: 8), width: 8);
    second.data <= addInput('secondData', Logic(width: 8), width: 8);
    first.valid <= addInput('firstValid', Logic());
    second.valid <= addInput('secondValid', Logic());
    downstream.ready <= addInput('readyOut', Logic());
    ReadyValidJoin<Logic, Logic>(
        clk: addInput('clk', Logic()),
        reset: addInput('reset', Logic()),
        first: first,
        second: second,
        downstream: downstream);
    addOutput('firstReady') <= first.ready;
    addOutput('secondReady') <= second.ready;
    addOutput('validOut') <= downstream.valid;
    addOutput('firstOut', width: 8) <= downstream.data.first;
    addOutput('secondOut', width: 8) <= downstream.data.second;
  }
}

class _MixedForkHarness extends Module {
  _MixedForkHarness() {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final data = addInput('dataIn', Logic(width: 8), width: 8);
    final valid = addInput('validIn', Logic());
    for (final (index, payload)
        in [_Word(), _Domain('b', name: 'data')].indexed) {
      final upstream = _channel(payload);
      final downstream = _channel(Logic(name: 'data', width: 8));
      upstream.data <= data;
      upstream.valid <= valid;
      downstream.ready <= Const(1);
      _fanout(_Fanout.selective, upstream, [downstream],
          clk: clk, reset: reset, select: Const(1));
      addOutput('valid$index') <= downstream.valid;
      addOutput('data$index', width: 8) <= downstream.data;
    }
  }
}

class _UnpackedForkHarness extends Module {
  _UnpackedForkHarness() {
    final upstream = _channel(TypedLogicArray<Logic, LogicValue>(
        [2], ({name}) => Logic(width: 4, name: name),
        name: 'data', numUnpackedDimensions: 1));
    final downstream = _channel(Logic(name: 'data', width: 8));
    upstream.data <= addInput('dataIn', Logic(width: 8), width: 8);
    upstream.valid <= addInput('validIn', Logic());
    downstream.ready <= addInput('readyOut', Logic());
    _fanout(_Fanout.selective, upstream, [downstream],
        clk: addInput('clk', Logic()),
        reset: addInput('reset', Logic()),
        select: Const(1));
    addOutput('readyIn') <= upstream.ready;
    addOutput('validOut') <= downstream.valid;
    addOutput('dataOut', width: 8) <= downstream.data;
  }
}

void main() {
  tearDown(Simulator.reset);

  Logic domain(String metadata, {String name = 'data'}) =>
      _Domain(metadata, name: name);
  Logic packed({String name = 'data'}) => Logic(name: name, width: 8);

  for (final kind in _Fanout.values) {
    test('$kind checks every output and shares names across equal widths', () {
      Module create(Logic input, List<Logic> outputs) => _fanout(
          kind, _channel(input), outputs.map(_channel).toList(),
          clk: Logic(),
          reset: Logic(),
          select: Logic(width: kind == _Fanout.selective ? outputs.length : 1));

      expect(() => create(domain('a'), [packed(), domain('b')]),
          throwsArgumentError);
      expect(() => create(packed(), [_BadClone(name: 'data')]),
          throwsA(isA<Exception>()));
      final mixed = create(packed(), [domain('a'), domain('b')]);
      expect(mixed.definitionName,
          equals(create(packed(), [domain('a'), domain('c')]).definitionName));
      expect(
          mixed.definitionName,
          equals(create(packed(), [domain('a'), domain('b', name: 'other')])
              .definitionName));
      expect(create(domain('a'), [packed()]).definitionName,
          equals(create(domain('b'), [packed()]).definitionName));
    });

    test('$kind routes independent packed bridges in simulation and RTL',
        () async {
      final dut = _FanoutHarness(kind);
      await dut.build();
      final value = LogicValue.ofString('10xz0101');
      final vectors = kind == _Fanout.selective
          ? [
              Vector({
                'clk': 0,
                'reset': 1,
                'dataIn': 0,
                'validIn': 0,
                'ready0': 0,
                'ready1': 0,
                'select': 3,
              }, {}),
              Vector({'clk': 1}, {'valid0': 0, 'valid1': 0}),
              Vector({'clk': 0, 'reset': 0, 'dataIn': value, 'validIn': 1},
                  {'readyIn': 1}),
              Vector({'clk': 1},
                  {'valid0': 1, 'valid1': 1, 'data0': value, 'data1': value}),
              Vector({'clk': 0, 'validIn': 0, 'ready0': 1},
                  {'valid0': 1, 'valid1': 1, 'data1': value}),
              Vector({'clk': 1}, {'valid0': 0, 'valid1': 1, 'data1': value}),
              Vector({'clk': 0, 'ready0': 0}, {'valid1': 1, 'data1': value}),
              Vector({'clk': 1}, {'valid1': 1, 'data1': value}),
              Vector({'clk': 0, 'ready1': 1}, {'valid1': 1, 'data1': value}),
              Vector({'clk': 1}, {'valid1': 0}),
            ]
          : [
              Vector({
                'dataIn': value,
                'validIn': 1,
                'ready0': 1,
                'ready1': 1,
                if (kind == _Fanout.demux) 'select': 0,
              }, {
                'readyIn': 1,
                'valid0': 1,
                'valid1': kind == _Fanout.broadcast ? 1 : 0,
                'data0': value,
                'data1': value,
              }),
            ];
      await SimCompare.checkFunctionalVector(dut, vectors);
      checkIverilogVector(dut, vectors);
    });
  }

  test('selective fork core validates and identifies payload schemas', () {
    SelectiveForkCoreBinding<Logic> create(Logic payload) =>
        SelectiveForkCoreFunctor<Logic>(outputCount: 1).construct(
          SelectiveForkCoreRequest<Logic>(
              clk: Logic(),
              reset: Logic(),
              payload: payload,
              selection: Logic(),
              load: Logic(),
              advance: Logic()),
          name: 'core',
        );
    expect(() => create(_BadClone(name: 'data')), throwsA(isA<Exception>()));
    expect(create(domain('a')).module.definitionName,
        equals(create(domain('b')).module.definitionName));
  });

  test('different selective fork schemas coexist in generated RTL', () async {
    final dut = _MixedForkHarness();
    await dut.build();
    checkIverilogVector(dut, [], buildOnly: true);
  });

  test('selective fork retains an unpacked array through a packed bridge',
      () async {
    final dut = _UnpackedForkHarness();
    await dut.build();
    final value = LogicValue.ofString('10xz0101');
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'dataIn': 0,
        'validIn': 0,
        'readyOut': 0,
      }, {}),
      Vector({'clk': 1}, {'validOut': 0}),
      Vector({'clk': 0, 'reset': 0, 'dataIn': value, 'validIn': 1},
          {'readyIn': 1}),
      Vector({'clk': 1}, {'validOut': 1, 'dataOut': value}),
      Vector({'clk': 0, 'validIn': 0}, {'validOut': 1, 'dataOut': value}),
      Vector({'clk': 1}, {'validOut': 1, 'dataOut': value}),
      Vector({'clk': 0, 'readyOut': 1}, {'validOut': 1, 'dataOut': value}),
      Vector({'clk': 1}, {'validOut': 0}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    checkIverilogVector(dut, vectors);
  });

  test('join checks corresponding fields and names its complete configuration',
      () {
    ReadyValidJoin<Logic, Logic> create(
            Logic first, Logic second, Logic firstOutput, Logic secondOutput,
            {Logic? firstAdmission}) =>
        ReadyValidJoin<Logic, Logic>(
          clk: Logic(),
          reset: Logic(),
          first: _channel(first),
          second: _channel(second),
          downstream: ReadyValidInterface<JoinedPayload<Logic, Logic>>(
              JoinedPayload<Logic, Logic>(firstOutput, secondOutput)),
          firstAdmission: firstAdmission,
        );
    expect(() => create(domain('a'), packed(), domain('b'), packed()),
        throwsArgumentError);
    expect(() => create(packed(), domain('a'), packed(), domain('b')),
        throwsArgumentError);
    expect(() => create(packed(), packed(), _BadClone(name: 'data'), packed()),
        throwsA(isA<Exception>()));
    final base = create(packed(), domain('a'), _Word(), packed());
    expect(
        base.definitionName,
        equals(
            create(packed(), domain('b'), _Word(), packed()).definitionName));
    expect(
        base.definitionName,
        isNot(create(packed(), domain('a'), _Word(), packed(),
                firstAdmission: Logic())
            .definitionName));
  });

  test('join preserves independent packed bridges while stalled', () async {
    final dut = _JoinHarness();
    await dut.build();
    final first = LogicValue.ofString('10xz0101');
    final second = LogicValue.ofString('0110z1x0');
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'firstData': 0,
        'secondData': 0,
        'firstValid': 0,
        'secondValid': 0,
        'readyOut': 0,
      }, {}),
      Vector({'clk': 1}, {'validOut': 0}),
      Vector({'clk': 0, 'reset': 0, 'firstData': first, 'firstValid': 1},
          {'firstReady': 1}),
      Vector({'clk': 1}, {'validOut': 0, 'firstReady': 0}),
      Vector({
        'clk': 0,
        'firstValid': 0,
        'secondData': second,
        'secondValid': 1,
      }, {
        'secondReady': 1,
      }),
      Vector(
          {'clk': 1}, {'validOut': 1, 'firstOut': first, 'secondOut': second}),
      Vector({'clk': 0, 'secondValid': 0},
          {'validOut': 1, 'firstOut': first, 'secondOut': second}),
      Vector(
          {'clk': 1}, {'validOut': 1, 'firstOut': first, 'secondOut': second}),
      Vector({'clk': 0, 'readyOut': 1},
          {'validOut': 1, 'firstOut': first, 'secondOut': second}),
      Vector({'clk': 1}, {'validOut': 0}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    checkIverilogVector(dut, vectors);
  });
}
