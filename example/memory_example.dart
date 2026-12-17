// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_example.dart
// Example of simulating a deep memory and generating its implementations.
//
// 2026 December 17
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

// This executable example prints results for interactive inspection.
// ignore_for_file: avoid_print

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// A design with a 64K x 32 memory. It does not say how the memory is built.
class Scratchpad extends Module {
  /// The word read, one cycle after an enabled read.
  Logic get readData => output('readData');

  /// Whether [readData] is the response to a read.
  Logic get readValid => output('readValid');

  /// Creates the design.
  Scratchpad(
    Logic clk,
    Logic reset, {
    required Logic writeEnable,
    required Logic writeAddress,
    required Logic writeData,
    required Logic readEnable,
    required Logic readAddress,
  }) : super(name: 'scratchpad') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    final write = DataPortInterface(32, 16)
      ..en.gets(addInput('writeEnable', writeEnable))
      ..addr.gets(addInput('writeAddress', writeAddress, width: 16))
      ..data.gets(addInput('writeData', writeData, width: 32));
    final read = SynchronousReadDataPortInterface(32, 16)
      ..en.gets(addInput('readEnable', readEnable))
      ..addr.gets(addInput('readAddress', readAddress, width: 16));

    configuredSynchronousMemory(clk, reset, [write], [read],
        entryCount: 1 << 16, name: 'storage');

    addOutput('readData', width: 32) <= read.data;
    addOutput('readValid') <= read.valid;
  }
}

/// A 4K x 32 SRAM macro that the target flow supplies, described by its
/// Verilog pins.
final sramMacro = externalSynchronousRamFunctor(
  definitionName: 'sram4096x32',
  minimumEntryCount: 4096,
  maximumEntryCount: 4096,
  minimumDataWidth: 32,
  maximumDataWidth: 32,
  maximumReadLatency: 1,
  supportedReadUnderWrite: {SynchronousRamReadUnderWrite.readFirst},
  portPins: const Sram1R1WPins(
    readClock: 'CLK',
    writeClock: 'CLK',
    readAddress: 'RADDR',
    writeAddress: 'WADDR',
    readData: 'Q',
    writeData: 'D',
    readEnable: SramControlPin('REN', activeLow: true),
    writeEnable: SramControlPin('WEN', activeLow: true),
  ),
);

/// Simulates the design, then generates each form of its memory.
Future<void> main({bool noPrint = false}) async {
  void report(String line) {
    if (!noPrint) {
      print(line);
    }
  }

  await Simulator.reset();
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic(name: 'reset');
  final writeEnable = Logic(name: 'writeEnable');
  final writeAddress = Logic(name: 'writeAddress', width: 16);
  final writeData = Logic(name: 'writeData', width: 32);
  final readEnable = Logic(name: 'readEnable');
  final readAddress = Logic(name: 'readAddress', width: 16);
  Scratchpad design() => Scratchpad(clk, reset,
      writeEnable: writeEnable,
      writeAddress: writeAddress,
      writeData: writeData,
      readEnable: readEnable,
      readAddress: readAddress);

  // Simulate. The memory is a sparse model: none of its 64K words is
  // elaborated.
  final scratchpad = design();
  await scratchpad.build();
  unawaited(Simulator.run());
  reset.inject(1);
  writeEnable.inject(0);
  readEnable.inject(0);
  await clk.nextPosedge;
  reset.inject(0);
  writeEnable.inject(1);
  writeAddress.inject(0xbeef);
  writeData.inject(0xc0ffee);
  await clk.nextPosedge;
  writeEnable.inject(0);
  readEnable.inject(1);
  readAddress.inject(0xbeef);
  await clk.nextPosedge;
  readEnable.inject(0);
  await clk.nextNegedge;
  final response = scratchpad.readData.value.toInt();
  await Simulator.endSimulation();
  if (!scratchpad.readValid.value.toBool() || response != 0xc0ffee) {
    throw StateError('The memory did not return the word written.');
  }
  report('Simulated read: 0x${response.toRadixString(16)}');

  // Reach the contents of any memory in the design by its instance name.
  final memories = MemoryService(scratchpad);
  final storage = memories.memories['storage']!.contents;
  report('Stored word:    0x${storage.peek(0xbeef).toInt().toRadixString(16)}');
  storage.poke(0x0100, LogicValue.ofInt(0x1234, 32));
  final saved = memories.snapshot();
  memories.restore(saved);

  // Generate synthesizable SystemVerilog. Without an SRAM, the memory is an
  // inferable array.
  final rtl = scratchpad.dumpSystemVerilog();
  report('Inferable array: '
      '${rtl.contains('logic [31:0] words [0:65535];')}');

  // Generate the simulation model instead, without changing the design.
  MemoryService(scratchpad, view: MemoryOutputView.model);
  final model = scratchpad.dumpSystemVerilog();
  report('Model output:    ${model.contains('module MemoryModel')}');
  await Simulator.reset();

  // Use SRAM macros. The same design is constructed with an implementation
  // in scope, still simulates as one sparse model, and elaborates its 16
  // macros only to generate them.
  final mapped = MemoryConfigurationScope.run(
      MemoryConfiguration(sramFunctor: sramMacro.depthTiled()), design);
  await mapped.build();
  final macros = await MemoryService(mapped).generateSystemVerilog();
  final instances = RegExp('^sram4096x32 ', multiLine: true).allMatches(macros);
  if (instances.length != 16) {
    throw StateError('Expected 16 macros, found ${instances.length}.');
  }
  report('SRAM macros:     ${instances.length}');
  await Simulator.reset();
}
