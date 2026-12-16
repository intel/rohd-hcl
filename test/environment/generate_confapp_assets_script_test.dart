// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// generate_confapp_assets_script_test.dart
// Tests staging and link handling in the Confapp asset generator.
//
// 2026 December 14
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
@Tags(['confapp-tooling'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:test/test.dart';

import '../../confapp/tool/confapp_tool_utils.dart'
    show createConfappDirectoryLink;
import 'test_runtime_utils.dart';

void main() {
  late Directory fixture;
  late Link sourceLink;
  late String flutter;
  late String generator;

  setUpAll(() async {
    generator = await compileTestFixture(
      File('confapp/tool/generate_confapp_assets.dart').absolute.path,
    );
  });

  File file(String path) => File.fromUri(fixture.uri.resolve(path));

  Directory directory(String path) =>
      Directory.fromUri(fixture.uri.resolve(path));

  Future<ProcessResult> generate() => runTestDartTool(
        [
          '--enable-asserts',
          file('confapp/tool/generate_confapp_assets.dill').path,
        ],
        workingDirectory: fixture.path,
        environment: {
          ...Platform.environment,
          'CONFAPP_FLUTTER_BIN': flutter,
          'CONFAPP_TEST_LOG': file('flutter.log').path,
        },
      );

  setUp(() async {
    fixture = await Directory.systemTemp.createTemp('hcl confapp assets ');
    for (final path in [
      'bin',
      'confapp/tool',
      'confapp/assets',
      'confapp/lib/hcl',
      'confapp/test',
      'confapp/web',
      'lib/src/memory/storage',
      '.dart_tool',
    ]) {
      await directory(path).create(recursive: true);
    }
    await File(generator)
        .copy(file('confapp/tool/generate_confapp_assets.dill').path);
    await File('confapp/tool/generate_confapp_build.dart')
        .copy(file('confapp/tool/generate_confapp_build.dart').path);
    await File('.dart_tool/package_config.json')
        .copy(file('.dart_tool/package_config.json').path);
    await file('pubspec.yaml').writeAsString('name: rohd_hcl\n');
    await file('confapp/pubspec.yaml').writeAsString('''
name: confapp
dependencies:
  rohd_hcl: any
dev_dependencies: {}
flutter:
  assets:
    - assets/icon.txt
''');
    await file('lib/rohd_hcl.dart')
        .writeAsString("export 'src/example.dart';\n");
    await file('lib/src/example.dart')
        .writeAsString('class Example extends Module {}\n');
    await file('lib/src/memory/storage/inferred_sram.dart').create();
    await file('confapp/assets/icon.txt').writeAsString('icon');
    await file('confapp/dart_test.yaml').writeAsString('platforms: [vm]\n');
    sourceLink = Link.fromUri(fixture.uri.resolve('confapp/assets/rohd_src'));
    flutter = await installTestFlutter(directory('bin'));
  });

  tearDown(() async {
    await fixture.delete(recursive: true);
  });

  test('creates and reuses the source link when generating assets', () async {
    final generated = file('confapp/lib/hcl/module_source_assets.dart');
    final source = file('lib/src/example.dart');
    final copy = file('build/confapp/assets/rohd_src/example.dart');
    expect(generated.existsSync(), isFalse);
    final result = await generate();
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    expect(await generated.readAsString(), contains("'rohd_src/example.dart'"));
    expect(await sourceLink.resolveSymbolicLinks(),
        await directory('lib/src').resolveSymbolicLinks());
    expect(await copy.readAsString(), await source.readAsString());
    expect(await directory('build/confapp/lib').resolveSymbolicLinks(),
        await directory('confapp/lib').resolveSymbolicLinks());
    expect(await file('build/confapp/dart_test.yaml').readAsString(),
        await file('confapp/dart_test.yaml').readAsString());
    expect(await file('flutter.log').readAsLines(), ['flutter pub get']);

    await source
        .writeAsString('class Example extends Module { /* updated */ }\n');
    final repeated = await generate();
    expect(repeated.exitCode, 0,
        reason: '${repeated.stdout}\n${repeated.stderr}');
    expect(await sourceLink.resolveSymbolicLinks(),
        await directory('lib/src').resolveSymbolicLinks());
    expect(await copy.readAsString(), await source.readAsString());
  });

  test('refuses to replace a link to another location', () async {
    final other = await directory('other').create();
    createConfappDirectoryLink(sourceLink, other);
    final result = await generate();
    expect(result.exitCode, isNot(0));
    expect(result.stderr, contains('Unexpected source asset symlink'));
    expect(await sourceLink.resolveSymbolicLinks(),
        await other.resolveSymbolicLinks());
  });

  test('refuses to replace a dangling link', () async {
    final other = await directory('other').create();
    createConfappDirectoryLink(sourceLink, other);
    await other.delete();
    final result = await generate();
    expect(result.exitCode, isNot(0));
    expect(result.stderr, contains('Unexpected source asset symlink'));
    expect(sourceLink.existsSync(), isTrue);
  });

  test('refreshes bundled assets and omits non-Dart sources', () async {
    await file('lib/src/notes.txt').writeAsString('not bundled');
    final unused = file('lib/src/unused.dart');
    await unused.create();
    final initial = await generate();
    expect(initial.exitCode, 0, reason: '${initial.stdout}\n${initial.stderr}');
    expect(
        file('build/confapp/assets/rohd_src/unused.dart').existsSync(), isTrue);
    expect(
        file('build/confapp/assets/rohd_src/notes.txt').existsSync(), isFalse);
    expect(await file('build/confapp/assets/icon.txt').readAsString(), 'icon');

    await unused.delete();
    await file('confapp/assets/icon.txt').writeAsString('new icon');
    final repeated = await generate();
    expect(repeated.exitCode, 0,
        reason: '${repeated.stdout}\n${repeated.stderr}');
    expect(file('build/confapp/assets/rohd_src/unused.dart').existsSync(),
        isFalse);
    expect(
        await file('build/confapp/assets/icon.txt').readAsString(), 'new icon');
  });

  test('refuses to replace an existing asset directory', () async {
    await Directory(sourceLink.path).create();
    final result = await generate();
    expect(result.exitCode, isNot(0));
    expect(result.stderr, contains('refusing to replace it'));
    expect(Directory(sourceLink.path).existsSync(), isTrue);
  });

  test('refuses to overwrite a non-generated build directory', () async {
    await directory('build/confapp').create(recursive: true);
    final existing = file('build/confapp/keep.txt');
    await existing.writeAsString('keep');
    final result = await generate();
    expect(result.exitCode, isNot(0));
    expect(result.stderr, contains('Refusing to overwrite'));
    expect(await existing.readAsString(), 'keep');
  });
}
