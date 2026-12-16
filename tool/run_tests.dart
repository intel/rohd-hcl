// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// run_tests.dart
// Runs the root Dart suite with a shared optional-native-tool preflight.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick and Copilot

import 'dart:io';

import 'package:rohd_hcl/src/test/native_test_tools.dart';

import '../test/environment/systemc_test_utils.dart';

Future<void> main(List<String> args) async {
  exitCode = await runRootTests(
    args,
    dartExecutable: Platform.resolvedExecutable,
  );
}

/// Checks required backends and runs the root test suite.
Future<int> runRootTests(
  List<String> args, {
  required String dartExecutable,
}) async {
  const requireIcarus = 'ROHD_REQUIRE_IVERILOG';
  const requireVerilator = 'ROHD_REQUIRE_VERILATOR';
  const requireSystemC = 'ROHD_REQUIRE_SYSTEMC';
  final environment = {
    if (Platform.environment['CI'] == 'true')
      for (final key in [requireIcarus, requireVerilator, requireSystemC])
        key: '1',
  };
  bool required(String key) =>
      (environment[key] ?? Platform.environment[key]) == '1';

  if (required(requireIcarus)) {
    if (Platform.environment['ROHD_SKIP_IVERILOG'] == '1') {
      stderr.writeln('Icarus cannot be skipped when it is required.');
      return 1;
    }
    for (final tool in [NativeTestTool.iverilog, NativeTestTool.vvp]) {
      if (!tool.isAvailable) {
        stderr.writeln(
          'Required Icarus executable not found: ${tool.executable}',
        );
        return 1;
      }
    }
  }
  if (required(requireVerilator) && !NativeTestTool.verilator.isAvailable) {
    stderr.writeln('Required Verilator executable not found: verilator');
    return 1;
  }

  Future<int> run(List<String> arguments) async {
    final runner = await Process.start(
      dartExecutable,
      ['run', 'test:test', ...arguments],
      environment: environment,
      mode: ProcessStartMode.inheritStdio,
    );
    final status = await runner.exitCode;
    return status;
  }

  final directory = Directory.systemTemp.createTempSync('hcl_test_tools_');
  try {
    final snapshot = File.fromUri(directory.uri.resolve('preflight.json'));
    writeNativeTestPreflight(snapshot, captureNativeSystemCProbe());
    environment[nativeTestPreflightVariable] = snapshot.path;
    if (required(requireSystemC)) {
      final prepared = await run([
        'tool/gh_actions/prepare_systemc_test.dart',
        '--concurrency=1',
      ]);
      if (prepared != 0) {
        return prepared;
      }
    }
    final status = await run(args);
    return status;
  } finally {
    directory.deleteSync(recursive: true);
  }
}
