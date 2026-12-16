// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// local_checks_fixture.dart
// Exercises the local checks with a stand-in Dart executable.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick and Copilot

import 'dart:io';

import '../../../tool/run_checks.dart';

Future<void> main(List<String> args) async {
  exitCode = await runLocalChecks(dartExecutable: args.single);
}
