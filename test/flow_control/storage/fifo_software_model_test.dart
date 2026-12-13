// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// fifo_software_model_test.dart
// Compares FifoSoftwareModel with the synchronous Fifo.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  // Random traffic deliberately includes overflow and underflow, where the
  // model must move pointers and overwrite storage exactly as the RTL does.
  for (final (depth, initial) in [(1, 0), (2, 2), (5, 3), (8, 0)]) {
    test('model matches RTL for depth $depth with $initial initial entries',
        () async {
      const width = 6;
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final writeEnable = Logic();
      final readEnable = Logic();
      final writeData = Logic(width: width);
      final initialValues = [for (var i = 0; i < initial; i++) i + 40];
      final fifo = Fifo(clk, reset,
          writeEnable: writeEnable,
          readEnable: readEnable,
          writeData: writeData,
          depth: depth,
          initialValues: initialValues);
      await fifo.build();
      final model = FifoSoftwareModel<int>(depth,
          resetFill: 0, initialValues: initialValues);
      final random = Random(depth);
      for (final signal in [writeEnable, readEnable, writeData]) {
        signal.inject(0);
      }
      reset.inject(1);
      Simulator.setMaxSimTime(5000);
      unawaited(Simulator.run());

      var resetting = true;
      for (var cycle = 0; cycle < 400; cycle++) {
        await clk.nextNegedge;
        if (resetting) {
          model.reset();
        }
        expect(fifo.readData.value.toInt(), model.readData,
            reason: 'cycle $cycle readData');
        expect(fifo.full.value.toBool(), model.full, reason: 'cycle $cycle');
        expect(fifo.empty.value.toBool(), model.empty, reason: 'cycle $cycle');
        final write = random.nextBool();
        final read = random.nextBool();
        final data = random.nextInt(1 << width);
        writeEnable.put(write ? 1 : 0);
        readEnable.put(read ? 1 : 0);
        writeData.put(data);
        resetting = cycle < 2 || cycle == 200;
        reset.put(resetting ? 1 : 0);
        if (!resetting) {
          model.commit(write: write, read: read, writeData: data);
        }
      }
      await Simulator.endSimulation();
    });
  }
}
