// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// confapp_tool_utils.dart
// Shares native process and filesystem support for Confapp tools.
//
// 2026 December 15
// Author: Desmond A. Kirkpatrick and Copilot

import 'dart:io';

import '../../tool/host_tools.dart';

export '../../tool/host_tools.dart' show findToolExecutable, runToolProcess;

/// The workspace containing the running Confapp tool.
Directory get confappWorkspace =>
    File.fromUri(Platform.script).parent.parent.parent.absolute;

/// Reads a nonempty environment setting or uses its documented default.
String confappSetting(String name, String fallback) {
  final value = Platform.environment[name];
  return value == null || value.isEmpty ? fallback : value;
}

/// Resolves Flutter before changing working directories.
String findConfappFlutter() {
  final command = confappSetting('CONFAPP_FLUTTER_BIN', 'flutter');
  return findToolExecutable(command) ??
      (throw ProcessException(
        command,
        const [],
        'Flutter executable is unavailable.',
      ));
}

/// Reports an operating-system failure and preserves command exit status.
Future<void> runConfappCli(Future<int> Function() run) async {
  try {
    exitCode = await run();
  } on FileSystemException catch (error) {
    stderr.writeln(error);
    exitCode = 1;
  } on ProcessException catch (error) {
    stderr.writeln(error);
    exitCode = 1;
  }
}

/// Creates a live directory link without requiring Windows Developer Mode.
void createConfappDirectoryLink(
  Link link,
  Directory target, {
  String? posixTarget,
}) {
  if (!Platform.isWindows) {
    link.createSync(posixTarget ?? target.path);
    return;
  }

  // Pass quoted paths through the environment rather than CMD syntax.
  final result = Process.runSync(
    'cmd.exe',
    [
      '/d',
      '/v:off',
      '/c',
      'mklink',
      '/J',
      '%CONFAPP_LINK%',
      '%CONFAPP_TARGET%'
    ],
    environment: {
      'CONFAPP_LINK': '"${link.absolute.path}"',
      'CONFAPP_TARGET': '"${target.absolute.path}"',
    },
  );
  if (result.exitCode != 0) {
    final diagnostic = '${result.stdout}${result.stderr}';
    throw FileSystemException(
      'Cannot create Confapp directory junction:\n$diagnostic',
      link.path,
    );
  }
}
