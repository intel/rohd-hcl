// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// native_test_tools.dart
// Shares optional native-tool probes across one HCL test run.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick and Copilot

import 'dart:convert';
import 'dart:io';

/// Native commands whose availability is shared by HCL tests.
enum NativeTestTool {
  /// Icarus Verilog compiler.
  iverilog('iverilog', '-V'),

  /// Icarus Verilog simulator.
  vvp('vvp', '-V'),

  /// Verilator compiler and lint tool.
  verilator('verilator'),

  /// Yosys synthesizer, optionally selected through `ROHD_YOSYS`.
  yosys('yosys', '-V'),

  /// Optional compiler cache for Verilator.
  ccache('ccache'),

  /// C++ compiler used by the SystemC harnesses.
  cxx('g++'),

  /// GNU timeout, used by native benchmark tests on POSIX.
  timeout('timeout');

  final String _command;
  final String _versionFlag;

  const NativeTestTool(this._command, [this._versionFlag = '--version']);

  /// The command used both for the probe and for actual execution.
  String get executable => this == timeout
      ? _probes.putIfAbsent(this, () => _Probe.run(this)).executable
      : _configuredExecutable;

  String get _configuredExecutable =>
      this == yosys ? Platform.environment['ROHD_YOSYS'] ?? _command : _command;

  /// Cached version output, or null if the optional command is absent.
  ///
  /// An installed command that cannot start or fails its probe is an error,
  /// as is a missing explicitly configured Yosys executable.
  String? get version {
    final result = _probes.putIfAbsent(this, () => _Probe.run(this));
    if (result.launchError case final code?) {
      throw ProcessException(executable, [_versionFlag], result.stderr, code);
    }
    if (result.exitCode == null) {
      if (this == yosys && Platform.environment.containsKey('ROHD_YOSYS')) {
        throw StateError('Configured Yosys executable not found: $executable');
      }
      return null;
    }
    if (result.exitCode != 0) {
      throw StateError('$executable failed its availability check:\n'
          '${result.stdout}\n${result.stderr}');
    }
    return result.stdout;
  }

  /// Whether the optional command is installed and passed its version probe.
  bool get isAvailable => version != null;
}

/// Identifies the temporary run-wide snapshot passed to the Dart test runner.
const nativeTestPreflightVariable = 'ROHD_HCL_TEST_PREFLIGHT';

/// Result of compiling a minimal SystemC harness for the default toolchain.
typedef NativeSystemCProbe = ({
  String? unavailable,
  List<String> headerArguments,
});

/// Saves probe results for the child test runner and its suite isolates.
void writeNativeTestPreflight(File output, NativeSystemCProbe systemC) {
  final skipIcarus = Platform.environment['ROHD_SKIP_IVERILOG'] == '1';
  output.writeAsStringSync(jsonEncode({
    'context': _context,
    'tools': {
      for (final tool in NativeTestTool.values)
        if (!(skipIcarus &&
                (tool == NativeTestTool.iverilog ||
                    tool == NativeTestTool.vvp)) &&
            !(Platform.isWindows && tool == NativeTestTool.timeout))
          tool.name: _probes.putIfAbsent(tool, () => _Probe.run(tool)).toJson(),
    },
    'systemc': {
      'unavailable': systemC.unavailable,
      'headerArguments': systemC.headerArguments,
    },
  }));
}

/// The run-wide SystemC harness probe, if the launcher supplied one.
NativeSystemCProbe? get cachedNativeSystemCProbe {
  final systemC = _snapshot?['systemc'] as Map<String, Object?>?;
  return systemC == null
      ? null
      : (
          unavailable: systemC['unavailable'] as String?,
          headerArguments:
              List<String>.from(systemC['headerArguments']! as List<Object?>),
        );
}

Map<String, String?> get _context => {
      'directory': Directory.current.path,
      for (final key in [
        'PATH',
        'PATHEXT',
        'ROHD_YOSYS',
        'ROHD_SKIP_IVERILOG',
        'CPATH',
        'CPLUS_INCLUDE_PATH',
        'LIBRARY_PATH',
        'LD_LIBRARY_PATH',
        'DYLD_LIBRARY_PATH',
      ])
        key: Platform.environment[key],
    };

final _snapshot = _readSnapshot();

Map<String, Object?>? _readSnapshot() {
  final path = Platform.environment[nativeTestPreflightVariable];
  if (path == null) {
    return null;
  }
  final snapshot =
      jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
  final context = snapshot['context']! as Map<String, Object?>;
  // Policy fixtures launch a fresh process with a different tool path.
  return _context.entries.every((entry) => context[entry.key] == entry.value)
      ? snapshot
      : null;
}

final _probes = <NativeTestTool, _Probe>{
  if (_snapshot?['tools'] case final Map<String, Object?> tools)
    for (final tool in NativeTestTool.values)
      if (tools[tool.name] case final Map<String, Object?> result)
        tool: _Probe.fromJson(result),
};

class _Probe {
  final String executable;
  final int? exitCode;
  final int? launchError;
  final String stdout;
  final String stderr;

  const _Probe(this.executable, this.exitCode, this.launchError, this.stdout,
      this.stderr);

  _Probe.fromJson(Map<String, Object?> json)
      : this(
            json['executable']! as String,
            json['exitCode'] as int?,
            json['launchError'] as int?,
            json['stdout']! as String,
            json['stderr']! as String);

  Map<String, Object?> toJson() => {
        'executable': executable,
        'exitCode': exitCode,
        'launchError': launchError,
        'stdout': stdout,
        'stderr': stderr,
      };

  factory _Probe.run(NativeTestTool tool) {
    final first = _Probe._command(tool, tool._configuredExecutable);
    if (tool == NativeTestTool.timeout &&
        ((first.exitCode == null && first.launchError == null) ||
            (first.exitCode == 0 && !first.stdout.contains('GNU coreutils')))) {
      final fallback = _Probe._command(tool, 'gtimeout');
      if (fallback.exitCode != null || fallback.launchError != null) {
        return fallback;
      }
    }
    return first;
  }

  factory _Probe._command(NativeTestTool tool, String executable) {
    if (executable.isEmpty) {
      return _Probe(executable, null, null, '', '');
    }
    try {
      final result = Process.runSync(executable, [tool._versionFlag]);
      return _Probe(executable, result.exitCode, null, '${result.stdout}',
          '${result.stderr}');
    } on ProcessException catch (error) {
      final notFound =
          error.errorCode == 2 || (Platform.isWindows && error.errorCode == 3);
      if (notFound && !_entryExists(executable)) {
        return _Probe(executable, null, null, '', '');
      }
      return _Probe(executable, null, error.errorCode, '', error.message);
    }
  }

  static bool _entryExists(String executable) {
    final names = [
      executable,
      if (Platform.isWindows)
        for (final extension
            in (Platform.environment['PATHEXT'] ?? '.EXE;.BAT;.CMD;.COM')
                .split(';'))
          '$executable$extension',
    ];
    final includesDirectory =
        File(executable).uri.pathSegments.last != executable;
    final paths = [
      '',
      if (!includesDirectory)
        ...(Platform.environment['PATH'] ?? '')
            .split(Platform.isWindows ? ';' : ':'),
    ];
    return paths.any((path) => names.any((name) =>
        FileSystemEntity.typeSync(
          path.isEmpty ? name : '$path${Platform.pathSeparator}$name',
          followLinks: false,
        ) !=
        FileSystemEntityType.notFound));
  }
}
