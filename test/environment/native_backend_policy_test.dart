// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// native_backend_policy_test.dart
// Tests optional and required native backends in isolated processes.
//
// 2026 December 7
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:test/test.dart';

import 'test_runtime_utils.dart';

void main() {
  late Directory fixture;
  late File marker;
  final backendFixture =
      File('test/environment/fixtures/native_backend_policy_fixture.dart')
          .absolute
          .path;
  final preflight =
      File('tool/gh_actions/prepare_systemc_test.dart').absolute.path;
  late String compiledFixture;

  setUpAll(() async {
    compiledFixture = await compileTestFixture(backendFixture);
  });

  setUp(() async {
    fixture = await Directory.systemTemp.createTemp('hcl_native_policy_');
    marker = File('${fixture.path}/marker');
  });

  tearDown(() async {
    await fixture.delete(recursive: true);
  });

  Future<ProcessResult> run(
      String file, String? name, Map<String, String> overrides) {
    final environment = {
      ...Platform.environment,
      'PATH': fixture.path,
      'CI': 'false',
      'ROHD_REQUIRE_VERILATOR': '0',
      'ROHD_REQUIRE_SYSTEMC': '0',
      'NATIVE_POLICY_MARKER': marker.path,
      'NATIVE_POLICY_FAIL': '0',
      ...overrides,
    };
    if (file == backendFixture) {
      return runTestFixture(compiledFixture,
          arguments: [if (name != null) name], environment: environment);
    }
    return runTestSubprocess(
      [
        file,
        '--reporter',
        'expanded',
        if (name != null) ...['--name', name],
      ],
      environment: environment,
    );
  }

  for (final name in [
    'Verilator comparison',
    'Verilator lint',
    'SystemC harness',
    'SystemC comparison',
  ]) {
    test('$name is optional locally and required in CI', () async {
      final local = await run(backendFixture, name, {});
      expect(local.exitCode, 0, reason: '${local.stdout}\n${local.stderr}');
      expect(local.stdout, contains('All tests skipped'));
      expect(local.stdout, isNot(contains('not found')));
      expect(await marker.readAsString(), 'ok');
      await marker.delete();

      final ci = await run(backendFixture, name, {'CI': 'true'});
      expect(ci.exitCode, isNot(0), reason: '${ci.stdout}\n${ci.stderr}');
      expect(ci.stdout, isNot(contains('All tests skipped')));
      expect(marker.existsSync(), isFalse);
    });

    test('$name reports a skipped reason when a later assertion fails',
        () async {
      final result =
          await run(backendFixture, name, {'NATIVE_POLICY_FAIL': '1'});
      expect(result.exitCode, isNot(0));
      expect(result.stdout, contains('not found'));
      expect(await marker.readAsString(), 'ok');
    });

    test('$name can be required locally', () async {
      final variable = name.startsWith('Verilator')
          ? 'ROHD_REQUIRE_VERILATOR'
          : 'ROHD_REQUIRE_SYSTEMC';
      final result = await run(backendFixture, name, {variable: '1'});
      expect(result.exitCode, isNot(0),
          reason: '${result.stdout}\n${result.stderr}');
      expect(result.stdout, isNot(contains('All tests skipped')));
      expect(marker.existsSync(), isFalse);
    });
  }

  test('real SystemC preflight fails without the compiler', () async {
    final result = await run(preflight, null, {'CI': 'true'});
    expect(result.exitCode, isNot(0),
        reason: '${result.stdout}\n${result.stderr}');
    expect(result.stdout, isNot(contains('All tests skipped')));
  });

  test('async FIFO still runs Icarus when SystemC is missing', () async {
    final executable = await compileTestFixture(
      File('test/environment/fixtures/fake_iverilog.dart').absolute.path,
      executable: true,
    );
    for (final name in ['iverilog', 'vvp']) {
      final tool = File.fromUri(
        fixture.uri.resolve(Platform.isWindows ? '$name.exe' : name),
      );
      await installTestExecutable(executable, tool);
    }
    final fifo = File('test/flow_control/storage/fifo_model_backing_test.dart')
        .absolute
        .path;
    final result = await run(
        fifo, 'async FIFO Verilog execution replay depth 2 stages 2', {
      'ROHD_SKIP_IVERILOG': '0',
      'ROHD_REQUIRE_IVERILOG': '0',
      'ICARUS_POLICY_FAIL_COMPILE_MARKER': marker.path,
    });
    expect(result.exitCode, isNot(0));
    expect(result.stdout, contains('intentional Icarus compile failure'));
    expect(await marker.readAsString(), 'called');
  });
}
