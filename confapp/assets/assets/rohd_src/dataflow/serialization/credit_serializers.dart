// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_serializers.dart
// Credit and mixed-protocol shells for ScheduledSerializerCore.
//
// 2026 October 11
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/dataflow/serialization/scheduled_serialization_core_support.dart';

int _creditSerializerLength<T extends Logic, V>(
  TypedLogicArray<T, V> frame,
) {
  if (frame.dimensions.length != 1 || frame.dimensions.single < 1) {
    throw ArgumentError.value(
      frame.dimensions,
      'upstream.data',
      'Must be a one-dimensional array with a positive length.',
    );
  }
  return frame.dimensions.single;
}

String _creditSerializerDefinitionName(
  String direction,
  Logic frame,
  Logic element,
  int length, {
  CreditContract? inputContract,
  ResolvedCreditContract? outputContract,
  ReadyValidContract? inputReadyValidContract,
  ReadyValidContract? outputReadyValidContract,
}) {
  final inputIdentity = inputContract?.configurationIdentity ??
      _readyValidDefinitionIdentity(inputReadyValidContract);
  final outputIdentity = outputContract?.configurationIdentity ??
      _readyValidDefinitionIdentity(outputReadyValidContract);
  final elementSuffix = hasDeclaredPayloadShape(element)
      ? '_E${serializationPayloadShapeIdentity(element)}'
      : '';
  return '${direction}_scheduled_serializer_core_L$length'
      '_R1_F1_P${serializationPayloadShapeIdentity(frame)}'
      '${elementSuffix}_IN${inputIdentity}_OUT${outputIdentity}_B1';
}

String _readyValidDefinitionIdentity(ReadyValidContract? contract) {
  if (contract == null) {
    return 'none';
  }
  return 'V${contract.validMayDependOnReady ? 1 : 0}'
      'R${contract.readyMayDependOnValid ? 1 : 0}'
      'S${contract.validMustRemainAssertedWhileStalled ? 1 : 0}'
      'P${contract.payloadMustRemainStableWhileStalled ? 1 : 0}';
}

/// Serializes a credited wide frame into a credited element stream.
///
/// The input is a one-frame credited admission surface. Its contract must
/// provision exactly [inputCapacity] credits, currently one, because the core
/// retains one complete input frame. A credit is returned only when its final
/// element has emitted. [inputOverflow] reports a source protocol violation.
/// {@category Dataflow}
class CreditSerializer<LogicType extends Logic> extends Module {
  /// Configured one-frame credited input admission capacity.
  final int inputCapacity;

  /// Resolved downstream reset balance.
  final int initialDownstreamCredits;

  /// Resolved downstream maximum balance.
  final int maximumDownstreamCredits;

  /// Resolved downstream same-cycle eligibility policy.
  final CreditSameCyclePolicy sameCyclePolicy;

  /// Number of elements in each input frame.
  final int length;

  late final CreditInterface<TypedLogicArray<LogicType, LogicValue>> _upstream;
  late final CreditInterface<LogicType> _downstream;

  /// Current output element index.
  Logic get index => output('index');

  /// Whether an input frame is active.
  Logic get active => output('active');

  /// High for an unadmittable upstream credited frame.
  Logic get inputOverflow => output('inputOverflow');

  /// Current downstream credit balance.
  Logic get downstreamCredits => output('downstreamCredits');

  /// Invalid downstream return indication.
  Logic get downstreamCreditOverflow => output('downstreamCreditOverflow');

  /// Creates a credited serializer.
  factory CreditSerializer({
    required Logic clk,
    required Logic reset,
    required CreditInterface<TypedLogicArray<LogicType, LogicValue>> upstream,
    required CreditInterface<LogicType> downstream,
    int inputCapacity = 1,
    int? initialDownstreamCredits,
    int? maximumDownstreamCredits,
    CreditSameCyclePolicy? sameCyclePolicy,
    String name = 'credit_serializer',
  }) {
    if (inputCapacity != 1) {
      throw ArgumentError.value(
        inputCapacity,
        'inputCapacity',
        'ScheduledSerializerCore retains exactly one input frame.',
      );
    }
    final outputContract = downstream.contract.resolve(
      context: '$name downstream',
      initialCredits: initialDownstreamCredits,
      maximumCredits: maximumDownstreamCredits,
      sameCyclePolicy: sameCyclePolicy,
    );
    return CreditSerializer<LogicType>._(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      inputCapacity: inputCapacity,
      outputContract: outputContract,
      name: name,
    );
  }

  CreditSerializer._({
    required Logic clk,
    required Logic reset,
    required CreditInterface<TypedLogicArray<LogicType, LogicValue>> upstream,
    required CreditInterface<LogicType> downstream,
    required this.inputCapacity,
    required ResolvedCreditContract outputContract,
    required String name,
  })  : length = _creditSerializerLength(upstream.data),
        initialDownstreamCredits = outputContract.initialCredits,
        maximumDownstreamCredits = outputContract.maximumCredits,
        sameCyclePolicy = outputContract.sameCyclePolicy,
        super(
          definitionName: _creditSerializerDefinitionName(
            'CreditSerializer',
            upstream.data,
            downstream.data,
            _creditSerializerLength(upstream.data),
            inputContract: upstream.contract,
            outputContract: outputContract,
          ),
          name: name,
        ) {
    validateSerializationPayload(upstream.data.arrayElements, downstream.data);
    upstream.contract.requireConfiguration(
      initialCredits: inputCapacity,
      maximumCredits: inputCapacity,
      context: '$name upstream',
    );
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    addOutput('index', width: widthFor(length));
    addOutput('active');
    final localInputOverflow = addOutput('inputOverflow');
    final localDownstreamCredits = addOutput(
      'downstreamCredits',
      width: (maximumDownstreamCredits + 1).log2Ceil,
    );
    final localDownstreamCreditOverflow = addOutput('downstreamCreditOverflow');
    _upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    _downstream = addPairInterface(
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );

    final load = Logic(name: '${name}_load');
    final advance = Logic(name: '${name}_advance');
    final inputFrame = _upstream.data.cloneTyped(name: '${name}_input_frame');
    final core =
        ScheduledSerializerCoreFunctor<LogicType>(length: length).construct(
      ScheduledSerializerCoreRequest<LogicType>(
        clk: localClk,
        reset: localReset,
        loadData: inputFrame,
        load: load,
        advance: advance,
        clear: Const(0),
        requirements: const ScheduledSerializerCoreRequirements(
          finalReplacement: true,
          frameRelease: true,
        ),
      ),
      name: '${name}_core',
    );
    CreditIngressAttachmentPolicy<TypedLogicArray<LogicType, LogicValue>>(
      capacity: inputCapacity,
    ).attach(
      upstream: _upstream,
      canAccept: core.canLoad,
      slotReleased: core.frameReleased,
      accept: load,
      payload: inputFrame,
      overflow: localInputOverflow,
      name: '$name upstream',
    );
    final egress = CreditEgressAttachmentPolicy<LogicType>(
      contract: outputContract,
    ).attach(
      clk: localClk,
      reset: localReset,
      downstream: _downstream,
      offerValid: core.active,
      payload: core.data,
      emit: advance,
      name: '${name}_egress',
    );

    index <= core.index;
    active <= core.active;
    localDownstreamCredits <= egress.counter.count;
    localDownstreamCreditOverflow <= egress.counter.overflow;
  }
}

/// Serializes a credited wide frame into an irrevocable ReadyValid stream.
///
/// Input admission is one retained frame. A source credit returns on final
/// ReadyValid transfer; [inputOverflow] reports an asserted upstream valid
/// while that frame is still retained.
/// {@category Dataflow}
class CreditToReadyValidSerializer<LogicType extends Logic> extends Module {
  /// Configured one-frame credited input admission capacity.
  final int inputCapacity;

  /// Number of elements in each input frame.
  final int length;

  late final CreditInterface<TypedLogicArray<LogicType, LogicValue>> _upstream;
  late final IrrevocableReadyValidInterface<LogicType> _downstream;

  /// Current output element index.
  Logic get index => output('index');

  /// Whether an input frame is active.
  Logic get active => output('active');

  /// High for an unadmittable upstream credited frame.
  Logic get inputOverflow => output('inputOverflow');

  /// Creates a Credit-to-ReadyValid serializer.
  CreditToReadyValidSerializer({
    required Logic clk,
    required Logic reset,
    required CreditInterface<TypedLogicArray<LogicType, LogicValue>> upstream,
    required ReadyValidInterface<LogicType> downstream,
    this.inputCapacity = 1,
    String name = 'credit_to_ready_valid_serializer',
  })  : length = _creditSerializerLength(upstream.data),
        super(
          definitionName: _creditSerializerDefinitionName(
            'CreditToReadyValidSerializer',
            upstream.data,
            downstream.data,
            _creditSerializerLength(upstream.data),
            inputContract: upstream.contract,
            outputReadyValidContract: downstream.contract,
          ),
          name: name,
        ) {
    validateSerializationPayload(upstream.data.arrayElements, downstream.data);
    if (inputCapacity != 1) {
      throw ArgumentError.value(
        inputCapacity,
        'inputCapacity',
        'ScheduledSerializerCore retains exactly one input frame.',
      );
    }
    upstream.contract.requireConfiguration(
      initialCredits: inputCapacity,
      maximumCredits: inputCapacity,
      context: '$name upstream',
    );
    downstream.requireConsumerComposableWith(
      ReadyValidContract.irrevocable,
      providerName: name,
    );
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    addOutput('index', width: widthFor(length));
    addOutput('active');
    final localInputOverflow = addOutput('inputOverflow');
    _upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    _downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<LogicType>(
        downstream.data.cloneInterfacePort(),
      ),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );

    final load = Logic(name: '${name}_load');
    final advance = Logic(name: '${name}_advance');
    final inputFrame = _upstream.data.cloneTyped(name: '${name}_input_frame');
    final core =
        ScheduledSerializerCoreFunctor<LogicType>(length: length).construct(
      ScheduledSerializerCoreRequest<LogicType>(
        clk: localClk,
        reset: localReset,
        loadData: inputFrame,
        load: load,
        advance: advance,
        clear: Const(0),
        requirements: const ScheduledSerializerCoreRequirements(
          finalReplacement: true,
          frameRelease: true,
        ),
      ),
      name: '${name}_core',
    );
    CreditIngressAttachmentPolicy<TypedLogicArray<LogicType, LogicValue>>(
      capacity: inputCapacity,
    ).attach(
      upstream: _upstream,
      canAccept: core.canLoad,
      slotReleased: core.frameReleased,
      accept: load,
      payload: inputFrame,
      overflow: localInputOverflow,
      name: '$name upstream',
    );
    ReadyValidEgressAttachmentPolicy<LogicType>().attach(
      downstream: _downstream,
      offerValid: core.active,
      payload: core.data,
      transfer: advance,
    );

    index <= core.index;
    active <= core.active;
  }
}

/// Serializes a ReadyValid wide frame into a credited element stream.
///
/// The input applies ordinary ReadyValid backpressure. The output uses a
/// bounded downstream [CreditContract], including its same-cycle policy.
/// {@category Dataflow}
class ReadyValidToCreditSerializer<LogicType extends Logic> extends Module {
  /// Resolved downstream reset balance.
  final int initialDownstreamCredits;

  /// Resolved downstream maximum balance.
  final int maximumDownstreamCredits;

  /// Resolved downstream same-cycle eligibility policy.
  final CreditSameCyclePolicy sameCyclePolicy;

  /// Number of elements in each input frame.
  final int length;

  late final ReadyValidInterface<TypedLogicArray<LogicType, LogicValue>>
      _upstream;
  late final CreditInterface<LogicType> _downstream;

  /// Current output element index.
  Logic get index => output('index');

  /// Whether an input frame is active.
  Logic get active => output('active');

  /// Current downstream credit balance.
  Logic get downstreamCredits => output('downstreamCredits');

  /// Invalid downstream return indication.
  Logic get downstreamCreditOverflow => output('downstreamCreditOverflow');

  /// Creates a ReadyValid-to-Credit serializer.
  factory ReadyValidToCreditSerializer({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<TypedLogicArray<LogicType, LogicValue>>
        upstream,
    required CreditInterface<LogicType> downstream,
    int? initialDownstreamCredits,
    int? maximumDownstreamCredits,
    CreditSameCyclePolicy? sameCyclePolicy,
    String name = 'ready_valid_to_credit_serializer',
  }) {
    final outputContract = downstream.contract.resolve(
      context: '$name downstream',
      initialCredits: initialDownstreamCredits,
      maximumCredits: maximumDownstreamCredits,
      sameCyclePolicy: sameCyclePolicy,
    );
    return ReadyValidToCreditSerializer<LogicType>._(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      outputContract: outputContract,
      name: name,
    );
  }

  ReadyValidToCreditSerializer._({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<TypedLogicArray<LogicType, LogicValue>>
        upstream,
    required CreditInterface<LogicType> downstream,
    required ResolvedCreditContract outputContract,
    required String name,
  })  : length = _creditSerializerLength(upstream.data),
        initialDownstreamCredits = outputContract.initialCredits,
        maximumDownstreamCredits = outputContract.maximumCredits,
        sameCyclePolicy = outputContract.sameCyclePolicy,
        super(
          definitionName: _creditSerializerDefinitionName(
            'ReadyValidToCreditSerializer',
            upstream.data,
            downstream.data,
            _creditSerializerLength(upstream.data),
            inputReadyValidContract: upstream.contract,
            outputContract: outputContract,
          ),
          name: name,
        ) {
    validateSerializationPayload(upstream.data.arrayElements, downstream.data);
    upstream.requireProviderComposableWith(
      ReadyValidContract.readyAndValid,
      consumerName: name,
    );
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    addOutput('index', width: widthFor(length));
    addOutput('active');
    final localDownstreamCredits = addOutput(
      'downstreamCredits',
      width: (maximumDownstreamCredits + 1).log2Ceil,
    );
    final localDownstreamCreditOverflow = addOutput('downstreamCreditOverflow');
    _upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    _downstream = addPairInterface(
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );

    final load = Logic(name: '${name}_load');
    final advance = Logic(name: '${name}_advance');
    final inputFrame = _upstream.data.cloneTyped(name: '${name}_input_frame');
    final core =
        ScheduledSerializerCoreFunctor<LogicType>(length: length).construct(
      ScheduledSerializerCoreRequest<LogicType>(
        clk: localClk,
        reset: localReset,
        loadData: inputFrame,
        load: load,
        advance: advance,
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
      accept: load,
      payload: inputFrame,
    );
    final egress = CreditEgressAttachmentPolicy<LogicType>(
      contract: outputContract,
    ).attach(
      clk: localClk,
      reset: localReset,
      downstream: _downstream,
      offerValid: core.active,
      payload: core.data,
      emit: advance,
      name: '${name}_egress',
    );

    index <= core.index;
    active <= core.active;
    localDownstreamCredits <= egress.counter.count;
    localDownstreamCreditOverflow <= egress.counter.overflow;
  }
}
