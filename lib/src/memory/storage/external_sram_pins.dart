// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// external_sram_pins.dart
// Named Verilog pin binding for native synchronous SRAMs.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

/// A Verilog control or mask pin and its active polarity.
class SramControlPin {
  /// Exact name in the macro definition.
  final String name;

  /// Whether to invert the logical active-high control.
  final bool activeLow;

  /// Describes a macro input.
  const SramControlPin(this.name, {this.activeLow = false});

  /// Drives the pin from a logical active-high [signal].
  Logic drive(Logic signal) => activeLow ? ~signal : signal;
}

/// Internal named-port instance shared by the SRAM adapters.
class NamedExternalSram extends ExternalSystemVerilogModule {
  /// Connects exact macro input and output pin names.
  NamedExternalSram({
    required super.definitionName,
    required super.parameters,
    required super.name,
    required Map<String, Logic> signals,
    required Map<String, Logic> results,
  }) {
    for (final entry in signals.entries) {
      addInput(entry.key, entry.value, width: entry.value.width);
    }
    for (final entry in results.entries) {
      entry.value <= addOutput(entry.key, width: entry.value.width);
    }
  }

  /// Checks the descriptor before names are collected into maps.
  static void validatePins(String definitionName, Iterable<String> pins,
      Map<String, LogicValue> tieOffs) {
    final names = [...pins, ...tieOffs.keys];
    for (final name in [definitionName, ...names]) {
      Naming.validatedName(name, reserveName: true);
    }
    if (names.toSet().length != names.length ||
        tieOffs.values.any((value) => value.width < 1)) {
      throw ArgumentError('SRAM pin names must be unique '
          'and tie-offs must have positive width.');
    }
  }
}
