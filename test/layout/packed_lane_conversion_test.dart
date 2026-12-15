// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// packed_lane_conversion_test.dart
// Tests typed lane packing and unpacking.
//
// 2026 November 15
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

import '../environment/verilator_test_utils.dart';

class _Beat extends LogicStructure {
  _Beat({String? name})
      : super([Logic(name: 'low', width: 3), Logic(name: 'high', width: 5)],
            name: name ?? 'beat');

  @override
  _Beat clone({String? name}) => _Beat(name: name ?? this.name);
}

class _OtherBeat extends LogicStructure {
  _OtherBeat({String? name})
      : super([Logic(name: 'other', width: 8)], name: name ?? 'otherBeat');

  @override
  _OtherBeat clone({String? name}) => _OtherBeat(name: name ?? this.name);
}

class _MisclonedBeat extends Logic implements PayloadShapeMetadata {
  @override
  final String payloadShapeMetadata;

  _MisclonedBeat(this.payloadShapeMetadata, {super.name}) : super(width: 8);

  @override
  _MisclonedBeat clone({String? name}) =>
      _MisclonedBeat('wrong', name: name ?? this.name);
}

class _Domain extends Logic implements PayloadShapeMetadata {
  @override
  final String payloadShapeMetadata;

  _Domain(this.payloadShapeMetadata, {super.name}) : super(width: 8);

  @override
  _Domain clone({String? name}) =>
      _Domain(payloadShapeMetadata, name: name ?? this.name);
}

class _MisclonedArray extends TypedLogicArray<Logic, LogicValue> {
  _MisclonedArray(String domain, {super.name})
      : super([2], ({name}) => _Domain(domain, name: name));

  @override
  _MisclonedArray clone({String? name}) =>
      _MisclonedArray('changed', name: name);
}

TypedLogicArray<Logic, LogicValue> _domains(List<String?> domains) =>
    TypedLogicArray<Logic, LogicValue>(
      [domains.length],
      ({name}) {
        final index = int.parse(name!.split('_').last);
        final domain = domains[index];
        return domain == null
            ? Logic(name: name, width: 8)
            : _Domain(domain, name: name);
      },
      name: 'lanes',
    );

LogicValue _identityValue(LogicValue value) => value;
const _otherCodec =
    LogicValueCodec<LogicValue>(decode: _identityValue, encode: _identityValue);

typedef _BeatValue = ({LogicValue low, LogicValue high});

_BeatValue _decodeBeat(LogicValue bits) =>
    (low: bits.getRange(0, 3), high: bits.getRange(3, 8));

LogicValue _encodeBeat(_BeatValue beat) => LogicValue.of([beat.high, beat.low]);

const _beatCodec =
    LogicValueCodec<_BeatValue>(decode: _decodeBeat, encode: _encodeBeat);

class _RoundTrip extends Module {
  _RoundTrip(PackedLaneOrder order, int unpacked,
      {bool internal = false, bool unnamed = false})
      : super(
            definitionName:
                'PackedLaneRoundTrip_${order.name}_${unpacked}_$internal') {
    final schema = TypedLogicArray<_Beat, LogicValue>(
      [2],
      _Beat.new,
      name: unnamed ? null : 'inputLanes',
      numUnpackedDimensions: unpacked,
    );
    final input = internal ? schema : addTypedInput('laneInput', schema);
    if (internal) {
      input.arrayElements[0] <= addInput('first', Logic(width: 8), width: 8);
      input.arrayElements[1] <= addInput('second', Logic(width: 8), width: 8);
    }
    final packer = PackedLanePacker(input, laneOrder: order);
    final unpacker = PackedLaneUnpacker(packer.packed,
        lanes: input.clone(), laneOrder: order);
    addOutput('packedOut', width: 16) <= packer.packed;
    addOutput('firstOut', width: 8) <= unpacker.lanes.arrayElements[0];
    addOutput('secondOut', width: 8) <= unpacker.lanes.arrayElements[1];
  }
}

class _PermutationHarness extends Module {
  _PermutationHarness() {
    final lanes = TypedLogicArray<_Beat, LogicValue>([2], _Beat.new);
    for (var index = 0; index < 2; index++) {
      lanes.arrayElements[index] <=
          addInput('data$index', Logic(width: 8), width: 8);
    }
    final permutation = TypedSelectablePermutation<_Beat, LogicValue>(
      lanes,
      outputPrototype: TypedLogicArray<_Beat, LogicValue>([2], _Beat.new,
          numUnpackedDimensions: 1),
      descriptors: [
        PermutationDescriptor.identity(2),
        PermutationDescriptor.reverse(2),
      ],
      selection: addInput('select', Logic()),
    );
    addOutput('out0', width: 8) <= permutation.result.arrayElements[0];
    addOutput('out1', width: 8) <= permutation.result.arrayElements[1];
    addOutput('valid') <= permutation.selectionValid;
  }
}

class _CompactorBridgeHarness extends Module {
  _CompactorBridgeHarness({required bool structuredInput}) {
    Logic packed({String? name}) => Logic(name: name, width: 8);
    final lanes = TypedLogicArray<Logic, LogicValue>(
        [2], structuredInput ? _Beat.new : packed);
    for (var index = 0; index < 2; index++) {
      lanes.arrayElements[index] <=
          addInput('data$index', Logic(width: 8), width: 8);
    }
    final input = ReadyAndValidInterface(
        MaskedLanes<Logic>(lanes, addInput('mask', Logic(width: 2), width: 2)));
    input.valid <= addInput('validIn', Logic());
    final output = ReadyAndValidInterface(CompactedLanes<Logic>(
        TypedLogicArray<Logic, LogicValue>(
            [2], structuredInput ? packed : _Beat.new),
        countWidth: 2));
    output.ready <= addInput('readyOut', Logic());
    ReadyValidLaneCompactor<Logic>(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      upstream: input,
      downstream: output,
    );
    addOutput('readyIn') <= input.ready;
    addOutput('validOut') <= output.valid;
    addOutput('out0', width: 8) <= output.data.lanes.arrayElements[0];
    addOutput('out1', width: 8) <= output.data.lanes.arrayElements[1];
    addOutput('count', width: 2) <= output.data.validCount;
  }
}

class _FramedCompactorBridgeHarness extends Module {
  _FramedCompactorBridgeHarness() {
    final lanes = TypedLogicArray<Logic, LogicValue>(
        [2], ({name}) => Logic(name: name, width: 8));
    for (var index = 0; index < 2; index++) {
      lanes.arrayElements[index] <=
          addInput('data$index', Logic(width: 8), width: 8);
    }
    final input = ReadyAndValidInterface(Frame(MaskedLanes<Logic>(
        lanes, addInput('mask', Logic(width: 2), width: 2))));
    input.data.last <= addInput('lastIn', Logic());
    input.valid <= addInput('validIn', Logic());
    final output = ReadyAndValidInterface(Frame(CompactedLanes<Logic>(
        TypedLogicArray<Logic, LogicValue>([2], _Beat.new),
        countWidth: 2)));
    output.ready <= addInput('readyOut', Logic());
    ReadyValidFramedLaneCompactor<Logic>(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      upstream: input,
      downstream: output,
    );
    addOutput('validOut') <= output.valid;
    addOutput('out0', width: 8) <= output.data.data.lanes.arrayElements[0];
    addOutput('count', width: 2) <= output.data.data.validCount;
    addOutput('lastOut') <= output.data.last;
  }
}

class _InterleaverHarness extends Module {
  _InterleaverHarness({required bool structuredInput}) {
    Logic packed({String? name}) => Logic(name: name, width: 8);
    final inputPayload = structuredInput ? _Beat() : packed();
    inputPayload <= addInput('dataIn', Logic(width: 8), width: 8);
    final input = ReadyValidCodecInterface<Logic>(inputPayload);
    input.valid <= addInput('validIn', Logic());
    input.data.start <= addInput('startIn', Logic());
    input.data.last <= addInput('lastIn', Logic());
    final output =
        ReadyValidCodecInterface<Logic>(structuredInput ? packed() : _Beat());
    output.ready <= addInput('readyOut', Logic());
    ReadyValidBlockInterleaver<Logic>(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      rows: 2,
      columns: 2,
      elementWidth: 8,
      upstream: input,
      downstream: output,
    );
    addOutput('readyIn') <= input.ready;
    addOutput('validOut') <= output.valid;
    addOutput('dataOut', width: 8) <= output.data.data;
    addOutput('startOut') <= output.data.start;
    addOutput('lastOut') <= output.data.last;
  }
}

class _UnpackedReplayHarness extends Module {
  _UnpackedReplayHarness() {
    final payload = TypedLogicArray<_Beat, LogicValue>([2], _Beat.new,
        numUnpackedDimensions: 1, name: 'payload');
    for (var index = 0; index < 2; index++) {
      payload.arrayElements[index] <=
          addInput('data$index', Logic(width: 8), width: 8);
    }
    final engine =
        ScheduledPermutationEngine<TypedLogicArray<_Beat, LogicValue>>(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      element: payload,
      write: addInput('write', Logic()),
      advance: Const(0),
      clear: Const(0),
      descriptor: PermutationDescriptor.identity(1),
      elementWidth: 16,
    );
    addOutput('emitting') <= engine.emitting;
    addOutput('out0', width: 8) <= engine.data.arrayElements[0];
    addOutput('out1', width: 8) <= engine.data.arrayElements[1];
  }
}

void main() {
  tearDown(Simulator.reset);

  test('framing payload clones reject changed nested metadata', () {
    Logic payload() => _MisclonedBeat('original', name: 'data');
    expect(() => Frame<Logic>(payload()).clone(), throwsA(isA<Exception>()));
    expect(() => CountedFrame<Logic>(payload(), countWidth: 2).clone(),
        throwsA(isA<Exception>()));
    expect(() => PoolRequest<Logic>(payload(), poolCount: 2).clone(),
        throwsA(isA<Exception>()));
    expect(
        () => CodecFrame<Logic>(payload()).clone(), throwsA(isA<Exception>()));
    expect(() => ReadyValidCodecInterface<Logic>(payload()).clone(),
        throwsA(isA<Exception>()));
    final constant = ReadyValidCodecInterface<Logic>(Const(0xa5, width: 8));
    final clone = constant.clone();
    expect(clone.contract, constant.contract);
    expect(clone.data.data, isNot(isA<Const>()));
    final fixed = FixedPoint.constant(FixedPointValue.withSignedness(
        integer: LogicValue.ofInt(3, 4), fraction: LogicValue.ofInt(1, 4)));
    final typedClone = ReadyValidCodecInterface<Logic>(fixed).clone();
    expect(typedClone.data.data, isA<FixedPoint>());
    expect(
        sameRohdPayloadShape(fixed, typedClone.data.data,
            ignoreConstantNames: true),
        isTrue);
  });

  test('packs a locally assembled structured array in generated RTL', () async {
    final dut =
        _RoundTrip(PackedLaneOrder.leastSignificantFirst, 0, internal: true);
    await dut.build();
    final vectors = [
      Vector({'first': 0x31, 'second': 0xab},
          {'packedOut': 0xab31, 'firstOut': 0x31, 'secondOut': 0xab}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('packs an unnamed locally assembled structured array in generated RTL',
      () async {
    final dut = _RoundTrip(PackedLaneOrder.leastSignificantFirst, 0,
        internal: true, unnamed: true);
    await dut.build();
    final vectors = [
      Vector({'first': 0x31, 'second': 0xab},
          {'packedOut': 0xab31, 'firstOut': 0x31, 'secondOut': 0xab}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  for (final order in PackedLaneOrder.values) {
    for (final unpacked in [0, 1]) {
      test('structured lane round trip: ${order.name}, unpacked $unpacked',
          () async {
        final dut = _RoundTrip(order, unpacked);
        await dut.build();
        final packed =
            order == PackedLaneOrder.leastSignificantFirst ? 0xab31 : 0x31ab;
        final vectors = [
          Vector({'laneInput': 0xab31},
              {'packedOut': packed, 'firstOut': 0x31, 'secondOut': 0xab}),
        ];
        await SimCompare.checkFunctionalVector(dut, vectors);
        SimCompare.checkIverilogVector(dut, vectors);
      });
    }
  }

  test('unpacked structured lanes match Verilator', () async {
    final dut = _RoundTrip(PackedLaneOrder.leastSignificantFirst, 1);
    await dut.build();
    final vectors = [
      Vector({'laneInput': 0xab31},
          {'packedOut': 0xab31, 'firstOut': 0x31, 'secondOut': 0xab}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    checkVerilatorVector(dut, vectors);
  });

  test('equal-width lane types share naming and invalid ranks are rejected',
      () {
    final beats = TypedLogicArray<_Beat, LogicValue>([2], _Beat.new);
    final other = TypedLogicArray<_OtherBeat, LogicValue>([2], _OtherBeat.new);
    final packer = PackedLanePacker(beats);
    final unpacker = PackedLaneUnpacker(Logic(width: 16), lanes: beats);
    expect(unpacker.lanes.arrayElements.first, isA<_Beat>());
    expect(
        packer.definitionName, equals(PackedLanePacker(other).definitionName));
    expect(
        unpacker.definitionName,
        equals(
            PackedLaneUnpacker(Logic(width: 16), lanes: other).definitionName));
    expect(
        () => PackedLanePacker(
            TypedLogicArray<_Beat, LogicValue>([1, 2], _Beat.new)),
        throwsArgumentError);
    expect(
        () => PackedLaneUnpacker(Logic(width: 16),
            lanes: TypedLogicArray<_Beat, LogicValue>([1, 2], _Beat.new)),
        throwsArgumentError);
    expect(() => PackedLaneUnpacker(Logic(width: 15), lanes: beats),
        throwsA(isA<PortWidthMismatchException>()));
  });

  test('lane conversion preserves a semantic value codec', () {
    final schema = TypedLogicArray<_Beat, _BeatValue>(
      [2],
      _Beat.new,
      valueCodec: _beatCodec,
    );
    final packer = PackedLanePacker(schema);
    final unpacker = PackedLaneUnpacker(packer.packed, lanes: schema);
    expect(packer.lanes.valueCodec, same(_beatCodec));
    expect(unpacker.lanes.valueCodec, same(_beatCodec));
  });

  test('compactor wrappers validate shape and distinguish result count width',
      () {
    final source = MaskedLanes<Logic>(
      TypedLogicArray<Logic, LogicValue>([2], _Beat.new),
      Logic(width: 2),
    );
    CompactedLanes<Logic> result(int countWidth) => CompactedLanes<Logic>(
          TypedLogicArray<Logic, LogicValue>([2], _Beat.new),
          countWidth: countWidth,
        );
    final other = CompactedLanes<Logic>(
      TypedLogicArray<Logic, LogicValue>([2], _OtherBeat.new),
      countWidth: 2,
    );
    ReadyValidLaneCompactor<Logic> wrapper(CompactedLanes<Logic> target) =>
        ReadyValidLaneCompactor(
          clk: Logic(),
          reset: Logic(),
          upstream: ReadyAndValidInterface(source),
          downstream: ReadyAndValidInterface(target),
        );
    expect(wrapper(result(2)).definitionName,
        isNot(wrapper(result(3)).definitionName));
    expect(() => wrapper(other), throwsArgumentError);
    ReadyValidFramedLaneCompactor<Logic> framed(CompactedLanes<Logic> target) =>
        ReadyValidFramedLaneCompactor(
          clk: Logic(),
          reset: Logic(),
          upstream: ReadyAndValidInterface(Frame(source.clone())),
          downstream: ReadyAndValidInterface(Frame(target)),
        );
    expect(framed(result(2)).definitionName,
        isNot(framed(result(3)).definitionName));
    expect(() => framed(other), throwsArgumentError);
  });

  test('typed permutations validate reachable schemas and codecs', () {
    final identity = PermutationDescriptor.identity(2);
    final reverse = PermutationDescriptor.reverse(2);
    final input = _domains(['a', 'b']);
    final matching = _domains(['a', 'b']);
    final swapped = _domains(['b', 'a']);
    final packed = _domains([null, null]);
    TypedStaticPermutation<Logic, LogicValue> fixed(
            TypedLogicArray<Logic, LogicValue> output,
            PermutationDescriptor descriptor) =>
        TypedStaticPermutation(input,
            outputPrototype: output, descriptor: descriptor);
    expect(() => fixed(matching, identity), returnsNormally);
    expect(() => fixed(swapped, identity), throwsA(isA<RohdHclException>()));
    expect(() => fixed(swapped, reverse), returnsNormally);
    expect(() => fixed(packed, reverse), returnsNormally);
    expect(fixed(matching, identity).definitionName,
        equals(fixed(packed, identity).definitionName));

    TypedSelectablePermutation<Logic, LogicValue> select(
            TypedLogicArray<Logic, LogicValue> output, dynamic selection) =>
        TypedSelectablePermutation(input,
            outputPrototype: output,
            descriptors: [identity, reverse],
            selection: selection);
    expect(() => select(matching, 0), returnsNormally);
    expect(() => select(swapped, 1), returnsNormally);
    expect(() => select(packed, Logic()), throwsA(isA<RohdHclException>()));
    expect(
        () => TypedSelectablePermutation<Logic, LogicValue>(
              _domains(['a', null]),
              outputPrototype: _domains([null, 'b']),
              descriptors: [identity, reverse],
              selection: Logic(),
            ),
        throwsA(isA<RohdHclException>()));
    final otherCodec = TypedLogicArray<Logic, LogicValue>(
        [2], ({name}) => Logic(name: name, width: 8),
        valueCodec: _otherCodec);
    expect(() => fixed(otherCodec, identity), throwsA(isA<RohdHclException>()));
    expect(() => select(otherCodec, 0), throwsA(isA<RohdHclException>()));
    final badOutput = _MisclonedArray('original');
    expect(
        () => TypedStaticPermutation<Logic, LogicValue>(packed,
            outputPrototype: badOutput, descriptor: identity),
        throwsA(isA<Exception>()));
    expect(
        () => TypedSelectablePermutation<Logic, LogicValue>(packed,
            outputPrototype: badOutput, descriptors: [identity]),
        throwsA(isA<Exception>()));
  });

  test('typed permutation preserves unpacked structured four-state lanes',
      () async {
    final dut = _PermutationHarness();
    await dut.build();
    final first = LogicValue.ofString('10xz0101');
    final second = LogicValue.ofString('1z0x1100');
    final vectors = [
      Vector({'data0': first, 'data1': second, 'select': 0},
          {'out0': first, 'out1': second, 'valid': 1}),
      Vector({'select': 1}, {'out0': second, 'out1': first, 'valid': 1}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('compaction checks each routed input and output schema', () {
    MaskedLanes<Logic> input(List<String?> domains) =>
        MaskedLanes(_domains(domains), Logic(width: 2));
    CompactedLanes<Logic> output(List<String?> domains) =>
        CompactedLanes(_domains(domains), countWidth: 2);
    ReadyValidLaneCompactor<Logic> wrapper(
            List<String?> source, List<String?> target) =>
        ReadyValidLaneCompactor(
          clk: Logic(),
          reset: Logic(),
          upstream: ReadyAndValidInterface(input(source)),
          downstream: ReadyAndValidInterface(output(target)),
        );
    ReadyValidFramedLaneCompactor<Logic> framed(
            List<String?> source, List<String?> target) =>
        ReadyValidFramedLaneCompactor(
          clk: Logic(),
          reset: Logic(),
          upstream: ReadyAndValidInterface(Frame(input(source))),
          downstream: ReadyAndValidInterface(Frame(output(target))),
        );
    expect(() => LaneCompactor(maskedLanes: input(['a', 'b']), countWidth: 2),
        throwsArgumentError);
    for (final create in [wrapper, framed]) {
      expect(() => create(['a', 'b'], [null, null]), throwsArgumentError);
      expect(() => create(['a', null], [null, 'b']), throwsArgumentError);
      expect(() => create([null, null], ['a', 'b']), returnsNormally);
      expect(create([null, null], ['a', 'a']).definitionName,
          equals(create([null, null], ['b', 'b']).definitionName));
    }
  });

  for (final structuredInput in [false, true]) {
    test('compactor bridge holds four-state data, structured=$structuredInput',
        () async {
      final dut = _CompactorBridgeHarness(structuredInput: structuredInput);
      await dut.build();
      final value = LogicValue.ofString('10xz0101');
      final vectors = [
        Vector({
          'clk': 0,
          'reset': 1,
          'validIn': 0,
          'readyOut': 0,
          'mask': 0,
          'data0': 0,
          'data1': 0
        }, {}),
        Vector({'clk': 1}, {'validOut': 0}),
        Vector({'clk': 0, 'reset': 0, 'validIn': 1, 'mask': 2, 'data1': value},
            {'readyIn': 1}),
        Vector({'clk': 1}, {'validOut': 1, 'out0': value, 'count': 1}),
        Vector({'clk': 0, 'validIn': 0, 'mask': 0, 'data1': 0}, {}),
        Vector({'clk': 1}, {'validOut': 1, 'out0': value, 'count': 1}),
        Vector({'clk': 0, 'readyOut': 1}, {}),
        Vector({'clk': 1}, {'validOut': 0}),
      ];
      await SimCompare.checkFunctionalVector(dut, vectors);
      SimCompare.checkIverilogVector(dut, vectors);
    });
  }

  test('framed compactor bridge retains terminal marker and payload', () async {
    final dut = _FramedCompactorBridgeHarness();
    await dut.build();
    final value = LogicValue.ofString('10xz0101');
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'validIn': 0,
        'readyOut': 0,
        'mask': 0,
        'lastIn': 0,
        'data0': 0,
        'data1': 0,
      }, {}),
      Vector({'clk': 1}, {'validOut': 0}),
      Vector({
        'clk': 0,
        'reset': 0,
        'validIn': 1,
        'mask': 2,
        'lastIn': 1,
        'data1': value,
      }, {}),
      Vector({
        'clk': 1
      }, {
        'validOut': 1,
        'out0': value,
        'count': 1,
        'lastOut': 1,
      }),
      Vector({'clk': 0, 'validIn': 0, 'lastIn': 0, 'data1': 0}, {}),
      Vector({
        'clk': 1
      }, {
        'validOut': 1,
        'out0': value,
        'count': 1,
        'lastOut': 1,
      }),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('buffered permutation validates typed payloads and identities', () {
    ScheduledPermutationEngine<Logic> engine(Logic element) =>
        ScheduledPermutationEngine<Logic>(
          clk: Logic(),
          reset: Logic(),
          element: element,
          write: Logic(),
          advance: Logic(),
          clear: Logic(),
          descriptor: PermutationDescriptor.reverse(2),
          elementWidth: 8,
        );
    ReadyValidBlockInterleaver<Logic> interleave(Logic input, Logic output) =>
        ReadyValidBlockInterleaver<Logic>(
          clk: Logic(),
          reset: Logic(),
          rows: 1,
          columns: 2,
          elementWidth: 8,
          upstream: ReadyValidCodecInterface<Logic>(input),
          downstream: ReadyValidCodecInterface<Logic>(output),
        );
    expect(engine(_Beat()).element, isA<_Beat>());
    expect(engine(_Beat()).data, isA<_Beat>());
    expect(engine(_Domain('a')).definitionName,
        equals(engine(_Domain('b')).definitionName));
    expect(() => engine(_MisclonedBeat('a')), throwsA(isA<Exception>()));
    expect(() => interleave(_Domain('a'), _Domain('b')), throwsArgumentError);
    expect(() => interleave(Logic(width: 8), _Domain('b')), returnsNormally);
    expect(interleave(Logic(width: 8), _Domain('a')).definitionName,
        equals(interleave(Logic(width: 8), _Domain('b')).definitionName));
    expect(() => interleave(Logic(width: 8), _MisclonedBeat('a')),
        throwsA(isA<Exception>()));
    expect(() => interleave(Const(0xa5, width: 8), Logic(width: 8)),
        returnsNormally);
  });

  for (final structuredInput in [false, true]) {
    test(
        'interleaver retains typed bridge payloads, '
        'structured=$structuredInput', () async {
      final dut = _InterleaverHarness(structuredInput: structuredInput);
      await dut.build();
      final first = LogicValue.ofString('10xz0101');
      final third = LogicValue.ofString('1z0x1100');
      final vectors = [
        Vector({
          'clk': 0,
          'reset': 1,
          'validIn': 0,
          'readyOut': 0,
          'startIn': 0,
          'lastIn': 0,
          'dataIn': 0,
        }, {}),
        Vector({'clk': 1}, {'validOut': 0, 'readyIn': 1}),
        Vector({
          'clk': 0,
          'reset': 0,
          'validIn': 1,
          'startIn': 1,
          'dataIn': first,
        }, {}),
        Vector({'clk': 1}, {}),
        Vector({'clk': 0, 'startIn': 0, 'dataIn': 0x11}, {}),
        Vector({'clk': 1}, {}),
        Vector({'clk': 0, 'dataIn': third}, {}),
        Vector({'clk': 1}, {}),
        Vector({'clk': 0, 'dataIn': 0x33, 'lastIn': 1}, {}),
        Vector({'clk': 1},
            {'validOut': 1, 'dataOut': first, 'startOut': 1, 'lastOut': 0}),
        Vector({'clk': 0, 'validIn': 0, 'lastIn': 0, 'dataIn': 0}, {}),
        Vector({'clk': 1},
            {'validOut': 1, 'dataOut': first, 'startOut': 1, 'lastOut': 0}),
        Vector({'clk': 0, 'readyOut': 1}, {}),
        Vector({'clk': 1}, {'dataOut': third, 'startOut': 0, 'lastOut': 0}),
        Vector({'clk': 0}, {}),
        Vector({'clk': 1}, {'dataOut': 0x11, 'lastOut': 0}),
        Vector({'clk': 0}, {}),
        Vector({'clk': 1}, {'dataOut': 0x33, 'lastOut': 1}),
        Vector({'clk': 0}, {}),
        Vector({'clk': 1}, {'validOut': 0, 'readyIn': 1}),
      ];
      await SimCompare.checkFunctionalVector(dut, vectors);
      SimCompare.checkIverilogVector(dut, vectors);
    });
  }

  test('buffered permutation retains an unpacked typed array', () async {
    final dut = _UnpackedReplayHarness();
    await dut.build();
    final first = LogicValue.ofString('10xz0101');
    final second = LogicValue.ofString('1z0x1100');
    final vectors = [
      Vector({'clk': 0, 'reset': 1, 'write': 0, 'data0': 0, 'data1': 0}, {}),
      Vector({'clk': 1}, {'emitting': 0}),
      Vector({
        'clk': 0,
        'reset': 0,
        'write': 1,
        'data0': first,
        'data1': second,
      }, {}),
      Vector({'clk': 1}, {'emitting': 1, 'out0': first, 'out1': second}),
      Vector({'clk': 0, 'write': 0, 'data0': 0, 'data1': 0}, {}),
      Vector({'clk': 1}, {'emitting': 1, 'out0': first, 'out1': second}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });
}
