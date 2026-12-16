// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// systemc_test_utils.dart
// Availability checks and a shared precompiled header for tests that
// compile native SystemC harnesses.
//
// 2026 November 20
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart' show SimCompare, Vector;
import 'package:rohd_hcl/src/test/native_test_tools.dart';
import 'package:rohd_hcl/src/test/optional_tool_test_utils.dart';
import 'package:test/test.dart';

import '../../tool/systemc_paths.dart';
import 'systemc_legacy_macos.dart';

const _missingCompiler = 'g++ not found; cannot run SystemC checks.';
final _vectorUnavailable = <(String?, String?), String>{};
final _explicitSystemC = <(String, String), _SystemCToolchain>{};

/// Checks SystemC vectors with quiet optional-tool skips.
bool checkSystemCVector(Module dut, List<Vector> vectors,
    {String? systemcHome, String? systemcLib, bool? requireTool}) {
  final key = (systemcHome, systemcLib);
  final cached = _vectorUnavailable[key] ??
      (NativeTestTool.cxx.isAvailable ? null : _missingCompiler);
  if (cached != null) {
    return _skipSystemC(cached, requireTool: requireTool);
  }
  String? reason;
  final passed = SimCompare.checkSystemCVector(dut, vectors,
      systemcHome: systemcHome,
      systemcLib: systemcLib,
      requireTool: false,
      onSkip: (message) => reason = message);
  var unavailable = reason;
  if (unavailable == null) {
    if (!passed) {
      fail('SystemC returned without passing or reporting a skip.');
    }
    return passed;
  }
  if (Platform.isMacOS &&
      unavailable.startsWith('SystemC headers and library were not found.')) {
    final explicit = systemcHome != null && systemcLib != null;
    if (!explicit ||
        (File('$systemcHome/systemc.h').existsSync() &&
            File('$systemcLib/libsystemc.dylib').existsSync())) {
      final toolchain = explicit
          ? _explicitSystemC.putIfAbsent(
              (systemcHome, systemcLib),
              () => _SystemCToolchain.probe(
                include: systemcHome,
                lib: systemcLib,
              ),
            )
          : _systemC;
      if (toolchain.unavailable case final missing?) {
        unavailable = missing;
      } else {
        return checkLegacyMacOSSystemCVector(
            dut, vectors, toolchain.headerArguments);
      }
    }
  }
  _vectorUnavailable[key] = unavailable;
  return _skipSystemC(unavailable, requireTool: requireTool);
}

bool _skipSystemC(String reason, {bool? requireTool}) {
  if (requireTool ??
      (Platform.environment['ROHD_REQUIRE_SYSTEMC'] == '1' ||
          Platform.environment['CI'] == 'true')) {
    fail(reason);
  }
  markOptionalToolTestSkipped(reason);
  return false;
}

/// Why the native SystemC test harness cannot compile, or null if available.
final String? systemCUnavailable = _systemC.unavailable;

/// Compiler arguments for a SystemC harness, to go before the source file.
///
/// Parsing `<systemc>` is most of what compiling a small harness costs. The
/// precompiled header includes nothing else, so a harness is compiled exactly
/// as it would be without these arguments; they need `-std=c++17` and no
/// optimization, and the compiler reads `<systemc>` itself if they do not
/// apply. On macOS these arguments instead select the Homebrew installation;
/// Apple's compiler cannot use the relocated precompiled header.
List<String> get systemCHeaderArguments => _systemC.headerArguments;

/// Skips the current check if the native SystemC toolchain is unavailable.
bool canRunSystemC() {
  final reason = systemCUnavailable;
  if (reason == null) {
    return true;
  }
  return _skipSystemC(reason);
}

/// Records the default harness probe so other suites can reuse its result.
NativeSystemCProbe captureNativeSystemCProbe() => (
      unavailable: _systemC.unavailable,
      headerArguments: _systemC.headerArguments,
    );

final _systemC = switch (cachedNativeSystemCProbe) {
  final probe? =>
    _SystemCToolchain._(probe.unavailable, probe.headerArguments),
  null => _SystemCToolchain.probe(),
};

/// The native SystemC harness toolchain.
class _SystemCToolchain {
  /// Why SystemC cannot be compiled and linked, or null if it can.
  final String? unavailable;

  /// See [systemCHeaderArguments].
  final List<String> headerArguments;

  const _SystemCToolchain._(this.unavailable, this.headerArguments);

  static const _compiler = 'g++';
  static const _standard = '-std=c++17';
  static const _header = 'rohd_hcl_systemc.h';

  /// Where precompiled headers are kept, beside ROHD's own in `tmp_test`.
  static const _cache = 'tmp_test/systemc_pch';

  /// Finds the precompiled header for this compiler and SystemC
  /// installation, building it and checking that a harness links on first
  /// use.
  ///
  /// Test files run in parallel. The header is built in a directory of its
  /// own and renamed into place, so that no compiler reads a partial one.
  factory _SystemCToolchain.probe({String? include, String? lib}) {
    final version = NativeTestTool.cxx.version;
    if (version == null) {
      return const _SystemCToolchain._(_missingCompiler, []);
    }
    final scratch = Directory(_cache)..createSync(recursive: true);
    final building = scratch.createTempSync('building_');
    try {
      final header = File('${building.path}/$_header')
        ..writeAsStringSync('#include <systemc>\n');
      if (Platform.isMacOS) {
        return _SystemCToolchain._probeMacOS(building,
            include: include, lib: lib);
      }
      final dependencies = Process.runSync(
          _compiler, [_standard, '-x', 'c++-header', '-M', header.path]);
      if (dependencies.exitCode != 0) {
        return _SystemCToolchain._failed(dependencies);
      }

      // A precompiled header is not checked against the headers it was made
      // from, so the compiler and every header read identify it here.
      final identity = StringBuffer(version);
      for (final path in dependencies.stdout.toString().split(RegExp(r'\s+'))) {
        if (path.startsWith('/') && path != header.absolute.path) {
          final stat = File(path).statSync();
          identity.writeln('$path ${stat.size} ${stat.modified}');
        }
      }
      final ready = Directory(
          '$_cache/${sha256.convert(utf8.encode(identity.toString()))}');
      final arguments = ['-include', '${ready.absolute.path}/$_header'];
      if (ready.existsSync()) {
        return _SystemCToolchain._(null, arguments);
      }

      final precompile = Process.runSync(_compiler, [
        _standard,
        '-x',
        'c++-header',
        header.path,
        '-o',
        '${header.path}.gch',
      ]);
      if (precompile.exitCode != 0) {
        return _SystemCToolchain._failed(precompile);
      }
      final source = File('${building.path}/probe.cpp')
        ..writeAsStringSync('#include <systemc>\n'
            'int sc_main(int, char**) { return 0; }\n');
      final link = Process.runSync(_compiler, [
        _standard,
        '-include',
        header.path,
        source.path,
        '-lsystemc',
        '-o',
        '${building.path}/probe',
      ]);
      if (link.exitCode != 0) {
        return _SystemCToolchain._failed(link);
      }
      for (final name in ['probe.cpp', 'probe']) {
        File('${building.path}/$name').deleteSync();
      }
      try {
        building.renameSync(ready.path);
      } on FileSystemException {
        // Another test file finished building the same header first.
      }
      return _SystemCToolchain._(null, arguments);
    } finally {
      if (building.existsSync()) {
        building.deleteSync(recursive: true);
      }
    }
  }

  factory _SystemCToolchain._probeMacOS(Directory building,
      {String? include, String? lib}) {
    final arguments = <String>[];
    if (include != null && lib != null) {
      arguments.addAll(['-I$include', '-L$lib']);
    } else {
      arguments.addAll(homebrewSystemCArguments());
    }
    final source = File('${building.path}/probe.cpp')
      ..writeAsStringSync('#include <systemc>\n'
          'int sc_main(int, char**) { return 0; }\n');
    final link = Process.runSync(_compiler, [
      _standard,
      ...arguments,
      source.path,
      '-lsystemc',
      '-o',
      '${building.path}/probe',
    ]);
    if (link.exitCode != 0) {
      return _SystemCToolchain._failed(link);
    }
    return _SystemCToolchain._(null, arguments);
  }

  _SystemCToolchain._failed(ProcessResult result)
      : this._(
            'SystemC compile/link probe failed:\n${result.stderr}', const []);
}
