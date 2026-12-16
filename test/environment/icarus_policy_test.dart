// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// icarus_policy_test.dart
// Exercises optional Icarus checks in isolated test processes.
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
  late File iverilog;
  final policyFixture =
      File('test/environment/fixtures/icarus_policy_fixture.dart')
          .absolute
          .path;
  late String compiledFixture;
  late String compiledIverilog;

  setUpAll(() async {
    compiledFixture = await compileTestFixture(policyFixture);
    compiledIverilog = await compileTestFixture(
      File('test/environment/fixtures/fake_iverilog.dart').absolute.path,
      executable: true,
    );
  });

  setUp(() async {
    fixture = await Directory.systemTemp.createTemp('hcl_icarus_policy_');
    marker = File('${fixture.path}/marker');
    iverilog = File.fromUri(
        fixture.uri.resolve(Platform.isWindows ? 'iverilog.exe' : 'iverilog'));
  });

  tearDown(() async {
    await fixture.delete(recursive: true);
  });

  Future<ProcessResult> run(Map<String, String> overrides,
      {String? testFile, String? testName}) {
    final environment = {
      ...Platform.environment,
      'PATH': fixture.path,
      'CI': 'false',
      'ROHD_SKIP_IVERILOG': '0',
      'ROHD_REQUIRE_IVERILOG': '0',
      'ICARUS_POLICY_MARKER': marker.path,
      'ICARUS_POLICY_FAIL': '0',
      'ICARUS_POLICY_ASSERT': '0',
      'ICARUS_POLICY_BUILD_ONLY': '0',
      'ICARUS_POLICY_WARNING': '0',
      'ICARUS_POLICY_ERROR': '0',
      'ICARUS_POLICY_UNSUPPORTED_ENUM': '0',
      'ICARUS_POLICY_IMPLICIT_ENUM': '0',
      'ICARUS_POLICY_PROBE_ERROR': '0',
      'ICARUS_POLICY_PACKED_PROBE_ERROR': '0',
      'ICARUS_TOOL_LOG': '${fixture.path}/tool.log',
      ...overrides,
    };
    if (testFile == null) {
      return runTestFixture(compiledFixture, environment: environment);
    }
    return runTestSubprocess(
      [
        File(testFile).absolute.path,
        '--reporter',
        'expanded',
        if (testName != null) ...['--plain-name', testName],
      ],
      environment: environment,
    );
  }

  Future<void> installFakeIverilog() =>
      installTestExecutable(compiledIverilog, iverilog);

  test('missing Icarus skips comparisons but continues the test', () async {
    final result = await run({});
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    expect(result.stdout, contains('All tests skipped'));
    expect(result.stdout, isNot(contains('Icarus executable not found')));
    expect(await marker.readAsString(), 'ok');
  });

  test('compiled fixtures keep Dart assertions enabled', () async {
    final result = await run({'ICARUS_POLICY_ASSERT': '1'});
    expect(result.exitCode, isNot(0));
    expect(result.stdout, contains('intentional policy fixture assertion'));
    expect(marker.existsSync(), isFalse);
  });

  test('known Icarus diagnostic is quiet but real errors remain visible',
      () async {
    await installFakeIverilog();
    final quiet = await run({
      'ICARUS_POLICY_BUILD_ONLY': '1',
      'ICARUS_POLICY_WARNING': '1',
    });
    expect(quiet.exitCode, 0, reason: '${quiet.stdout}\n${quiet.stderr}');
    expect(quiet.stdout, isNot(contains('sorry: constant selects')));
    final failure = await run({
      'ICARUS_POLICY_BUILD_ONLY': '1',
      'ICARUS_POLICY_WARNING': '1',
      'ICARUS_POLICY_ERROR': '1',
    });
    expect(failure.exitCode, isNot(0));
    expect(failure.stdout, contains('error: a real compiler error'));
  });

  test('an assertion after a skipped comparison still fails', () async {
    final result = await run({'ICARUS_POLICY_FAIL': '1'});
    expect(result.exitCode, isNot(0));
    expect(result.stdout, contains('Icarus executable not found: iverilog'));
    expect(await marker.readAsString(), 'ok');
  });

  test('unsupported enum operations use packed SystemVerilog', () async {
    await installFakeIverilog();
    final supported = await run({'ICARUS_POLICY_BUILD_ONLY': '1'});
    expect(supported.exitCode, 0,
        reason: '${supported.stdout}\n${supported.stderr}');
    final log = File('${fixture.path}/tool.log');
    expect(await log.readAsString(), contains('enum generated'));
    await log.delete();
    final unsupported = await run({
      'ICARUS_POLICY_BUILD_ONLY': '1',
      'ICARUS_POLICY_UNSUPPORTED_ENUM': '1',
    });
    expect(unsupported.exitCode, 0,
        reason: '${unsupported.stdout}\n${unsupported.stderr}');
    expect(await log.readAsString(), isNot(contains('enum generated')));
    await log.delete();
    final implicit = await run({
      'ICARUS_POLICY_BUILD_ONLY': '1',
      'ICARUS_POLICY_IMPLICIT_ENUM': '1',
    });
    expect(implicit.exitCode, 0,
        reason: '${implicit.stdout}\n${implicit.stderr}');
    expect(await log.readAsString(), isNot(contains('enum generated')));
  });

  test('unexpected enum capability probe errors fail explicitly', () async {
    await installFakeIverilog();
    final result = await run({
      'ICARUS_POLICY_BUILD_ONLY': '1',
      'ICARUS_POLICY_PROBE_ERROR': '1',
    });
    expect(result.exitCode, isNot(0));
    expect(result.stdout, contains('unexpected probe failure'));
    expect(marker.existsSync(), isFalse);
    final packedFailure = await run({
      'ICARUS_POLICY_BUILD_ONLY': '1',
      'ICARUS_POLICY_UNSUPPORTED_ENUM': '1',
      'ICARUS_POLICY_PACKED_PROBE_ERROR': '1',
    });
    expect(packedFailure.exitCode, isNot(0));
    expect(packedFailure.stdout, contains('unexpected packed probe failure'));
    expect(marker.existsSync(), isFalse);
  });

  test('compile-only comparisons do not require vvp', () async {
    await installFakeIverilog();
    final result = await run({'ICARUS_POLICY_BUILD_ONLY': '1'});
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    expect(result.stdout, isNot(contains('All tests skipped')));
    final toolLog = await File('${fixture.path}/tool.log').readAsString();
    expect(toolLog, contains('-g2012'));
    expect(toolLog, contains('-Wall'));
    expect(await marker.readAsString(), 'ok');
  });

  test('simulation skips if vvp is missing', () async {
    await installFakeIverilog();
    final result = await run({});
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    expect(result.stdout, contains('All tests skipped'));
    expect(await File('${fixture.path}/tool.log').readAsString(),
        isNot(contains('-g2012')));
    expect(await marker.readAsString(), 'ok');
  });

  for (final (file, name) in [
    (
      'test/flow_control/ready_valid/routing/'
          'virtual_channel_link_qualification_test.dart',
      'typed flits and fences retain VC and order under stalls',
    ),
    (
      'test/flow_control/ready_valid/routing/'
          'ready_valid_virtual_output_queue_switch_icarus_test.dart',
      'shared-capacity iSLIP VOQ switch compiles in Icarus',
    ),
  ]) {
    test('$name skips without Icarus and fails when required', () async {
      final local = await run({}, testFile: file, testName: name);
      expect(local.exitCode, 0, reason: '${local.stdout}\n${local.stderr}');
      expect(local.stdout, contains('All tests skipped'));

      final required =
          await run({'CI': 'true'}, testFile: file, testName: name);
      expect(required.exitCode, isNot(0),
          reason: '${required.stdout}\n${required.stderr}');
      expect(required.stdout, contains('Icarus executable not found'));
    });
  }

  test('an installed but unlaunchable tool fails rather than skipping',
      () async {
    if (Platform.isWindows) {
      await iverilog.writeAsString('not an executable\n');
    } else {
      // The launcher reports a missing file even though the PATH entry exists.
      await Link(iverilog.path).create('${fixture.path}/missing-iverilog');
    }
    final result = await run({});
    expect(result.exitCode, isNot(0));
    expect(result.stdout, contains('ProcessException'));
    expect(marker.existsSync(), isFalse);
  });

  test('explicit skip does not invoke an installed Icarus', () async {
    await installFakeIverilog();
    final result = await run({'ROHD_SKIP_IVERILOG': '1'});
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    expect(result.stdout, contains('All tests skipped'));
    expect(File('${fixture.path}/tool.log').existsSync(), isFalse);
    expect(await marker.readAsString(), 'ok');
  });

  test('required and CI checks fail instead of skipping missing tools',
      () async {
    for (final environment in [
      {'ROHD_REQUIRE_IVERILOG': '1'},
      {'CI': 'true'},
      {'ROHD_REQUIRE_IVERILOG': '1', 'ROHD_SKIP_IVERILOG': '1'},
    ]) {
      final result = await run(environment);
      expect(result.exitCode, isNot(0), reason: '$environment');
      expect(result.stdout, isNot(contains('All tests skipped')));
      expect(marker.existsSync(), isFalse);
    }
  });
}
