// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// scheduled_serializer_core.dart
// Typed protocol-neutral binding around ScheduledSerializerEngine.
//
// 2026 October 11
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/dataflow/serialization/scheduled_serialization_core_support.dart';
import 'package:rohd_hcl/src/dataflow/serialization/scheduled_serializer_engine.dart';
import 'package:rohd_hcl/src/flow_control/control/hardware_core_functor.dart';

/// Configured action semantics of a scheduled serializer core.
/// {@category Dataflow}
class ScheduledSerializerCoreCapabilities implements HardwareCoreCapabilities {
  /// Number of elements retained by one loaded frame.
  final int length;

  /// Whether a final advance may load a replacement frame on the same edge.
  final bool supportsFinalReplacement;

  /// Whether the final advance reports release of the previous input frame.
  final bool reportsFrameRelease;

  /// Creates serializer-core capability metadata.
  const ScheduledSerializerCoreCapabilities({
    required this.length,
    this.supportsFinalReplacement = true,
    this.reportsFrameRelease = true,
  });

  @override
  String get configurationIdentity => 'L$length'
      '_R${supportsFinalReplacement ? 1 : 0}'
      '_F${reportsFrameRelease ? 1 : 0}';
}

/// Action behavior required by a serializer-core client.
/// {@category Dataflow}
class ScheduledSerializerCoreRequirements {
  /// Require final-element advance and replacement to share an edge.
  final bool finalReplacement;

  /// Require a final advance to expose an input-frame release event.
  final bool frameRelease;

  /// Creates serializer-core action requirements.
  const ScheduledSerializerCoreRequirements({
    this.finalReplacement = false,
    this.frameRelease = false,
  });

  void _validate(ScheduledSerializerCoreCapabilities capabilities) {
    if (finalReplacement && !capabilities.supportsFinalReplacement) {
      throw ArgumentError(
        'The scheduled serializer core does not support final replacement.',
      );
    }
    if (frameRelease && !capabilities.reportsFrameRelease) {
      throw ArgumentError(
        'The scheduled serializer core does not report frame release.',
      );
    }
  }
}

/// Typed serializer-core construction actions and payload.
/// {@category Dataflow}
class ScheduledSerializerCoreRequest<LogicType extends Logic> {
  /// Core clock.
  final Logic clk;

  /// Synchronous reset.
  final Logic reset;

  /// One-dimensional frame sampled by `load`.
  final TypedLogicArray<LogicType, LogicValue> loadData;

  /// Frame-admission action.
  final Logic load;

  /// Current-element consumption action.
  final Logic advance;

  /// Partial-frame discard action.
  final Logic clear;

  /// Required core action behavior.
  final ScheduledSerializerCoreRequirements requirements;

  /// Creates a typed serializer-core request.
  const ScheduledSerializerCoreRequest({
    required this.clk,
    required this.reset,
    required this.loadData,
    required this.load,
    required this.advance,
    required this.clear,
    this.requirements = const ScheduledSerializerCoreRequirements(),
  });
}

/// Protocol-neutral one-dimensional scheduled serializer core.
///
/// `load` is accepted only while `canLoad` is high. `advance` consumes the
/// currently selected element. `frameReleased` identifies the final accepted
/// advance, including one that loads a replacement frame on the same edge.
/// {@category Dataflow}
class ScheduledSerializerCore<LogicType extends Logic> extends Module {
  /// Number of elements in a loaded frame.
  final int length;

  /// Current serialized element.
  late final LogicType data;

  /// Current element index.
  Logic get index => output('index');

  /// Whether a loaded frame is active.
  Logic get active => output('active');

  /// Whether `data` is the final element of the active frame.
  Logic get last => output('last');

  /// Whether a `load` action is legal in the current cycle.
  Logic get canLoad => output('canLoad');

  /// A `load` action actually admitted by the core.
  Logic get loadAccepted => output('loadAccepted');

  /// A final `advance` that releases the previous input frame.
  Logic get frameReleased => output('frameReleased');

  /// Creates a protocol-neutral serializer core.
  ScheduledSerializerCore({
    required Logic clk,
    required Logic reset,
    required TypedLogicArray<LogicType, LogicValue> loadData,
    required Logic load,
    required Logic advance,
    required Logic clear,
    String name = 'scheduled_serializer_core',
    String? definitionName,
  })  : length = _serializerCoreLength(loadData),
        super(
          definitionName: definitionName ??
              'ScheduledSerializerCore_L${_serializerCoreLength(loadData)}_'
                  'P${serializationPayloadShapeIdentity(loadData)}',
          name: name,
        ) {
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localLoadData = addTypedInput<TypedLogicArray<LogicType, LogicValue>>(
      'loadData',
      loadData,
    );
    final localLoad = addInput('load', load);
    final localAdvance = addInput('advance', advance);
    final localClear = addInput('clear', clear);

    final loadAccepted = Logic(name: '${name}_load_accepted');
    final advanceAccepted = Logic(name: '${name}_advance_accepted');
    final engine = ScheduledSerializerEngine<LogicType>(
      clk: localClk,
      reset: localReset,
      loadData: localLoadData,
      load: loadAccepted,
      advance: advanceAccepted,
      clear: localClear,
      definitionName: '${this.definitionName}_engine',
      name: '${name}_engine',
    );

    advanceAccepted <= localAdvance & engine.active & ~localClear;
    addOutput('frameReleased') <= advanceAccepted & engine.last;
    addOutput('canLoad') <= ~localClear & (~engine.active | frameReleased);
    loadAccepted <= localLoad & canLoad;

    LogicType dataClone({String? name}) =>
        localLoadData.arrayElements.first.cloneTyped(name: name);
    data = addTypedOutput<LogicType>('data', dataClone)..gets(engine.data);
    addOutput('index', width: engine.index.width) <= engine.index;
    addOutput('active') <= engine.active;
    addOutput('last') <= engine.last;
    addOutput('loadAccepted') <= loadAccepted;
  }
}

/// Output-only binding for a constructed serializer core.
/// {@category Dataflow}
class ScheduledSerializerCoreBinding<LogicType extends Logic>
    implements HardwareCoreBinding {
  @override
  final ScheduledSerializerCore<LogicType> module;

  /// Validated capabilities of [module].
  final ScheduledSerializerCoreCapabilities capabilities;

  /// Creates an output-only serializer-core binding.
  const ScheduledSerializerCoreBinding(this.module, this.capabilities);

  /// Current serialized element.
  LogicType get data => module.data;

  /// Current element index.
  Logic get index => module.index;

  /// Whether a frame is active.
  Logic get active => module.active;

  /// Whether the current element is final.
  Logic get last => module.last;

  /// Whether an input frame can be loaded this cycle.
  Logic get canLoad => module.canLoad;

  /// A load action admitted by the core.
  Logic get loadAccepted => module.loadAccepted;

  /// The final advance that releases an input frame.
  Logic get frameReleased => module.frameReleased;
}

/// Constructs typed protocol-neutral scheduled serializer cores.
/// {@category Dataflow}
class ScheduledSerializerCoreFunctor<LogicType extends Logic>
    extends HardwareCoreFunctor<ScheduledSerializerCoreRequest<LogicType>,
        ScheduledSerializerCoreBinding<LogicType>> {
  @override
  final ScheduledSerializerCoreCapabilities capabilities;

  /// Creates a serializer-core functor for [length]-element frames.
  ScheduledSerializerCoreFunctor({required int length})
      : capabilities = ScheduledSerializerCoreCapabilities(length: length) {
    if (length < 1) {
      throw ArgumentError.value(length, 'length', 'Must be at least one.');
    }
  }

  @override
  String get identity => 'scheduled_serializer_core';

  @override
  ScheduledSerializerCoreBinding<LogicType> construct(
    ScheduledSerializerCoreRequest<LogicType> request, {
    required String name,
  }) {
    for (final control in {
      'clk': request.clk,
      'reset': request.reset,
      'load': request.load,
      'advance': request.advance,
      'clear': request.clear,
    }.entries) {
      if (control.value.width != 1) {
        throw ArgumentError.value(
          control.value,
          control.key,
          'Serializer-core controls must be one bit.',
        );
      }
    }
    final requestLength = _serializerCoreLength(request.loadData);
    if (requestLength != capabilities.length) {
      throw ArgumentError.value(
        requestLength,
        'request.loadData',
        'Must have ${capabilities.length} elements.',
      );
    }
    request.requirements._validate(capabilities);
    final payloadIdentity = serializationPayloadShapeIdentity(request.loadData);
    final core = ScheduledSerializerCore<LogicType>(
      clk: request.clk,
      reset: request.reset,
      loadData: request.loadData,
      load: request.load,
      advance: request.advance,
      clear: request.clear,
      definitionName: 'ScheduledSerializerCore_${definitionIdentity}_'
          '${capabilities.configurationIdentity}_P$payloadIdentity',
      name: name,
    );
    return ScheduledSerializerCoreBinding<LogicType>(core, capabilities);
  }
}

int _serializerCoreLength<LogicType extends Logic, TValue>(
  TypedLogicArray<LogicType, TValue> frame,
) {
  if (frame.dimensions.length != 1 || frame.dimensions.single < 1) {
    throw ArgumentError.value(
      frame.dimensions,
      'loadData.dimensions',
      'Must be a one-dimensional array with a positive length.',
    );
  }
  return frame.dimensions.single;
}
