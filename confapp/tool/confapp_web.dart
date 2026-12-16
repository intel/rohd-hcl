// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// confapp_web.dart
// Prepares and serves Confapp on a local web server.
//
// 2026 December 15
// Author: Desmond A. Kirkpatrick and Copilot

import 'dart:io';

import 'confapp_tool_utils.dart';

Future<void> main(List<String> arguments) async {
  const usage =
      'Usage: dart confapp/tool/confapp_web.dart [debug|release|wasm]';
  if (arguments.length > 1) {
    stderr.writeln(usage);
    exitCode = 2;
    return;
  }
  final mode = arguments.isEmpty ? 'debug' : arguments.single;
  if (mode == '-h' || mode == '--help') {
    stdout
      ..writeln(usage)
      ..writeln('Select dependency sources separately with '
          'confapp/tool/confapp_dev_mode.dart.');
    return;
  }
  final flags = switch (mode) {
    '' || 'debug' => const <String>[],
    'release' => const ['--release'],
    'wasm' => const ['--wasm', '--release'],
    _ => null,
  };
  if (flags == null) {
    stderr.writeln(usage);
    exitCode = 2;
    return;
  }
  final wasm = mode == 'wasm';
  final portSetting = wasm ? 'CONFAPP_WASM_WEB_PORT' : 'CONFAPP_WEB_PORT';
  final port = int.tryParse(confappSetting(
    portSetting,
    wasm ? '8081' : '8080',
  ));
  if (port == null || port < 0 || port > 65535) {
    stderr.writeln('$portSetting must be an integer from 0 to 65535.');
    exitCode = 2;
    return;
  }

  await runConfappCli(() async {
    final root = confappWorkspace;
    final app = Directory.fromUri(root.uri.resolve('confapp'));
    final build = Directory.fromUri(root.uri.resolve('build/confapp'));
    final dart = Platform.resolvedExecutable;
    final flutter = findConfappFlutter();
    final assets =
        File.fromUri(app.uri.resolve('tool/generate_confapp_assets.dart'));
    for (final (executable, args, directory) in [
      (dart, ['pub', 'get'], root),
      (flutter, ['pub', 'get'], app),
      (dart, [assets.path], root),
      (
        flutter,
        [
          'run',
          ...flags,
          '--no-pub',
          '-d',
          'web-server',
          '--web-hostname=127.0.0.1',
          '--web-port=$port',
        ],
        build
      ),
    ]) {
      final status = await runToolProcess(
        executable,
        args,
        directory,
        environment: {'CONFAPP_FLUTTER_BIN': flutter},
      );
      if (status != 0) {
        return status;
      }
    }
    return 0;
  });
}
