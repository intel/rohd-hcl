// Copyright (C) 2024 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// example_test.dart
// Tests that the examples run.
//
// 2024 September 24
// Author: Max Korbel <max.korbel@intel.com>

import 'package:test/test.dart';

import '../../example/clock_gating_example.dart' as clock_gating_example;
import '../../example/example.dart' as example;
import '../../example/memory_example.dart' as memory_example;
import '../../example/tagged_client_ordering_example.dart' as tagged_ordering;
import '../../example/tagged_feedback_saturation_example.dart' as saturation;

void main() {
  test('examples run', () async {
    for (final exMain in [example.main, clock_gating_example.main]) {
      await exMain(noPrint: true);
    }
  });

  test('a memory simulates as a model and generates its implementations',
      () => memory_example.main(noPrint: true));

  test('client ordering allows independent reply progress',
      () => tagged_ordering.main(noPrint: true));

  test('one feedback slot restores progress under tag saturation',
      () => saturation.main(noPrint: true));
}
