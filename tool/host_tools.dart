// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// host_tools.dart
// Finds and runs native commands used by the repository's Dart tools.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick and Copilot

import 'dart:io';

/// Resolves a command on PATH or a path relative to [workingDirectory].
String? findToolExecutable(
  String command, {
  Directory? workingDirectory,
}) {
  if (command.isEmpty) {
    return null;
  }
  final base = (workingDirectory ?? Directory.current).absolute.uri;
  final uri = base.resolveUri(File(command).uri);
  if (uri.pathSegments.isEmpty || uri.pathSegments.last.isEmpty) {
    return null;
  }
  final name = uri.pathSegments.last;
  final directories = name == command
      ? (Platform.environment['PATH'] ?? '')
          .split(Platform.isWindows ? ';' : ':')
      : [File.fromUri(uri).parent.path];
  final pathExtensions = Platform.environment['PATHEXT'] ?? '';
  final extensions = [
    if (Platform.isWindows && !name.contains('.'))
      ...(pathExtensions.isEmpty ? '.COM;.EXE;.BAT;.CMD' : pathExtensions)
          .split(';'),
    '',
  ];
  for (final path in directories) {
    final directory = base.resolveUri(Directory(path.isEmpty ? '.' : path).uri);
    for (final extension in extensions) {
      final candidate = File.fromUri(directory.resolveUri(
        Uri(pathSegments: ['$name$extension']),
      ));
      final stat = candidate.statSync();
      const executePermissions = 0x49;
      if (stat.type == FileSystemEntityType.file &&
          (Platform.isWindows || (stat.mode & executePermissions) != 0)) {
        return candidate.path;
      }
    }
  }
  return null;
}

/// Runs a tool with interactive terminal input and output.
Future<int> runToolProcess(
  String executable,
  List<String> arguments,
  Directory workingDirectory, {
  Map<String, String>? environment,
}) async {
  final process = await Process.start(
    executable,
    arguments,
    workingDirectory: workingDirectory.path,
    environment: environment,
    mode: ProcessStartMode.inheritStdio,
  );
  final status = await process.exitCode;
  return status;
}
