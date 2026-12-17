// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// automatic_memory_mapper_test.dart
// Tests for replication, mask adaptation, multi-write and automatic mapping.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../backend_miter_utils.dart';

const _readFirst = SynchronousRamReadUnderWrite.readFirst;
const _writeFirst = SynchronousRamReadUnderWrite.writeFirst;

/// A flop-backed implementation with the limits of a small macro.
SynchronousMemoryFunctor _flops({
  String identity = 'flops',
  int? maximumWritePorts = 1,
  int? maximumReadPorts = 1,
  int? maximumEntryCount,
  int? maximumDataWidth,
  int? maximumReadLatency,
  bool masks = true,
  int? maskSegmentWidth,
}) =>
    SynchronousMemoryFunctor(
        identity: identity,
        capabilities: SynchronousMemoryCapabilities(
            supportsMaskedWrites: masks,
            maskSegmentWidth: maskSegmentWidth,
            supportedReadUnderWrite: {_readFirst},
            resetBehavior: SynchronousMemoryResetBehavior.clearToZero,
            implementationKind:
                SynchronousMemoryImplementationKind.synthesizable,
            maximumWritePorts: maximumWritePorts,
            maximumReadPorts: maximumReadPorts,
            maximumEntryCount: maximumEntryCount,
            maximumDataWidth: maximumDataWidth,
            maximumReadLatency: maximumReadLatency),
        build: synchronousRegisterFileBuilder);

/// A sparse model limited to one write port, with both collision policies.
final _oneWriteModel = SynchronousMemoryFunctor(
    identity: 'one_write_model',
    capabilities: SynchronousMemoryCapabilities(
        supportsMaskedWrites: true,
        supportedReadUnderWrite: {_readFirst, _writeFirst},
        resetBehavior: SynchronousMemoryResetBehavior.clearToZero,
        implementationKind: SynchronousMemoryImplementationKind.simulationOnly,
        maximumWritePorts: 1),
    build: synchronousMemoryModelBuilder);

SynchronousMemoryFunctor _macro(String name,
        {required int entries,
        required int width,
        int? maskSegmentWidth = 8}) =>
    externalSynchronousRamFunctor(
        definitionName: name,
        supportedReadUnderWrite: {_readFirst},
        maximumEntryCount: entries,
        maximumDataWidth: width,
        maximumReadLatency: 1,
        maskSegmentWidth: maskSegmentWidth);

SynchronousMemoryRequest _request({
  int dataWidth = 64,
  int addrWidth = 15,
  int entryCount = 32768,
  int writePorts = 1,
  int readPorts = 1,
  int? maskSegmentWidth = 8,
  int readLatency = 1,
  SynchronousRamReadUnderWrite readUnderWrite = _readFirst,
  SynchronousMemoryAccess access = const SynchronousMemoryAccess.unrestricted(),
}) =>
    SynchronousMemoryRequest(
        dataWidth: dataWidth,
        addrWidth: addrWidth,
        entryCount: entryCount,
        writePortCount: writePorts,
        readPortCount: readPorts,
        maskedWritePorts: List.filled(writePorts, maskSegmentWidth != null),
        maskSegmentWidths: List.filled(writePorts, maskSegmentWidth),
        readLatency: readLatency,
        readUnderWrite: readUnderWrite,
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

void _build(
        SynchronousMemoryFunctor functor,
        Logic clk,
        Logic reset,
        List<DataPortInterface> writes,
        List<SynchronousReadDataPortInterface> reads,
        {int readLatency = 1,
        SynchronousRamReadUnderWrite readUnderWrite = _readFirst}) =>
    functor(
        clk: clk,
        reset: reset,
        writePorts: writes,
        readPorts: reads,
        entryCount: 16,
        readLatency: readLatency,
        readUnderWrite: readUnderWrite,
        name: 'mem');

/// A 16-entry, eight-bit memory with randomized ports.
///
/// A second write port never addresses the word the first one does, because
/// two writes to one address in a cycle are outside a memory's contract.
class _Device extends MiterDevice {
  _Device(
      super.name,
      void Function(Logic clk, Logic reset, List<DataPortInterface> writes,
              List<SynchronousReadDataPortInterface> reads)
          build,
      {int writePorts = 1,
      int readPorts = 1,
      int? maskSegmentWidth}) {
    Logic? firstAddress;
    final writes = <DataPortInterface>[];
    for (var port = 0; port < writePorts; port++) {
      var address = stimulate('wa$port', 4);
      if (firstAddress == null) {
        firstAddress = address;
      } else {
        address = mux(address.eq(firstAddress),
            firstAddress ^ Const(1, width: 4), address);
      }
      final DataPortInterface write;
      if (maskSegmentWidth == null) {
        write = DataPortInterface(8, 4);
      } else {
        write = MaskedDataPortInterface(8, 4, segmentWidth: maskSegmentWidth)
          ..mask.gets(stimulate('wm$port', 8 ~/ maskSegmentWidth));
      }
      writes.add(write
        ..en.gets(stimulate('we$port', 1))
        ..addr.gets(address)
        ..data.gets(stimulate('wd$port', 8)));
    }
    final reads = [
      for (var port = 0; port < readPorts; port++)
        SynchronousReadDataPortInterface(8, 4)
          ..en.gets(stimulate('re$port', 1))
          ..addr.gets(stimulate('ra$port', 4)),
    ];
    build(clk, reset, writes, reads);
    for (final (port, read) in reads.indexed) {
      observe('rd$port', read.data);
      observe('rv$port', read.valid);
    }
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

bool _isModelLeaf(Module module) =>
    module is SynchronousRamModel ||
    module is MemoryModel ||
    module is MemoryAccessViolationReporter;

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  /// Checks [mapped]'s model against [reference] in Dart, Icarus and SystemC.
  Future<void> matches(
    String name,
    SynchronousMemoryFunctor reference,
    SynchronousMemoryFunctor mapped, {
    int writePorts = 1,
    int readPorts = 1,
    int? maskSegmentWidth,
    int readLatency = 1,
    SynchronousRamReadUnderWrite readUnderWrite = _readFirst,
    void Function(MiterDevice built)? verify,
  }) =>
      checkBackendMiter(
        rtl: _Device(
            '${name}_reference',
            (clk, reset, writes, reads) => _build(
                reference, clk, reset, writes, reads,
                readLatency: readLatency, readUnderWrite: readUnderWrite),
            writePorts: writePorts,
            readPorts: readPorts,
            maskSegmentWidth: maskSegmentWidth),
        model: () => _Device(
            '${name}_model',
            (clk, reset, writes, reads) => _build(
                mapped.simulationModel, clk, reset, writes, reads,
                readLatency: readLatency, readUnderWrite: readUnderWrite),
            writePorts: writePorts,
            readPorts: readPorts,
            maskSegmentWidth: maskSegmentWidth),
        select: _isModelLeaf,
        expectations: _validData,
        verify: verify,
        cycles: 240,
      );

  group('read replication', () {
    test('serves three read ports from one-read copies', () async {
      await matches(
          'replicated', synchronousRegisterFileFunctor, _flops().replicated(),
          readPorts: 3, maskSegmentWidth: 4, verify: (built) {
        final copies = _descendants<SynchronousRamModel>(built);
        expect(copies, hasLength(3));
        expect(copies.map((copy) => copy.numReads).toSet(), {1});
        expect(copies.map((copy) => copy.numWrites).toSet(), {1});
      });
    });

    test('groups read ports by what a copy accepts', () {
      final replicated = _flops(maximumReadPorts: 2).replicated();
      expect(replicated.identity, 'flops_copies');
      expect(replicated.capabilities.maximumReadPorts, isNull);
      expect(_refusal(replicated, _request(readPorts: 5)), isNull);
      expect(_refusal(_flops(maximumReadPorts: 2), _request(readPorts: 5)),
          contains('requires 5 read ports'));
      // Replication does not add write ports.
      expect(_refusal(replicated, _request(writePorts: 2, readPorts: 5)),
          contains('requires 2 write ports'));
      expect(() => _flops(maximumReadPorts: null).replicated(),
          throwsArgumentError);
    });
  });

  group('mask adaptation', () {
    test('repeats mask bits for a macro with finer segments', () async {
      final fine = _flops(maskSegmentWidth: 2);
      expect(
          _refusal(fine, _request(maskSegmentWidth: 4)),
          contains('requires 4-bit mask segments; the implementation uses '
              '2-bit segments'));
      expect(
          _refusal(fine.maskAdapted(), _request(maskSegmentWidth: 4)), isNull);
      expect(_refusal(fine.maskAdapted(), _request(maskSegmentWidth: 1)),
          contains('are not a multiple of the 2-bit segments'));
      await matches(
          'fine_masks', synchronousRegisterFileFunctor, fine.maskAdapted(),
          maskSegmentWidth: 4);
    });

    test('builds masks from slices for a macro without them', () async {
      final unmasked = _flops(masks: false);
      expect(_refusal(unmasked, _request()), contains('requires masked'));
      final adapted = unmasked.maskAdapted();
      expect(adapted.identity, 'flops_masks');
      expect(_refusal(adapted, _request()), isNull);
      await matches('sliced_masks', synchronousRegisterFileFunctor, adapted,
          maskSegmentWidth: 4, verify: (built) {
        final slices = _descendants<SynchronousRamModel>(built);
        expect(slices, hasLength(2));
        expect(slices.map((slice) => slice.dataWidth).toSet(), {4});
      });
    });

    test('leaves a macro that accepts any segment width unchanged', () {
      final any = _flops();
      expect(any.maskAdapted(), same(any));
    });
  });

  group('multiple write ports', () {
    test('two masked writers over one-write memories match a flat memory',
        () async {
      await matches('multi_write', synchronousRegisterFileFunctor,
          _flops(maximumReadPorts: null).multiWritten(),
          writePorts: 2, readPorts: 2, maskSegmentWidth: 4, verify: (built) {
        // One copy per writer and the live value table.
        final models = _descendants<SynchronousRamModel>(built);
        expect(models, hasLength(3));
        expect(models.where((model) => model.numWrites == 2), hasLength(1));
      });
    });

    test('mapped copies with a flop table match their model', () async {
      final mapped = _flops(maximumReadPorts: null).multiWritten();
      await checkBackendMiter(
        rtl: _Device(
            'multi_write_mapped',
            (clk, reset, writes, reads) =>
                _build(mapped, clk, reset, writes, reads),
            writePorts: 2,
            readPorts: 2,
            maskSegmentWidth: 4),
        model: () => _Device(
            'multi_write_leaves',
            (clk, reset, writes, reads) =>
                _build(mapped.simulationModel, clk, reset, writes, reads),
            writePorts: 2,
            readPorts: 2,
            maskSegmentWidth: 4),
        select: _isModelLeaf,
        expectations: _validData,
        cycles: 240,
      );
    });

    test('write-first collisions return the newest writer', () async {
      await matches('multi_write_first', synchronousMemoryModelFunctor,
          _oneWriteModel.multiWritten(),
          writePorts: 2, readPorts: 2, readUnderWrite: _writeFirst);
    });

    test('replicated one-port macros serve several writers and readers',
        () async {
      await matches('copies_and_writers', synchronousRegisterFileFunctor,
          _flops().replicated().multiWritten(),
          writePorts: 2, readPorts: 2, readLatency: 2, verify: (built) {
        // Two writers of two read copies each, and the table.
        expect(_descendants<SynchronousRamModel>(built), hasLength(5));
      });
    });

    test('keeps words through reset when the macro does', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic(name: 'reset');
      final writes = List.generate(2, (_) => DataPortInterface(8, 4));
      final read = SynchronousReadDataPortInterface(8, 4);
      _build(
          _macro('macro', entries: 16, width: 8, maskSegmentWidth: null)
              .replicated()
              .multiWritten()
              .simulationModel,
          clk,
          reset,
          writes,
          [read]);
      Future<LogicValue> step({(int, int, int)? write, int? readAddr}) async {
        for (final (index, port) in writes.indexed) {
          port.en.inject(write?.$1 == index ? 1 : 0);
          port.addr.inject(write?.$2 ?? 0);
          port.data.inject(write?.$3 ?? 0);
        }
        read.en.inject(readAddr == null ? 0 : 1);
        read.addr.inject(readAddr ?? 0);
        await clk.nextNegedge;
        return read.data.value;
      }

      Simulator.setMaxSimTime(2000);
      unawaited(Simulator.run());
      reset.inject(1);
      await step();
      await step();
      reset.inject(0);
      expect(await step(readAddr: 3), LogicValue.filled(8, LogicValue.x));
      await step(write: (0, 3, 0x30));
      await step(write: (1, 3, 0x31));
      await step(write: (1, 5, 0x51));
      expect((await step(readAddr: 3)).toInt(), 0x31);
      reset.inject(1);
      await step();
      reset.inject(0);
      expect((await step(readAddr: 3)).toInt(), 0x31);
      expect((await step(readAddr: 5)).toInt(), 0x51);
      await Simulator.endSimulation();
    });

    test('refuses collision policies a table cannot provide', () {
      final writers = _oneWriteModel.multiWritten();
      expect(writers.identity, 'one_write_model_writers');
      expect(writers.capabilities.supportedReadUnderWrite,
          {_readFirst, _writeFirst});
      expect(_refusal(writers, _request(writePorts: 3)), isNull);
      expect(
          _refusal(
              writers,
              _request(
                  writePorts: 3,
                  readUnderWrite: SynchronousRamReadUnderWrite.noChange)),
          contains('does not support noChange'));
      expect(() => _flops(maximumWritePorts: null).multiWritten(),
          throwsArgumentError);
      expect(
          () => SynchronousMemoryFunctor(
                  identity: 'undefined_only',
                  capabilities: SynchronousMemoryCapabilities(
                      supportsMaskedWrites: false,
                      supportedReadUnderWrite: {
                        SynchronousRamReadUnderWrite.undefined
                      },
                      resetBehavior: SynchronousMemoryResetBehavior.none,
                      implementationKind:
                          SynchronousMemoryImplementationKind.external,
                      maximumWritePorts: 1),
                  build: synchronousRegisterFileBuilder)
              .multiWritten(),
          throwsArgumentError);
    });
  });

  group('automatic mapping', () {
    final deep = _macro('macro1kx64', entries: 1024, width: 64);
    final wide = _macro('macro4kx32', entries: 4096, width: 32);

    test('applies only the mappings a request needs', () {
      final mapper = AutomaticMemoryMapper([MemoryMacroOption(deep)]);
      final fits = mapper.plan(_request(entryCount: 1024, addrWidth: 10));
      expect(fits.mappings, isEmpty);
      expect(fits.functor, same(deep));
      expect(fits.instanceCount, 1);

      final tiled = mapper.plan(_request());
      expect(tiled.mappings, ['depthTiled(tileEntryCount: 1024)']);
      expect(tiled.functor.identity, 'macro1kx64_depth1024');
      expect(tiled.instanceCount, 32);
      expect(tiled.cost, 32 * 1024 * 64);

      final everything = mapper.plan(_request(
          dataWidth: 96,
          writePorts: 2,
          readPorts: 3,
          maskSegmentWidth: 16,
          readLatency: 3));
      expect(everything.mappings, [
        'maskAdapted()',
        'widthTiled(sliceWidth: 64)',
        'depthTiled(tileEntryCount: 1024)',
        'replicated()',
        'multiWritten()',
        'outputRegistered(stages: 2)',
      ]);
      // Two slices of 32 tiles, three read copies, two writers.
      expect(everything.instanceCount, 2 * 32 * 3 * 2);
      expect((everything.instanceEntryCount, everything.instanceDataWidth),
          (1024, 64));
    });

    test('banks instead of copying when the client keeps ports apart', () {
      final plan = AutomaticMemoryMapper([MemoryMacroOption(deep)]).plan(
          _request(
              writePorts: 2,
              readPorts: 2,
              access: const SynchronousMemoryAccess.distinctBanks(4)));
      expect(plan.mappings, [
        'depthTiled(tileEntryCount: 1024)',
        'banked(bankCount: 4, mapping: lowAddressBits)',
      ]);
      // Four banks of eight 1K tiles each.
      expect(plan.instanceCount, 32);
    });

    test('chooses the lowest cost, and the earlier option on a tie', () {
      // 32 x 1K x 64 and 16 x 4K x 32 store the same number of bits.
      expect(
          AutomaticMemoryMapper(
                  [MemoryMacroOption(deep), MemoryMacroOption(wide)])
              .plan(_request())
              .option
              .functor,
          same(deep));
      expect(
          AutomaticMemoryMapper(
                  [MemoryMacroOption(wide), MemoryMacroOption(deep)])
              .plan(_request())
              .mappings,
          ['widthTiled(sliceWidth: 32)', 'depthTiled(tileEntryCount: 4096)']);
      // A technology's cost table can prefer the wider macro.
      final areas = {'macro1kx64': 1500.0, 'macro4kx32': 2500.0};
      final costed = AutomaticMemoryMapper([
        for (final functor in [deep, wide])
          MemoryMacroOption(functor,
              instanceCost: (entryCount, dataWidth) =>
                  areas[functor.identity]!),
      ]).plan(_request());
      expect(costed.option.functor, same(wide));
      expect(costed.instanceCount, 16);
      expect(costed.cost, 16 * 2500.0);
    });

    test('skips an option that cannot serve the request', () {
      final segmented =
          _macro('macro_seg4', entries: 1024, width: 64, maskSegmentWidth: 4);
      final mapper = AutomaticMemoryMapper(
          [MemoryMacroOption(deep), MemoryMacroOption(segmented)]);
      // Four-bit segments are not a multiple of the first macro's eight.
      expect(mapper.plan(_request(maskSegmentWidth: 4)).option.functor,
          same(segmented));
      expect(
          () => mapper.plan(_request(readUnderWrite: _writeFirst)),
          throwsA(isA<ArgumentError>().having(
              (error) => error.message,
              'message',
              allOf(
                  contains('No memory option serves the request.'),
                  contains('macro1kx64: '),
                  contains('macro_seg4: '),
                  contains('does not support writeFirst')))));
    });

    test('rejects options it cannot present as one implementation', () {
      expect(() => AutomaticMemoryMapper([]), throwsArgumentError);
      expect(
          () => AutomaticMemoryMapper(
              [MemoryMacroOption(deep), MemoryMacroOption(wide)]),
          returnsNormally);
      expect(
          () => AutomaticMemoryMapper([
                MemoryMacroOption(deep),
                const MemoryMacroOption(synchronousRegisterFileFunctor),
              ]),
          throwsArgumentError);
    });

    test('maps an existing consumer through a memory configuration', () async {
      final mapper = AutomaticMemoryMapper(
          [MemoryMacroOption(deep), MemoryMacroOption(wide)]);
      RamLifo<Logic> stack(MemoryBacking backing) => RamLifo<Logic>(
          clk: Logic(),
          reset: Logic(),
          push: Logic(),
          pushData: Logic(width: 48),
          pop: Logic(),
          depth: 3000,
          memoryConfiguration: MemoryConfiguration(
              backing: backing, sramFunctor: mapper.functor),
          name: '${backing.name}_lifo');
      final mapped = stack(MemoryBacking.sram);
      await mapped.build();
      expect(mapped.memoryBinding.identity, 'automatic');
      final macros = _descendants<ExternalSynchronousRam>(mapped);
      expect(macros.map((macro) => macro.entryCount),
          unorderedEquals([1024, 1024, 952]));
      expect(
          macros.map((macro) => macro.definitionName).toSet(), {'macro1kx64'});

      final modeled = stack(MemoryBacking.model);
      await modeled.build();
      expect(modeled.memoryBinding.identity, 'automatic_model');
      expect(
          _descendants<SynchronousRamModel>(modeled)
              .map((model) => model.entryCount),
          unorderedEquals([1024, 1024, 952]));
    });

    test('the chosen mapping matches a flat memory across backends', () async {
      final mapper = AutomaticMemoryMapper([
        MemoryMacroOption(
            _flops(identity: 'small', maximumEntryCount: 4, masks: false)),
        MemoryMacroOption(
            _flops(identity: 'narrow', maximumDataWidth: 2, masks: false)),
      ]);
      await matches('automatic', synchronousRegisterFileFunctor, mapper.functor,
          writePorts: 2,
          readPorts: 2,
          maskSegmentWidth: 4,
          readLatency: 2, verify: (built) {
        // Two mask slices of four tiles, two read copies, two writers.
        final leaves = _descendants<SynchronousRamModel>(built)
            .where((model) => model.numWrites == 1);
        expect(leaves, hasLength(2 * 4 * 2 * 2));
        expect(leaves.map((leaf) => leaf.entryCount).toSet(), {4});
        expect(leaves.map((leaf) => leaf.dataWidth).toSet(), {4});
      });
    });
  });
}
