// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_deserializers.dart
// Credit and mixed-protocol shells for ScheduledDeserializerCore.
//
// 2026 October 11
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/dataflow/serialization/scheduled_serialization_core_support.dart';

void _validateDeserializerFrame<LogicType extends Logic>(
  TypedLogicArray<LogicType, LogicValue> frame,
  LogicType element,
  int length, {
  required String argumentName,
}) {
  if (length < 1) {
    throw ArgumentError.value(length, 'length', 'Must be at least one.');
  }
  if (frame.dimensions.length != 1 ||
      frame.dimensions.single != length ||
      frame.elementWidth != element.width) {
    throw ArgumentError(
      '$argumentName must be a one-dimensional $length-element array of '
      '${element.width}-bit values.',
    );
  }
}

String _creditDeserializerDefinitionName(
  String direction,
  Logic element,
  Logic frame,
  int length, {
  int inputBufferDepth = 0,
  CreditContract? inputContract,
  ResolvedCreditContract? outputContract,
  ReadyValidContract? inputReadyValidContract,
  ReadyValidContract? outputReadyValidContract,
}) {
  final inputIdentity = inputContract?.configurationIdentity ??
      _readyValidDefinitionIdentity(inputReadyValidContract);
  final outputIdentity = outputContract?.configurationIdentity ??
      _readyValidDefinitionIdentity(outputReadyValidContract);
  return '${direction}_scheduled_deserializer_core_L$length'
      '_R1_X1_E1_E${serializationPayloadShapeIdentity(element)}'
      '_F${serializationPayloadShapeIdentity(frame)}'
      '_IN${inputIdentity}_OUT${outputIdentity}_B$inputBufferDepth';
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

/// Aggregates a credited element stream into a credited typed frame stream.
///
/// A credited input has no ready signal, so `inputBufferDepth` is an explicit
/// admission FIFO. Its contract must provision exactly that many credits. A
/// credit returns only when a retained FIFO slot moves into the collector,
/// which means the advertised admission slot has actually released. `last`
/// is sampled only with an admitted input and may terminate a frame early;
/// the output suffix after that element retains its previous values.
/// {@category Dataflow}
class CreditDeserializer<LogicType extends Logic> extends Module {
  /// Explicit input admission-buffer depth.
  final int inputBufferDepth;

  /// Number of elements in each output frame.
  final int length;

  /// Resolved downstream reset balance.
  final int initialDownstreamCredits;

  /// Resolved downstream maximum balance.
  final int maximumDownstreamCredits;

  /// Resolved downstream same-cycle eligibility policy.
  final CreditSameCyclePolicy sameCyclePolicy;

  late final CreditInterface<LogicType> _upstream;
  late final CreditInterface<TypedLogicArray<LogicType, LogicValue>>
      _downstream;

  /// Index at which the next admitted input is stored.
  Logic get index => output('index');

  /// Registered pulse after an output frame completes.
  Logic get complete => output('complete');

  /// Whether a complete output frame awaits credit eligibility.
  Logic get outputOccupied => output('outputOccupied');

  /// Current credited ingress FIFO occupancy.
  Logic get inputBufferOccupancy => output('inputBufferOccupancy');

  /// High for a credited input asserted after its admission FIFO filled.
  Logic get inputOverflow => output('inputOverflow');

  /// Current downstream credit balance.
  Logic get downstreamCredits => output('downstreamCredits');

  /// Invalid downstream return indication.
  Logic get downstreamCreditOverflow => output('downstreamCreditOverflow');

  /// Creates a credited deserializer.
  factory CreditDeserializer({
    required Logic clk,
    required Logic reset,
    required CreditInterface<LogicType> upstream,
    required CreditInterface<TypedLogicArray<LogicType, LogicValue>> downstream,
    required int length,
    int inputBufferDepth = 1,
    Logic? last,
    int? initialDownstreamCredits,
    int? maximumDownstreamCredits,
    CreditSameCyclePolicy? sameCyclePolicy,
    String name = 'credit_deserializer',
  }) {
    if (inputBufferDepth < 1) {
      throw ArgumentError.value(
        inputBufferDepth,
        'inputBufferDepth',
        'Must be positive.',
      );
    }
    _validateDeserializerFrame(downstream.data, upstream.data, length,
        argumentName: 'downstream.data');
    final outputContract = downstream.contract.resolve(
      context: '$name downstream',
      initialCredits: initialDownstreamCredits,
      maximumCredits: maximumDownstreamCredits,
      sameCyclePolicy: sameCyclePolicy,
    );
    return CreditDeserializer<LogicType>._(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      length: length,
      inputBufferDepth: inputBufferDepth,
      last: last,
      outputContract: outputContract,
      name: name,
    );
  }

  CreditDeserializer._({
    required Logic clk,
    required Logic reset,
    required CreditInterface<LogicType> upstream,
    required CreditInterface<TypedLogicArray<LogicType, LogicValue>> downstream,
    required this.length,
    required this.inputBufferDepth,
    required Logic? last,
    required ResolvedCreditContract outputContract,
    required String name,
  })  : initialDownstreamCredits = outputContract.initialCredits,
        maximumDownstreamCredits = outputContract.maximumCredits,
        sameCyclePolicy = outputContract.sameCyclePolicy,
        super(
          definitionName: _creditDeserializerDefinitionName(
            'CreditDeserializer',
            upstream.data,
            downstream.data,
            length,
            inputBufferDepth: inputBufferDepth,
            inputContract: upstream.contract,
            outputContract: outputContract,
          ),
          name: name,
        ) {
    upstream.contract.requireConfiguration(
      initialCredits: inputBufferDepth,
      maximumCredits: inputBufferDepth,
      context: '$name upstream',
    );
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localLast = last == null ? Const(0) : addInput('last', last);
    addOutput('index', width: widthFor(length));
    addOutput('complete');
    addOutput('outputOccupied');
    final localInputBufferOccupancy = addOutput(
      'inputBufferOccupancy',
      width: (inputBufferDepth + 1).log2Ceil,
    );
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

    final enqueue = Logic(name: '${name}_enqueue');
    final dequeue = Logic(name: '${name}_dequeue');
    final queuedElement =
        _upstream.data.cloneInterfacePort(name: '${name}_queued_element');
    final queuedLast = Logic(name: '${name}_queued_last');
    final dataFifo = FifoCoreFunctor<LogicType>(
      depth: inputBufferDepth,
      generateOccupancy: true,
    ).construct(
      FifoCoreRequest<LogicType>(
        clk: localClk,
        reset: localReset,
        enqueue: enqueue,
        payload: queuedElement,
        dequeue: dequeue,
        requirements: const FifoCoreRequirements(fullReplacement: true),
      ),
      name: '${name}_input_fifo',
    );
    final lastFifo = FifoCoreFunctor<Logic>(depth: inputBufferDepth).construct(
      FifoCoreRequest<Logic>(
        clk: localClk,
        reset: localReset,
        enqueue: enqueue,
        payload: queuedLast,
        dequeue: dequeue,
        requirements: const FifoCoreRequirements(fullReplacement: true),
      ),
      name: '${name}_last_fifo',
    );
    final release = Logic(name: '${name}_release');
    final core =
        ScheduledDeserializerCoreFunctor<LogicType>(length: length).construct(
      ScheduledDeserializerCoreRequest<LogicType>(
        clk: localClk,
        reset: localReset,
        element: dataFifo.output,
        write: dequeue,
        last: lastFifo.output,
        clear: Const(0),
        release: release,
        requirements: const ScheduledDeserializerCoreRequirements(
          frameReplacement: true,
          earlyLast: true,
        ),
      ),
      name: '${name}_core',
    );
    queuedLast <= localLast;
    dequeue <= dataFifo.outputValid & core.canWrite;
    CreditIngressAttachmentPolicy<LogicType>(
      capacity: inputBufferDepth,
    ).attach(
      upstream: _upstream,
      canAccept: dataFifo.canEnqueue,
      slotReleased: dataFifo.slotReleased,
      accept: enqueue,
      payload: queuedElement,
      overflow: localInputOverflow,
      name: '$name upstream',
    );
    final packedEgress =
        CreditInterface<TypedLogicArray<LogicType, LogicValue>>(
      core.data.cloneTyped(name: '${name}_packed_output_frame'),
      contract: _downstream.contract,
    );
    packedEgress.creditReturn <= _downstream.creditReturn;
    bridgeTypedFrameLayout(
      source: packedEgress.data,
      destination: _downstream.data,
      name: '${name}_output_layout_bridge',
    );
    _downstream.valid <= packedEgress.valid;
    final egress =
        CreditEgressAttachmentPolicy<TypedLogicArray<LogicType, LogicValue>>(
      contract: outputContract,
    ).attach(
      clk: localClk,
      reset: localReset,
      downstream: packedEgress,
      offerValid: core.outputOccupied,
      payload: core.data,
      emit: release,
      name: '${name}_egress',
    );

    index <= core.index;
    complete <= core.complete;
    outputOccupied <= core.outputOccupied;
    localInputBufferOccupancy <= dataFifo.occupancy!;
    localDownstreamCredits <= egress.counter.count;
    localDownstreamCreditOverflow <= egress.counter.overflow;
  }
}

/// Aggregates a credited element stream into an irrevocable ReadyValid frame.
///
/// The explicit `inputBufferDepth` FIFO prevents loss while a completed frame
/// waits downstream. Input credits return on FIFO slot release, not merely on
/// observation of an input. An admitted `last` can complete a short frame;
/// the output suffix after that element retains its previous values.
/// {@category Dataflow}
class CreditToReadyValidDeserializer<LogicType extends Logic> extends Module {
  /// Explicit input admission-buffer depth.
  final int inputBufferDepth;

  /// Number of elements in each output frame.
  final int length;

  late final CreditInterface<LogicType> _upstream;
  late final IrrevocableReadyValidInterface<
      TypedLogicArray<LogicType, LogicValue>> _downstream;

  /// Index at which the next admitted input is stored.
  Logic get index => output('index');

  /// Registered pulse after an output frame completes.
  Logic get complete => output('complete');

  /// Whether a complete output frame waits for ReadyValid acceptance.
  Logic get outputOccupied => output('outputOccupied');

  /// Current credited ingress FIFO occupancy.
  Logic get inputBufferOccupancy => output('inputBufferOccupancy');

  /// High for an input asserted after the explicit admission FIFO filled.
  Logic get inputOverflow => output('inputOverflow');

  /// Creates a Credit-to-ReadyValid deserializer.
  CreditToReadyValidDeserializer({
    required Logic clk,
    required Logic reset,
    required CreditInterface<LogicType> upstream,
    required ReadyValidInterface<TypedLogicArray<LogicType, LogicValue>>
        downstream,
    required this.length,
    this.inputBufferDepth = 1,
    Logic? last,
    String name = 'credit_to_ready_valid_deserializer',
  }) : super(
          definitionName: _creditDeserializerDefinitionName(
            'CreditToReadyValidDeserializer',
            upstream.data,
            downstream.data,
            length,
            inputBufferDepth: inputBufferDepth,
            inputContract: upstream.contract,
            outputReadyValidContract: downstream.contract,
          ),
          name: name,
        ) {
    if (inputBufferDepth < 1) {
      throw ArgumentError.value(
        inputBufferDepth,
        'inputBufferDepth',
        'Must be positive.',
      );
    }
    _validateDeserializerFrame(downstream.data, upstream.data, length,
        argumentName: 'downstream.data');
    upstream.contract.requireConfiguration(
      initialCredits: inputBufferDepth,
      maximumCredits: inputBufferDepth,
      context: '$name upstream',
    );
    downstream.requireConsumerComposableWith(
      ReadyValidContract.irrevocable,
      providerName: name,
    );
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localLast = last == null ? Const(0) : addInput('last', last);
    addOutput('index', width: widthFor(length));
    addOutput('complete');
    addOutput('outputOccupied');
    final localInputBufferOccupancy = addOutput(
      'inputBufferOccupancy',
      width: (inputBufferDepth + 1).log2Ceil,
    );
    final localInputOverflow = addOutput('inputOverflow');
    _upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    _downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<TypedLogicArray<LogicType, LogicValue>>(
          downstream.data.cloneTyped()),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );

    final enqueue = Logic(name: '${name}_enqueue');
    final dequeue = Logic(name: '${name}_dequeue');
    final queuedElement =
        _upstream.data.cloneInterfacePort(name: '${name}_queued_element');
    final queuedLast = Logic(name: '${name}_queued_last');
    final dataFifo = FifoCoreFunctor<LogicType>(
      depth: inputBufferDepth,
      generateOccupancy: true,
    ).construct(
      FifoCoreRequest<LogicType>(
        clk: localClk,
        reset: localReset,
        enqueue: enqueue,
        payload: queuedElement,
        dequeue: dequeue,
        requirements: const FifoCoreRequirements(fullReplacement: true),
      ),
      name: '${name}_input_fifo',
    );
    final lastFifo = FifoCoreFunctor<Logic>(depth: inputBufferDepth).construct(
      FifoCoreRequest<Logic>(
        clk: localClk,
        reset: localReset,
        enqueue: enqueue,
        payload: queuedLast,
        dequeue: dequeue,
        requirements: const FifoCoreRequirements(fullReplacement: true),
      ),
      name: '${name}_last_fifo',
    );
    final release = Logic(name: '${name}_release');
    final core =
        ScheduledDeserializerCoreFunctor<LogicType>(length: length).construct(
      ScheduledDeserializerCoreRequest<LogicType>(
        clk: localClk,
        reset: localReset,
        element: dataFifo.output,
        write: dequeue,
        last: lastFifo.output,
        clear: Const(0),
        release: release,
        requirements: const ScheduledDeserializerCoreRequirements(
          frameReplacement: true,
          earlyLast: true,
        ),
      ),
      name: '${name}_core',
    );
    queuedLast <= localLast;
    dequeue <= dataFifo.outputValid & core.canWrite;
    CreditIngressAttachmentPolicy<LogicType>(
      capacity: inputBufferDepth,
    ).attach(
      upstream: _upstream,
      canAccept: dataFifo.canEnqueue,
      slotReleased: dataFifo.slotReleased,
      accept: enqueue,
      payload: queuedElement,
      overflow: localInputOverflow,
      name: '$name upstream',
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
      transfer: release,
    );

    index <= core.index;
    complete <= core.complete;
    outputOccupied <= core.outputOccupied;
    localInputBufferOccupancy <= dataFifo.occupancy!;
  }
}

/// Aggregates a ReadyValid element stream into a credited typed frame stream.
///
/// ReadyValid backpressure protects the input directly. A completed frame is
/// retained until the downstream credit policy permits its single-cycle emit.
/// An accepted `last` terminates the current frame early; the output suffix
/// after that element retains its previous values.
/// {@category Dataflow}
class ReadyValidToCreditDeserializer<LogicType extends Logic> extends Module {
  /// Number of elements in each output frame.
  final int length;

  /// Resolved downstream reset balance.
  final int initialDownstreamCredits;

  /// Resolved downstream maximum balance.
  final int maximumDownstreamCredits;

  /// Resolved downstream same-cycle eligibility policy.
  final CreditSameCyclePolicy sameCyclePolicy;

  late final ReadyValidInterface<LogicType> _upstream;
  late final CreditInterface<TypedLogicArray<LogicType, LogicValue>>
      _downstream;

  /// Index at which the next accepted input is stored.
  Logic get index => output('index');

  /// Registered pulse after an output frame completes.
  Logic get complete => output('complete');

  /// Whether a complete output frame awaits credit eligibility.
  Logic get outputOccupied => output('outputOccupied');

  /// Current downstream credit balance.
  Logic get downstreamCredits => output('downstreamCredits');

  /// Invalid downstream return indication.
  Logic get downstreamCreditOverflow => output('downstreamCreditOverflow');

  /// Creates a ReadyValid-to-Credit deserializer.
  factory ReadyValidToCreditDeserializer({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<LogicType> upstream,
    required CreditInterface<TypedLogicArray<LogicType, LogicValue>> downstream,
    required int length,
    Logic? last,
    int? initialDownstreamCredits,
    int? maximumDownstreamCredits,
    CreditSameCyclePolicy? sameCyclePolicy,
    String name = 'ready_valid_to_credit_deserializer',
  }) {
    _validateDeserializerFrame(downstream.data, upstream.data, length,
        argumentName: 'downstream.data');
    final outputContract = downstream.contract.resolve(
      context: '$name downstream',
      initialCredits: initialDownstreamCredits,
      maximumCredits: maximumDownstreamCredits,
      sameCyclePolicy: sameCyclePolicy,
    );
    return ReadyValidToCreditDeserializer<LogicType>._(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      length: length,
      last: last,
      outputContract: outputContract,
      name: name,
    );
  }

  ReadyValidToCreditDeserializer._({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<LogicType> upstream,
    required CreditInterface<TypedLogicArray<LogicType, LogicValue>> downstream,
    required this.length,
    required Logic? last,
    required ResolvedCreditContract outputContract,
    required String name,
  })  : initialDownstreamCredits = outputContract.initialCredits,
        maximumDownstreamCredits = outputContract.maximumCredits,
        sameCyclePolicy = outputContract.sameCyclePolicy,
        super(
          definitionName: _creditDeserializerDefinitionName(
            'ReadyValidToCreditDeserializer',
            upstream.data,
            downstream.data,
            length,
            inputReadyValidContract: upstream.contract,
            outputContract: outputContract,
          ),
          name: name,
        ) {
    upstream.requireProviderComposableWith(
      ReadyValidContract.readyAndValid,
      consumerName: name,
    );
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localLast = last == null ? Const(0) : addInput('last', last);
    addOutput('index', width: widthFor(length));
    addOutput('complete');
    addOutput('outputOccupied');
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

    final write = Logic(name: '${name}_write');
    final release = Logic(name: '${name}_release');
    final inputElement =
        _upstream.data.cloneInterfacePort(name: '${name}_input_element');
    final core =
        ScheduledDeserializerCoreFunctor<LogicType>(length: length).construct(
      ScheduledDeserializerCoreRequest<LogicType>(
        clk: localClk,
        reset: localReset,
        element: inputElement,
        write: write,
        last: localLast,
        clear: Const(0),
        release: release,
        requirements: const ScheduledDeserializerCoreRequirements(
          frameReplacement: true,
          earlyLast: true,
        ),
      ),
      name: '${name}_core',
    );
    ReadyValidIngressAttachmentPolicy<LogicType>(
      supportsSameCycleReplacement: true,
    ).attach(
      upstream: _upstream,
      canAccept: core.canWrite,
      accept: write,
      payload: inputElement,
    );
    final packedEgress =
        CreditInterface<TypedLogicArray<LogicType, LogicValue>>(
      core.data.cloneTyped(name: '${name}_packed_output_frame'),
      contract: _downstream.contract,
    );
    packedEgress.creditReturn <= _downstream.creditReturn;
    bridgeTypedFrameLayout(
      source: packedEgress.data,
      destination: _downstream.data,
      name: '${name}_output_layout_bridge',
    );
    _downstream.valid <= packedEgress.valid;
    final egress =
        CreditEgressAttachmentPolicy<TypedLogicArray<LogicType, LogicValue>>(
      contract: outputContract,
    ).attach(
      clk: localClk,
      reset: localReset,
      downstream: packedEgress,
      offerValid: core.outputOccupied,
      payload: core.data,
      emit: release,
      name: '${name}_egress',
    );

    index <= core.index;
    complete <= core.complete;
    outputOccupied <= core.outputOccupied;
    localDownstreamCredits <= egress.counter.count;
    localDownstreamCreditOverflow <= egress.counter.overflow;
  }
}
