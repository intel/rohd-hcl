// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// confapp_dev_mode.dart
// Selects dependency sources for the Confapp development package.
//
// 2026 December 15
// Author: Desmond A. Kirkpatrick and Copilot

import 'dart:io';

import 'confapp_tool_utils.dart';
import 'update_confapp_overrides.dart' show updateConfappOverrides;

const _viewer = 'rohd_schematic_viewer';
const _rohdPackages = [
  'rohd',
  'rohd_hierarchy',
  'rohd_devtools_widgets',
  'rohd_source_navigator',
];
const _packages = [..._rohdPackages, _viewer];
const _groups = {
  'rohd': ['rohd'],
  'package': ['rohd_hierarchy', 'rohd_source_navigator'],
  'widget': [
    'rohd_hierarchy',
    'rohd_devtools_widgets',
    'rohd_source_navigator',
  ],
  'schematic': [_viewer],
  'all': _rohdPackages,
};
const _legacyModes = {
  'hp-hv': 'manifest',
  'lp-hv': 'local-rohd',
  'hp-lv': 'local-viewer',
  'lp-lv': 'local-all',
};
const _sources = {'hosted', 'git', 'local'};

const _usage = '''
Usage: dart confapp/tool/confapp_dev_mode.dart <mode>

  configure <package> <hosted|git|local> ...
  configure-group <rohd|package|widget|schematic|all> <source> [--pub-get]
  manifest      Use the dependency sources from pubspec.yaml.
  local-rohd    Use local ROHD and its split packages.
  local-viewer  Use the local schematic viewer.
  local-all     Use both local checkouts.
  show          Print current override files.

Supported packages: rohd, rohd_hierarchy, rohd_devtools_widgets,
rohd_source_navigator, and rohd_schematic_viewer.

Local defaults are ~/max/rohd and ~/true-release/rohd-schematic-viewer.
Override them with ROHD_LOCAL_PATH and SCHEMATIC_VIEWER_LOCAL_PATH.
Set ROHD_SOURCE_VALUE or SCHEMATIC_VIEWER_SOURCE_VALUE for group selection;
Git values use repository:ref and local values use a checkout path.''';

class _UsageError implements Exception {
  const _UsageError(this.message);

  final String message;
}

Future<void> main(List<String> args) => runConfappCli(() async {
      try {
        return await _Configuration(confappWorkspace).run(args);
      } on _UsageError catch (error) {
        stderr.writeln(error.message);
        return 2;
      }
    });

class _Configuration {
  _Configuration(this.root);

  final Directory root;

  File get _stateFile =>
      File.fromUri(root.uri.resolve('.confapp_dependency_sources'));

  Future<int> run(List<String> args) async {
    final requested = args.isEmpty ? '' : args.first;
    final mode = _legacyModes[requested] ?? requested;
    if (mode != requested) {
      stderr.writeln('Mode $requested is deprecated; use $mode.');
    }

    switch (mode) {
      case 'configure':
        _write(
          _parseSelections(args.skip(1).toList()),
          _settings({}),
        );
        return 0;
      case 'configure-group':
        final pubGet = args.length == 4 && args.last == '--pub-get';
        if (args.length != 3 && !pubGet) {
          throw const _UsageError(_usage);
        }
        await _configureGroup(args[1], args[2]);
        if (!pubGet) {
          return 0;
        }
        final status = await runToolProcess(
          findConfappFlutter(),
          ['pub', 'get'],
          Directory.fromUri(root.uri.resolve('confapp')),
        );
        return status;
      case 'manifest':
        _write(
          {for (final package in _packages) package: 'hosted'},
          _settings({}),
        );
        final state = _stateFile;
        if (state.existsSync()) {
          state.deleteSync();
        }
        stdout.writeln(
          'Removed ROHD-family overrides; '
          'unrelated overrides were preserved.',
        );
        return 0;
      case 'local-rohd':
        await _configureGroup('all', 'local');
        return 0;
      case 'local-viewer':
        await _configureGroup('schematic', 'local');
        return 0;
      case 'local-all':
        await _configureGroup('all', 'local');
        await _configureGroup('schematic', 'local');
        return 0;
      case 'show':
        for (final path in [
          'pubspec_overrides.yaml',
          'confapp/pubspec_overrides.yaml',
        ]) {
          final file = File.fromUri(root.uri.resolve(path));
          if (file.existsSync()) {
            stdout
              ..writeln('==> $path <==')
              ..write(file.readAsStringSync());
          } else {
            stdout.writeln('No $path present.');
          }
        }
        return 0;
      case '' || '-h' || '--help' || 'help':
        stdout.writeln(_usage);
        return 0;
      default:
        throw const _UsageError(_usage);
    }
  }

  Future<void> _configureGroup(String group, String source) async {
    final packages = _groups[group];
    if (packages == null) {
      throw _UsageError('Invalid dependency group: $group.');
    }
    _validateSource(source);
    final settings = _settings(_readState(_stateFile));
    final repository = group == 'schematic' ? 'viewer' : 'rohd';
    final value = await _sourceValue(repository, source, settings);
    if (value.isNotEmpty && source == 'git') {
      final separator = value.lastIndexOf(':');
      if (separator <= 0 ||
          separator == value.length - 1 ||
          value.startsWith('//', separator + 1)) {
        throw _UsageError(
          "Git source '$value' must use the format repository:ref.",
        );
      }
      final url = value.substring(0, separator);
      settings['${repository}_git_url'] =
          url.startsWith('github.com/') ? 'https://$url' : url;
      settings['${repository}_git_ref'] = value.substring(separator + 1);
    } else if (value.isNotEmpty && source == 'local') {
      settings['${repository}_local_path'] = _expandHome(value);
    }
    final selected = {for (final package in packages) package: source};
    _write(selected, settings);
    settings.addAll(selected);
    _stateFile.writeAsStringSync(
      settings.entries.map((entry) => '${entry.key}=${entry.value}\n').join(),
    );
  }

  void _write(
    Map<String, String> selected,
    Map<String, String> settings,
  ) {
    final packages = File.fromUri(
      root.uri.resolve('.dart_tool/package_config.json'),
    );
    if (!packages.existsSync()) {
      throw FileSystemException(
        'Resolve root dependencies first: dart pub get',
        packages.path,
      );
    }
    final replacements = <String, Object>{};
    for (final entry in selected.entries) {
      final package = entry.key;
      final repository = package == _viewer ? 'viewer' : 'rohd';
      switch (entry.value) {
        case 'hosted':
          break;
        case 'git':
          replacements[package] = {
            'git': {
              'url': settings['${repository}_git_url']!,
              'ref': settings['${repository}_git_ref']!,
              if (package != 'rohd' && package != _viewer)
                'path': 'packages/$package',
            },
          };
        case 'local':
          replacements[package] = {'path': _resolveLocal(package, settings)};
        default:
          throw _UsageError('Unsupported dependency source: ${entry.value}');
      }
    }
    updateConfappOverrides(root, selected.keys.toSet(), replacements);
  }

  String _resolveLocal(String package, Map<String, String> settings) {
    final viewer = package == _viewer;
    final repository = viewer ? 'viewer' : 'rohd';
    final rootPackage = viewer ? _viewer : 'rohd';
    final checkout = Directory.fromUri(root.uri.resolveUri(
      Uri.file(_expandHome(settings['${repository}_local_path']!)),
    ));
    if (!_isPackage(checkout, rootPackage)) {
      final variable =
          viewer ? 'SCHEMATIC_VIEWER_LOCAL_PATH' : 'ROHD_LOCAL_PATH';
      throw FileSystemException(
        'Could not find a $rootPackage checkout. Set $variable.',
        checkout.path,
      );
    }
    if (package == rootPackage) {
      return checkout.resolveSymbolicLinksSync();
    }
    final child = Directory.fromUri(checkout.uri.resolve('packages/$package'));
    if (!_isPackage(child, package)) {
      throw FileSystemException(
        'Missing local ROHD package: $package',
        child.path,
      );
    }
    return child.resolveSymbolicLinksSync();
  }
}

Map<String, String> _parseSelections(List<String> args) {
  if (args.isEmpty || args.length.isOdd) {
    throw const _UsageError(_usage);
  }
  final selected = <String, String>{};
  for (var index = 0; index < args.length; index += 2) {
    final package = args[index];
    final source = args[index + 1];
    if (!_packages.contains(package)) {
      throw _UsageError("Unsupported package '$package'.");
    }
    _validateSource(source);
    if (selected.containsKey(package)) {
      throw _UsageError("Package '$package' was configured more than once.");
    }
    selected[package] = source;
  }
  return selected;
}

void _validateSource(String source) {
  if (!_sources.contains(source)) {
    throw _UsageError(
      "Invalid dependency source '$source'; expected hosted, git, or local.",
    );
  }
}

Map<String, String> _readState(File file) {
  final state = <String, String>{};
  if (file.existsSync()) {
    for (final line in file.readAsLinesSync()) {
      final separator = line.indexOf('=');
      if (separator > 0) {
        state[line.substring(0, separator)] = line.substring(separator + 1);
      }
    }
  }
  return state;
}

Map<String, String> _settings(Map<String, String> saved) {
  String read(String key, String env, String fallback) =>
      Platform.environment.containsKey(env)
          ? confappSetting(env, fallback)
          : saved[key] ?? fallback;

  final viewerPath = _defaultLocal('true-release/rohd-schematic-viewer');
  final viewerLocal =
      Platform.environment.containsKey('SCHEMATIC_VIEWER_LOCAL_PATH') ||
              Platform.environment.containsKey('ROHD_SCHEMATIC_VIEWER_PATH')
          ? confappSetting(
              'SCHEMATIC_VIEWER_LOCAL_PATH',
              confappSetting('ROHD_SCHEMATIC_VIEWER_PATH', viewerPath),
            )
          : saved['viewer_local_path'] ?? viewerPath;
  return {
    for (final package in _packages) package: saved[package] ?? 'hosted',
    'rohd_git_url': read(
      'rohd_git_url',
      'ROHD_GIT_URL',
      'https://github.com/intel/rohd.git',
    ),
    'rohd_git_ref': read('rohd_git_ref', 'ROHD_GIT_REF', 'main'),
    'rohd_local_path':
        read('rohd_local_path', 'ROHD_LOCAL_PATH', _defaultLocal('max/rohd')),
    'viewer_git_url': read(
      'viewer_git_url',
      'SCHEMATIC_VIEWER_GIT_URL',
      'https://github.com/intel/rohd-schematic-viewer.git',
    ),
    'viewer_git_ref': read(
      'viewer_git_ref',
      'SCHEMATIC_VIEWER_GIT_REF',
      'main',
    ),
    'viewer_local_path': viewerLocal,
  };
}

String get _home => Platform.isWindows
    ? confappSetting('USERPROFILE', confappSetting('HOME', ''))
    : confappSetting('HOME', '');

String _defaultLocal(String path) {
  final home = _home;
  return home.isEmpty
      ? '~/$path'
      : Directory(home).absolute.uri.resolve(path).toFilePath();
}

String _expandHome(String path) {
  if (path != '~' && !path.startsWith('~/') && !path.startsWith(r'~\')) {
    return path;
  }
  final home = _home;
  if (home.isEmpty) {
    throw FileSystemException('Cannot resolve the home directory', path);
  }
  if (path == '~') {
    return home;
  }
  return '$home${Platform.pathSeparator}${path.substring(2)}';
}

bool _isPackage(Directory directory, String name) {
  final manifest = File.fromUri(directory.uri.resolve('pubspec.yaml'));
  return manifest.existsSync() &&
      RegExp('^name:[ \\t]*$name[ \\t\\r]*\$', multiLine: true)
          .hasMatch(manifest.readAsStringSync());
}

Future<String> _sourceValue(
  String repository,
  String source,
  Map<String, String> settings,
) async {
  if (source == 'hosted') {
    return '';
  }
  if (confappSetting('CONFAPP_PROMPT_SOURCE_VALUE', '0') != '1') {
    final key = repository == 'viewer'
        ? 'SCHEMATIC_VIEWER_SOURCE_VALUE'
        : 'ROHD_SOURCE_VALUE';
    return Platform.environment[key] ?? '';
  }
  if (!stdin.hasTerminal) {
    throw const _UsageError(
      'Interactive source prompting requires a terminal.',
    );
  }
  final label = repository == 'viewer' ? 'Schematic viewer' : 'ROHD';
  final prompt = source == 'git'
      ? '$label Git repository:ref'
      : 'Local $label checkout path';
  final initial = source == 'git'
      ? _displayGit(settings, repository)
      : _displayPath(settings['${repository}_local_path']!);
  final String value;
  if (Platform.isWindows) {
    stdout.write('$prompt [$initial]: ');
    await stdout.flush();
    final line = stdin.readLineSync();
    if (line == null) {
      throw const _UsageError('No dependency source was read.');
    }
    value = line;
  } else {
    // Keep the existing editable default on Unix terminals.
    const read =
        r'IFS= read -e -r -i "$1" -p "$2: " value </dev/tty 2>/dev/tty '
        r'&& printf "%s" "$value"';
    final result = Process.runSync('bash', [
      '-c',
      read,
      'confapp-input',
      initial,
      prompt,
    ]);
    if (result.exitCode != 0) {
      throw ProcessException(
        'bash',
        const [],
        'Could not read the dependency source. ${result.stderr}',
        result.exitCode,
      );
    }
    value = result.stdout as String;
  }
  return value.isEmpty ? initial : value;
}

String _displayGit(Map<String, String> settings, String repository) {
  var url = settings['${repository}_git_url']!;
  if (url.startsWith('https://github.com/')) {
    url = url.substring('https://'.length).replaceFirst(RegExp(r'\.git$'), '');
  }
  return "$url:${settings['${repository}_git_ref']}";
}

String _displayPath(String path) {
  final home = _home.replaceAll(Platform.pathSeparator, '/');
  final display = path.replaceAll(Platform.pathSeparator, '/');
  if (home.isNotEmpty && display == home) {
    return '~';
  }
  if (home.isNotEmpty && display.startsWith('$home/')) {
    return '~${display.substring(home.length)}';
  }
  return path;
}
