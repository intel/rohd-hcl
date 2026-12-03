// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// mask_round_robin_arbiter_model_test.dart
// Compares MaskRoundRobinArbiterModel with MaskRoundRobinArbiter.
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

  // Random requests, including idle cycles and a mid-run reset, must produce
  // the same grant every cycle, so the mask advances identically.
  for (final count in [1, 3, 8]) {
    test('model grants match RTL for $count requesters', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final requests = [for (var i = 0; i < count; i++) Logic()];
      final arbiter = MaskRoundRobinArbiter(requests, clk: clk, reset: reset);
      await arbiter.build();
      final model = MaskRoundRobinArbiterModel(count);
      final random = Random(count);
      reset.inject(1);
      for (final request in requests) {
        request.inject(0);
      }
      Simulator.setMaxSimTime(5000);
      unawaited(Simulator.run());

      var modelReset = true;
      for (var cycle = 0; cycle < 400; cycle++) {
        await clk.nextNegedge;
        if (modelReset) {
          model.reset();
        }
        final bits = [for (var i = 0; i < count; i++) random.nextInt(3) == 0];
        for (var i = 0; i < count; i++) {
          requests[i].put(bits[i] ? 1 : 0);
        }
        modelReset = cycle < 2 || cycle == 200;
        reset.put(modelReset ? 1 : 0);
        final grant = model.select((i) => bits[i]);
        final rtlGrants = [for (final g in arbiter.grants) g.value.toBool()];
        expect(rtlGrants.indexWhere((g) => g), grant ?? -1,
            reason: 'cycle $cycle requests $bits');
        if (!modelReset) {
          model.commit(grant);
        }
      }
      await Simulator.endSimulation();
    });
  }
}
