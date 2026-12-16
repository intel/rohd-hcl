// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// run_scripts_test.dart
// Tests local and CI test runners and Confapp web modes.
//
// 2026 December 14
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:rohd_hcl/src/test/native_test_tools.dart';
import 'package:test/test.dart';

import 'test_runtime_utils.dart';

void main() {
  late Directory fixture;
  late Directory bin;
  late File log;

  File fixtureFile(String path) => File.fromUri(fixture.uri.resolve(path));

  Future<File> copyFixtureTool(String path) async {
    final destination = fixtureFile(path);
    await destination.parent.create(recursive: true);
    final copied = await File(path).copy(destination.path);
    return copied;
  }

  Map<String, String> testEnvironment(
    Map<String, String> overrides, {
    Set<String> without = const {},
  }) =>
      {
        for (final entry in Platform.environment.entries)
          if (!overrides.containsKey(entry.key.toUpperCase()) &&
              !without.contains(entry.key.toUpperCase()))
            entry.key: entry.value,
        ...overrides,
      };

  Future<File> stubConfappAssetGenerator(Directory tool) =>
      File.fromUri(tool.uri.resolve('generate_confapp_assets.dart'))
          .writeAsString(r'''
import 'dart:io';

void main() {
  File(Platform.environment['CONFAPP_TEST_LOG']!)
      .writeAsStringSync('generate\n', mode: FileMode.append);
  exitCode = int.parse(Platform.environment['CONFAPP_TEST_GENERATE_EXIT']!);
  if (exitCode == 0) {
    Directory('build/confapp').createSync(recursive: true);
  }
}
''');

  setUp(() async {
    fixture = await Directory.systemTemp.createTemp('hcl_script_runner_');
    bin = await Directory('${fixture.path}/bin').create();
    log = File('${fixture.path}/calls');
  });

  tearDown(() async {
    await fixture.delete(recursive: true);
  });

  group('local checks', () {
    late String checks;
    late File dart;

    setUpAll(() async {
      checks = await compileTestFixture(
        File('test/environment/fixtures/local_checks_fixture.dart')
            .absolute
            .path,
      );
    });

    setUp(() async {
      dart = await installTestCommand(
        bin,
        'dart',
        windows: '''
>> "%LOG%" echo dart %*
exit /b %CHECK_EXIT%''',
        posix: r'''
echo "dart $*" >> "$LOG"
exit "$CHECK_EXIT"''',
      );
    });

    Future<ProcessResult> runChecks({int status = 0}) => runTestDartTool(
          ['--enable-asserts', checks, dart.path],
          workingDirectory: fixture.path,
          environment: testEnvironment({
            'PATH': bin.path,
            'LOG': log.path,
            'CHECK_EXIT': '$status',
          }),
        );

    test('runs Dart-only checks without Flutter', () async {
      final result = await runChecks();
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(await log.readAsLines(), [
        'dart pub get',
        'dart format --output=none --set-exit-if-changed .',
        for (final directory in ['lib', 'test', 'tool', 'example', 'gen'])
          'dart analyze --fatal-infos $directory',
        'dart tool/generate_family_documentation.dart',
        'dart tool/run_tests.dart',
        'dart tool/gh_actions/check_tmp_test_files.dart',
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

    test('stops after the first failed command', () async {
      final result = await runChecks(status: 42);
      expect(result.exitCode, 42, reason: '${result.stderr}');
      expect(result.stderr, contains('Install project dependencies'));
      expect(await log.readAsLines(), ['dart pub get']);
    });

    test('rejects root waveforms but allows nested waveforms', () async {
      final nested = fixtureFile('tmp_test/nested.vcd');
      await nested.create(recursive: true);
      final checker = File('tool/gh_actions/check_tmp_test_files.dart');

      Future<ProcessResult> check() => runTestDartTool(
            [checker.absolute.path],
            workingDirectory: fixture.path,
            environment: Platform.environment,
          );

      final clean = await check();
      expect(clean.exitCode, 0, reason: '${clean.stderr}');
      await fixtureFile('unexpected.vcd').create();
      final dirty = await check();
      expect(dirty.exitCode, 1);
      expect(dirty.stderr, contains('VCD files found'));
    });
  }, tags: 'local-checks');

  group('Confapp analysis', () {
    const analyzer = 'confapp/tool/analyze_confapp.dart';
    const sourceMap = 'confapp/lib/hcl/module_source_assets.dart';

    setUp(() async {
      for (final path in [
        'tool/host_tools.dart',
        analyzer,
        'confapp/tool/confapp_tool_utils.dart',
        'confapp/tool/generate_module_source_assets.dart',
      ]) {
        await copyFixtureTool(path);
      }
      await fixtureFile(sourceMap).parent.create(recursive: true);
      final source = fixtureFile('lib/src/example.dart');
      await source.parent.create(recursive: true);
      await source.writeAsString('class Example extends Module {}\n');
      await fixtureFile('lib/rohd_hcl.dart')
          .writeAsString("export 'src/example.dart';\n");
      await installTestCommand(
        bin,
        'flutter',
        windows: r'''
>> "%LOG%" echo flutter %*
if not exist "lib\hcl\module_source_assets.dart" exit /b 42
exit /b 0''',
        posix: r'''
echo "flutter $*" >> "$LOG"
[ -f lib/hcl/module_source_assets.dart ]''',
      );
    });

    Future<ProcessResult> analyze() => runTestDartTool(
          [fixtureFile(analyzer).path],
          workingDirectory: fixture.path,
          environment: testEnvironment({
            'PATH': bin.path,
            'LOG': log.path,
            'CONFAPP_FLUTTER_BIN': '',
          }),
        );

    test('generates the source map before analysis', () async {
      final result = await analyze();
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(await fixtureFile(sourceMap).readAsString(),
          contains('rohd_src/example.dart'));
      expect(await log.readAsLines(), ['flutter analyze --fatal-infos']);
    });

    test('does not analyze after generation fails', () async {
      await Directory(fixtureFile(sourceMap).path).create();
      final result = await analyze();
      expect(result.exitCode, isNot(0));
      expect(result.stderr, contains('module_source_assets.dart'));
      expect(log.existsSync(), isFalse);
    });
  }, tags: 'confapp-tooling');

  final installerSkip =
      Platform.isWindows ? 'Tests the Linux installer using Bash.' : false;
  group('OSS CAD Suite installer', () {
    final script =
        File('tool/gh_actions/install_opencadsuite.sh').absolute.path;

    Future<void> executable(String name, String contents) async {
      final file = File.fromUri(bin.uri.resolve(name));
      await file.writeAsString('#!/bin/bash\n$contents\n');
      final result = await Process.run('chmod', ['+x', file.path]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
    }

    Future<ProcessResult> runInstaller(
        String system, String architecture) async {
      await executable('uname', '''
case "\$1" in
  -s) echo "$system" ;;
  -m) echo "$architecture" ;;
esac''');
      await executable('sudo', r'echo "$*" >> "$LOG"');
      final result = await Process.run(
        '/bin/bash',
        [script],
        environment: {'PATH': bin.path, 'LOG': log.path},
        includeParentEnvironment: false,
      );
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
  }, skip: installerSkip);

  group('root test runner', () {
    const prepareSystemC = '1:1:1:run test:test '
        'tool/gh_actions/prepare_systemc_test.dart --concurrency=1';
    late String runner;
    late String versionStub;
    late File dart;
    late File probes;

    setUpAll(() async {
      runner = await compileTestFixture(
        File('test/environment/fixtures/root_test_runner_fixture.dart')
            .absolute
            .path,
      );
      versionStub = await compileTestFixture(
        File('test/environment/fixtures/fake_iverilog.dart').absolute.path,
        executable: true,
      );
    });

    setUp(() async {
      probes = File.fromUri(fixture.uri.resolve('probes'));
      dart = await installTestCommand(
        bin,
        'dart',
        windows: '''
set "REQUESTED=%ROHD_REQUIRE_IVERILOG%:%ROHD_REQUIRE_VERILATOR%"
>> "%LOG%" echo %REQUESTED%:%ROHD_REQUIRE_SYSTEMC%:%*
exit /b %ROOT_TEST_EXIT%''',
        posix: r'''
echo "$ROHD_REQUIRE_IVERILOG:$ROHD_REQUIRE_VERILATOR:$ROHD_REQUIRE_SYSTEMC:$*" \
  >> "$LOG"
exit "$ROOT_TEST_EXIT"''',
      );
    });

    Future<void> installNativeTools(List<String> names) async {
      for (final name in names) {
        final tool = File.fromUri(
          bin.uri.resolve(Platform.isWindows ? '$name.exe' : name),
        );
        await installTestExecutable(versionStub, tool);
      }
    }

    Future<ProcessResult> runTests(
        [Map<String, String> environment = const {}]) {
      final overrides = {
        'PATH': bin.path,
        'CI': 'false',
        'ROHD_REQUIRE_IVERILOG': '0',
        'ROHD_REQUIRE_VERILATOR': '0',
        'ROHD_REQUIRE_SYSTEMC': '0',
        'ROHD_SKIP_IVERILOG': '0',
        'LOG': log.path,
        'ICARUS_TOOL_LOG': probes.path,
        'ROOT_TEST_EXIT': '0',
        ...environment,
      };
      return runTestDartTool(
        ['--enable-asserts', runner, dart.path, 'test/example_test.dart'],
        workingDirectory: fixture.path,
        environment: testEnvironment(
          overrides,
          without: {nativeTestPreflightVariable, 'ROHD_YOSYS'},
        ),
      );
    }

    test('runs locally without Flutter or native tools', () async {
      final result = await runTests();
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(await log.readAsLines(),
          ['0:0:0:run test:test test/example_test.dart']);
    });

    test('CI rejects missing Icarus before running tests', () async {
      final result = await runTests({'CI': 'true'});
      expect(result.exitCode, isNot(0));
      expect(result.stderr, contains('Required Icarus executable not found'));
      expect(log.existsSync(), isFalse);
    });

    test('CI rejects missing vvp before running tests', () async {
      await installNativeTools(['iverilog']);
      final result = await runTests({'CI': 'true'});
      expect(result.exitCode, isNot(0));
      expect(
          result.stderr, contains('Required Icarus executable not found: vvp'));
      expect(log.existsSync(), isFalse);
    });

    test('CI rejects missing Verilator before running tests', () async {
      await installNativeTools(['iverilog', 'vvp']);
      final result = await runTests({'CI': 'true'});
      expect(result.exitCode, isNot(0));
      expect(
          result.stderr, contains('Required Verilator executable not found'));
      expect(log.existsSync(), isFalse);
    });

    test('CI stops when the SystemC preflight fails', () async {
      await installNativeTools(['iverilog', 'vvp', 'verilator']);
      final result = await runTests({'CI': 'true', 'ROOT_TEST_EXIT': '42'});
      expect(result.exitCode, 42);
      expect(await log.readAsLines(), [prepareSystemC]);
    });

    test('CI requires backends and prepares SystemC before tests', () async {
      await installNativeTools(['iverilog', 'vvp', 'verilator']);
      final result = await runTests({'CI': 'true'});
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(await log.readAsLines(), [
        prepareSystemC,
        '1:1:1:run test:test test/example_test.dart',
      ]);
      expect(await probes.readAsLines(), ['-V', '-V', '--version']);
    });

    test('required Icarus cannot be explicitly skipped', () async {
      await installNativeTools(['iverilog', 'vvp']);
      final result = await runTests(
          {'ROHD_REQUIRE_IVERILOG': '1', 'ROHD_SKIP_IVERILOG': '1'});
      expect(result.exitCode, isNot(0));
      expect(result.stderr, contains('cannot be skipped'));
      expect(log.existsSync(), isFalse);
      expect(probes.existsSync(), isFalse);
    });
  }, tags: 'root-test-runner');

  group('Confapp test runner', () {
    const interop = 'run test:test --platform chrome '
        'test/hcl/view/screen/browser_interop_web_test.dart';
    const tracing = 'test --no-pub --platform chrome '
        'test/hcl/view/screen/flc_trace_data_test.dart';

    late File runner;

    setUp(() async {
      final tool = await Directory.fromUri(fixture.uri.resolve('confapp/tool'))
          .create(recursive: true);
      for (final path in [
        'tool/host_tools.dart',
        'confapp/tool/run_confapp_tests.dart',
        'confapp/tool/confapp_tool_utils.dart',
      ]) {
        await copyFixtureTool(path);
      }
      runner = await File.fromUri(tool.uri.resolve('run_fixture.dart'))
          .writeAsString('''
import 'confapp_tool_utils.dart';
import 'run_confapp_tests.dart';

Future<void> main() => runConfappCli(
  () => runConfappTests(confappWorkspace, browserLocations: const []),
);
''');
      await stubConfappAssetGenerator(tool);
      await installTestCommand(
        bin,
        'flutter',
        windows: '>> "%CONFAPP_TEST_LOG%" echo flutter %CHROME_EXECUTABLE% %*',
        posix: r'echo "flutter ${CHROME_EXECUTABLE:-} $*"'
            r' >> "$CONFAPP_TEST_LOG"',
      );
      await installTestCommand(
        bin,
        'dart',
        windows: '''
>> "%CONFAPP_TEST_LOG%" echo dart %CHROME_EXECUTABLE% %*
exit /b %DART_EXIT%''',
        posix: r'''
echo "dart $CHROME_EXECUTABLE $*" >> "$CONFAPP_TEST_LOG"
exit "$DART_EXIT"''',
      );
    });

    Future<String> installBrowser(String name) async =>
        (await installTestCommand(
          bin,
          name,
          windows: 'exit /b 0',
          posix: 'exit 0',
        ))
            .path;

    Future<ProcessResult> runFlutter(
        [Map<String, String> environment = const {}]) {
      final overrides = {
        'PATH': bin.path,
        'PATHEXT': '.exe;.bat;.cmd;.com',
        'CI': 'false',
        'CONFAPP_FLUTTER_BIN': '',
        'CONFAPP_TEST_GENERATE_EXIT': '0',
        'CONFAPP_TEST_LOG': log.path,
        'DART_EXIT': '0',
        ...environment,
      };
      return runTestDartTool(
        [runner.path],
        workingDirectory: fixture.path,
        environment: testEnvironment(overrides, without: {'CHROME_EXECUTABLE'}),
      );
    }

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
      final missing = File.fromUri(fixture.uri.resolve('missing')).path;
      final result = await runFlutter({'CHROME_EXECUTABLE': missing});
      expect(result.exitCode, isNot(0));
      expect(result.stderr, contains('Invalid CHROME_EXECUTABLE'));
      expect(await log.readAsLines(),
          ['generate', 'flutter $missing test --no-pub']);
    });

    test('rejects an explicitly empty browser setting', () async {
      await installBrowser('chromium');
      final result = await runFlutter({'CHROME_EXECUTABLE': ''});
      expect(result.exitCode, isNot(0));
      expect(result.stderr, contains('Invalid CHROME_EXECUTABLE'));
      expect(await log.readAsLines(), ['generate', 'flutter  test --no-pub']);
    });

    test('uses discovered Chromium for both browser suites', () async {
      final chrome = await installBrowser('chromium');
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
      final chrome = await installBrowser('my browser');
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
      final chrome = await installBrowser('google-chrome');
      final result = await runFlutter({'DART_EXIT': '42'});
      expect(result.exitCode, 42);
      expect(await log.readAsLines(), [
        'generate',
        'flutter  test --no-pub',
        'dart $chrome $interop',
      ]);
    });

    test('propagates asset generation failure before launching Flutter',
        () async {
      final result = await runFlutter({'CONFAPP_TEST_GENERATE_EXIT': '42'});
      expect(result.exitCode, 42);
      expect(await log.readAsLines(), ['generate']);
    });
  }, tags: 'confapp-tooling');

  group('Confapp web', () {
    late File launcher;

    setUp(() async {
      final tool = await Directory.fromUri(fixture.uri.resolve('confapp/tool'))
          .create(recursive: true);
      launcher = await copyFixtureTool('confapp/tool/confapp_web.dart');
      await copyFixtureTool('confapp/tool/confapp_tool_utils.dart');
      await copyFixtureTool('tool/host_tools.dart');
      await File.fromUri(fixture.uri.resolve('pubspec.yaml')).writeAsString('''
name: confapp_web_fixture
environment:
  sdk: '>=3.6.0 <4.0.0'
''');
      await stubConfappAssetGenerator(tool);
      await installTestFlutter(bin);
    });

    Future<ProcessResult> runWeb(List<String> arguments,
            [Map<String, String> environment = const {}]) =>
        Process.run(
          testDartExecutable,
          [launcher.path, ...arguments],
          workingDirectory: fixture.path,
          environment: {
            'PATH': bin.path,
            'CONFAPP_FLUTTER_BIN': '',
            'CONFAPP_WEB_PORT': '',
            'CONFAPP_WASM_WEB_PORT': '',
            'CONFAPP_TEST_GENERATE_EXIT': '0',
            'CONFAPP_TEST_LOG': log.path,
            ...environment,
          },
        );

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
        expect(
          File.fromUri(fixture.uri.resolve('.dart_tool/package_config.json'))
              .existsSync(),
          isTrue,
        );
        expect(await log.readAsLines(), [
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
      final flutter = await installTestFlutter(bin, name: 'custom flutter');
      final result =
          await runWeb(['release'], {'CONFAPP_FLUTTER_BIN': flutter});
      expect(result.exitCode, 0, reason: '${result.stderr}');
      final calls = await log.readAsLines();
      expect(calls.first, 'custom flutter pub get');
      expect(calls.last, startsWith('custom flutter run --release '));
    });

    test('propagates asset generation failure without starting the web server',
        () async {
      final result =
          await runWeb(['release'], {'CONFAPP_TEST_GENERATE_EXIT': '42'});
      expect(result.exitCode, 42, reason: '${result.stderr}');
      expect(await log.readAsLines(), ['flutter pub get', 'generate']);
    });

    test('rejects invalid ports without running tools', () async {
      final result = await runWeb(['release'], {'CONFAPP_WEB_PORT': '70000'});
      expect(result.exitCode, 2);
      expect(result.stderr, contains('CONFAPP_WEB_PORT must be an integer'));
      expect(log.existsSync(), isFalse);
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
  }, tags: 'confapp-tooling');
}
