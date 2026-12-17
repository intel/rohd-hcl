// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// logical_synchronous_memory_test.dart
// Tests memories whose generated implementation is chosen at output.
//
// 2026 December 17
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/test/icarus_test_utils.dart';
import 'package:test/test.dart';

import '../backend_miter_utils.dart';

const _readFirst = SynchronousRamReadUnderWrite.readFirst;
const _noReset = SynchronousMemoryResetBehavior.none;

/// A 4 x 16 macro with its own pin names, no reset and no valid output.
final _macro4x16 = externalSynchronousRamFunctor(
  definitionName: 'macro4x16',
  minimumEntryCount: 4,
  maximumEntryCount: 4,
  minimumDataWidth: 16,
  maximumDataWidth: 16,
  maximumReadLatency: 1,
  supportedReadUnderWrite: {_readFirst},
  portPins: const Sram1R1WPins(
    readClock: 'CK',
    writeClock: 'CK',
    readAddress: 'RA',
    writeAddress: 'WA',
    readData: 'Q',
    writeData: 'D',
    readEnable: SramControlPin('REN', activeLow: true),
    writeEnable: SramControlPin('WEN', activeLow: true),
  ),
);

final _macro = _macro4x16.depthTiled();

const _macroVerilog = '''
module macro4x16(input logic CK, REN, WEN, input logic [1:0] RA, WA,
  input logic [15:0] D, output logic [15:0] Q);
  logic [15:0] words [0:3];
  always @(posedge CK) begin
    if (!REN) Q <= words[RA];
    if (!WEN) words[WA] <= D;
  end
endmodule
''';

/// Checks `valid` always and data while it is valid, after the first edge.
Map<String, Object> _whenValid(int step, Map<String, LogicValue> outputs) => {
      for (final MapEntry(key: name, :value) in outputs.entries)
        if (step != 0 &&
            (name.startsWith('rv') ||
                outputs[name.replaceFirst('rd', 'rv')] == LogicValue.one))
          name: value.isValid ? value.toInt() : value,
    };

/// Two masked write ports and two read ports on one directly built memory.
class _Memory extends MiterDevice {
  _Memory(super.name,
      {SynchronousRamReadUnderWrite readUnderWrite = _readFirst,
      SynchronousMemoryResetBehavior storageReset = _noReset,
      void Function(String)? onViolation,
      bool configured = false}) {
    final writes = [
      for (var index = 0; index < 2; index++)
        MaskedDataPortInterface(16, 3)
          ..en.gets(stimulate('we$index', 1))
          ..addr.gets(stimulate('wa$index', 3))
          ..data.gets(stimulate('wd$index', 16))
          ..mask.gets(stimulate('wm$index', 2)),
    ];
    final reads = [
      for (var index = 0; index < 2; index++)
        SynchronousReadDataPortInterface(16, 3)
          ..en.gets(stimulate('re$index', 1))
          ..addr.gets(stimulate('ra$index', 3)),
    ];
    if (configured) {
      // As a component builds its memory: from the configuration in scope.
      resolveMemoryConfiguration()
          .resolve(SynchronousMemoryRequest.fromPorts(
              writePorts: writes,
              readPorts: reads,
              entryCount: 7,
              readLatency: 2,
              readUnderWrite: readUnderWrite))
          .instantiate(
              clk: clk,
              reset: reset,
              writePorts: writes,
              readPorts: reads,
              name: 'mem');
    } else {
      LogicalSynchronousMemory(clk, reset, writes, reads,
          entryCount: 7,
          readLatency: 2,
          readUnderWrite: readUnderWrite,
          storageReset: storageReset,
          onViolation: onViolation,
          name: 'mem');
    }
    for (final (index, read) in reads.indexed) {
      observe('rd$index', read.data);
      observe('rv$index', read.valid);
    }
  }
}

/// Two write and two read ports on a memory built by a functor.
class _Checked extends MiterDevice {
  _Checked(super.name, SynchronousMemoryFunctor functor,
      {required SynchronousMemoryAccess access, required int entryCount}) {
    final writes = [
      for (var index = 0; index < 2; index++)
        DataPortInterface(16, 3)
          ..en.gets(stimulate('we$index', 1))
          ..addr.gets(stimulate('wa$index', 3))
          ..data.gets(stimulate('wd$index', 16)),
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
        entryCount: entryCount,
        readLatency: 1,
        readUnderWrite: _readFirst,
        access: access,
        name: 'mem');
    for (final (index, read) in reads.indexed) {
      observe('rd$index', read.data);
      observe('rv$index', read.valid);
    }
  }
}

/// A component that asks its memory configuration for 1W1R memories.
class _Client extends MiterDevice {
  final contents = <SynchronousRamContents?>[];

  _Client(super.name,
      {MemoryConfiguration configuration =
          MemoryConfiguration.defaultConfiguration,
      int addrWidth = 3,
      int memories = 1,
      bool direct = false}) {
    for (var index = 0; index < memories; index++) {
      final write = DataPortInterface(16, addrWidth)
        ..en.gets(stimulate('we$index', 1))
        ..addr.gets(stimulate('wa$index', addrWidth))
        ..data.gets(stimulate('wd$index', 16));
      final read = SynchronousReadDataPortInterface(16, addrWidth)
        ..en.gets(stimulate('re$index', 1))
        ..addr.gets(stimulate('ra$index', addrWidth));
      if (direct) {
        LogicalSynchronousMemory(clk, reset, [write], [read],
            entryCount: 1 << addrWidth, storageReset: _noReset, name: 'mem');
      } else {
        contents.add(configuration
            .resolve(SynchronousMemoryRequest.fromPorts(
                writePorts: [write],
                readPorts: [read],
                entryCount: 1 << addrWidth,
                readLatency: 1,
                readUnderWrite: _readFirst))
            .instantiate(
                clk: clk,
                reset: reset,
                writePorts: [write],
                readPorts: [read],
                name: 'mem$index'));
      }
      observe('rd$index', read.data);
      observe('rv$index', read.valid);
    }
  }
}

Iterable<Module> _hierarchy(Module module) sync* {
  yield module;
  for (final child in module.subModules) {
    yield* _hierarchy(child);
  }
}

void main() {
  tearDown(() async {
    await Simulator.reset();
    ModuleServices.instance.unregister<MemoryService>();
  });

  group('the default output is an inferable array that matches simulation', () {
    for (final readUnderWrite in SynchronousRamReadUnderWrite.values) {
      for (final storageReset in SynchronousMemoryResetBehavior.values) {
        test('${readUnderWrite.name}, ${storageReset.name} storage reset',
            () async {
          final reported = <String>{};
          final dut = _Memory('logical_${readUnderWrite.name}',
              readUnderWrite: readUnderWrite,
              storageReset: storageReset,
              onViolation: reported.add);
          await dut.build();
          final vectors = await goldenMiterVectors(
              dut, randomMiterSteps(dut, cycles: 120),
              select: _whenValid);
          // The random addresses include the unused eighth word.
          expect(reported, {
            for (final port in [
              'read port 0', 'read port 1', 'write port 0', //
              'write port 1'
            ])
              'mem_violations: $port addresses a word at or above 7',
          });
          expect(
              vectors.where((vector) =>
                  vector.expectedOutputValues['rv0'] == 1 &&
                  vector.expectedOutputValues['rv1'] == 1),
              isNotEmpty);

          final rtl = dut.dumpSystemVerilog();
          expect(rtl, contains('logic [15:0] words [0:6];'));
          expect(rtl, isNot(contains('MemoryModel')));
          await checkPackedIcarusVectors(dut, vectors);
          if (readUnderWrite != SynchronousRamReadUnderWrite.undefined) {
            // Collisions are only unknown in simulation.
            await checkPackedIcarusVectors(dut, vectors,
                iverilogExtraArgs: ['-DSYNTHESIS']);
          }
        });
      }
    }
  });

  test('an unconfigured memory is not elaborated and keeps its contents',
      () async {
    final dut = _Client('deep_client', addrWidth: 24);
    await dut.build();
    expect(_hierarchy(dut).whereType<LogicalSynchronousMemory>(), hasLength(1));
    expect(_hierarchy(dut).whereType<SynchronousRegisterFile>(), isEmpty);
    expect(dut.dumpSystemVerilog(), contains('words [0:16777215];'));

    final steps = [
      for (final cycle in <Map<String, int>>[
        {'reset': 1},
        {'we0': 1, 'wa0': 0xabcdef, 'wd0': 0xbeef},
        {'re0': 1, 'ra0': 0xabcdef},
      ]) ...[
        {'clk': 0, 'reset': 0, 'we0': 0, 're0': 0, ...cycle},
        {'clk': 1},
      ],
    ];
    final vectors = await goldenMiterVectors(dut, steps);
    expect(vectors.last.expectedOutputValues, {'rd0': 0xbeef, 'rv0': 1});

    final memories = MemoryService(dut);
    final contents = dut.contents.single!;
    expect(memories.memories.keys, ['mem0']);
    expect(memories.memories['mem0']!.contents.peek(0xabcdef).toInt(), 0xbeef);
    final image = memories.snapshot();
    contents.poke(0xabcdef, LogicValue.ofInt(1, 16));
    memories.restore(image);
    expect(contents.peek(0xabcdef).toInt(), 0xbeef);
    expect(() => memories.restore({'absent': image['mem0']!}),
        throwsArgumentError);
  });

  group('a memory with an SRAM implementation', () {
    test('elaborates it only for generation, and matches simulation', () async {
      final dut = _Client('mapped_client',
          configuration: MemoryConfiguration(
              sramFunctor:
                  AutomaticMemoryMapper([MemoryMacroOption(_macro4x16)])
                      .functor),
          memories: 2);
      await dut.build();
      expect(_hierarchy(dut).whereType<ExternalSystemVerilogModule>(), isEmpty);
      expect(dut.dumpSystemVerilog, throwsStateError);

      final vectors = await goldenMiterVectors(
          dut, randomMiterSteps(dut, cycles: 80),
          select: _whenValid);
      final memories = MemoryService(dut);
      final rtl = await memories.generateSystemVerilog();
      // Both memories share one implementation of two macros.
      expect(
          RegExp('^module automatic_D8_W16', multiLine: true).allMatches(rtl),
          hasLength(1));
      expect(
          RegExp('^macro4x16 ', multiLine: true).allMatches(rtl), hasLength(2));
      expect(rtl, isNot(contains('words [0:')));
      await checkPackedIcarusVectors(dut, vectors,
          externalDefinitions: _macroVerilog,
          generate: (configuration) =>
              memories.generateSystemVerilog(configuration: configuration));

      // The implementation is released, so other output still refuses.
      expect(dut.dumpSystemVerilog, throwsStateError);
      expect(memories.toJson()['memories'], [
        for (final name in ['mem0', 'mem1'])
          allOf(containsPair('name', name),
              containsPair('implementation', 'automatic')),
      ]);
    });

    test('emits arrays or models when the service selects another view',
        () async {
      final dut = _Client('viewed_client',
          configuration: MemoryConfiguration(sramFunctor: _macro));
      await dut.build();
      final vectors = await goldenMiterVectors(
          dut, randomMiterSteps(dut, cycles: 60),
          select: _whenValid);

      MemoryService(dut, view: MemoryOutputView.inferred);
      final inferred = dut.dumpSystemVerilog();
      expect(inferred, contains('words [0:7];'));
      expect(inferred, isNot(contains('macro4x16')));
      await checkPackedIcarusVectors(dut, vectors);

      MemoryService(dut, view: MemoryOutputView.model);
      final model = dut.dumpSystemVerilog();
      expect(model, contains('module MemoryModel'));
      expect(model, isNot(contains('words [0:')));
      await checkPackedIcarusVectors(dut, vectors);
    });

    test('can be given to the service when the contracts agree', () async {
      final dut = _Client('late_client', direct: true);
      await dut.build();
      final vectors = await goldenMiterVectors(
          dut, randomMiterSteps(dut, cycles: 60),
          select: _whenValid);
      final memories = MemoryService(dut, sramFunctor: _macro);
      await checkPackedIcarusVectors(dut, vectors,
          externalDefinitions: _macroVerilog,
          generate: (configuration) =>
              memories.generateSystemVerilog(configuration: configuration));

      // The default memory clears its words on reset; the macro does not.
      final cleared = _Client('cleared_client');
      await cleared.build();
      await expectLater(
          MemoryService(cleared, sramFunctor: _macro).generateSystemVerilog(),
          throwsArgumentError);
    });
  });

  group('the model enforces its contract:', () {
    final unknown = LogicValue.filled(16, LogicValue.x);
    // Each case writes 0x1111 to word 2, breaks a rule in the next cycle,
    // and then reads word 2.
    final cases = <({
      String rule,
      SynchronousMemoryAccess access,
      SynchronousMemoryFunctor? sram,
      int entryCount,
      Map<String, int> violation,
      List<String> reported,
      Object response,
    })>[
      (
        rule: 'more accesses than promised',
        access: const SynchronousMemoryAccess.exclusive(),
        sram: null,
        entryCount: 8,
        violation: {'we0': 1, 'wa0': 2, 'wd0': 0x2222, 're0': 1, 'ra0': 2},
        reported: ['more than 1 access(es) enabled in one cycle'],
        response: unknown,
      ),
      (
        rule: 'two writes to one bank',
        access: const SynchronousMemoryAccess.distinctBanks(2),
        sram: null,
        entryCount: 8,
        violation: {
          'we0': 1, 'wa0': 2, 'wd0': 0x2222, //
          'we1': 1, 'wa1': 4, 'wd1': 0x3333, 're0': 1, 'ra0': 2,
        },
        reported: [
          'write port 0 and write port 1 address the same bank in one cycle',
        ],
        response: unknown,
      ),
      (
        rule: 'two writes to one word that the implementation keeps apart',
        access: const SynchronousMemoryAccess.unrestricted(),
        sram: inferredSynchronousRamFunctor(),
        entryCount: 8,
        violation: {
          'we0': 1, 'wa0': 2, 'wd0': 0x2222, //
          'we1': 1, 'wa1': 2, 'wd1': 0x3333, 're0': 1, 'ra0': 2,
        },
        reported: ['write ports 0 and 1 address the same word in one cycle'],
        // Other accesses of the cycle are served.
        response: 0x1111,
      ),
      (
        rule: 'an unused address',
        access: const SynchronousMemoryAccess.unrestricted(),
        sram: null,
        entryCount: 6,
        violation: {'we0': 1, 'wa0': 7, 'wd0': 0x2222, 're0': 1, 'ra0': 6},
        reported: [
          'write port 0 addresses a word at or above 6',
          'read port 0 addresses a word at or above 6',
        ],
        response: unknown,
      ),
    ];

    for (final (index, check) in cases.indexed) {
      test(check.rule, () async {
        final reported = <String>[];
        final dut = _Checked(
            'checked_$index',
            logicalSynchronousMemoryFunctor(
                sramFunctor: check.sram, onViolation: reported.add),
            access: check.access,
            entryCount: check.entryCount);
        await dut.build();
        final vectors = await goldenMiterVectors(
            dut,
            [
              for (final cycle in <Map<String, int>>[
                {'reset': 1},
                {'we0': 1, 'wa0': 2, 'wd0': 0x1111},
                check.violation,
                {'re0': 1, 'ra0': 2},
              ]) ...[
                {
                  'clk': 0,
                  'reset': 0,
                  for (final name in dut.stimulus.keys) name: 0,
                  ...cycle,
                },
                {'clk': 1},
              ],
            ],
            select: _whenValid);

        // The rule is reported, the read of that cycle is as stated, and
        // its writes did not change word 2.
        expect(
            reported,
            unorderedEquals(
                check.reported.map((rule) => 'mem_violations: $rule')));
        expect(vectors[5].expectedOutputValues,
            containsPair('rd0', check.response));
        expect(vectors[5].expectedOutputValues, containsPair('rv0', 1));
        expect(vectors[7].expectedOutputValues, containsPair('rd0', 0x1111));

        // Every generated view responds as the Dart model does.
        for (final view in MemoryOutputView.values) {
          final memories = MemoryService(dut, view: view, register: false);
          await checkPackedIcarusVectors(dut, vectors,
              generate: (configuration) =>
                  memories.generateSystemVerilog(configuration: configuration));
        }
      });
    }

    test('simultaneous writes to one word follow flop storage', () async {
      _Memory build(String name,
              {required bool flops}) =>
          MemoryConfigurationScope.run(
              MemoryConfiguration(
                  backing:
                      flops ? MemoryBacking.flop : MemoryBacking.automatic),
              () => _Memory(name,
                  storageReset: SynchronousMemoryResetBehavior.clearToZero,
                  configured: true));
      final dut = build('same_word', flops: false);
      await dut.build();
      final vectors = await goldenMiterVectors(
          dut,
          [
            for (final cycle in <Map<String, int>>[
              {'reset': 1},
              {'we0': 1, 'wa0': 1, 'wd0': 0xaaaa, 'wm0': 3},
              // The last port's write replaces the word, as with flops.
              {
                'we0': 1, 'wa0': 1, 'wd0': 0x0011, 'wm0': 1, //
                'we1': 1, 'wa1': 1, 'wd1': 0x2200, 'wm1': 2,
              },
              {'re0': 1, 'ra0': 1},
              {},
              {},
            ]) ...[
              {
                'clk': 0,
                'reset': 0,
                for (final name in dut.stimulus.keys) name: 0,
                ...cycle,
              },
              {'clk': 1},
            ],
          ],
          select: _whenValid);
      expect(vectors[9].expectedOutputValues, containsPair('rd0', 0x22aa));
      await checkPackedIcarusVectors(dut, vectors);

      final flops = build('same_word_flops', flops: true);
      await flops.build();
      await SimCompare.checkFunctionalVector(flops, vectors);
    });

    test('a write-first read sees the word that simultaneous writes store',
        () async {
      final dut = _Memory('same_word_write_first',
          readUnderWrite: SynchronousRamReadUnderWrite.writeFirst,
          storageReset: SynchronousMemoryResetBehavior.clearToZero);
      await dut.build();
      final vectors = await goldenMiterVectors(
          dut,
          [
            for (final cycle in <Map<String, int>>[
              {'reset': 1},
              {'we0': 1, 'wa0': 1, 'wd0': 0xaaaa, 'wm0': 3},
              {
                'we0': 1, 'wa0': 1, 'wd0': 0x0011, 'wm0': 1, //
                'we1': 1, 'wa1': 1, 'wd1': 0x2200, 'wm1': 2,
                're0': 1, 'ra0': 1,
              },
              {},
              {},
            ]) ...[
              {
                'clk': 0,
                'reset': 0,
                for (final name in dut.stimulus.keys) name: 0,
                ...cycle,
              },
              {'clk': 1},
            ],
          ],
          select: _whenValid);
      expect(vectors[7].expectedOutputValues, containsPair('rd0', 0x22aa));
      await checkPackedIcarusVectors(dut, vectors);
    });

    test('a binding states that writes must address different words', () {
      final request = SynchronousMemoryRequest(
          dataWidth: 16,
          addrWidth: 3,
          entryCount: 8,
          writePortCount: 2,
          readPortCount: 1,
          maskedWritePorts: const [false, false],
          readLatency: 1,
          readUnderWrite: _readFirst);
      expect(inferredSynchronousRamFunctor().resolve(request).restrictions,
          contains(startsWith('Writes:')));
      expect(synchronousRegisterFileFunctor.resolve(request).restrictions,
          isNot(contains(startsWith('Writes:'))));
    });
  });

  test('SystemC uses the memory models', () async {
    final dut = _Client('systemc_client', memories: 2);
    await dut.build();
    final vectors = await goldenMiterVectors(
        dut, randomMiterSteps(dut, cycles: 60),
        select: _whenValid);
    expect(MemoryService(dut).generateSystemC, throwsUnsupportedError);
    await checkMiterSystemC(dut, vectors,
        hierarchy: MemoryService(dut, view: MemoryOutputView.model)
            .generateSystemC(
                unknownOutputs: SystemCUnknownOutputPolicy.zeroUntilReset));
  });
}
