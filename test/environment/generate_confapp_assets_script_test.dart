// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// generate_confapp_assets_script_test.dart
// Tests source-asset symlink handling in the Confapp asset generator.
//
// 2026 December 14
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

void main() {
  final hasRsync =
      Process.runSync('/bin/sh', ['-c', 'command -v rsync']).exitCode == 0;
  late Directory fixture;
  late Directory bin;
  late Link sourceLink;

  Future<void> executable(String name, String body) async {
    final file = File('${bin.path}/$name');
    await file.writeAsString('#!/bin/bash\n$body\n');
    final result = await Process.run('chmod', ['+x', file.path]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
  }

  Future<ProcessResult> generate() => Process.run(
        '/bin/bash',
        ['${fixture.path}/confapp/tool/generate_confapp_assets.sh'],
        environment: {
          ...Platform.environment,
          'PATH': '${bin.path}:${Platform.environment['PATH'] ?? ''}',
          'CONFAPP_FLUTTER_BIN': '${bin.path}/flutter',
        },
      );

  setUp(() async {
    fixture = await Directory.systemTemp.createTemp('hcl_confapp_assets_');
    bin = await Directory('${fixture.path}/bin').create();
    for (final path in [
      'confapp/tool',
      'confapp/assets',
      'confapp/lib/hcl',
      'lib/src',
      '.dart_tool',
    ]) {
      await Directory('${fixture.path}/$path').create(recursive: true);
    }
    await File('confapp/tool/generate_confapp_assets.sh')
        .copy('${fixture.path}/confapp/tool/generate_confapp_assets.sh');
    await File('${fixture.path}/lib/src/example.dart').writeAsString('source');
    await File('${fixture.path}/.dart_tool/package_config.json')
        .writeAsString('{}');
    sourceLink = Link('${fixture.path}/confapp/assets/rohd_src');
    await executable('dart', r'''
case "$1" in
  */generate_module_source_assets.dart)
    printf "'rohd_src/example.dart'\n" > "$(dirname "$1")/../lib/hcl/module_source_assets.dart" ;;
esac''');
    await executable('flutter', 'exit 0');
    await executable('rsync', r'''
for arg in "$@"; do
  source="$destination"
  destination="$arg"
done
case "$*" in
  *--include=*) cp "${source}example.dart" "${destination}example.dart" ;;
esac''');
  });

  tearDown(() async {
    await fixture.delete(recursive: true);
  });

  test('creates and reuses the source link when generating assets', () async {
    final generated =
        File('${fixture.path}/confapp/lib/hcl/module_source_assets.dart');
    expect(generated.existsSync(), isFalse);
    final result = await generate();
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    expect(await generated.readAsString(), "'rohd_src/example.dart'\n");
    expect(await sourceLink.target(), '../../lib/src');
    final copy =
        File('${fixture.path}/build/confapp/assets/rohd_src/example.dart');
    expect(await copy.readAsString(), 'source');

    await File('${fixture.path}/lib/src/example.dart').writeAsString('updated');
    final repeated = await generate();
    expect(repeated.exitCode, 0,
        reason: '${repeated.stdout}\n${repeated.stderr}');
    expect(await sourceLink.target(), '../../lib/src');
    expect(await copy.readAsString(), 'updated');
  });

  test('refuses to replace a link to another location', () async {
    await Directory('${fixture.path}/other').create();
    await sourceLink.create('../../other');
    final result = await generate();
    expect(result.exitCode, isNot(0));
    expect(result.stderr, contains('Unexpected source asset symlink'));
    expect(await sourceLink.target(), '../../other');
  });

  test('refuses to replace a dangling link', () async {
    await sourceLink.create('../../missing');
    final result = await generate();
    expect(result.exitCode, isNot(0));
    expect(result.stderr, contains('Unexpected source asset symlink'));
    expect(await sourceLink.target(), '../../missing');
  });

  test('copies source assets through the link with rsync', () async {
    await File('${bin.path}/rsync').delete();
    final result = await generate();
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    expect(
      await File('${fixture.path}/build/confapp/assets/rohd_src/example.dart')
          .readAsString(),
      'source',
    );
  }, skip: hasRsync ? false : 'rsync is not installed');

  test('refuses to replace an existing asset directory', () async {
    await Directory(sourceLink.path).create();
    final result = await generate();
    expect(result.exitCode, isNot(0));
    expect(result.stderr, contains('refusing to replace it'));
    expect(Directory(sourceLink.path).existsSync(), isTrue);
  });
}
