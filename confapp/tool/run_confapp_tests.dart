// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// run_confapp_tests.dart
// Runs Confapp's default-platform, browser interop, and tracing tests.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick and Copilot

import 'dart:io';

import 'confapp_tool_utils.dart';

Future<void> main() => runConfappCli(
      () => runConfappTests(
        confappWorkspace,
        browserLocations: _systemBrowserLocations(),
      ),
    );

/// Runs the Confapp suites, checking [browserLocations] and PATH for Chrome.
Future<int> runConfappTests(
  Directory workspace, {
  required Iterable<String> browserLocations,
}) async {
  final flutter = findConfappFlutter();
  final build = Directory.fromUri(workspace.uri.resolve('build/confapp'));
  final generator = File.fromUri(
    workspace.uri.resolve('confapp/tool/generate_confapp_assets.dart'),
  );
  final generated = await runToolProcess(
    Platform.resolvedExecutable,
    [generator.path],
    workspace,
    environment: {'CONFAPP_FLUTTER_BIN': flutter},
  );
  if (generated != 0) {
    return generated;
  }
  final tested = await runToolProcess(flutter, ['test', '--no-pub'], build);
  if (tested != 0) {
    return tested;
  }

  final configured = Platform.environment['CHROME_EXECUTABLE'];
  final chrome = configured == null
      ? _findBrowser(build, browserLocations)
      : findToolExecutable(configured, workingDirectory: build);
  if (chrome == null) {
    if (configured != null) {
      stderr.writeln('Invalid CHROME_EXECUTABLE: $configured');
      return 1;
    }
    if (Platform.environment['CI'] == 'true') {
      stderr.writeln('Chrome is required for Confapp browser tests in CI.');
      return 1;
    }
    stdout.writeln(
      'Skipping Confapp browser tests: Chrome or Chromium was not found.',
    );
    return 0;
  }

  final flutterBin = File(File(flutter).resolveSymbolicLinksSync()).parent;
  final dart = findToolExecutable(
    File.fromUri(flutterBin.uri.resolve('dart')).path,
  );
  if (dart == null) {
    throw ProcessException(
      'dart',
      const [],
      'Dart executable not found next to $flutter.',
    );
  }
  final environment = {'CHROME_EXECUTABLE': chrome};
  final interop = await runToolProcess(
    dart,
    [
      'run',
      'test:test',
      '--platform',
      'chrome',
      'test/hcl/view/screen/browser_interop_web_test.dart',
    ],
    build,
    environment: environment,
  );
  if (interop != 0) {
    return interop;
  }
  final tracing = await runToolProcess(
    flutter,
    [
      'test',
      '--no-pub',
      '--platform',
      'chrome',
      'test/hcl/view/screen/flc_trace_data_test.dart',
    ],
    build,
    environment: environment,
  );
  return tracing;
}

String? _findBrowser(Directory build, Iterable<String> browserLocations) {
  for (final command in [
    ...browserLocations,
    if (Platform.isWindows) 'chrome',
    'google-chrome',
    'chromium',
    'chromium-browser',
  ]) {
    final browser = findToolExecutable(command, workingDirectory: build);
    if (browser != null) {
      return browser;
    }
  }
  return null;
}

Iterable<String> _systemBrowserLocations() sync* {
  if (Platform.isMacOS) {
    yield '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
  } else if (Platform.isWindows) {
    for (final variable in [
      'ProgramFiles',
      'ProgramFiles(x86)',
      'LOCALAPPDATA',
    ]) {
      final root = Platform.environment[variable];
      if (root != null && root.isNotEmpty) {
        yield File.fromUri(
          Directory(root).uri.resolve('Google/Chrome/Application/chrome.exe'),
        ).path;
      }
    }
  }
}
