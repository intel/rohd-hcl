// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// optional_tool_test_utils.dart
// Quietly reports optional native-tool skips.
//
// 2026 December 7
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:test/test.dart';
// Older test_api releases do not export Invoker.
// ignore: implementation_imports
import 'package:test_api/src/backend/invoker.dart' show Invoker;

final _skipReasons = Expando<Set<String>>();

/// Marks the test skipped without printing repeated reasons on successful runs.
void markOptionalToolTestSkipped(String reason) {
  final invoker = Invoker.current;
  if (invoker == null) {
    throw StateError('Optional tool skips must be reported inside a test.');
  }
  final reasons = _skipReasons[invoker] ??= <String>{};
  if (reasons.add(reason)) {
    printOnFailure(reason);
    invoker.skip();
  }
}
