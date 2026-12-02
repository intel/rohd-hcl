// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_backing_test.dart
// Tests scoped and per-component synchronous-memory backing selection.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _MemoryFunctorHarness extends Module {
  Logic get readData => output('readData');

  Logic get readValid => output('readValid');

  _MemoryFunctorHarness({
    required Logic clk,
    required Logic reset,
    required Logic writeEnable,
    required Logic writeAddress,
    required Logic writeData,
    required Logic readEnable,
    required Logic readAddress,
    required int depth,
    required SynchronousMemoryFunctor memoryFunctor,
  }) : super(
          definitionName: 'MemoryFunctorHarness'
              '_D$depth'
              '_W${writeData.width}'
              '_${memoryFunctor.identity}',
        ) {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    writeEnable = addInput('writeEnable', writeEnable);
    writeAddress =
        addInput('writeAddress', writeAddress, width: writeAddress.width);
    writeData = addInput('writeData', writeData, width: writeData.width);
    readEnable = addInput('readEnable', readEnable);
    readAddress =
        addInput('readAddress', readAddress, width: readAddress.width);

    final writePort = DataPortInterface(writeData.width, writeAddress.width);
    writePort.en <= writeEnable;
    writePort.addr <= writeAddress;
    writePort.data <= writeData;
    final readPort =
        SynchronousReadDataPortInterface(writeData.width, readAddress.width);
    readPort.en <= readEnable;
    readPort.addr <= readAddress;

    memoryFunctor(
      clk: clk,
      reset: reset,
      writePorts: [writePort],
      readPorts: [readPort],
      depth: depth,
      readLatency: 1,
      readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
      requiredResetBehavior: SynchronousMemoryResetBehavior.clearToZero,
      name: 'memory',
    );
    addOutput('readData', width: writeData.width) <= readPort.data;
    addOutput('readValid') <= readPort.valid;
  }
}

SynchronousMemoryRequest _request(
        SynchronousRamReadUnderWrite readUnderWrite) =>
    SynchronousMemoryRequest(
      dataWidth: 16,
      addrWidth: 2,
      depth: 4,
      writePortCount: 1,
      readPortCount: 1,
      maskedWritePorts: const [false],
      readLatency: 1,
      readUnderWrite: readUnderWrite,
      requiredResetBehavior: SynchronousMemoryResetBehavior.clearToZero,
    );

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('selects flop, model, and automatic backings through one policy', () {
    final flopRequest = _request(SynchronousRamReadUnderWrite.readFirst);
    final modelRequest = _request(SynchronousRamReadUnderWrite.readFirst);

    expect(
      const MemoryConfiguration(backing: MemoryBacking.flop)
          .resolve(flopRequest)
          .identity,
      'registers',
    );
    expect(
      const MemoryConfiguration(backing: MemoryBacking.model)
          .resolve(modelRequest)
          .identity,
      'sparseModel',
    );
    expect(
      MemoryConfiguration.defaultConfiguration.resolve(flopRequest).identity,
      'registers',
    );
  });

  test('model functor fulfills its clear-to-zero reset contract', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic()..put(1);
    final writeEnable = Logic()..put(0);
    final writeAddress = Logic(width: 2)..put(0);
    final writeData = Logic(width: 8)..put(0);
    final readEnable = Logic()..put(0);
    final readAddress = Logic(width: 2)..put(0);
    final dut = _MemoryFunctorHarness(
      clk: clk,
      reset: reset,
      writeEnable: writeEnable,
      writeAddress: writeAddress,
      writeData: writeData,
      readEnable: readEnable,
      readAddress: readAddress,
      depth: 4,
      memoryFunctor: synchronousMemoryModelFunctor,
    );

    await dut.build();
    final model = dut.subModules.whereType<MemoryModel>().single;
    final storage = model.storage as SparseMemoryStorage;
    final zero = LogicValue.filled(8, LogicValue.zero);

    Simulator.setMaxSimTime(200);
    unawaited(Simulator.run());

    await clk.nextPosedge;
    await clk.nextNegedge;
    reset.put(0);
    readEnable.put(1);
    readAddress.put(2);
    await clk.nextPosedge;
    await clk.nextPosedge;
    expect(dut.readValid.value, LogicValue.one);
    expect(dut.readData.value, zero);
    readEnable.put(0);

    await clk.nextNegedge;
    writeEnable.put(1);
    writeAddress.put(2);
    writeData.put(0xa5);
    await clk.nextPosedge;
    writeEnable.put(0);
    expect(storage.isEmpty, isFalse);

    await clk.nextNegedge;
    reset.put(1);
    expect(storage.isEmpty, isFalse);
    await clk.nextPosedge;
    reset.put(0);
    expect(storage.isEmpty, isTrue);

    readEnable.put(1);
    await clk.nextPosedge;
    await clk.nextPosedge;
    expect(dut.readValid.value, LogicValue.one);
    expect(dut.readData.value, zero);

    await Simulator.endSimulation();
  });

  test('read-first model returns the old word on simultaneous writes',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic()..put(0);
    final writeEnable = Logic()..put(0);
    final writeAddress = Logic(width: 2)..put(0);
    final writeData = Logic(width: 8)..put(0);
    final readEnable = Logic()..put(0);
    final readAddress = Logic(width: 2)..put(0);
    _MemoryFunctorHarness harness(SynchronousMemoryFunctor functor) =>
        _MemoryFunctorHarness(
          clk: clk,
          reset: reset,
          writeEnable: writeEnable,
          writeAddress: writeAddress,
          writeData: writeData,
          readEnable: readEnable,
          readAddress: readAddress,
          depth: 4,
          memoryFunctor: functor,
        );
    final rtl = harness(synchronousRegisterFileFunctor);
    final model = harness(synchronousMemoryModelFunctor);
    await rtl.build();
    await model.build();
    expect(model.dumpSystemVerilog(), contains('initial begin'));

    Simulator.setMaxSimTime(100);
    unawaited(Simulator.run());
    await clk.nextNegedge;
    reset.put(1);
    await clk.nextNegedge;
    reset.put(0);
    readEnable.put(1);
    writeEnable.put(1);
    writeData.put(0x5a);
    await clk.nextNegedge;
    expect(rtl.readValid.value, LogicValue.one);
    expect(model.readValid.value, rtl.readValid.value);
    expect(rtl.readData.value, LogicValue.ofInt(0, 8));
    expect(model.readData.value, rtl.readData.value);

    writeData.put(0x9b);
    await clk.nextNegedge;
    expect(rtl.readData.value, LogicValue.ofInt(0x5a, 8));
    expect(model.readData.value, rtl.readData.value);

    writeEnable.put(0);
    await clk.nextNegedge;
    expect(rtl.readData.value, LogicValue.ofInt(0x9b, 8));
    expect(model.readData.value, rtl.readData.value);
    await Simulator.endSimulation();
  });

  test('clocked collision policies sample masked writes at read latency two',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic()..put(0);
    final write = MaskedDataPortInterface<Logic>(16, 1)
      ..en.put(0)
      ..addr.put(0)
      ..data.put(0)
      ..mask.put(3);
    final reads = [
      for (var i = 0; i < 2; i++)
        SynchronousReadDataPortInterface(16, 1)
          ..en.put(1)
          ..addr.put(0)
    ];
    final models = [
      for (var i = 0; i < 2; i++)
        MemoryModel<Logic>(clk, reset, [write], [reads[i]],
            readLatency: 2,
            asyncReset: false,
            synchronousReadValidity: true,
            readBeforeWrites: i == 0,
            storage: PortableSparseMemoryStorage(
                addrWidth: 1,
                dataWidth: 16,
                missingReadValue: LogicValue.ofInt(0, 16)))
    ];
    for (final model in models) {
      await model.build();
    }

    Simulator.setMaxSimTime(100);
    unawaited(Simulator.run());
    await clk.nextNegedge;
    reset.put(1);
    await clk.nextNegedge;
    reset.put(0);
    write.en.put(1);
    write.data.put(0x5a55);
    await clk.nextNegedge;
    write.mask.put(1);
    write.data.put(0xb6);
    await clk.nextNegedge;
    expect(reads[0].data.value, LogicValue.ofInt(0, 16));
    expect(reads[1].data.value, LogicValue.ofInt(0x5a55, 16));
    write.en.put(0);
    await clk.nextNegedge;
    expect(reads[0].data.value, LogicValue.ofInt(0x5a55, 16));
    expect(reads[1].data.value, LogicValue.ofInt(0x5ab6, 16));
    await Simulator.endSimulation();
  });

  test('component override takes precedence over scoped default', () {
    final flopRequest = _request(SynchronousRamReadUnderWrite.readFirst);
    final modelRequest = _request(SynchronousRamReadUnderWrite.readFirst);

    MemoryConfigurationScope.run(
      const MemoryConfiguration(backing: MemoryBacking.model),
      () {
        expect(MemoryConfigurationScope.current.backing, MemoryBacking.model);
        expect(
          resolveMemoryConfiguration(
            const MemoryConfiguration(backing: MemoryBacking.flop),
          ).resolve(flopRequest).identity,
          'registers',
        );
        expect(resolveMemoryConfiguration().resolve(modelRequest).identity,
            'sparseModel');
      },
    );

    expect(MemoryConfigurationScope.current.backing, MemoryBacking.automatic);
  });

  test('combinational-read storage follows flop and model scopes only', () {
    const model = MemoryConfiguration(backing: MemoryBacking.model);
    const sram = MemoryConfiguration(
        backing: MemoryBacking.sram,
        sramFunctor: synchronousRegisterFileFunctor);
    expect(resolveRegisterFileImplementation(), isNull);
    expect(
        MemoryConfigurationScope.run(model, resolveRegisterFileImplementation),
        registerFileModelFunctor);
    expect(
        MemoryConfigurationScope.run(
            const MemoryConfiguration(backing: MemoryBacking.flop),
            resolveRegisterFileImplementation),
        flopRegisterFileFunctor);
    expect(
        MemoryConfigurationScope.run(sram, resolveRegisterFileImplementation),
        isNull,
        reason: 'an SRAM scope keeps built-in combinational-read storage');
    expect(
        MemoryConfigurationScope.run(
            model,
            () => resolveRegisterFileImplementation(
                configuration:
                    const MemoryConfiguration(backing: MemoryBacking.flop))),
        flopRegisterFileFunctor,
        reason: 'an explicit configuration wins over the scope');

    Iterable<Module> descendants(Module module) =>
        [module, ...module.subModules.expand(descendants)];
    Future<bool> usesModel(Module Function() create) async {
      final module = MemoryConfigurationScope.run(model, create);
      await module.build();
      return descendants(module).whereType<MemoryModel>().isNotEmpty;
    }

    return Future.wait([
      usesModel(() => Fifo(Logic(), Logic(),
          writeEnable: Logic(),
          writeData: Logic(width: 4),
          readEnable: Logic(),
          depth: 3)),
      usesModel(() => SerializedCache<Logic, Logic, Logic, Logic>(
            clk: Logic(),
            reset: Logic(),
            ports: [
              CacheTransactionPort(
                addressWidth: 4,
                tokenWidth: 1,
                dataSchema: Logic(width: 4),
                writeMaskWidth: 1,
                lineMetadataSchema: Logic(width: 2),
                contextSchema: Logic(),
                resultSchema: Logic(),
              )
            ],
            setCount: 2,
            waysPerSet: 2,
            dataMemory: inferredSramArray<Logic>(),
          )),
      usesModel(() => Cache<Logic>(
            clk: Logic(),
            reset: Logic(),
            lookup:
                CacheLookupPort(addressWidth: 4, dataSchema: Logic(width: 8)),
            fill: CacheFillPort(addressWidth: 4, dataSchema: Logic(width: 8)),
            setCount: 2,
            waysPerSet: 2,
          )),
    ]).then((results) => expect(results, everyElement(isTrue)));
  });

  test('includes technology and banking topology in configuration identity',
      () {
    const configuration = MemoryConfiguration(
      backing: MemoryBacking.sram,
      sramFunctor: synchronousRegisterFileFunctor,
      binding: MemoryBindingIdentity(
        technology: 'macro_1r1w',
        bankCount: 4,
        bankingPolicy: MemoryBankingPolicy.contiguous,
      ),
    );

    expect(
      configuration.configurationIdentity,
      'registers;macro_1r1w;banks=4;mapping=contiguous',
    );
  });

  test('memory model snapshots and restores through a logical image', () {
    final writes = [DataPortInterface(8, 2)];
    final memory = MemoryModel<Logic>(Logic(), Logic(), writes, []);
    final address = LogicValue.ofInt(2, 2);
    final data = LogicValue.ofInt(0xa5, 8);

    memory.storage.setData(address, data);
    final completion = memory.stateTransactions.transact(
      StateTransactionRequest<MemoryModelImage>.snapshot(
        transactionId: 7,
      ),
    );
    final image = completion.image;
    expect(image, isNotNull);

    memory.storage.reset();
    memory.stateTransactions.transact(
      StateTransactionRequest.restore(
        transactionId: 8,
        image: image!,
      ),
    );

    expect(memory.storage.getData(address), data);
    expect(image.storage.entries, {BigInt.two: data});
  });

  test('clocked memory images reject a different collision order', () {
    MemoryModel<Logic> model({required bool readBeforeWrites}) =>
        MemoryModel<Logic>(
          Logic(),
          Logic(),
          [DataPortInterface<Logic>(8, 2)],
          [DataPortInterface<Logic>(8, 2)],
          readBeforeWrites: readBeforeWrites,
        );
    final image = model(readBeforeWrites: true).snapshot();
    expect(() => model(readBeforeWrites: false).restore(image),
        throwsArgumentError);
  });

  test('direct model builder rejects unsupported collision policy', () {
    expect(
        () => synchronousMemoryModelBuilder(
              clk: Logic(),
              reset: Logic(),
              writePorts: [DataPortInterface<Logic>(8, 1)],
              readPorts: [SynchronousReadDataPortInterface(8, 1)],
              depth: 2,
              readLatency: 1,
              writeLatency: 0,
              readUnderWrite: SynchronousRamReadUnderWrite.noChange,
              name: 'memory',
            ),
        throwsArgumentError);
  });
}
