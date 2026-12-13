// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// model_replaceability_miter_test.dart
// Four-way miters replacing RTL memories with their behavioral models.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import 'backend_miter_utils.dart';
import 'csr/csr_model_test.dart' show csrSoftwareTestConfig;

/// Front-door addresses covering every register and two unmapped holes.
const _csrAddresses = [0, 4, 8, 16, 24, 64, 1, 100];

Logic _lookup(Logic select, List<int> values, int width) {
  Logic constant(int value) =>
      Logic(width: width)..gets(Const(value, width: width));
  var result = constant(values.last);
  for (var i = values.length - 2; i >= 0; i--) {
    result = mux(select.eq(i), constant(values[i]), result);
  }
  return result;
}

void _driveCsrBackdoors(
    MiterDevice device,
    CsrContainer csr,
    Iterable<(String, String)> registers,
    CsrBackdoorInterface Function(String block, String register) backdoor) {
  for (final (block, register) in registers) {
    final port = backdoor(block, register);
    final name = '${block}_$register';
    if (port.wrEn != null) {
      port.wrEn! <= device.stimulate('${name}_we', 1);
      port.wrData! <= device.stimulate('${name}_wd', port.wrData!.width);
    }
    if (port.rdData != null) {
      device.observe('${name}_rd', port.rdData!);
    }
  }
}

class _CsrTopDevice extends MiterDevice {
  _CsrTopDevice({required bool model, required bool asyncReset})
      : super('csr_top_miter_${asyncReset ? 'async' : 'sync'}') {
    final read = DataPortInterface(16, 8);
    final write = DataPortInterface(16, 8);
    read.en <= stimulate('re', 1);
    read.addr <= _lookup(stimulate('ra', 3), _csrAddresses, 8);
    write.en <= stimulate('we', 1);
    write.addr <= _lookup(stimulate('wa', 3), _csrAddresses, 8);
    write.data <= stimulate('wd', 16);
    final config = csrSoftwareTestConfig(asyncReset: asyncReset);
    final top = CsrTop(
      config: config,
      clk: clk,
      reset: reset,
      frontRead: read,
      frontWrite: write,
      allowLargerRegisters: true,
      implementationConfiguration: CsrImplementationConfiguration(
          implementation:
              model ? CsrImplementation.model : CsrImplementation.rtl),
    );
    observe('rd', read.data);
    _driveCsrBackdoors(
        this,
        top,
        [
          for (final block in config.blocks)
            for (final register in block.registers) (block.name, register.name)
        ],
        top.getBackdoorPortsByName);
  }
}

class _CsrBlockDevice extends MiterDevice {
  _CsrBlockDevice({required bool model}) : super('csr_block_miter') {
    final config = csrSoftwareTestConfig().blocks.first;
    final read = DataPortInterface(16, 8);
    final write = DataPortInterface(16, 8);
    read.en <= stimulate('re', 1);
    read.addr <= _lookup(stimulate('ra', 3), _csrAddresses, 8);
    write.en <= stimulate('we', 1);
    write.addr <= _lookup(stimulate('wa', 3), _csrAddresses, 8);
    write.data <= stimulate('wd', 16);
    final binding = CsrBlockBinding(
      config: config,
      clk: clk,
      reset: reset,
      frontRead: read,
      frontWrite: write,
      allowLargerRegisters: true,
      implementationConfiguration: CsrImplementationConfiguration(
          implementation:
              model ? CsrImplementation.model : CsrImplementation.rtl),
    );
    observe('rd', read.data);
    _driveCsrBackdoors(
        this,
        binding.module,
        [for (final register in config.registers) (config.name, register.name)],
        (_, register) => binding.getBackdoorPortsByName(register));
  }
}

class _ParallelAssociativeDevice extends MiterDevice {
  _ParallelAssociativeDevice({required bool model, required int entryCount})
      : super('parallel_associative_miter_E$entryCount') {
    final indexWidth = max(1, (entryCount - 1).bitLength);
    final updates = [
      for (var i = 0; i < 2; i++)
        TypedAssociativeUpdatePortInterface(Logic(width: 3),
            indexWidth: indexWidth)
          ..en.gets(stimulate('ue$i', 1))
          ..index.gets(stimulate('ui$i', indexWidth))
          ..key.gets(stimulate('uk$i', 3))
          ..entryValid.gets(stimulate('uv$i', 1)),
    ];
    final lookups = [
      for (var i = 0; i < 2; i++)
        TypedAssociativeLookupPortInterface(Logic(width: 3),
            indexWidth: indexWidth, matchEntryCount: entryCount)
          ..en.gets(stimulate('le$i', 1))
          ..key.gets(stimulate('lk$i', 3)),
    ];
    final side = AssociativeIndexedSideReadRequest(indexWidth: indexWidth)
      ..index.gets(stimulate('si', indexWidth));
    final memory = (model
        ? parallelAssociativeMemoryModelFunctor
        : parallelAssociativeMemoryFunctor)(
      clk: clk,
      reset: reset,
      updatePorts: updates,
      lookupPorts: lookups,
      sideReadRequests: [side],
      requiresValidityMask: true,
      entryCount: entryCount,
      lookupLatency: 0,
      duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
      matchSelection: AssociativeMatchSelection.lowestIndex,
      resultShape: AssociativeResultShape.matchVectorAndSelectedIndex,
      lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
      updateCollisionPolicy: AssociativeUpdateCollisionPolicy.highestPortWins,
      name: 'memory',
    ).memory!;
    for (final (i, lookup) in lookups.indexed) {
      observe('hit$i', lookup.hit);
      observe('index$i', lookup.index);
      observe('match$i', lookup.matchVector!);
    }
    final validity = memory as AssociativeValidityMaskProvider;
    observe('validMask', validity.validMask!);
    final response =
        (memory as AssociativeMultiIndexedSideReadProvider).sideReadResponses;
    observe('sideKey', response.single.key);
    observe('sideValid', response.single.entryValid);
  }
}

class _SynchronousMemoryDevice extends MiterDevice {
  _SynchronousMemoryDevice(
      {required bool model,
      required int readLatency,
      required SynchronousRamReadUnderWrite readUnderWrite})
      : super('synchronous_memory_miter_L${readLatency}_'
            '${readUnderWrite.name}') {
    final write = DataPortInterface(8, 3)
      ..en.gets(stimulate('we', 1))
      ..addr.gets(stimulate('wa', 3))
      ..data.gets(stimulate('wd', 8));
    final read = SynchronousReadDataPortInterface(8, 3)
      ..en.gets(stimulate('re', 1))
      ..addr.gets(stimulate('ra', 3));
    (model ? synchronousMemoryModelFunctor : synchronousRegisterFileFunctor)(
      clk: clk,
      reset: reset,
      writePorts: [write],
      readPorts: [read],
      entryCount: 6,
      readLatency: readLatency,
      readUnderWrite: readUnderWrite,
      requiredResetBehavior: SynchronousMemoryResetBehavior.clearToZero,
      name: 'memory',
    );
    observe('rd', read.data);
    observe('rv', read.valid);
  }
}

class _FifoDevice extends MiterDevice {
  _FifoDevice(
      {required bool model,
      required bool behavioralControl,
      required int depth,
      required bool bypass})
      : super('fifo_miter_D${depth}_B${bypass ? 1 : 0}') {
    // Requests are kept legal. ROHD's SystemC translation of one-bit
    // arithmetic does not wrap, so overflowing a depth-one occupancy count
    // would compare the translator rather than the model.
    final writeEnable = Logic(name: 'writeEnable');
    final readEnable = Logic(name: 'readEnable');
    final fifo = Fifo<Logic>(
      clk,
      reset,
      writeEnable: writeEnable,
      writeData: stimulate('wd', 8),
      readEnable: readEnable,
      depth: depth,
      generateBypass: bypass,
      generateOccupancy: true,
      generateError: true,
      memoryConfiguration: MemoryConfiguration(
          backing: model ? MemoryBacking.model : MemoryBacking.flop),
      behavioralControl: model && behavioralControl,
    );
    // The behavioral FIFO requires known controls, which the outputs only
    // provide once reset has been applied.
    readEnable <= ~reset & stimulate('re', 1) & ~fifo.empty;
    writeEnable <= ~reset & stimulate('we', 1) & (~fifo.full | readEnable);
    for (final (name, signal) in [
      ('rd', fifo.readData),
      ('full', fifo.full),
      ('empty', fifo.empty),
      ('canEnqueue', fifo.canEnqueue),
      ('outputValid', fifo.outputValid),
      ('slotReleased', fifo.slotReleased),
      ('occupancy', fifo.occupancy!),
      ('error', fifo.error!),
    ]) {
      observe(name, signal);
    }
  }
}

class _AsyncFifoDevice extends MiterDevice {
  _AsyncFifoDevice({required bool model, required int depth})
      : super('async_fifo_miter_D$depth') {
    final fifo = AsyncFifo<Logic>(
      writeClk: clk,
      readClk: clk,
      writeReset: reset,
      readReset: reset,
      writeEnable: stimulate('we', 1),
      writeData: stimulate('wd', 8),
      readEnable: stimulate('re', 1),
      depth: depth,
      memoryConfiguration: MemoryConfiguration(
          backing: model ? MemoryBacking.model : MemoryBacking.flop),
    );
    observe('rd', fifo.readData);
    observe('full', fifo.full);
    observe('empty', fifo.empty);
  }
}

/// Writes every entry after reset before allowing reads, so that a two-state
/// boundary never observes an unwritten SRAM word.
class _InferredSramDevice extends MiterDevice {
  _InferredSramDevice() : super('inferred_sram_miter') {
    const entries = 6;
    final initializing = Logic(name: 'initializing');
    final next = Logic(name: 'next', width: 3);
    Sequential(clk, reset: reset, [
      If(initializing, then: [next < next + 1]),
    ]);
    initializing <= next.lt(entries);
    Logic inRange(Logic address) =>
        mux(address.lt(entries), address, address - entries);
    final write = DataPortInterface(8, 3)
      ..en.gets(initializing | stimulate('we', 1))
      ..addr.gets(mux(initializing, next, inRange(stimulate('wa', 3))))
      ..data.gets(stimulate('wd', 8));
    final read = DataPortInterface(8, 3)
      ..en.gets(~initializing & stimulate('re', 1))
      ..addr.gets(inRange(stimulate('ra', 3)));
    InferredSram<Logic>(clk, reset, [write], [read], entryCount: entries);
    observe('rd', read.data);
  }
}

Iterable<Module> _descendants(Module module) sync* {
  for (final child in module.subModules) {
    yield child;
    yield* _descendants(child);
  }
}

/// Compares outputs once reset has completed; RTL and models may differ in
/// how they report state that reset has not yet defined.
Map<String, Object> _afterReset(int step, Map<String, LogicValue> outputs) =>
    step < 4
        ? const {}
        : {
            for (final output in outputs.entries)
              output.key:
                  output.value.isValid ? output.value.toInt() : output.value,
          };

void main() {
  tearDown(Simulator.reset);

  const timeout = Timeout(Duration(minutes: 4));

  for (final asyncReset in [false, true]) {
    test('CSR top model replaces RTL, asyncReset=$asyncReset', timeout: timeout,
        () async {
      await checkBackendMiter(
        rtl: _CsrTopDevice(model: false, asyncReset: asyncReset),
        model: () => _CsrTopDevice(model: true, asyncReset: asyncReset),
        select: (module) => module is CsrTop && module.model != null,
        verify: (device) => expect(
            _descendants(device).whereType<CsrTop>().single.model, isNotNull),
        expectations: _afterReset,
        cycles: 120,
      );
    });
  }

  test('CSR block model replaces RTL', timeout: timeout, () async {
    await checkBackendMiter(
      rtl: _CsrBlockDevice(model: false),
      model: () => _CsrBlockDevice(model: true),
      select: (module) => module is CsrBlockModel,
      verify: (device) =>
          expect(_descendants(device).whereType<CsrBlockModel>(), hasLength(1)),
      expectations: _afterReset,
      cycles: 120,
    );
  });

  for (final entryCount in [1, 3, 4]) {
    test(
        'parallel associative memory model replaces RTL with $entryCount '
        'entries',
        timeout: timeout, () async {
      await checkBackendMiter(
        rtl: _ParallelAssociativeDevice(model: false, entryCount: entryCount),
        model: () =>
            _ParallelAssociativeDevice(model: true, entryCount: entryCount),
        select: (module) => module is ParallelAssociativeMemoryModel,
        verify: (device) => expect(
            _descendants(device).whereType<ParallelAssociativeMemoryModel>(),
            hasLength(1)),
        expectations: _afterReset,
        cycles: 80,
      );
    });
  }

  for (final readLatency in [1, 2]) {
    // The flop RTL supports only read-first collisions.
    for (final readUnderWrite in [SynchronousRamReadUnderWrite.readFirst]) {
      test(
          'synchronous memory model replaces RTL with latency $readLatency, '
          '${readUnderWrite.name}',
          timeout: timeout, () async {
        await checkBackendMiter(
          rtl: _SynchronousMemoryDevice(
              model: false,
              readLatency: readLatency,
              readUnderWrite: readUnderWrite),
          model: () => _SynchronousMemoryDevice(
              model: true,
              readLatency: readLatency,
              readUnderWrite: readUnderWrite),
          select: (module) => module is MemoryModel,
          verify: (device) => expect(
              _descendants(device).whereType<MemoryModel>(), hasLength(1)),
          expectations: _afterReset,
          cycles: 80,
        );
      });
    }
  }

  for (final behavioralControl in [true, false]) {
    for (final (depth, bypass) in [(1, false), (3, true), (4, false)]) {
      test(
          'FIFO model replaces RTL, depth $depth, bypass $bypass, '
          'behavioral control $behavioralControl',
          timeout: timeout, () async {
        await checkBackendMiter(
          rtl: _FifoDevice(
              model: false,
              behavioralControl: behavioralControl,
              depth: depth,
              bypass: bypass),
          model: () => _FifoDevice(
              model: true,
              behavioralControl: behavioralControl,
              depth: depth,
              bypass: bypass),
          select: (module) => behavioralControl
              ? module is Fifo && module.behavioralControl
              : module is MemoryModel,
          verify: (device) => expect(
              behavioralControl
                  ? _descendants(device)
                      .whereType<Fifo>()
                      .single
                      .behavioralControl
                  : _descendants(device).whereType<MemoryModel>().isNotEmpty,
              isTrue),
          expectations: _afterReset,
          cycles: 80,
        );
      });
    }
  }

  for (final depth in [2, 4]) {
    test('async FIFO model storage replaces RTL, depth $depth',
        timeout: timeout, () async {
      await checkBackendMiter(
        rtl: _AsyncFifoDevice(model: false, depth: depth),
        model: () => _AsyncFifoDevice(model: true, depth: depth),
        select: (module) => module is MemoryModel,
        verify: (device) =>
            expect(_descendants(device).whereType<MemoryModel>(), isNotEmpty),
        expectations: _afterReset,
        cycles: 80,
      );
    });
  }

  test('inferred SRAM simulates alike in Dart, Icarus, and SystemC',
      timeout: timeout, () async {
    await checkBackendMiter(
      rtl: _InferredSramDevice(),
      model: _InferredSramDevice.new,
      select: (module) => module is InferredSram,
      expectations: _afterReset,
      cycles: 80,
    );
  });
}
