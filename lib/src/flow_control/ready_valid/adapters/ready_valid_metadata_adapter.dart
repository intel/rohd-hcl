// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_metadata_adapter.dart
// Typed combinational payload and metadata transformation for ready/valid.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Converts an input payload into an output payload using hardware logic.
typedef ReadyValidPayloadTransform<InputLogicType extends Logic,
        OutputLogicType extends Logic>
    = OutputLogicType Function(InputLogicType input);

void _validatePolicyName(String name, String parameter) {
  if (!RegExp(r'^[A-Za-z][A-Za-z0-9_]*$').hasMatch(name)) {
    throw ArgumentError.value(
        name, parameter, 'Must be a valid SystemVerilog identifier fragment.');
  }
}

void _validateTransformedPayload(Logic transformed, Logic destination) {
  if (!rohdPayloadsCompatible([transformed, destination],
      ignoreConstantNames: true)) {
    throw ArgumentError('Transformed and output payloads must be compatible.');
  }
}

/// Applies a protocol-neutral typed payload or metadata transformation.
///
/// By default, valid is forwarded and ready is propagated backward
/// combinationally. The `transform` builds hardware for the output payload:
/// it may preserve fields, rename them through a new [LogicStructure], or
/// compute sideband fields. The adapter has no storage, so it rejects an
/// unsafe ready/valid dependency composition.
/// {@category Flow Control}
class ReadyValidMetadataAdapter<InputLogicType extends Logic,
    OutputLogicType extends Logic> extends Module {
  late final ReadyValidInterface<InputLogicType> _upstream;
  late final ReadyValidInterface<OutputLogicType> _downstream;

  /// Creates a typed combinational payload transformation.
  ///
  /// [transformName] must be a stable SystemVerilog identifier unique to the
  /// transform's behavior and output schema.
  ///
  /// If supplied, [predicate] builds a one-bit pass signal from the input
  /// payload. A false result consumes the input without a downstream offer,
  /// even when the downstream is stalled. A true result forwards the offer
  /// with normal backpressure. The predicate must not depend on upstream
  /// ready. Supply [predicateName] exactly when supplying [predicate]; it
  /// must be a stable SystemVerilog identifier identifying the predicate.
  ReadyValidMetadataAdapter(
      {required ReadyValidInterface<InputLogicType> upstream,
      required ReadyValidInterface<OutputLogicType> downstream,
      required ReadyValidPayloadTransform<InputLogicType, OutputLogicType>
          transform,
      required String transformName,
      Logic Function(InputLogicType input)? predicate,
      String? predicateName,
      String name = 'ready_valid_metadata_adapter'})
      : super(
            definitionName: 'ReadyValidMetadataAdapter_'
                '${_predicatePrefix(predicateName)}'
                'T${transformName}_'
                'W${upstream.data.width}x${downstream.data.width}',
            name: name) {
    _validatePolicyName(transformName, 'transformName');
    if ((predicate == null) != (predicateName == null)) {
      throw ArgumentError('Supply predicate and predicateName together.');
    }
    if (predicateName != null) {
      _validatePolicyName(predicateName, 'predicateName');
    }
    upstream.requireProviderComposableWith(downstream.contract,
        consumerName: name);
    _upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    _downstream = addPairInterface(downstream, PairRole.provider,
        uniquify: (original) => 'downstream_$original');

    final transformedData = transform(_upstream.data);
    _validateTransformedPayload(transformedData, _downstream.data);
    if (predicate == null) {
      _upstream.ready <= _downstream.ready;
      _downstream.valid <= _upstream.valid;
    } else {
      final pass = predicate(_upstream.data);
      if (pass.width != 1) {
        throw ArgumentError.value(
            pass.width, 'predicate', 'Must return one bit.');
      }
      _upstream.ready <= _downstream.ready | ~pass;
      _downstream.valid <= _upstream.valid & pass;
    }
    connectPackedPayload(_downstream.data, transformedData.packed);
  }

  static String _predicatePrefix(String? name) =>
      name == null ? '' : 'P${name.length}_${name}_';
}

/// Applies a typed payload transformation and retains the transformed offer.
///
/// Unlike [ReadyValidMetadataAdapter], this component stores the transformed
/// payload when it accepts the input. Its downstream offer is therefore
/// irrevocable while stalled, which is useful when a sideband computation feeds
/// a protocol boundary that requires stable data and metadata.
/// {@category Flow Control}
class ReadyValidBufferedMetadataAdapter<InputLogicType extends Logic,
    OutputLogicType extends Logic> extends Module {
  late final ReadyValidInterface<InputLogicType> _upstream;
  late final IrrevocableReadyValidInterface<OutputLogicType> _downstream;

  /// Whether a transformed offer is retained.
  Logic get occupied => output('occupied');

  /// Creates a buffered typed payload transformation.
  ///
  /// [transformName] must be a stable SystemVerilog identifier unique to the
  /// transform's behavior and output schema.
  ReadyValidBufferedMetadataAdapter(
      {required Logic clk,
      required Logic reset,
      required ReadyValidInterface<InputLogicType> upstream,
      required ReadyValidInterface<OutputLogicType> downstream,
      required ReadyValidPayloadTransform<InputLogicType, OutputLogicType>
          transform,
      required String transformName,
      super.name = 'ready_valid_buffered_metadata_adapter'})
      : super(
            definitionName: 'ReadyValidBufferedMetadataAdapter_T'
                '${transformName}_'
                'W${upstream.data.width}x${downstream.data.width}') {
    _validatePolicyName(transformName, 'transformName');
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    addOutput('occupied');
    _upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    _downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<OutputLogicType>(
          downstream.data.cloneTyped()),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );

    final storedData =
        Logic(name: 'stored_data', width: _downstream.data.width);
    final transformedData = transform(_upstream.data);
    _validateTransformedPayload(transformedData, _downstream.data);
    final inputAccepted = Logic(name: 'input_accepted');
    final outputAccepted = Logic(name: 'output_accepted');
    _upstream.ready <= ~occupied | _downstream.ready;
    inputAccepted <= _upstream.valid & _upstream.ready;
    outputAccepted <= occupied & _downstream.ready;
    _downstream.valid <= occupied;
    connectPackedPayload(_downstream.data, storedData);
    final nextOccupied =
        (inputAccepted | (occupied & ~outputAccepted)).named('next_occupied');

    Sequential(localClk, reset: localReset, resetValues: {
      occupied: 0
    }, [
      If(inputAccepted, then: [
        storedData < transformedData.packed,
      ]),
      occupied < nextOccupied
    ]);
  }
}
