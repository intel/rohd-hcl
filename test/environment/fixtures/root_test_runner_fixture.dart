// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// root_test_runner_fixture.dart
// Exercises the root runner with a stand-in Dart executable.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick and Copilot

import 'dart:io';

import '../../../tool/run_tests.dart';

Future<void> main(List<String> args) async {
  exitCode = await runRootTests(
    args.skip(1).toList(),
    dartExecutable: args.first,
  );
}
