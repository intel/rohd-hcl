// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// csr_software_model_test.dart
// Tests for CSR software models.
//
// 2026 October 16
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

CsrTopConfig csrSoftwareTestConfig({bool asyncReset = false}) => CsrTopConfig(
      name: 'software_test',
      blockSize: 64,
      asyncReset: asyncReset,
      blocks: [
        CsrBlockConfig(name: 'control', baseAddr: 0, registers: [
          CsrInstanceConfig(
            arch:
                CsrConfig(name: 'mixed', access: CsrAccess.readWrite, fields: [
              CsrFieldConfig(
                  start: 0,
                  width: 4,
                  name: 'rw',
                  access: CsrFieldAccess.readWrite),
              CsrFieldConfig(
                  start: 4,
                  width: 4,
                  name: 'wo',
                  access: CsrFieldAccess.writeOnly),
              CsrFieldConfig(
                  start: 8,
                  width: 4,
                  name: 'clear',
                  access: CsrFieldAccess.writeOnesClear),
              CsrFieldConfig(
                  start: 12,
                  width: 2,
                  name: 'legal',
                  access: CsrFieldAccess.readWriteLegal,
                  legalValues: const [0, 1]),
            ]),
            addr: 0,
            width: 16,
            resetValue: 0x0fa0,
          ),
          CsrInstanceConfig(
              arch: CsrConfig(
                  name: 'plain', access: CsrAccess.readWrite, fields: const []),
              addr: 4,
              width: 16,
              resetValue: 0x1234),
          CsrInstanceConfig(
              arch: CsrConfig(
                  name: 'wide', access: CsrAccess.readWrite, fields: const []),
              addr: 8,
              width: 32,
              resetValue: 0x12345678),
          CsrInstanceConfig(
              arch: CsrConfig(
                  name: 'ro', access: CsrAccess.readOnly, fields: const []),
              addr: 16,
              width: 16,
              resetValue: 0xabcd),
          CsrInstanceConfig(
              arch: CsrConfig(
                  name: 'command',
                  access: CsrAccess.readWrite,
                  fields: [
                    CsrFieldConfig(
                        start: 8,
                        width: 16,
                        name: 'pulse',
                        access: CsrFieldAccess.writeOnly),
                  ]),
              addr: 24,
              width: 32,
              resetValue: 0x00aabb00),
        ]),
        CsrBlockConfig(name: 'status', baseAddr: 64, registers: [
          CsrInstanceConfig(
              arch: CsrConfig(
                  name: 'value', access: CsrAccess.readWrite, fields: const []),
              addr: 0,
              width: 16),
        ]),
      ],
    );

void main() {
  tearDown(Simulator.reset);

  for (final asyncReset in [false, true]) {
    test(
        'block binding matches RTL with relative addresses '
        'and reset=$asyncReset', () async {
      final config = CsrBlockConfig(
        name: 'control',
        baseAddr: 128,
        registers: csrSoftwareTestConfig().blocks.first.registers,
      );
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic()..put(0);
      final rtlRead = DataPortInterface(8, 8)..en.put(0);
      final softwareRead = DataPortInterface(8, 8)..en.put(0);
      final rtlWrite = DataPortInterface(16, 8);
      final softwareWrite = DataPortInterface(16, 8);
      CsrBlockBinding create(CsrImplementationConfiguration implementation,
              DataPortInterface read, DataPortInterface write) =>
          CsrBlockBinding(
            config: config,
            clk: clk,
            reset: reset,
            frontRead: read,
            frontWrite: write,
            allowLargerRegisters: true,
            asyncReset: asyncReset,
            implementationConfiguration: implementation,
          );
      final rtl =
          create(const CsrImplementationConfiguration(), rtlRead, rtlWrite);
      final software = create(
          const CsrImplementationConfiguration(
              implementation: CsrImplementation.software,
              hardwareRegisters: {'control/mixed'}),
          softwareRead,
          softwareWrite);
      expect(software.module, isA<CsrSoftwareBlock>());
      expect(software.softwareModel!.addressOf('control', 'plain'),
          BigInt.from(4));
      expect(software.softwareModel!.description.hardware.keys, [BigInt.zero]);
      final rtlBlock = rtl.module as CsrBlock;
      for (final port in rtlBlock.backdoorInterfaces) {
        port.wrEn?.put(0);
        port.wrData?.put(0);
      }
      final rtlHardware = rtl.getBackdoorPortsByName('mixed');
      final softwareHardware = software.getBackdoorPortsByAddr(0);
      softwareHardware.wrEn!.put(0);
      softwareHardware.wrData!.put(0);
      for (final write in [rtlWrite, softwareWrite]) {
        write.en.put(0);
        write.addr.put(0);
        write.data.put(0);
      }
      await rtl.module.build();
      await software.module.build();
      Simulator.setMaxSimTime(2000);
      unawaited(Simulator.run());
      reset.inject(1);
      await clk.nextPosedge;
      await clk.nextNegedge;
      reset.inject(0);
      final random = Random(71);
      final addresses = [0, 1, 4, 5, 8, 9, 10, 11, 16, 24, 25, 128, 200];
      for (var cycle = 0; cycle < 70; cycle++) {
        final address = addresses[random.nextInt(addresses.length)];
        final data = random.nextInt(1 << 16);
        final enable = cycle % 3 == 0 ? 0 : 1;
        final hwEnable = cycle % 4 == 0 ? 1 : 0;
        final hwData = random.nextInt(1 << 16);
        for (final write in [rtlWrite, softwareWrite]) {
          write.addr.inject(address);
          write.data.inject(data);
          write.en.inject(enable);
        }
        for (final port in [rtlHardware, softwareHardware]) {
          port.wrEn!.inject(hwEnable);
          port.wrData!.inject(hwData);
        }
        rtlRead.addr.inject(address);
        softwareRead.addr.inject(address);
        await Simulator.tick();
        expect(softwareRead.data.value, rtlRead.data.value,
            reason: 'pre-edge $cycle');
        expect(softwareHardware.rdData!.value, rtlHardware.rdData!.value,
            reason: 'backdoor pre-edge $cycle');
        await clk.nextPosedge;
        await clk.nextNegedge;
        expect(softwareRead.data.value, rtlRead.data.value,
            reason: 'post-edge $cycle');
        expect(softwareHardware.rdData!.value, rtlHardware.rdData!.value,
            reason: 'backdoor post-edge $cycle');
      }
      await Simulator.endSimulation();
    });
  }

  test('block policy, state, selection and portable ports', () async {
    final config = CsrBlockConfig(
        name: 'control',
        baseAddr: 128,
        registers: csrSoftwareTestConfig().blocks.first.registers);
    CsrBlockBinding create([CsrImplementationConfiguration? override]) =>
        CsrBlockBinding(
          config: config,
          clk: Logic()..put(0),
          reset: Logic()..put(0),
          frontRead: null,
          frontWrite: null,
          implementationConfiguration: override,
        );
    final software = CsrImplementationScope.run(
        CsrImplementationConfiguration.software, create);
    final rtl = CsrImplementationScope.run(
        CsrImplementationConfiguration.software,
        () => create(const CsrImplementationConfiguration()));
    expect(software.module, isA<CsrSoftwareBlock>());
    expect(rtl.module, isA<CsrBlock>());
    expect(rtl.softwareModel, isNull);

    // A model-backed memory scope selects software with RTL-compatible ports,
    // unless a CSR scope says otherwise.
    const modelScope = MemoryConfiguration(backing: MemoryBacking.model);
    final scoped = MemoryConfigurationScope.run(modelScope, create);
    final scopedRtl = create(const CsrImplementationConfiguration());
    expect(scoped.module, isA<CsrSoftwareBlock>());
    Map<String, int> widths(Map<String, Logic> ports) =>
        {for (final port in ports.entries) port.key: port.value.width};
    expect(widths(scoped.module.inputs), widths(scopedRtl.module.inputs));
    expect(widths(scoped.module.outputs), widths(scopedRtl.module.outputs));
    expect(
        MemoryConfigurationScope.run(
            modelScope,
            () => CsrImplementationScope.run(
                const CsrImplementationConfiguration(), create)).module,
        isA<CsrBlock>());
    expect(() => software.getBackdoorPortsByName('mixed'), throwsArgumentError);
    expect(
        () => create(const CsrImplementationConfiguration(
            implementation: CsrImplementation.software,
            hardwareRegisters: {'control/missing'})),
        throwsArgumentError);
    expect(
        () => create(const CsrImplementationConfiguration(
            hardwareRegisters: {'control/mixed'})),
        throwsArgumentError);
    final inaccessible =
        CsrBlockConfig(name: 'hidden', baseAddr: 0, registers: [
      CsrInstanceConfig(
          arch: CsrConfig(
              name: 'r', access: CsrAccess.readWrite, fields: const []),
          addr: 0,
          width: 8,
          isBackdoorReadable: false,
          isBackdoorWritable: false),
    ]);
    expect(
        () => CsrBlockBinding(
            config: inaccessible,
            clk: Logic(),
            reset: Logic(),
            frontRead: null,
            frontWrite: null,
            implementationConfiguration: const CsrImplementationConfiguration(
                implementation: CsrImplementation.software,
                hardwareRegisters: {'hidden/r'})),
        throwsArgumentError);
    for (final implementation in CsrImplementation.values) {
      expect(
          () => CsrBlockBinding(
              config: config,
              clk: Logic(),
              reset: Logic(),
              frontRead: DataPortInterface(8, 8),
              frontWrite: null,
              allowLargerRegisters: true,
              addressExtent: BigInt.from(9),
              implementationConfiguration: CsrImplementationConfiguration(
                  implementation: implementation)),
          throwsA(isA<CsrValidationException>()));
    }
    final exposed = create(const CsrImplementationConfiguration(
        implementation: CsrImplementation.software,
        hardwareRegisters: {'control/mixed'}));
    await exposed.module.build();
    expect(exposed.module.subModules.whereType<CsrTop>(), isEmpty);
    expect(exposed.module.subModules.whereType<CsrBlock>(), isEmpty);
    final block = exposed.module as CsrSoftwareBlock;
    final model = exposed.softwareModel!;
    final port = model.description.hardware[BigInt.zero]!;
    expect(port.read, 'control_mixed_backdoor_mixed');
    expect(port.writeEnable, 'control_mixed_backdoor_mixed_wrEn');
    expect(block.output(port.read!).width, 16);
    expect(block.input(port.writeEnable!).width, 1);
    expect(block.generateModelSystemC(className: 'BlockCsrs'),
        contains(port.read));
    expect(block.dumpSystemVerilog, throwsUnsupportedError);
    model.poke(4, LogicValue.ofInt(0x1234, 16));
    final image = model.snapshotExecution();
    model
      ..poke(4, LogicValue.ofInt(0xabcd, 16))
      ..restoreExecution(image);
    expect(model.peek(4), LogicValue.ofInt(0x1234, 16));
    expect(() => model.peek(128), throwsArgumentError);
  });

  for (final (asyncReset, increment) in [(false, 1), (true, 1), (false, 4)]) {
    test(
        'RTL/software differential fields, priority, chunks, reset=$asyncReset increment=$increment',
        () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic()..put(0);
      final config = csrSoftwareTestConfig(asyncReset: asyncReset);
      final rtlRead = DataPortInterface(16, 8)..en.put(0);
      final modelRead = DataPortInterface(16, 8)..en.put(0);
      final rtlWrite = DataPortInterface(16, 8);
      final modelWrite = DataPortInterface(16, 8);
      final rtl = CsrTop(
          config: config,
          clk: clk,
          reset: reset,
          frontRead: rtlRead,
          frontWrite: rtlWrite,
          logicalRegisterIncrement: increment,
          allowLargerRegisters: true);
      final model = CsrTop(
          config: config,
          clk: clk,
          reset: reset,
          frontRead: modelRead,
          frontWrite: modelWrite,
          logicalRegisterIncrement: increment,
          allowLargerRegisters: true,
          implementationConfiguration: const CsrImplementationConfiguration(
              implementation: CsrImplementation.software));
      final rtlHardware = rtl.getBackdoorPortsByName('control', 'mixed');
      final modelHardware = model.getBackdoorPortsByName('control', 'mixed');
      for (final top in [rtl, model]) {
        for (final block in top.backdoorInterfaces) {
          for (final port in block) {
            port.wrEn?.put(0);
            port.wrData?.put(0);
          }
        }
      }
      for (final write in [rtlWrite, modelWrite]) {
        write.en.put(0);
        write.addr.put(0);
        write.data.put(0);
      }
      await rtl.build();
      await model.build();
      Simulator.setMaxSimTime(2000);
      unawaited(Simulator.run());
      reset.inject(1);
      await clk.nextPosedge;
      await clk.nextNegedge;
      reset.inject(0);
      final random = Random(47);
      final addresses = [
        0,
        4,
        8,
        8 + increment,
        16,
        24,
        24 + increment,
        64,
        65,
        128
      ];
      for (var cycle = 0; cycle < 70; cycle++) {
        final address = addresses[random.nextInt(addresses.length)];
        final data = random.nextInt(1 << 16);
        final enable = cycle % 3 != 0 ? 1 : 0;
        final hwEnable = cycle % 4 == 0 ? 1 : 0;
        final hwData = random.nextInt(1 << 16);
        for (final write in [rtlWrite, modelWrite]) {
          write.addr.inject(address);
          write.data.inject(data);
          write.en.inject(enable);
        }
        for (final hardware in [rtlHardware, modelHardware]) {
          hardware.wrEn!.inject(hwEnable);
          hardware.wrData!.inject(hwData);
        }
        rtlRead.addr.inject(address);
        modelRead.addr.inject(address);
        await Simulator.tick();
        expect(modelRead.data.value, rtlRead.data.value,
            reason: 'pre-edge $cycle');
        expect(modelHardware.rdData!.value, rtlHardware.rdData!.value,
            reason: 'hardware pre-edge $cycle');
        await clk.nextPosedge;
        await clk.nextNegedge;
        expect(modelRead.data.value, rtlRead.data.value,
            reason: 'post-edge $cycle');
        expect(modelHardware.rdData!.value, rtlHardware.rdData!.value,
            reason: 'hardware post-edge $cycle');
      }
      await Simulator.endSimulation();
    });
  }

  test('software state access validates atomically without register RTL',
      () async {
    final read = DataPortInterface(32, 8)..addr.put(4);
    final top = CsrTop(
        config: csrSoftwareTestConfig(),
        clk: Logic(),
        reset: Logic(),
        frontRead: read,
        frontWrite: null,
        implementationConfiguration: CsrImplementationConfiguration.software);
    await top.build();
    final state = top.softwareModel!;
    expect(state.hardwareRegisterCount, 0);
    expect(top.subModules, isEmpty);
    expect(top.backdoorInterfaces.expand((ports) => ports), isEmpty);
    state.load({}, replace: true);
    expect(read.data.value.toInt(), 0x1234);
    state.poke(4, LogicValue.ofInt(0xbeef, 16));
    expect(read.data.value.toInt(), 0xbeef);
    state.poke(4, LogicValue.ofString('000000000000xz01'));
    expect(state.peek(4), LogicValue.ofString('000000000000xx01'));
    state.load({BigInt.from(4): LogicValue.ofString('000000000000z100')});
    expect(state.peek(4), LogicValue.ofString('000000000000x100'));
    final before = state.snapshot();
    expect(
        () => state.load({
              BigInt.from(4): LogicValue.ofInt(1, 16),
              BigInt.from(100): LogicValue.ofInt(0, 16)
            }),
        throwsArgumentError);
    expect(state.snapshot(), before);
    expect(state.addressOf('control', 'plain'), BigInt.from(4));
    expect(top.dumpSystemVerilog, throwsUnsupportedError);
  });

  test('raw mixed-width register images preserve independent four-state bits',
      () async {
    final top = CsrTop(
        config: csrSoftwareTestConfig(),
        clk: Logic(),
        reset: Logic(),
        frontRead: null,
        frontWrite: null,
        implementationConfiguration: CsrImplementationConfiguration.software);
    await top.build();
    final model = top.softwareModel!
      ..poke(4, LogicValue.ofString('1z01010101010101'))
      ..poke(8, LogicValue.ofString('10101010101010101010101010101z01'));
    final image = model.snapshot();
    expect(image[BigInt.from(4)], LogicValue.ofString('1x01010101010101'));
    expect(image[BigInt.from(8)],
        LogicValue.ofString('10101010101010101010101010101x01'));
    model
      ..poke(4, LogicValue.ofInt(0, 16))
      ..poke(8, LogicValue.ofInt(0, 32))
      ..load(image, replace: true);
    expect(model.peek(4), image[BigInt.from(4)]);
    expect(model.peek(8), image[BigInt.from(8)]);
  });

  test('portable storage images restore compatible models atomically', () {
    CsrSoftwareModel makeModel() => CsrTop(
          config: csrSoftwareTestConfig(),
          clk: Logic(),
          reset: Logic(),
          frontRead: null,
          frontWrite: null,
          implementationConfiguration: CsrImplementationConfiguration.software,
        ).softwareModel!;
    final source = makeModel()
      ..poke(4, LogicValue.ofString('1x01010101010101'))
      ..poke(8, LogicValue.ofInt(0x12345678, 32));
    final target = makeModel()..load({}, replace: true);
    final image = source.portableSnapshot();
    target.restorePortableSnapshot(image);
    expect(target.snapshot(), source.snapshot());
    expect(target.portableSnapshot(), image);

    final before = target.snapshot();
    for (final invalid in [
      image.replaceFirst('RHCL_CSR_STORAGE_V1', 'RHCL_CSR_STORAGE_V2'),
      image.replaceFirst('4 16 ', '5 16 '),
      image.replaceFirst('1x01010101010101', '1z01010101010101'),
      '$image extra',
    ]) {
      expect(
          () => target.restorePortableSnapshot(invalid), throwsFormatException);
      expect(target.snapshot(), before);
    }
  });

  test('portable execution images validate configuration and clock phase', () {
    CsrSoftwareModel makeModel(Logic clk, {bool asyncReset = false}) => CsrTop(
          config: csrSoftwareTestConfig(asyncReset: asyncReset),
          clk: clk,
          reset: Logic()..put(0),
          frontRead: null,
          frontWrite: null,
          implementationConfiguration: CsrImplementationConfiguration.software,
        ).softwareModel!;
    final clk = Logic()..put(0);
    final source = makeModel(clk)..poke(4, LogicValue.ofInt(0xbeef, 16));
    final image = source.portableExecutionImage();
    final target = makeModel(Logic()..put(0))
      ..restorePortableExecutionImage(image);
    expect(target.snapshot(), source.snapshot());
    expect(target.portableExecutionImage(), image);
    final before = target.snapshot();
    expect(() => target.restorePortableExecutionImage('$image trailing'),
        throwsFormatException);
    expect(target.snapshot(), before);
    final incompatible = makeModel(Logic()..put(0), asyncReset: true);
    expect(() => incompatible.restorePortableExecutionImage(image),
        throwsFormatException);
    final differentClock = makeModel(Logic()..put(1));
    expect(() => differentClock.restorePortableExecutionImage(image),
        throwsStateError);
    clk.put(1);
    expect(source.portableExecutionImage, throwsStateError);
  });

  test('portable execution restore replays subsequent frontdoor writes',
      () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(0);
    final writes = List.generate(
        2,
        (_) => DataPortInterface(32, 8)
          ..en.put(1)
          ..addr.put(4)
          ..data.put(0xbeef));
    final models = [
      for (final write in writes)
        CsrTop(
          config: csrSoftwareTestConfig(),
          clk: clk,
          reset: reset,
          frontRead: null,
          frontWrite: write,
          implementationConfiguration: CsrImplementationConfiguration.software,
        ).softwareModel!
          ..load({}, replace: true),
    ];
    models[1].restorePortableExecutionImage(models[0].portableExecutionImage());
    clk.inject(1);
    await Simulator.tick();
    expect(models[0].peek(4), LogicValue.ofInt(0xbeef, 16));
    expect(models[1].snapshot(), models[0].snapshot());
  });

  test('execution snapshots restore sampled writes and register state',
      () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(0);
    final write = DataPortInterface(32, 8)
      ..en.put(0)
      ..addr.put(4)
      ..data.put(0);
    final top = CsrTop(
        config: csrSoftwareTestConfig(),
        clk: clk,
        reset: reset,
        frontWrite: write,
        frontRead: null,
        implementationConfiguration: CsrImplementationConfiguration.software);
    await top.build();
    final model = top.softwareModel!..poke(4, LogicValue.ofInt(0x1234, 16));
    write
      ..en.put(1)
      ..data.put(0xbeef);
    final endpoint = model.stateTransactions;
    final captured = endpoint.transact(
        StateTransactionRequest<CsrSoftwareExecutionImage>.snapshot(
            transactionId: 10));
    final otherTop = CsrTop(
        config: csrSoftwareTestConfig(),
        clk: Logic()..put(0),
        reset: Logic()..put(0),
        frontWrite: null,
        frontRead: null,
        implementationConfiguration: CsrImplementationConfiguration.software);
    await otherTop.build();
    final other = otherTop.softwareModel!;
    final otherBefore = other.snapshot();
    expect(() => other.restoreExecution(captured.image!), throwsArgumentError);
    expect(other.snapshot(), otherBefore);
    write.data.put(0x1111);
    model.poke(4, LogicValue.ofInt(0x2222, 16));
    endpoint.transact(
        StateTransactionRequest<CsrSoftwareExecutionImage>.restore(
            transactionId: 11, image: captured.image!));
    expect(model.peek(4), LogicValue.ofInt(0x1234, 16));
    Simulator.registerAction(1, () {
      expect(model.snapshotExecution, throwsStateError);
      expect(() => model.restoreExecution(captured.image!), throwsStateError);
      clk.put(1);
    });
    Simulator.registerAction(2, () => clk.put(0));
    await Simulator.run();
    expect(model.peek(4), LogicValue.ofInt(0xbeef, 16));
  });

  test('sparse refresh preserves simultaneous backdoors and command visibility',
      () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(0);
    final reads = List.generate(
        2,
        (_) => DataPortInterface(16, 8)
          ..addr.put(0)
          ..en.put(1));
    final writes = List.generate(
        2,
        (_) => DataPortInterface(16, 8)
          ..addr.put(0)
          ..en.put(0)
          ..data.put(0));
    final tops = [
      for (final implementation in CsrImplementation.values)
        CsrTop(
            config: csrSoftwareTestConfig(),
            clk: clk,
            reset: reset,
            frontRead: reads[implementation.index],
            frontWrite: writes[implementation.index],
            allowLargerRegisters: true,
            implementationConfiguration:
                CsrImplementationConfiguration(implementation: implementation)),
    ];
    for (final top in tops) {
      for (final hardware in top.backdoorInterfaces.expand((ports) => ports)) {
        hardware.wrEn?.put(0);
        hardware.wrData?.put(0);
      }
      await top.build();
    }
    Future<void> compare() async {
      await Simulator.tick();
      for (final output in tops[1].outputs.entries) {
        expect(output.value.value, tops[0].output(output.key).value,
            reason: output.key);
      }
    }

    reset.inject(1);
    await Simulator.tick();
    clk.inject(1);
    await compare();
    clk.inject(0);
    reset.inject(0);
    for (final top in tops) {
      final mixed = top.getBackdoorPortsByName('control', 'mixed');
      final plain = top.getBackdoorPortsByName('control', 'plain');
      mixed.wrEn!.inject(1);
      mixed.wrData!.inject(0x1007);
      plain.wrEn!.inject(1);
      plain.wrData!.inject(0x4567);
    }
    await compare();
    clk.inject(1);
    await compare();
    clk.inject(0);
    await compare();
    for (final address in [
      LogicValue.ofInt(0, 8),
      LogicValue.ofInt(4, 8),
      LogicValue.ofInt(24, 8),
      LogicValue.filled(8, LogicValue.x),
    ]) {
      for (final write in writes) {
        write.addr.inject(address);
        write.en.inject(1);
        write.data.inject(0x00f0);
      }
      await compare();
      clk.inject(1);
      await compare();
      clk.inject(0);
      await compare();
    }
    reset.inject(1);
    clk.inject(1);
    await compare();
  });

  test('write-only backdoor preserves known bits with unknown data or enable',
      () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(0);
    final writes = List.generate(
        2,
        (_) => DataPortInterface(16, 8)
          ..addr.put(0)
          ..en.put(0)
          ..data.put(0));
    final tops = [
      for (final implementation in CsrImplementation.values)
        CsrTop(
            config: csrSoftwareTestConfig(),
            clk: clk,
            reset: reset,
            frontRead: null,
            frontWrite: writes[implementation.index],
            allowLargerRegisters: true,
            implementationConfiguration:
                CsrImplementationConfiguration(implementation: implementation)),
    ];
    for (final top in tops) {
      for (final hardware in top.backdoorInterfaces.expand((ports) => ports)) {
        hardware.wrEn?.put(0);
        hardware.wrData?.put(0);
      }
      await top.build();
    }

    reset.inject(1);
    await Simulator.tick();
    clk.inject(1);
    await Simulator.tick();
    clk.inject(0);
    reset.inject(0);
    await Simulator.tick();

    Future<void> check(
        LogicValue data, LogicValue enable, String expected) async {
      for (final write in writes) {
        write.data.inject(data);
        write.en.inject(enable);
      }
      await Simulator.tick();
      for (final top in tops) {
        final value = top
            .getBackdoorPortsByName('control', 'mixed')
            .rdData!
            .value
            .getRange(4, 8);
        expect(value, LogicValue.ofString(expected));
      }
    }

    await check(
        LogicValue.ofString('000000001x1z0000'), LogicValue.one, '1x1x');
    await check(LogicValue.ofInt(0x00b0, 16), LogicValue.x, '101x');
  });

  test('raw state changes refresh exposed outputs without losing other state',
      () async {
    final top = CsrTop(
        config: csrSoftwareTestConfig(),
        clk: Logic(),
        reset: Logic(),
        frontRead: null,
        frontWrite: null,
        implementationConfiguration: const CsrImplementationConfiguration(
            implementation: CsrImplementation.software));
    await top.build();
    final state = top.softwareModel!;
    final mixed = top.getBackdoorPortsByName('control', 'mixed').rdData!;
    final plain = top.getBackdoorPortsByName('control', 'plain').rdData!;
    state
      ..load({}, replace: true)
      ..poke(4, LogicValue.ofInt(0xbeef, 16));
    expect(plain.value.toInt(), 0xbeef);
    expect(mixed.value.toInt(), 0x0fa0);
    state.load({
      BigInt.zero: LogicValue.ofInt(0x0f12, 16),
      BigInt.from(4): LogicValue.ofInt(0x3333, 16)
    });
    expect(mixed.value.toInt(), 0x0f12);
    expect(plain.value.toInt(), 0x3333);
    state.load({BigInt.from(4): LogicValue.ofInt(0x4444, 16)});
    expect(mixed.value.toInt(), 0x0f12);
    expect(plain.value.toInt(), 0x4444);
    state.load({}, replace: true);
    expect(mixed.value.toInt(), 0x0fa0);
    expect(plain.value.toInt(), 0x1234);
  });

  test('scope supports indirect concrete CsrTop construction', () {
    final top = CsrImplementationScope.run(
        CsrImplementationConfiguration.software,
        () => CsrTop(
            config: csrSoftwareTestConfig(),
            clk: Logic(),
            reset: Logic(),
            frontRead: null,
            frontWrite: null));
    expect(top.softwareModel, isNotNull);
    expect(top.softwareModel!.hardwareRegisterCount, 0);
    expect(
        CsrImplementationScope.current.implementation, CsrImplementation.rtl);
    final overridden = CsrImplementationScope.run(
        CsrImplementationConfiguration.software,
        () => CsrTop(
            config: csrSoftwareTestConfig(),
            clk: Logic(),
            reset: Logic(),
            frontRead: null,
            frontWrite: null,
            implementationConfiguration:
                const CsrImplementationConfiguration()));
    expect(overridden.softwareModel, isNull);
  });

  test('model samples old values from synchronous upstream logic', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic()..put(0);
    final enable = Logic();
    final data = Logic(width: 32);
    Sequential(clk, [
      If(reset, then: [
        enable < Const(0),
        data < Const(0, width: 32),
      ], orElse: [
        enable < Const(1),
        data < data + Const(1, width: 32),
      ]),
    ]);
    final reads = <DataPortInterface>[];
    for (final implementation in CsrImplementation.values) {
      final read = DataPortInterface(32, 8)..addr.put(4);
      final write = DataPortInterface(32, 8)..addr.put(4);
      write.en <= enable;
      write.data <= data;
      reads.add(read);
      final top = CsrTop(
        config: csrSoftwareTestConfig(),
        clk: clk,
        reset: reset,
        frontRead: read,
        frontWrite: write,
        implementationConfiguration: CsrImplementationConfiguration(
            implementation: implementation,
            hardwareRegisters:
                implementation == CsrImplementation.software ? {} : null),
      );
      for (final port in top.backdoorInterfaces.expand((ports) => ports)) {
        port.wrEn?.put(0);
        port.wrData?.put(0);
      }
      await top.build();
    }
    Simulator.setMaxSimTime(300);
    unawaited(Simulator.run());
    reset.inject(1);
    await clk.nextPosedge;
    await clk.nextNegedge;
    reset.inject(0);
    for (var cycle = 0; cycle < 20; cycle++) {
      await clk.nextPosedge;
      await clk.nextNegedge;
      expect(reads[1].data.value, reads[0].data.value, reason: 'cycle $cycle');
    }
    await Simulator.endSimulation();
  });

  test('selected exposure validates names and preserves structured reads',
      () async {
    final top = CsrTop(
        config: csrSoftwareTestConfig(),
        clk: Logic(),
        reset: Logic(),
        frontRead: null,
        frontWrite: null,
        implementationConfiguration: const CsrImplementationConfiguration(
            implementation: CsrImplementation.software,
            hardwareRegisters: {'control/mixed'}));
    await top.build();
    expect(top.softwareModel!.hardwareRegisterCount, 1);
    top.softwareModel!.load({}, replace: true);
    final read = top.getBackdoorPortsByName('control', 'mixed').rdData!;
    expect(read.getField('rw').value.toInt(), 0);
    expect(read.getField('clear').value.toInt(), 15);
    expect(
        () => CsrTop(
            config: csrSoftwareTestConfig(),
            clk: Logic(),
            reset: Logic(),
            frontRead: null,
            frontWrite: null,
            implementationConfiguration: const CsrImplementationConfiguration(
                implementation: CsrImplementation.software,
                hardwareRegisters: {'missing'})),
        throwsArgumentError);
  });

  for (final count in [1000, 6325]) {
    for (final selected in [
      <String>{},
      {'b0/r0', 'b1/r1'}
    ]) {
      test(
          '$count registers with ${selected.length} exposed'
          ' have no internal modules', () async {
        final config = CsrTopConfig(name: 'scale', blockSize: 256, blocks: [
          for (var block = 0; block < 109; block++)
            CsrBlockConfig(name: 'b$block', baseAddr: block * 256, registers: [
              for (var i = block; i < count; i += 109)
                CsrInstanceConfig(
                    arch: CsrConfig(
                      name: 'r$i',
                      access: CsrAccess.readWrite,
                      fields: const [],
                    ),
                    addr: i ~/ 109,
                    width: 32),
            ]),
        ]);
        final read = DataPortInterface(32, 16)..addr.put(0);
        final top = CsrTop(
            config: config,
            clk: Logic(),
            reset: Logic(),
            frontRead: read,
            frontWrite: null,
            implementationConfiguration: CsrImplementationConfiguration(
                implementation: CsrImplementation.software,
                hardwareRegisters: selected));
        await top.build();
        expect(top.softwareModel!.registerCount, count);
        expect(top.subModules, isEmpty);
        expect(top.softwareModel!.hardwareRegisterCount, selected.length);
        expect(top.inputs.length, 4 + selected.length * 2);
        expect(top.outputs.length, 1 + selected.length);
        top.softwareModel!.poke(0, LogicValue.ofInt(count, 32));
        expect(read.data.value.toInt(), count);
      });
    }
  }
}
