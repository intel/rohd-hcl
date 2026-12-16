// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// test_runtime_utils.dart
// Runs isolated tests and resolves their Dart executable and package roots.
//
// 2026 December 14
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// Runs an isolated test runner and stops it before test fixtures are removed.
Future<ProcessResult> runTestSubprocess(List<String> arguments,
        {required Map<String, String> environment}) =>
    _runDartSubprocess(['test', ...arguments], environment: environment);

/// Compiles a standalone fixture once for a group of isolated policy tests.
///
/// Call from `setUpAll` so the kernel remains available until `tearDownAll`.
Future<String> compileTestFixture(String source) async {
  final directory = await Directory.systemTemp.createTemp('hcl_test_fixture_');
  addTearDown(() => directory.delete(recursive: true));
  final kernel = '${directory.path}/fixture.dill';
  final result = await _runDartSubprocess([
    'compile',
    'kernel',
    '--packages',
    File('.dart_tool/package_config.json').absolute.path,
    '--output',
    kernel,
    source,
  ], environment: Platform.environment);
  expect(result.exitCode, 0,
      reason: 'Failed to compile $source:\n${result.stdout}\n${result.stderr}');
  return kernel;
}

/// Runs a compiled fixture in a fresh process, with assertions enabled.
Future<ProcessResult> runTestFixture(String kernel,
        {required Map<String, String> environment,
        List<String> arguments = const []}) =>
    _runDartSubprocess(['--enable-asserts', kernel, ...arguments],
        environment: environment);

Future<ProcessResult> _runDartSubprocess(List<String> arguments,
    {required Map<String, String> environment}) async {
  final process = await Process.start(testDartExecutable, arguments,
      environment: environment);
  final stdout = process.stdout.transform(utf8.decoder).join();
  final stderr = process.stderr.transform(utf8.decoder).join();
  var exited = false;
  final exitCode = process.exitCode.then((code) {
    exited = true;
    return code;
  });
  addTearDown(() async {
    if (!exited) {
      process.kill(ProcessSignal.sigkill);
    }
    await exitCode;
    await Future.wait([stdout, stderr]);
  });
  return ProcessResult(process.pid, await exitCode, await stdout, await stderr);
}

/// The Dart CLI, including when tests are hosted by Flutter's test engine.
String get testDartExecutable {
  final executable = File(Platform.resolvedExecutable);
  if (!executable.uri.pathSegments.last.startsWith('flutter_tester')) {
    return executable.path;
  }

  final name = Platform.isWindows ? 'dart.exe' : 'dart';
  final bundled = File.fromUri(
      executable.parent.uri.resolve('../../../dart-sdk/bin/$name'));
  if (bundled.existsSync()) {
    return bundled.path;
  }
  for (final directory in (Platform.environment['PATH'] ?? '')
      .split(Platform.isWindows ? ';' : ':')) {
    final candidate = File('${directory.isEmpty ? '.' : directory}/$name');
    if (candidate.existsSync()) {
      return candidate.absolute.path;
    }
  }
  throw StateError('Dart executable not found for Flutter-hosted tests.');
}

/// Resolves an installed package's root from this checkout's package config.
Directory testPackageRoot(String name) {
  final config = File('.dart_tool/package_config.json').absolute;
  final contents =
      jsonDecode(config.readAsStringSync()) as Map<String, dynamic>;
  final packages =
      (contents['packages'] as List<dynamic>).cast<Map<String, dynamic>>();
  final package = packages.singleWhere((entry) => entry['name'] == name);
  return Directory.fromUri(config.uri.resolve(package['rootUri'] as String));
}
