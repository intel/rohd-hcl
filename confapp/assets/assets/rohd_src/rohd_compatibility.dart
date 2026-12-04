// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// rohd_compatibility.dart
// Compatibility helpers across supported ROHD releases.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

/// Compatibility helpers for ROHD releases predating module convenience APIs.
extension RohdModuleCompatibility on Module {
  /// Generates the complete netlist JSON for this module.
  ///
  /// This temporary convenience method can be removed once the minimum
  /// supported ROHD release provides `NetlistService`.
  String generateNetlist({
    NetlistSynthesizerConfiguration configuration =
        const NetlistSynthesizerConfiguration(),
  }) {
    if (!hasBuilt) {
      throw ModuleNotBuiltException(this);
    }

    final synthesizer = NetlistSynthesizer(configuration: configuration);
    final builder = SynthBuilder(this, synthesizer);
    return synthesizer.generateCombinedJson(builder, this);
  }

  /// Generates in-memory SystemVerilog for this module.
  ///
  /// Newer ROHD releases provide this as an instance method, which takes
  /// precedence over this extension.
  String dumpSystemVerilog() => (this as dynamic).generateSynth() as String;

  /// Attaches VCD waveform dumping to this module.
  WaveformService dumpWaves({String outputPath = 'waves.vcd'}) =>
      WaveformService.fromOutputPath(this, outputPath: outputPath);
}
