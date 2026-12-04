// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// scheduled_deserializer_core.dart
// Typed protocol-neutral binding around ScheduledDeserializerEngine.
//
// 2026 October 11
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/dataflow/serialization/scheduled_deserializer_engine.dart';
import 'package:rohd_hcl/src/dataflow/serialization/scheduled_serialization_core_support.dart';
import 'package:rohd_hcl/src/flow_control/control/hardware_core_functor.dart';

/// Configured action semantics of a scheduled deserializer core.
/// {@category Dataflow}
class ScheduledDeserializerCoreCapabilities
    implements HardwareCoreCapabilities {
  /// Number of elements in each completed frame.
  final int length;

  /// Number of outer output-frame dimensions synthesized as unpacked.
  final int outputNumUnpackedDimensions;

  /// Whether complete frames are retained until an explicit `release`.
  final bool retainsCompletedFrame;

  /// Whether release and a replacement final write may share an edge.
  final bool supportsFrameReplacement;

  /// Whether an asserted input last may complete a short frame.
  final bool supportsEarlyLast;

  /// Creates deserializer-core capability metadata.
  const ScheduledDeserializerCoreCapabilities({
    required this.length,
    this.outputNumUnpackedDimensions = 0,
    this.retainsCompletedFrame = true,
    this.supportsFrameReplacement = true,
    this.supportsEarlyLast = true,
  });

  @override
  String get configurationIdentity => 'L$length'
      '_U$outputNumUnpackedDimensions'
      '_R${retainsCompletedFrame ? 1 : 0}'
      '_X${supportsFrameReplacement ? 1 : 0}'
      '_E${supportsEarlyLast ? 1 : 0}';
}

/// Action behavior required by a deserializer-core client.
/// {@category Dataflow}
class ScheduledDeserializerCoreRequirements {
  /// Require a complete frame to remain stable until released.
  final bool retainedCompleteFrame;

  /// Require direct complete-frame release and replacement.
  final bool frameReplacement;

  /// Require early completion from the input last action.
  final bool earlyLast;

  /// Creates deserializer-core action requirements.
  const ScheduledDeserializerCoreRequirements({
    this.retainedCompleteFrame = true,
    this.frameReplacement = false,
    this.earlyLast = false,
  });

  void _validate(ScheduledDeserializerCoreCapabilities capabilities) {
    if (retainedCompleteFrame && !capabilities.retainsCompletedFrame) {
      throw ArgumentError(
        'The scheduled deserializer core does not retain complete frames.',
      );
    }
    if (frameReplacement && !capabilities.supportsFrameReplacement) {
      throw ArgumentError(
        'The scheduled deserializer core does not support frame replacement.',
      );
    }
    if (earlyLast && !capabilities.supportsEarlyLast) {
      throw ArgumentError(
        'The scheduled deserializer core does not support early last.',
      );
    }
  }
}

/// Typed deserializer-core construction actions and payload.
/// {@category Dataflow}
class ScheduledDeserializerCoreRequest<LogicType extends Logic> {
  /// Core clock.
  final Logic clk;

  /// Synchronous reset.
  final Logic reset;

  /// Element sampled by `write`.
  final LogicType element;

  /// Element-admission action.
  final Logic write;

  /// Optional early-completion action sampled with `write`.
  final Logic last;

  /// Partial-frame discard action.
  final Logic clear;

  /// Completed-frame consumption action.
  final Logic release;

  /// Required core action behavior.
  final ScheduledDeserializerCoreRequirements requirements;

  /// Creates a typed deserializer-core request.
  const ScheduledDeserializerCoreRequest({
    required this.clk,
    required this.reset,
    required this.element,
    required this.write,
    required this.last,
    required this.clear,
    required this.release,
    this.requirements = const ScheduledDeserializerCoreRequirements(),
  });
}

/// Protocol-neutral collector with a retained completed-frame surface.
///
/// `write` is admitted only while `canWrite` is high. A completed `data`
/// frame is stable while `outputOccupied` is high until `release` occurs.
/// `release` may coincide with the final write of a replacement frame.
/// An asserted `last` completes a short frame; entries after the accepted
/// final element retain their previous values and are not part of that frame.
/// {@category Dataflow}
class ScheduledDeserializerCore<LogicType extends Logic> extends Module {
  /// Number of elements in each output frame.
  final int length;

  /// Number of outer output-frame dimensions synthesized as unpacked.
  final int outputNumUnpackedDimensions;

  /// Retained typed output frame.
  late final TypedLogicArray<LogicType, LogicValue> data;

  /// Index at which the next admitted element is stored.
  Logic get index => output('index');

  /// Registered pulse after an admitted write completes a frame.
  Logic get complete => output('complete');

  /// Whether a completed frame is retained.
  Logic get outputOccupied => output('outputOccupied');

  /// Whether `write` is legal in the current cycle.
  Logic get canWrite => output('canWrite');

  /// A write action actually admitted by the core.
  Logic get writeAccepted => output('writeAccepted');

  /// Combinational completion action for the admitted input element.
  Logic get inputCompleted => output('inputCompleted');

  /// A completed frame actually released by `release`.
  Logic get frameReleased => output('frameReleased');

  /// Creates a protocol-neutral deserializer core.
  ScheduledDeserializerCore({
    required Logic clk,
    required Logic reset,
    required LogicType element,
    required Logic write,
    required Logic last,
    required Logic clear,
    required Logic release,
    required this.length,
    this.outputNumUnpackedDimensions = 0,
    String name = 'scheduled_deserializer_core',
    String? definitionName,
  }) : super(
          definitionName: definitionName ??
              'ScheduledDeserializerCore_L${length}_'
                  'U${outputNumUnpackedDimensions}_'
                  'P${serializationPayloadShapeIdentity(element)}',
          name: name,
        ) {
    if (length < 1) {
      throw ArgumentError.value(length, 'length', 'Must be at least one.');
    }
    if (outputNumUnpackedDimensions < 0 || outputNumUnpackedDimensions > 1) {
      throw ArgumentError.value(
        outputNumUnpackedDimensions,
        'outputNumUnpackedDimensions',
        'Must be zero or one for a one-dimensional output frame.',
      );
    }
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localElement = addTypedInput<LogicType>('element', element);
    final localWrite = addInput('write', write);
    final localLast = addInput('last', last);
    final localClear = addInput('clear', clear);
    final localRelease = addInput('frameRelease', release);
    final localOutputOccupied = Logic(name: '${name}_output_occupied');
    final writeAccepted = Logic(name: '${name}_write_accepted');
    final inputCompleted = Logic(name: '${name}_input_completed');
    final frameReleased = Logic(name: '${name}_frame_released');

    final engine = ScheduledDeserializerEngine<LogicType>(
      clk: localClk,
      reset: localReset,
      element: localElement,
      write: writeAccepted,
      last: localLast,
      clear: localClear,
      length: length,
      definitionName: '${this.definitionName}_engine',
      name: '${name}_engine',
    );

    addOutput('canWrite') <=
        ~localClear & (~localOutputOccupied | frameReleased);
    writeAccepted <= localWrite & canWrite;
    inputCompleted <= writeAccepted & (localLast | engine.index.eq(length - 1));
    frameReleased <= localRelease & localOutputOccupied & ~localClear;

    LogicType elementClone({String? name}) =>
        localElement.cloneTyped(name: name);
    TypedLogicArray<LogicType, LogicValue> dataClone({String? name}) =>
        TypedLogicArray<LogicType, LogicValue>(
          [length],
          elementClone,
          name: name ?? '${this.name}_data',
          numUnpackedDimensions: outputNumUnpackedDimensions,
        );
    data = addTypedOutput<TypedLogicArray<LogicType, LogicValue>>(
      'data',
      dataClone,
    );
    bridgeTypedFrameLayout(
      source: engine.data,
      destination: data,
      name: '${name}_output_layout_bridge',
    );
    addOutput('index', width: engine.index.width) <= engine.index;
    addOutput('complete') <= engine.complete;
    addOutput('outputOccupied') <= localOutputOccupied;
    addOutput('writeAccepted') <= writeAccepted;
    addOutput('inputCompleted') <= inputCompleted;
    addOutput('frameReleased') <= frameReleased;

    Sequential(localClk, reset: localReset, resetValues: {
      localOutputOccupied: 0,
    }, [
      If(localClear, then: [
        localOutputOccupied < 0,
      ], orElse: [
        If(inputCompleted, then: [
          localOutputOccupied < 1,
        ], orElse: [
          If(frameReleased, then: [
            localOutputOccupied < 0,
          ]),
        ]),
      ]),
    ]);
  }
}

/// Output-only binding for a constructed deserializer core.
/// {@category Dataflow}
class ScheduledDeserializerCoreBinding<LogicType extends Logic>
    implements HardwareCoreBinding {
  @override
  final ScheduledDeserializerCore<LogicType> module;

  /// Validated capabilities of [module].
  final ScheduledDeserializerCoreCapabilities capabilities;

  /// Creates an output-only deserializer-core binding.
  const ScheduledDeserializerCoreBinding(this.module, this.capabilities);

  /// Retained typed output frame.
  TypedLogicArray<LogicType, LogicValue> get data => module.data;

  /// Index for the next accepted input element.
  Logic get index => module.index;

  /// Registered completion pulse.
  Logic get complete => module.complete;

  /// Whether a complete frame is retained.
  Logic get outputOccupied => module.outputOccupied;

  /// Whether a write action can be accepted.
  Logic get canWrite => module.canWrite;

  /// An admitted write action.
  Logic get writeAccepted => module.writeAccepted;

  /// An admitted write that completes a frame.
  Logic get inputCompleted => module.inputCompleted;

  /// A completed frame released by the caller.
  Logic get frameReleased => module.frameReleased;
}

/// Constructs typed protocol-neutral scheduled deserializer cores.
/// {@category Dataflow}
class ScheduledDeserializerCoreFunctor<LogicType extends Logic>
    extends HardwareCoreFunctor<ScheduledDeserializerCoreRequest<LogicType>,
        ScheduledDeserializerCoreBinding<LogicType>> {
  @override
  final ScheduledDeserializerCoreCapabilities capabilities;

  /// Creates a deserializer-core functor for [length]-element frames.
  ScheduledDeserializerCoreFunctor({
    required int length,
    int outputNumUnpackedDimensions = 0,
  }) : capabilities = ScheduledDeserializerCoreCapabilities(
          length: length,
          outputNumUnpackedDimensions: outputNumUnpackedDimensions,
        ) {
    if (length < 1) {
      throw ArgumentError.value(length, 'length', 'Must be at least one.');
    }
    if (outputNumUnpackedDimensions < 0 || outputNumUnpackedDimensions > 1) {
      throw ArgumentError.value(
        outputNumUnpackedDimensions,
        'outputNumUnpackedDimensions',
        'Must be zero or one for a one-dimensional output frame.',
      );
    }
  }

  @override
  String get identity => 'scheduled_deserializer_core';

  @override
  ScheduledDeserializerCoreBinding<LogicType> construct(
    ScheduledDeserializerCoreRequest<LogicType> request, {
    required String name,
  }) {
    for (final control in {
      'clk': request.clk,
      'reset': request.reset,
      'write': request.write,
      'last': request.last,
      'clear': request.clear,
      'release': request.release,
    }.entries) {
      if (control.value.width != 1) {
        throw ArgumentError.value(
          control.value,
          control.key,
          'Deserializer-core controls must be one bit.',
        );
      }
    }
    request.requirements._validate(capabilities);
    final payloadIdentity = serializationPayloadShapeIdentity(request.element);
    final core = ScheduledDeserializerCore<LogicType>(
      clk: request.clk,
      reset: request.reset,
      element: request.element,
      write: request.write,
      last: request.last,
      clear: request.clear,
      release: request.release,
      length: capabilities.length,
      outputNumUnpackedDimensions: capabilities.outputNumUnpackedDimensions,
      definitionName: 'ScheduledDeserializerCore_${definitionIdentity}_'
          '${capabilities.configurationIdentity}_P$payloadIdentity',
      name: name,
    );
    return ScheduledDeserializerCoreBinding<LogicType>(core, capabilities);
  }
}
