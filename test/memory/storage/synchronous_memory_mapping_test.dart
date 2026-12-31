// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synchronous_memory_mapping_test.dart
// Tests for mapping functors and their simulation models.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:async';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/test/icarus_test_utils.dart';
import 'package:test/test.dart';

import '../backend_miter_utils.dart';
import '../models/memory_model_warnings.dart';

const _readFirst = SynchronousRamReadUnderWrite.readFirst;

/// A flop-backed 1R1W implementation limited like a small macro.
///
/// [built] records the geometry of each instance as
/// `<entries>x<width>a<address width>`.
SynchronousMemoryFunctor _smallFlops({
  int minimumEntryCount = 1,
  int? maximumEntryCount = 4,
  int minimumDataWidth = 1,
  int? maximumDataWidth = 8,
  List<String>? built,
}) =>
    SynchronousMemoryFunctor(
        identity: 'small_flops',
        capabilities: SynchronousMemoryCapabilities(
            supportsMaskedWrites: true,
            supportedReadUnderWrite: {_readFirst},
            resetBehavior: SynchronousMemoryResetBehavior.clearToZero,
            implementationKind:
                SynchronousMemoryImplementationKind.synthesizable,
            minimumWritePorts: 1,
            maximumWritePorts: 1,
            minimumReadPorts: 1,
            maximumReadPorts: 1,
            minimumEntryCount: minimumEntryCount,
            maximumEntryCount: maximumEntryCount,
            minimumDataWidth: minimumDataWidth,
            maximumDataWidth: maximumDataWidth),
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
          built?.add('${entryCount}x${writePorts.single.dataWidth}'
              'a${writePorts.single.addrWidth}');
          synchronousRegisterFileBuilder(
              clk: clk,
              reset: reset,
              writePorts: writePorts,
              readPorts: readPorts,
              entryCount: entryCount,
              readLatency: readLatency,
              writeLatency: writeLatency,
              readUnderWrite: readUnderWrite,
              name: name);
        });

SynchronousMemoryFunctor _stack(SynchronousMemoryFunctor leaf) => leaf
    .widthTiled(sliceWidth: 8)
    .depthTiled(tileEntryCount: 4)
    .outputRegistered();

SynchronousMemoryRequest _request({
  int dataWidth = 16,
  int addrWidth = 4,
  int entryCount = 11,
  int writePorts = 1,
  int readLatency = 2,
  SynchronousRamReadUnderWrite readUnderWrite = _readFirst,
  SynchronousMemoryResetBehavior requiredResetBehavior =
      SynchronousMemoryResetBehavior.none,
}) =>
    SynchronousMemoryRequest(
        dataWidth: dataWidth,
        addrWidth: addrWidth,
        entryCount: entryCount,
        writePortCount: writePorts,
        readPortCount: 1,
        maskedWritePorts: List.filled(writePorts, true),
        readLatency: readLatency,
        readUnderWrite: readUnderWrite,
        requiredResetBehavior: requiredResetBehavior);

List<T> _descendants<T extends Module>(Module module) => [
      for (final child in module.subModules) ...[
        if (child is T) child,
        ..._descendants<T>(child),
      ],
    ];

/// An 11-entry, 16-bit, byte-masked memory with in-range random addresses.
class _MappedDevice extends MiterDevice {
  _MappedDevice(super.name, SynchronousMemoryFunctor functor) {
    // Fold the five unused addresses onto used ones.
    Logic address(String name) {
      final raw = stimulate(name, 4);
      return mux(raw.gte(Const(11, width: 4)), raw - Const(8, width: 4), raw);
    }

    final write = MaskedDataPortInterface(16, 4)
      ..en.gets(stimulate('we', 1))
      ..addr.gets(address('wa'))
      ..data.gets(stimulate('wd', 16))
      ..mask.gets(stimulate('wm', 2));
    final read = SynchronousReadDataPortInterface(16, 4)
      ..en.gets(stimulate('re', 1))
      ..addr.gets(address('ra'));
    functor(
        clk: clk,
        reset: reset,
        writePorts: [write],
        readPorts: [read],
        entryCount: 11,
        readLatency: 2,
        readUnderWrite: _readFirst,
        name: 'mem');
    observe('rd', read.data);
    observe('rv', read.valid);
  }
}

/// A six-entry memory whose random addresses include two unused ones.
class _CheckedDevice extends MiterDevice {
  _CheckedDevice(super.name, SynchronousMemoryFunctor functor) {
    final write = DataPortInterface(8, 3)
      ..en.gets(stimulate('we', 1))
      ..addr.gets(stimulate('wa', 3))
      ..data.gets(stimulate('wd', 8));
    final read = SynchronousReadDataPortInterface(8, 3)
      ..en.gets(stimulate('re', 1))
      ..addr.gets(stimulate('ra', 3));
    functor(
        clk: clk,
        reset: reset,
        writePorts: [write],
        readPorts: [read],
        entryCount: 6,
        readLatency: 1,
        readUnderWrite: _readFirst,
        name: 'mem');
    observe('rd', read.data);
    observe('rv', read.valid);
  }
}

class _InferredDevice extends MiterDevice {
  _InferredDevice(super.name, SynchronousMemoryFunctor functor,
      {bool distinctAddresses = true}) {
    final writes = [
      for (var index = 0; index < 2; index++)
        MaskedDataPortInterface(16, 3)
          ..en.gets(stimulate('we$index', 1))
          ..addr.gets(distinctAddresses
              ? [stimulate('wa$index', 2), Const(index)].concat()
              : stimulate('wa$index', 3))
          ..data.gets(stimulate('wd$index', 16))
          ..mask.gets(stimulate('wm$index', 2)),
    ];
    final reads = [
      for (var index = 0; index < 2; index++)
        SynchronousReadDataPortInterface(16, 3)
          ..en.gets(stimulate('re$index', 1))
          ..addr.gets(stimulate('ra$index', 3)),
    ];
    functor(
        clk: clk,
        reset: reset,
        writePorts: writes,
        readPorts: reads,
        entryCount: 7,
        readLatency: 2,
        readUnderWrite: _readFirst,
        name: 'mem');
    for (final (index, port) in reads.indexed) {
      observe('rd$index', port.data);
      observe('rv$index', port.valid);
    }
  }
}

/// Drives one write and one read port of a memory built by a functor.
class _Bench<T extends Logic> {
  final Logic clk = SimpleClockGenerator(10).clk;
  final Logic reset = Logic(name: 'reset');
  final DataPortInterface<T> write;
  final SynchronousReadDataPortInterface<T> read;
  late final SynchronousMemoryBinding binding;

  _Bench(SynchronousMemoryFunctor functor, this.write, this.read,
      {required int entryCount, int readLatency = 1}) {
    binding = functor(
        clk: clk,
        reset: reset,
        writePorts: [write],
        readPorts: [read],
        entryCount: entryCount,
        readLatency: readLatency,
        readUnderWrite: _readFirst,
        name: 'mem');
  }

  Future<void> start() async {
    Simulator.setMaxSimTime(4000);
    unawaited(Simulator.run());
    reset.inject(1);
    await step();
    await step();
    reset.inject(0);
  }

  /// Advances one cycle with the given accesses.
  Future<void> step({int? writeAddr, int writeData = 0, int? readAddr}) async {
    write.en.inject(writeAddr == null ? 0 : 1);
    write.addr.inject(writeAddr ?? 0);
    write.data.inject(writeData);
    final port = write;
    if (port is MaskedDataPortInterface<T>) {
      port.mask.inject(LogicValue.filled(port.mask.width, LogicValue.one));
    }
    read.en.inject(readAddr == null ? 0 : 1);
    read.addr.inject(readAddr ?? 0);
    await clk.nextNegedge;
  }
}

/// A module that builds memory hardware from its clock and reset.
class _Shell extends Module {
  _Shell(String name, void Function(Logic clk, Logic reset) build)
      : super(name: name, definitionName: name) {
    build(addInput('clk', Logic()), addInput('reset', Logic()));
  }
}

class _Word extends LogicStructure {
  _Word({super.name = 'word'})
      : super([Logic(name: 'low', width: 4), Logic(name: 'high', width: 4)]);

  @override
  _Word clone({String? name}) => _Word(name: name ?? this.name);
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  group('inferred multi-port RAM', () {
    test('emits an indexed RTL array and matches its sparse model', () async {
      final reported = <String>{};
      final functor = inferredSynchronousRamFunctor(onViolation: reported.add);
      final rtl = _InferredDevice('inferred_2w2r', functor);
      await rtl.build();
      final steps = <Map<String, int>>[
        for (final cycle in <Map<String, int>>[
          {'reset': 1},
          {
            'we0': 1,
            'we1': 1,
            'wd0': 0x1234,
            'wd1': 0x5678,
            'wm0': 3,
            'wm1': 3
          },
          {'re0': 1, 're1': 1, 'ra1': 1},
          {},
        ]) ...[
          {
            'clk': 0,
            'reset': 0,
            for (final name in rtl.stimulus.keys) name: 0,
            ...cycle
          },
          {'clk': 1},
        ],
        ...randomMiterSteps(rtl, cycles: 90),
      ];
      final vectors = await goldenMiterVectors(rtl, steps,
          select: (step, outputs) => {
                for (final entry in outputs.entries)
                  if (step != 0 &&
                      (entry.key.startsWith('rv') ||
                          outputs[entry.key.replaceFirst('rd', 'rv')] ==
                              LogicValue.one))
                    entry.key:
                        entry.value.isValid ? entry.value.toInt() : entry.value,
              });
      expect(vectors[7].expectedOutputValues,
          {'rv0': 1, 'rv1': 1, 'rd0': 0x1234, 'rd1': 0x5678});
      // The random addresses include the unused eighth word.
      expect(reported, isNotEmpty);
      expect(
          reported, everyElement(endsWith('addresses a word at or above 7')));
      final model = _InferredDevice('model_2w2r', functor.simulationModel);
      await model.build();
      await SimCompare.checkFunctionalVector(model, vectors);
      await checkPackedIcarusVectors(rtl, vectors);
      await checkPackedIcarusVectors(rtl, vectors,
          iverilogExtraArgs: ['-DSYNTHESIS']);
      await checkPackedIcarusVectors(model, vectors);
      final verilog = rtl.dumpSystemVerilog();
      expect(verilog, contains('logic [15:0] words [0:6];'));
      expect(verilog, contains('words[wr_addr_1]'));
      expect(verilog, contains('words[rd_addr_1]'));
      expect(verilog, isNot(contains('module MemoryModel')));
    });

    for (final modeled in [false, true]) {
      test('drops and reports both conflicting writes (model=$modeled)',
          () async {
        final messages = <String>[];
        final inferred =
            inferredSynchronousRamFunctor(onViolation: messages.add);
        final device = _InferredDevice(
            'inferred_conflict', modeled ? inferred.simulationModel : inferred,
            distinctAddresses: false);
        await device.build();
        final steps = [
          for (final cycle in [
            {'reset': 1},
            {'reset': 0, 'we0': 1, 'wa0': 2, 'wd0': 0xa5bc, 'wm0': 3},
            {
              'we0': 1,
              'we1': 1,
              'wa0': 2,
              'wa1': 2,
              'wd0': 0x11,
              'wd1': 0x9944,
              'wm0': 1,
              'wm1': 2,
              're0': 1,
              'ra0': 2,
            },
            {'we0': 0, 'we1': 0},
            {'re0': 0},
          ].indexed) ...[
            {
              'clk': 0,
              if (cycle.$1 == 0)
                for (final port in device.stimulus.keys) port: 0,
              ...cycle.$2,
            },
            {'clk': 1},
          ],
        ];
        final vectors = await goldenMiterVectors(device, steps);
        expect(
            messages, [contains('write ports 0 and 1 address the same word')]);
        for (final vector in [vectors[7], vectors[9]]) {
          expect(vector.expectedOutputValues['rv0'], 1);
          expect(vector.expectedOutputValues['rd0'], 0xa5bc);
        }
      });
    }
  });

  group('Dart RAM contents', () {
    test('restores between flat and differently tiled models', () async {
      const flat = synchronousMemoryModelFunctor;
      final tiled = _smallFlops(minimumEntryCount: 2, minimumDataWidth: 4)
          .simulationModel
          .widthTiled()
          .depthTiled();
      final reverse =
          flat.depthTiled(tileEntryCount: 8).widthTiled(sliceWidth: 6);
      _Bench<Logic> bench(SynchronousMemoryFunctor functor) => _Bench(functor,
          DataPortInterface(10, 5), SynchronousReadDataPortInterface(10, 5),
          entryCount: 9);
      final source = bench(tiled);
      final target = bench(reverse);
      final destination = bench(flat);
      final contents = source.binding.contents!;
      final other = target.binding.contents!;
      final word = LogicValue.ofString('10x1010011');
      target.reset.put(0);
      target.write.en.put(0);
      target.read.en.put(0);
      await source.start();
      await source.step(writeAddr: 3, writeData: 0x16b);
      contents.poke(8, word);
      final saved = contents.stateTransactions
          .transact(StateTransactionRequest.snapshot(transactionId: 1))
          .image!;
      contents.poke(8, LogicValue.ofInt(0, 10));
      other.poke(4, LogicValue.ofInt(0x3ff, 10));
      other.stateTransactions.transact(
          StateTransactionRequest.restore(transactionId: 2, image: saved));
      await target.step(readAddr: 8);
      expect(target.read.valid.value, LogicValue.one);
      expect(target.read.data.value, word);
      expect(other.peek(3).toInt(), 0x16b);
      expect(other.peek(4).toInt(), 0);
      final restored = destination.binding.contents!..restore(other.snapshot());
      expect(restored.peek(8), word);
      expect(restored.peek(3).toInt(), 0x16b);
      expect(() => restored.poke(8, LogicValue.one), throwsArgumentError);
      expect(() => restored.peek(9), throwsRangeError);
      await Simulator.endSimulation();
    });

    testWithMemoryWarnings('preserves uncertainty at unallocated words',
        warnings: [invalidWriteWarning], () async {
      final flat = _smallFlops(maximumEntryCount: null, maximumDataWidth: null)
          .simulationModel;
      final source = _Bench(
          flat.depthTiled(tileEntryCount: 8),
          MaskedDataPortInterface(16, 5),
          SynchronousReadDataPortInterface(16, 5),
          entryCount: 21);
      final target = _Bench(
          flat.depthTiled(tileEntryCount: 16).widthTiled(sliceWidth: 8),
          MaskedDataPortInterface(16, 5),
          SynchronousReadDataPortInterface(16, 5),
          entryCount: 21);
      target.reset.put(0);
      target.write.en.put(0);
      target.read.en.put(0);
      await source.start();
      source.write.en.inject(1);
      source.write.addr.inject(LogicValue.ofString('001x0'));
      source.write.data.inject(0xf0ff);
      (source.write as MaskedDataPortInterface).mask.inject(1);
      await source.clk.nextNegedge;
      source.write.en.inject(0);
      final contents = source.binding.contents!;
      final saved = contents.snapshot();
      final imported = target.binding.contents!..restore(saved);
      for (final address in [4, 6]) {
        final expected = LogicValue.filled(16, LogicValue.x);
        expect(contents.peek(address), expected);
        expect(imported.peek(address), expected);
      }
      for (final address in [0, 5, 7, 8, 20]) {
        expect(contents.peek(address).toInt(), 0);
        expect(imported.peek(address).toInt(), 0);
      }
      await target.step(readAddr: 6);
      expect(target.read.data.value, imported.peek(6));
      await Simulator.endSimulation();
    });

    test('a physical backing has no logical Dart contents handle', () {
      final bench = _Bench(_smallFlops().depthTiled(), DataPortInterface(8, 4),
          SynchronousReadDataPortInterface(8, 4),
          entryCount: 9);
      expect(bench.binding.contents, isNull);
    });

    test('snapshots a deep no-reset memory without walking its addresses', () {
      const depth = 1 << 40;
      final macro = externalSynchronousRamFunctor(
          definitionName: 'logical_ram', supportedReadUnderWrite: {_readFirst});
      SynchronousRamContents build(SynchronousMemoryFunctor functor,
              {int entryCount = depth}) =>
          functor(
                  clk: Logic(),
                  reset: Logic(),
                  writePorts: [DataPortInterface(16, 40)],
                  readPorts: [SynchronousReadDataPortInterface(16, 40)],
                  entryCount: entryCount,
                  readLatency: 1,
                  readUnderWrite: _readFirst,
                  name: 'deep_ram')
              .contents!;
      final source = build(macro.simulationModel);
      final target = build(macro.widthTiled(sliceWidth: 8).simulationModel);
      final word = LogicValue.ofInt(0xa507, 16);
      source.poke(depth - 1, word);
      target.restore(source.snapshot());
      expect(target.peek(depth - 1), word);
      expect(target.peek(depth - 2), LogicValue.filled(16, LogicValue.x));
      expect(
          () => target
              .restore(build(macro.simulationModel, entryCount: 3).snapshot()),
          throwsArgumentError);
      expect(target.peek(depth - 1), word);
    });
  });

  group('a mapped memory keeps the client contract', () {
    test('tiled model matches a flat memory in Dart, Icarus and SystemC',
        () async {
      await checkBackendMiter(
        rtl: _MappedDevice('flat_reference', synchronousRegisterFileFunctor),
        model: () =>
            _MappedDevice('tiled_model', _stack(_smallFlops()).simulationModel),
        select: (module) => module is MemoryModel,
        // Read data is meaningful only with valid: a registered response
        // is unknown until its first read, where the reference reads zero.
        expectations: (step, outputs) => {
          'rv':
              outputs['rv']!.isValid ? outputs['rv']!.toInt() : outputs['rv']!,
          if (outputs['rv'] == LogicValue.one) 'rd': outputs['rd']!.toInt(),
        },
        verify: (built) {
          // Three depth tiles of two width slices each.
          expect(_descendants<MemoryModel>(built), hasLength(6));
          expect(_descendants<SynchronousRegisterFile>(built), isEmpty);
        },
        cycles: 200,
      );
    });

    test('mapped memory and its model agree in Dart, Icarus and SystemC',
        () async {
      await checkBackendMiter(
        rtl: _MappedDevice('mapped_flops', _stack(_smallFlops())),
        model: () => _MappedDevice(
            'mapped_model', _stack(_smallFlops()).simulationModel),
        // Each tile's RAM model is one behavioral SystemC leaf.
        select: (module) => module is SynchronousRamModel,
        verify: (built) =>
            expect(_descendants<SynchronousRamModel>(built), hasLength(6)),
        cycles: 200,
      );
    });

    test('a structured word keeps its schema through the mapping', () async {
      final functor = _smallFlops(maximumDataWidth: null)
          .depthTiled(tileEntryCount: 4)
          .outputRegistered()
          .simulationModel;
      final bench = _Bench<_Word>(
          functor,
          DataPortInterface<_Word>.typed(_Word(), 4),
          SynchronousReadDataPortInterface<_Word>.typed(_Word(), 4),
          entryCount: 11,
          readLatency: 2);
      await bench.start();
      await bench.step(writeAddr: 9, writeData: 0xa5);
      await bench.step(readAddr: 9);
      await bench.step();
      expect(bench.read.valid.value.toBool(), isTrue);
      expect(bench.read.data, isA<_Word>());
      expect(bench.read.data.elements[0].value.toInt(), 0x5);
      expect(bench.read.data.elements[1].value.toInt(), 0xa);
      await Simulator.endSimulation();
    });
  });

  group('the model accepts and refuses what the mapped memory does', () {
    final mapped = _stack(externalSynchronousRamFunctor(
        definitionName: 'macro4x8',
        supportedReadUnderWrite: {_readFirst},
        maximumEntryCount: 4,
        maximumDataWidth: 8,
        maskSegmentWidth: 8));
    final model = mapped.simulationModel;
    final requests = {
      'supported': _request(),
      'two write ports': _request(writePorts: 2),
      'write-first collisions':
          _request(readUnderWrite: SynchronousRamReadUnderWrite.writeFirst),
      'latency below the output stage': _request(readLatency: 1),
      'cleared storage': _request(
          requiredResetBehavior: SynchronousMemoryResetBehavior.clearToZero),
    };
    String? refusal(SynchronousMemoryFunctor functor, String name) {
      try {
        functor.resolve(requests[name]!);
        return null;
      } on Object catch (error) {
        if (error is! ArgumentError) {
          rethrow;
        }
        return '${error.message}'.replaceAll(functor.identity, '<identity>');
      }
    }

    test('with the same reasons', () {
      expect(model.identity, 'macro4x8_model_width8_depth4_oreg1');
      expect(model.capabilities.implementationKind,
          SynchronousMemoryImplementationKind.simulationOnly);
      for (final name in requests.keys) {
        expect(refusal(model, name), refusal(mapped, name), reason: name);
        expect(refusal(mapped, name), name == 'supported' ? isNull : isNotNull,
            reason: name);
      }
      expect(refusal(mapped, 'two write ports'), contains('2 write ports'));
      expect(refusal(mapped, 'latency below the output stage'),
          contains('supported range is 2..'));
    });

    test('through a model memory configuration', () {
      final configured = MemoryConfiguration(
          backing: MemoryBacking.model, sramFunctor: mapped);
      expect(configured.implementationIdentity, model.identity);
      expect(
          configured.resolve(requests['supported']!).identity, model.identity);
      for (final name in requests.keys.skip(1)) {
        expect(() => configured.resolve(requests[name]!), throwsArgumentError,
            reason: name);
        // Without a configured SRAM the unrestricted model is unchanged.
        expect(
            const MemoryConfiguration(backing: MemoryBacking.model)
                .resolve(requests[name]!)
                .identity,
            synchronousMemoryModelFunctor.identity,
            reason: name);
      }
    });

    test('and reports the same restrictions', () {
      final mappedBinding = mapped.resolve(requests['supported']!);
      final modelBinding = model.resolve(requests['supported']!);
      expect(modelBinding.restrictions, mappedBinding.restrictions);
      const expected = 'Geometry: 11 entries of 16 bits on 1 write and 1 '
          'read port(s).\n'
          'Addresses: an enabled access at or above 11 is outside the '
          'contract.\n'
          'Read latency: data and valid follow an enabled read by 2 '
          'cycle(s).\n'
          'Write latency: a write commits 0 cycle(s) after its sampling '
          'edge.\n'
          'Collisions: a read of an address written in the same cycle '
          'returns the data stored before the write.\n'
          'Reset: stored words are unknown until written and are kept '
          'through reset.\n'
          'Masks: a masked write updates only its enabled segments.';
      expect(mappedBinding.restrictions.join('\n'), expected);
      expect(
          mappedBinding.describe(),
          startsWith('Memory implementation macro4x8_width8_depth4_oreg1 '
              '(external):\n  Geometry:'));
      expect(modelBinding.describe(), contains('(simulationOnly):'));
    });

    test('including a mask segment width the macro lacks', () {
      for (final functor in [mapped, model]) {
        expect(
            () => functor(
                clk: Logic(),
                reset: Logic(),
                writePorts: [MaskedDataPortInterface(16, 4, segmentWidth: 4)],
                readPorts: [SynchronousReadDataPortInterface(16, 4)],
                entryCount: 11,
                readLatency: 2,
                readUnderWrite: _readFirst,
                name: 'mem'),
            throwsA(isA<ArgumentError>().having(
                (error) => error.message,
                'message',
                contains('requires 4-bit mask segments; the '
                    'implementation uses 8-bit segments'))),
            reason: functor.identity);
      }
    });
  });

  group('geometry', () {
    List<String> shapes(
      SynchronousMemoryFunctor Function(SynchronousMemoryFunctor) map, {
      int minimumEntryCount = 1,
      int? maximumEntryCount = 4,
      int minimumDataWidth = 1,
      int? maximumDataWidth = 8,
      int dataWidth = 8,
      int addrWidth = 4,
      int entryCount = 11,
    }) {
      final built = <String>[];
      map(_smallFlops(
              minimumEntryCount: minimumEntryCount,
              maximumEntryCount: maximumEntryCount,
              minimumDataWidth: minimumDataWidth,
              maximumDataWidth: maximumDataWidth,
              built: built))(
          clk: Logic(),
          reset: Logic(),
          writePorts: [DataPortInterface(dataWidth, addrWidth)],
          readPorts: [SynchronousReadDataPortInterface(dataWidth, addrWidth)],
          entryCount: entryCount,
          readLatency: 1,
          readUnderWrite: _readFirst,
          name: 'mem');
      return built;
    }

    test('depth tiles receive row addresses and a short last tile', () {
      expect(shapes((leaf) => leaf.depthTiled(tileEntryCount: 4)),
          ['4x8a2', '4x8a2', '3x8a2']);
    });

    test('the last tile respects a minimum depth', () {
      expect(
          shapes((leaf) => leaf.depthTiled(tileEntryCount: 4),
              minimumEntryCount: 4),
          ['4x8a2', '4x8a2', '4x8a2']);
    });

    test('the default tile is the largest power of two that fits', () {
      expect(shapes((leaf) => leaf.depthTiled(), maximumEntryCount: 6),
          ['4x8a2', '4x8a2', '3x8a2']);
      expect(shapes((leaf) => leaf.widthTiled(), dataWidth: 20, entryCount: 4),
          ['4x8a4', '4x8a4', '4x4a4']);
    });

    test('a request that fits is passed through unchanged', () {
      expect(
          shapes(
              (leaf) =>
                  leaf.widthTiled(sliceWidth: 8).depthTiled(tileEntryCount: 4),
              entryCount: 4),
          ['4x8a4']);
    });

    test('width slices are padded to a minimum width', () {
      expect(
          shapes((leaf) => leaf.widthTiled(sliceWidth: 8),
              minimumDataWidth: 8, dataWidth: 20, entryCount: 4),
          ['4x8a4', '4x8a4', '4x8a4']);
    });

    test('a padded slice stores and returns its used bits', () async {
      final bench = _Bench(
          _smallFlops(minimumDataWidth: 8).widthTiled(sliceWidth: 8),
          DataPortInterface(20, 2),
          SynchronousReadDataPortInterface(20, 2),
          entryCount: 4);
      await bench.start();
      await bench.step(writeAddr: 2, writeData: 0xabcde);
      await bench.step(readAddr: 2);
      expect(bench.read.data.value.toInt(), 0xabcde);
      await Simulator.endSimulation();
    });

    test('invalid mappings are rejected', () {
      final leaf = _smallFlops();
      expect(() => leaf.depthTiled(tileEntryCount: 3), throwsArgumentError);
      expect(() => leaf.depthTiled(tileEntryCount: 1), throwsArgumentError);
      expect(() => leaf.depthTiled(tileEntryCount: 8), throwsArgumentError);
      expect(() => leaf.widthTiled(sliceWidth: 16), throwsArgumentError);
      expect(() => leaf.outputRegistered(stages: 0), throwsArgumentError);
      final unbounded =
          _smallFlops(maximumEntryCount: null, maximumDataWidth: null);
      expect(unbounded.depthTiled, throwsArgumentError);
      expect(unbounded.widthTiled, throwsArgumentError);
      expect(
          () => _smallFlops(minimumEntryCount: 4).depthTiled(tileEntryCount: 2),
          throwsArgumentError);
    });

    test('mask segments must align with width slices', () {
      expect(
          () => _smallFlops(maximumDataWidth: 12).widthTiled()(
              clk: Logic(),
              reset: Logic(),
              writePorts: [MaskedDataPortInterface(24, 2)],
              readPorts: [SynchronousReadDataPortInterface(24, 2)],
              entryCount: 4,
              readLatency: 1,
              readUnderWrite: _readFirst,
              name: 'mem'),
          throwsA(isA<ArgumentError>().having((error) => error.message,
              'message', contains('do not align with 12-bit slices'))));
    });

    test('a payload with unpacked dimensions cannot be sliced', () {
      LogicArray word() => LogicArray([2], 8, numUnpackedDimensions: 1);
      expect(
          () => _smallFlops().widthTiled()(
              clk: Logic(),
              reset: Logic(),
              writePorts: [DataPortInterface<LogicArray>.typed(word(), 2)],
              readPorts: [
                SynchronousReadDataPortInterface<LogicArray>.typed(word(), 2)
              ],
              entryCount: 4,
              readLatency: 1,
              readUnderWrite: _readFirst,
              name: 'mem'),
          throwsA(isA<ArgumentError>().having((error) => error.message,
              'message', contains('unpacked dimensions'))));
    });
  });

  group('a deep byte-masked memory over 1K-word macros', () {
    final macro = externalSynchronousRamFunctor(
        definitionName: 'macro1kx64',
        supportedReadUnderWrite: {_readFirst},
        maximumEntryCount: 1024,
        maximumDataWidth: 64,
        maskSegmentWidth: 8);
    final sram = macro.depthTiled().outputRegistered();

    Future<List<ExternalSynchronousRam>> elaborate(int entryCount) async {
      final device = _Shell('deep_$entryCount', (clk, reset) {
        MemoryConfiguration(backing: MemoryBacking.sram, sramFunctor: sram)
            .resolve(SynchronousMemoryRequest(
                dataWidth: 64,
                addrWidth: 15,
                entryCount: entryCount,
                writePortCount: 1,
                readPortCount: 1,
                maskedWritePorts: [true],
                readLatency: 2,
                readUnderWrite: _readFirst))
            .instantiate(
                clk: clk,
                reset: reset,
                writePorts: [MaskedDataPortInterface(64, 15)],
                readPorts: [SynchronousReadDataPortInterface(64, 15)],
                name: 'mem');
      });
      await device.build();
      return _descendants<ExternalSynchronousRam>(device);
    }

    test('uses one macro per contiguous 1K range', () async {
      expect(sram.identity, 'macro1kx64_depth1024_oreg1');
      final macros = await elaborate(32768);
      expect(macros, hasLength(32));
      expect(macros.map((macro) => macro.entryCount).toSet(), {1024});
      expect(macros.map((macro) => macro.readLatency).toSet(), {1});
      expect(macros.first.input('write_addr').width, 10);
      expect(macros.first.input('write_mask').width, 8);
    });

    test('shortens only the last macro', () async {
      expect((await elaborate(3000)).map((macro) => macro.entryCount),
          unorderedEquals([1024, 1024, 952]));
    });
  });

  group('an existing memory consumer', () {
    final mapped = externalSynchronousRamFunctor(
            definitionName: 'macro4x8',
            supportedReadUnderWrite: {_readFirst},
            maximumEntryCount: 4,
            maximumDataWidth: 8)
        .widthTiled()
        .depthTiled()
        .outputRegistered();

    RamLifo<Logic> stack(Logic clk, Logic reset, Logic push, Logic pushData,
            Logic pop, MemoryConfiguration? configuration, String name) =>
        RamLifo<Logic>(
            clk: clk,
            reset: reset,
            push: push,
            pushData: pushData,
            pop: pop,
            depth: 11,
            memoryReadLatency: 2,
            memoryConfiguration: configuration,
            name: name);

    test('maps onto macros through its memory configuration', () async {
      final lifo = stack(
          Logic(),
          Logic(),
          Logic(),
          Logic(width: 16),
          Logic(),
          MemoryConfiguration(backing: MemoryBacking.sram, sramFunctor: mapped),
          'sram_lifo');
      await lifo.build();
      expect(lifo.memoryBinding.identity, 'macro4x8_width8_depth4_oreg1');
      final macros = _descendants<ExternalSynchronousRam>(lifo);
      expect(macros, hasLength(6));
      expect(macros.map((macro) => macro.entryCount),
          unorderedEquals([4, 4, 4, 4, 3, 3]));
      expect(macros.map((macro) => macro.readLatency).toSet(), {1});
    });

    test('behaves the same on the model of its mapped memory', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic(name: 'reset');
      final push = Logic(name: 'push');
      final pop = Logic(name: 'pop');
      final pushData = Logic(name: 'pushData', width: 16);
      final reference =
          stack(clk, reset, push, pushData, pop, null, 'flop_lifo');
      final modeled = stack(
          clk,
          reset,
          push,
          pushData,
          pop,
          MemoryConfiguration(
              backing: MemoryBacking.model, sramFunctor: mapped),
          'model_lifo');
      expect(
          modeled.memoryBinding.identity, 'macro4x8_model_width8_depth4_oreg1');

      Simulator.setMaxSimTime(20000);
      unawaited(Simulator.run());
      reset.inject(1);
      push.inject(0);
      pop.inject(0);
      pushData.inject(0);
      await clk.nextNegedge;
      await clk.nextNegedge;
      reset.inject(0);
      final random = Random(11);
      var tops = 0;
      var deepest = 0;
      for (var cycle = 0; cycle < 600; cycle++) {
        // Alternate filling and draining phases to reach every tile.
        final filling = (cycle ~/ 60).isEven;
        push.inject(random.nextInt(4) < (filling ? 3 : 1) ? 1 : 0);
        pop.inject(random.nextInt(4) < (filling ? 1 : 3) ? 1 : 0);
        pushData.inject(random.nextInt(1 << 16));
        await clk.nextNegedge;
        expect(modeled.canPush.value, reference.canPush.value,
            reason: 'canPush at cycle $cycle');
        expect(modeled.topValid.value, reference.topValid.value,
            reason: 'topValid at cycle $cycle');
        expect(modeled.occupancy.value, reference.occupancy.value,
            reason: 'occupancy at cycle $cycle');
        if (reference.topValid.value.toBool()) {
          tops++;
          expect(modeled.topData.value, reference.topData.value,
              reason: 'topData at cycle $cycle');
        }
        if (reference.occupancy.value.toInt() > deepest) {
          deepest = reference.occupancy.value.toInt();
        }
      }
      await Simulator.endSimulation();
      expect(tops, greaterThan(200));
      expect(deepest, 11);
    });
  });

  group('access checking', () {
    for (final modeled in [false, true]) {
      test(
          'reports and isolates out-of-range accesses '
          '(${modeled ? 'model' : 'mapped'})', () async {
        final messages = <String>[];
        final checked = _smallFlops(maximumEntryCount: 16)
            .accessChecked(onViolation: messages.add);
        final bench = _Bench(modeled ? checked.simulationModel : checked,
            DataPortInterface(8, 3), SynchronousReadDataPortInterface(8, 3),
            entryCount: 6);
        await bench.start();
        expect(messages, isEmpty);

        await bench.step(writeAddr: 5, writeData: 0x55);
        await bench.step(readAddr: 5);
        expect(bench.read.data.value.toInt(), 0x55);
        expect(messages, isEmpty);

        await bench.step(writeAddr: 7, writeData: 0x77);
        expect(
            messages.single,
            'mem_violations: write port 0 address is at or above the entry '
            'count 6');
        await bench.step(readAddr: 6);
        expect(
            messages.last,
            'mem_violations: read port 0 address is at or above the entry '
            'count 6');
        expect(bench.read.valid.value.toBool(), isTrue);
        expect(bench.read.data.value, LogicValue.filled(8, LogicValue.x));

        // A disabled access to an unused address is not a violation.
        await bench.step();
        bench.write.addr.inject(7);
        bench.read.addr.inject(7);
        await bench.clk.nextNegedge;
        expect(bench.read.valid.value.toBool(), isFalse);
        expect(messages, hasLength(2));
        await Simulator.endSimulation();
      });
    }

    test('adds nothing when every address is used', () async {
      final device = _Shell('full', (clk, reset) {
        _smallFlops(maximumEntryCount: 16).accessChecked()(
            clk: clk,
            reset: reset,
            writePorts: [DataPortInterface(8, 3)],
            readPorts: [SynchronousReadDataPortInterface(8, 3)],
            entryCount: 8,
            readLatency: 1,
            readUnderWrite: _readFirst,
            name: 'mem');
      });
      await device.build();
      expect(_descendants<MemoryAccessViolationReporter>(device), isEmpty);
      expect(_descendants<SynchronousRegisterFile>(device), hasLength(1));
    });

    test('model and mapped memory agree in Dart and generated Verilog',
        () async {
      final checked =
          _smallFlops(maximumEntryCount: 16).accessChecked(onViolation: (_) {});
      final mapped = _CheckedDevice('checked_mapped', checked);
      await mapped.build();
      final vectors = await goldenMiterVectors(
          mapped, randomMiterSteps(mapped, cycles: 120));
      expect(
          vectors
              .expand((vector) => vector.expectedOutputValues.values)
              .whereType<LogicValue>(),
          isNotEmpty,
          reason: 'The stimulus must read unused addresses.');
      expect(mapped.dumpSystemVerilog(), contains(r'$error("%m: read port 0'));
      await checkPackedIcarusVectors(mapped, vectors);

      final model = _CheckedDevice('checked_model', checked.simulationModel);
      await model.build();
      await SimCompare.checkFunctionalVector(model, vectors);
      await checkPackedIcarusVectors(model, vectors);
    });

    test('reporter rejects unusable conditions and messages', () {
      MemoryAccessViolationReporter build(Map<String, Logic> violations) =>
          MemoryAccessViolationReporter(Logic(), Logic(), violations);
      expect(() => build({}), throwsArgumentError);
      expect(() => build({'wide': Logic(width: 2)}), throwsArgumentError);
      expect(() => build({'50% "quoted"': Logic()}), throwsArgumentError);
      expect(build({'first': Logic(), 'second': Logic()}).messages,
          ['first', 'second']);
      expect(build({'first': Logic()}).definitionName,
          isNot(build({'other': Logic()}).definitionName));
    });
  });
}
