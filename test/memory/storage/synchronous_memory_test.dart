// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synchronous_memory_test.dart
// Tests synchronous request/response memory behavior.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('built-in implementation exposes an immutable resolved contract', () {
    final binding = synchronousRegisterFileFunctor.resolve(
        SynchronousMemoryRequest(
            dataWidth: 16,
            addrWidth: 2,
            entryCount: 4,
            writePortCount: 2,
            readPortCount: 3,
            maskedWritePorts: const [true, false],
            readLatency: 2,
            readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
            requiredResetBehavior: SynchronousMemoryResetBehavior.clearToZero));

    expect(binding.identity, 'registers');
    expect(binding.contract.readLatency, 2);
    expect(binding.contract.writeLatency, 0);
    expect(binding.contract.readUnderWrite,
        SynchronousRamReadUnderWrite.readFirst);
    expect(binding.contract.resetBehavior,
        SynchronousMemoryResetBehavior.clearToZero);
    expect(binding.contract.implementationKind,
        SynchronousMemoryImplementationKind.synthesizable);
    expect(synchronousRegisterFileFunctor.capabilities.supportsMaskedWrites,
        isTrue);
  });

  test('runtime capability declarations copy collision policies', () {
    final policies = <SynchronousRamReadUnderWrite>{
      SynchronousRamReadUnderWrite.readFirst
    };
    final capabilities = SynchronousMemoryCapabilities(
        supportsMaskedWrites: false,
        supportedReadUnderWrite: policies,
        resetBehavior: SynchronousMemoryResetBehavior.none,
        implementationKind: SynchronousMemoryImplementationKind.external);
    policies.clear();

    expect(capabilities.supportedReadUnderWrite,
        {SynchronousRamReadUnderWrite.readFirst});
    expect(
        () => capabilities.supportedReadUnderWrite
            .add(SynchronousRamReadUnderWrite.writeFirst),
        throwsUnsupportedError);
  });

  test('external implementation rejects unsupported contracts before build',
      () {
    final implementation = externalSynchronousRamFunctor(
        definitionName: 'target_sram_1r1w',
        minimumEntryCount: 4,
        maximumEntryCount: 64,
        maximumReadLatency: 2,
        supportedReadUnderWrite: const {
          SynchronousRamReadUnderWrite.readFirst
        });
    SynchronousMemoryRequest request(
            {int readPortCount = 1,
            SynchronousRamReadUnderWrite readUnderWrite =
                SynchronousRamReadUnderWrite.readFirst,
            SynchronousMemoryResetBehavior requiredResetBehavior =
                SynchronousMemoryResetBehavior.none}) =>
        SynchronousMemoryRequest(
            dataWidth: 32,
            addrWidth: 4,
            entryCount: 16,
            writePortCount: 1,
            readPortCount: readPortCount,
            maskedWritePorts: const [false],
            readLatency: 1,
            readUnderWrite: readUnderWrite,
            requiredResetBehavior: requiredResetBehavior);

    expect(implementation.resolve(request()).contract.implementationKind,
        SynchronousMemoryImplementationKind.external);
    expect(() => implementation.resolve(request(readPortCount: 2)),
        throwsArgumentError);
    expect(
        () => implementation.resolve(
            request(readUnderWrite: SynchronousRamReadUnderWrite.writeFirst)),
        throwsArgumentError);
    expect(
        () => implementation.resolve(request(
            requiredResetBehavior: SynchronousMemoryResetBehavior.clearToZero)),
        throwsArgumentError);
  });

  test('resolved effective latency is available before instantiation', () {
    var observedReadLatency = -1;
    final implementation = SynchronousMemoryFunctor(
        identity: 'fixedTwoCycle',
        capabilities: SynchronousMemoryCapabilities(
            supportsMaskedWrites: false,
            maximumReadLatency: 2,
            supportedReadUnderWrite: const {
              SynchronousRamReadUnderWrite.readFirst
            },
            resetBehavior: SynchronousMemoryResetBehavior.none,
            implementationKind:
                SynchronousMemoryImplementationKind.synthesizable),
        resolve: (request) => SynchronousMemoryContract(
            readLatency: 2,
            writeLatency: 0,
            readUnderWrite: request.readUnderWrite,
            resetBehavior: SynchronousMemoryResetBehavior.none,
            implementationKind:
                SynchronousMemoryImplementationKind.synthesizable),
        build: (
            {required clk,
            required reset,
            required writePorts,
            required readPorts,
            required entryCount,
            required readLatency,
            required writeLatency,
            required readUnderWrite,
            required name}) {
          observedReadLatency = readLatency;
        });
    final request = SynchronousMemoryRequest(
        dataWidth: 8,
        addrWidth: 2,
        entryCount: 4,
        writePortCount: 1,
        readPortCount: 1,
        maskedWritePorts: const [false],
        readLatency: 1,
        readUnderWrite: SynchronousRamReadUnderWrite.readFirst);
    final binding = implementation.resolve(request);

    expect(binding.contract.readLatency, 2);
    binding.instantiate(
        clk: Logic(),
        reset: Logic(),
        writePorts: [DataPortInterface(8, 2)],
        readPorts: [SynchronousReadDataPortInterface(8, 2)],
        name: 'resolved_memory');
    expect(observedReadLatency, 2);
    expect(
        () => implementation(
            clk: Logic(),
            reset: Logic(),
            writePorts: [DataPortInterface(8, 2)],
            readPorts: [SynchronousReadDataPortInterface(8, 2)],
            entryCount: 4,
            readLatency: 1,
            readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
            name: 'unresolved_memory'),
        throwsStateError);
  });

  test('flop-backed synchronous memory returns a valid response', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final write = DataPortInterface(16, 2)..en.put(0);
    final read = SynchronousReadDataPortInterface(16, 2)..en.put(0);
    final memory = SynchronousRegisterFile(
      clk,
      reset,
      [write],
      [read],
      entryCount: 4,
    );
    await memory.build();
    unawaited(Simulator.run());

    reset.put(1);
    await clk.nextPosedge;
    reset.put(0);

    write
      ..en.put(1)
      ..addr.put(2)
      ..data.put(0xbeef);
    await clk.nextPosedge;
    write.en.put(0);

    read
      ..en.put(1)
      ..addr.put(2);
    expect(read.valid.value.toInt(), 0);
    await clk.nextPosedge;
    expect(read.valid.value.toInt(), 1);
    expect(read.data.value.toInt(), 0xbeef);

    read.en.put(0);
    await clk.nextPosedge;
    expect(read.valid.value.toInt(), 0);

    await Simulator.endSimulation();
  });

  test('sparse behavioral model returns a valid response', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic()..put(0);
    final write = DataPortInterface(16, 2)..en.put(0);
    final read = SynchronousReadDataPortInterface(16, 2)..en.put(0);
    final memory = MemoryModel(
      clk,
      reset,
      [write],
      [read],
      synchronousEntryCount: 4,
      asyncReset: false,
      synchronousReadValidity: true,
    );
    await memory.build();
    unawaited(Simulator.run());

    await clk.nextNegedge;
    write
      ..en.put(1)
      ..addr.put(1)
      ..data.put(0xcafe);
    await clk.nextPosedge;
    write.en.put(0);

    await clk.nextNegedge;
    read
      ..en.put(1)
      ..addr.put(1);
    await clk.nextPosedge;
    await clk.nextPosedge;
    expect(read.valid.value.toInt(), 1);
    expect(read.data.value.toInt(), 0xcafe);

    await Simulator.endSimulation();
  });

  test('sparse behavioral model returns pre-write data for read-first RAMs',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic()..put(0);
    final write = DataPortInterface(16, 2)..en.put(0);
    final read = SynchronousReadDataPortInterface(16, 2)..en.put(0);
    final memory = MemoryModel(
      clk,
      reset,
      [write],
      [read],
      synchronousEntryCount: 4,
      asyncReset: false,
      synchronousReadValidity: true,
      readBeforeWrites: true,
    );
    memory.storage.setData(
      LogicValue.ofInt(1, 2),
      LogicValue.ofInt(0xcafe, 16),
    );

    await memory.build();
    unawaited(Simulator.run());

    await clk.nextNegedge;
    write
      ..en.put(1)
      ..addr.put(1)
      ..data.put(0xbeef);
    read
      ..en.put(1)
      ..addr.put(1);
    await clk.nextPosedge;
    write.en.put(0);
    read.en.put(0);
    await clk.nextNegedge;

    expect(read.valid.value.toInt(), 1);
    expect(read.data.value.toInt(), 0xcafe);
    expect(memory.storage.getData(LogicValue.ofInt(1, 2))!.toInt(), 0xbeef);

    await Simulator.endSimulation();
  });
}
