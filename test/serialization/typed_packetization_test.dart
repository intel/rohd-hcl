// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// typed_packetization_test.dart
// Tests typed schemas across packet and frame serialization.
//
// 2026 November 16
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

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

class _Payload extends LogicStructure {
  _Payload({String? name})
      : super([Logic(name: 'low', width: 4), Logic(name: 'high', width: 4)],
            name: name ?? 'data');

  @override
  _Payload clone({String? name}) => _Payload(name: name ?? this.name);
}

TypedLogicArray<Logic, LogicValue> _lanes(Logic Function(int) payload,
        {int unpacked = 0}) =>
    TypedLogicArray<Logic, LogicValue>([2],
        ({name}) => payload(name!.endsWith('0') ? 0 : 1).cloneTyped(name: name),
        name: 'lanes', numUnpackedDimensions: unpacked);

ReadyValidPacketizer<Logic> _packetizer(
        TypedLogicArray<Logic, LogicValue> lanes, Logic output) =>
    ReadyValidPacketizer<Logic>(
      clk: Logic(),
      reset: Logic(),
      upstream: ReadyAndValidInterface(lanes),
      downstream: ReadyAndValidInterface(Frame<Logic>(output)),
    );

ReadyValidDepacketizer<Logic> _depacketizer(
        Logic input, TypedLogicArray<Logic, LogicValue> lanes) =>
    ReadyValidDepacketizer<Logic>(
      clk: Logic(),
      reset: Logic(),
      upstream: ReadyAndValidInterface(Frame<Logic>(input)),
      downstream: ReadyAndValidInterface(CollectedPacket<Logic>(lanes)),
    );

ReadyValidTypedFramePacker<Logic> _framePacker(
        Logic input, TypedLogicArray<Logic, LogicValue> lanes) =>
    ReadyValidTypedFramePacker<Logic>(
      clk: Logic(),
      reset: Logic(),
      upstream: ReadyAndValidInterface(Frame<Logic>(input)),
      downstream: ReadyAndValidInterface(
          CountedFrame<TypedLogicArray<Logic, LogicValue>>(lanes,
              countWidth: 2)),
    );

CompactedLanes<Logic> _counted(TypedLogicArray<Logic, LogicValue> lanes) =>
    CompactedLanes<Logic>(lanes, countWidth: 2);

ReadyValidCountedLaneWindow<Logic> _window(
        TypedLogicArray<Logic, LogicValue> input,
        TypedLogicArray<Logic, LogicValue> output,
        {int advanceWidth = 2}) =>
    ReadyValidCountedLaneWindow<Logic>(
      clk: Logic(),
      reset: Logic(),
      advanceCount: Logic(width: advanceWidth),
      upstream: ReadyAndValidInterface(_counted(input)),
      downstream: ReadyAndValidInterface(_counted(output)),
    );

ReadyValidFramedOffsetCountedLaneAligner<Logic> _aligner(
        TypedLogicArray<Logic, LogicValue> input,
        TypedLogicArray<Logic, LogicValue> output,
        {int offsetWidth = 1}) =>
    ReadyValidFramedOffsetCountedLaneAligner<Logic>(
      clk: Logic(),
      reset: Logic(),
      start: Logic(),
      inputOffset: Logic(width: offsetWidth),
      outputOffset: Logic(),
      advanceCount: Logic(width: 2),
      upstream: ReadyAndValidInterface(Frame(_counted(input))),
      downstream: ReadyAndValidInterface(
          Frame(MaskedLanes<Logic>(output, Logic(width: 2)))),
    );

class _TypedWindowHarness extends Module {
  _TypedWindowHarness() {
    final inputs = TypedLogicArray<_Payload, LogicValue>([2], _Payload.new);
    for (var lane = 0; lane < 2; lane++) {
      inputs.arrayElements[lane] <=
          addInput('data$lane', Logic(width: 8), width: 8);
    }
    final upstream =
        ReadyAndValidInterface(CompactedLanes<_Payload>(inputs, countWidth: 2));
    upstream.valid <= addInput('validIn', Logic());
    upstream.data.validCount <= Const(2, width: 2);
    upstream.data.consumedMask <= Const(3, width: 2);
    final downstream = ReadyAndValidInterface(CompactedLanes<_Payload>(
        TypedLogicArray<_Payload, LogicValue>([2], _Payload.new),
        countWidth: 2));
    downstream.ready <= addInput('readyOut', Logic());
    ReadyValidCountedLaneWindow<_Payload>(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      advanceCount: Const(2, width: 2),
      upstream: upstream,
      downstream: downstream,
    );
    addOutput('readyIn') <= upstream.ready;
    addOutput('validOut') <= downstream.valid;
    addOutput('dataOut0', width: 8) <= downstream.data.lanes.arrayElements[0];
    addOutput('dataOut1', width: 8) <= downstream.data.lanes.arrayElements[1];
  }
}

class _PacketizerHarness extends Module {
  _PacketizerHarness() {
    final packet = TypedLogicArray<Logic, LogicValue>([2], _Payload.new);
    for (var lane = 0; lane < 2; lane++) {
      packet.arrayElements[lane] <=
          addInput('data$lane', Logic(width: 8), width: 8);
    }
    final upstream = ReadyAndValidInterface(packet);
    upstream.valid <= addInput('validIn', Logic());
    final downstream = ReadyAndValidInterface(Frame<Logic>(_Payload()));
    downstream.ready <= addInput('readyOut', Logic());
    ReadyValidPacketizer<Logic>(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      upstream: upstream,
      downstream: downstream,
    );
    addOutput('readyIn') <= upstream.ready;
    addOutput('validOut') <= downstream.valid;
    addOutput('dataOut', width: 8) <= downstream.data.data;
    addOutput('lastOut') <= downstream.data.last;
  }
}

class _DeserializerBridgeHarness extends Module {
  _DeserializerBridgeHarness({required bool structuredInput}) {
    final input = ReadyAndValidInterface<Logic>(
        structuredInput ? _Payload() : Logic(width: 8));
    final output = ReadyAndValidInterface(_lanes(
        (_) => structuredInput ? Logic(width: 8) : _Payload(),
        unpacked: 1));
    input.data <= addInput('dataIn', Logic(width: 8), width: 8);
    input.valid <= addInput('validIn', Logic());
    output.ready <= addInput('readyOut', Logic());
    ReadyValidDeserializer(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      upstream: input,
      downstream: output,
      length: 2,
    );
    addOutput('validOut') <= output.valid;
    addOutput('readyIn') <= input.ready;
    for (final (index, lane) in output.data.arrayElements.indexed) {
      addOutput('lane$index', width: 8) <= lane.packed;
    }
  }
}

class _TypedAlignerHarness extends Module {
  _TypedAlignerHarness() {
    final inputs = TypedLogicArray<_Payload, LogicValue>([2], _Payload.new);
    for (var lane = 0; lane < 2; lane++) {
      inputs.arrayElements[lane] <=
          addInput('data$lane', Logic(width: 8), width: 8);
    }
    final upstream = ReadyAndValidInterface(
        Frame(CompactedLanes<_Payload>(inputs, countWidth: 2)));
    upstream.valid <= addInput('validIn', Logic());
    upstream.data.data.validCount <= Const(2, width: 2);
    upstream.data.data.consumedMask <= Const(3, width: 2);
    upstream.data.last <= Const(1);
    final downstream = ReadyAndValidInterface(Frame(MaskedLanes<_Payload>(
        TypedLogicArray<_Payload, LogicValue>([2], _Payload.new),
        Logic(width: 2))));
    downstream.ready <= addInput('readyOut', Logic());
    ReadyValidFramedOffsetCountedLaneAligner<_Payload>(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      start: addInput('start', Logic()),
      inputOffset: Const(0),
      outputOffset: Const(0),
      advanceCount: Const(2, width: 2),
      upstream: upstream,
      downstream: downstream,
    );
    addOutput('readyIn') <= upstream.ready;
    addOutput('validOut') <= downstream.valid;
    addOutput('dataOut0', width: 8) <=
        downstream.data.data.lanes.arrayElements[0];
    addOutput('dataOut1', width: 8) <=
        downstream.data.data.lanes.arrayElements[1];
    addOutput('maskOut', width: 2) <= downstream.data.data.validMask;
    addOutput('lastOut') <= downstream.data.last;
  }
}

class _TypedFragmentationHarness extends Module {
  _TypedFragmentationHarness() {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final write = addInput('write', Logic());
    final input = _Payload()
      ..gets(addInput('dataIn', Logic(width: 8), width: 8));
    final fragmenter = ScheduledFragmenterEngine<_Payload, _Payload>(
      clk: clk,
      reset: reset,
      transaction: input,
      fragmentCount: Const(1, width: 2),
      load: write,
      advance: Const(0),
      clear: Const(0),
      maximumFragments: 2,
      generatorName: 'identity',
      fragmentGenerator: (data, index) => data,
    );
    final reassembler = ScheduledReassemblerEngine<_Payload, _Payload>(
      clk: clk,
      reset: reset,
      fragment: input,
      last: Const(1),
      write: write,
      release: Const(0),
      clear: Const(0),
      maximumFragments: 2,
      generatorName: 'first',
      reassemblyGenerator: (fragments, count) => fragments.first,
    );
    addOutput('fragment', width: 8) <= fragmenter.data;
    addOutput('assembled', width: 8) <= reassembler.data;
    addOutput('active') <= fragmenter.active;
    addOutput('available') <= reassembler.outputAvailable;
  }
}

class _FragmentGeneratorIdentityHarness extends Module {
  _FragmentGeneratorIdentityHarness() {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final load = addInput('load', Logic());
    final transaction = addInput('dataIn', Logic(width: 8), width: 8);
    for (final invert in [false, true]) {
      final core = ScheduledFragmenterEngine<Logic, Logic>(
        clk: clk,
        reset: reset,
        transaction: transaction,
        fragmentCount: Const(1, width: 2),
        load: load,
        advance: Const(0),
        clear: Const(0),
        maximumFragments: 2,
        generatorName: invert ? 'invert' : 'identity',
        fragmentGenerator: (input, index) => invert ? ~input : input,
      );
      addOutput(invert ? 'inverted' : 'identity', width: 8) <= core.data;
    }
  }
}

void main() {
  tearDown(Simulator.reset);

  const credit = CreditContract(initialCredits: 1, maximumCredits: 1);
  for (final (creditedInput, creditedOutput) in [
    (false, false),
    (true, false),
    (false, true),
    (true, true),
  ]) {
    final transport = '${creditedInput ? 'credit' : 'ready/valid'} to '
        '${creditedOutput ? 'credit' : 'ready/valid'}';
    test('$transport serializer compares every source to the output schema',
        () {
      Module serialize(Logic output) {
        final frame = _lanes(
            (i) => i == 0 ? Logic(width: 8) : _Domain('source', name: 'data'));
        final clk = Logic();
        final reset = Logic();
        return switch ((creditedInput, creditedOutput)) {
          (false, false) => ReadyValidSerializer<Logic>(
              clk: clk,
              reset: reset,
              upstream: ReadyAndValidInterface(frame),
              downstream: ReadyAndValidInterface(output)),
          (true, false) => CreditToReadyValidSerializer<Logic>(
              clk: clk,
              reset: reset,
              upstream: CreditInterface(frame, contract: credit),
              downstream: ReadyAndValidInterface(output)),
          (false, true) => ReadyValidToCreditSerializer<Logic>(
              clk: clk,
              reset: reset,
              upstream: ReadyAndValidInterface(frame),
              downstream: CreditInterface(output, contract: credit)),
          (true, true) => CreditSerializer<Logic>(
              clk: clk,
              reset: reset,
              upstream: CreditInterface(frame, contract: credit),
              downstream: CreditInterface(output, contract: credit)),
        };
      }

      expect(() => serialize(_Domain('different')), throwsArgumentError);
      expect(() => serialize(_Domain('source')), returnsNormally);
    });

    test('$transport deserializer rejects an incompatible equal-width lane',
        () {
      Module deserialize(
          Logic input, TypedLogicArray<Logic, LogicValue> frame) {
        final clk = Logic();
        final reset = Logic();
        return switch ((creditedInput, creditedOutput)) {
          (false, false) => ReadyValidDeserializer<Logic>(
              clk: clk,
              reset: reset,
              upstream: ReadyAndValidInterface(input),
              downstream: ReadyAndValidInterface(frame),
              length: 2),
          (true, false) => CreditToReadyValidDeserializer<Logic>(
              clk: clk,
              reset: reset,
              upstream: CreditInterface(input, contract: credit),
              downstream: ReadyAndValidInterface(frame),
              length: 2),
          (false, true) => ReadyValidToCreditDeserializer<Logic>(
              clk: clk,
              reset: reset,
              upstream: ReadyAndValidInterface(input),
              downstream: CreditInterface(frame, contract: credit),
              length: 2),
          (true, true) => CreditDeserializer<Logic>(
              clk: clk,
              reset: reset,
              upstream: CreditInterface(input, contract: credit),
              downstream: CreditInterface(frame, contract: credit),
              length: 2),
        };
      }

      TypedLogicArray<Logic, LogicValue> frame() =>
          _lanes((i) => _Domain(i == 0 ? 'source' : 'different', name: 'data'),
              unpacked: 1);
      expect(
          () => deserialize(_Domain('source'), frame()), throwsArgumentError);
      expect(() => deserialize(Logic(width: 8), frame()), returnsNormally);
    });
  }

  test('ready/valid deserialization does not reinterpret array value codecs',
      () {
    final frame = TypedLogicArray<Logic, LogicValue>(
      [2],
      ({name}) => Logic(width: 8, name: name),
      valueCodec: LogicValueCodec(decode: (value) => value, encode: (v) => v),
    );
    expect(
        () => ReadyValidDeserializer<Logic>(
            clk: Logic(),
            reset: Logic(),
            upstream: ReadyAndValidInterface(Logic(width: 8)),
            downstream: ReadyAndValidInterface(frame),
            length: 2),
        throwsArgumentError);
  });

  for (final structuredInput in [false, true]) {
    test(
        'deserializer preserves four-state packed bridges: '
        'structured input=$structuredInput', () async {
      final dut = _DeserializerBridgeHarness(structuredInput: structuredInput);
      final first = LogicValue.ofString('10xz0101');
      final second = LogicValue.ofString('01zx1010');
      final vectors = [
        Vector({'clk': 0, 'reset': 1, 'dataIn': 0, 'validIn': 0, 'readyOut': 0},
            {}),
        Vector({'clk': 1}, {'validOut': 0}),
        Vector({'clk': 0, 'reset': 0, 'validIn': 1, 'dataIn': first},
            {'readyIn': 1}),
        Vector({'clk': 1}, {'validOut': 0}),
        Vector({'clk': 0, 'dataIn': second}, {'readyIn': 1}),
        Vector({'clk': 1},
            {'validOut': 1, 'readyIn': 0, 'lane0': first, 'lane1': second}),
        Vector({'clk': 0, 'validIn': 0, 'readyOut': 1}, {'validOut': 1}),
        Vector({'clk': 1}, {'validOut': 0, 'readyIn': 1}),
      ];
      await dut.build();
      await SimCompare.checkFunctionalVector(dut, vectors);
      SimCompare.checkIverilogVector(dut, vectors);
    });
  }

  test('scheduled unpacking and lane routing reject incompatible schemas', () {
    Logic domain(String name) => _Domain(name, name: 'data');
    Logic packed() => Logic(name: 'data', width: 8);
    ScheduledFrameUnpacker<Logic> unpack(
            TypedLogicArray<Logic, LogicValue> lanes) =>
        ScheduledFrameUnpacker<Logic>(
          clk: Logic(),
          reset: Logic(),
          loadFrame: CountedFrame(lanes, countWidth: 2),
          load: Logic(),
          advance: Logic(),
          clear: Logic(),
        );
    expect(() => unpack(_lanes((i) => domain(i == 0 ? 'a' : 'b'))),
        throwsArgumentError);
    expect(unpack(_lanes((_) => domain('a'))).definitionName,
        equals(unpack(_lanes((_) => domain('b'))).definitionName));

    for (final create in [_window, _aligner]) {
      expect(
          () => create(_lanes((i) => domain(i == 0 ? 'a' : 'b')),
              _lanes((_) => packed())),
          throwsArgumentError);
      expect(
          () => create(_lanes((i) => i == 0 ? domain('a') : packed()),
              _lanes((i) => i == 0 ? packed() : domain('b'))),
          throwsArgumentError);
      expect(
          () => create(_lanes((_) => packed()),
              _lanes((i) => domain(i == 0 ? 'a' : 'b'))),
          returnsNormally);
      expect(
          create(_lanes((_) => packed()), _lanes((_) => domain('a')))
              .definitionName,
          equals(create(_lanes((_) => packed()), _lanes((_) => domain('b')))
              .definitionName));
    }
    expect(
        _window(_lanes((_) => packed()), _lanes((_) => packed()))
            .definitionName,
        isNot(_window(_lanes((_) => packed()), _lanes((_) => packed()),
                advanceWidth: 3)
            .definitionName));
    expect(
        _aligner(_lanes((_) => packed()), _lanes((_) => packed()))
            .definitionName,
        isNot(_aligner(_lanes((_) => packed()), _lanes((_) => packed()),
                offsetWidth: 2)
            .definitionName));
  });

  test('typed lane windows retain four-state data under backpressure',
      () async {
    final dut = _TypedWindowHarness();
    await dut.build();
    final first = LogicValue.ofString('10xz0101');
    final second = LogicValue.ofString('1z0x1100');
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'validIn': 0,
        'readyOut': 0,
        'data0': 0,
        'data1': 0,
      }, {}),
      Vector({'clk': 1}, {'validOut': 0}),
      Vector({
        'clk': 0,
        'reset': 0,
        'validIn': 1,
        'data0': first,
        'data1': second,
      }, {
        'readyIn': 1
      }),
      Vector(
          {'clk': 1}, {'validOut': 1, 'dataOut0': first, 'dataOut1': second}),
      Vector({'clk': 0, 'validIn': 0, 'data0': 0, 'data1': 0},
          {'dataOut0': first, 'dataOut1': second}),
      Vector(
          {'clk': 1}, {'validOut': 1, 'dataOut0': first, 'dataOut1': second}),
      Vector({'clk': 0, 'readyOut': 1}, {'validOut': 1}),
      Vector({'clk': 1}, {'validOut': 0}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('lane routing supports typed and packed-to-structured endpoints',
      () async {
    final typed = ReadyValidFramedOffsetCountedLaneAligner<_Payload>(
      clk: Logic(),
      reset: Logic(),
      start: Logic(),
      inputOffset: Logic(),
      outputOffset: Logic(),
      advanceCount: Logic(width: 2),
      upstream: ReadyAndValidInterface(Frame(CompactedLanes<_Payload>(
          TypedLogicArray<_Payload, LogicValue>([2], _Payload.new),
          countWidth: 2))),
      downstream: ReadyAndValidInterface(Frame(MaskedLanes<_Payload>(
          TypedLogicArray<_Payload, LogicValue>([2], _Payload.new),
          Logic(width: 2)))),
    );
    expect(
        typed.downstream.data.data.lanes.arrayElements.first, isA<_Payload>());
    for (final module in [
      typed,
      _window(_lanes((_) => Logic(width: 8)), _lanes((_) => _Payload())),
      _aligner(_lanes((_) => Logic(width: 8)), _lanes((_) => _Payload())),
    ]) {
      await module.build();
      SimCompare.checkIverilogVector(module, [], buildOnly: true);
    }
  });

  test('structured framed alignment retains four-state lanes while stalled',
      () async {
    final dut = _TypedAlignerHarness();
    await dut.build();
    final first = LogicValue.ofString('10xz0101');
    final second = LogicValue.ofString('1z0x1100');
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'start': 0,
        'validIn': 0,
        'readyOut': 0,
        'data0': 0,
        'data1': 0,
      }, {}),
      Vector({'clk': 1}, {'validOut': 0}),
      Vector({
        'clk': 0,
        'reset': 0,
        'start': 1,
        'validIn': 1,
        'data0': first,
        'data1': second,
      }, {
        'readyIn': 1
      }),
      Vector({'clk': 1}, {'validOut': 0}),
      Vector({'clk': 0, 'start': 0, 'validIn': 0, 'data0': 0, 'data1': 0}, {}),
      Vector({
        'clk': 1
      }, {
        'validOut': 1,
        'dataOut0': first,
        'dataOut1': second,
        'maskOut': 3,
        'lastOut': 1,
      }),
      Vector({'clk': 0}, {}),
      Vector({
        'clk': 1
      }, {
        'validOut': 1,
        'dataOut0': first,
        'dataOut1': second,
        'maskOut': 3,
        'lastOut': 1,
      }),
      Vector({'clk': 0, 'readyOut': 1}, {'validOut': 1}),
      Vector({'clk': 1}, {'validOut': 0}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('fragmentation validates generated and endpoint payload schemas', () {
    Logic generated(Logic input) => _Domain('a', name: 'data')..gets(input);
    ReadyValidFragmenter<Logic, Logic> fragmenter(Logic output,
            {String generatorName = 'first'}) =>
        ReadyValidFragmenter<Logic, Logic>(
          clk: Logic(),
          reset: Logic(),
          upstream: ReadyAndValidInterface(Logic(width: 8)),
          downstream: ReadyAndValidInterface(Frame<Logic>(output)),
          fragmentCount: Logic(width: 2),
          maximumFragments: 2,
          generatorName: generatorName,
          fragmentGenerator: (input, index) => generated(input),
        );
    ReadyValidReassembler<Logic, Logic> reassembler(Logic output,
            {String generatorName = 'first'}) =>
        ReadyValidReassembler<Logic, Logic>(
          clk: Logic(),
          reset: Logic(),
          upstream: ReadyAndValidInterface(Frame<Logic>(Logic(width: 8))),
          downstream: ReadyAndValidInterface(output),
          maximumFragments: 2,
          generatorName: generatorName,
          reassemblyGenerator: (fragments, count) => generated(fragments.first),
        );
    for (final create in [fragmenter, reassembler]) {
      expect(() => create(_Domain('b', name: 'data')), throwsArgumentError);
      expect(() => create(Logic(width: 8)), returnsNormally);
      expect(() => create(_Domain('a', name: 'data')), returnsNormally);
      expect(() => create(Logic(width: 8), generatorName: 'bad-name'),
          throwsArgumentError);
      expect(
          create(Logic(width: 8)).definitionName,
          isNot(
              create(Logic(width: 8), generatorName: 'other').definitionName));
      expect(create(_Domain('a', name: 'data')).definitionName,
          equals(create(Logic(width: 8)).definitionName));
    }

    expect(
        () => ScheduledFragmenterEngine<Logic, Logic>(
              clk: Logic(),
              reset: Logic(),
              transaction: Logic(width: 8),
              fragmentCount: Logic(width: 2),
              load: Logic(),
              advance: Logic(),
              clear: Logic(),
              maximumFragments: 2,
              generatorName: 'badClone',
              fragmentGenerator: (input, index) => _BadClone('a'),
            ),
        throwsA(isA<Exception>()));
    expect(
        () => ScheduledReassemblerEngine<Logic, Logic>(
              clk: Logic(),
              reset: Logic(),
              fragment: Logic(width: 8),
              last: Logic(),
              write: Logic(),
              release: Logic(),
              clear: Logic(),
              maximumFragments: 2,
              generatorName: 'badClone',
              reassemblyGenerator: (fragments, count) => _BadClone('a'),
            ),
        throwsA(isA<Exception>()));
  });

  test('typed fragmentation retains four-state structured payloads', () async {
    final dut = _TypedFragmentationHarness();
    await dut.build();
    final value = LogicValue.ofString('10xz0101');
    final vectors = [
      Vector({'clk': 0, 'reset': 1, 'write': 0, 'dataIn': 0}, {}),
      Vector({'clk': 1}, {'active': 0, 'available': 0}),
      Vector({'clk': 0, 'reset': 0, 'write': 1, 'dataIn': value}, {}),
      Vector({
        'clk': 1
      }, {
        'active': 1,
        'available': 1,
        'fragment': value,
        'assembled': value,
      }),
      Vector({'clk': 0, 'write': 0, 'dataIn': 0}, {}),
      Vector({
        'clk': 1
      }, {
        'active': 1,
        'available': 1,
        'fragment': value,
        'assembled': value,
      }),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('fragmentation accepts packed constant callback results', () async {
    final fragmenter = ScheduledFragmenterEngine<Logic, Logic>(
      clk: Logic(),
      reset: Logic(),
      transaction: Logic(width: 8),
      fragmentCount: Logic(width: 2),
      load: Logic(),
      advance: Logic(),
      clear: Logic(),
      maximumFragments: 2,
      generatorName: 'constant',
      fragmentGenerator: (input, index) => Const(0xa5, width: 8),
    );
    final reassembler = ScheduledReassemblerEngine<Logic, Logic>(
      clk: Logic(),
      reset: Logic(),
      fragment: Logic(width: 8),
      last: Logic(),
      write: Logic(),
      release: Logic(),
      clear: Logic(),
      maximumFragments: 2,
      generatorName: 'constant',
      reassemblyGenerator: (fragments, count) => Const(0xa5, width: 8),
    );
    for (final module in [fragmenter, reassembler]) {
      await module.build();
      SimCompare.checkIverilogVector(module, [], buildOnly: true);
    }
  });

  test('distinct fragment generators coexist in generated RTL', () async {
    final dut = _FragmentGeneratorIdentityHarness();
    await dut.build();
    final vectors = [
      Vector({'clk': 0, 'reset': 1, 'load': 0, 'dataIn': 0}, {}),
      Vector({'clk': 1}, {}),
      Vector({'clk': 0, 'reset': 0, 'load': 1, 'dataIn': 0x35}, {}),
      Vector({'clk': 1}, {'identity': 0x35, 'inverted': 0xca}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('scalar frame names include count, not payload metadata', () {
    ReadyValidFramePacker packer(Logic input, int countWidth) =>
        ReadyValidFramePacker(
          clk: Logic(),
          reset: Logic(),
          upstream: ReadyAndValidInterface(Frame<Logic>(input)),
          downstream: ReadyAndValidInterface(
              CountedFrame<Logic>(Logic(width: 16), countWidth: countWidth)),
        );
    ReadyValidFrameUnpacker unpacker(Logic output, int countWidth) =>
        ReadyValidFrameUnpacker(
          clk: Logic(),
          reset: Logic(),
          upstream: ReadyAndValidInterface(
              CountedFrame<Logic>(Logic(width: 16), countWidth: countWidth)),
          downstream: ReadyAndValidInterface(Frame<Logic>(output)),
        );
    for (final create in [packer, unpacker]) {
      expect(create(Logic(width: 8), 2).definitionName,
          isNot(create(Logic(width: 8), 3).definitionName));
      expect(create(_Domain('a', name: 'data'), 2).definitionName,
          equals(create(_Domain('b', name: 'data'), 2).definitionName));
    }
  });

  test('packet serialization checks every input against every other input', () {
    Logic domain(String name) => _Domain(name, name: 'data');
    Logic packed() => Logic(name: 'data', width: 8);
    final heterogeneous = _lanes((index) => domain(index == 0 ? 'a' : 'b'));
    expect(() => _packetizer(heterogeneous, packed()), throwsArgumentError);
    expect(
        () => _packetizer(
            _lanes((index) => index == 0 ? domain('a') : packed()),
            domain('b')),
        throwsArgumentError);
    expect(
        () => _packetizer(
            _lanes((index) => index == 0 ? domain('a') : packed()), packed()),
        returnsNormally);
    expect(
        _packetizer(_lanes((_) => domain('a')), packed()).definitionName,
        equals(
            _packetizer(_lanes((_) => domain('b')), packed()).definitionName));
  });

  test('packet and frame collection compare each independent output lane', () {
    Logic domain(String name) => _Domain(name, name: 'data');
    Logic packed() => Logic(name: 'data', width: 8);
    for (final create in [_depacketizer, _framePacker]) {
      expect(
          () => create(
              domain('a'), _lanes((index) => domain(index == 0 ? 'a' : 'b'))),
          throwsArgumentError);
      expect(
          () => create(
              packed(), _lanes((index) => domain(index == 0 ? 'a' : 'b'))),
          returnsNormally);
      expect(create(packed(), _lanes((_) => domain('a'))).definitionName,
          equals(create(packed(), _lanes((_) => domain('b'))).definitionName));
      expect(
          () => create(_BadClone('a', name: 'data'), _lanes((_) => packed())),
          throwsA(isA<Exception>()));
    }
  });

  test('packed inputs can feed declared unpacked collection lanes', () async {
    for (final create in [_depacketizer, _framePacker]) {
      final module = create(Logic(name: 'data', width: 8),
          _lanes((_) => _Payload(), unpacked: 1));
      await module.build();
      SimCompare.checkIverilogVector(module, [], buildOnly: true);
    }
  });

  test('scheduled serialization validates schemas independently of names', () {
    ScheduledDeserializerCore<Logic> deserializer(String domain) =>
        ScheduledDeserializerCore<Logic>(
          clk: Logic(),
          reset: Logic(),
          element: _Domain(domain, name: 'data'),
          write: Logic(),
          last: Logic(),
          clear: Logic(),
          release: Logic(),
          length: 2,
        );
    expect(deserializer('a').definitionName,
        equals(deserializer('b').definitionName));
    ScheduledSerializerEngine<Logic> engine(
            TypedLogicArray<Logic, LogicValue> lanes) =>
        ScheduledSerializerEngine<Logic>(
          clk: Logic(),
          reset: Logic(),
          loadData: lanes,
          load: Logic(),
          advance: Logic(),
          clear: Logic(),
        );
    expect(
        () => engine(
            _lanes((index) => _Domain(index == 0 ? 'a' : 'b', name: 'data'))),
        throwsArgumentError);
  });

  test('structured packetizer retains four-state beats while stalled',
      () async {
    final dut = _PacketizerHarness();
    await dut.build();
    final first = LogicValue.ofString('10xz0101');
    final second = LogicValue.ofString('1z0x1100');
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'validIn': 0,
        'readyOut': 0,
        'data0': 0,
        'data1': 0,
      }, {}),
      Vector({'clk': 1}, {'validOut': 0}),
      Vector({
        'clk': 0,
        'reset': 0,
        'validIn': 1,
        'data0': first,
        'data1': second,
      }, {
        'readyIn': 1
      }),
      Vector({'clk': 1}, {'validOut': 1, 'dataOut': first, 'lastOut': 0}),
      Vector({'clk': 0, 'validIn': 0, 'data0': 0}, {'dataOut': first}),
      Vector({'clk': 1}, {'validOut': 1, 'dataOut': first}),
      Vector({'clk': 0, 'readyOut': 1}, {'dataOut': first}),
      Vector({'clk': 1}, {'validOut': 1, 'dataOut': second, 'lastOut': 1}),
      Vector({'clk': 0, 'readyOut': 0}, {'dataOut': second}),
      Vector({'clk': 1}, {'validOut': 1, 'dataOut': second}),
      Vector({'clk': 0, 'readyOut': 1}, {'dataOut': second}),
      Vector({'clk': 1}, {'validOut': 0}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });
}
