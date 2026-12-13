// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// behavioral_model.dart
// Behavioral memory model port and state definitions.
//
// 2026 October 16
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/src/memory/contracts/legacy_names.dart';

/// Representation of signals at a behavioral SystemC boundary.
enum SystemCModelPortType {
  /// sc_logic/sc_lv ports retain X and Z.
  fourState,

  /// bool/sc_uint/sc_biguint ports match two-state generated hierarchies.
  twoState,
}

/// Explicit treatment of unknown outputs at a two-state boundary.
enum SystemCUnknownOutputPolicy {
  /// Report an error whenever an output contains unknown bits.
  error,

  /// Drive zero for unknown outputs until reset, then report errors.
  zeroUntilReset,
}

/// Execution-boundary choices, independent of storage and memory family.
final class SystemCModelOptions {
  /// Types used for external ports; internal state remains four-state.
  final SystemCModelPortType portType;

  /// Unknown-output treatment when using two-state ports.
  final SystemCUnknownOutputPolicy unknownOutputs;

  /// Creates a behavioral SystemC export policy.
  const SystemCModelOptions({
    this.portType = SystemCModelPortType.fourState,
    this.unknownOutputs = SystemCUnknownOutputPolicy.error,
  });
}

/// Simulator-independent elaborated metadata for a behavioral component.
///
/// Implementations must freeze configuration and must not capture Logic
/// objects, simulator subscriptions, live state, or executable field callbacks.
abstract interface class ComponentModelDescription {
  /// Family identifier, such as `csr`; this does not select physical storage.
  String get kind;

  /// External input names and widths.
  Map<String, int> get inputPorts;

  /// External output names and widths.
  Map<String, int> get outputPorts;
}

/// Former name of [ComponentModelDescription].
@Deprecated('Use ComponentModelDescription instead.')
typedef BehavioralModelDescription = ComponentModelDescription;

/// A portable behavioral implementation, not a synthesized RTL graph.
abstract interface class ComponentModel {
  /// Immutable configuration shared by execution backends.
  ComponentModelDescription get description;

  /// Emits a standalone SystemC definition using [className].
  String generateSystemC({
    required String className,
    SystemCModelOptions options = const SystemCModelOptions(),
  });
}

/// Former name of [ComponentModel].
@Deprecated('Use ComponentModel instead.')
typedef BehavioralModel = ComponentModel;

/// Optional standalone SystemVerilog simulation model.
///
/// This capability is independent of SystemC export and of synthesizable RTL.
// ignore: one_member_abstracts
abstract interface class ComponentModelVerilog {
  /// Emits a behavioral definition with the requested module name.
  String generateModelSystemVerilog({required String moduleName});
}

/// Emits [model]'s behavioral Verilog as module definition [definitionType].
///
/// Models use this from `definitionVerilog`, so an enclosing generated design
/// simulates the model in place of its RTL.
String modelVerilogDefinition(
    ComponentModelVerilog model, String definitionType) {
  // ROHD also requests definitions under placeholder names, which are not
  // valid module identifiers, so the header is renamed after generation.
  const placeholder = 'rohd_hcl_model_definition';
  return model
      .generateModelSystemVerilog(moduleName: placeholder)
      .replaceFirst('module $placeholder', 'module $definitionType');
}

/// Optional provider for a Verilog model independent of SystemC support.
abstract interface class ComponentModelVerilogProvider {
  /// The selected Verilog model, or null if unavailable.
  ComponentModelVerilog? get componentModelVerilog;
}

/// Optional capability for modules with a portable behavioral implementation.
///
/// RTL instances return null. Existing memory base classes need not implement
/// this interface, and unsupported custom modules are not silently substituted.
abstract interface class ComponentModelProvider {
  /// The selected portable model, or null when this is an RTL implementation.
  ComponentModel? get componentModel;
}

/// Legacy provider contract, retained for existing implementations.
@Deprecated('Implement ComponentModelProvider instead.')
abstract interface class BehavioralModelProvider {
  /// The selected portable model, or null when unavailable.
  ComponentModel? get behavioralModel;
}

/// Finds a portable model from either the current or legacy provider contract.
ComponentModel? componentModelOf(Object candidate) {
  if (candidate is ComponentModelProvider) {
    return candidate.componentModel;
  }
  // Preserve compatibility with released model providers.
  // ignore: deprecated_member_use_from_same_package
  if (candidate is BehavioralModelProvider) {
    return candidate.behavioralModel;
  }
  return null;
}

/// Generic discovery callback for external exporters, without family checks.
///
/// Null means the object has no selected portable model. Errors from a
/// supported model propagate; unsupported exports never fall back silently.
String? generateModelSystemC(
  Object candidate,
  String className, {
  SystemCModelOptions options = const SystemCModelOptions(),
}) =>
    componentModelOf(candidate)
        ?.generateSystemC(className: className, options: options);

/// Former name of [generateModelSystemC].
@Deprecated('Use generateModelSystemC instead.')
String? generateBehavioralSystemC(
  Object candidate,
  String className, {
  SystemCModelOptions options = const SystemCModelOptions(),
}) =>
    generateModelSystemC(candidate, className, options: options);

/// Discovers an explicitly supported behavioral SystemVerilog implementation.
///
/// Null means no Verilog model is advertised; errors from an advertised
/// implementation propagate to the caller.
String? generateModelSystemVerilog(Object candidate, String moduleName) {
  if (candidate is ComponentModelVerilog) {
    return candidate.generateModelSystemVerilog(moduleName: moduleName);
  }
  if (candidate is ComponentModelVerilogProvider) {
    final model = candidate.componentModelVerilog;
    if (model != null) {
      return model.generateModelSystemVerilog(moduleName: moduleName);
    }
  }
  final Object? model = componentModelOf(candidate);
  return model is ComponentModelVerilog
      ? model.generateModelSystemVerilog(moduleName: moduleName)
      : null;
}

/// Addressed data-port geometry, without imposing latency or access rules.
final class MemoryPortGeometry {
  /// Width of a logical address; address units are defined by the family.
  final int addrWidth;

  /// Former name of [addrWidth].
  @Deprecated('Use addrWidth instead.')
  int get addressWidth => addrWidth;

  /// Width of the transferred data.
  final int dataWidth;

  /// Creates validated port geometry.
  ///
  /// `addressWidth` is the deprecated former name of [addrWidth].
  MemoryPortGeometry({
    required this.dataWidth,
    int? addrWidth,
    @Deprecated('Use addrWidth instead.') int? addressWidth,
  }) : addrWidth = resolveAddrWidth(addrWidth, addressWidth) {
    if (this.addrWidth <= 0 || dataWidth <= 0) {
      throw ArgumentError('Address and data widths must be positive.');
    }
  }
}
