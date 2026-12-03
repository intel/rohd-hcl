// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// portable_memory_model_test.dart
// Tests for portable memory model behavior.
//
// 2026 October 16
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:convert';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../csr/csr_model_test.dart' show csrSoftwareTestConfig;

class _FallbackField extends CsrFieldConfig {
  final List<int> state = [1, 0];
  int get calls => state[1];
  int get fallback => state[0];
  set fallback(int value) => state[0] = value;

  _FallbackField()
      : super(
            name: 'legal',
            start: 0,
            width: 4,
            access: CsrFieldAccess.readWriteLegal,
            legalValues: [0, 1]);

  @override
  int transformIllegalValue() {
    state[1]++;
    return fallback;
  }
}

class _OtherModel
    implements
        ComponentModelProvider,
        ComponentModel,
        ComponentModelDescription {
  @override
  ComponentModel get componentModel => this;
  @override
  ComponentModelDescription get description => this;
  @override
  String get kind => 'test-family';
  @override
  Map<String, int> get inputPorts => const {};
  @override
  Map<String, int> get outputPorts => const {};
  @override
  String generateSystemC({
    required String className,
    SystemCModelOptions options = const SystemCModelOptions(),
  }) {
    if (className == 'Invalid') {
      throw UnsupportedError('Test export failure');
    }
    return '$className:${options.portType.name}';
  }
}

class _VerilogOnlyModel implements ComponentModelVerilog {
  @override
  String generateModelSystemVerilog({required String moduleName}) {
    if (moduleName == 'Invalid') {
      throw UnsupportedError('Test export failure');
    }
    return 'module $moduleName; endmodule';
  }
}

// Exercise the provider contract that was published before the rename.
// ignore: deprecated_member_use_from_same_package
class _LegacyProvider extends Module implements BehavioralModelProvider {
  @override
  ComponentModel get behavioralModel => _OtherModel();
}

void main() {
  tearDown(Simulator.reset);

  test('portable discovery has no CSR dependency and propagates errors', () {
    final provider = _OtherModel();
    expect(generateModelSystemC(provider, 'Other'), 'Other:fourState');
    expect(
        generateModelSystemC(provider, 'Other',
            options: const SystemCModelOptions(
                portType: SystemCModelPortType.twoState)),
        'Other:twoState');
    expect(() => generateModelSystemC(provider, 'Invalid'),
        throwsUnsupportedError);
  });

  test('behavioral Verilog discovery is independent of SystemC', () {
    final model = _VerilogOnlyModel();
    expect(generateModelSystemVerilog(model, 'Ram'), 'module Ram; endmodule');
    expect(generateModelSystemVerilog(_OtherModel(), 'Ram'), isNull);
    expect(generateModelSystemC(model, 'Ram'), isNull);
    expect(() => generateModelSystemVerilog(model, 'Invalid'),
        throwsUnsupportedError);
  });

  test('legacy providers remain discoverable by both exporter names', () async {
    final provider = _LegacyProvider();
    expect(generateModelSystemC(provider, 'Legacy'), 'Legacy:fourState');
    // Exercise the released discovery function.
    // ignore: deprecated_member_use_from_same_package
    expect(generateBehavioralSystemC(provider, 'Legacy'), 'Legacy:fourState');
    await provider.build();
    final hierarchy =
        generateModelSystemCHierarchy(provider, select: (_) => true);
    expect(hierarchy.source, contains(':twoState'));
    final oldHierarchy =
        // Exercise the released hierarchy exporter.
        // ignore: deprecated_member_use_from_same_package
        generateBehavioralSystemCHierarchy(provider, select: (_) => true);
    expect(oldHierarchy.source, hierarchy.source);
  });

  test('released selection names forward to model choices', () {
    // Exercise the released selection APIs.
    // ignore: deprecated_member_use_from_same_package
    expect(CsrImplementation.software, CsrImplementation.model);
    // Exercise the released configuration.
    // ignore: deprecated_member_use_from_same_package
    expect(CsrImplementationConfiguration.software,
        CsrImplementationConfiguration.model);
    // Exercise the released cache storage selection.
    // ignore: deprecated_member_use_from_same_package
    expect(CacheDataStorage.behavioral, CacheDataStorage.model);
    // Exercise the released model capability preset.
    // ignore: deprecated_member_use_from_same_package
    expect(MemoryStateAccessCapabilities.softwareModel,
        MemoryStateAccessCapabilities.model);
    // Exercise the released array factory.
    // ignore: deprecated_member_use_from_same_package
    expect(behavioralRegisterFileArray<Logic>().identity, 'behavioral');
    // The released tag factory identity is part of cache definition names.
    // ignore: deprecated_member_use_from_same_package
    expect(behavioralParallelAssociativeMemoryFunctor.identity,
        'behavioralParallel');
    expect(
        // Exercise the released replacement factory.
        // ignore: deprecated_member_use_from_same_package
        CacheReplacement.behavioral(ReplacementPolicyModelKind.roundRobin)
            .identity,
        'behavioral_roundRobin');
  });

  test('released size, width and port-list names forward to new names', () {
    DataPortInterface port() => DataPortInterface(8, 2);
    final current =
        RegisterFile(Logic(), Logic(), [port()], [port()], entryCount: 4);
    final legacy = RegisterFile(Logic(), Logic(), [port()], [port()],
        // Released name under test.
        // ignore: deprecated_member_use_from_same_package
        numEntries: 4);
    expect(legacy.entryCount, 4);
    expect(legacy.definitionName, current.definitionName);
    expect(
        () => RegisterFile(Logic(), Logic(), [port()], [port()],
            entryCount: 4,
            // Released name under test.
            // ignore: deprecated_member_use_from_same_package
            numEntries: 8),
        throwsArgumentError);
    final model =
        MemoryModel<Logic>.registerFile(Logic(), Logic(), [port()], [port()],
            // Released name under test.
            // ignore: deprecated_member_use_from_same_package
            numEntries: 4);
    expect(model.registerFile!.entryCount, 4);

    final geometry = MemoryPortGeometry(
        // Released name under test.
        // ignore: deprecated_member_use_from_same_package
        addressWidth: 3,
        dataWidth: 8);
    expect(geometry.addrWidth, 3);
    expect(
        () => MemoryPortGeometry(
            addrWidth: 3,
            // Released name under test.
            // ignore: deprecated_member_use_from_same_package
            addressWidth: 4,
            dataWidth: 8),
        throwsArgumentError);
    final lookupPort = CacheLookupPort<Logic>(
        // Released name under test.
        // ignore: deprecated_member_use_from_same_package
        addressWidth: 5,
        dataSchema: Logic(width: 8));
    expect(lookupPort.address.width, 5);

    const contract = AssociativeMemoryContract(
      lookupLatency: 0,
      updateLatency: 0,
      duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
      matchSelection: AssociativeMatchSelection.lowestIndex,
      resultShape: AssociativeResultShape.matchVectorAndSelectedIndex,
      lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
      updateCollisionPolicy: AssociativeUpdateCollisionPolicy.highestPortWins,
      resetBehavior: AssociativeMemoryResetBehavior.clearValidity,
      implementationKind: AssociativeMemoryImplementationKind.simulationOnly,
    );
    TypedAssociativeUpdatePortInterface<Logic> update() =>
        TypedAssociativeUpdatePortInterface(Logic(width: 4), indexWidth: 2);
    TypedAssociativeLookupPortInterface<Logic> lookup() =>
        TypedAssociativeLookupPortInterface(Logic(width: 4),
            indexWidth: 2, matchEntryCount: 4);
    final currentMemory = ParallelAssociativeMemoryModel(
        clk: Logic(),
        reset: Logic(),
        updatePorts: [update()],
        lookupPorts: [lookup()],
        entryCount: 4,
        contract: contract);
    final legacyMemory = ParallelAssociativeMemoryModel(
        clk: Logic(),
        reset: Logic(),
        // Released name under test.
        // ignore: deprecated_member_use_from_same_package
        updates: [update()],
        // Released name under test.
        // ignore: deprecated_member_use_from_same_package
        lookups: [lookup()],
        entryCount: 4,
        contract: contract);
    expect(legacyMemory.numUpdates, currentMemory.numUpdates);
    expect(legacyMemory.numLookups, currentMemory.numLookups);
    expect(
        () => ParallelAssociativeMemoryModel(
            clk: Logic(),
            reset: Logic(),
            updatePorts: [update()],
            // Released name under test.
            // ignore: deprecated_member_use_from_same_package
            updates: [update()],
            lookupPorts: [lookup()],
            entryCount: 4,
            contract: contract),
        throwsArgumentError);
  });

  test('model selections expose consistent identifiers', () {
    expect(
        CsrImplementation.values.byName('software'), CsrImplementation.model);
    expect(
        CacheDataStorage.values.byName('behavioral'), CacheDataStorage.model);
    expect(registerFileModelArray<Logic>().identity, 'model');
    expect(
        CacheReplacement.model(ReplacementPolicyModelKind.roundRobin).identity,
        'model_roundRobin');
    expect(parallelAssociativeMemoryModelFunctor.identity, 'parallelModel');
    expect(
        synchronousAssociativeMemoryModelFunctor.identity, 'synchronousModel');
  });

  test('four-state image codec is lossless beyond native integer widths', () {
    for (final width in [1, 32, 80, 160]) {
      for (final bit in ['0', '1', 'x', 'z']) {
        final value = LogicValue.ofString(List.filled(width, bit).join());
        final encoded = jsonDecode(jsonEncode(MemoryValueCodec.encode(value)));
        expect(MemoryValueCodec.decode(encoded), value);
      }
    }
    final mixed = LogicValue.ofString('01xz10zx');
    expect(MemoryValueCodec.decode(MemoryValueCodec.encode(mixed)), mixed);
    expect(MemoryValueCodec.binary(mixed, width: 12), '000001xz10zx');
    expect(() => MemoryValueCodec.binary(mixed, width: 4), throwsArgumentError);
    for (final invalid in [
      null,
      {'width': 4, 'bits': '001'},
      {'width': 4, 'bits': '00002'},
      {'width': 0, 'bits': ''},
      {'width': 4, 'bits': '0q01'},
    ]) {
      expect(() => MemoryValueCodec.decode(invalid), throwsFormatException);
    }
  });

  test('sparse raw state preserves absence, geometry, and atomic loading', () {
    var callbacks = 0;
    final storage = SparseMemoryStorage(
      addrWidth: 8,
      dataWidth: 80,
      alignAddress: (_) => throw StateError('Raw access must not align.'),
      onInvalidRead: (address, width) {
        callbacks++;
        return LogicValue.filled(80, LogicValue.x);
      },
      onInvalidWrite: () => callbacks++,
    );
    final MemoryStateAccess<MemoryStorageImage> state =
        MemoryStorageState(storage);
    expect(state.peek(7), isNull);
    final value = LogicValue.ofString('xz01').zeroExtend(80);
    final storedValue = LogicValue.ofString('xx01').zeroExtend(80);
    state.poke(7, value);
    final saved = state.snapshot();
    expect(saved.entries, {BigInt.from(7): storedValue});
    expect(saved.entries.clear, throwsUnsupportedError);
    state.load(MemoryStorageImage({9: LogicValue.ofInt(3, 80)}));
    expect(state.peek(7), storedValue);
    expect(state.peek(9)!.toInt(), 3);
    final before = state.snapshot().entries;
    expect(
        () => state.load(
            MemoryStorageImage({7: LogicValue.ofInt(1, 80), 256: value}),
            replace: true),
        throwsRangeError);
    expect(state.snapshot().entries, before);
    expect(
        () => state.load(MemoryStorageImage({7: LogicValue.ofInt(1, 32)}),
            replace: true),
        throwsArgumentError);
    expect(state.snapshot().entries, before);
    expect(() => state.peek(-1), throwsRangeError);
    state.load(saved, replace: true);
    expect(state.snapshot().entries, saved.entries);
    expect(state.peek(9), isNull);
    state.load(MemoryStorageImage({}), replace: true);
    expect(state.snapshot().entries, isEmpty);
    expect(callbacks, 0);
  });

  test('wide raw addresses survive snapshots and atomic image loading', () {
    final low = BigInt.from(7);
    final high = (BigInt.one << 75) + low;
    final state =
        MemoryStorageState(SparseMemoryStorage(addrWidth: 80, dataWidth: 8))
          ..pokeBigInt(low, LogicValue.ofInt(1, 8))
          ..pokeBigInt(high, LogicValue.ofInt(2, 8));
    final image = state.snapshot();
    expect(image.entries.keys.toSet(), {low, high});
    state.pokeBigInt(high, LogicValue.ofInt(3, 8));
    expect(
        () => state.load(
            MemoryStorageImage.wide({
              low: LogicValue.ofInt(4, 8),
              BigInt.one << 80: LogicValue.ofInt(5, 8),
            }),
            replace: true),
        throwsRangeError);
    expect(state.peekBigInt(high), LogicValue.ofInt(3, 8));
    state.load(image, replace: true);
    expect(state.peekBigInt(low), LogicValue.ofInt(1, 8));
    expect(state.peekBigInt(high), LogicValue.ofInt(2, 8));
    expect(() => state.peekBigInt(BigInt.one << 80), throwsRangeError);
  });

  test('CSR description freezes custom callbacks once for both backends',
      () async {
    final field = _FallbackField();
    final description = CsrModelDescription.fromConfig(
      CsrTopConfig(name: 'frozen', blockSize: 2, blocks: [
        CsrBlockConfig(name: 'b', baseAddr: 0, registers: [
          CsrInstanceConfig(
              arch: CsrConfig(
                  name: 'r', access: CsrAccess.readWrite, fields: [field]),
              addr: 0,
              width: 4),
        ]),
      ]),
      instanceName: 'frozen',
      frontRead: MemoryPortGeometry(addrWidth: 1, dataWidth: 4),
      frontWrite: MemoryPortGeometry(addrWidth: 1, dataWidth: 4),
    );
    final header = description.generateSystemC(className: 'Frozen');
    expect(field.calls, 1);
    field.fallback = 0;
    final copied = description.registers[BigInt.zero]!;
    expect(identical(copied.config.fields.single, field), isFalse);
    expect(copied.illegalValues[copied.config.fields.single]!.toInt(), 1);
    expect(copied.config.fields.clear, throwsUnsupportedError);
    expect(copied.illegalValues.clear, throwsUnsupportedError);
    expect(description.registers.clear, throwsUnsupportedError);
    expect(description.inputPorts.clear, throwsUnsupportedError);
    for (var instance = 0; instance < 2; instance++) {
      final clk = Logic()..put(0);
      final write = DataPortInterface(4, 1)
        ..en.put(1)
        ..addr.put(0)
        ..data.put(2);
      final model = CsrModel(
          description: description,
          clk: clk,
          reset: Logic()..put(0),
          frontRead: DataPortInterface(4, 1)..addr.put(0),
          frontWrite: write,
          hardware: {});
      final MemoryStateAccess<Map<BigInt, LogicValue>> state = model
        ..load({}, replace: true);
      clk.inject(1);
      await Simulator.tick();
      expect(state.peek(0)!.toInt(), 1);
      state.poke(0, LogicValue.ofInt(0, 4));
      expect(model.generateSystemC(className: 'Frozen'), header);
      await model.dispose();
    }
    expect(field.calls, 1);
  });

  test('portable metadata matches live ports and generic model discovery',
      () async {
    final config = csrSoftwareTestConfig();
    for (final software in [false, true]) {
      final top = CsrTop(
        config: config,
        clk: Logic(),
        reset: Logic(),
        frontRead: DataPortInterface(16, 8),
        frontWrite: DataPortInterface(16, 8),
        allowLargerRegisters: true,
        implementationConfiguration: CsrImplementationConfiguration(
            implementation:
                software ? CsrImplementation.model : CsrImplementation.rtl,
            hardwareRegisters: software ? {'control/mixed'} : null),
      );
      await top.build();
      final ComponentModelProvider provider = top;
      // Released providers retain their original interface.
      // ignore: deprecated_member_use_from_same_package
      expect(top, isA<BehavioralModelProvider>());
      // Exercise the released getter.
      // ignore: deprecated_member_use_from_same_package
      expect(top.behavioralModel, same(provider.componentModel));
      if (!software) {
        expect(provider.componentModel, isNull);
        expect(generateModelSystemC(top, 'Rtl'), isNull);
        continue;
      }
      final model = provider.componentModel!;
      expect(model.description.kind, 'csr');
      expect(model.description.inputPorts,
          top.inputs.map((key, value) => MapEntry(key, value.width)));
      expect(model.description.outputPorts,
          top.outputs.map((key, value) => MapEntry(key, value.width)));
      expect(generateModelSystemC(top, 'Portable'),
          model.generateSystemC(className: 'Portable'));
      expect(top.dumpSystemVerilog(), contains('module ${top.definitionName}'));
    }
    expect(generateModelSystemC(Object(), 'Unrelated'), isNull);
  });

  test('standalone descriptions validate geometry and requested exposure', () {
    final config = csrSoftwareTestConfig();
    expect(
        () => CsrModelDescription.fromConfig(config,
            instanceName: 'bad', hardwareRegisters: {'missing'}),
        throwsArgumentError);
    expect(
        () => CsrModelDescription.fromConfig(config,
            instanceName: 'bad',
            frontRead: MemoryPortGeometry(addrWidth: 8, dataWidth: 16)),
        throwsA(isA<CsrValidationException>()));
    expect(
        () => CsrModelDescription.fromConfig(config,
            instanceName: 'bad',
            frontRead: MemoryPortGeometry(addrWidth: 1, dataWidth: 32)),
        throwsA(isA<CsrValidationException>()));
    expect(
        () => CsrModelDescription.fromConfig(config,
            instanceName: 'bad',
            frontRead: MemoryPortGeometry(addrWidth: 8, dataWidth: 32),
            frontWrite: MemoryPortGeometry(addrWidth: 9, dataWidth: 32)),
        throwsA(isA<CsrValidationException>()));
    for (final increment in [1, 4]) {
      final overlapping = CsrTopConfig(name: 'overlap', blockSize: 16, blocks: [
        CsrBlockConfig(name: 'b', baseAddr: 0, registers: [
          for (final (name, address, width) in [
            ('wide', 0, 64),
            ('next', increment, 32)
          ])
            CsrInstanceConfig(
                arch: CsrConfig(
                    name: name, access: CsrAccess.readWrite, fields: const []),
                addr: address,
                width: width),
        ]),
      ]);
      expect(
          () => CsrModelDescription.fromConfig(overlapping,
              instanceName: 'bad',
              allowLargerRegisters: true,
              logicalRegisterIncrement: increment,
              frontRead: MemoryPortGeometry(addrWidth: 4, dataWidth: 32)),
          throwsA(isA<CsrValidationException>()));
    }
    expect(() => MemoryPortGeometry(addrWidth: 0, dataWidth: 32),
        throwsArgumentError);
    expect(
        () => CsrModelDescription.fromConfig(config,
            instanceName: 'bad', logicalRegisterIncrement: 0),
        throwsArgumentError);
  });
}
