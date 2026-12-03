// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// parallel_associative_memory_test.dart
// Tests typed associative ports and parallel memory behavior.
//
// 2026 November 5
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/memory/associative/parallel_associative_memory.dart';
import 'package:rohd_hcl/memory/associative/synchronous_associative_lookup_port_interface.dart'
    as general;
import 'package:rohd_hcl/rohd_hcl.dart' hide ParallelAssociativeMemory;
import 'package:rohd_hcl/rohd_hcl.dart' as legacy;
import 'package:rohd_hcl/src/memory/associative/associative_matcher.dart'
    show AssociativeMatcherImplementation;
import 'package:test/test.dart';

class _Key extends LogicStructure {
  _Key({String? name})
      : super([Logic(name: 'low', width: 4), Logic(name: 'high', width: 4)],
            name: name ?? 'key');

  @override
  _Key clone({String? name}) => _Key(name: name ?? this.name);
}

class _OtherKey extends LogicStructure {
  _OtherKey({String? name})
      : super([Logic(name: 'bits', width: 8)], name: name ?? 'otherKey');

  @override
  _OtherKey clone({String? name}) => _OtherKey(name: name ?? this.name);
}

class _NamedKey extends LogicStructure {
  final String suffix;

  _NamedKey({String name = 'prototype', this.suffix = 'bits'})
      : super([Logic(name: '${name}_$suffix', width: 8)], name: name);

  @override
  _NamedKey clone({String? name}) =>
      _NamedKey(name: name ?? this.name, suffix: suffix);
}

class _SingleReadMemory extends AssociativeMemory
    implements AssociativeIndexedSideReadProvider {
  @override
  // This custom provider exercises the established packed contract.
  // ignore: deprecated_member_use_from_same_package
  final AssociativeIndexedSideReadResponse sideReadResponse;

  _SingleReadMemory(AssociativeLookupPortInterface lookup)
      // This custom provider exercises the established packed contract.
      // ignore: deprecated_member_use_from_same_package
      : sideReadResponse = AssociativeIndexedSideReadResponse(keyWidth: 8),
        super(
          clk: Logic(),
          reset: Logic(),
          updatePorts: [],
          lookupPorts: [lookup],
          entryCount: 1,
          contract: _contract(),
        ) {
    sideReadResponse.key <= Const(0xab, width: 8);
    sideReadResponse.entryValid <= Const(1);
  }
}

class _NoSideReadMemory extends AssociativeMemory {
  _NoSideReadMemory(AssociativeLookupPortInterface lookup)
      : super(
          clk: Logic(),
          reset: Logic(),
          updatePorts: [],
          lookupPorts: [lookup],
          entryCount: 1,
          contract: _contract(),
        );
}

class _SynchronousMemory extends SynchronousAssociativeMemory {
  _SynchronousMemory(
      {required Logic clock,
      required Logic resetSignal,
      required SynchronousAssociativeLookupPortInterface lookup,
      super.updates = const []})
      : super(
          clk: clock,
          reset: resetSignal,
          lookupPorts: [lookup],
          entryCount: 4,
          contract: _contract(lookupLatency: 1),
        ) {
    final port =
        localLookups.single as SynchronousAssociativeLookupPortInterface;
    port.valid <= flop(clk, port.en, reset: reset);
    port.hit <= flop(clk, port.en, reset: reset);
    port.index <= flop(clk, port.key.getRange(0, 4), reset: reset);
    port.matchVector! <= flop(clk, Const(5, width: 4), reset: reset);
  }
}

class _SynchronousHarness extends Module {
  late final general.SynchronousAssociativeLookupPortInterface<_Key> lookup;
  late final _SynchronousMemory memory;

  _SynchronousHarness() {
    lookup = general.SynchronousAssociativeLookupPortInterface<_Key>(_Key(),
        indexWidth: 4, matchEntryCount: 4);
    lookup.en <= addInput('en', Logic());
    lookup.key <= addInput('key', Logic(width: 8), width: 8);
    memory = _SynchronousMemory(
      clock: addInput('clk', Logic()),
      resetSignal: addInput('reset', Logic()),
      lookup: lookup,
    );
    addOutput('valid') <= lookup.valid;
    addOutput('hit') <= lookup.hit;
    addOutput('index', width: 4) <= lookup.index;
    addOutput('matchBits', width: 4) <= lookup.matchVector!;
  }
}

class _TypedSideReadHarness extends Module {
  late final AssociativeMemory memory;

  _TypedSideReadHarness({required bool behavioral}) {
    final update = TypedAssociativeUpdatePortInterface(_Key(), indexWidth: 2);
    final lookup = TypedAssociativeLookupPortInterface(_Key(), indexWidth: 2);
    final sides = List.generate(
        2, (_) => AssociativeIndexedSideReadRequest(indexWidth: 2));
    update.en <= addInput('write', Logic());
    update.index <= addInput('writeIndex', Logic(width: 2), width: 2);
    update.key <= addInput('writeKey', Logic(width: 8), width: 8);
    update.entryValid <= addInput('writeValid', Logic());
    lookup.en <= Const(0);
    lookup.key <= Const(0, width: 8);
    for (var index = 0; index < sides.length; index++) {
      sides[index].index <=
          addInput('sideIndex$index', Logic(width: 2), width: 2);
    }
    final factory = behavioral
        ? parallelAssociativeMemoryModelFunctor
        : parallelAssociativeMemoryFunctor;
    memory = factory(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      updatePorts: [update],
      lookupPorts: [lookup],
      sideReadRequests: sides,
      entryCount: 3,
      lookupLatency: 0,
      duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
      matchSelection: AssociativeMatchSelection.lowestIndex,
      resultShape: AssociativeResultShape.selectedIndex,
      lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
      updateCollisionPolicy: AssociativeUpdateCollisionPolicy.highestPortWins,
      name: 'memory',
    ).memory!;
    final responses = memory.typedSideReadResponses(lookup.key);
    for (var index = 0; index < responses.length; index++) {
      addOutput('low$index', width: 4) <= responses[index].key.elements[0];
      addOutput('high$index', width: 4) <= responses[index].key.elements[1];
      addOutput('valid$index') <= responses[index].entryValid;
    }
  }
}

class _NamedSideReadHarness extends Module {
  late final AssociativeMemory memory;

  _NamedSideReadHarness({required bool behavioral}) {
    final update =
        TypedAssociativeUpdatePortInterface(_NamedKey(), indexWidth: 2);
    final lookup =
        TypedAssociativeLookupPortInterface(_NamedKey(), indexWidth: 2);
    final side = AssociativeIndexedSideReadRequest(indexWidth: 2);
    update.en <= addInput('write', Logic());
    update.index <= addInput('index', Logic(width: 2), width: 2);
    update.key <= addInput('data', Logic(width: 8), width: 8);
    update.entryValid <= Const(1);
    lookup.en <= Const(0);
    lookup.key <= Const(0, width: 8);
    side.index <= update.index;
    final factory = behavioral
        ? parallelAssociativeMemoryModelFunctor
        : parallelAssociativeMemoryFunctor;
    memory = factory(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      updatePorts: [update],
      lookupPorts: [lookup],
      sideReadRequests: [side],
      entryCount: 3,
      lookupLatency: 0,
      duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
      matchSelection: AssociativeMatchSelection.lowestIndex,
      resultShape: AssociativeResultShape.selectedIndex,
      lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
      updateCollisionPolicy: AssociativeUpdateCollisionPolicy.highestPortWins,
      name: 'memory',
    ).memory!;
    final response =
        memory.typedSideReadResponse(_NamedKey(name: 'requested'))!;
    addOutput('out', width: 8) <= response.key;
    addOutput('valid') <= response.entryValid;
  }
}

enum _Phase { idle, busy, done }

typedef _KeyValue = ({LogicValue low, LogicValue high});

_KeyValue _decode(LogicValue value) =>
    (low: value.getRange(0, 4), high: value.getRange(4, 8));
LogicValue _encode(_KeyValue value) => [value.high, value.low].concat();

const _codec = LogicValueCodec<_KeyValue>(decode: _decode, encode: _encode);

AssociativeMemoryContract _contract(
        {int lookupLatency = 0,
        AssociativeMatchSelection selection =
            AssociativeMatchSelection.lowestIndex,
        AssociativeUpdateCollisionPolicy collision =
            AssociativeUpdateCollisionPolicy.highestPortWins,
        AssociativeMemoryResetTiming resetTiming =
            AssociativeMemoryResetTiming.synchronous}) =>
    AssociativeMemoryContract(
      lookupLatency: lookupLatency,
      updateLatency: 0,
      duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
      matchSelection: selection,
      resultShape: AssociativeResultShape.matchVectorAndSelectedIndex,
      lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
      updateCollisionPolicy: collision,
      resetBehavior: AssociativeMemoryResetBehavior.clearValidity,
      resetTiming: resetTiming,
      implementationKind: AssociativeMemoryImplementationKind.synthesizable,
    );

class _Harness<T extends Logic> extends Module {
  late final TypedAssociativeUpdatePortInterface<T> update;
  late final TypedAssociativeLookupPortInterface<T> lookup;
  late final ParallelAssociativeMemory memory;

  _Harness(T schema, AssociativeMatchSelection selection) {
    update = TypedAssociativeUpdatePortInterface<T>(schema, indexWidth: 2);
    lookup = TypedAssociativeLookupPortInterface<T>(schema,
        indexWidth: 2, matchEntryCount: 3);
    update.en <= addInput('write', Logic());
    update.index <= addInput('address', Logic(width: 2), width: 2);
    update.entryValid <= addInput('entryValid', Logic());
    update.key <=
        addInput('data', Logic(width: schema.width), width: schema.width);
    lookup.en <= addInput('queryEnable', Logic());
    lookup.key <=
        addInput('query', Logic(width: schema.width), width: schema.width);
    memory = ParallelAssociativeMemory(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      updatePorts: [update],
      lookupPorts: [lookup],
      entryCount: 3,
      contract: _contract(selection: selection),
      enableValidTracking: true,
    );
    addOutput('hit') <= lookup.hit;
    addOutput('index', width: 2) <= lookup.index;
    addOutput('matchBits', width: 3) <= lookup.matchVector!;
    addOutput('count', width: 2) <= memory.validCount!;
  }
}

class _CollisionHarness extends Module {
  _CollisionHarness(AssociativeUpdateCollisionPolicy collision) {
    final update0 =
        TypedAssociativeUpdatePortInterface(Logic(width: 8), indexWidth: 1);
    final update1 =
        TypedAssociativeUpdatePortInterface(Logic(width: 8), indexWidth: 1);
    final lookup =
        TypedAssociativeLookupPortInterface(Logic(width: 8), indexWidth: 1);
    final write = addInput('write', Logic());
    final index = addInput('address', Logic());
    for (final update in [update0, update1]) {
      update.en <= write;
      update.index <= index;
      update.entryValid <= Const(1);
    }
    update0.key <= Const(7, width: 8);
    update1.key <= Const(8, width: 8);
    lookup.en <= Const(1);
    lookup.key <= addInput('query', Logic(width: 8), width: 8);
    ParallelAssociativeMemory(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      updatePorts: [update0, update1],
      lookupPorts: [lookup],
      entryCount: 2,
      contract: AssociativeMemoryContract(
        lookupLatency: 0,
        updateLatency: 0,
        duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
        matchSelection: AssociativeMatchSelection.lowestIndex,
        resultShape: AssociativeResultShape.selectedIndex,
        lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
        updateCollisionPolicy: collision,
        resetBehavior: AssociativeMemoryResetBehavior.clearValidity,
        implementationKind: AssociativeMemoryImplementationKind.synthesizable,
      ),
    );
    addOutput('hit') <= lookup.hit;
  }
}

class _SideReadHarness extends Module {
  _SideReadHarness() {
    final update = TypedAssociativeUpdatePortInterface(_Key(), indexWidth: 2);
    final lookup = TypedAssociativeLookupPortInterface(_Key(), indexWidth: 2);
    final sideRead = AssociativeIndexedSideReadRequest(indexWidth: 2);
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    update.en <= addInput('write', Logic());
    update.index <= addInput('write_index', Logic(width: 2), width: 2);
    update.key <= addInput('write_key', Logic(width: 8), width: 8);
    update.entryValid <= addInput('write_valid', Logic());
    lookup.en <= Const(0);
    lookup.key <= Const(0, width: 8);
    sideRead.index <= addInput('side_index', Logic(width: 2), width: 2);
    final binding = parallelAssociativeMemoryFunctor(
      clk: clk,
      reset: reset,
      updatePorts: [update],
      lookupPorts: [lookup],
      sideReadRequest: sideRead,
      requiresValidityMask: true,
      entryCount: 3,
      lookupLatency: 0,
      duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
      matchSelection: AssociativeMatchSelection.lowestIndex,
      resultShape: AssociativeResultShape.selectedIndex,
      lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
      updateCollisionPolicy: AssociativeUpdateCollisionPolicy.highestPortWins,
      name: 'side_read_memory',
    );
    // The released functor returns the packed compatibility type.
    // ignore: deprecated_member_use_from_same_package
    final memory = binding.memory! as legacy.ParallelAssociativeMemory;
    addOutput('side_key', width: 8) <= memory.sideReadResponse!.key;
    addOutput('side_valid') <= memory.sideReadResponse!.entryValid;
    addOutput('valid_mask', width: 3) <= memory.validMask!;
  }
}

class _MultiSideReadHarness extends Module {
  _MultiSideReadHarness() {
    final updates = [
      for (var i = 0; i < 2; i++)
        TypedAssociativeUpdatePortInterface(Logic(width: 8), indexWidth: 2)
    ];
    final lookup =
        TypedAssociativeLookupPortInterface(Logic(width: 8), indexWidth: 2);
    final sides = [
      for (var i = 0; i < 2; i++)
        AssociativeIndexedSideReadRequest(indexWidth: 2)
    ];
    for (var i = 0; i < 2; i++) {
      updates[i].en <= addInput('write$i', Logic());
      updates[i].index <= addInput('index$i', Logic(width: 2), width: 2);
      updates[i].key <= addInput('key$i', Logic(width: 8), width: 8);
      updates[i].entryValid <= Const(1);
      sides[i].index <= addInput('side$i', Logic(width: 2), width: 2);
    }
    lookup.en <= Const(0);
    lookup.key <= Const(0, width: 8);
    final binding = parallelAssociativeMemoryFunctor(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      updatePorts: updates,
      lookupPorts: [lookup],
      sideReadRequests: sides,
      requiresValidityMask: true,
      entryCount: 3,
      lookupLatency: 0,
      duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
      matchSelection: AssociativeMatchSelection.lowestIndex,
      resultShape: AssociativeResultShape.selectedIndex,
      lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
      updateCollisionPolicy: AssociativeUpdateCollisionPolicy.highestPortWins,
      name: 'multiple_side_reads',
    );
    final memory = binding.memory! as AssociativeMultiIndexedSideReadProvider;
    for (var i = 0; i < 2; i++) {
      addOutput('out$i', width: 8) <= memory.sideReadResponses[i].key;
      addOutput('valid$i') <= memory.sideReadResponses[i].entryValid;
    }
  }
}

void main() {
  tearDown(Simulator.reset);

  test('typed synchronous lookup retains its schema and response timing',
      () async {
    final dut = _SynchronousHarness();
    final clone = dut.lookup.clone();
    expect(
        clone, isA<general.SynchronousAssociativeLookupPortInterface<_Key>>());
    expect(clone.key, isA<_Key>());
    expect(clone.matchEntryCount, 4);
    expect(clone.valid.width, 1);
    expect(dut.memory.input('lookup_key_0'), isA<_Key>());
    expect(
        () => _SynchronousMemory(
              clock: Logic(),
              resetSignal: Logic(),
              lookup: general.SynchronousAssociativeLookupPortInterface<_Key>(
                  _Key(),
                  indexWidth: 4,
                  matchEntryCount: 4),
              updates: [
                TypedAssociativeUpdatePortInterface(_OtherKey(), indexWidth: 4)
              ],
            ),
        throwsArgumentError);
    final vectors = [
      Vector({'clk': 0, 'reset': 1, 'en': 0, 'key': 0xa2}, {}),
      Vector({'clk': 1}, {'valid': 0, 'hit': 0}),
      Vector({'clk': 0, 'reset': 0, 'en': 1, 'key': 0xa3}, {}),
      Vector({'clk': 1}, {'valid': 1, 'hit': 1, 'index': 3, 'matchBits': 5}),
      Vector({'clk': 0, 'en': 0, 'key': 0xb7}, {}),
      Vector({'clk': 1}, {'valid': 0, 'hit': 0, 'index': 7}),
    ];
    await dut.build();
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('synchronous lookup retains array schemas and packed compatibility',
      () async {
    final schema = TypedLogicArray<_Key, _KeyValue>([2], _Key.new,
        valueCodec: _codec, numUnpackedDimensions: 1);
    final typed = general.SynchronousAssociativeLookupPortInterface(schema,
        indexWidth: 4);
    final clone = typed.clone();
    expect(clone.matchVector, isNull);
    expect(clone.key.dimensions, [2]);
    expect(clone.key.numUnpackedDimensions, 1);
    expect(clone.key.valueCodec, same(_codec));

    // Exercise the existing packed constructor and its clone.
    // ignore: deprecated_member_use_from_same_package
    final legacy = SynchronousAssociativeLookupPortInterface(
        keyWidth: 8, indexWidth: 4, matchEntryCount: 4);
    expect(legacy.clone().key, isNot(isA<LogicStructure>()));
    legacy.en <= Const(1);
    legacy.key <= Const(0xab, width: 8);
    final memory = _SynchronousMemory(
        clock: Logic(), resetSignal: Logic(), lookup: legacy);
    expect(memory.input('lookup_key_0'), isNot(isA<LogicStructure>()));
    await memory.build();
    expect(memory.dumpSystemVerilog(), contains('lookup_valid_0'));
  });

  for (final behavioral in [false, true]) {
    test('typed side read accepts parent-renamed key behavioral=$behavioral',
        () async {
      final dut = _NamedSideReadHarness(behavioral: behavioral);
      expect(
          dut.memory
              .typedSideReadResponses(_NamedKey(name: 'requested'))
              .single
              .key,
          isA<_NamedKey>());
      expect(
          () => dut.memory.typedSideReadResponses(
              _NamedKey(name: 'requested', suffix: 'different')),
          throwsArgumentError);
      expect(() => dut.memory.typedSideReadResponse(Logic(width: 7)),
          throwsArgumentError);
      final vectors = [
        Vector(
            {'clk': 0, 'reset': 1, 'write': 0, 'index': 1, 'data': 0xab}, {}),
        Vector({'clk': 1}, {'valid': 0}),
        Vector({'clk': 0, 'reset': 0, 'write': 1}, {}),
        Vector({'clk': 1}, {'valid': 1, 'out': 0xab}),
        Vector({'clk': 0, 'write': 0}, {'valid': 1, 'out': 0xab}),
      ];
      await dut.build();
      await SimCompare.checkFunctionalVector(dut, vectors);
      if (!behavioral) {
        SimCompare.checkIverilogVector(dut, vectors);
      }
    });

    test('typed indexed side reads preserve fields behavioral=$behavioral',
        () async {
      final dut = _TypedSideReadHarness(behavioral: behavioral);
      final responses = dut.memory.typedSideReadResponses(_Key());
      expect(responses, hasLength(2));
      expect(responses.first.key, isA<_Key>());
      expect(responses.first.clone().key, isA<_Key>());
      expect(dut.memory.typedSideReadResponse(_Key())!.key, isA<_Key>());
      final legacy = dut.memory as AssociativeMultiIndexedSideReadProvider;
      expect(legacy.sideReadResponses.first.key, isNot(isA<_Key>()));
      expect(dut.memory.typedSideReadResponses(Logic(width: 8)).first.key,
          isNot(isA<_Key>()));
      expect(() => dut.memory.typedSideReadResponses(_OtherKey()),
          throwsArgumentError);
      final vectors = [
        Vector({
          'clk': 0,
          'reset': 1,
          'write': 0,
          'writeIndex': 1,
          'writeKey': 0xab,
          'writeValid': 1,
          'sideIndex0': 1,
          'sideIndex1': 3,
        }, {}),
        Vector({'clk': 1}, {'valid0': 0, 'valid1': 0}),
        Vector({'clk': 0, 'reset': 0, 'write': 1}, {}),
        Vector(
            {'clk': 1}, {'low0': 0xb, 'high0': 0xa, 'valid0': 1, 'valid1': 0}),
        Vector({'clk': 0, 'write': 0, 'sideIndex1': 1},
            {'low1': 0xb, 'high1': 0xa, 'valid1': 1}),
        Vector({
          'sideIndex0': LogicValue.ofString('0x')
        }, {
          'low0': LogicValue.filled(4, LogicValue.x),
          'high0': LogicValue.filled(4, LogicValue.x),
          'valid0': LogicValue.x,
        }),
      ];
      await dut.build();
      await SimCompare.checkFunctionalVector(dut, vectors);
      if (!behavioral) {
        SimCompare.checkIverilogVector(dut, vectors);
      }
    });
  }

  test('typed side-read schema checks semantic formats', () {
    final update = TypedAssociativeUpdatePortInterface(
        FixedPoint(integerWidth: 3, fractionWidth: 4),
        indexWidth: 2);
    final lookup = TypedAssociativeLookupPortInterface(
        FixedPoint(integerWidth: 3, fractionWidth: 4),
        indexWidth: 2,
        matchEntryCount: 3);
    final memory = ParallelAssociativeMemory(
      clk: Logic(),
      reset: Logic(),
      updatePorts: [update],
      lookupPorts: [lookup],
      entryCount: 3,
      contract: _contract(),
      sideReadRequest: AssociativeIndexedSideReadRequest(indexWidth: 2),
    );
    final response = memory.typedSideReadResponse(lookup.key)!;
    expect(response.key.signed, isTrue);
    expect(response.clone().key.signed, isTrue);
    expect(
        () => memory.typedSideReadResponse(
            FixedPoint(integerWidth: 4, fractionWidth: 4, signed: false)),
        throwsArgumentError);
  });

  test('typed side reads preserve array dimensions and codecs', () async {
    final schema = TypedLogicArray<_Key, _KeyValue>([2], _Key.new,
        valueCodec: _codec, numUnpackedDimensions: 1);
    final lookup = TypedAssociativeLookupPortInterface(schema,
        indexWidth: 2, matchEntryCount: 3);
    final update = TypedAssociativeUpdatePortInterface(schema, indexWidth: 2);
    final memory = ParallelAssociativeMemory(
      clk: Logic(),
      reset: Logic(),
      updatePorts: [update],
      lookupPorts: [lookup],
      entryCount: 3,
      contract: _contract(),
      sideReadRequest: AssociativeIndexedSideReadRequest(indexWidth: 2),
    );
    final result = memory.typedSideReadResponse(lookup.key)!;
    expect(result.key.dimensions, [2]);
    expect(result.key.numUnpackedDimensions, 1);
    expect(result.key.valueCodec, same(_codec));
    expect(result.clone().key.valueCodec, same(_codec));
    await memory.build();
    expect(memory.dumpSystemVerilog(), contains('side_read_key'));
  });

  test('typed side-read views support single-only custom providers', () {
    final lookup = TypedAssociativeLookupPortInterface(_Key(),
        indexWidth: 1, matchEntryCount: 1);
    final memory = _SingleReadMemory(lookup);
    final single = memory.typedSideReadResponse(_Key())!;
    final multiple = memory.typedSideReadResponses(_Key());
    expect(multiple, hasLength(1));
    expect(single.key.elements[0].value, LogicValue.ofInt(0xb, 4));
    expect(single.key.elements[1].value, LogicValue.ofInt(0xa, 4));
    expect(multiple.single.entryValid.value, LogicValue.one);
    final noSide = _NoSideReadMemory(TypedAssociativeLookupPortInterface(_Key(),
        indexWidth: 1, matchEntryCount: 1));
    expect(() => noSide.typedSideReadResponse(_Key()), throwsStateError);
  });

  test('multiple indexed reads observe independent simultaneous updates',
      () async {
    final dut = _MultiSideReadHarness();
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'write0': 0,
        'write1': 0,
        'index0': 0,
        'index1': 2,
        'key0': 0x12,
        'key1': 0x34,
        'side0': 0,
        'side1': 2,
      }, {}),
      Vector({'clk': 1}, {'valid0': 0, 'valid1': 0}),
      Vector({'clk': 0, 'reset': 0, 'write0': 1, 'write1': 1}, {}),
      Vector(
          {'clk': 1}, {'out0': 0x12, 'valid0': 1, 'out1': 0x34, 'valid1': 1}),
      Vector({'clk': 0, 'write0': 0, 'write1': 0, 'side0': 2, 'side1': 0},
          {'out0': 0x34, 'out1': 0x12}),
    ];
    await dut.build();
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('indexed side read observes state and propagates unknown indices',
      () async {
    final dut = _SideReadHarness();
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'write': 0,
        'write_index': 1,
        'write_key': 0x5a,
        'write_valid': 1,
        'side_index': 1,
      }, {}),
      Vector({'clk': 1}, {'side_key': 0, 'side_valid': 0, 'valid_mask': 0}),
      Vector(
          {'clk': 0, 'reset': 0, 'write': 1}, {'side_key': 0, 'side_valid': 0}),
      Vector({'clk': 1}, {'side_key': 0x5a, 'side_valid': 1, 'valid_mask': 2}),
      Vector({'clk': 0, 'write': 0, 'side_index': 2},
          {'side_key': 0, 'side_valid': 0}),
      Vector({'side_index': 3}, {'side_key': 0, 'side_valid': 0}),
      Vector({
        'side_index': LogicValue.ofString('0x')
      }, {
        'side_key': LogicValue.filled(8, LogicValue.x),
        'side_valid': LogicValue.x,
      }),
      Vector({'side_index': 1, 'write': 1, 'write_valid': 0},
          {'side_key': 0x5a, 'side_valid': 1}),
      Vector({'clk': 1}, {'side_key': 0x5a, 'side_valid': 0, 'valid_mask': 0}),
    ];
    await dut.build();
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('side-read binding requires a matching request and index width', () {
    final update =
        TypedAssociativeUpdatePortInterface(Logic(width: 8), indexWidth: 2);
    final lookup =
        TypedAssociativeLookupPortInterface(Logic(width: 8), indexWidth: 2);
    AssociativeMemoryRequest request({required bool sideRead}) =>
        AssociativeMemoryRequest.fromPorts(
          updatePorts: [update],
          lookupPorts: [lookup],
          entryCount: 3,
          lookupLatency: 0,
          duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
          matchSelection: AssociativeMatchSelection.lowestIndex,
          resultShape: AssociativeResultShape.selectedIndex,
          lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
          updateCollisionPolicy:
              AssociativeUpdateCollisionPolicy.highestPortWins,
          requiresIndexedSideRead: sideRead,
          indexedSideReadCount: sideRead ? 1 : 0,
        );
    final binding =
        parallelAssociativeMemoryFunctor.resolve(request(sideRead: true));
    void instantiate(AssociativeIndexedSideReadRequest? sideRead) =>
        binding.instantiate(
          clk: Logic(),
          reset: Logic(),
          updatePorts: [update],
          lookupPorts: [lookup],
          name: 'side_read_validation',
          sideReadRequest: sideRead,
        );
    expect(() => instantiate(null), throwsArgumentError);
    expect(() => instantiate(AssociativeIndexedSideReadRequest(indexWidth: 1)),
        throwsArgumentError);
    final withoutSideRead =
        parallelAssociativeMemoryFunctor.resolve(request(sideRead: false));
    expect(
      () => withoutSideRead.instantiate(
        clk: Logic(),
        reset: Logic(),
        updatePorts: [update],
        lookupPorts: [lookup],
        name: 'unexpected_side_read',
        sideReadRequest: AssociativeIndexedSideReadRequest(indexWidth: 2),
      ),
      throwsArgumentError,
    );
    const unsupported = AssociativeMemoryFunctor(
      identity: 'noSideRead',
      capabilities: AssociativeMemoryCapabilities.immutable(
        supportedDuplicateKeyPolicies: {AssociativeDuplicateKeyPolicy.allow},
        supportedMatchSelections: {AssociativeMatchSelection.lowestIndex},
        supportedResultShapes: {AssociativeResultShape.selectedIndex},
        supportedLookupUpdatePolicies: {
          AssociativeLookupUpdatePolicy.lookupAfterUpdate
        },
        supportedUpdateCollisionPolicies: {
          AssociativeUpdateCollisionPolicy.highestPortWins
        },
        resetBehavior: AssociativeMemoryResetBehavior.clearValidity,
        implementationKind: AssociativeMemoryImplementationKind.synthesizable,
        sustainsOneLookupPerPortPerCycle: true,
      ),
      build: parallelAssociativeMemoryBuilder,
    );
    expect(() => unsupported.resolve(request(sideRead: true)),
        throwsArgumentError);
  });

  test('multiple indexed side reads require matching ports and builder', () {
    final update =
        TypedAssociativeUpdatePortInterface(Logic(width: 8), indexWidth: 2);
    final lookup =
        TypedAssociativeLookupPortInterface(Logic(width: 8), indexWidth: 2);
    AssociativeMemoryRequest request(int count) =>
        AssociativeMemoryRequest.fromPorts(
          updatePorts: [update],
          lookupPorts: [lookup],
          entryCount: 3,
          lookupLatency: 0,
          duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
          matchSelection: AssociativeMatchSelection.lowestIndex,
          resultShape: AssociativeResultShape.selectedIndex,
          lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
          updateCollisionPolicy:
              AssociativeUpdateCollisionPolicy.highestPortWins,
          indexedSideReadCount: count,
        );
    final binding = parallelAssociativeMemoryFunctor.resolve(request(2));
    void instantiate(List<AssociativeIndexedSideReadRequest> sides) =>
        binding.instantiate(
          clk: Logic(),
          reset: Logic(),
          updatePorts: [update],
          lookupPorts: [lookup],
          sideReadRequests: sides,
          name: 'side_read_validation',
        );
    expect(
        () => instantiate([AssociativeIndexedSideReadRequest(indexWidth: 2)]),
        throwsArgumentError);
    expect(
        () => instantiate([
              AssociativeIndexedSideReadRequest(indexWidth: 2),
              AssociativeIndexedSideReadRequest(indexWidth: 1),
            ]),
        throwsArgumentError);
    final withoutMultiBuilder = AssociativeMemoryFunctor(
      identity: 'withoutMultiBuilder',
      capabilities: parallelAssociativeMemoryFunctor.capabilities,
      build: parallelAssociativeMemoryBuilder,
    );
    expect(() => withoutMultiBuilder.resolve(request(2)), throwsArgumentError);
    final single = withoutMultiBuilder.resolve(request(1));
    expect(
      () => single.instantiate(
        clk: Logic(),
        reset: Logic(),
        updatePorts: [update],
        lookupPorts: [lookup],
        sideReadRequest: AssociativeIndexedSideReadRequest(indexWidth: 2),
        name: 'missing_side_read_builder',
      ),
      throwsArgumentError,
    );
    expect(() => request(-1), throwsArgumentError);
  });

  test('original associative builder signature remains usable', () {
    var called = false;
    final functor = AssociativeMemoryFunctor(
      identity: 'legacyBuilder',
      capabilities: parallelAssociativeMemoryFunctor.capabilities,
      build: ({
        required clk,
        required reset,
        required updatePorts,
        required lookupPorts,
        required request,
        required contract,
        required name,
      }) {
        called = true;
        return parallelAssociativeMemoryBuilder(
          clk: clk,
          reset: reset,
          updatePorts: updatePorts,
          lookupPorts: lookupPorts,
          request: request,
          contract: contract,
          name: name,
        );
      },
    );
    final binding = functor(
      clk: Logic(),
      reset: Logic(),
      updatePorts: [
        TypedAssociativeUpdatePortInterface(Logic(width: 8), indexWidth: 2),
      ],
      lookupPorts: [
        TypedAssociativeLookupPortInterface(Logic(width: 8), indexWidth: 2),
      ],
      entryCount: 3,
      lookupLatency: 0,
      duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
      matchSelection: AssociativeMatchSelection.lowestIndex,
      resultShape: AssociativeResultShape.selectedIndex,
      lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
      updateCollisionPolicy: AssociativeUpdateCollisionPolicy.highestPortWins,
      name: 'legacy_binding',
    );
    expect(called, isTrue);
    // The released builder preserves its nominal result type.
    // ignore: deprecated_member_use_from_same_package
    expect(binding.memory, isA<legacy.ParallelAssociativeMemory>());
    expect(binding.memory!.typedSideReadResponses(Logic(width: 8)), isEmpty);
    expect(binding.memory!.typedSideReadResponse(Logic(width: 8)), isNull);
    // Exercise the published packed constructors on the legacy provider path.
    // ignore: deprecated_member_use_from_same_package
    final update = AssociativeUpdatePortInterface(keyWidth: 8, indexWidth: 2);
    // Keep the lookup on the published packed path as well.
    // ignore: deprecated_member_use_from_same_package
    final lookup = AssociativeLookupPortInterface(keyWidth: 8, indexWidth: 2);
    final legacyRequest = AssociativeMemoryRequest.fromPorts(
      updatePorts: [update],
      lookupPorts: [lookup],
      entryCount: 3,
      lookupLatency: 0,
      duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
      matchSelection: AssociativeMatchSelection.lowestIndex,
      resultShape: AssociativeResultShape.selectedIndex,
      lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
      updateCollisionPolicy: AssociativeUpdateCollisionPolicy.highestPortWins,
      requiresIndexedSideRead: true,
    );
    final legacyBinding = functor.resolve(legacyRequest);
    expect(
      legacyBinding.instantiate(
        clk: Logic(),
        reset: Logic(),
        updatePorts: [update],
        lookupPorts: [lookup],
        name: 'legacy_side_read_binding',
      ),
      // The released indexed-read builder also returns the packed type.
      // ignore: deprecated_member_use_from_same_package
      isA<legacy.ParallelAssociativeMemory>(),
    );
  });

  test('validity-only binding validates the built mask', () {
    final update =
        TypedAssociativeUpdatePortInterface(Logic(width: 8), indexWidth: 2);
    final lookup =
        TypedAssociativeLookupPortInterface(Logic(width: 8), indexWidth: 2);
    final functor = AssociativeMemoryFunctor(
      identity: 'missingMask',
      capabilities: parallelAssociativeMemoryFunctor.capabilities,
      build: ({
        required clk,
        required reset,
        required updatePorts,
        required lookupPorts,
        required request,
        required contract,
        required name,
      }) =>
          ParallelAssociativeMemory(
        clk: clk,
        reset: reset,
        updatePorts: updatePorts,
        lookupPorts: lookupPorts,
        entryCount: request.entryCount,
        contract: contract,
        name: name,
      ),
    );
    expect(
      () => functor(
        clk: Logic(),
        reset: Logic(),
        updatePorts: [update],
        lookupPorts: [lookup],
        entryCount: 3,
        lookupLatency: 0,
        duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
        matchSelection: AssociativeMatchSelection.lowestIndex,
        resultShape: AssociativeResultShape.selectedIndex,
        lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
        updateCollisionPolicy: AssociativeUpdateCollisionPolicy.highestPortWins,
        requiresValidityMask: true,
        name: 'missing_mask',
      ),
      throwsStateError,
    );
  });

  for (final selection in AssociativeMatchSelection.values) {
    test('typed structured keys use $selection and match Icarus', () async {
      final schema = _Key();
      final dut = _Harness(schema, selection);
      expect(dut.update.clone().key, isA<_Key>());
      expect(dut.lookup.clone().key, isA<_Key>());
      expect(sameRohdPayloadShape(dut.memory.input('update_key_0'), schema),
          isTrue);
      expect(sameRohdPayloadShape(dut.memory.input('lookup_key_0'), schema),
          isTrue);
      final vectors = [
        Vector({
          'clk': 0,
          'reset': 1,
          'write': 0,
          'entryValid': 1,
          'address': 2,
          'data': 0x21,
          'queryEnable': 1,
          'query': 0x21,
        }, {}),
        Vector({'clk': 1}, {'hit': 0, 'count': 0}),
        Vector({'clk': 0, 'reset': 0, 'write': 1}, {}),
        Vector({'clk': 1}, {'hit': 1, 'index': 2, 'matchBits': 4, 'count': 1}),
        Vector({'clk': 0, 'address': 0}, {}),
        Vector({
          'clk': 1
        }, {
          'hit': 1,
          'index': selection == AssociativeMatchSelection.lowestIndex ? 0 : 2,
          'matchBits': 5,
          'count': 2,
        }),
        Vector({'clk': 0, 'entryValid': 0}, {}),
        Vector({'clk': 1}, {'hit': 1, 'index': 2, 'matchBits': 4, 'count': 1}),
        Vector({'clk': 0, 'write': 0, 'queryEnable': 0},
            {'hit': 0, 'index': 0, 'matchBits': 0}),
      ];
      await dut.build();
      await SimCompare.checkFunctionalVector(dut, vectors);
      SimCompare.checkIverilogVector(dut, vectors);
    });
  }

  test('typed array keys preserve shape and codec', () async {
    final schema =
        TypedLogicArray<_Key, _KeyValue>([2], _Key.new, valueCodec: _codec);
    final dut = _Harness(schema, AssociativeMatchSelection.lowestIndex);
    expect(dut.update.key.valueCodec, same(_codec));
    expect(dut.lookup.clone().key.valueCodec, same(_codec));
    expect(
        sameRohdPayloadShape(dut.memory.input('update_key_0'), schema), isTrue);
    await dut.build();
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'write': 0,
        'entryValid': 1,
        'address': 1,
        'data': 0x1234,
        'queryEnable': 1,
        'query': 0x1234,
      }, {}),
      Vector({'clk': 1}, {'hit': 0}),
      Vector({'clk': 0, 'reset': 0, 'write': 1}, {}),
      Vector({'clk': 1}, {'hit': 1, 'index': 1, 'matchBits': 2}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  for (final schema in <Logic>[
    LogicEnum<_Phase>(_Phase.values),
    FixedPoint(integerWidth: 3, fractionWidth: 4),
    TypedLogicArray<_Key, LogicValue>([], _Key.new),
    TypedLogicArray<_Key, LogicValue>([2, 2], _Key.new,
        numUnpackedDimensions: 2),
  ]) {
    test('preserves ${schema.runtimeType} associative keys', () async {
      final dut =
          _Harness<Logic>(schema, AssociativeMatchSelection.lowestIndex);
      expect(sameRohdPayloadShape(dut.update.clone().key, schema), isTrue);
      expect(sameRohdPayloadShape(dut.lookup.clone().key, schema), isTrue);
      expect(sameRohdPayloadShape(dut.memory.input('update_key_0'), schema),
          isTrue);
      expect(sameRohdPayloadShape(dut.memory.input('lookup_key_0'), schema),
          isTrue);
      await dut.build();
    });
  }

  test('generic memory types matching and side reads by key schema', () async {
    ParallelAssociativeMemory<T> create<T extends Logic>(T key) =>
        ParallelAssociativeMemory<T>(
          clk: Logic(),
          reset: Logic(),
          updatePorts: [
            TypedAssociativeUpdatePortInterface<T>(key, indexWidth: 2)
          ],
          lookupPorts: [
            TypedAssociativeLookupPortInterface<T>(key,
                indexWidth: 2, matchEntryCount: 4)
          ],
          entryCount: 4,
          contract: _contract(),
          sideReadRequest: AssociativeIndexedSideReadRequest(indexWidth: 2),
        );
    final structured = create(_Key());
    final other = create(_OtherKey());
    expect(structured.keySchema, isA<_Key>());
    expect(structured.definitionName, isNot(other.definitionName));
    await structured.build();
    expect(structured.output('side_read_key'), isA<_Key>());
    expect(
        structured.subModules
            .whereType<AssociativeMatcherImplementation<Logic>>()
            .single
            .input('query'),
        isA<_Key>());
    final views = structured.typedSideReadResponses(structured.keySchema);
    expect(views.single.key, isA<_Key>());
  });

  test('compatibility memory keeps its flat hierarchy and packed side reads',
      () async {
    // The barrel class is the deprecated compatibility form.
    // ignore: deprecated_member_use_from_same_package
    final memory = legacy.ParallelAssociativeMemory(
      clk: Logic(),
      reset: Logic(),
      updatePorts: [TypedAssociativeUpdatePortInterface(_Key(), indexWidth: 2)],
      lookupPorts: [
        TypedAssociativeLookupPortInterface(_Key(),
            indexWidth: 2, matchEntryCount: 4)
      ],
      entryCount: 4,
      contract: _contract(),
      sideReadRequest: AssociativeIndexedSideReadRequest(indexWidth: 2),
    );
    expect(memory.definitionName,
        startsWith('ParallelAssociativeMemory_U1_Q1_E4_K8_'));
    await memory.build();
    expect(memory.output('side_read_key'), isNot(isA<LogicStructure>()));
    expect(memory.input('update_key_0'), isA<_Key>());
  });

  test('floating-point keys compare encodings rather than numeric values',
      () async {
    final dut =
        _Harness(FloatingPoint32(), AssociativeMatchSelection.lowestIndex);
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'write': 0,
        'entryValid': 1,
        'address': 0,
        'data': 0,
        'queryEnable': 1,
        'query': 0x80000000,
      }, {}),
      Vector({'clk': 1}, {'hit': 0}),
      Vector({'clk': 0, 'reset': 0, 'write': 1}, {}),
      Vector({'clk': 1}, {'hit': 0}),
      Vector({'clk': 0, 'address': 1, 'data': 0x7fc00001, 'query': 0x7fc00001},
          {}),
      Vector({'clk': 1}, {'hit': 1, 'index': 1}),
      Vector({'clk': 0, 'write': 0, 'query': 0x7fc00002}, {'hit': 0}),
    ];
    await dut.build();
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('rejects incompatible key layouts and reset timing', () {
    final update = TypedAssociativeUpdatePortInterface(_Key(), indexWidth: 2);
    final lookup =
        TypedAssociativeLookupPortInterface(_OtherKey(), indexWidth: 2);
    ParallelAssociativeMemory create(AssociativeLookupPortInterface lookup,
            AssociativeMemoryContract contract) =>
        ParallelAssociativeMemory(
          clk: Logic(),
          reset: Logic(),
          updatePorts: [update],
          lookupPorts: [lookup],
          entryCount: 3,
          contract: contract,
        );
    expect(() => create(lookup, _contract()), throwsArgumentError);
    final compatible = TypedAssociativeLookupPortInterface(_Key(),
        indexWidth: 2, matchEntryCount: 3);
    expect(
        () => create(compatible,
            _contract(resetTiming: AssociativeMemoryResetTiming.asynchronous)),
        throwsArgumentError);
  });

  for (final collision in [
    AssociativeUpdateCollisionPolicy.lowestPortWins,
    AssociativeUpdateCollisionPolicy.highestPortWins,
  ]) {
    test('$collision determines the stored key', () async {
      final dut = _CollisionHarness(collision);
      final firstWins =
          collision == AssociativeUpdateCollisionPolicy.lowestPortWins;
      final vectors = [
        Vector(
            {'clk': 0, 'reset': 1, 'write': 0, 'address': 0, 'query': 7}, {}),
        Vector({'clk': 1}, {'hit': 0}),
        Vector({'clk': 0, 'reset': 0, 'write': 1}, {}),
        Vector({'clk': 1}, {'hit': firstWins ? 1 : 0}),
        Vector({'clk': 0, 'write': 0, 'query': 8}, {'hit': firstWins ? 0 : 1}),
      ];
      await dut.build();
      await SimCompare.checkFunctionalVector(dut, vectors);
      SimCompare.checkIverilogVector(dut, vectors);
    });
  }

  test('functor resolves typed ports and rejects unsupported latency',
      () async {
    final update = TypedAssociativeUpdatePortInterface(_Key(), indexWidth: 2);
    final lookup = TypedAssociativeLookupPortInterface(_Key(), indexWidth: 2);
    final binding = parallelAssociativeMemoryFunctor(
      clk: Logic(),
      reset: Logic(),
      updatePorts: [update],
      lookupPorts: [lookup],
      entryCount: 3,
      lookupLatency: 0,
      duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
      matchSelection: AssociativeMatchSelection.lowestIndex,
      resultShape: AssociativeResultShape.selectedIndex,
      lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
      updateCollisionPolicy: AssociativeUpdateCollisionPolicy.highestPortWins,
      name: 'typed_associative',
    );
    // Accepting typed ports does not change the released functor's result type.
    // ignore: deprecated_member_use_from_same_package
    expect(binding.memory, isA<legacy.ParallelAssociativeMemory>());
    await binding.memory!.build();
    expect(
      () => parallelAssociativeMemoryFunctor(
        clk: Logic(),
        reset: Logic(),
        updatePorts: [update],
        lookupPorts: [lookup],
        entryCount: 3,
        lookupLatency: 1,
        duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
        matchSelection: AssociativeMatchSelection.lowestIndex,
        resultShape: AssociativeResultShape.selectedIndex,
        lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
        updateCollisionPolicy: AssociativeUpdateCollisionPolicy.highestPortWins,
        name: 'unsupported_associative',
      ),
      throwsArgumentError,
    );
  });
}
