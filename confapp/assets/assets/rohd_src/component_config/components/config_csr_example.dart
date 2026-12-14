// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// config_csr_example.dart
// Configurator for the CSR example.
//
// 2026 November 4
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Boundary of the example CSR module.
enum CsrExampleBoundary {
  /// A register block.
  block,

  /// A top containing the register block.
  top,
}

/// Settings for one register in the CSR example.
class CsrExampleRegisterKnob extends GroupOfKnobs {
  /// The register name.
  final StringConfigKnob nameKnob;

  /// The register address relative to the block.
  final IntConfigKnob addressKnob;

  /// Optional register width; otherwise the frontdoor width is used.
  final IntOptionalConfigKnob widthKnob;

  /// Frontdoor write access rule.
  final ChoiceConfigKnob<CsrAccess> accessKnob =
      ChoiceConfigKnob(CsrAccess.values, value: CsrAccess.readWrite);

  /// Initial value on reset.
  final IntConfigKnob resetValueKnob;

  /// Whether frontdoor reads are enabled.
  final ToggleConfigKnob frontdoorReadKnob = ToggleConfigKnob(value: true);

  /// Whether frontdoor writes are enabled.
  final ToggleConfigKnob frontdoorWriteKnob = ToggleConfigKnob(value: true);

  /// Whether hardware can read the register.
  final ToggleConfigKnob backdoorReadKnob = ToggleConfigKnob(value: true);

  /// Whether hardware can write the register.
  final ToggleConfigKnob backdoorWriteKnob = ToggleConfigKnob(value: false);

  /// Creates the default register settings for [index].
  CsrExampleRegisterKnob(int index, {IntConfigKnob? frontdoorWidth})
      : nameKnob = StringConfigKnob(value: 'reg$index'),
        addressKnob = NonNegativeIntConfigKnob(value: index),
        widthKnob = IntOptionalConfigKnob(
            value: null, minValue: 1, inheritedKnob: frontdoorWidth),
        resetValueKnob = NonNegativeIntConfigKnob(value: index == 1 ? 1 : 0),
        super({}, name: 'Register');

  @override
  Map<String, ConfigKnob<dynamic>> get subKnobs => {
        'Name': nameKnob,
        'Address': addressKnob,
        'Width': widthKnob,
        'Access': accessKnob,
        'Reset Value': resetValueKnob,
        'Frontdoor Read': frontdoorReadKnob,
        'Frontdoor Write': frontdoorWriteKnob,
        'Backdoor Read': backdoorReadKnob,
        'Backdoor Write': backdoorWriteKnob,
      };
}

/// Configures a CSR block or top with individually configurable registers.
class CsrExampleConfigurator extends Configurator
    implements ConfiguratorDocumentation {
  /// Whether to generate the block or its enclosing top.
  final ChoiceConfigKnob<CsrExampleBoundary> boundaryKnob = ChoiceConfigKnob(
    CsrExampleBoundary.values,
    value: CsrExampleBoundary.top,
    choiceLabels: const {
      CsrExampleBoundary.block: 'Block',
      CsrExampleBoundary.top: 'Top',
    },
  );

  /// Width of the frontdoor data ports and default register width.
  final IntConfigKnob widthKnob = PositiveIntConfigKnob(value: 8);

  /// Whether registers use an asynchronous reset.
  final ToggleConfigKnob asyncResetKnob = ToggleConfigKnob(value: false);

  /// Registers in the example block.
  late final ListOfKnobsKnob registersKnob = ListOfKnobsKnob(
    count: 2,
    minCount: 1,
    name: 'Registers',
    generateKnob: (index) =>
        CsrExampleRegisterKnob(index, frontdoorWidth: widthKnob),
  );

  @override
  ComponentCategory get category => ComponentCategory.memory;
  @override
  String get subcategory => 'csr';
  @override
  String get name => 'CSR Example';
  @override
  String get documentationPath => 'components/csr.md#csr-configurator';
  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Boundary': boundaryKnob,
        'Register Width': widthKnob,
        'Asynchronous Reset': asyncResetKnob,
        'Registers': registersKnob,
      };

  @override
  Module createModule() {
    final registers = [
      for (final knob in registersKnob.knobs)
        _registerConfig(knob as CsrExampleRegisterKnob),
    ];
    final block = CsrBlockConfig(
      name: 'control',
      baseAddr: 0,
      registers: registers,
    );
    final clk = Logic(name: 'clk');
    final reset = Logic(name: 'reset');
    final read = DataPortInterface(widthKnob.value, block.minAddrBits());
    final write = DataPortInterface(widthKnob.value, block.minAddrBits());
    return switch (boundaryKnob.value) {
      CsrExampleBoundary.block => CsrBlock(
          config: block,
          clk: clk,
          reset: reset,
          frontRead: read,
          frontWrite: write,
          asyncReset: asyncResetKnob.value,
        ),
      CsrExampleBoundary.top => CsrTop(
          config: CsrTopConfig(
            name: 'example',
            blockSize: block.minBlockSize().toInt(),
            blocks: [block],
            asyncReset: asyncResetKnob.value,
          ),
          clk: clk,
          reset: reset,
          frontRead: read,
          frontWrite: write,
          implementationConfiguration: const CsrImplementationConfiguration(),
        ),
    };
  }

  CsrInstanceConfig _registerConfig(CsrExampleRegisterKnob knob) {
    final width = knob.widthKnob.effectiveValue ?? widthKnob.value;
    if (width < 1 || width > widthKnob.value) {
      throw CsrValidationException(
          'Register ${knob.nameKnob.value} width must be between 1 and '
          'the frontdoor width ${widthKnob.value}.');
    }
    return CsrInstanceConfig(
      arch: CsrConfig(
        name: knob.nameKnob.value,
        access: knob.accessKnob.value,
        fields: const [],
        isFrontdoorReadable: knob.frontdoorReadKnob.value,
        isFrontdoorWritable: knob.frontdoorWriteKnob.value,
        isBackdoorReadable: knob.backdoorReadKnob.value,
        isBackdoorWritable: knob.backdoorWriteKnob.value,
      ),
      addr: knob.addressKnob.value,
      width: width,
      resetValue: knob.resetValueKnob.value,
    );
  }
}
