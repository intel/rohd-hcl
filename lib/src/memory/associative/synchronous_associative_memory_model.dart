// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synchronous_associative_memory_model.dart
// Fixed-latency associative memory backed by the generic software model.
//
// 2026 November 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/memory/associative/associative_memory.dart';
import 'package:rohd_hcl/src/memory/associative/associative_memory_contract.dart';
import 'package:rohd_hcl/src/memory/associative/associative_model.dart';
import 'package:rohd_hcl/src/memory/associative/associative_model_verilog.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';

/// Legacy name for [SynchronousAssociativeMemoryModel].
@Deprecated('Use SynchronousAssociativeMemoryModel instead.')
typedef BehavioralSynchronousAssociativeMemory<KeyType extends Logic> =
    SynchronousAssociativeMemoryModel<KeyType>;

/// A simulation-only, positive-latency associative memory.
///
/// Each rising clock edge steps an [AssociativeModel] with the sampled
/// update and lookup requests. A contract lookup latency of `L` counts the
/// sampling edge, so the model is configured with latency `L - 1`. A lookup
/// port's `valid` is high on the cycle its result completes; `hit`, `index`,
/// and the match vector hold the most recent completed result. Reset
/// invalidates all entries and cancels in-flight requests. Unknown clocks,
/// resets, enables, and update indices are errors, as in the model's SystemC
/// and Verilog exports.
///
/// Use [synchronousAssociativeMemoryModelFunctor] to bind it through an
/// associative-memory contract. Zero-latency behavioral storage is
/// `ParallelAssociativeMemoryModel`.
/// {@category Memory}
class SynchronousAssociativeMemoryModel<KeyType extends Logic>
    extends SynchronousAssociativeMemory<KeyType>
    with SystemVerilog
    implements
        BehavioralModel,
        BehavioralModelProvider,
        BehavioralSystemVerilogModelProvider {
  /// The generic model holding entries and in-flight requests.
  late final AssociativeModel model;

  /// Describes this module's external ports; the generic model's own port
  /// names are in `model.description`.
  @override
  late final BehavioralModelDescription description = _ModuleDescription(
    inputPorts: {for (final e in inputs.entries) e.key: e.value.width},
    outputPorts: {for (final e in outputs.entries) e.key: e.value.width},
  );

  @override
  BehavioralModel get behavioralModel => this;

  @override
  BehavioralSystemVerilogModel get behavioralSystemVerilogModel =>
      _ModuleVerilog(this);

  /// Creates a behavioral memory for a simulation-only synchronous contract.
  SynchronousAssociativeMemoryModel({
    required super.clk,
    required super.reset,
    required super.updates,
    required super.lookups,
    required super.entryCount,
    required super.contract,
    super.name = 'behavioral_synchronous_associative_memory',
  }) : super(
          definitionName: 'BehavioralSynchronousAssociativeMemory'
              '_U${updates.length}_Q${lookups.length}_E$entryCount'
              '_K${lookups.first.keyWidth}_L${contract.lookupLatency}'
              '_W${contract.updateLatency}_${contract.matchSelection.name}'
              '_${contract.duplicateKeyPolicy.name}'
              '_${contract.lookupUpdatePolicy.name}'
              '_${contract.updateCollisionPolicy.name}'
              '_${contract.resultShape.name}_${contract.resetBehavior.name}'
              '_${contract.resetTiming.name}',
        ) {
    if (contract.implementationKind !=
        AssociativeMemoryImplementationKind.simulationOnly) {
      throw ArgumentError('SynchronousAssociativeMemoryModel requires a '
          'simulation-only contract.');
    }
    model = AssociativeModel(AssociativeMemoryRequest(
      keyWidth: keyWidth,
      indexWidth: indexWidth,
      entryCount: entryCount,
      updatePortCount: numUpdates,
      lookupPortCount: numLookups,
      // The model counts edges after the sampling edge; the contract counts
      // the sampling edge itself.
      lookupLatency: contract.lookupLatency - 1,
      updateLatency: contract.updateLatency,
      duplicateKeyPolicy: contract.duplicateKeyPolicy,
      matchSelection: contract.matchSelection,
      resultShape: contract.resultShape,
      lookupUpdatePolicy: contract.lookupUpdatePolicy,
      updateCollisionPolicy: contract.updateCollisionPolicy,
      requiredResetBehavior: contract.resetBehavior,
      requiredResetTiming: contract.resetTiming,
    ));
    _buildModel();
  }

  List<SynchronousAssociativeLookupPortInterface> get _lookups =>
      localLookups.cast<SynchronousAssociativeLookupPortInterface>();

  void _clearOutputs() {
    for (final lookup in _lookups) {
      lookup.valid.put(0);
    }
  }

  void _reset() {
    if (contract.resetBehavior == AssociativeMemoryResetBehavior.none) {
      throw StateError('Reset behavior is not configured.');
    }
    model.reset();
    _clearOutputs();
  }

  void _buildModel() {
    for (final lookup in _lookups) {
      lookup.hit.put(0);
      lookup.index.put(0);
      lookup.matchVector?.put(0);
    }
    _clearOutputs();
    clk.changed.listen((event) {
      if (!LogicValue.isPosedge(event.previousValue, event.newValue,
          ignoreInvalid: true)) {
        return;
      }
      final resetValue = reset.previousValue!;
      if (!resetValue.isValid) {
        throw StateError('$name sampled an unknown reset.');
      }
      if (resetValue == LogicValue.one) {
        _reset();
        return;
      }
      final updates = <AssociativeModelUpdate?>[];
      for (final update in localUpdates) {
        final enable = update.en.previousValue!;
        if (!enable.isValid) {
          throw StateError('$name sampled an unknown update enable.');
        }
        if (enable == LogicValue.zero) {
          updates.add(null);
          continue;
        }
        final index = update.index.previousValue!;
        if (!index.isValid || index.toBigInt() >= BigInt.from(entryCount)) {
          throw StateError('$name sampled an invalid update index.');
        }
        updates.add(AssociativeModelUpdate(
            index: index.toInt(),
            key: update.key.previousValue!,
            valid: update.entryValid.previousValue!));
      }
      final lookups = <AssociativeModelLookup?>[];
      for (final lookup in _lookups) {
        final enable = lookup.en.previousValue!;
        if (!enable.isValid) {
          throw StateError('$name sampled an unknown lookup enable.');
        }
        lookups.add(enable == LogicValue.one
            ? AssociativeModelLookup(key: lookup.key.previousValue!)
            : null);
      }
      if (contract.updateCollisionPolicy ==
          AssociativeUpdateCollisionPolicy.disallow) {
        final indices = updates.nonNulls.map((update) => update.index);
        if (indices.toSet().length != indices.length) {
          throw StateError('$name sampled colliding updates.');
        }
      }
      final completed = model.step(lookups: lookups, updates: updates);
      for (final (port, lookup) in _lookups.indexed) {
        final result = completed[port];
        lookup.valid.put(result == null ? 0 : 1);
        if (result != null) {
          lookup.hit.put(result.hit);
          lookup.index.put(result.index);
          lookup.matchVector?.put(result.matchVector);
        }
      }
    });
    if (contract.resetTiming == AssociativeMemoryResetTiming.asynchronous) {
      reset.changed.listen((event) {
        if (!event.newValue.isValid) {
          throw StateError('$name observed an unknown reset.');
        }
        if (event.newValue == LogicValue.one) {
          _reset();
        }
      });
    }
  }

  /// Maps a generic model description port name to this module's port name.
  static String _portName(String port) {
    final match = RegExp(r'^(update|lookup)_(\d+)_(\w+)$').firstMatch(port);
    if (match == null) {
      return port;
    }
    final field = switch (match[3]!) {
      'valid' when match[1] == 'update' => 'entryValid',
      'matches' => 'matchVector',
      final other => other,
    };
    return '${match[1]}_${field}_${match[2]}';
  }

  Set<String> get _omittedOutputs => {
        for (final port in model.description.outputPorts.keys)
          if (!outputs.containsKey(_portName(port))) port,
      };

  /// Wraps the generic SystemC model with this module's port names.
  @override
  String generateSystemC({
    required String className,
    SystemCModelOptions options = const SystemCModelOptions(),
  }) {
    final coreName = '${className}__RohdHclAssociativeModel';
    final twoState = options.portType == SystemCModelPortType.twoState;
    bool scalar(String port) =>
        port == 'clk' ||
        port == 'reset' ||
        port.endsWith('_en') ||
        port.endsWith('_hit') ||
        port.endsWith('_valid');
    String type(String port, int width) => twoState
        ? width == 1
            ? 'bool'
            : width <= 64
                ? 'sc_dt::sc_uint<$width>'
                : 'sc_dt::sc_biguint<$width>'
        : scalar(port)
            ? 'sc_dt::sc_logic'
            : 'sc_dt::sc_lv<$width>';
    final omitted = _omittedOutputs;
    final source = StringBuffer()
      ..writeln(model.description
          .generateSystemC(className: coreName, options: options))
      ..writeln('SC_MODULE($className) {');
    for (final (ports, direction) in [
      (model.description.inputPorts, 'in'),
      (model.description.outputPorts, 'out')
    ]) {
      for (final port in ports.entries) {
        source.writeln(omitted.contains(port.key)
            ? '  sc_core::sc_signal<${type(port.key, port.value)}> '
                '${port.key}_unused{"${port.key}_unused"};'
            : '  sc_core::sc_$direction<${type(port.key, port.value)}> '
                '${_portName(port.key)}{"${_portName(port.key)}"};');
      }
    }
    source.writeln('  $coreName core{"core"};\n  SC_CTOR($className) {');
    for (final port in [
      ...model.description.inputPorts.keys,
      ...model.description.outputPorts.keys
    ]) {
      source.writeln(omitted.contains(port)
          ? '    core.$port(${port}_unused);'
          : '    core.$port(${_portName(port)});');
    }
    source.writeln('  }\n};');
    return source.toString();
  }

  @override
  String? definitionVerilog(String definitionType) {
    // ROHD also requests definitions under placeholder names, which are not
    // valid module identifiers, so the header is renamed after generation.
    const placeholder = 'rohd_hcl_associative_model_definition';
    return behavioralSystemVerilogModel
        .generateBehavioralSystemVerilog(moduleName: placeholder)
        .replaceFirst('module $placeholder', 'module $definitionType');
  }
}

class _ModuleDescription implements BehavioralModelDescription {
  @override
  String get kind => 'associative';

  @override
  final Map<String, int> inputPorts;

  @override
  final Map<String, int> outputPorts;

  _ModuleDescription({required this.inputPorts, required this.outputPorts});
}

class _ModuleVerilog implements BehavioralSystemVerilogModel {
  final SynchronousAssociativeMemoryModel<Logic> memory;

  _ModuleVerilog(this.memory);

  @override
  String generateBehavioralSystemVerilog({required String moduleName}) =>
      generateAssociativeModelVerilog(
          memory.model.description, moduleName,
          portName: SynchronousAssociativeMemoryModel._portName,
          omittedOutputs: memory._omittedOutputs);
}

/// Simulation-only, positive-latency associative storage over the generic
/// software model, with SystemC and Verilog exports.
const synchronousAssociativeMemoryModelFunctor = AssociativeMemoryFunctor(
  identity: 'behavioralSynchronous',
  capabilities: AssociativeMemoryCapabilities.immutable(
    minimumLookupLatency: 1,
    supportedDuplicateKeyPolicies: {
      AssociativeDuplicateKeyPolicy.disallow,
      AssociativeDuplicateKeyPolicy.allow
    },
    supportedMatchSelections: {
      AssociativeMatchSelection.lowestIndex,
      AssociativeMatchSelection.highestIndex
    },
    supportedResultShapes: {
      AssociativeResultShape.selectedIndex,
      AssociativeResultShape.matchVectorAndSelectedIndex
    },
    supportedLookupUpdatePolicies: {
      AssociativeLookupUpdatePolicy.lookupBeforeUpdate,
      AssociativeLookupUpdatePolicy.lookupAfterUpdate
    },
    supportedUpdateCollisionPolicies: {
      AssociativeUpdateCollisionPolicy.disallow,
      AssociativeUpdateCollisionPolicy.lowestPortWins,
      AssociativeUpdateCollisionPolicy.highestPortWins
    },
    resetBehavior: AssociativeMemoryResetBehavior.clearValidity,
    implementationKind: AssociativeMemoryImplementationKind.simulationOnly,
    sustainsOneLookupPerPortPerCycle: true,
  ),
  build: _buildBehavioralSynchronous,
);

/// Legacy name for [synchronousAssociativeMemoryModelFunctor].
@Deprecated('Use synchronousAssociativeMemoryModelFunctor instead.')
const behavioralSynchronousAssociativeMemoryFunctor =
    synchronousAssociativeMemoryModelFunctor;

AssociativeMemory _buildBehavioralSynchronous({
  required Logic clk,
  required Logic reset,
  required List<AssociativeUpdatePortInterface> updatePorts,
  required List<AssociativeLookupPortInterface> lookupPorts,
  required AssociativeMemoryRequest request,
  required AssociativeMemoryContract contract,
  required String name,
}) {
  if (lookupPorts
      .any((port) => port is! SynchronousAssociativeLookupPortInterface)) {
    throw ArgumentError('Positive-latency behavioral lookups require '
        'synchronous associative lookup ports.');
  }
  return SynchronousAssociativeMemoryModel(
    clk: clk,
    reset: reset,
    updates: updatePorts,
    lookups: lookupPorts.cast(),
    entryCount: request.entryCount,
    contract: contract,
    name: name,
  );
}
