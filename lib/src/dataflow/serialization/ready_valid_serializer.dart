// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_serializer.dart
// Ready/valid serializer for one-dimensional TypedLogicArray payloads.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/dataflow/serialization/scheduled_serialization_core_support.dart';

int _oneDimensionalLength<T extends Logic, V>(TypedLogicArray<T, V> array) {
  if (array.dimensions.length != 1) {
    throw ArgumentError.value(
        array.dimensions,
        'upstream.data'
        'Only one-dimensional arrays are supported.');
  }
  return array.dimensions.single;
}

String _readyValidSerializerDefinitionName(
    TypedLogicArray<Logic, LogicValue> frame, Logic element) {
  final name = 'ReadyValidSerializer_L${_oneDimensionalLength(frame)}'
      '_W${frame.elementWidth}';
  if (frame.numUnpackedDimensions == 0 &&
      !frame.arrayElements.any(hasDeclaredPayloadShape) &&
      !hasDeclaredPayloadShape(element)) {
    return name;
  }
  return '${name}_F${serializationPayloadShapeIdentity(frame)}'
      '_E${serializationPayloadShapeIdentity(element)}';
}

/// Serializes a buffered one-dimensional array across a ready/valid channel.
///
/// An input array is accepted only while idle. The output presents one element
/// at a time in index order and advances only after its consumer accepts that
/// element. The output offer is irrevocable while stalled. The final accepted
/// element may hand off directly to a newly accepted input array.
/// {@category Dataflow}
class ReadyValidSerializer<LogicType extends Logic> extends Module {
  /// Wide ready/valid input array.
  late final ReadyValidInterface<TypedLogicArray<LogicType, LogicValue>>
      _upstream;

  /// Narrow irrevocable ready/valid output element.
  late final IrrevocableReadyValidInterface<LogicType> _downstream;

  /// Index of the output element currently being offered.
  Logic get index => output('index');

  /// Whether an input array is being serialized.
  Logic get active => output('active');

  /// Number of elements in each accepted input array.
  final int length;

  /// Module clock.
  @protected
  late final Logic clk;

  /// Module reset.
  @protected
  late final Logic reset;

  /// Creates a ready/valid serializer for a one-dimensional input array.
  ReadyValidSerializer(
      {required Logic clk,
      required Logic reset,
      required ReadyValidInterface<TypedLogicArray<LogicType, LogicValue>>
          upstream,
      required ReadyValidInterface<LogicType> downstream,
      String name = 'ready_valid_serializer'})
      : length = _oneDimensionalLength(upstream.data),
        super(
            definitionName: _readyValidSerializerDefinitionName(
                upstream.data, downstream.data),
            name: name) {
    validateSerializationPayload(upstream.data.arrayElements, downstream.data);
    this.clk = addInput('clk', clk);
    this.reset = addInput('reset', reset);
    addOutput('index', width: widthFor(length));
    addOutput('active');
    upstream.requireProviderComposableWith(
      ReadyValidContract.readyAndValid,
      consumerName: name,
    );
    downstream.requireConsumerComposableWith(
      ReadyValidContract.irrevocable,
      providerName: name,
    );
    _upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    _downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<LogicType>(
          downstream.data.cloneInterfacePort()),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );

    final inputAccepted = Logic(name: '${name}_input_accepted');
    final outputAccepted = Logic(name: '${name}_output_accepted');
    final inputFrame = _upstream.data.cloneTyped(name: '${name}_input_frame');
    final core =
        ScheduledSerializerCoreFunctor<LogicType>(length: length).construct(
      ScheduledSerializerCoreRequest<LogicType>(
        clk: this.clk,
        reset: this.reset,
        loadData: inputFrame,
        load: inputAccepted,
        advance: outputAccepted,
        clear: Const(0),
        requirements: const ScheduledSerializerCoreRequirements(
          finalReplacement: true,
          frameRelease: true,
        ),
      ),
      name: '${name}_core',
    );

    ReadyValidIngressAttachmentPolicy<TypedLogicArray<LogicType, LogicValue>>(
      supportsSameCycleReplacement: true,
    ).attach(
      upstream: _upstream,
      canAccept: core.canLoad,
      accept: inputAccepted,
      payload: inputFrame,
    );
    ReadyValidEgressAttachmentPolicy<LogicType>().attach(
      downstream: _downstream,
      offerValid: core.active,
      payload: core.data,
      transfer: outputAccepted,
    );

    index <= core.index;
    active <= core.active;
  }
}
