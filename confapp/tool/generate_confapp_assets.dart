// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// generate_confapp_assets.dart
// Stages the standalone Confapp project and bundled ROHD source assets.
//
// 2026 December 15
// Author: Desmond A. Kirkpatrick and Copilot

import 'dart:io';

import 'confapp_tool_utils.dart';
import 'generate_module_source_assets.dart' show generateModuleSourceAssets;

Future<void> main(List<String> arguments) async {
  if (arguments.isNotEmpty) {
    stderr.writeln('Usage: dart confapp/tool/generate_confapp_assets.dart');
    exitCode = 2;
    return;
  }
  await runConfappCli(
    () => _generateAssets(confappWorkspace, findConfappFlutter()),
  );
}

Future<int> _generateAssets(Directory root, String flutter) async {
  final app = Directory.fromUri(root.uri.resolve('confapp'));
  final build = Directory.fromUri(root.uri.resolve('build/confapp'));
  final marker = File.fromUri(build.uri.resolve('.rohd_hcl_generated'));
  final buildType = FileSystemEntity.typeSync(build.path, followLinks: false);
  if (buildType != FileSystemEntityType.notFound &&
      (buildType != FileSystemEntityType.directory ||
          FileSystemEntity.typeSync(marker.path, followLinks: false) !=
              FileSystemEntityType.file)) {
    throw FileSystemException(
      'Refusing to overwrite an existing non-generated directory',
      build.path,
    );
  }
  final sources = Directory.fromUri(root.uri.resolve('lib/src'));
  if (!sources.existsSync()) {
    throw FileSystemException(
      'ROHD-HCL source directory not found',
      sources.path,
    );
  }
  final packages =
      File.fromUri(root.uri.resolve('.dart_tool/package_config.json'));
  if (!packages.existsSync()) {
    throw FileSystemException(
      'Resolve root dependencies first: dart pub get',
      packages.path,
    );
  }

  final appAssets = Directory.fromUri(app.uri.resolve('assets'));
  _ensureLink(
    Link.fromUri(appAssets.uri.resolve('rohd_src')),
    sources,
    'source asset',
    posixTarget: '../../lib/src',
  );
  build.createSync(recursive: true);
  marker.createSync();
  for (final name in ['lib', 'test', 'web', 'tool']) {
    _ensureLink(
      Link.fromUri(build.uri.resolve(name)),
      Directory.fromUri(app.uri.resolve(name)),
      'generated',
    );
  }
  _ensureLink(
    Link.fromUri(build.uri.resolve('dart_test.yaml')),
    File.fromUri(app.uri.resolve('dart_test.yaml')),
    'generated',
  );

  final assets = Directory.fromUri(build.uri.resolve('assets'));
  final assetsType = FileSystemEntity.typeSync(assets.path, followLinks: false);
  if (assetsType != FileSystemEntityType.notFound &&
      assetsType != FileSystemEntityType.directory) {
    throw FileSystemException(
      'Expected a generated assets directory',
      assets.path,
    );
  }
  final staging = build.createTempSync('assets-');
  try {
    _copyTree(appAssets, staging, exclude: 'rohd_src');
    _copyTree(
      sources,
      Directory.fromUri(staging.uri.resolve('rohd_src')),
      dartOnly: true,
    );
    var missingAssets = false;
    for (final path in generateModuleSourceAssets(root).toList()..sort()) {
      if (!File.fromUri(staging.uri.resolve(path)).existsSync()) {
        stderr.writeln('Missing generated ROHD source asset: $path');
        missingAssets = true;
      }
    }
    if (missingAssets) {
      return 1;
    }
    if (assets.existsSync()) {
      assets.deleteSync(recursive: true);
    }
    staging.renameSync(assets.path);
  } finally {
    if (staging.existsSync()) {
      staging.deleteSync(recursive: true);
    }
  }

  final generator =
      File.fromUri(app.uri.resolve('tool/generate_confapp_build.dart'));
  final manifestStatus = await runToolProcess(
    Platform.resolvedExecutable,
    ['--packages=${packages.path}', generator.path, build.path],
    root,
  );
  if (manifestStatus != 0) {
    return manifestStatus;
  }
  final lock = File.fromUri(app.uri.resolve('pubspec.lock'));
  if (lock.existsSync()) {
    lock.copySync(File.fromUri(build.uri.resolve('pubspec.lock')).path);
  }
  final pubStatus = await runToolProcess(flutter, ['pub', 'get'], build);
  if (pubStatus != 0) {
    return pubStatus;
  }
  stdout.writeln('Generated Confapp build project at ${build.path}');
  return 0;
}

void _ensureLink(
  Link link,
  FileSystemEntity target,
  String description, {
  String? posixTarget,
}) {
  final type = FileSystemEntity.typeSync(link.path, followLinks: false);
  final absent = type == FileSystemEntityType.notFound;
  if (type == FileSystemEntityType.link) {
    final expectedType = target is Directory
        ? FileSystemEntityType.directory
        : FileSystemEntityType.file;
    if (FileSystemEntity.typeSync(link.path) != expectedType ||
        !FileSystemEntity.identicalSync(
          link.resolveSymbolicLinksSync(),
          target.resolveSymbolicLinksSync(),
        )) {
      throw FileSystemException('Unexpected $description symlink', link.path);
    }
  } else if (target is File &&
      Platform.isWindows &&
      (absent || type == FileSystemEntityType.file)) {
    target.copySync(link.path);
  } else if (!absent) {
    throw FileSystemException(
      'Expected a $description symlink; refusing to replace it',
      link.path,
    );
  } else if (target is Directory) {
    createConfappDirectoryLink(link, target, posixTarget: posixTarget);
  } else {
    link.createSync(target.path);
  }
}

void _copyTree(
  Directory source,
  Directory destination, {
  bool dartOnly = false,
  String? exclude,
}) {
  destination.createSync();
  for (final entry in source.listSync(followLinks: false)) {
    final name = entry.path.split(Platform.pathSeparator).last;
    if (name == exclude) {
      continue;
    }
    final uri = destination.uri.resolveUri(Uri(pathSegments: [name]));
    if (entry is Directory) {
      _copyTree(entry, Directory.fromUri(uri), dartOnly: dartOnly);
    } else if (!dartOnly || name.endsWith('.dart')) {
      if (entry is File) {
        entry.copySync(uri.toFilePath()).setLastModifiedSync(
              entry.lastModifiedSync(),
            );
      } else if (entry is Link) {
        Link.fromUri(uri).createSync(entry.targetSync());
      }
    }
  }
}
