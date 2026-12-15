// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// run_scripts_test.dart
// Tests local and CI test runners and Confapp web modes.
//
// 2026 December 14
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

void main() {
  late Directory fixture;
  late Directory bin;
  late File log;

  Future<void> executable(String path, String contents) async {
    final file = File(path);
    await file.writeAsString('#!/bin/bash\n$contents\n');
    final result = await Process.run('chmod', ['+x', file.path]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
  }

  Future<void> linkCommands(Map<String, String> commands) async {
    for (final entry in commands.entries) {
      await Link('${bin.path}/${entry.key}').create(entry.value);
    }
  }

  Future<ProcessResult> run(
    String script, {
    List<String> arguments = const [],
    Map<String, String> environment = const {},
    String? workingDirectory,
  }) =>
      Process.run(
        '/bin/bash',
        [script, ...arguments],
        workingDirectory: workingDirectory,
        environment: {'LOG': log.path, ...environment},
        includeParentEnvironment: false,
      );

  setUp(() async {
    fixture = await Directory.systemTemp.createTemp('hcl_script_runner_');
    bin = await Directory('${fixture.path}/bin').create();
    log = File('${fixture.path}/calls');
  });

  tearDown(() async {
    await fixture.delete(recursive: true);
  });

  group('local checks', () {
    setUp(() async {
      await Directory('${fixture.path}/tool/gh_actions')
          .create(recursive: true);
      await File('tool/run_checks.sh')
          .copy('${fixture.path}/tool/run_checks.sh');
      await executable('${fixture.path}/dart', r'echo "dart $*" >> "$LOG"');
      for (final name in [
        'install_dependencies',
        'verify_formatting',
        'analyze_source',
        'generate_documentation',
        'run_tests',
        'check_tmp_test',
      ]) {
        await executable('${fixture.path}/tool/gh_actions/$name.sh',
            'echo "$name" >> "\$LOG"');
      }
    });

    Future<ProcessResult> runChecks() => run(
          'tool/run_checks.sh',
          workingDirectory: fixture.path,
          environment: {'PATH': fixture.path},
        );

    test('runs Dart-only checks without Flutter', () async {
      final result = await runChecks();
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(await log.readAsLines(), [
        'dart pub get',
        'verify_formatting',
        for (final directory in ['lib', 'test', 'tool', 'example', 'gen'])
          'dart analyze --fatal-infos $directory',
        'generate_documentation',
        'run_tests',
        'check_tmp_test',
      ]);
    });

    test('preserves the workspace override without Flutter', () async {
      final override = File('${fixture.path}/pubspec_overrides.yaml');
      await override.writeAsString('workspace: [confapp]\n');
      final result = await runChecks();
      expect(result.exitCode, isNot(0));
      expect(result.stderr, contains('Move the workspace override aside'));
      expect(await override.readAsString(), 'workspace: [confapp]\n');
      expect(log.existsSync(), isFalse);
    });
  });

  group('Confapp analysis', () {
    setUp(() async {
      await Directory('${fixture.path}/tool/gh_actions')
          .create(recursive: true);
      await Directory('${fixture.path}/confapp/lib/hcl')
          .create(recursive: true);
      await File('tool/gh_actions/analyze_flutter_source.sh')
          .copy('${fixture.path}/tool/gh_actions/analyze_flutter_source.sh');
      await linkCommands({'dirname': '/usr/bin/dirname'});
      await executable('${bin.path}/dart', r'''
echo "dart $*" >> "$LOG"
if [[ "${FAIL_GENERATOR:-0}" == 1 ]]; then exit 1; fi
: > "$SOURCE_FILE"''');
      await executable('${bin.path}/flutter', r'''
[[ -f "$SOURCE_FILE" ]] || exit 1
echo "flutter $* $PWD" >> "$LOG"''');
    });

    Future<ProcessResult> analyze({bool failGenerator = false}) => run(
          'tool/gh_actions/analyze_flutter_source.sh',
          workingDirectory: fixture.path,
          environment: {
            'PATH': bin.path,
            'SOURCE_FILE':
                '${fixture.path}/confapp/lib/hcl/module_source_assets.dart',
            if (failGenerator) 'FAIL_GENERATOR': '1',
          },
        );

    test('generates the source map before analysis', () async {
      final result = await analyze();
      expect(result.exitCode, 0, reason: '${result.stderr}');
      final root = fixture.resolveSymbolicLinksSync();
      expect(await log.readAsLines(), [
        'dart $root/confapp/tool/generate_module_source_assets.dart',
        'flutter analyze --fatal-infos $root/confapp',
      ]);
    });

    test('does not analyze after generation fails', () async {
      final result = await analyze(failGenerator: true);
      expect(result.exitCode, isNot(0));
      final root = fixture.resolveSymbolicLinksSync();
      expect(await log.readAsLines(), [
        'dart $root/confapp/tool/generate_module_source_assets.dart',
      ]);
    });
  });

  group('OSS CAD Suite installer', () {
    final script =
        File('tool/gh_actions/install_opencadsuite.sh').absolute.path;

    Future<ProcessResult> runInstaller(
        String system, String architecture) async {
      await executable('${bin.path}/uname', '''
case "\$1" in
  -s) echo "$system" ;;
  -m) echo "$architecture" ;;
esac''');
      await executable('${bin.path}/sudo', r'echo "$*" >> "$LOG"');
      final result = await run(script, environment: {'PATH': bin.path});
      return result;
    }

    for (final (system, architecture) in [
      ('Darwin', 'arm64'),
      ('Linux', 'aarch64'),
    ]) {
      test('rejects $system $architecture before invoking sudo', () async {
        final result = await runInstaller(system, architecture);
        expect(result.exitCode, isNot(0));
        expect(result.stderr, contains('supports Linux x86-64 only'));
        expect(log.existsSync(), isFalse);
      });
    }

    test('runs installation commands on Linux x86-64', () async {
      final result = await runInstaller('Linux', 'x86_64');
      expect(result.exitCode, 0, reason: '${result.stderr}');
      final calls = await log.readAsLines();
      expect(calls.first, 'apt-get update');
      expect(calls.last, 'tar -xzf oss-cad-suite-build.tgz');
    });
  });

  group('root test runner', () {
    final script = File('tool/gh_actions/run_tests.sh').absolute.path;

    setUp(() async {
      await executable('${fixture.path}/dart', r'''
echo "$ROHD_REQUIRE_IVERILOG:$ROHD_REQUIRE_VERILATOR:$ROHD_REQUIRE_SYSTEMC:$*" \
  >> "$LOG"''');
    });

    Future<ProcessResult> runTests(
            [Map<String, String> environment = const {}]) =>
        run(script,
            arguments: ['test/example_test.dart'],
            environment: {'PATH': fixture.path, ...environment});

    test('runs locally without Flutter or native tools', () async {
      final result = await runTests();
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(
          await log.readAsLines(), [':::run test:test test/example_test.dart']);
    });

    test('CI rejects missing Icarus before running tests', () async {
      final result = await runTests({'CI': 'true'});
      expect(result.exitCode, isNot(0));
      expect(result.stderr, contains('Required Icarus executable not found'));
      expect(log.existsSync(), isFalse);
    });

    test('CI rejects missing vvp before running tests', () async {
      await executable('${fixture.path}/iverilog', 'exit 0');
      final result = await runTests({'CI': 'true'});
      expect(result.exitCode, isNot(0));
      expect(
          result.stderr, contains('Required Icarus executable not found: vvp'));
      expect(log.existsSync(), isFalse);
    });

    test('CI rejects missing Verilator before running tests', () async {
      await executable('${fixture.path}/iverilog', 'exit 0');
      await executable('${fixture.path}/vvp', 'exit 0');
      final result = await runTests({'CI': 'true'});
      expect(result.exitCode, isNot(0));
      expect(
          result.stderr, contains('Required Verilator executable not found'));
      expect(log.existsSync(), isFalse);
    });

    test('CI stops when the SystemC preflight fails', () async {
      for (final name in ['iverilog', 'vvp', 'verilator']) {
        await executable('${fixture.path}/$name', 'exit 0');
      }
      await executable('${fixture.path}/dart', r'''
echo "$*" >> "$LOG"
exit 42''');
      final result = await runTests({'CI': 'true'});
      expect(result.exitCode, 42);
      expect(await log.readAsLines(), [
        'run test:test tool/gh_actions/prepare_systemc_test.dart --concurrency=1',
      ]);
    });

    test('CI requires backends and prepares SystemC before tests', () async {
      for (final name in ['iverilog', 'vvp', 'verilator']) {
        await executable('${fixture.path}/$name', 'exit 0');
      }
      final result = await runTests({'CI': 'true'});
      expect(result.exitCode, 0, reason: '${result.stderr}');
      const prepare = '1:1:1:run test:test '
          'tool/gh_actions/prepare_systemc_test.dart --concurrency=1';
      expect(await log.readAsLines(), [
        prepare,
        '1:1:1:run test:test test/example_test.dart',
      ]);
    });

    test('required Icarus cannot be explicitly skipped', () async {
      await executable('${fixture.path}/iverilog', 'exit 0');
      await executable('${fixture.path}/vvp', 'exit 0');
      final result = await runTests(
          {'ROHD_REQUIRE_IVERILOG': '1', 'ROHD_SKIP_IVERILOG': '1'});
      expect(result.exitCode, isNot(0));
      expect(result.stderr, contains('cannot be skipped'));
      expect(log.existsSync(), isFalse);
    });
  });

  group('Confapp test runner', () {
    const interop = 'run test:test --platform chrome '
        'test/hcl/view/screen/browser_interop_web_test.dart';
    const tracing = 'test --no-pub --platform chrome '
        'test/hcl/view/screen/flc_trace_data_test.dart';

    setUp(() async {
      await Directory('${fixture.path}/tool/gh_actions')
          .create(recursive: true);
      await Directory('${fixture.path}/confapp/tool').create(recursive: true);
      await Directory('${fixture.path}/build/confapp').create(recursive: true);
      await File('tool/gh_actions/run_flutter_tests.sh')
          .copy('${fixture.path}/tool/gh_actions/run_flutter_tests.sh');
      await executable(
          '${fixture.path}/confapp/tool/generate_confapp_assets.sh',
          r'echo generate >> "$LOG"');
      await linkCommands({
        'bash': '/bin/bash',
        'dirname': '/usr/bin/dirname',
        'readlink': '/usr/bin/readlink',
      });
      await executable('${bin.path}/uname', 'echo Linux');
      await executable('${bin.path}/flutter',
          r'echo "flutter ${CHROME_EXECUTABLE:-} $*" >> "$LOG"');
      await executable('${bin.path}/dart', r'''
echo "dart $CHROME_EXECUTABLE $*" >> "$LOG"
exit "${DART_EXIT:-0}"''');
    });

    Future<ProcessResult> runFlutter(
            [Map<String, String> environment = const {}]) =>
        run('${fixture.path}/tool/gh_actions/run_flutter_tests.sh',
            environment: {'PATH': bin.path, ...environment});

    test('runs non-browser tests and skips Chrome when unavailable locally',
        () async {
      final result = await runFlutter();
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, contains('Skipping Confapp browser tests'));
      expect(await log.readAsLines(), ['generate', 'flutter  test --no-pub']);
    });

    test('requires Chrome in CI', () async {
      final result = await runFlutter({'CI': 'true'});
      expect(result.exitCode, isNot(0));
      expect(result.stderr, contains('Chrome is required'));
      expect(await log.readAsLines(), ['generate', 'flutter  test --no-pub']);
    });

    test('rejects an invalid explicit browser', () async {
      final result =
          await runFlutter({'CHROME_EXECUTABLE': '${fixture.path}/missing'});
      expect(result.exitCode, isNot(0));
      expect(result.stderr, contains('Invalid CHROME_EXECUTABLE'));
      expect(await log.readAsLines(),
          ['generate', 'flutter ${fixture.path}/missing test --no-pub']);
    });

    test('rejects an explicitly empty browser setting', () async {
      final result = await runFlutter({'CHROME_EXECUTABLE': ''});
      expect(result.exitCode, isNot(0));
      expect(result.stderr, contains('Invalid CHROME_EXECUTABLE'));
    });

    test('uses discovered Chromium for both browser suites', () async {
      final chrome = '${bin.path}/chromium';
      await executable(chrome, 'exit 0');
      final result = await runFlutter({'CI': 'true'});
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(await log.readAsLines(), [
        'generate',
        'flutter  test --no-pub',
        'dart $chrome $interop',
        'flutter $chrome $tracing',
      ]);
    });

    test('uses an explicit browser path containing spaces', () async {
      final chrome = '${fixture.path}/my browser';
      await executable(chrome, 'exit 0');
      final result = await runFlutter({'CHROME_EXECUTABLE': chrome});
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(await log.readAsLines(), [
        'generate',
        'flutter $chrome test --no-pub',
        'dart $chrome $interop',
        'flutter $chrome $tracing',
      ]);
    });

    test('propagates browser test failures', () async {
      await executable('${bin.path}/google-chrome', 'exit 0');
      final result = await runFlutter({'DART_EXIT': '42'});
      expect(result.exitCode, 42);
      expect(await log.readAsLines(), [
        'generate',
        'flutter  test --no-pub',
        'dart ${bin.path}/google-chrome $interop',
      ]);
    });
  });

  group('Confapp web', () {
    setUp(() async {
      await Directory('${fixture.path}/confapp/tool').create(recursive: true);
      await Directory('${fixture.path}/build/confapp').create(recursive: true);
      await File('confapp/tool/confapp_web.sh')
          .copy('${fixture.path}/confapp/tool/confapp_web.sh');
      await executable(
          '${fixture.path}/confapp/tool/generate_confapp_assets.sh',
          r'echo generate >> "$LOG"');
      await linkCommands({'bash': '/bin/bash', 'dirname': '/usr/bin/dirname'});
      await executable('${bin.path}/dart', r'echo "dart $*" >> "$LOG"');
      await executable('${bin.path}/flutter', r'echo "flutter $*" >> "$LOG"');
    });

    Future<ProcessResult> runWeb(List<String> arguments,
            [Map<String, String> environment = const {}]) =>
        run('${fixture.path}/confapp/tool/confapp_web.sh',
            arguments: arguments,
            environment: {'PATH': bin.path, ...environment});

    for (final (mode, flags, port) in [
      ('debug', '', '8080'),
      ('release', '--release ', '8080'),
      ('wasm', '--wasm --release ', '8081'),
    ]) {
      test('$mode prepares assets and runs the correct web mode', () async {
        final result = await runWeb([mode]);
        expect(result.exitCode, 0, reason: '${result.stderr}');
        final server = 'flutter run $flags--no-pub -d web-server '
            '--web-hostname=127.0.0.1 --web-port=$port';
        expect(await log.readAsLines(), [
          'dart pub get',
          'flutter pub get',
          'generate',
          server,
        ]);
      });
    }

    test('defaults to debug and honors the web port override', () async {
      final result = await runWeb([], {'CONFAPP_WEB_PORT': '9090'});
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect((await log.readAsLines()).last, contains('--web-port=9090'));
      expect((await log.readAsLines()).last, isNot(contains('--release')));
    });

    test('honors the Wasm port override', () async {
      final result = await runWeb(['wasm'], {'CONFAPP_WASM_WEB_PORT': '9091'});
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect((await log.readAsLines()).last, contains('--web-port=9091'));
    });

    test('uses the configured Flutter executable', () async {
      final flutter = '${fixture.path}/flutter executable';
      await executable(flutter, r'echo "custom flutter $*" >> "$LOG"');
      final result =
          await runWeb(['release'], {'CONFAPP_FLUTTER_BIN': flutter});
      expect(result.exitCode, 0, reason: '${result.stderr}');
      final calls = await log.readAsLines();
      expect(calls[1], 'custom flutter pub get');
      expect(calls.last, startsWith('custom flutter run --release '));
    });

    test('rejects invalid modes without running tools', () async {
      final result = await runWeb(['invalid']);
      expect(result.exitCode, 2);
      expect(result.stderr, contains('Usage:'));
      expect(log.existsSync(), isFalse);
    });

    test('help does not run tools', () async {
      final result = await runWeb(['--help']);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, contains('debug|release|wasm'));
      expect(log.existsSync(), isFalse);
    });
  });
}
