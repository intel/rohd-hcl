// Copyright (C) 2022-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// run_checks.dart
// Runs repository checks using the current Dart SDK.
//
// 2022 October 11
// Author: Chykon and Copilot

import 'dart:io';

import 'host_tools.dart';

Future<void> main() async {
  exitCode = await runLocalChecks(dartExecutable: Platform.resolvedExecutable);
}

/// Runs local checks from the repository root, stopping on the first failure.
Future<int> runLocalChecks({required String dartExecutable}) async {
  final root = Directory.current;
  final dartOnly = findToolExecutable('flutter') == null;
  stdout.writeln('Running local checks...');
  if (dartOnly &&
      FileSystemEntity.typeSync('pubspec_overrides.yaml') !=
          FileSystemEntityType.notFound) {
    stderr.writeln('Flutter is unavailable. Move the workspace override aside '
        'as described in CONTRIBUTING.md before running Dart-only checks.');
    return 1;
  }

  final steps = [
    (
      'Install project dependencies',
      [
        ['pub', 'get'],
      ]
    ),
    (
      'Verify project formatting',
      [
        ['format', '--output=none', '--set-exit-if-changed', '.'],
      ]
    ),
    (
      'Analyze project source',
      [
        if (dartOnly)
          for (final directory in ['lib', 'test', 'tool', 'example', 'gen'])
            ['analyze', '--fatal-infos', directory]
        else
          ['analyze', '--fatal-infos'],
      ]
    ),
    (
      'Check project documentation',
      [
        ['tool/generate_family_documentation.dart'],
      ]
    ),
    (
      'Run project tests',
      [
        ['tool/run_tests.dart'],
      ]
    ),
    (
      'Check temporary test files',
      [
        ['tool/gh_actions/check_tmp_test_files.dart'],
      ]
    ),
  ];
  for (final (step, commands) in steps) {
    stdout.writeln('\nStep: $step');
    for (final arguments in commands) {
      final status = await runToolProcess(dartExecutable, arguments, root);
      if (status != 0) {
        stderr.writeln('\nResult: FAILURE ($step, exit code $status)');
        return status;
      }
    }
  }
  stdout.writeln('\nResult: SUCCESS');
  return 0;
}
