// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_benchmark_basic_cases.dart
// Addressed-memory and FIFO benchmark workloads.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

import 'memory_benchmark_case.dart';

/// Constructs addressed-memory and FIFO benchmark boundaries.
MemoryBenchmarkCase makeBasicBenchmarkCase(String family, int size,
        {required bool software}) =>
    switch (family) {
      'register_file' ||
      'synchronous_memory' ||
      'sram' =>
        _Addressed(family, size, software: software),
      'fifo' || 'async_fifo' => _Fifo(family, size, software: software),
      _ => throw ArgumentError.value(family, 'family'),
    };

class _Addressed extends MemoryBenchmarkCase {
  final String family;

  _Addressed(this.family, int size, {required bool software}) {
    final addressWidth = (size - 1).bitLength;
    final clk = pin('clk');
    final reset = pin('reset');
    final write = DataPortInterface<Logic>(32, addressWidth)
      ..en.gets(pin('we'))
      ..addr.gets(pin('wa', width: addressWidth))
      ..data.gets(pin('wd', width: 32));
    final read = (family == 'synchronous_memory'
        ? SynchronousReadDataPortInterface(32, addressWidth)
        : DataPortInterface<Logic>(32, addressWidth))
      ..en.gets(pin('re'))
      ..addr.gets(pin('ra', width: addressWidth));
    final Object? leaf;
    if (family == 'synchronous_memory') {
      final synchronousRead = read as SynchronousReadDataPortInterface;
      if (software) {
        leaf = MemoryModel<Logic>(clk, reset, [write], [read],
            asyncReset: false,
            synchronousReadValidity: true,
            synchronousEntryCount: size,
            readBeforeWrites: true);
      } else {
        synchronousRegisterFileFunctor(
          clk: clk,
          reset: reset,
          writePorts: [write],
          readPorts: [synchronousRead],
          entryCount: size,
          readLatency: 1,
          readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
          requiredResetBehavior: SynchronousMemoryResetBehavior.clearToZero,
          name: 'memory',
        );
        leaf = null;
      }
      addOutput('valid') <= synchronousRead.valid;
      modelOutputs['rd_valid_0'] = 'valid';
    } else if (family == 'sram') {
      // The inferred SRAM already simulates with sparse Dart storage. Its RTL
      // and behavioral Verilog exports differ in image support, not datapath.
      leaf = InferredSram<Logic>(clk, reset, [write], [read], entryCount: size);
    } else {
      leaf = software
          ? MemoryModel<Logic>.registerFile(clk, reset, [write], [read],
              entryCount: size)
          : RegisterFile<Logic>(clk, reset, [write], [read],
              entryCount: size, resetValue: 0);
    }
    addOutput('data', width: 32) <= read.data;
    modelCandidate = software ? leaf : null;
    mapPorts({
      'clk': 'clk',
      'reset': 'reset',
      'wr_en_0': 'we',
      'wr_addr_0': 'wa',
      'wr_data_0': 'wd',
      'rd_en_0': 're',
      'rd_addr_0': 'ra',
    }, {
      'rd_data_0': 'data',
    });
  }

  @override
  Map<String, int> stimulus(int cycle, int size) {
    final index = cycle - 2;
    final initializing = index >= 0 && index < size;
    return {
      'reset': cycle < 2 ? 1 : 0,
      'we': cycle < 2 ? 0 : (initializing || cycle % 3 != 0 ? 1 : 0),
      'wa': initializing ? index : (cycle * 37 + 3) % size,
      'wd': (cycle * 0x10201) & 0x7fffffff,
      're': 1,
      'ra': (cycle * 17) % size,
    };
  }
}

class _Fifo extends MemoryBenchmarkCase {
  final String family;

  _Fifo(this.family, int size, {required bool software}) {
    const model = MemoryConfiguration(backing: MemoryBacking.model);
    final write = pin('we');
    final read = pin('re');
    final data = pin('wd', width: 32);
    if (family == 'fifo') {
      final fifo = Fifo<Logic>(pin('clk'), pin('reset'),
          writeEnable: write,
          readEnable: read,
          writeData: data,
          depth: size,
          generateOccupancy: true,
          memoryConfiguration: software ? model : null);
      addOutput('data', width: 32) <= fifo.readData;
      addOutput('valid') <= fifo.outputValid;
      addOutput('full') <= fifo.full;
      addOutput('empty') <= fifo.empty;
      addOutput('count', width: fifo.occupancy!.width) <= fifo.occupancy!;
      addOutput('canEnqueue') <= fifo.canEnqueue;
      addOutput('slotReleased') <= fifo.slotReleased;
      modelCandidate = software ? fifo : null;
      mapPorts({
        'clk': 'clk',
        'reset': 'reset',
        'writeEnable': 'we',
        'readEnable': 're',
        'writeData': 'wd',
      }, {
        'readData': 'data',
        'outputValid': 'valid',
        'full': 'full',
        'empty': 'empty',
        'occupancy': 'count',
        'canEnqueue': 'canEnqueue',
        'slotReleased': 'slotReleased',
      });
      outputValidity['data'] = 'valid';
    } else {
      clocks
        ..clear()
        ..addAll(['writeClk', 'readClk']);
      final fifo = AsyncFifo<Logic>(
          writeClk: pin('writeClk'),
          readClk: pin('readClk'),
          writeReset: pin('writeReset'),
          readReset: pin('readReset'),
          writeEnable: write,
          readEnable: read,
          writeData: data,
          depth: size,
          memoryConfiguration: software ? model : null);
      addOutput('data', width: 32) <= fifo.readData;
      addOutput('empty') <= fifo.empty;
      addOutput('full') <= fifo.full;
      outputValidity['data'] = '!empty';
      modelCandidate = software ? fifo : null;
      mapPorts({
        'writeClk': 'writeClk',
        'readClk': 'readClk',
        'writeReset': 'writeReset',
        'readReset': 'readReset',
        'writeEnable': 'we',
        'readEnable': 're',
        'writeData': 'wd',
      }, {
        'readData': 'data',
        'empty': 'empty',
        'full': 'full',
      });
    }
  }

  @override
  void validateFrame(Map<String, int> frame) {
    if (frame['reset'] == 1 ||
        frame['writeReset'] == 1 ||
        frame['readReset'] == 1) {
      return;
    }
    final reading =
        frame['re'] == 1 && frame[family == 'fifo' ? 'clk' : 'readClk'] == 1;
    final writing =
        frame['we'] == 1 && frame[family == 'fifo' ? 'clk' : 'writeClk'] == 1;
    if (reading && output('empty').value != LogicValue.zero) {
      throw StateError('Benchmark FIFO underflow.');
    }
    if (writing &&
        !(family == 'fifo' && reading) &&
        output('full').value != LogicValue.zero) {
      throw StateError('Benchmark FIFO overflow.');
    }
  }

  @override
  Map<String, int> clockValues(int cycle, int phase) => {
        for (final clock in clocks)
          clock: phase == 1 &&
                  (family == 'fifo' ||
                      cycle < 2 ||
                      (clock == 'writeClk' ? cycle % 3 != 0 : cycle.isEven))
              ? 1
              : 0,
      };

  @override
  Map<String, int> stimulus(int cycle, int size) {
    // Keep requests legal without feeding backend-dependent outputs into the
    // stimulus. The asynchronous schedule leaves CDC settling gaps and counts
    // actual write/read edges before issuing transfers.
    final block = ((cycle - 2) ~/ size) % 4;
    var writing = block == 0 || block == 1;
    var reading = block == 1 || block == 2;
    if (family == 'async_fifo') {
      final period = 3 * size + 8;
      final offset = (cycle - 2) % period;
      final start = cycle - offset;
      int writeEdges(int c) => c - c ~/ 3;
      final written = writeEdges(start + size - 1) - writeEdges(start - 1);
      final readStart = start + size + 4;
      final readOrdinal = cycle ~/ 2 - (readStart - 1) ~/ 2;
      writing = offset < size;
      reading = cycle >= readStart && readOrdinal <= written;
    }
    return {
      if (family == 'fifo')
        'reset': cycle < 2 ? 1 : 0
      else ...{
        'writeReset': cycle < 2 ? 1 : 0,
        'readReset': cycle < 2 ? 1 : 0,
      },
      'we': cycle >= 2 && writing ? 1 : 0,
      're': cycle >= 2 && reading ? 1 : 0,
      'wd': (cycle * 0x10201) & 0x7fffffff,
    };
  }
}
