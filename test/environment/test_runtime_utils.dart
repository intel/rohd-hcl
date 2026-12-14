// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// test_runtime_utils.dart
// Resolves the Dart executable and package roots used by subprocess tests.
//
// 2026 December 14
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:convert';
import 'dart:io';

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
