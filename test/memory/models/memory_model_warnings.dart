// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_model_warnings.dart
// Checks exact Dart diagnostics for intentional invalid memory accesses.
//
// 2026 December 12
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:convert';

import 'package:test/test.dart';

/// Expected console diagnostic for an intentional four-state write.
const invalidWriteWarning =
    'WARNING: Memory write has unknown (X/Z) address or control bits '
    '(enable/mask). Storage follows its invalid-write policy. '
    'Check reset and write-control initialization before the first clock '
    'edge if this is unintended.';

/// Include model construction: simulator listeners print in the zone where
/// they were registered, not necessarily the zone that runs the clock.
void testWithMemoryWarnings(String name, Future<void> Function() body,
    {required List<String> warnings, Timeout? timeout}) {
  test(
      name,
      () => expectLater(
          body,
          prints(isA<String>().having(const LineSplitter().convert,
              'diagnostic lines', unorderedEquals(warnings)))),
      timeout: timeout);
}
