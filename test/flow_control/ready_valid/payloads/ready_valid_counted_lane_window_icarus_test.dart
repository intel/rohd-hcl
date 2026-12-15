// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_counted_lane_window_icarus_test.dart
// Compiles the counted-lane sliding window with Icarus Verilog.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

CompactedLanes<Logic> countedLanes(String name) => CompactedLanes<Logic>(
    TypedLogicArray<Logic, LogicValue>(
        [4], ({name}) => Logic(name: name, width: 8),
        name: name),
    countWidth: 3,
    name: name);

void main() {
  test('counted-lane window compiles in Icarus', () async {
    final window = ReadyValidCountedLaneWindow(
        clk: Logic(),
        reset: Logic(),
        advanceCount: Logic(width: 3),
        upstream: ReadyAndValidInterface<CompactedLanes<Logic>>(
            countedLanes('input')),
        downstream: ReadyAndValidInterface<CompactedLanes<Logic>>(
            countedLanes('output')));
    await _compileWithIcarus(window, 'ready_valid_window');
  });

  test('scheduled counted-lane window compiles nested in Icarus', () async {
    await _compileWithIcarus(
      _ScheduledWindowHarness(),
      'scheduled_window',
    );
  });
}

Future<void> _compileWithIcarus(Module module, String name) async {
  await module.build();
  final directory = Directory('build/p07_icarus')..createSync(recursive: true);
  final sourcePath = '${directory.path}/$name.sv';
  try {
    File(sourcePath).writeAsStringSync(module.dumpSystemVerilog());
    if (!SimCompare.canRunIcarus(buildOnly: true)) {
      return;
    }
    final result =
        Process.runSync('iverilog', ['-g2012', '-tnull', sourcePath]);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  } finally {
    if (directory.existsSync()) {
      directory.deleteSync(recursive: true);
    }
  }
}

class _ScheduledWindowHarness extends Module {
  _ScheduledWindowHarness()
      : super(definitionName: 'ScheduledCountedLaneWindowHarness') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final load = addInput('load', Logic());
    final write = addInput('write', Logic());
    final advance = addInput('advance', Logic());
    final advanceCount = addInput('advanceCount', Logic(width: 3), width: 3);
    final clear = addInput('clear', Logic());
    final input = addTypedInput('inputLanes', countedLanes('input'));
    final core = ScheduledCountedLaneWindow<Logic>(
      clk: clk,
      reset: reset,
      inputLanes: input,
      load: load,
      write: write,
      advance: advance,
      advanceCount: advanceCount,
      clear: clear,
    );
    addOutput('bufferedCount', width: core.bufferedCount.width) <=
        core.bufferedCount;
    addOutput('firstLane', width: 8) <= core.window.lanes.arrayElements.first;
  }
}
