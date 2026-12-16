// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// workspace_publication_test.dart
// Tests workspace configuration and package publication behavior.
//
// 2026 November 9
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import 'test_runtime_utils.dart';

void main() {
  final repository = Directory.current;
  final packages = File('.dart_tool/package_config.json').absolute.path;
  late Directory fixture;
  late String configurationKernel;

  setUpAll(() async {
    configurationKernel = await compileTestFixture(
      File('confapp/tool/confapp_dev_mode.dart').absolute.path,
    );
  });

  setUp(() async {
    fixture = await Directory.systemTemp.createTemp('hcl_publication_test_');
  });

  tearDown(() async {
    await fixture.delete(recursive: true);
  });

  File fixtureFile(String path) => File.fromUri(fixture.uri.resolve(path));

  Future<void> prepareConfiguration() async {
    await fixtureFile('confapp/tool/confapp_dev_mode.dart')
        .parent
        .create(recursive: true);
    for (final path in [
      '.dart_tool/package_config.json',
      'pubspec.yaml',
      'confapp/pubspec.yaml',
    ]) {
      final destination = fixtureFile(path);
      await destination.parent.create(recursive: true);
      await File(path).copy(destination.path);
    }
    await File(configurationKernel)
        .copy(fixtureFile('confapp/tool/confapp_dev_mode.dill').path);
  }

  Future<ProcessResult> configure(List<String> args,
          {Map<String, String> environment = const {}}) =>
      runTestDartTool(
        [
          '--packages=$packages',
          fixtureFile('confapp/tool/confapp_dev_mode.dill').path,
          ...args,
        ],
        workingDirectory: fixture.path,
        environment: {
          for (final entry in Platform.environment.entries)
            if (!const {
              'ROHD_GIT_URL',
              'ROHD_GIT_REF',
              'ROHD_LOCAL_PATH',
              'ROHD_SCHEMATIC_VIEWER_PATH',
              'SCHEMATIC_VIEWER_GIT_URL',
              'SCHEMATIC_VIEWER_GIT_REF',
              'SCHEMATIC_VIEWER_LOCAL_PATH',
            }.contains(entry.key))
              entry.key: entry.value,
          'CONFAPP_PROMPT_SOURCE_VALUE': '0',
          'ROHD_SOURCE_VALUE': '',
          'SCHEMATIC_VIEWER_SOURCE_VALUE': '',
          ...environment,
        },
      );

  test('root package resolves standalone without Confapp or Flutter', () async {
    final manifest =
        loadYaml(await File('pubspec.yaml').readAsString()) as YamlMap;
    final confapp =
        loadYaml(await File('confapp/pubspec.yaml').readAsString()) as YamlMap;
    final confappOverrides = confapp['dependency_overrides'] as YamlMap;

    expect(manifest, isNot(contains('workspace')));
    expect(File('pubspec_overrides.yaml').existsSync(), isFalse);
    expect(confapp, isNot(contains('resolution')));
    expect((confappOverrides['rohd_hcl'] as YamlMap)['path'], '..');

    final result =
        await Process.run(testDartExecutable, ['pub', 'deps', '--json']);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final graph = jsonDecode(result.stdout as String) as Map<String, dynamic>;
    final packages = (graph['packages'] as List<dynamic>)
        .cast<Map<String, dynamic>>()
        .map((package) => package['name'] as String)
        .toSet();
    expect(packages, contains('rohd_hcl'));
    expect(packages, isNot(contains('confapp')));
    expect(packages, isNot(contains('flutter')));
  });

  test('dependency configuration preserves unrelated existing overrides',
      () async {
    await prepareConfiguration();
    final workspaceFile = File('${fixture.path}/pubspec_overrides.yaml');
    await workspaceFile.writeAsString('''
# Keep the local workspace.
workspace:
  - confapp
dependency_overrides:
  rohd:
    path: /old/root-rohd
  custom_root: ^1.0.0
''');
    final original = await workspaceFile.readAsString();
    final appOverride = File('${fixture.path}/confapp/pubspec_overrides.yaml');
    await appOverride.writeAsString('''
# Keep the app's unrelated settings.
resolution: workspace
dependency_overrides:
  rohd:
    path: /old/app-rohd
  rohd_hierarchy: ^0.1.1
  custom_app: ^2.0.0
''');
    final originalApp = await appOverride.readAsString();

    final configured = await configure(['configure-group', 'rohd', 'git']);
    expect(configured.exitCode, 0, reason: '${configured.stderr}');
    final rootContent = await workspaceFile.readAsString();
    expect(rootContent, contains('# Keep the local workspace.'));
    final rootYaml = loadYaml(rootContent) as YamlMap;
    expect(rootYaml['workspace'], ['confapp']);
    expect(rootYaml['dependency_overrides'] as YamlMap, {
      'custom_root': '^1.0.0',
    });
    expect(
        await File('${workspaceFile.path}.disabled').readAsString(), original);
    expect(
        await File('${appOverride.path}.disabled').readAsString(), originalApp);

    final content = loadYaml(await appOverride.readAsString()) as YamlMap;
    final dependencies = content['dependency_overrides'] as YamlMap;
    expect(content['resolution'], 'workspace');
    expect(await appOverride.readAsString(), contains('# Keep the app'));
    expect((dependencies['rohd'] as YamlMap)['git'], isNotNull);
    expect(dependencies['rohd_hierarchy'], '^0.1.1');
    expect(dependencies['custom_app'], '^2.0.0');

    final beforeSchematic = await appOverride.readAsString();
    final schematic =
        await configure(['configure-group', 'schematic', 'hosted']);
    expect(schematic.exitCode, 0, reason: '${schematic.stderr}');
    expect(await workspaceFile.readAsString(), rootContent);
    expect(await appOverride.readAsString(), beforeSchematic);

    final reset = await configure(['manifest']);
    expect(reset.exitCode, 0, reason: '${reset.stderr}');
    expect(await workspaceFile.readAsString(), rootContent);
    final afterReset = loadYaml(await appOverride.readAsString()) as YamlMap;
    expect(afterReset['resolution'], 'workspace');
    expect(afterReset['dependency_overrides'], {'custom_app': '^2.0.0'});
    expect(File('${appOverride.path}.disabled.1').existsSync(), isTrue);
  }, tags: 'confapp-tooling');

  test('selected inline overrides are shadowed without losing other entries',
      () async {
    await prepareConfiguration();
    await File('${fixture.path}/pubspec.yaml').writeAsString('''
name: rohd_hcl
dependency_overrides:
  rohd: ^0.7.0
  root_custom: ^1.0.0
''');
    await File('${fixture.path}/pubspec_overrides.yaml')
        .writeAsString('workspace:\n  - confapp\n');
    await File('${fixture.path}/confapp/pubspec.yaml').writeAsString('''
name: confapp
resolution: workspace
dependency_overrides:
  app_custom: ^2.0.0
''');

    final result = await configure(['configure', 'rohd', 'git']);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final root = loadYaml(
            await File('${fixture.path}/pubspec_overrides.yaml').readAsString())
        as YamlMap;
    final app = loadYaml(
        await File('${fixture.path}/confapp/pubspec_overrides.yaml')
            .readAsString()) as YamlMap;
    expect(root['workspace'], ['confapp']);
    expect(root['dependency_overrides'], {'root_custom': '^1.0.0'});
    final appDependencies = app['dependency_overrides'] as YamlMap;
    expect(appDependencies['app_custom'], '^2.0.0');
    expect((appDependencies['rohd'] as YamlMap)['git'], isNotNull);

    await File('${fixture.path}/pubspec_overrides.yaml').writeAsString('''
workspace:
  - confapp
dependency_overrides:
  rohd: ^0.7.0
''');
    final reset = await configure(['configure', 'rohd', 'hosted']);
    expect(reset.exitCode, 0, reason: '${reset.stderr}');
    final resetRoot = loadYaml(
            await File('${fixture.path}/pubspec_overrides.yaml').readAsString())
        as YamlMap;
    expect(resetRoot['workspace'], ['confapp']);
    expect(resetRoot['dependency_overrides'], isEmpty);
  }, tags: 'confapp-tooling');

  test(
      'confapp_dev_mode works without root pubspec_overrides and keeps '
      'rohd_hcl path', () async {
    await prepareConfiguration();

    final configured = await configure(['configure', 'rohd', 'git']);
    expect(configured.exitCode, 0, reason: '${configured.stderr}');
    expect(
        File('${fixture.path}/pubspec_overrides.yaml').existsSync(), isFalse);
    final app = loadYaml(
        await File('${fixture.path}/confapp/pubspec_overrides.yaml')
            .readAsString()) as YamlMap;
    final appDeps = app['dependency_overrides'] as YamlMap;
    expect((appDeps['rohd_hcl'] as YamlMap)['path'], '..');
    expect((appDeps['rohd'] as YamlMap)['git'], isNotNull);

    final reset = await configure(['manifest']);
    expect(reset.exitCode, 0, reason: '${reset.stderr}');
    final afterReset = loadYaml(
        await File('${fixture.path}/confapp/pubspec_overrides.yaml')
            .readAsString()) as YamlMap;
    expect(afterReset['dependency_overrides'], {
      'rohd_hcl': {'path': '..'},
    });
  }, tags: 'confapp-tooling');

  test('Confapp source task accepts a local checkout path with spaces',
      () async {
    await prepareConfiguration();
    final manifest = fixtureFile('local ROHD/pubspec.yaml');
    await manifest.parent.create();
    await manifest.writeAsString('name: rohd\n');
    final bin = await Directory.fromUri(fixture.uri.resolve('bin')).create();
    final flutter = await installTestFlutter(bin);
    final flutterLog = fixtureFile('flutter.log');

    final result = await configure(
      ['configure-group', 'rohd', 'local', '--pub-get'],
      environment: {
        'ROHD_SOURCE_VALUE': manifest.parent.path,
        'CONFAPP_FLUTTER_BIN': flutter,
        'CONFAPP_TEST_LOG': flutterLog.path,
      },
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    final app = loadYaml(
      await fixtureFile('confapp/pubspec_overrides.yaml').readAsString(),
    ) as YamlMap;
    final dependencies = app['dependency_overrides'] as YamlMap;
    expect((dependencies['rohd'] as YamlMap)['path'],
        await manifest.parent.resolveSymbolicLinks());
    expect(await fixtureFile('.confapp_dependency_sources').readAsLines(),
        contains('rohd=local'));
    expect(await flutterLog.readAsLines(), ['flutter pub get']);
  }, tags: 'confapp-tooling');

  test('Confapp groups retain separate Git sources and package paths',
      () async {
    await prepareConfiguration();
    final rohd = await configure(
      ['configure-group', 'package', 'git'],
      environment: {
        'ROHD_SOURCE_VALUE': 'https://github.com/example/rohd.git:branch=one',
      },
    );
    expect(rohd.exitCode, 0, reason: '${rohd.stderr}');
    final viewer = await configure(
      ['configure-group', 'schematic', 'git'],
      environment: {
        'SCHEMATIC_VIEWER_SOURCE_VALUE': 'github.com/example/viewer:branch-two',
      },
    );
    expect(viewer.exitCode, 0, reason: '${viewer.stderr}');
    final widget = await configure(['configure-group', 'widget', 'git']);
    expect(widget.exitCode, 0, reason: '${widget.stderr}');
    final content = loadYaml(
      await fixtureFile('confapp/pubspec_overrides.yaml').readAsString(),
    ) as YamlMap;
    final dependencies = content['dependency_overrides'] as YamlMap;
    expect(
      (dependencies['rohd_devtools_widgets'] as YamlMap)['git'],
      {
        'url': 'https://github.com/example/rohd.git',
        'ref': 'branch=one',
        'path': 'packages/rohd_devtools_widgets',
      },
    );
    expect(
      (dependencies['rohd_schematic_viewer'] as YamlMap)['git'],
      {'url': 'https://github.com/example/viewer', 'ref': 'branch-two'},
    );
  }, tags: 'confapp-tooling');

  test('a consumer without Confapp resolves hosted ROHD', () async {
    final package = Directory('${fixture.path}/package');
    final consumer = Directory('${fixture.path}/consumer');
    await Directory('${package.path}/lib').create(recursive: true);
    await Directory('${consumer.path}/test').create(recursive: true);
    await File('${repository.path}/pubspec.yaml')
        .copy('${package.path}/pubspec.yaml');
    final library = Directory('${repository.path}/lib');
    await for (final entry in library.list(recursive: true)) {
      if (entry is File) {
        final destination = File(
            '${package.path}/lib${entry.path.substring(library.path.length)}');
        await destination.parent.create(recursive: true);
        await entry.copy(destination.path);
      }
    }
    await File('${consumer.path}/pubspec.yaml').writeAsString(jsonEncode({
      'name': 'hcl_consumer_fixture',
      'publish_to': 'none',
      'environment': {'sdk': '>=3.6.0 <4.0.0'},
      'dependencies': {
        'rohd_hcl': {'path': package.path},
      },
      'dev_dependencies': {'test': '^1.25.0'},
    }));
    await File('${consumer.path}/test/consumer_test.dart').writeAsString('''
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';
void main() {
  test('loads the package', () => expect(EdgeDetector, isNotNull));
}
''');

    for (final args in [
      ['pub', 'get', '--offline'],
      ['pub', 'deps', '--json'],
      ['test'],
    ]) {
      final result = await Process.run(
        testDartExecutable,
        args,
        workingDirectory: consumer.path,
      );
      expect(result.exitCode, 0,
          reason: '${args.join(' ')}: ${result.stdout}\n${result.stderr}');
      if (args.contains('deps')) {
        final graph =
            jsonDecode(result.stdout as String) as Map<String, dynamic>;
        final packages = graph['packages'] as List<dynamic>;
        final rohd = packages.cast<Map<String, dynamic>>().singleWhere(
              (package) => package['name'] == 'rohd',
            );
        expect(rohd['source'], 'hosted');
      }
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
