// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synchronous_memory_benchmark.dart
// Compare the flop and sparse synchronous-memory implementations.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

class _BenchmarkMemory extends Module {
  _BenchmarkMemory({
    required Logic clk,
    required Logic reset,
    required Logic writeEnable,
    required Logic writeAddress,
    required Logic writeData,
    required Logic writeMask,
    required Logic readEnable,
    required Logic readAddress,
    required int depth,
    required SynchronousMemoryFunctor functor,
  }) {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    final write = MaskedDataPortInterface<Logic>(32, writeAddress.width)
      ..en.gets(addInput('we', writeEnable))
      ..addr.gets(addInput('wa', writeAddress, width: writeAddress.width))
      ..data.gets(addInput('wd', writeData, width: 32))
      ..mask.gets(addInput('wm', writeMask, width: 4));
    final read = SynchronousReadDataPortInterface(32, readAddress.width)
      ..en.gets(addInput('re', readEnable))
      ..addr.gets(addInput('ra', readAddress, width: readAddress.width));
    functor(
      clk: clk,
      reset: reset,
      writePorts: [write],
      readPorts: [read],
      entryCount: depth,
      readLatency: 1,
      readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
      requiredResetBehavior: SynchronousMemoryResetBehavior.clearToZero,
      name: 'memory',
    );
    addOutput('data', width: 32) <= read.data;
    addOutput('valid') <= read.valid;
  }
}

/// Run each backing in a fresh process for comparable peak RSS.
Future<void> main(List<String> arguments) async {
  int option(String name, int fallback) => int.parse(arguments
      .firstWhere((arg) => arg.startsWith('--$name='),
          orElse: () => '--$name=$fallback')
      .substring(name.length + 3));
  final depth = option('depth', 128);
  final cycles = option('cycles', 1000);
  if (depth < 1 || cycles < 1) {
    throw ArgumentError('Depth and cycle count must be positive.');
  }
  final software = arguments.contains('--software');
  final addressWidth = depth == 1 ? 1 : (depth - 1).bitLength;
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic()..put(1);
  final writeEnable = Logic()..put(0);
  final writeAddress = Logic(width: addressWidth)..put(0);
  final writeData = Logic(width: 32)..put(0);
  final writeMask = Logic(width: 4)..put(0);
  final readEnable = Logic()..put(0);
  final readAddress = Logic(width: addressWidth)..put(0);
  final timer = Stopwatch()..start();
  final memory = _BenchmarkMemory(
    clk: clk,
    reset: reset,
    writeEnable: writeEnable,
    writeAddress: writeAddress,
    writeData: writeData,
    writeMask: writeMask,
    readEnable: readEnable,
    readAddress: readAddress,
    depth: depth,
    functor: software
        ? synchronousMemoryModelFunctor
        : synchronousRegisterFileFunctor,
  );
  final constructionMicros = timer.elapsedMicroseconds;
  timer.reset();
  await memory.build();
  final buildMicros = timer.elapsedMicroseconds;
  final expected = List<int>.filled(depth, 0);
  Simulator.setMaxSimTime((cycles + 4) * 10);
  unawaited(Simulator.run());
  await clk.nextPosedge;
  await clk.nextNegedge;
  reset.put(0);
  var checksum = 0;
  timer.reset();
  for (var cycle = 0; cycle < cycles; cycle++) {
    final readIndex = (cycle * 17) % depth;
    final writeIndex = (cycle * 37 + 3) % depth;
    final enabled = cycle % 5 != 0;
    final writing = cycle % 3 != 0;
    final value = (cycle * 0x10201) & 0xffffffff;
    final mask = cycle.isEven ? 15 : 5;
    final answer = enabled ? expected[readIndex] : 0;
    readEnable.put(enabled ? 1 : 0);
    readAddress.put(readIndex);
    writeEnable.put(writing ? 1 : 0);
    writeAddress.put(writeIndex);
    writeData.put(value);
    writeMask.put(mask);
    if (writing) {
      for (var byte = 0; byte < 4; byte++) {
        if ((mask & (1 << byte)) != 0) {
          final byteMask = 0xff << (byte * 8);
          expected[writeIndex] =
              (expected[writeIndex] & ~byteMask) | (value & byteMask);
        }
      }
    }
    await clk.nextPosedge;
    await clk.nextNegedge;
    final actual = memory.output('data').value;
    if (!actual.isValid ||
        actual.toInt() != answer ||
        memory.output('valid').value !=
            (enabled ? LogicValue.one : LogicValue.zero)) {
      throw StateError('Incorrect response at cycle $cycle: '
          'expected $answer, got $actual.');
    }
    checksum = ((checksum * 33) ^ answer) & 0x7fffffff;
  }
  final simulationMicros = timer.elapsedMicroseconds;
  await Simulator.endSimulation();
  // The benchmark's result is intentionally machine-readable.
  // ignore: avoid_print
  print(jsonEncode({
    'implementation': software ? 'software' : 'flop',
    'depth': depth,
    'data_width': 32,
    'cycles': cycles,
    'construction_us': constructionMicros,
    'build_us': buildMicros,
    'simulation_us': simulationMicros,
    'peak_rss_bytes': ProcessInfo.maxRss,
    'checksum': checksum,
  }));
}
