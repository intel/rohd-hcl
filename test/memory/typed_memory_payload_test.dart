// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// typed_memory_payload_test.dart
// Tests declared payload schemas through synchronous memories and adapters.
//
// 2026 November 30
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Word extends LogicStructure {
  Logic get low => elements[0];
  Logic get high => elements[1];

  _Word({String name = 'word'})
      : super([Logic(name: 'low', width: 4), Logic(name: 'high', width: 4)],
            name: name);

  @override
  _Word clone({String? name}) => _Word(name: name ?? this.name);
}

/// Same width as [_Word] with a different declared layout.
class _OtherWord extends LogicStructure {
  _OtherWord({String name = 'other'})
      : super([Logic(name: 'tag', width: 2), Logic(name: 'body', width: 6)],
            name: name);

  @override
  _OtherWord clone({String? name}) => _OtherWord(name: name ?? this.name);
}

/// A schema whose readable identity exceeds the definition-name budget.
class _LongWord extends LogicStructure {
  _LongWord({String name = 'long_word'})
      : super([
          for (var field = 0; field < 6; field++)
            Logic(name: 'descriptively_named_field_$field', width: 2),
        ], name: name);

  @override
  _LongWord clone({String? name}) => _LongWord(name: name ?? this.name);
}

Future<void> _cycle(Logic clk) async {
  await Simulator.tick();
  clk.inject(1);
  await Simulator.tick();
  clk.inject(0);
  await Simulator.tick();
}

Future<void> _roundTrip(
    SynchronousMemory<_Word> Function(
      Logic clk,
      Logic reset,
      DataPortInterface<_Word> write,
      SynchronousReadDataPortInterface<_Word> read,
    ) build) async {
  final clk = Logic()..put(0);
  final reset = Logic()..put(1);
  final write = DataPortInterface<_Word>.typed(_Word(), 2);
  final read = SynchronousReadDataPortInterface<_Word>.typed(_Word(), 2);
  final memory = build(clk, reset, write, read);
  await memory.build();

  expect(read.data, isA<_Word>());

  unawaited(Simulator.run());
  write.en.put(0);
  read.en.put(0);
  await _cycle(clk);
  reset.put(0);
  write.en.put(1);
  write.addr.put(2);
  write.data.low.put(0x5);
  write.data.high.put(0xa);
  await _cycle(clk);
  write.en.put(0);
  read.en.put(1);
  read.addr.put(2);
  await _cycle(clk);
  expect(read.valid.value.toBool(), isTrue);
  expect(read.data.low.value.toInt(), 0x5);
  expect(read.data.high.value.toInt(), 0xa);
  await Simulator.endSimulation();
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  group('typed words round-trip through', () {
    test('a synchronous register file', () async {
      await _roundTrip((clk, reset, write, read) =>
          SynchronousRegisterFile<_Word>(clk, reset, [write], [read],
              entryCount: 4));
    });

    test('a banked synchronous memory', () async {
      await _roundTrip((clk, reset, write, read) =>
          BankedSynchronousMemory<_Word>(clk, reset, [write], [read],
              entryCount: 4, bankCount: 2));
    });

    test('a circular window over a multi-port backing', () async {
      await _roundTrip((clk, reset, write, read) =>
          CircularWindowPayloadMemory<_Word>(clk, reset, [write], [read],
              capacity: 4,
              bankCount: 2,
              multiPortMemoryFunctor: multiPortSynchronousMemoryFunctor));
    });
  });

  test('multi-port and dual-port memories keep their declared word', () async {
    final multi = MultiPortSynchronousMemory<_Word>(
      clk: Logic(),
      reset: Logic(),
      writePorts: [DataPortInterface<_Word>.typed(_Word(), 2)],
      readPorts: [SynchronousReadDataPortInterface<_Word>.typed(_Word(), 2)],
      entryCount: 4,
    );
    await multi.build();
    expect(multi.readPorts.single.data, isA<_Word>());
    expect(multi.dataWidth, 8);
    expect(multi.addrWidth, 2);

    final dual = TrueDualPortSynchronousMemory<_Word>(
      clk: Logic(),
      reset: Logic(),
      ports: [
        for (var port = 0; port < 2; port++)
          TrueDualPortMemoryPort<_Word>.typed(_Word(), 2),
      ],
      entryCount: 4,
    );
    await dual.build();
    expect(dual.ports.first.readData, isA<_Word>());
    expect(dual.ports.first.writeData, isA<_Word>());
  });

  test('a packed port bridges a declared word', () {
    expect(
        () => MultiPortSynchronousMemory<Logic>(
              clk: Logic(),
              reset: Logic(),
              writePorts: [DataPortInterface<_Word>.typed(_Word(), 2)],
              readPorts: [SynchronousReadDataPortInterface(8, 2)],
              entryCount: 4,
            ),
        returnsNormally);
  });

  group('rejects incompatible same-width schemas in', () {
    test('multi-port memories', () {
      expect(
          () => MultiPortSynchronousMemory<Logic>(
                clk: Logic(),
                reset: Logic(),
                writePorts: [DataPortInterface<_Word>.typed(_Word(), 2)],
                readPorts: [
                  SynchronousReadDataPortInterface<_OtherWord>.typed(
                      _OtherWord(), 2),
                ],
                entryCount: 4,
              ),
          throwsArgumentError);
    });

    test('true dual-port memories', () {
      expect(
          () => TrueDualPortSynchronousMemory<Logic>(
                clk: Logic(),
                reset: Logic(),
                ports: [
                  TrueDualPortMemoryPort<_Word>.typed(_Word(), 2),
                  TrueDualPortMemoryPort<_OtherWord>.typed(_OtherWord(), 2),
                ],
                entryCount: 4,
              ),
          throwsArgumentError);
    });

    test('read-only memories', () {
      expect(
          () => SynchronousReadOnlyMemory<Logic>(
                clk: Logic(),
                reset: Logic(),
                readPorts: [
                  SynchronousReadDataPortInterface<_Word>.typed(_Word(), 2),
                  SynchronousReadDataPortInterface<_OtherWord>.typed(
                      _OtherWord(), 2),
                ],
                entryCount: 4,
                initialWords: const [],
              ),
          throwsArgumentError);
    });

    test('write bypasses', () {
      expect(
          () => IndexedMemoryWriteBypass<Logic>(
                readAddress: Logic(width: 2),
                backingData: _Word(),
                backingValid: Logic(),
                pendingWrites: [
                  MemoryWriteRequest<_OtherWord>.typed(_OtherWord(),
                      addrWidth: 2),
                ],
                pendingValidMask: Logic(),
              ),
          throwsArgumentError);
    });

    test('memory port arbiters', () {
      expect(
          () => ReadyValidMemoryPortArbiter<Logic>(
                clk: Logic(),
                reset: Logic(),
                readRequests: [ReadyValidInterface(Logic(width: 2))],
                readResponses: [ReadyValidInterface(_Word())],
                writeRequests: [
                  ReadyValidInterface(MemoryWriteRequest<_OtherWord>.typed(
                      _OtherWord(),
                      addrWidth: 2)),
                ],
                depth: 4,
                maximumOutstandingReads: 1,
              ),
          throwsArgumentError);
    });

    test('scan associative memory keys', () {
      expect(
          () => SramScanAssociativeMemory<Logic>(
                clk: Logic(),
                reset: Logic(),
                update: Logic(),
                updateRequest: AssociativeUpdateRequest<_OtherWord>.typed(
                    _OtherWord(),
                    indexWidth: 2),
                lookup: Logic(),
                lookupRequest: AssociativeLookupRequest<_Word>.typed(_Word()),
                consumeResponse: StaticOrRuntimeParameter.runtime(Logic(),
                    name: 'consumeResponse'),
                entryCount: 4,
                readLatency: 1,
              ),
          throwsArgumentError);
    });
  });

  test('typed adapters preserve schemas with bounded definition names',
      () async {
    final arbiter = ReadyValidMemoryPortArbiter<_Word>(
      clk: Logic(),
      reset: Logic(),
      readRequests: [
        for (var client = 0; client < 2; client++)
          ReadyValidInterface(Logic(width: 2)),
      ],
      readResponses: [
        for (var client = 0; client < 2; client++) ReadyValidInterface(_Word()),
      ],
      writeRequests: [
        ReadyValidInterface(
            MemoryWriteRequest<_Word>.typed(_Word(), addrWidth: 2)),
      ],
      depth: 4,
      maximumOutstandingReads: 2,
    );
    await arbiter.build();
    expect(arbiter.core.responseData.first, isA<_Word>());
    expect(arbiter.dataWidth, 8);
    expect(arbiter.addrWidth, 2);

    final bypass = IndexedMemoryWriteBypass<_Word>(
      readAddress: Logic(width: 2),
      backingData: _Word(),
      backingValid: Logic(),
      pendingWrites: [
        MemoryWriteRequest<_Word>.typed(_Word(), addrWidth: 2),
      ],
      pendingValidMask: Logic(),
    );
    await bypass.build();
    expect(bypass.data, isA<_Word>());

    final taps =
        TappedDelayLine<_Word>(_Word(), clk: Logic(), tapDelays: const [0, 2]);
    await taps.build();
    expect(taps.tap(2), isA<_Word>());

    final longTaps = TappedDelayLine<_LongWord>(_LongWord(),
        clk: Logic(), tapDelays: const [0, 2]);
    expect(taps.definitionName.length, lessThanOrEqualTo(80));
    expect(taps.definitionName, isNot(contains('_H')));
    expect(longTaps.definitionName,
        matches(r'^TappedDelayLine_H[0-9a-f]{64}_T0_2$'));

    final packedArbiter = ReadyValidMemoryPortArbiter(
      clk: Logic(),
      reset: Logic(),
      readRequests: [
        for (var client = 0; client < 2; client++)
          ReadyValidInterface(Logic(width: 2)),
      ],
      readResponses: [
        for (var client = 0; client < 2; client++)
          ReadyValidInterface(Logic(width: 8)),
      ],
      writeRequests: [
        ReadyValidInterface(MemoryWriteRequest(dataWidth: 8, addrWidth: 2)),
      ],
      depth: 4,
      maximumOutstandingReads: 2,
    );
    expect(packedArbiter.definitionName, isNot(arbiter.definitionName));
    expect(
        packedArbiter.core.definitionName, isNot(arbiter.core.definitionName));
  });
}
