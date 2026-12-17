// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// two_clock_synchronous_memory_test.dart
// Compares the implementations of a memory with a separate read clock.
//
// 2026 December 19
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

const _undefined = SynchronousRamReadUnderWrite.undefined;
const _entryCount = 6;
const _dataWidth = 20;
const _segmentWidth = 4;

/// A 4 x 8 macro with nibble masks and separate read and write clock pins.
final _macro = externalSynchronousRamFunctor(
  definitionName: 'macro2c4x8',
  minimumEntryCount: 4,
  maximumEntryCount: 4,
  minimumDataWidth: 8,
  maximumDataWidth: 8,
  maximumReadLatency: 1,
  maskSegmentWidth: _segmentWidth,
  supportedReadUnderWrite: {_undefined},
  portPins: const Sram1R1WPins(
    readClock: 'RCK',
    writeClock: 'WCK',
    readAddress: 'RA',
    writeAddress: 'WA',
    readData: 'Q',
    writeData: 'D',
    readEnable: SramControlPin('REN', activeLow: true),
    writeEnable: SramControlPin('WEN', activeLow: true),
    writeMask: SramControlPin('BEN'),
  ),
);

/// The stand-in for the macro that a target flow would supply. A read that
/// collides with a write returns the stored word.
const _macroVerilog = '''
module macro2c4x8(input logic RCK, WCK, REN, WEN, input logic [1:0] RA, WA,
  BEN, input logic [7:0] D, output logic [7:0] Q);
  logic [7:0] words [0:3];
  always @(posedge RCK) if (!REN) Q <= words[RA];
  always @(posedge WCK) begin
    if (!WEN && BEN[0]) words[WA][3:0] <= D[3:0];
    if (!WEN && BEN[1]) words[WA][7:4] <= D[7:4];
  end
endmodule
''';

final _mapper = AutomaticMemoryMapper([MemoryMacroOption(_macro)]);

/// Six words of 20 bits with nibble masks on one write and one read port,
/// with a read latency of two read-clock cycles.
///
/// Neither dimension is a multiple of the 4 x 8 macro: the memory needs two
/// depth tiles of three width slices, with a short last tile and slice.
class _Memory extends MiterDevice {
  late final SynchronousMemoryBinding binding;

  _Memory(super.name, MemoryConfiguration configuration) {
    final readDomain = addReadDomain();
    // Addresses stay below the entry count.
    Logic address(String name) {
      final raw = stimulate(name, 3);
      return mux(raw.gte(_entryCount), raw - _entryCount, raw);
    }

    final write =
        MaskedDataPortInterface(_dataWidth, 3, segmentWidth: _segmentWidth)
          ..en.gets(stimulate('we', 1))
          ..addr.gets(address('wa'))
          ..data.gets(stimulate('wd', _dataWidth))
          ..mask.gets(stimulate('wm', _dataWidth ~/ _segmentWidth));
    final read = SynchronousReadDataPortInterface(_dataWidth, 3)
      ..en.gets(stimulate('re', 1))
      ..addr.gets(address('ra'));
    binding = configuredSynchronousMemory(clk, reset, [write], [read],
        entryCount: _entryCount,
        readLatency: 2,
        memoryConfiguration: configuration,
        readClk: readDomain.clk,
        readReset: readDomain.reset,
        name: 'mem');
    observe('rd', read.data);
    observe('rv', read.valid);
  }

  /// Holds both resets over the first edges, writes every word, and then
  /// drives random accesses in each domain.
  ///
  /// Every implementation agrees once a word is written: before that, flop
  /// storage reads zero and an SRAM reads unknown data.
  List<Map<String, int>> steps(TwoClockSchedule clocks) {
    const resetSteps = 20;
    final initialized = resetSteps + (_entryCount + 1) * clocks.write;
    return twoClockMiterSteps(this, clocks,
        readInputs: {'re', 'ra'},
        drive: (name, step) => step >= initialized
            ? null
            : switch (name) {
                're' || 'ra' => 0,
                'we' => step < resetSteps ? 0 : 1,
                'wa' => (step - resetSteps) ~/ clocks.write % _entryCount,
                'wd' => 0x11111 * (step ~/ clocks.write % 16),
                _ => (1 << stimulus[name]!) - 1,
              });
  }
}

/// Checks `valid` once the read reset has reached it, and data while it is
/// valid.
Map<String, Object> _whenValid(int step, Map<String, LogicValue> outputs) => {
      if (outputs['rv']!.isValid) 'rv': outputs['rv']!.toInt(),
      if (outputs['rv'] == LogicValue.one)
        'rd': outputs['rd']!.isValid ? outputs['rd']!.toInt() : outputs['rd']!,
    };

Iterable<Module> _hierarchy(Module module) sync* {
  yield module;
  for (final child in module.subModules) {
    yield* _hierarchy(child);
  }
}

int _count<T extends Module>(Module top) =>
    _hierarchy(top).whereType<T>().length;

bool _reporters(Module module) => module is MemoryAccessViolationReporter;
bool _models(Module module) => module is MemoryModel || _reporters(module);

/// One way of building the memory, and the backends that can run it.
class _Implementation {
  final String name;
  final MemoryConfiguration configuration;

  /// Whether a collision returns unknown data, as the reference does.
  final bool unknownCollisions;

  /// Whether the elaborated memory has Dart simulation behavior.
  final bool simulates;

  /// SystemVerilog to replay: `dumpSystemVerilog` for null, and otherwise a
  /// [MemoryService] with the view. Each is paired with whether its
  /// collisions return unknown data.
  final List<(MemoryOutputView?, bool)> verilog;

  /// Behavioral leaves of a SystemC hierarchy that is otherwise structural,
  /// or null to skip SystemC.
  final ModelSystemCSelector? leaves;

  /// Whether SystemC comes from a [MemoryService] with the model view.
  final bool modelSystemC;

  /// Checks that the elaborated hierarchy is the one this row names.
  final void Function(Module built) verify;

  const _Implementation(this.name, this.configuration,
      {required this.verify,
      this.unknownCollisions = true,
      this.simulates = true,
      this.verilog = const [(null, true)],
      this.leaves,
      this.modelSystemC = false});
}

void _isWholeMemoryModel(Module built) {
  expect(_count<LogicalSynchronousMemory>(built), 1);
  expect(_count<SynchronousRegisterFile>(built), 0);
  expect(_count<ExternalSystemVerilogModule>(built), 0);
}

void main() {
  tearDown(() async {
    await Simulator.reset();
    ModuleServices.instance.unregister<MemoryService>();
  });

  final contracts = <({String name, List<_Implementation> rows})>[
    (
      name: 'a memory with no SRAM, which reset clears',
      rows: [
        const _Implementation(
            'whole-memory model', MemoryConfiguration.defaultConfiguration,
            verilog: [(null, true), (MemoryOutputView.model, true)],
            modelSystemC: true,
            verify: _isWholeMemoryModel),
        _Implementation(
            'flops', const MemoryConfiguration(backing: MemoryBacking.flop),
            unknownCollisions: false,
            verilog: const [(null, false)],
            leaves: _reporters, verify: (built) {
          expect(_count<SynchronousRegisterFile>(built), 1);
          expect(_count<MemoryModel>(built), 0);
        }),
        _Implementation('sparse model',
            const MemoryConfiguration(backing: MemoryBacking.model),
            leaves: _models, verify: (built) {
          expect(_count<MemoryModel>(built), 1);
          expect(_count<SynchronousRegisterFile>(built), 0);
        }),
      ],
    ),
    (
      name: 'a memory mapped to two-clock macros, which reset keeps',
      rows: [
        _Implementation('whole-memory model, macros at output',
            MemoryConfiguration(sramFunctor: _mapper.functor),
            verilog: const [
              (MemoryOutputView.synthesizable, false),
              (MemoryOutputView.inferred, true),
              (MemoryOutputView.model, true),
            ],
            modelSystemC: true,
            verify: _isWholeMemoryModel),
        _Implementation(
            'model of the macros',
            MemoryConfiguration(
                backing: MemoryBacking.model, sramFunctor: _mapper.functor),
            leaves: _models, verify: (built) {
          expect(_count<MemoryModel>(built), 6);
          expect(_count<LogicalSynchronousMemory>(built), 0);
          expect(_count<ExternalSystemVerilogModule>(built), 0);
        }),
        _Implementation(
            'macros',
            MemoryConfiguration(
                backing: MemoryBacking.sram, sramFunctor: _mapper.functor),
            simulates: false,
            verilog: const [(null, false)], verify: (built) {
          expect(_count<ExternalSystemVerilogModule>(built), 6);
          expect(_count<MemoryModel>(built), 0);
        }),
        _Implementation(
            'inferred RAM',
            MemoryConfiguration(
                backing: MemoryBacking.sram,
                sramFunctor: inferredSynchronousRamFunctor()),
            verify: _isWholeMemoryModel),
      ],
    ),
  ];

  for (final contract in contracts) {
    for (final (ratio, clocks) in twoClockMiterSchedules) {
      group('${contract.name}, with $ratio:', () {
        List<Vector>? recorded;
        Future<List<Vector>> reference() async {
          if (recorded == null) {
            final device =
                _Memory('reference', contract.rows.first.configuration);
            await device.build();
            final vectors = await goldenMiterVectors(
                device, device.steps(clocks),
                select: _whenValid);
            final data = vectors
                .map((vector) => vector.expectedOutputValues['rd'] as Object?)
                .nonNulls
                .toList();
            // Reads return written data, and some collide with a write.
            expect(data.whereType<int>().where((value) => value != 0),
                hasLength(greaterThan(20)));
            expect(data.whereType<LogicValue>(), isNotEmpty);
            recorded = vectors;
          }
          return recorded!;
        }

        for (final (index, row) in contract.rows.indexed) {
          test(row.name, timeout: const Timeout(Duration(minutes: 3)),
              () async {
            final vectors = await reference();
            final known = knownMiterVectors(vectors);
            final device = _Memory('memory_$index', row.configuration);
            await device.build();
            row.verify(device);

            if (row.simulates) {
              await SimCompare.checkFunctionalVector(
                  device, row.unknownCollisions ? vectors : known);
              await Simulator.reset();
            }
            for (final (view, unknownCollisions) in row.verilog) {
              final service = view == null
                  ? null
                  : MemoryService(device, view: view, register: false);
              await checkPackedIcarusVectors(
                  device, unknownCollisions ? vectors : known,
                  externalDefinitions: _macroVerilog,
                  generate: service == null
                      ? null
                      : (configuration) => service.generateSystemVerilog(
                          configuration: configuration));
            }
            if (row.leaves != null) {
              await checkMiterSystemC(device, known, select: row.leaves);
            }
            if (row.modelSystemC) {
              await checkMiterSystemC(device, known,
                  hierarchy: MemoryService(device,
                          view: MemoryOutputView.model, register: false)
                      .generateSystemC(
                          select: _reporters,
                          unknownOutputs:
                              SystemCUnknownOutputPolicy.zeroUntilReset));
            }
          });
        }
      });
    }
  }

  group('a separate read clock', () {
    SynchronousMemoryRequest request(
            {SynchronousRamReadUnderWrite readUnderWrite = _undefined,
            SynchronousMemoryAccess access =
                const SynchronousMemoryAccess.unrestricted(),
            int ports = 1}) =>
        SynchronousMemoryRequest(
            dataWidth: 8,
            addrWidth: 2,
            entryCount: 4,
            writePortCount: ports,
            readPortCount: ports,
            maskedWritePorts: List.filled(ports, true),
            maskSegmentWidths: List.filled(ports, _segmentWidth),
            readLatency: 1,
            readUnderWrite: readUnderWrite,
            access: access,
            separateReadClock: true);

    test('leaves a collision undefined and relates no read to a write', () {
      expect(
          () => request(readUnderWrite: SynchronousRamReadUnderWrite.readFirst),
          throwsArgumentError);
      expect(() => request(access: const SynchronousMemoryAccess.exclusive()),
          throwsArgumentError);
      expect(
          () => request(
              access: const SynchronousMemoryAccess.distinctBanks(2,
                  acrossReadsAndWrites: true)),
          throwsArgumentError);
      expect(request(access: const SynchronousMemoryAccess.atMost(reads: 1)),
          isNotNull);
    });

    test('is served only where the read path stays in its domain', () {
      final sharedClock = externalSynchronousRamFunctor(
          definitionName: 'macro4x8',
          maximumEntryCount: 4,
          maximumDataWidth: 8,
          maskSegmentWidth: _segmentWidth,
          supportedReadUnderWrite: {_undefined},
          portPins: const Sram1R1WPins(
              readAddress: 'RA',
              writeAddress: 'WA',
              readData: 'Q',
              writeData: 'D',
              readEnable: SramControlPin('REN'),
              writeEnable: SramControlPin('WEN'),
              writeMask: SramControlPin('BEN')));
      const reason = 'does not support a separate read clock';
      for (final unsupported in [
        sharedClock,
        // The wrapper has one clock port.
        externalSynchronousRamFunctor(
            definitionName: 'wrapped',
            maskSegmentWidth: _segmentWidth,
            supportedReadUnderWrite: {_undefined}),
        _macro.replicated(),
        _macro.banked(bankCount: 2),
        _macro.accessChecked(),
      ]) {
        expect(
            unsupported.capabilities.incompatibilityReason(request()), reason,
            reason: unsupported.identity);
      }
      for (final supported in [
        _macro,
        _macro.simulationModel,
        _macro.depthTiled().widthTiled(),
        _mapper.functor,
        synchronousRegisterFileFunctor,
        synchronousMemoryModelFunctor,
        inferredSynchronousRamFunctor(),
        logicalSynchronousMemoryFunctor(),
        logicalSynchronousMemoryFunctor(sramFunctor: _macro),
      ]) {
        expect(supported.capabilities.incompatibilityReason(request()), isNull,
            reason: supported.identity);
      }
      expect(_macro.outputRegistered().capabilities.supportsSeparateReadClock,
          isTrue);
      expect(
          () => logicalSynchronousMemoryFunctor(sramFunctor: sharedClock)
              .resolve(request()),
          throwsA(isA<ArgumentError>()
              .having((error) => error.message, 'message', contains(reason))));

      // A binding takes a read clock exactly when its request has one.
      final write = MaskedDataPortInterface(8, 2, segmentWidth: _segmentWidth);
      final read = SynchronousReadDataPortInterface(8, 2);
      expect(
          () => _macro.simulationModel.resolve(request()).instantiate(
              clk: Logic(),
              reset: Logic(),
              writePorts: [write],
              readPorts: [read],
              name: 'mem'),
          throwsArgumentError);
      expect(
          () => SynchronousRamModel(Logic(), Logic(), [write], [read],
              entryCount: 4, readClk: Logic()),
          throwsArgumentError);
    });

    test('checks reads and writes on their own clocks', () async {
      final writeClk = SimpleClockGenerator(10).clk;
      final readClk = SimpleClockGenerator(14).clk;
      final writeReset = Logic()..put(1);
      final readReset = Logic()..put(1);
      final writes = [
        for (var port = 0; port < 2; port++)
          DataPortInterface(8, 3)
            ..en.put(0)
            ..addr.put(0)
            ..data.put(0),
      ];
      final read = SynchronousReadDataPortInterface(8, 3)
        ..en.put(0)
        ..addr.put(0);
      final reported = <String>[];
      final memory = LogicalSynchronousMemory(
          writeClk, writeReset, writes, [read],
          entryCount: 6,
          readUnderWrite: _undefined,
          distinctWriteAddresses: true,
          onViolation: reported.add,
          readClk: readClk,
          readReset: readReset,
          name: 'mem');
      await memory.build();
      Simulator.setMaxSimTime(2000);
      unawaited(Simulator.run());

      Future<void> write(Map<int, (int, int)> accesses) async {
        await writeClk.nextNegedge;
        for (final (port, interface) in writes.indexed) {
          final access = accesses[port];
          interface.en.inject(access == null ? 0 : 1);
          interface.addr.inject(access?.$1 ?? 0);
          interface.data.inject(access?.$2 ?? 0);
        }
        await writeClk.nextPosedge;
        await writeClk.nextNegedge;
        for (final interface in writes) {
          interface.en.inject(0);
        }
      }

      Future<LogicValue> readWord(int address) async {
        await readClk.nextNegedge;
        read.en.inject(1);
        read.addr.inject(address);
        await readClk.nextPosedge;
        await readClk.nextNegedge;
        read.en.inject(0);
        expect(read.valid.value, LogicValue.one);
        return read.data.value;
      }

      await writeClk.nextPosedge;
      await readClk.nextPosedge;
      await writeClk.nextNegedge;
      writeReset.inject(0);
      readReset.inject(0);

      await write({0: (2, 0x12), 1: (3, 0x34)});
      expect((await readWord(2)).toInt(), 0x12);
      expect(reported, isEmpty);

      // Both writes to one word are dropped, and reported on the write
      // clock.
      await write({0: (3, 0x55), 1: (3, 0x66)});
      expect(reported.single,
          endsWith('write ports 0 and 1 address the same word in one cycle'));
      expect((await readWord(3)).toInt(), 0x34);

      // An unused address is reported in the domain of its access.
      reported.clear();
      await write({1: (7, 0x77)});
      expect(reported,
          ['mem_violations: write port 1 addresses a word at or above 6']);
      reported.clear();
      expect((await readWord(6)).isValid, isFalse);
      expect(reported,
          ['mem_violations: read port 0 addresses a word at or above 6']);
      await Simulator.endSimulation();
    });

    for (final storageReset in SynchronousMemoryResetBehavior.values) {
      test(
          'keeps logical contents that can be saved and restored, with '
          '${storageReset.name} storage reset', () async {
        final writeClk = SimpleClockGenerator(10).clk;
        final readClk = SimpleClockGenerator(6).clk;
        final writeReset = Logic()..put(1);
        final readReset = Logic()..put(1);
        final write = MaskedDataPortInterface(16, 24)
          ..en.put(0)
          ..addr.put(0)
          ..data.put(0)
          ..mask.put(0);
        final read = SynchronousReadDataPortInterface(16, 24)
          ..en.put(0)
          ..addr.put(0);
        final stopwatch = Stopwatch()..start();
        final memory = LogicalSynchronousMemory(
            writeClk, writeReset, [write], [read],
            entryCount: 1 << 24,
            readUnderWrite: _undefined,
            storageReset: storageReset,
            readClk: readClk,
            readReset: readReset,
            name: 'mem');
        await memory.build();
        // The depth does not affect elaboration.
        expect(stopwatch.elapsed, lessThan(const Duration(seconds: 5)));
        expect(memory.dumpSystemVerilog(), contains('words [0:16777215];'));
        final contents = memory.contents;
        final clears =
            storageReset == SynchronousMemoryResetBehavior.clearToZero;

        Simulator.setMaxSimTime(2000);
        unawaited(Simulator.run());
        await writeClk.nextPosedge;
        await readClk.nextPosedge;
        await writeClk.nextNegedge;
        writeReset.inject(0);
        readReset.inject(0);

        // Only the low byte of the word is written.
        write.en.inject(1);
        write.addr.inject(0xabcdef);
        write.data.inject(0x1234);
        write.mask.inject(1);
        await writeClk.nextPosedge;
        await writeClk.nextNegedge;
        write.en.inject(0);

        final partial = clears
            ? LogicValue.ofInt(0x34, 16)
            : LogicValue.ofString('xxxxxxxx00110100');
        final untouched =
            LogicValue.filled(16, clears ? LogicValue.zero : LogicValue.x);
        expect(contents.peek(0xabcdef), partial);
        expect(contents.peek(5), untouched);

        final image = contents.snapshot();
        contents
          ..poke(0xabcdef, LogicValue.ofInt(0xffff, 16))
          ..poke(5, LogicValue.ofInt(0x5555, 16));

        Future<LogicValue> readWord(int address) async {
          await readClk.nextNegedge;
          read.en.inject(1);
          read.addr.inject(address);
          await readClk.nextPosedge;
          await readClk.nextNegedge;
          read.en.inject(0);
          expect(read.valid.value, LogicValue.one);
          return read.data.value;
        }

        expect((await readWord(5)).toInt(), 0x5555);
        expect((await readWord(0xabcdef)).toInt(), 0xffff);

        contents.restore(image);
        expect(contents.peek(0xabcdef), partial);
        expect(contents.peek(5), untouched);
        expect(await readWord(0xabcdef), partial);
        expect(await readWord(5), untouched);
        await Simulator.endSimulation();
        await Simulator.reset();

        // The image is that of a memory with one clock.
        final single = LogicalSynchronousMemory(
            Logic(),
            Logic(),
            [MaskedDataPortInterface(16, 24)],
            [SynchronousReadDataPortInterface(16, 24)],
            entryCount: 1 << 24,
            storageReset: storageReset,
            name: 'single');
        await single.build();
        single.contents.restore(image);
        expect(single.contents.peek(0xabcdef), partial);
        final copied = single.contents.snapshot();
        contents
          ..poke(0xabcdef, LogicValue.ofInt(0, 16))
          ..restore(copied);
        expect(contents.peek(0xabcdef), partial);
      });
    }
  });
}
