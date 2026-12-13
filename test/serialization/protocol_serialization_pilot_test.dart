// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// protocol_serialization_pilot_test.dart
// Tests for protocol serialization pilot.
//
// 2026 October 11
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Beat extends LogicStructure {
  Logic get data => elements[0];
  Logic get tag => elements[1];

  _Beat({String? name})
      : super(
          [
            Logic(name: 'data', width: 8),
            Logic(name: 'tag', width: 2),
          ],
          name: name ?? 'beat',
        );

  _Beat._clone(LogicStructure original, {String? name})
      : super(
          original.elements.map((element) => element.clone()).toList(),
          name: name ?? original.name,
        );

  @override
  _Beat clone({String? name}) => _Beat._clone(this, name: name);
}

CreditContract _contract(
  int initial,
  int maximum, {
  CreditSameCyclePolicy policy = CreditSameCyclePolicy.atomicNet,
}) =>
    CreditContract(
      initialCredits: initial,
      maximumCredits: maximum,
      sameCyclePolicy: policy,
    );

TypedLogicArray<Logic, LogicValue> _words(int length, String name) =>
    TypedLogicArray<Logic, LogicValue>(
      [length],
      ({name}) => Logic(name: name, width: 8),
      name: name,
    );

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  for (final length in [1, 2, 4]) {
    test(
        'direct scheduled cores retain one-dimensional frames of length '
        '$length', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final load = Logic();
      final advance = Logic();
      final clear = Logic();
      final frame = _words(length, 'frame');
      final serializer =
          ScheduledSerializerCoreFunctor<Logic>(length: length).construct(
        ScheduledSerializerCoreRequest<Logic>(
          clk: clk,
          reset: reset,
          loadData: frame,
          load: load,
          advance: advance,
          clear: clear,
          requirements: const ScheduledSerializerCoreRequirements(
            finalReplacement: true,
            frameRelease: true,
          ),
        ),
        name: 'serializer_$length',
      );
      final element = Logic(width: 8);
      final write = Logic();
      final last = Logic();
      final release = Logic();
      final deserializer =
          ScheduledDeserializerCoreFunctor<Logic>(length: length).construct(
        ScheduledDeserializerCoreRequest<Logic>(
          clk: clk,
          reset: reset,
          element: element,
          write: write,
          last: last,
          clear: clear,
          release: release,
          requirements: const ScheduledDeserializerCoreRequirements(
            frameReplacement: true,
            earlyLast: true,
          ),
        ),
        name: 'deserializer_$length',
      );
      await serializer.module.build();
      await deserializer.module.build();
      unawaited(Simulator.run());
      reset.inject(1);
      load.inject(0);
      advance.inject(0);
      clear.inject(0);
      write.inject(0);
      last.inject(0);
      release.inject(0);
      await clk.nextPosedge;
      reset.inject(0);

      for (var index = 0; index < length; index++) {
        frame.arrayElements[index].inject(0x10 + index);
      }
      load.inject(1);
      await clk.nextPosedge;
      load.inject(0);
      expect(serializer.active.value, LogicValue.one);
      expect(serializer.data.value, LogicValue.ofInt(0x10, 8));

      for (var index = 0; index < length; index++) {
        expect(serializer.data.value, LogicValue.ofInt(0x10 + index, 8));
        advance.inject(1);
        await clk.nextPosedge;
        advance.inject(0);
      }
      expect(serializer.active.value, LogicValue.zero);
      expect(serializer.canLoad.value, LogicValue.one);

      for (var index = 0; index < length; index++) {
        element.inject(0x40 + index);
        write.inject(1);
        last.inject(index == length - 1 ? 1 : 0);
        await clk.nextPosedge;
      }
      write.inject(0);
      last.inject(0);
      expect(deserializer.outputOccupied.value, LogicValue.one);
      expect(
        deserializer.data.arrayElements
            .map((entry) => entry.value)
            .toList(growable: false),
        List.generate(length, (index) => LogicValue.ofInt(0x40 + index, 8)),
      );
      element.inject(0xee);
      write.inject(1);
      await clk.nextPosedge;
      write.inject(0);
      expect(deserializer.writeAccepted.value, LogicValue.zero);
      expect(
          deserializer.data.arrayElements[0].value, LogicValue.ofInt(0x40, 8));
      release.inject(1);
      await clk.nextPosedge;
      release.inject(0);
      expect(deserializer.outputOccupied.value, LogicValue.zero);

      load.inject(1);
      await clk.nextPosedge;
      load.inject(0);
      clear.inject(1);
      await clk.nextPosedge;
      clear.inject(0);
      expect(serializer.active.value, LogicValue.zero);
      element.inject(0xdd);
      write.inject(1);
      await clk.nextPosedge;
      write.inject(0);
      clear.inject(1);
      await clk.nextPosedge;
      clear.inject(0);
      expect(deserializer.index.value.toInt(), 0);
      expect(deserializer.outputOccupied.value, LogicValue.zero);
      await Simulator.endSimulation();
    });
  }

  test('serializer core definitions include width, layout and length', () {
    final clk = Logic();
    final reset = Logic();
    final controls = (load: Logic(), advance: Logic(), clear: Logic());
    final narrow = _words(2, 'narrow');
    final wide = TypedLogicArray<_Beat, LogicValue>(
      [2],
      _Beat.new,
      name: 'wide',
    );
    final narrowCore =
        ScheduledSerializerCoreFunctor<Logic>(length: 2).construct(
      ScheduledSerializerCoreRequest<Logic>(
        clk: clk,
        reset: reset,
        loadData: narrow,
        load: controls.load,
        advance: controls.advance,
        clear: controls.clear,
      ),
      name: 'narrow_core',
    );
    final wideCore = ScheduledSerializerCoreFunctor<_Beat>(length: 2).construct(
      ScheduledSerializerCoreRequest<_Beat>(
        clk: clk,
        reset: reset,
        loadData: wide,
        load: Logic(),
        advance: Logic(),
        clear: Logic(),
      ),
      name: 'wide_core',
    );
    expect(narrowCore.module.definitionName, contains('L2'));
    expect(narrowCore.module.definitionName,
        isNot(wideCore.module.definitionName));

    final packedStructured = TypedLogicArray<_Beat, LogicValue>(
      [2],
      _Beat.new,
      name: 'packed_structured',
    );
    final unpackedStructured = TypedLogicArray<_Beat, LogicValue>(
      [2],
      _Beat.new,
      name: 'unpacked_structured',
      numUnpackedDimensions: 1,
    );
    final packedStructuredCore =
        ScheduledSerializerCoreFunctor<_Beat>(length: 2).construct(
      ScheduledSerializerCoreRequest<_Beat>(
        clk: clk,
        reset: reset,
        loadData: packedStructured,
        load: Logic(),
        advance: Logic(),
        clear: Logic(),
      ),
      name: 'packed_structured_core',
    );
    final unpackedStructuredCore =
        ScheduledSerializerCoreFunctor<_Beat>(length: 2).construct(
      ScheduledSerializerCoreRequest<_Beat>(
        clk: clk,
        reset: reset,
        loadData: unpackedStructured,
        load: Logic(),
        advance: Logic(),
        clear: Logic(),
      ),
      name: 'unpacked_structured_core',
    );
    final equivalentUnpackedStructuredCore =
        ScheduledSerializerCoreFunctor<_Beat>(length: 2).construct(
      ScheduledSerializerCoreRequest<_Beat>(
        clk: clk,
        reset: reset,
        loadData: TypedLogicArray<_Beat, LogicValue>(
          [2],
          _Beat.new,
          name: 'equivalent_unpacked_structured',
          numUnpackedDimensions: 1,
        ),
        load: Logic(),
        advance: Logic(),
        clear: Logic(),
      ),
      name: 'equivalent_unpacked_structured_core',
    );
    expect(
      packedStructuredCore.module.definitionName,
      isNot(unpackedStructuredCore.module.definitionName),
    );
    expect(
      unpackedStructuredCore.module.definitionName,
      equivalentUnpackedStructuredCore.module.definitionName,
    );
  });

  test(
      'ReadyValidDeserializer preserves packed definition names and '
      'distinguishes unpacked output layouts', () {
    final upstream = ReadyAndValidInterface<Logic>(
      Logic(name: 'input', width: 8),
    );
    final packed = ReadyAndValidInterface<TypedLogicArray<Logic, LogicValue>>(
      _words(2, 'packed_output'),
    );
    final unpacked = ReadyAndValidInterface<TypedLogicArray<Logic, LogicValue>>(
      TypedLogicArray<Logic, LogicValue>(
        [2],
        ({name}) => Logic(name: name, width: 8),
        name: 'unpacked_output',
        numUnpackedDimensions: 1,
      ),
    );
    final packedDeserializer = ReadyValidDeserializer<Logic>(
      clk: Logic(),
      reset: Logic(),
      upstream: upstream,
      downstream: packed,
      length: 2,
    );
    final unpackedDeserializer = ReadyValidDeserializer<Logic>(
      clk: Logic(),
      reset: Logic(),
      upstream: ReadyAndValidInterface<Logic>(
        Logic(name: 'other_input', width: 8),
      ),
      downstream: unpacked,
      length: 2,
    );

    expect(
      packedDeserializer.definitionName,
      'ReadyValidDeserializer_L2_W8',
    );
    expect(
      unpackedDeserializer.definitionName,
      isNot(packedDeserializer.definitionName),
    );
    expect(unpackedDeserializer.definitionName, endsWith('_U1'));
  });

  test(
      'credit wrapper definitions merge equal configurations and separate '
      'buffer or contract policies', () {
    CreditToReadyValidDeserializer<Logic> make({
      required int depth,
      required CreditContract contract,
    }) =>
        CreditToReadyValidDeserializer<Logic>(
          clk: Logic(),
          reset: Logic(),
          upstream: CreditInterface<Logic>(
            Logic(name: 'input', width: 8),
            contract: contract,
          ),
          downstream:
              ReadyAndValidInterface<TypedLogicArray<Logic, LogicValue>>(
            _words(2, 'output'),
          ),
          length: 2,
          inputBufferDepth: depth,
        );

    final first = make(depth: 1, contract: _contract(1, 1));
    final equal = make(depth: 1, contract: _contract(1, 1));
    final distinct = make(depth: 2, contract: _contract(2, 2));
    expect(first.definitionName, equal.definitionName);
    expect(first.definitionName, isNot(distinct.definitionName));
    expect(first.definitionName, contains('B1'));
    expect(distinct.definitionName, contains('B2'));
  });

  test(
      'CreditSerializer returns a frame credit only on final emission and '
      'allows atomic replacement', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = CreditInterface<TypedLogicArray<Logic, LogicValue>>(
      _words(2, 'input'),
      contract: _contract(1, 1),
    );
    final downstream = CreditInterface<Logic>(
      Logic(name: 'output', width: 8),
      contract: _contract(0, 1),
    );
    final serializer = CreditSerializer<Logic>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
    );
    await serializer.build();
    unawaited(Simulator.run());
    reset.inject(1);
    upstream.valid.inject(0);
    downstream.creditReturn.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.data.arrayElements[0].inject(0x11);
    upstream.data.arrayElements[1].inject(0x12);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(serializer.active.value, LogicValue.one);
    expect(upstream.creditReturn.value, LogicValue.zero);
    upstream.valid.inject(1);
    await Simulator.tick();
    expect(serializer.inputOverflow.value, LogicValue.one);
    upstream.valid.inject(0);

    downstream.creditReturn.inject(1);
    await Simulator.tick();
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value, LogicValue.ofInt(0x11, 8));
    await clk.nextPosedge;
    // The next credited output is the final element, so its combinational
    // emission releases the retained input frame before the following edge.
    expect(upstream.creditReturn.value, LogicValue.one);

    upstream.data.arrayElements[0].inject(0x21);
    upstream.data.arrayElements[1].inject(0x22);
    upstream.valid.inject(1);
    await Simulator.tick();
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value, LogicValue.ofInt(0x12, 8));
    expect(upstream.creditReturn.value, LogicValue.one);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    downstream.creditReturn.inject(0);
    expect(serializer.active.value, LogicValue.one);
    expect(downstream.data.value, LogicValue.ofInt(0x21, 8));
    await Simulator.endSimulation();
  });

  test('CreditToReadyValidSerializer holds structured output while stalled',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = CreditInterface<TypedLogicArray<_Beat, LogicValue>>(
      TypedLogicArray<_Beat, LogicValue>([1], _Beat.new, name: 'input'),
      contract: _contract(1, 1),
    );
    final downstream = ReadyAndValidInterface<_Beat>(_Beat(name: 'output'));
    final serializer = CreditToReadyValidSerializer<_Beat>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
    );
    await serializer.build();
    unawaited(Simulator.run());
    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    upstream.data.arrayElements.single.data.inject(0x44);
    upstream.data.arrayElements.single.tag.inject(2);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.data.value, LogicValue.ofInt(0x44, 8));
    upstream.data.arrayElements.single.data.inject(0xee);
    await clk.nextPosedge;
    expect(downstream.data.data.value, LogicValue.ofInt(0x44, 8));
    downstream.ready.inject(1);
    await Simulator.tick();
    expect(upstream.creditReturn.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test(
      'ReadyValidToCreditSerializer observes conservative returned-credit '
      'delay', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyAndValidInterface<TypedLogicArray<Logic, LogicValue>>(
      _words(4, 'input'),
    );
    final downstream = CreditInterface<Logic>(
      Logic(name: 'output', width: 8),
      contract: _contract(
        0,
        1,
        policy: CreditSameCyclePolicy.debitThenReturn,
      ),
    );
    final serializer = ReadyValidToCreditSerializer<Logic>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
    );
    await serializer.build();
    unawaited(Simulator.run());
    reset.inject(1);
    upstream.valid.inject(0);
    downstream.creditReturn.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    for (var index = 0; index < 4; index++) {
      upstream.data.arrayElements[index].inject(0x50 + index);
    }
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    downstream.creditReturn.inject(1);
    await Simulator.tick();
    expect(downstream.valid.value, LogicValue.zero);
    await clk.nextPosedge;
    downstream.creditReturn.inject(0);
    await Simulator.tick();
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value, LogicValue.ofInt(0x50, 8));
    await Simulator.endSimulation();
  });

  test(
      'CreditDeserializer buffers credited ingress, honors early last, and '
      'emits atomically on returned credit', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final last = Logic();
    final upstream = CreditInterface<Logic>(
      Logic(name: 'input', width: 8),
      contract: _contract(2, 2),
    );
    final downstream = CreditInterface<TypedLogicArray<Logic, LogicValue>>(
      _words(4, 'output'),
      contract: _contract(0, 1),
    );
    final deserializer = CreditDeserializer<Logic>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      length: 4,
      inputBufferDepth: 2,
      last: last,
    );
    await deserializer.build();
    unawaited(Simulator.run());
    reset.inject(1);
    upstream.valid.inject(0);
    downstream.creditReturn.inject(0);
    last.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    upstream.data.inject(0x61);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.data.inject(0x62);
    last.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    last.inject(0);
    await clk.nextPosedge;
    await clk.nextPosedge;
    expect(deserializer.outputOccupied.value, LogicValue.one);
    expect(
      downstream.data.arrayElements[0].value,
      LogicValue.ofInt(0x61, 8),
    );
    expect(
      downstream.data.arrayElements[1].value,
      LogicValue.ofInt(0x62, 8),
    );
    downstream.creditReturn.inject(1);
    await Simulator.tick();
    expect(downstream.valid.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('CreditToReadyValidDeserializer retains completed frame while stalled',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = CreditInterface<Logic>(
      Logic(name: 'input', width: 8),
      contract: _contract(1, 1),
    );
    final downstream =
        ReadyAndValidInterface<TypedLogicArray<Logic, LogicValue>>(
      _words(2, 'output'),
    );
    final deserializer = CreditToReadyValidDeserializer<Logic>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      length: 2,
    );
    await deserializer.build();
    unawaited(Simulator.run());
    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    for (final value in [0x71, 0x72]) {
      upstream.data.inject(value);
      upstream.valid.inject(1);
      await clk.nextPosedge;
      upstream.valid.inject(0);
      await clk.nextPosedge;
    }
    expect(downstream.valid.value, LogicValue.one);
    expect(
      downstream.data.arrayElements.map((element) => element.value).toList(),
      [LogicValue.ofInt(0x71, 8), LogicValue.ofInt(0x72, 8)],
    );
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.one);
    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(deserializer.outputOccupied.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('ReadyValidToCreditDeserializer supports direct final replacement',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream =
        ReadyAndValidInterface<Logic>(Logic(name: 'input', width: 8));
    final downstream = CreditInterface<TypedLogicArray<Logic, LogicValue>>(
      _words(1, 'output'),
      contract: _contract(1, 1),
    );
    final deserializer = ReadyValidToCreditDeserializer<Logic>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      length: 1,
    );
    await deserializer.build();
    unawaited(Simulator.run());
    reset.inject(1);
    upstream.valid.inject(0);
    downstream.creditReturn.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    upstream.data.inject(0x81);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.data.inject(0x82);
    await Simulator.tick();
    expect(downstream.valid.value, LogicValue.one);
    expect(
        downstream.data.arrayElements.single.value, LogicValue.ofInt(0x81, 8));
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(deserializer.outputOccupied.value, LogicValue.one);
    expect(
        downstream.data.arrayElements.single.value, LogicValue.ofInt(0x82, 8));
    await Simulator.endSimulation();
  });

  test('ReadyValidToCreditDeserializer delays conservative credit reuse',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream =
        ReadyAndValidInterface<Logic>(Logic(name: 'input', width: 8));
    final downstream = CreditInterface<TypedLogicArray<Logic, LogicValue>>(
      _words(1, 'output'),
      contract: _contract(
        0,
        1,
        policy: CreditSameCyclePolicy.debitThenReturn,
      ),
    );
    final deserializer = ReadyValidToCreditDeserializer<Logic>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      length: 1,
    );
    await deserializer.build();
    unawaited(Simulator.run());
    reset.inject(1);
    upstream.valid.inject(0);
    downstream.creditReturn.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    upstream.data.inject(0x91);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    downstream.creditReturn.inject(1);
    await Simulator.tick();
    expect(downstream.valid.value, LogicValue.zero);
    await clk.nextPosedge;
    downstream.creditReturn.inject(0);
    await Simulator.tick();
    expect(downstream.valid.value, LogicValue.one);
    expect(
      downstream.data.arrayElements.single.value,
      LogicValue.ofInt(0x91, 8),
    );
    await Simulator.endSimulation();
  });
}
