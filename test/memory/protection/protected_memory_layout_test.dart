// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// protected_memory_layout_test.dart
// Tests for Protected Memory Layout.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('protected state images keep logical payload separate from metadata',
      () {
    final image = ProtectedMemoryStateImage<int, String>(
      payload: AddressedMemoryImage(
        depth: 4,
        dataWidth: 8,
        entries: const {1: 0xa5},
      ),
      correctionMetadata: const {1: 'corrected'},
    );

    expect(image.payload.entries, {1: 0xa5});
    expect(image.correctionMetadata, {1: 'corrected'});
    expect(
      () => ProtectedMemoryStateImage<int, String>(
        payload: AddressedMemoryImage(
          depth: 4,
          dataWidth: 8,
          entries: const {1: 0xa5},
        ),
        correctionMetadata: const {4: 'invalid'},
      ),
      throwsArgumentError,
    );
  });

  test('registers and restores a protected logical state image', () {
    final image = ProtectedMemoryStateImage<int, String>(
      payload: AddressedMemoryImage(
        depth: 4,
        dataWidth: 8,
        entries: const {1: 0xa5},
      ),
      correctionMetadata: const {1: 'corrected'},
    );
    final endpoint = _ProtectedImageEndpoint(image);
    final participant = ProtectedMemoryStateSnapshotParticipant<int, String>(
      path: 'system.protected',
      endpoint: endpoint,
      configurationIdentity: 'macro_1r1w;banks=2',
    );
    final registry = StateSnapshotRegistry()..register(participant);
    final snapshot = StateSnapshotCoordinator(registry).snapshot();

    registry.restore(snapshot);

    expect(endpoint.restored?.payload.entries, image.payload.entries);
    expect(
      endpoint.restored?.correctionMetadata,
      image.correctionMetadata,
    );
  });

  final laneCodec = ProtectionCodec<Logic, Logic>(
    identity: 'lane',
    logicalWidth: 8,
    protectedWidth: 9,
    encode: (input) => Logic(width: 9)..gets(input.zeroExtend(9)),
    decode: (input) => Logic(width: 8)..gets(input.slice(7, 0)),
  );

  test('computes logical and protected packed widths', () {
    final layout = ProtectedMemoryLayout(
      laneCodec: laneCodec,
      laneCount: 4,
      partialWritePolicy: ProtectedPartialWritePolicy.independentLanes,
    );

    expect(layout.logicalWidth, 32);
    expect(layout.protectedWidth, 36);
    expect(layout.acceptsMask(Logic(width: 4)), isTrue);
    expect(layout.acceptsMask(Logic(width: 8)), isFalse);
    expect(layout.encodeWord(Logic(width: 32)).width, 36);
    expect(layout.decodeWord(Logic(width: 36)).width, 32);
  });

  test('rejects invalid lane masks', () {
    final layout = ProtectedMemoryLayout(
      laneCodec: laneCodec,
      laneCount: 4,
      partialWritePolicy: ProtectedPartialWritePolicy.independentLanes,
    );

    expect(() => layout.validateMask(Logic(width: 8)),
        throwsA(isA<RohdHclException>()));
  });

  test('rejects independent protection for one lane', () {
    expect(
      () => ProtectedMemoryLayout(
        laneCodec: laneCodec,
        laneCount: 1,
        partialWritePolicy: ProtectedPartialWritePolicy.independentLanes,
      ),
      throwsA(isA<RohdHclException>()),
    );
  });

  test('instantiates a generic protected synchronous memory', () async {
    final identity = ProtectionCodec<Logic, Logic>(
      identity: 'identity',
      logicalWidth: 8,
      protectedWidth: 8,
      encode: (input) => input,
      decode: (input) => input,
    );
    final layout = ProtectedMemoryLayout(
      laneCodec: identity,
      laneCount: 4,
      partialWritePolicy: ProtectedPartialWritePolicy.independentLanes,
    );
    final write = MaskedDataPortInterface(32, 2);
    final read = SynchronousReadDataPortInterface(32, 2);
    final memory = ProtectedSynchronousMemory(
      clk: Logic(),
      reset: Logic(),
      writePorts: [write],
      readPorts: [read],
      entryCount: 4,
      layout: layout,
      memoryConfiguration:
          const MemoryConfiguration(backing: MemoryBacking.flop),
    );
    await memory.build();
    expect(memory.memoryBinding.contract.readLatency, 1);
  });

  test('requires a ready/valid request for read-modify-write', () {
    final identity = ProtectionCodec<Logic, Logic>(
      identity: 'identity',
      logicalWidth: 8,
      protectedWidth: 8,
      encode: (input) => input,
      decode: (input) => input,
    );
    final layout = ProtectedMemoryLayout(
      laneCodec: identity,
      laneCount: 4,
      partialWritePolicy: ProtectedPartialWritePolicy.readModifyWrite,
    );

    expect(
      () => ProtectedSynchronousMemory(
        clk: Logic(),
        reset: Logic(),
        writePorts: [MaskedDataPortInterface(32, 2)],
        readPorts: [SynchronousReadDataPortInterface(32, 2)],
        entryCount: 4,
        layout: layout,
        memoryFunctor: synchronousRegisterFileFunctor,
      ),
      throwsArgumentError,
    );
  });

  test('sequences a protected read-modify-write request', () async {
    final identity = ProtectionCodec<Logic, Logic>(
      identity: 'identity',
      logicalWidth: 8,
      protectedWidth: 8,
      encode: (input) => input,
      decode: (input) => input,
    );
    final layout = ProtectedMemoryLayout(
      laneCodec: identity,
      laneCount: 4,
      partialWritePolicy: ProtectedPartialWritePolicy.readModifyWrite,
    );
    final request = ReadyValidInterface(
      ProtectedMemoryWriteRequest(dataWidth: 32, addrWidth: 2, laneCount: 4),
    );
    final memory = ProtectedSynchronousMemory(
      clk: Logic(),
      reset: Logic(),
      writePorts: const [],
      readPorts: const [],
      entryCount: 4,
      layout: layout,
      memoryConfiguration:
          const MemoryConfiguration(backing: MemoryBacking.flop),
      rmwWriteRequests: [request],
    );

    await memory.build();
    expect(memory.memoryBinding.contract.readLatency, 1);
    expect(memory.memoryBinding.contract.implementationKind,
        SynchronousMemoryImplementationKind.synthesizable);
  });

  test('merges selected lanes through the protected memory wrapper', () async {
    final identity = ProtectionCodec<Logic, Logic>(
      identity: 'identity',
      logicalWidth: 8,
      protectedWidth: 8,
      encode: (input) => input,
      decode: (input) => input,
    );
    final layout = ProtectedMemoryLayout(
      laneCodec: identity,
      laneCount: 4,
      partialWritePolicy: ProtectedPartialWritePolicy.readModifyWrite,
    );
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final request = ReadyValidInterface(
      ProtectedMemoryWriteRequest.typed(_Word(), addrWidth: 2, laneCount: 4),
    );
    final read = ProtectedSynchronousReadDataPortInterface.typed(_Word(), 2)
      ..en.put(0)
      ..addr.put(0);
    final memory = ProtectedSynchronousMemory(
      clk: clk,
      reset: reset,
      writePorts: const [],
      readPorts: [read],
      entryCount: 4,
      layout: layout,
      memoryConfiguration:
          const MemoryConfiguration(backing: MemoryBacking.flop),
      rmwWriteRequests: [request],
    );

    await memory.build();
    unawaited(Simulator.run());
    reset.inject(1);
    request.valid.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    await clk.nextPosedge;

    request.data.addr.inject(0);
    request.data.data.inject(0x44332211);
    request.data.laneMask.inject(0xf);
    request.valid.inject(1);
    await clk.nextPosedge;
    request.valid.inject(0);
    expect(request.ready.value, LogicValue.zero,
        reason: 'the controller must hold ownership through read and write');
    await clk.nextPosedge;
    await clk.nextPosedge;
    await clk.nextPosedge;

    request.data.data.inject(0xaabbccdd);
    request.data.laneMask.inject(0x5);
    request.valid.inject(1);
    await clk.nextPosedge;
    request.valid.inject(0);
    await clk.nextPosedge;
    await clk.nextPosedge;
    await clk.nextPosedge;

    read.en.inject(1);
    read.addr.inject(0);
    await clk.nextPosedge;
    await clk.nextPosedge;
    expect(read.data.value.toInt(), 0x44bb22dd);
    expect(request.ready.value, LogicValue.one,
        reason: 'the request boundary reopens after the protected write');

    await Simulator.endSimulation();
  });

  test('rejects incompatible typed memory words even with a packed port', () {
    final read = ProtectedSynchronousReadDataPortInterface.typed(_Word(), 2);
    final unrelated = LogicStructure([Logic(name: 'bits', width: 32)]);
    expect(
      () => ProtectedSynchronousMemory(
        clk: Logic(),
        reset: Logic(),
        writePorts: [
          DataPortInterface<Logic>(32, 2),
          DataPortInterface.typed(unrelated, 2),
        ],
        readPorts: [read],
        layout: ProtectedMemoryLayout(
          laneCodec: hammingProtectionCodec(32),
          laneCount: 1,
          partialWritePolicy: ProtectedPartialWritePolicy.none,
        ),
        entryCount: 4,
      ),
      throwsArgumentError,
    );
  });
}

class _Word extends LogicStructure {
  _Word({String name = 'word'})
      : super([Logic(name: 'low', width: 16), Logic(name: 'high', width: 16)],
            name: name);

  @override
  _Word clone({String? name}) => _Word(name: name ?? this.name);
}

class _ProtectedImageEndpoint
    implements
        StateTransactionEndpoint<ProtectedMemoryStateImage<int, String>> {
  final ProtectedMemoryStateImage<int, String> image;
  ProtectedMemoryStateImage<int, String>? restored;

  _ProtectedImageEndpoint(this.image);

  @override
  StateTransactionCapabilities get capabilities =>
      StateTransactionCapabilities.software;

  @override
  StateTransactionCompletion<ProtectedMemoryStateImage<int, String>> transact(
    StateTransactionRequest<ProtectedMemoryStateImage<int, String>> request, {
    bool quiescent = false,
  }) {
    if (request.operation == StateTransactionOperation.restore) {
      restored = request.image;
      return StateTransactionCompletion.restore(
        transactionId: request.transactionId,
      );
    }
    return StateTransactionCompletion.snapshot(
      transactionId: request.transactionId,
      image: image,
    );
  }
}
