// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// async_fifo_synchronous_storage_test.dart
// Tests asynchronous FIFOs whose payload is held in a two-clock memory.
//
// 2026 December 19
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/test/icarus_test_utils.dart';
import 'package:test/test.dart';

import '../../memory/backend_miter_utils.dart';

const _depth = 8;
const _width = 12;

/// A 4 x 8 macro with separate read and write clock pins.
final _macro = externalSynchronousRamFunctor(
  definitionName: 'macro2c4x8',
  minimumEntryCount: 4,
  maximumEntryCount: 4,
  minimumDataWidth: 8,
  maximumDataWidth: 8,
  maximumReadLatency: 1,
  supportedReadUnderWrite: {SynchronousRamReadUnderWrite.undefined},
  portPins: const Sram1R1WPins(
    readClock: 'RCK',
    writeClock: 'WCK',
    readAddress: 'RA',
    writeAddress: 'WA',
    readData: 'Q',
    writeData: 'D',
    readEnable: SramControlPin('REN', activeLow: true),
    writeEnable: SramControlPin('WEN', activeLow: true),
  ),
);

/// The stand-in for the macro that a target flow would supply.
const _macroVerilog = '''
module macro2c4x8(input logic RCK, WCK, REN, WEN, input logic [1:0] RA, WA,
  input logic [7:0] D, output logic [7:0] Q);
  logic [7:0] words [0:3];
  always @(posedge RCK) if (!REN) Q <= words[RA];
  always @(posedge WCK) if (!WEN) words[WA] <= D;
endmodule
''';

/// A macro of any size up to the FIFO's, with one clock pin.
final _oneClockMacro = externalSynchronousRamFunctor(
    definitionName: 'macro8x12',
    maximumEntryCount: _depth,
    maximumDataWidth: _width,
    supportedReadUnderWrite: {SynchronousRamReadUnderWrite.undefined},
    portPins: const Sram1R1WPins(
        readAddress: 'RA',
        writeAddress: 'WA',
        readData: 'Q',
        writeData: 'D',
        readEnable: SramControlPin('REN'),
        writeEnable: SramControlPin('WEN')));

/// The FIFO needs two depth tiles of two width slices of the macro.
final _sram = AutomaticMemoryMapper([MemoryMacroOption(_macro)]).functor;

/// A FIFO of 12-bit words between `clk` and `rd_clk`, with eight entries
/// unless a depth is given.
class _Fifo extends MiterDevice {
  late final AsyncFifo<Logic> fifo;

  _Fifo(super.name,
      {MemoryConfiguration? configuration,
      int? storageReadLatency,
      int depth = _depth}) {
    final readDomain = addReadDomain();
    fifo = AsyncFifo(
        writeClk: clk,
        readClk: readDomain.clk,
        writeReset: reset,
        readReset: readDomain.reset,
        writeEnable: stimulate('we', 1),
        writeData: stimulate('wd', _width),
        readEnable: stimulate('re', 1),
        depth: depth,
        memoryConfiguration: configuration,
        storageReadLatency: storageReadLatency);
    observe('full', fifo.full);
    observe('empty', fifo.empty);
    observe('rd', fifo.readData);
  }

  /// Random writes, and a reader that in turn stays idle so that the FIFO
  /// fills, reads in every cycle so that it empties, and reads at random.
  ///
  /// [drive] replaces that traffic with the value it gives an input.
  List<Map<String, int>> steps(TwoClockSchedule clocks,
          {int length = 1600, int? Function(String name, int step)? drive}) =>
      twoClockMiterSteps(this, clocks,
          readInputs: {'re'},
          length: length,
          drive: drive ??
              (name, step) => name != 're'
                  ? null
                  : switch (step ~/ 200 % 4) { 0 => 0, 1 => 1, _ => null });
}

/// A tagged value, as a typed payload.
class _Packet extends LogicStructure {
  _Packet({String? name})
      : super([Logic(name: 'value', width: 8), Logic(name: 'tag', width: 4)],
            name: name ?? 'packet');

  @override
  _Packet clone({String? name}) => _Packet(name: name);
}

/// A ready/valid bridge for packets between `clk` and `rd_clk`, stored in
/// two-clock SRAM macros.
class _Bridge extends MiterDevice {
  _Bridge(super.name) {
    final readDomain = addReadDomain();
    final upstream = ReadyValidInterface(_Packet())
      ..valid.gets(stimulate('we', 1))
      ..data.gets(stimulate('wd', _width));
    final downstream = ReadyValidInterface(_Packet())
      ..ready.gets(stimulate('re', 1));
    ReadyValidAsyncFifo(
        writeClk: clk,
        readClk: readDomain.clk,
        writeReset: reset,
        readReset: readDomain.reset,
        upstream: upstream,
        downstream: downstream,
        depth: _depth,
        memoryConfiguration: MemoryConfiguration(sramFunctor: _sram));
    // The flags of a FIFO, so that the same transfers are counted.
    observe('full', ~upstream.ready);
    observe('empty', ~downstream.valid);
    observe('rd', downstream.data);
  }
}

/// Checks the flags once reset has reached them, and the head while a word
/// is offered.
Map<String, Object> _whenOffered(int step, Map<String, LogicValue> outputs) => {
      for (final flag in ['full', 'empty'])
        if (outputs[flag]!.isValid) flag: outputs[flag]!.toInt(),
      if (outputs['empty'] == LogicValue.zero)
        'rd': outputs['rd']!.isValid ? outputs['rd']!.toInt() : outputs['rd']!,
    };

/// The words written and read in [vectors], in order.
///
/// A transfer happens at a rising clock edge, from the inputs and flags of
/// the step before it.
({List<int> written, List<Object> read}) _transfers(List<Vector> vectors) {
  final inputs = <String, Object?>{};
  final written = <int>[];
  final read = <Object>[];
  var before = const <String, Object?>{};
  for (final vector in vectors) {
    final rises = [
      for (final clock in ['clk', 'rd_clk'])
        vector.inputValues[clock] == 1 && inputs[clock] == 0,
    ];
    final (writeEdge, readEdge) = (rises[0], rises[1]);
    if (writeEdge &&
        inputs['reset'] == 0 &&
        inputs['we'] == 1 &&
        before['full'] == 0) {
      written.add(inputs['wd']! as int);
    }
    if (readEdge &&
        inputs['rd_reset'] == 0 &&
        inputs['re'] == 1 &&
        before['empty'] == 0) {
      read.add(before['rd']!);
    }
    inputs.addAll(vector.inputValues);
    before = vector.expectedOutputValues;
  }
  return (written: written, read: read);
}

Iterable<Module> _hierarchy(Module module) sync* {
  yield module;
  for (final child in module.subModules) {
    yield* _hierarchy(child);
  }
}

int _count<T extends Module>(Module top) =>
    _hierarchy(top).whereType<T>().length;

/// One way of storing the payload of a FIFO with synchronous storage.
class _Storage {
  final String name;
  final MemoryConfiguration? configuration;

  /// Whether [configuration] names an SRAM, which selects synchronous
  /// storage without a read latency being given.
  final bool namesSram;

  /// Whether the elaborated FIFO has Dart simulation behavior.
  final bool simulates;

  /// SystemVerilog to replay: `dumpSystemVerilog` for null, and otherwise a
  /// [MemoryService] with the view.
  final List<MemoryOutputView?> verilog;

  /// Checks that the elaborated hierarchy is the one this row names.
  final void Function(Module built) verify;

  const _Storage(this.name, this.configuration,
      {required this.verify,
      this.namesSram = false,
      this.simulates = true,
      this.verilog = const [null]});
}

void main() {
  tearDown(() async {
    await Simulator.reset();
    ModuleServices.instance.unregister<MemoryService>();
  });

  final storages = <({String name, int readLatency, List<_Storage> rows})>[
    for (final latency in [1, 2])
      (
        name: 'a read latency of $latency',
        readLatency: latency,
        rows: [
          _Storage('whole-memory model', null,
              verilog: const [null, MemoryOutputView.model], verify: (built) {
            expect(_count<LogicalSynchronousMemory>(built), 1);
            expect(_count<SynchronousRegisterFile>(built), 0);
          }),
          _Storage(
              'flops', const MemoryConfiguration(backing: MemoryBacking.flop),
              verify: (built) {
            expect(_count<SynchronousRegisterFile>(built), 1);
            expect(_count<MemoryModel>(built), 0);
          }),
          _Storage('sparse model',
              const MemoryConfiguration(backing: MemoryBacking.model),
              verify: (built) {
            expect(_count<MemoryModel>(built), 1);
            expect(_count<SynchronousRegisterFile>(built), 0);
          }),
        ],
      ),
    (
      name: 'two-clock SRAM macros',
      readLatency: 1,
      rows: [
        _Storage('whole-memory model, macros at output',
            MemoryConfiguration(sramFunctor: _sram),
            namesSram: true,
            verilog: const [
              MemoryOutputView.synthesizable,
              MemoryOutputView.inferred,
              MemoryOutputView.model,
            ], verify: (built) {
          expect(_count<LogicalSynchronousMemory>(built), 1);
          expect(_count<ExternalSystemVerilogModule>(built), 0);
        }),
        _Storage(
            'model of the macros',
            MemoryConfiguration(
                backing: MemoryBacking.model,
                sramFunctor: _sram), verify: (built) {
          expect(_count<MemoryModel>(built), 4);
          expect(_count<LogicalSynchronousMemory>(built), 0);
        }),
        _Storage(
            'macros',
            MemoryConfiguration(
                backing: MemoryBacking.sram, sramFunctor: _sram),
            namesSram: true,
            simulates: false, verify: (built) {
          expect(_count<ExternalSystemVerilogModule>(built), 4);
          expect(_count<MemoryModel>(built), 0);
        }),
      ],
    ),
  ];

  for (final storage in storages) {
    for (final (ratio, clocks) in twoClockMiterSchedules) {
      group('an asynchronous FIFO stored with ${storage.name}, with $ratio:',
          () {
        _Fifo build(String name, _Storage row) => _Fifo(name,
            configuration: row.configuration,
            storageReadLatency: row.namesSram ? null : storage.readLatency);

        List<Vector>? recorded;
        Future<List<Vector>> reference() async {
          if (recorded == null) {
            final device = build('reference', storage.rows.first);
            await device.build();
            expect(device.fifo.storageReadLatency, storage.readLatency);
            final vectors = await goldenMiterVectors(
                device, device.steps(clocks),
                select: _whenOffered);

            // Every word arrives once, in order, and none is unknown: no
            // word is read while it is being written.
            final (:written, :read) = _transfers(vectors);
            expect(read.length, greaterThan(60));
            expect(read, written.take(read.length));
            expect(written.length - read.length, lessThanOrEqualTo(_depth));
            // The FIFO fills and empties.
            for (final flag in ['full', 'empty']) {
              expect(
                  vectors
                      .skip(200)
                      .map((vector) => vector.expectedOutputValues[flag]),
                  containsAll(<int>[0, 1]));
            }
            recorded = vectors;
          }
          return recorded!;
        }

        for (final (index, row) in storage.rows.indexed) {
          test(row.name, timeout: const Timeout(Duration(minutes: 3)),
              () async {
            final vectors = await reference();
            final device = build('fifo_$index', row);
            await device.build();
            row.verify(device);

            if (row.simulates) {
              await SimCompare.checkFunctionalVector(device, vectors);
              await Simulator.reset();
            }
            for (final view in row.verilog) {
              final service = view == null
                  ? null
                  : MemoryService(device, view: view, register: false);
              await checkPackedIcarusVectors(device, vectors,
                  externalDefinitions: _macroVerilog,
                  generate: service == null
                      ? null
                      : (configuration) => service.generateSystemVerilog(
                          configuration: configuration));
            }
          });
        }
      });
    }
  }

  group('an asynchronous FIFO with synchronous storage', () {
    const equalClocks = (write: 4, read: 4, offset: 2);

    Future<List<Vector>> run(_Fifo device, List<Map<String, int>> steps) async {
      await device.build();
      final vectors =
          await goldenMiterVectors(device, steps, select: _whenOffered);
      return vectors;
    }

    for (final latency in [1, 2]) {
      test('holds its depth and no more, with a read latency of $latency',
          () async {
        final device = _Fifo('filled', storageReadLatency: latency);
        final vectors = await run(
            device,
            device.steps(equalClocks,
                length: 800,
                drive: (name, step) => switch (name) {
                      'we' => 1,
                      're' => step < 400 ? 0 : 1,
                      _ => null,
                    }));
        // Words that were read ahead still hold their slots.
        final idle = _transfers(vectors.take(400).toList());
        expect(idle.written, hasLength(_depth));
        expect(idle.read, isEmpty);
        expect(vectors[399].expectedOutputValues, containsPair('full', 1));

        final (:written, :read) = _transfers(vectors);
        expect(read.take(_depth), idle.written);
        expect(read, written.take(read.length));
      });

      test('transfers a word in every cycle, with a read latency of $latency',
          () async {
        // The round trip of a slot through both synchronizers grows with
        // the read latency, and 16 entries cover it.
        final device =
            _Fifo('streaming', storageReadLatency: latency, depth: 16);
        const cycles = 200;
        final vectors = await run(
            device,
            device.steps(equalClocks,
                length: cycles * equalClocks.read,
                drive: (name, step) => name == 'wd' ? null : 1));
        final (:written, :read) = _transfers(vectors);
        expect(read, written.take(read.length));
        // Reset and the first word's crossing take a few cycles.
        expect(read.length, greaterThan(cycles - 16));
        // Once the first word is offered, one is offered in every cycle.
        final offers = [
          for (final vector in vectors.skip(1 + 16 * equalClocks.read))
            vector.expectedOutputValues['empty'],
        ];
        expect(offers, everyElement(0));
      });
    }

    test('discards queued words on reset', () async {
      final device = _Fifo('reset',
          configuration: MemoryConfiguration(sramFunctor: _sram));
      // The reader stops so that words are queued, traffic stops, and both
      // domains are reset.
      final steps = device.steps(equalClocks,
          drive: (name, step) => switch (name) {
                'we' => step >= 760 && step < 900 ? 0 : null,
                're' => step >= 700 && step < 900 ? 0 : null,
                _ => null,
              });
      for (final step in steps.skip(801).take(40)) {
        for (final reset in ['reset', 'rd_reset']) {
          if (step.containsKey(reset)) {
            step[reset] = 1;
          }
        }
      }
      final vectors = await run(device, steps);

      final before = _transfers(vectors.take(801).toList());
      expect(before.read, before.written.take(before.read.length));
      expect(before.written.length, greaterThan(before.read.length));
      expect(vectors[860].expectedOutputValues,
          allOf(containsPair('empty', 1), containsPair('full', 0)));

      final after = _transfers(vectors.skip(801).toList());
      expect(after.read, isNotEmpty);
      expect(after.read, after.written.take(after.read.length));
    });

    test('is found by a memory service, which saves its contents', () async {
      final device = _Fifo('served',
          configuration: MemoryConfiguration(sramFunctor: _sram));
      final vectors = await run(
          device,
          device.steps(equalClocks,
              length: 200,
              drive: (name, step) => switch (name) {
                    'we' => 1,
                    'wd' => 0x100 + step ~/ 4,
                    _ => 0,
                  }));
      expect(vectors.last.expectedOutputValues, containsPair('full', 1));

      final memories = MemoryService(device, register: false);
      expect(memories.memories.keys, ['async_fifo.asyncFifoMem']);
      final contents = memories.memories.values.single.contents;
      final written = _transfers(vectors).written;
      expect([for (var word = 0; word < _depth; word++) contents.peek(word)],
          [for (final word in written) LogicValue.ofInt(word, _width)]);
      final image = memories.snapshot();
      contents.poke(3, LogicValue.ofInt(0, _width));
      memories.restore(image);
      expect(contents.peek(3).toInt(), written[3]);
    });

    test('refuses storage that cannot be read on the read clock', () {
      AsyncFifo<Logic> fifo(
              {MemoryConfiguration? configuration,
              RegisterFileFunctor? implementation,
              int? storageReadLatency}) =>
          AsyncFifo(
              writeClk: Logic(),
              readClk: Logic(),
              writeReset: Logic(),
              readReset: Logic(),
              writeEnable: Logic(),
              writeData: Logic(width: _width),
              readEnable: Logic(),
              depth: _depth,
              memoryConfiguration: configuration,
              storageImplementation: implementation,
              storageReadLatency: storageReadLatency);

      // Flops read combinationally unless a read latency is given.
      expect(fifo().storageReadLatency, isNull);
      expect(
          fifo(configuration: MemoryConfiguration.defaultConfiguration)
              .storageReadLatency,
          isNull);
      expect(() => fifo(storageReadLatency: 0), throwsArgumentError);
      expect(
          () => fifo(
              implementation: flopRegisterFileFunctor, storageReadLatency: 1),
          throwsArgumentError);

      // A macro with one clock pin cannot serve two domains.
      for (final backing in [MemoryBacking.automatic, MemoryBacking.sram]) {
        expect(
            () => fifo(
                configuration: MemoryConfiguration(
                    backing: backing, sramFunctor: _oneClockMacro)),
            throwsA(isA<ArgumentError>().having((error) => error.message,
                'message', contains('separate read clock'))));
      }
    });

    test('uses the SRAM in scope when it can hold the payload on two clocks',
        () async {
      final twoClocks = MemoryConfiguration(sramFunctor: _sram);
      final explicit = _Fifo('explicit', configuration: twoClocks);
      final vectors =
          await run(explicit, explicit.steps(twoClockMiterSchedules.first.$2));

      // Neither the FIFO nor the bridge is given a storage argument.
      final scoped =
          MemoryConfigurationScope.run(twoClocks, () => _Fifo('scoped'));
      await scoped.build();
      expect(scoped.fifo.storageReadLatency, 1);
      expect(_count<LogicalSynchronousMemory>(scoped), 1);
      await SimCompare.checkFunctionalVector(scoped, vectors);
      await Simulator.reset();

      final bridge = MemoryConfigurationScope.run(
          MemoryConfiguration(backing: MemoryBacking.sram, sramFunctor: _sram),
          () => ReadyValidAsyncFifo(
              writeClk: Logic(),
              readClk: Logic(),
              writeReset: Logic(),
              readReset: Logic(),
              upstream: ReadyValidInterface(Logic(width: _width)),
              downstream: ReadyValidInterface(Logic(width: _width)),
              depth: _depth));
      await bridge.build();
      expect(_count<ExternalSystemVerilogModule>(bridge), 4);

      // An SRAM with one clock, or without this geometry, leaves the flops,
      // as does an explicit choice of storage.
      for (final (configuration, build) in [
        (MemoryConfiguration(sramFunctor: _oneClockMacro), _Fifo.new),
        (
          MemoryConfiguration(
              backing: MemoryBacking.sram, sramFunctor: _oneClockMacro),
          _Fifo.new
        ),
        (MemoryConfiguration(sramFunctor: _macro), _Fifo.new),
        (
          twoClocks,
          (String name) => _Fifo(name,
              configuration:
                  const MemoryConfiguration(backing: MemoryBacking.flop))
        ),
      ]) {
        final flops =
            MemoryConfigurationScope.run(configuration, () => build('flops'));
        await flops.build();
        expect(flops.fifo.storageReadLatency, isNull);
        expect(_count<RegisterFile>(flops), 1);
        expect(_count<LogicalSynchronousMemory>(flops), 0);
        expect(_count<ExternalSystemVerilogModule>(flops), 0);
      }
    });

    test('warns when many flops stand in for the SRAM in scope', () {
      AsyncFifo<Logic> fifo(int width, {MemoryConfiguration? configuration}) =>
          AsyncFifo(
              writeClk: Logic(),
              readClk: Logic(),
              writeReset: Logic(),
              readReset: Logic(),
              writeEnable: Logic(),
              writeData: Logic(width: width),
              readEnable: Logic(),
              depth: 128,
              memoryConfiguration: configuration,
              name: 'wide');
      void Function() scoped(SynchronousMemoryFunctor sram, int width,
              {MemoryConfiguration? configuration}) =>
          () => MemoryConfigurationScope.run(
              MemoryConfiguration(sramFunctor: sram),
              () => expect(
                  fifo(width, configuration: configuration).storageReadLatency,
                  isNull));

      // 128 x 160 is 20,480 bits. Neither the 4 x 8 macro nor one with a
      // single clock holds it.
      for (final sram in [_macro, _oneClockMacro]) {
        expect(
            scoped(sram, 160),
            prints(allOf(
                startsWith('WARNING: AsyncFifo wide keeps its 128 x 160 '
                    'payload in 20480 flops'),
                contains('AutomaticMemoryMapper'))));
      }
      // The warning gives the SRAM's reason.
      expect(
          scoped(_macro, 160),
          prints(contains('macro2c4x8 requires entry count 128; supported '
              'range is 4..4.')));
      expect(
          scoped(
              externalSynchronousRamFunctor(
                  definitionName: 'macro',
                  supportedReadUnderWrite: {
                    SynchronousRamReadUnderWrite.undefined
                  }),
              160),
          prints(contains('macro does not support a separate read clock')));

      // A smaller payload, flops that the FIFO asks for, and no SRAM in
      // scope are not reported.
      expect(scoped(_macro, 156), prints(isEmpty));
      expect(
          scoped(_macro, 160,
              configuration:
                  const MemoryConfiguration(backing: MemoryBacking.flop)),
          prints(isEmpty));
      expect(() => fifo(160), prints(isEmpty));

      // The mapped SRAM holds the payload, so nothing stands in for it.
      expect(
          () => MemoryConfigurationScope.run(
              MemoryConfiguration(sramFunctor: _sram),
              () => expect(fifo(160).storageReadLatency, 1)),
          prints(isEmpty));
    });

    test('carries a typed payload through a ready/valid bridge', () async {
      final device = _Bridge('bridge');
      await device.build();
      final vectors = await goldenMiterVectors(
          device,
          twoClockMiterSteps(device, twoClockMiterSchedules.first.$2,
              readInputs: {'re'}, length: 1200),
          select: _whenOffered);
      final (:written, :read) = _transfers(vectors);
      expect(read.length, greaterThan(60));
      expect(read, written.take(read.length));

      final memories = MemoryService(device, register: false);
      expect(memories.memories, hasLength(1));
      await checkPackedIcarusVectors(device, vectors,
          externalDefinitions: _macroVerilog,
          generate: (configuration) =>
              memories.generateSystemVerilog(configuration: configuration));
    });
  });
}
