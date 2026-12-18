// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// banked_memory_mapping_test.dart
// Tests for access promises, single-port macros and banked mappings.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/test/icarus_test_utils.dart';
import 'package:test/test.dart';

import '../backend_miter_utils.dart';

const _readFirst = SynchronousRamReadUnderWrite.readFirst;
const _exclusive = SynchronousMemoryAccess.exclusive();

/// A flop-backed implementation with the port limits of a small macro.
SynchronousMemoryFunctor _flops({
  int? maximumWritePorts = 1,
  int? maximumReadPorts = 1,
  int? maximumEntryCount,
  void Function(SynchronousMemoryAccess access)? onBuild,
}) =>
    SynchronousMemoryFunctor(
        identity: 'flops',
        capabilities: SynchronousMemoryCapabilities(
            supportsMaskedWrites: true,
            supportedReadUnderWrite: {_readFirst},
            resetBehavior: SynchronousMemoryResetBehavior.clearToZero,
            implementationKind:
                SynchronousMemoryImplementationKind.synthesizable,
            maximumWritePorts: maximumWritePorts,
            maximumReadPorts: maximumReadPorts,
            maximumEntryCount: maximumEntryCount),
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
          onBuild?.call(SynchronousMemoryBuildScope.access);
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

SynchronousMemoryFunctor _singlePort({void Function(String)? onViolation}) =>
    externalSinglePortRamFunctor(
        definitionName: 'single_port_macro',
        maximumEntryCount: 64,
        maskSegmentWidth: 4,
        onViolation: onViolation);

SynchronousMemoryRequest _request({
  int writePorts = 1,
  int readPorts = 1,
  int entryCount = 16,
  int bankCount = 1,
  SynchronousMemoryAccess access = const SynchronousMemoryAccess.unrestricted(),
}) =>
    SynchronousMemoryRequest(
        dataWidth: 8,
        addrWidth: 4,
        entryCount: entryCount,
        writePortCount: writePorts,
        readPortCount: readPorts,
        maskedWritePorts: List.filled(writePorts, false),
        readLatency: 1,
        readUnderWrite: _readFirst,
        bankCount: bankCount,
        access: access);

String? _refusal(
    SynchronousMemoryFunctor functor, SynchronousMemoryRequest request) {
  try {
    functor.resolve(request);
    return null;
  } on Object catch (error) {
    if (error is! ArgumentError) {
      rethrow;
    }
    return '${error.message}';
  }
}

List<T> _descendants<T extends Module>(Module module) => [
      for (final child in module.subModules) ...[
        if (child is T) child,
        ..._descendants<T>(child),
      ],
    ];

/// A module that builds memory hardware from its clock and reset.
class _Shell extends Module {
  _Shell(String name, void Function(Logic clk, Logic reset) build)
      : super(name: name, definitionName: name) {
    build(addInput('clk', Logic()), addInput('reset', Logic()));
  }
}

/// Drives the ports of a memory with eight-bit words and four-bit addresses.
class _Bench {
  final Logic clk = SimpleClockGenerator(10).clk;
  final Logic reset = Logic(name: 'reset');
  final List<DataPortInterface> writes;
  final List<SynchronousReadDataPortInterface> reads;

  _Bench({int writePorts = 1, int readPorts = 1, bool masked = false})
      : writes = List.generate(
            writePorts,
            (_) => masked
                ? MaskedDataPortInterface(8, 4, segmentWidth: 4)
                : DataPortInterface(8, 4)),
        reads = List.generate(
            readPorts, (_) => SynchronousReadDataPortInterface(8, 4));

  Future<void> start() async {
    Simulator.setMaxSimTime(4000);
    unawaited(Simulator.run());
    reset.inject(1);
    await step();
    await step();
    reset.inject(0);
  }

  /// Advances one cycle. [write] maps a write port to its address and data,
  /// and [read] maps a read port to its address.
  Future<void> step(
      {Map<int, (int, int)> write = const {},
      Map<int, int> read = const {},
      int mask = 3}) async {
    for (final (index, port) in writes.indexed) {
      port.en.inject(write.containsKey(index) ? 1 : 0);
      port.addr.inject(write[index]?.$1 ?? 0);
      port.data.inject(write[index]?.$2 ?? 0);
      if (port is MaskedDataPortInterface) {
        port.mask.inject(mask);
      }
    }
    for (final (index, port) in reads.indexed) {
      port.en.inject(read.containsKey(index) ? 1 : 0);
      port.addr.inject(read[index] ?? 0);
    }
    await clk.nextNegedge;
  }

  LogicValue data(int port) => reads[port].data.value;
  bool valid(int port) => reads[port].valid.value.toBool();
}

final _unknown = LogicValue.filled(8, LogicValue.x);

/// A 16-entry memory with two write and two read ports.
///
/// When ports are kept apart, the second port of each kind always addresses
/// a different one of four low-address-bit banks than the first.
class _TwoPortDevice extends MiterDevice {
  _TwoPortDevice(
      super.name,
      List<Logic> Function(
              Logic clk,
              Logic reset,
              List<DataPortInterface> writes,
              List<SynchronousReadDataPortInterface> reads)
          build,
      {bool keepApart = true}) {
    Logic second(Logic raw, Logic first) => keepApart
        ? [raw.getRange(2), first.getRange(0, 2) ^ Const(1, width: 2)].concat()
        : raw;
    final writeAddr = stimulate('wa0', 4);
    final readAddr = stimulate('ra0', 4);
    final writes = [
      DataPortInterface(8, 4)
        ..en.gets(stimulate('we0', 1))
        ..addr.gets(writeAddr)
        ..data.gets(stimulate('wd0', 8)),
      DataPortInterface(8, 4)
        ..en.gets(stimulate('we1', 1))
        ..addr.gets(second(stimulate('wa1', 4), writeAddr))
        ..data.gets(stimulate('wd1', 8)),
    ];
    final reads = [
      SynchronousReadDataPortInterface(8, 4)
        ..en.gets(stimulate('re0', 1))
        ..addr.gets(readAddr),
      SynchronousReadDataPortInterface(8, 4)
        ..en.gets(stimulate('re1', 1))
        ..addr.gets(second(stimulate('ra1', 4), readAddr)),
    ];
    final grants = build(clk, reset, writes, reads);
    for (final (index, read) in reads.indexed) {
      observe('rd$index', read.data);
      observe('rv$index', read.valid);
    }
    for (final (index, grant) in grants.indexed) {
      observe('grant$index', grant);
    }
  }
}

/// An 11-entry memory with one write and one read port.
class _OnePortDevice extends MiterDevice {
  _OnePortDevice(
      super.name,
      void Function(Logic clk, Logic reset, DataPortInterface write,
              SynchronousReadDataPortInterface read)
          build) {
    Logic address(String name) {
      final raw = stimulate(name, 4);
      return mux(raw.gte(Const(11, width: 4)), raw - Const(8, width: 4), raw);
    }

    final write = MaskedDataPortInterface(8, 4, segmentWidth: 4)
      ..en.gets(stimulate('we', 1))
      ..addr.gets(address('wa'))
      ..data.gets(stimulate('wd', 8))
      ..mask.gets(stimulate('wm', 2));
    final read = SynchronousReadDataPortInterface(8, 4)
      ..en.gets(stimulate('re', 1))
      ..addr.gets(address('ra'));
    build(clk, reset, write, read);
    observe('rd', read.data);
    observe('rv', read.valid);
  }
}

// Read data is meaningful only with valid.
Map<String, Object> _validData(int step, Map<String, LogicValue> outputs) => {
      for (final output in outputs.entries)
        if (!output.key.startsWith('rd') ||
            outputs[output.key.replaceFirst('rd', 'rv')] == LogicValue.one)
          output.key:
              output.value.isValid ? output.value.toInt() : output.value,
    };

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  group('access promises', () {
    test('bound the accesses a client can enable', () {
      const unrestricted = SynchronousMemoryAccess.unrestricted();
      expect(unrestricted.demand(readPorts: 2, writePorts: 1),
          (reads: 2, writes: 1, accesses: 3));
      expect(_exclusive.demand(readPorts: 2, writePorts: 1),
          (reads: 1, writes: 1, accesses: 1));
      expect(
          const SynchronousMemoryAccess.atMost(reads: 1)
              .demand(readPorts: 2, writePorts: 2),
          (reads: 1, writes: 2, accesses: 3));
      const banks = SynchronousMemoryAccess.distinctBanks(4);
      expect(banks.demand(readPorts: 2, writePorts: 2).accesses, 4);
      expect(banks.limitsOnly, unrestricted);
      expect(_exclusive.limitsOnly, _exclusive);
      expect(banks, const SynchronousMemoryAccess.distinctBanks(4));
      expect(banks, isNot(const SynchronousMemoryAccess.distinctBanks(2)));
      expect(unrestricted.description, isNull);
      expect(_exclusive.description, 'at most 1 access(es) in total per cycle');
      expect(
          banks.description,
          'no two writes and no two reads in one cycle address the same of 4 '
          'lowAddressBits bank(s)');
    });

    test('are required by an implementation that serves fewer accesses', () {
      final functor = _singlePort();
      expect(
          _refusal(functor, _request()),
          contains('serves 1 accesses in one cycle, and the request may '
              'enable 2'));
      expect(_refusal(functor, _request(access: _exclusive)), isNull);
      expect(_refusal(functor.simulationModel, _request()), isNotNull);
      expect(_refusal(functor.simulationModel, _request(access: _exclusive)),
          isNull);
      expect(
          functor.resolve(_request(access: _exclusive)).restrictions,
          contains('Accesses: the client enables at most 1 access(es) in '
              'total per cycle.'));
    });

    test('can be stated for a client by the integrator', () {
      final promised = _singlePort().withAccessPromise(_exclusive);
      expect(promised.identity, 'single_port_macro_promised');
      expect(_refusal(promised, _request()), isNull);
      expect(promised.simulationModel.identity,
          'single_port_macro_model_promised');
      // A promise that is not enough is still refused.
      expect(
          _refusal(
              _singlePort().withAccessPromise(
                  const SynchronousMemoryAccess.atMost(reads: 1)),
              _request()),
          contains('serves 1 accesses'));
    });

    test('reach the builder, and keep only limits through depth tiling', () {
      final seen = <SynchronousMemoryAccess>[];
      void build(SynchronousMemoryFunctor functor,
              SynchronousMemoryAccess access) =>
          functor(
              clk: Logic(),
              reset: Logic(),
              writePorts: [DataPortInterface(8, 4)],
              readPorts: [SynchronousReadDataPortInterface(8, 4)],
              entryCount: 16,
              readLatency: 1,
              readUnderWrite: _readFirst,
              access: access,
              name: 'mem');
      const banks = SynchronousMemoryAccess.distinctBanks(4);
      build(_flops(onBuild: seen.add), banks);
      build(_flops(onBuild: seen.add).accessChecked(), _exclusive);
      build(
          _flops(maximumEntryCount: 8, onBuild: seen.add).depthTiled(), banks);
      // An integrator's promise replaces the one the client did not state.
      build(_flops(onBuild: seen.add).withAccessPromise(_exclusive),
          const SynchronousMemoryAccess.unrestricted());
      expect(seen, [
        banks,
        _exclusive,
        const SynchronousMemoryAccess.unrestricted(),
        const SynchronousMemoryAccess.unrestricted(),
        _exclusive,
      ]);
      expect(SynchronousMemoryBuildScope.request, isNull);
    });

    test('a flat implementation refuses a banked request', () {
      for (final functor in [
        synchronousRegisterFileFunctor,
        synchronousMemoryModelFunctor,
        _flops(),
      ]) {
        expect(_refusal(functor, _request(bankCount: 4)),
            contains('requires 4 banks; supported range is 1..1'),
            reason: functor.identity);
      }
    });
  });

  group('a single-port macro', () {
    test('binds both ports to its shared port', () async {
      final device = _Shell('single_port_shell', (clk, reset) {
        _singlePort()(
            clk: clk,
            reset: reset,
            writePorts: [MaskedDataPortInterface(8, 4, segmentWidth: 4)],
            readPorts: [SynchronousReadDataPortInterface(8, 4)],
            entryCount: 16,
            readLatency: 2,
            readUnderWrite: SynchronousRamReadUnderWrite.undefined,
            access: _exclusive,
            name: 'mem');
      });
      await device.build();
      final macro =
          _descendants<ExternalSinglePortSynchronousRam>(device).single;
      expect(macro.inputs.keys,
          ['clk', 'en', 'write_en', 'addr', 'write_data', 'write_mask']);
      expect(macro.outputs.keys, ['read_data']);
      expect(macro.input('addr').width, 4);
      expect(macro.input('write_mask').width, 2);
      expect(macro.parameters, {
        'DEPTH': '16',
        'WIDTH': '8',
        'READ_LATENCY': '2',
        'MASK_WIDTH': '2',
      });
      expect(_descendants<MemoryAccessViolationReporter>(device), hasLength(1));
    });

    test('model reads, writes, and isolates a shared-cycle violation',
        () async {
      final messages = <String>[];
      final bench = _Bench();
      _singlePort(onViolation: messages.add).simulationModel(
          clk: bench.clk,
          reset: bench.reset,
          writePorts: bench.writes,
          readPorts: bench.reads,
          entryCount: 16,
          readLatency: 1,
          readUnderWrite: _readFirst,
          access: _exclusive,
          name: 'mem');
      await bench.start();
      await bench.step(write: {0: (3, 0x33)});
      await bench.step(read: {0: 3});
      expect(bench.data(0).toInt(), 0x33);
      expect(messages, isEmpty);

      await bench.step(write: {0: (3, 0x44)}, read: {0: 3});
      expect(
          messages.single,
          'mem_violations: a read and a write are enabled in one cycle on a '
          'memory with one shared port');
      expect(bench.valid(0), isTrue);
      expect(bench.data(0), _unknown);
      // The offending write did not reach the memory.
      await bench.step(read: {0: 3});
      expect(bench.data(0).toInt(), 0x33);
      await Simulator.endSimulation();
    });

    test('model matches in Dart and generated Verilog', () async {
      final device = _OnePortDevice('single_port_model', (clk, reset, w, r) {
        _singlePort(onViolation: (_) {}).simulationModel(
            clk: clk,
            reset: reset,
            writePorts: [w],
            readPorts: [r],
            entryCount: 11,
            readLatency: 2,
            readUnderWrite: _readFirst,
            access: _exclusive,
            name: 'mem');
      });
      await device.build();
      final vectors = await goldenMiterVectors(
          device, randomMiterSteps(device, cycles: 160));
      final values =
          vectors.expand((vector) => vector.expectedOutputValues.values);
      expect(values.whereType<int>().any((value) => value > 1), isTrue);
      expect(values.whereType<LogicValue>(), isNotEmpty);
      await checkPackedIcarusVectors(device, vectors);
    });
  });

  group('a banked mapping', () {
    const banks = SynchronousMemoryAccess.distinctBanks(4);
    List<Logic> build(
        SynchronousMemoryFunctor functor,
        Logic clk,
        Logic reset,
        List<DataPortInterface> writes,
        List<SynchronousReadDataPortInterface> reads,
        {SynchronousMemoryAccess access = banks}) {
      functor(
          clk: clk,
          reset: reset,
          writePorts: writes,
          readPorts: reads,
          entryCount: 16,
          readLatency: 1,
          readUnderWrite: _readFirst,
          access: access,
          name: 'mem');
      return const [];
    }

    test('needs a promise when ports share a bank port', () {
      final banked = _flops().banked(bankCount: 4);
      expect(banked.identity, 'flops_banks4_lowAddressBits');
      expect(
          _refusal(banked, _request(writePorts: 2, readPorts: 2)),
          contains('2 write and 2 read port(s) need the request to promise '
              'SynchronousMemoryAccess.distinctBanks(4, mapping: '
              'lowAddressBits) or fewer accesses'));
      expect(
          _refusal(
              banked, _request(writePorts: 2, readPorts: 2, access: banks)),
          isNull);
      // A promise for another bank count does not apply.
      expect(
          _refusal(
              banked,
              _request(
                  writePorts: 2,
                  readPorts: 2,
                  access: const SynchronousMemoryAccess.distinctBanks(2))),
          isNotNull);
      // One port of each kind never shares, and neither do banks that
      // accept every port.
      expect(_refusal(banked, _request()), isNull);
      expect(
          _refusal(
              _flops(maximumWritePorts: null, maximumReadPorts: null)
                  .banked(bankCount: 4),
              _request(writePorts: 2, readPorts: 2)),
          isNull);
      // A single-port bank also keeps reads apart from writes.
      final single = _singlePort().banked(bankCount: 2);
      expect(
          _refusal(single, _request()),
          contains('distinctBanks(2, mapping: lowAddressBits, '
              'acrossReadsAndWrites: true)'));
      expect(
          _refusal(
              single,
              _request(
                  access: const SynchronousMemoryAccess.distinctBanks(2,
                      acrossReadsAndWrites: true))),
          isNull);
      expect(_refusal(single, _request(access: _exclusive)), isNull);
      expect(() => _flops().banked(bankCount: 0), throwsArgumentError);
      expect(_refusal(_flops().banked(bankCount: 3), _request()),
          contains('power of two'));
    });

    test('two-port memory over one-port banks matches a flat memory', () async {
      await checkBackendMiter(
        rtl: _TwoPortDevice(
            'flat_two_port',
            (clk, reset, writes, reads) => build(
                synchronousRegisterFileFunctor, clk, reset, writes, reads)),
        model: () => _TwoPortDevice(
            'banked_two_port_model',
            (clk, reset, writes, reads) => build(
                _flops().banked(bankCount: 4).simulationModel,
                clk,
                reset,
                writes,
                reads)),
        select: (module) =>
            module is SynchronousRamModel ||
            module is MemoryAccessViolationReporter,
        verify: (built) {
          final models = _descendants<SynchronousRamModel>(built);
          expect(models, hasLength(4));
          expect(models.map((model) => model.numWrites).toSet(), {1});
          expect(models.map((model) => model.numReads).toSet(), {1});
          expect(models.map((model) => model.addrWidth).toSet(), {2});
        },
        cycles: 240,
      );
    });

    test('mapped banks and their model agree across backends', () async {
      await checkBackendMiter(
        rtl: _TwoPortDevice(
            'banked_two_port',
            (clk, reset, writes, reads) => build(
                _flops().banked(bankCount: 4), clk, reset, writes, reads)),
        model: () => _TwoPortDevice(
            'banked_two_port_leaves',
            (clk, reset, writes, reads) => build(
                _flops().banked(bankCount: 4).simulationModel,
                clk,
                reset,
                writes,
                reads)),
        select: (module) =>
            module is MemoryModel || module is MemoryAccessViolationReporter,
        cycles: 240,
      );
    });

    for (final modeled in [false, true]) {
      test(
          'isolates and reports a broken promise '
          '(${modeled ? 'model' : 'mapped'})', () async {
        final messages = <String>[];
        final banked = _flops().banked(bankCount: 4, onViolation: messages.add);
        final bench = _Bench(writePorts: 2, readPorts: 2);
        build(modeled ? banked.simulationModel : banked, bench.clk, bench.reset,
            bench.writes, bench.reads);
        await bench.start();
        await bench.step(write: {0: (1, 0x11), 1: (2, 0x22)});
        await bench.step(read: {0: 2, 1: 1});
        expect([bench.data(0).toInt(), bench.data(1).toInt()], [0x22, 0x11]);
        expect(messages, isEmpty);

        // Addresses 1 and 5 are both in bank 1.
        await bench.step(write: {0: (1, 0xaa), 1: (5, 0xbb)});
        expect(messages, hasLength(2));
        for (final port in [0, 1]) {
          expect(
              messages[port],
              'mem_violations: write port $port addresses a bank that '
              'another access uses in the same cycle');
        }
        await bench.step(read: {0: 1, 1: 5});
        expect(messages, hasLength(4));
        expect(messages.last, contains('read port 1'));
        expect([bench.valid(0), bench.valid(1)], [isTrue, isTrue]);
        expect([bench.data(0), bench.data(1)], [_unknown, _unknown]);
        // Neither write reached the bank.
        await bench.step(read: {0: 1});
        expect(bench.data(0).toInt(), 0x11);
        // A read and a write to one bank use separate ports.
        await bench.step(write: {0: (9, 0x99)}, read: {0: 5});
        expect(bench.valid(0), isTrue);
        expect(messages, hasLength(4));
        await Simulator.endSimulation();
      });
    }

    test('single-port banks serve a read and a write in different banks',
        () async {
      final messages = <String>[];
      final bench = _Bench();
      build(
          _singlePort(onViolation: messages.add)
              .banked(bankCount: 2, onViolation: messages.add)
              .simulationModel,
          bench.clk,
          bench.reset,
          bench.writes,
          bench.reads,
          access: const SynchronousMemoryAccess.distinctBanks(2,
              acrossReadsAndWrites: true));
      await bench.start();
      await bench.step(write: {0: (4, 0x44)});
      // Address 7 is in bank 1 and address 4 in bank 0.
      await bench.step(write: {0: (7, 0x77)}, read: {0: 4});
      expect(bench.data(0).toInt(), 0x44);
      await bench.step(read: {0: 7});
      expect(bench.data(0).toInt(), 0x77);
      expect(messages, isEmpty);

      // Addresses 4 and 6 share bank 0, which has one port.
      await bench.step(write: {0: (6, 0x66)}, read: {0: 4});
      expect(messages, hasLength(2));
      expect(bench.valid(0), isTrue);
      expect(bench.data(0), _unknown);
      await Simulator.endSimulation();
    });

    test('high address bits give each bank a contiguous range', () async {
      final built = <int>[];
      final device = _Shell('contiguous_banks', (clk, reset) {
        SynchronousMemoryFunctor(
                    identity: 'recording',
                    capabilities: synchronousRegisterFileFunctor.capabilities,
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
                      built.add(entryCount);
                      expect(writePorts.single.addrWidth, 2);
                    })
                .banked(
                    bankCount: 3,
                    mapping: SynchronousMemoryBankMapping.highAddressBits)(
            clk: clk,
            reset: reset,
            writePorts: [DataPortInterface(8, 4)],
            readPorts: [SynchronousReadDataPortInterface(8, 4)],
            entryCount: 11,
            readLatency: 1,
            readUnderWrite: _readFirst,
            name: 'mem');
      });
      await device.build();
      expect(built, [4, 4, 3]);
    });
  });

  group('BankedSynchronousMemory', () {
    final macro = externalSynchronousRamFunctor(
        definitionName: 'macro1kx64',
        supportedReadUnderWrite: {_readFirst},
        maximumEntryCount: 1024,
        maximumDataWidth: 64,
        maskSegmentWidth: 8);

    BankedSynchronousMemory deep(
            {SynchronousMemoryFunctor? memoryFunctor,
            MemoryConfiguration? memoryConfiguration}) =>
        BankedSynchronousMemory(
          Logic(),
          Logic(),
          [MaskedDataPortInterface(64, 15)],
          [SynchronousReadDataPortInterface(64, 15)],
          entryCount: 32768,
          bankCount: 32,
          bankMapping: SynchronousMemoryBankMapping.highAddressBits,
          independentReadWritePorts: true,
          memoryFunctor: memoryFunctor,
          memoryConfiguration: memoryConfiguration,
          outputStages: 1,
        );

    test('builds a deep memory from 1K macros in contiguous banks', () async {
      final memory = deep(memoryFunctor: macro);
      await memory.build();
      expect(memory.readLatency, 2);
      expect(memory.bankReadLatency, 1);
      final macros = _descendants<ExternalSynchronousRam>(memory);
      expect(macros, hasLength(32));
      expect(macros.map((bank) => bank.entryCount).toSet(), {1024});
      expect(macros.map((bank) => bank.readLatency).toSet(), {1});
      expect(macros.first.input('write_addr').width, 10);
      expect(macros.first.input('write_mask').width, 8);
      // One write and one read port with separate bank ports never compete.
      expect(_descendants<MemoryBankAdmission>(memory), isEmpty);
    });

    test('selects a configured backing for one bank, not the whole memory',
        () async {
      final mapped = deep(
          memoryConfiguration: MemoryConfiguration(
              backing: MemoryBacking.sram, sramFunctor: macro));
      await mapped.build();
      expect(_descendants<ExternalSynchronousRam>(mapped), hasLength(32));
      final modeled = deep(
          memoryConfiguration: MemoryConfiguration(
              backing: MemoryBacking.model, sramFunctor: macro));
      await modeled.build();
      expect(modeled.memoryFunctor.identity, 'macro1kx64_model');
      expect(_descendants<SynchronousRamModel>(modeled), hasLength(32));
      // A macro too shallow for a bank is refused with the reason.
      expect(
          () => deep(
              memoryConfiguration: MemoryConfiguration(
                  backing: MemoryBacking.sram,
                  sramFunctor: externalSynchronousRamFunctor(
                      definitionName: 'macro512',
                      supportedReadUnderWrite: {_readFirst},
                      maximumEntryCount: 512,
                      maskSegmentWidth: 8))),
          throwsA(isA<ArgumentError>().having((error) => error.message,
              'message', contains('requires entry count 1024'))));
    });

    for (final independent in [false, true]) {
      test(
          'a read and a write to one bank '
          '${independent ? 'proceed with independent ports' : 'compete by '
              'default'}', () async {
        final bench = _Bench();
        final memory = BankedSynchronousMemory(
            bench.clk, bench.reset, bench.writes, bench.reads,
            entryCount: 16,
            bankCount: 4,
            independentReadWritePorts: independent);
        List<int> grants() => [
              for (final grant in memory.admissionGrants) grant.value.toInt(),
            ];
        await bench.start();
        await bench.step(write: {0: (0, 0x10)});
        // Addresses 4 and 0 are different rows of bank 0.
        await bench.step(write: {0: (4, 0x44)}, read: {0: 0});
        expect(bench.valid(0), independent);
        if (independent) {
          expect(bench.data(0).toInt(), 0x10);
        }
        bench.writes.single.en.inject(1);
        bench.writes.single.addr.inject(4);
        bench.reads.single.en.inject(1);
        bench.reads.single.addr.inject(0);
        await bench.clk.nextPosedge;
        expect(grants(), independent ? [1, 1] : [0, 0]);
        // Different banks never compete.
        bench.reads.single.addr.inject(1);
        await bench.clk.nextPosedge;
        expect(grants(), [1, 1]);
        await Simulator.endSimulation();
      });
    }

    test('contiguous banks with an output stage match a flat memory', () async {
      await checkBackendMiter(
        rtl: _OnePortDevice(
            'flat_one_port',
            (clk, reset, write, read) => synchronousRegisterFileFunctor(
                clk: clk,
                reset: reset,
                writePorts: [write],
                readPorts: [read],
                entryCount: 11,
                readLatency: 2,
                readUnderWrite: _readFirst,
                name: 'mem')),
        model: () => _OnePortDevice(
            'contiguous_banks',
            (clk, reset, write, read) => BankedSynchronousMemory(
                clk, reset, [write], [read],
                entryCount: 11,
                bankCount: 3,
                bankMapping: SynchronousMemoryBankMapping.highAddressBits,
                independentReadWritePorts: true,
                outputStages: 1,
                memoryFunctor: synchronousRegisterFileFunctor.simulationModel)),
        select: (module) => module is SynchronousRamModel,
        expectations: _validData,
        verify: (built) {
          final banks = _descendants<SynchronousRamModel>(built);
          expect(
              banks.map((bank) => bank.entryCount), unorderedEquals([4, 4, 3]));
          expect(banks.map((bank) => bank.addrWidth).toSet(), {2});
        },
        cycles: 240,
      );
    });

    test('masked concurrent accesses to a partial bank respect read-first',
        () async {
      final bench = _Bench(masked: true);
      final memory = BankedSynchronousMemory(
          bench.clk, bench.reset, bench.writes, bench.reads,
          entryCount: 10,
          bankCount: 3,
          bankMapping: SynchronousMemoryBankMapping.highAddressBits,
          independentReadWritePorts: true,
          outputStages: 1);
      expect(memory.readLatency, 2);
      await bench.start();
      await bench.step(write: {0: (9, 0xa5)});
      // Different rows in the short last bank proceed together.
      await bench.step(write: {0: (8, 0x11)}, read: {0: 9});
      // A same-row masked write returns the old word under read-first.
      await bench.step(write: {0: (9, 0x3c)}, read: {0: 9}, mask: 1);
      expect(bench.valid(0), isTrue);
      expect(bench.data(0).toInt(), 0xa5);
      await bench.step(read: {0: 9});
      expect(bench.valid(0), isTrue);
      expect(bench.data(0).toInt(), 0xa5);
      await bench.step();
      expect(bench.valid(0), isTrue);
      expect(bench.data(0).toInt(), 0xac);
      await Simulator.endSimulation();
    });

    group('several ports share one-port banks under arbitration', () {
      BankedSynchronousMemory memory(
              Logic clk,
              Logic reset,
              List<DataPortInterface> writes,
              List<SynchronousReadDataPortInterface> reads,
              SynchronousMemoryFunctor functor) =>
          BankedSynchronousMemory(clk, reset, writes, reads,
              entryCount: 16,
              bankCount: 4,
              bankConflictPolicy:
                  SynchronousMemoryBankConflictPolicy.lowestPortWins,
              independentReadWritePorts: true,
              memoryFunctor: functor);

      test('granting the lowest port of each kind', () async {
        final bench = _Bench(writePorts: 2, readPorts: 2);
        final dut =
            memory(bench.clk, bench.reset, bench.writes, bench.reads, _flops());
        List<int> grants() => [
              for (final grant in dut.admissionGrants) grant.value.toInt(),
            ];
        await bench.start();
        // Different banks: every request is served.
        await bench.step(write: {0: (1, 0x11), 1: (2, 0x22)});
        await bench.step(read: {0: 2, 1: 1});
        expect([bench.data(0).toInt(), bench.data(1).toInt()], [0x22, 0x11]);

        // Addresses 1 and 5 share bank 1: the lower port wins.
        for (final (index, port) in bench.writes.indexed) {
          port.en.inject(1);
          port.addr.inject(index == 0 ? 5 : 1);
          port.data.inject(index == 0 ? 0x55 : 0xee);
        }
        for (final (index, port) in bench.reads.indexed) {
          port.en.inject(1);
          port.addr.inject(index == 0 ? 1 : 5);
        }
        await bench.clk.nextPosedge;
        expect(grants(), [1, 0, 1, 0]);
        await bench.clk.nextNegedge;
        expect([bench.valid(0), bench.valid(1)], [isTrue, isFalse]);
        expect(bench.data(0).toInt(), 0x11);
        await bench.step(read: {0: 5, 1: 2});
        expect([bench.data(0).toInt(), bench.data(1).toInt()], [0x55, 0x22]);
        await Simulator.endSimulation();
      });

      test('matching its model across backends', () async {
        await checkBackendMiter(
          rtl: _TwoPortDevice(
              'arbitrated_banks',
              (clk, reset, writes, reads) =>
                  memory(clk, reset, writes, reads, _flops()).admissionGrants,
              keepApart: false),
          model: () => _TwoPortDevice(
              'arbitrated_banks_model',
              (clk, reset, writes, reads) =>
                  memory(clk, reset, writes, reads, _flops().simulationModel)
                      .admissionGrants,
              keepApart: false),
          select: (module) => module is SynchronousRamModel,
          cycles: 240,
        );
      });
    });

    test('single-port banks keep one access per bank', () async {
      final messages = <String>[];
      final bench = _Bench();
      final memory = BankedSynchronousMemory(
          bench.clk, bench.reset, bench.writes, bench.reads,
          entryCount: 16,
          bankCount: 2,
          memoryFunctor:
              _singlePort(onViolation: messages.add).simulationModel);
      await bench.start();
      await bench.step(write: {0: (4, 0x44)});
      // Address 7 is in bank 1 and address 4 in bank 0.
      await bench.step(write: {0: (7, 0x77)}, read: {0: 4});
      expect(bench.data(0).toInt(), 0x44);
      // Addresses 6 and 4 share bank 0: both are denied, not corrupted.
      await bench.step(write: {0: (6, 0x66)}, read: {0: 4});
      expect(bench.valid(0), isFalse);
      await bench.step(read: {0: 7});
      expect(bench.data(0).toInt(), 0x77);
      expect(messages, isEmpty);
      expect(memory.independentReadWritePorts, isFalse);
      await Simulator.endSimulation();

      expect(
          () => BankedSynchronousMemory(
              Logic(),
              Logic(),
              [DataPortInterface(8, 4)],
              [SynchronousReadDataPortInterface(8, 4)],
              entryCount: 16,
              bankCount: 2,
              independentReadWritePorts: true,
              memoryFunctor: _singlePort()),
          throwsA(isA<ArgumentError>().having((error) => error.message,
              'message', contains('not independent'))));
    });

    test('rejects unusable geometry', () {
      BankedSynchronousMemory build(
              {int entryCount = 9,
              int bankCount = 3,
              int outputStages = 0,
              SynchronousMemoryBankMapping mapping =
                  SynchronousMemoryBankMapping.highAddressBits}) =>
          BankedSynchronousMemory(Logic(), Logic(), [DataPortInterface(8, 4)],
              [SynchronousReadDataPortInterface(8, 4)],
              entryCount: entryCount,
              bankCount: bankCount,
              bankMapping: mapping,
              outputStages: outputStages);
      expect(build().bankCount, 3);
      expect(() => build(outputStages: -1), throwsArgumentError);
      // Seven two-row banks would leave the last bank empty.
      expect(() => build(bankCount: 7), throwsArgumentError);
      expect(() => build(mapping: SynchronousMemoryBankMapping.lowAddressBits),
          throwsArgumentError);
      expect(() => build(bankCount: 10), throwsArgumentError);
    });
  });

  group('high-address-bit bank mapping', () {
    const high = SynchronousMemoryBankMapping.highAddressBits;
    test('software layout matches the topology and preserves balanced layout',
        () {
      for (final (entryCount, bankCount) in [
        (10, 3),
        (16, 4),
        (8, 8),
        (11, 1),
      ]) {
        final topology = SynchronousMemoryBankTopology(
            bankCount: bankCount, entryCount: entryCount, mapping: high)
          ..validate();
        final layout = BankedMemoryLayout(
            entryCount: entryCount,
            bankCount: bankCount,
            policy: MemoryBankingPolicy.highAddressBits);
        for (var bank = 0; bank < bankCount; bank++) {
          expect(layout.bankEntryCount(bank), topology.bankEntryCount(bank));
        }
        for (var index = 0; index < entryCount; index++) {
          final coordinate = layout.coordinateOf(index);
          expect(coordinate.bank, topology.bankForAddress(index));
          expect(coordinate.row, topology.rowForAddress(index));
          expect(layout.flatIndex(bank: coordinate.bank, row: coordinate.row),
              index);
        }
      }

      BankedMemoryLayout layout(MemoryBankingPolicy policy) =>
          BankedMemoryLayout(entryCount: 10, bankCount: 3, policy: policy);
      expect([
        for (var bank = 0; bank < 3; bank++)
          layout(MemoryBankingPolicy.contiguous).bankEntryCount(bank)
      ], [
        4,
        3,
        3
      ]);
      final highLayout = layout(MemoryBankingPolicy.highAddressBits);
      expect([
        for (var bank = 0; bank < 3; bank++) highLayout.bankEntryCount(bank)
      ], [
        4,
        4,
        2
      ]);
      expect(highLayout.coordinateOf(7),
          const BankedMemoryCoordinate(bank: 1, row: 3));
      expect(highLayout.indicesInBank(2), [8, 9]);
      expect(() => highLayout.flatIndex(bank: 2, row: 2), throwsRangeError);
      expect(() => highLayout.coordinateOf(10), throwsRangeError);
      expect(
          () => BankedMemoryLayout(
              entryCount: 9,
              bankCount: 7,
              policy: MemoryBankingPolicy.highAddressBits),
          throwsArgumentError);
    });

    for (final (addressWidth, bankCount, depth) in [
      (4, 3, 11),
      (4, 4, 16),
      (5, 3, 9),
      (3, 8, 8),
      (4, 1, 11),
    ]) {
      test(
          'every $addressWidth-bit address maps as the topology does for '
          '$bankCount banks of $depth entries', () async {
        final mapper = BankAddressMapper(Logic(width: addressWidth),
            bankCount: bankCount, entryCount: depth, mapping: high);
        await mapper.build();
        final topology = SynchronousMemoryBankTopology(
            bankCount: bankCount, mapping: high, entryCount: depth)
          ..validate();
        final vectors = [
          for (var address = 0; address < 1 << addressWidth; address++)
            Vector({
              'address': address
            }, {
              'bank': topology.bankForAddress(address),
              'row': topology.rowForAddress(address),
              'inRange': address < depth ? 1 : 0,
            }),
        ];
        await SimCompare.checkFunctionalVector(mapper, vectors);
        SimCompare.checkIverilogVector(mapper, vectors);
      });
    }

    test('gives power-of-two banks and a short last bank', () {
      SynchronousMemoryBankTopology topology(int entryCount, int bankCount,
              [SynchronousMemoryBankMapping mapping = high]) =>
          SynchronousMemoryBankTopology(
              bankCount: bankCount, mapping: mapping, entryCount: entryCount);
      List<int> depths(SynchronousMemoryBankTopology topology) => [
            for (var bank = 0; bank < topology.bankCount; bank++)
              topology.bankEntryCount(bank),
          ];
      expect(
          SynchronousMemoryBankTopology.highAddressRowBits(
              entryCount: 32768, bankCount: 32),
          10);
      expect(depths(topology(3000, 3)), [1024, 1024, 952]);
      expect(topology(3000, 3).rowAddressWidth, 10);
      expect(depths(topology(11, 3)), [4, 4, 3]);
      expect(topology(11, 3).bankForAddress(9), 2);
      expect(topology(11, 3).rowForAddress(9), 1);
      expect(topology(16, 16).rowAddressWidth, 1);
      // Interleaved mappings spread the remainder over the first banks.
      expect(depths(topology(11, 3, SynchronousMemoryBankMapping.modulo)),
          [4, 4, 3]);
      expect(depths(topology(10, 4, SynchronousMemoryBankMapping.modulo)),
          [3, 3, 2, 2]);
      expect(topology(9, 7).validate, throwsArgumentError);
      expect(
          topology(9, 3, SynchronousMemoryBankMapping.lowAddressBits).validate,
          throwsArgumentError);
      expect(
          () => BankAddressMapper(Logic(width: 4), bankCount: 2, mapping: high),
          throwsArgumentError);
    });

    test('admission lets separate conflict groups share a bank', () {
      List<int> grants(
          SynchronousMemoryBankConflictPolicy policy, List<int?>? groups) {
        final valid = [for (var port = 0; port < 3; port++) Logic()..put(1)];
        // Every request addresses bank 1 of 4.
        final addresses = [
          for (final address in [1, 5, 9]) Logic(width: 4)..put(address),
        ];
        final admission = MemoryBankAdmission(
            clk: Logic(),
            reset: Logic(),
            requestValid: valid,
            addresses: addresses,
            bankCount: 4,
            policy: policy,
            conflictGroups: groups);
        return [for (final grant in admission.grants) grant.value.toInt()];
      }

      const disallow = SynchronousMemoryBankConflictPolicy.disallow;
      const lowest = SynchronousMemoryBankConflictPolicy.lowestPortWins;
      expect(grants(disallow, null), [0, 0, 0]);
      expect(grants(disallow, [0, 1, 1]), [1, 0, 0]);
      expect(grants(lowest, [0, 1, 1]), [1, 1, 0]);
      expect(grants(disallow, [null, 0, 0]), [1, 0, 0]);
      expect(grants(disallow, [null, null, 0]), [1, 1, 1]);
      expect(grants(SynchronousMemoryBankConflictPolicy.stall, [0, 1, 1]),
          [0, 0, 0]);
      expect(
          () => MemoryBankAdmission(
              clk: Logic(),
              reset: Logic(),
              requestValid: [Logic()],
              addresses: [Logic(width: 4)],
              bankCount: 4,
              policy: disallow,
              conflictGroups: [0, 1]),
          throwsArgumentError);
    });
  });
}
