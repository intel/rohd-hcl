// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_deserializer.dart
// Ready/valid deserializer for one-dimensional TypedLogicArray payloads.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/dataflow/serialization/scheduled_serialization_core_support.dart';

String _readyValidDeserializerDefinitionName<LogicType extends Logic>(
  ReadyValidInterface<LogicType> upstream,
  ReadyValidInterface<TypedLogicArray<LogicType, LogicValue>> downstream,
  int length,
) {
  final includeFrame = downstream.data.numUnpackedDimensions != 0 ||
      downstream.data.arrayElements.any(hasDeclaredPayloadShape);
  final layoutSuffix = includeFrame
      ? '_F${serializationPayloadShapeIdentity(downstream.data)}'
      : '';
  final inputSuffix = hasDeclaredPayloadShape(upstream.data)
      ? '_E${serializationPayloadShapeIdentity(upstream.data)}'
      : '';
  return 'ReadyValidDeserializer_L${length}_W${upstream.data.width}'
      '$layoutSuffix$inputSuffix';
}

/// Aggregates ready/valid elements into a one-dimensional array payload.
///
/// The input advances only on an accepted narrow element. Once [length]
/// elements have been captured, the complete array is offered downstream and
/// remains stable until accepted. Its acceptance may hand off directly to the
/// first element of the next array.
/// {@category Dataflow}
class ReadyValidDeserializer<LogicType extends Logic> extends Module {
  /// Narrow ready/valid input element.
  late final ReadyValidInterface<LogicType> _upstream;

  /// Wide irrevocable ready/valid output array.
  late final IrrevocableReadyValidInterface<
      TypedLogicArray<LogicType, LogicValue>> _downstream;

  /// Index at which the next accepted input element is stored.
  Logic get index => output('index');

  /// Whether a complete array is waiting for downstream acceptance.
  Logic get outputOccupied => output('outputOccupied');

  /// Number of elements in each completed output array.
  final int length;

  /// Module clock.
  @protected
  late final Logic clk;

  /// Module reset.
  @protected
  late final Logic reset;

  /// Creates a ready/valid deserializer with [length] output elements.
  ReadyValidDeserializer(
      {required Logic clk,
      required Logic reset,
      required ReadyValidInterface<LogicType> upstream,
      required ReadyValidInterface<TypedLogicArray<LogicType, LogicValue>>
          downstream,
      required this.length,
      String name = 'ready_valid_deserializer'})
      : super(
            definitionName: _readyValidDeserializerDefinitionName(
              upstream,
              downstream,
              length,
            ),
            name: name) {
    if (length < 1) {
      throw ArgumentError.value(length, 'length', 'Must be at least one.');
    }
    if (downstream.data.dimensions.length != 1 ||
        downstream.data.dimensions.single != length ||
        downstream.data.elementWidth != upstream.data.width) {
      throw ArgumentError(
          'Downstream data must be a one-dimensional $length-element array '
          'of ${upstream.data.width}-bit values.');
    }

    this.clk = addInput('clk', clk);
    this.reset = addInput('reset', reset);
    addOutput('index', width: widthFor(length));
    addOutput('outputOccupied');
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
      IrrevocableReadyValidInterface<TypedLogicArray<LogicType, LogicValue>>(
          downstream.data.cloneTyped()),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );

    final inputAccepted = Logic(name: '${name}_input_accepted');
    final outputAccepted = Logic(name: '${name}_output_accepted');
    final inputElement =
        _upstream.data.cloneInterfacePort(name: '${name}_input_element');
    final core =
        ScheduledDeserializerCoreFunctor<LogicType>(length: length).construct(
      ScheduledDeserializerCoreRequest<LogicType>(
        clk: this.clk,
        reset: this.reset,
        element: inputElement,
        write: inputAccepted,
        last: Const(0),
        clear: Const(0),
        release: outputAccepted,
        requirements: const ScheduledDeserializerCoreRequirements(
          frameReplacement: true,
        ),
      ),
      name: '${name}_core',
    );

    ReadyValidIngressAttachmentPolicy<LogicType>(
      supportsSameCycleReplacement: true,
    ).attach(
      upstream: _upstream,
      canAccept: core.canWrite,
      accept: inputAccepted,
      payload: inputElement,
    );
    final packedEgress =
        IrrevocableReadyValidInterface<TypedLogicArray<LogicType, LogicValue>>(
      core.data.cloneTyped(name: '${name}_packed_output_frame'),
    );
    packedEgress.ready <= _downstream.ready;
    bridgeTypedFrameLayout(
      source: packedEgress.data,
      destination: _downstream.data,
      name: '${name}_output_layout_bridge',
    );
    _downstream.valid <= packedEgress.valid;
    ReadyValidEgressAttachmentPolicy<TypedLogicArray<LogicType, LogicValue>>()
        .attach(
      downstream: packedEgress,
      offerValid: core.outputOccupied,
      payload: core.data,
      transfer: outputAccepted,
    );
    index <= core.index;
    outputOccupied <= core.outputOccupied;
  }
}
