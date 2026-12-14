// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tapped_delay_line_test.dart
// Tests for selected delay taps and contiguous sliding windows.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../environment/icarus_test_utils.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('stored taps hold while delay zero stays live in generated RTL',
      () async {
    final delayLine = TappedDelayLine(
      Logic(width: 4),
      clk: Logic(),
      tapDelays: const [0, 2, 4],
      enable: Logic(),
      reset: Logic(),
      dataName: 'sample',
    );
    await delayLine.build();

    final vectors = [
      Vector({'clk': 0, 'reset': 1, 'enable': 1, 'sample_in': 0}, {}),
      Vector({'clk': 1, 'reset': 1, 'enable': 1, 'sample_in': 0}, {}),
      Vector({'clk': 0, 'reset': 0, 'enable': 1, 'sample_in': 1},
          {'tap_0': 1, 'tap_2': 0, 'tap_4': 0}),
      Vector({'clk': 1, 'reset': 0, 'enable': 1, 'sample_in': 1}, {}),
      Vector({'clk': 0, 'reset': 0, 'enable': 1, 'sample_in': 2},
          {'tap_0': 2, 'tap_2': 0, 'tap_4': 0}),
      Vector({'clk': 1, 'reset': 0, 'enable': 1, 'sample_in': 2}, {}),
      Vector({'clk': 0, 'reset': 0, 'enable': 1, 'sample_in': 3},
          {'tap_0': 3, 'tap_2': 1, 'tap_4': 0}),
      Vector({'clk': 1, 'reset': 0, 'enable': 1, 'sample_in': 3}, {}),
      Vector({'clk': 0, 'reset': 0, 'enable': 1, 'sample_in': 4},
          {'tap_0': 4, 'tap_2': 2, 'tap_4': 0}),
      Vector({'clk': 1, 'reset': 0, 'enable': 1, 'sample_in': 4}, {}),
      Vector({'clk': 0, 'reset': 0, 'enable': 0, 'sample_in': 9},
          {'tap_0': 9, 'tap_2': 3, 'tap_4': 1}),
      Vector({'clk': 1, 'reset': 0, 'enable': 0, 'sample_in': 9}, {}),
      Vector({'clk': 0, 'reset': 0, 'enable': 0, 'sample_in': 10},
          {'tap_0': 10, 'tap_2': 3, 'tap_4': 1}),
    ];

    await SimCompare.checkFunctionalVector(delayLine, vectors);
    checkIverilogVector(delayLine, vectors);
  });

  test('tap ordering follows the requested delays', () async {
    final delayLine = TappedDelayLine(
      Logic(width: 3),
      clk: Logic(),
      tapDelays: const [3, 0, 1],
    );
    await delayLine.build();

    expect(delayLine.tapDelays, orderedEquals([3, 0, 1]));
    expect(delayLine.taps.map((tap) => tap.name),
        orderedEquals(['tap_3', 'tap_0', 'tap_1']));
    expect(delayLine.tap(0), same(delayLine.taps[1]));
    expect(() => delayLine.tap(2), throwsArgumentError);
  });

  test('sliding window exposes contiguous newest-to-oldest samples', () async {
    final window = SlidingWindow(
      Logic(width: 3),
      clk: Logic(),
      reset: Logic(),
      windowLength: 3,
    );
    await window.build();

    expect(window.tapDelays, orderedEquals([0, 1, 2]));
    expect(window.window, orderedEquals(window.taps));

    final vectors = [
      Vector({'clk': 0, 'reset': 1, 'data_in': 0}, {}),
      Vector({'clk': 1, 'reset': 1, 'data_in': 0}, {}),
      Vector({'clk': 0, 'reset': 0, 'data_in': 5},
          {'tap_0': 5, 'tap_1': 0, 'tap_2': 0}),
      Vector({'clk': 1, 'reset': 0, 'data_in': 5}, {}),
      Vector({'clk': 0, 'reset': 0, 'data_in': 6},
          {'tap_0': 6, 'tap_1': 5, 'tap_2': 0}),
      Vector({'clk': 1, 'reset': 0, 'data_in': 6}, {}),
      Vector({'clk': 0, 'reset': 0, 'data_in': 7},
          {'tap_0': 7, 'tap_1': 6, 'tap_2': 5}),
    ];

    await SimCompare.checkFunctionalVector(window, vectors);
    checkIverilogVector(window, vectors);
  });

  test('delay and window configurations are validated', () {
    expect(
      () => TappedDelayLine(
        Logic(),
        clk: Logic(),
        tapDelays: const [],
      ),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => TappedDelayLine(
        Logic(),
        clk: Logic(),
        tapDelays: const [0, -1],
      ),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => TappedDelayLine(
        Logic(),
        clk: Logic(),
        tapDelays: const [1, 1],
      ),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => SlidingWindow(
        Logic(),
        clk: Logic(),
        windowLength: 0,
      ),
      throwsA(isA<RohdHclException>()),
    );
  });
}
