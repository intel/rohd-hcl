// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// native_tool_preflight_test.dart
// Counts optional-tool probes across separate Dart test suites.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick and Copilot

@TestOn('vm')
@Tags(['root-test-runner'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:rohd_hcl/src/test/native_test_tools.dart';
import 'package:test/test.dart';

import 'test_runtime_utils.dart';

void main() {
  if (!Platform.isWindows) {
    for (final nonGnuTimeout in [false, true]) {
      test(
          'preflight selects gtimeout with '
          '${nonGnuTimeout ? 'non-GNU' : 'missing'} timeout', () async {
        final fixture =
            await Directory.systemTemp.createTemp('hcl_timeout_probe_');
        addTearDown(() => fixture.delete(recursive: true));
        final log = File.fromUri(fixture.uri.resolve('probe.log'));
        await installTestCommand(fixture, 'gtimeout',
            windows: '',
            posix: 'echo "\$*" >> "\$HCL_PROBE_LOG"\n'
                'echo "timeout (GNU coreutils) fixture"');
        if (nonGnuTimeout) {
          await installTestCommand(fixture, 'timeout',
              windows: '',
              posix: 'echo "timeout \$*" >> "\$HCL_PROBE_LOG"\n'
                  'echo "non-GNU timeout"');
        }
        final suite = File.fromUri(fixture.uri.resolve('timeout_test.dart'));
        await suite.writeAsString('''
import 'dart:io';
import 'package:rohd_hcl/src/test/native_test_tools.dart';
import 'package:test/test.dart';
void main() {
  test('uses the probed executable', () {
    expect(NativeTestTool.timeout.version, contains('GNU coreutils'));
    expect(NativeTestTool.timeout.executable, 'gtimeout');
    expect(Process.runSync(NativeTestTool.timeout.executable, ['--fixture']).exitCode, 0);
  });
}
''');
        final environment = {
          'PATH': fixture.path,
          'CI': 'false',
          'ROHD_REQUIRE_IVERILOG': '0',
          'ROHD_REQUIRE_VERILATOR': '0',
          'ROHD_REQUIRE_SYSTEMC': '0',
          'HCL_PROBE_LOG': log.path,
        };
        final result = await runTestDartTool(
          ['tool/run_tests.dart', '--reporter', 'expanded', suite.path],
          workingDirectory: Directory.current.path,
          environment: {
            for (final entry in Platform.environment.entries)
              if (!environment.containsKey(entry.key.toUpperCase()) &&
                  entry.key.toUpperCase() != nativeTestPreflightVariable)
                entry.key: entry.value,
            ...environment,
          },
        );
        expect(result.exitCode, 0,
            reason: '${result.stdout}\n${result.stderr}');
        expect(await log.readAsLines(), [
          if (nonGnuTimeout) 'timeout --version',
          '--version',
          '--fixture',
        ]);
      });
    }
  }
  for (final broken in [false, true]) {
    test(
        'preflight shares ${broken ? 'probe failure' : 'tool availability'} '
        'across test isolates', () async {
      final fixture = await Directory.systemTemp.createTemp('hcl_probe_test_');
      addTearDown(() => fixture.delete(recursive: true));
      final log = File.fromUri(fixture.uri.resolve('probe.log'));
      final status = broken ? 42 : 0;
      final yosys = await installTestCommand(
        fixture,
        'yosys',
        windows: '>> "%HCL_PROBE_LOG%" echo %*\n'
            'echo fake Yosys\n'
            'exit /b $status',
        posix: 'echo "\$*" >> "\$HCL_PROBE_LOG"\n'
            'echo fake Yosys\n'
            'exit $status',
      );
      final assertion = broken
          ? 'expect(() => NativeTestTool.yosys.version, throwsStateError);'
          : "expect(NativeTestTool.yosys.version, contains('fake Yosys'));";
      final suites = <String>[];
      for (final name in ['first', 'second']) {
        final suite = File.fromUri(fixture.uri.resolve('${name}_test.dart'));
        suites.add(suite.path);
        await suite.writeAsString('''
import 'package:rohd_hcl/src/test/native_test_tools.dart';
import 'package:test/test.dart';

void main() {
  test('$name test reads the preflight', () {
    $assertion
    $assertion
    expect(NativeTestTool.verilator.isAvailable, isFalse);
  });
}
''');
      }
      final environment = {
        'PATH': fixture.path,
        'CI': 'false',
        'ROHD_REQUIRE_IVERILOG': '0',
        'ROHD_REQUIRE_VERILATOR': '0',
        'ROHD_REQUIRE_SYSTEMC': '0',
        'ROHD_YOSYS': yosys.path,
        'HCL_PROBE_LOG': log.path,
      };
      final result = await runTestDartTool(
        ['tool/run_tests.dart', '--reporter', 'expanded', ...suites],
        workingDirectory: Directory.current.path,
        environment: {
          for (final entry in Platform.environment.entries)
            if (!environment.containsKey(entry.key.toUpperCase()) &&
                entry.key.toUpperCase() != nativeTestPreflightVariable)
              entry.key: entry.value,
          ...environment,
        },
      );
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      expect(await log.readAsLines(), ['-V']);
    });
  }
}
