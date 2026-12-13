// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// behavioral_systemc_hierarchy.dart
// Explicit behavioral-model substitution in SystemC hierarchies.
//
// 2026 November 7
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';

/// Selects a module whose portable implementation should replace its RTL.
typedef ModelSystemCSelector = bool Function(Module module);

/// Former name of [ModelSystemCSelector].
@Deprecated('Use ModelSystemCSelector instead.')
typedef BehavioralSystemCSelector = ModelSystemCSelector;

/// Generates a two-state SystemC hierarchy with explicit behavioral leaves.
///
/// Every selected module must expose a portable model with exactly matching
/// input and output names and widths. Unselected modules use ROHD's normal
/// SystemC synthesizer and its normal unsupported-module checks.
ModelSystemCHierarchy generateModelSystemCHierarchy(
  Module top, {
  required ModelSystemCSelector select,
  SystemCUnknownOutputPolicy unknownOutputs = SystemCUnknownOutputPolicy.error,
}) {
  final synthesizer = _BehavioralSystemCSynthesizer(select, unknownOutputs);
  final builder = SynthBuilder(top, synthesizer);
  final topClassName = builder.instanceTypeOf(top);
  if (topClassName == null) {
    throw UnsupportedError('Top module ${top.uniqueInstanceName} does not '
        'produce a SystemC definition.');
  }
  return ModelSystemCHierarchy._(
    topClassName,
    '#include <systemc.h>\n'
    '${builder.getSynthFileContents().map((file) => file.contents).join('\n')}',
  );
}

/// Former name of [generateModelSystemCHierarchy].
@Deprecated('Use generateModelSystemCHierarchy instead.')
ModelSystemCHierarchy generateBehavioralSystemCHierarchy(
  Module top, {
  required ModelSystemCSelector select,
  SystemCUnknownOutputPolicy unknownOutputs = SystemCUnknownOutputPolicy.error,
}) =>
    generateModelSystemCHierarchy(top,
        select: select, unknownOutputs: unknownOutputs);

/// Generated SystemC source and the actual class name of its top module.
final class ModelSystemCHierarchy {
  /// Uniquified top-level SystemC class name.
  final String topClassName;

  /// Definitions in dependency order, suitable for inclusion in a testbench.
  final String source;

  const ModelSystemCHierarchy._(this.topClassName, this.source);
}

/// Former name of [ModelSystemCHierarchy].
@Deprecated('Use ModelSystemCHierarchy instead.')
typedef BehavioralSystemCHierarchy = ModelSystemCHierarchy;

class _BehavioralSystemCSynthesizer extends SystemCSynthesizer {
  final ModelSystemCSelector select;
  final SystemCUnknownOutputPolicy unknownOutputs;
  final Map<Module, bool> _selections = {};
  final Map<Module, ComponentModel> _selected = {};

  _BehavioralSystemCSynthesizer(this.select, this.unknownOutputs);

  ComponentModel? _model(Module module) {
    if (!_selections.putIfAbsent(module, () => select(module))) {
      return null;
    }
    return _selected.putIfAbsent(module, () {
      final model = componentModelOf(module);
      if (model == null) {
        throw UnsupportedError('Selected module ${module.uniqueInstanceName} '
            'does not provide a behavioral SystemC model.');
      }
      bool matches(Map<String, int> expected, Map<String, Logic> actual) =>
          expected.length == actual.length &&
          expected.entries.every((entry) =>
              actual[entry.key] != null &&
              actual[entry.key]!.width == entry.value);
      if (module.inOuts.isNotEmpty ||
          !matches(model.description.inputPorts, module.inputs) ||
          !matches(model.description.outputPorts, module.outputs)) {
        throw StateError('Behavioral SystemC ports do not match '
            '${module.uniqueInstanceName}.');
      }
      return model;
    });
  }

  @override
  bool generatesDefinition(Module module) {
    for (var parent = module.parent; parent != null; parent = parent.parent) {
      if (_model(parent) != null) {
        return false;
      }
    }
    return _model(module) != null || super.generatesDefinition(module);
  }

  @override
  SynthesisResult synthesize(
      Module module, String Function(Module) getInstanceTypeOfModule) {
    final model = _model(module);
    if (model == null) {
      return super.synthesize(module, getInstanceTypeOfModule);
    }
    return _BehavioralSystemCResult(
        module,
        getInstanceTypeOfModule,
        model,
        SystemCModelOptions(
            portType: SystemCModelPortType.twoState,
            unknownOutputs: unknownOutputs));
  }
}

class _BehavioralSystemCResult extends SynthesisResult {
  final ComponentModel model;
  final SystemCModelOptions options;
  late final String _identity =
      model.generateSystemC(className: 'ComponentModel', options: options);

  _BehavioralSystemCResult(
      super.module, super.getInstanceTypeOfModule, this.model, this.options);

  @override
  bool matchesImplementation(SynthesisResult other) =>
      other is _BehavioralSystemCResult && other._identity == _identity;

  @override
  int get matchHashCode => _identity.hashCode;

  @override
  List<SynthFileContents> toSynthFileContents() => [
        SynthFileContents(
          name: instanceTypeName,
          description: 'Behavioral SystemC module for $instanceTypeName',
          contents: model.generateSystemC(
              className: instanceTypeName, options: options),
        )
      ];
}
