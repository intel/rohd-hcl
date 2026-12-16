// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// simcompare.dart
// Temporary SimCompare bridge for older ROHD releases.
//
// 2026 December 14
// Author: Desmond A. Kirkpatrick and Copilot

import 'package:rohd/rohd.dart';
// ROHD exposes its test APIs through its implementation library.
// ignore: implementation_imports
import 'package:rohd/src/utilities/simcompare.dart' as rohd;
import 'package:rohd_hcl/src/test/icarus_test_utils.dart' as icarus;

/// Temporary VM-only bridge until ROHD provides equivalent Icarus support.
@Deprecated('Use ROHD SimCompare when it provides equivalent Icarus support.')
abstract class SimCompare {
  /// Runs a ROHD functional simulation.
  static const checkFunctionalVector = rohd.SimCompare.checkFunctionalVector;

  /// Runs a SystemC vector comparison.
  static const checkSystemCVector = rohd.SimCompare.checkSystemCVector;

  /// Runs a Verilator vector comparison.
  static const checkVerilatorVector = rohd.SimCompare.checkVerilatorVector;

  /// Whether Icarus is available without marking the current test skipped.
  static bool get isIcarusAvailable => icarus.isIcarusAvailable;

  /// Whether Icarus can run in the current test.
  static bool canRunIcarus({bool buildOnly = false}) =>
      icarus.canRunIcarus(buildOnly: buildOnly);

  /// Checks vectors with Icarus when the optional tool is available.
  static void checkIverilogVector(
    Module module,
    List<rohd.Vector> vectors, {
    String? moduleName,
    bool dontDeleteTmpFiles = false,
    bool dumpWaves = false,
    List<String> iverilogExtraArgs = const [],
    bool allowWarnings = false,
    bool maskKnownWarnings = true,
    bool enableChecking = true,
    bool buildOnly = false,
    SystemVerilogSynthesizerConfiguration? synthesizerConfiguration,
  }) =>
      icarus.checkIverilogVector(module, vectors,
          moduleName: moduleName,
          dontDeleteTmpFiles: dontDeleteTmpFiles,
          dumpWaves: dumpWaves,
          iverilogExtraArgs: iverilogExtraArgs,
          allowWarnings: allowWarnings,
          maskKnownWarnings: maskKnownWarnings,
          enableChecking: enableChecking,
          buildOnly: buildOnly,
          synthesizerConfiguration: synthesizerConfiguration);
}
