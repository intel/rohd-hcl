// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_virtual_output_queue_switch.dart
// Input-queued switch with shared-capacity virtual output queues.
//
// 2026 September 8
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// An input-queued switch with one logical queue per input/output pair.
///
/// Each physical input owns one [ParallelHeadSharedMultiQueue]. The logical
/// queues are indexed by output, so blocked traffic for one output does not
/// hide traffic for another output at the same input. All visible heads form a
/// request matrix for an [IterativeBipartiteArbiter]. Each output owns a
/// two-entry [ReadyValidRegisterSlice]. Only matches accepted into a slice
/// dequeue storage and advance arbiter policy state. A full output slice is
/// ineligible, so its stalled traffic cannot win another output's input.
///
/// This module has no packet framing, virtual-channel ownership, or credit
/// accounting. Callers select a destination by setting the
/// [PoolRequest.pool] field and may place any independently defined
/// flow-control mechanism around the switch.
///
/// `outputEnable` is an optional scheduling eligibility mask. It is independent
/// of downstream `ready`, so callers can exclude outputs with no credit,
/// reservation, schedule slot, or operational path without creating a
/// ready-to-valid dependency.
///
/// Output offers are irrevocable until accepted or cleared by reset or flush.
/// The slices add one minimum cycle after arbitration and cut the path from
/// external `ready` to the arbiter. Each output transfers at most one item per
/// cycle, in FIFO order for each input/output pair.
///
/// Reset and optional `flush` block transfers and synchronously clear the
/// input queues and output slices. `outputEnable` affects only new grants.
/// {@category Interconnect}
class ReadyValidVirtualOutputQueueSwitch<LogicType extends Logic>
    extends Module {
  static const _defaultStorageIdentity = 'registerLinkedCachedHeads';

  /// Number of physical switch inputs.
  final int inputCount;

  /// Number of physical switch outputs and logical queues per input.
  final int outputCount;

  /// Shared payload capacity provided to each physical input.
  final int inputCapacity;

  /// Number of combinational arbiter iterations.
  final int iterationCount;

  /// Arbiter selection policy.
  final IterativeBipartiteArbiterPolicy arbiterPolicy;

  /// Pool-tagged ingress interfaces, where the pool selects the output.
  late final List<ReadyValidInterface<PoolRequest<LogicType>>> upstreams;

  /// Independently backpressured, irrevocable switch outputs.
  late final List<IrrevocableReadyValidInterface<LogicType>> downstreams;

  /// Protocol-neutral queueing and matching core.
  late final VirtualOutputQueueSwitch<LogicType> core;

  /// Input-major legal match matrix.
  Logic get grant => output('grant');

  /// Input-major matrix of matches accepted into the output slices.
  Logic get committed => output('committed');

  /// One bit per input reporting an out-of-range destination.
  Logic get invalidDestination => output('invalidDestination');

  /// One bit per input reporting a matched head that storage did not accept.
  Logic get invalidStorageCommit => output('invalidStorageCommit');

  /// Input-major bitmap of non-empty virtual output queues.
  Logic get nonEmptyVoqs => output('nonEmptyVoqs');

  /// Input-major bitmap of currently serviceable virtual output queue heads.
  Logic get availableVoqHeads => output('availableVoqHeads');

  /// Creates a shared-capacity virtual output queue switch.
  ReadyValidVirtualOutputQueueSwitch({
    required Logic clk,
    required Logic reset,
    required List<ReadyValidInterface<PoolRequest<LogicType>>> upstreams,
    required List<ReadyValidInterface<LogicType>> downstreams,
    required this.inputCapacity,
    int? iterationCount,
    this.arbiterPolicy = IterativeBipartiteArbiterPolicy.iSlip,
    ParallelHeadSharedMultiQueueFunctor<LogicType>? storageImplementation,
    Logic? flush,
    Logic? outputEnable,
    super.name = 'ready_valid_virtual_output_queue_switch',
  })  : inputCount = upstreams.length,
        outputCount = downstreams.length,
        iterationCount =
            iterationCount ?? _defaultIterationCount(upstreams, downstreams),
        super(
          definitionName: schemaQualifiedDefinitionName(
              'ReadyValidVirtualOutputQueueSwitch_'
              'I${upstreams.length}_O${downstreams.length}_'
              'C${inputCapacity}_'
              'N${iterationCount ?? _defaultIterationCount(
                    upstreams,
                    downstreams,
                  )}_'
              '${arbiterPolicy.name}_'
              '${storageImplementation?.identity ?? _defaultStorageIdentity}_'
              '${flush == null ? 'NoFlush' : 'Flush'}_'
              '${outputEnable == null ? 'All' : 'Enabled'}_',
              [
                ...upstreams.map((port) => port.data),
                ...downstreams.map((port) => port.data),
              ]),
        ) {
    if (inputCount < 1 || outputCount < 1 || inputCapacity < 1) {
      throw ArgumentError(
          'Input count, output count, and input capacity must be positive.');
    }
    if (this.iterationCount < 1) {
      throw ArgumentError('iterationCount must be positive.');
    }
    if (upstreams.any((upstream) => upstream.data.poolCount != outputCount)) {
      throw ArgumentError(
          'Every ingress pool count must equal the output count.');
    }
    for (final upstream in upstreams) {
      upstream.requireProviderComposableWith(ReadyValidContract.readyAndValid,
          consumerName: name);
    }
    final inputs = upstreams.map((port) => port.data.data).toList();
    if (!rohdPayloadsCompatible(
        [...inputs, ...downstreams.map((output) => output.data)],
        allowRenamedClones: true)) {
      throw ArgumentError(
          'Every ingress and egress payload must be compatible.');
    }
    if (outputEnable != null && outputEnable.width != outputCount) {
      throw ArgumentError(
          'outputEnable must contain one bit per switch output.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localFlush = flush == null ? Const(0) : addInput('flush', flush);
    final clear = localReset | localFlush;
    final localOutputEnable = outputEnable == null
        ? Const(-1, width: outputCount)
        : addInput('outputEnable', outputEnable, width: outputCount);
    this.upstreams = UnmodifiableListView([
      for (var input = 0; input < inputCount; input++)
        addPairInterface(
          upstreams[input],
          PairRole.consumer,
          uniquify: (original) => 'upstream_${input}_$original',
        ),
    ]);
    this.downstreams = UnmodifiableListView([
      for (var output = 0; output < outputCount; output++)
        addPairInterfaceFrom(
          IrrevocableReadyValidInterface<LogicType>(
            cloneTypedPayload(downstreams[output].data),
          ),
          downstreams[output],
          PairRole.provider,
          uniquify: (original) => 'downstream_${output}_$original',
        ),
    ]);
    final matrixWidth = inputCount * outputCount;
    addOutput('grant', width: matrixWidth);
    addOutput('committed', width: matrixWidth);
    addOutput('invalidDestination', width: inputCount);
    addOutput('invalidStorageCommit', width: inputCount);
    addOutput('nonEmptyVoqs', width: matrixWidth);
    addOutput('availableVoqHeads', width: matrixWidth);

    final sliceInputs = <ReadyValidInterface<LogicType>>[];
    for (var output = 0; output < outputCount; output++) {
      final destination = this.downstreams[output];
      final sliceInput = ReadyAndValidInterface<LogicType>(
          cloneTypedPayload(destination.data, name: 'selected'));
      final sliceOutput = IrrevocableReadyValidInterface<LogicType>(
          cloneTypedPayload(destination.data, name: 'buffered'));
      ReadyValidRegisterSlice(
        clk: localClk,
        reset: localReset,
        upstream: sliceInput,
        downstream: sliceOutput,
        flush: localFlush,
        name: 'output_${output}_slice',
      );
      destination.valid <= sliceOutput.valid & ~clear;
      connectPackedPayload(destination.data, sliceOutput.data.packed);
      sliceOutput.ready <= destination.ready & ~clear;
      sliceInputs.add(sliceInput);
    }

    core = VirtualOutputQueueSwitch<LogicType>(
      clk: localClk,
      reset: localReset,
      flush: localFlush,
      outputEnable: localOutputEnable,
      enqueue: [for (final upstream in this.upstreams) upstream.valid],
      enqueueData: [for (final upstream in this.upstreams) upstream.data],
      outputServices: [for (final input in sliceInputs) input.ready],
      outputPayloads: [for (final input in sliceInputs) input.data],
      inputCapacity: inputCapacity,
      iterationCount: this.iterationCount,
      arbiterPolicy: arbiterPolicy,
      storageImplementation: storageImplementation == null
          ? null
          : _legacyStorageAdapter(
              storageImplementation,
              [for (final upstream in this.upstreams) upstream.contract],
            ),
      name: '${name}_core',
    );
    for (var input = 0; input < inputCount; input++) {
      this.upstreams[input].ready <= core.canEnqueue[input];
    }
    for (var output = 0; output < outputCount; output++) {
      sliceInputs[output].valid <= core.outputSelected[output];
      connectPackedPayload(
          sliceInputs[output].data, core.outputData[output].packed);
    }
    grant <= core.grant;
    committed <= core.committed;
    invalidDestination <= core.invalidDestination;
    invalidStorageCommit <= core.invalidStorageCommit;
    nonEmptyVoqs <= core.nonEmptyVoqs;
    availableVoqHeads <= core.availableVoqHeads;
  }

  static int _defaultIterationCount(
    List<Object> upstreams,
    List<Object> downstreams,
  ) =>
      upstreams.length < downstreams.length
          ? upstreams.length
          : downstreams.length;
}

ParallelHeadSharedMultiQueueActionFunctor<T>
    _legacyStorageAdapter<T extends Logic>(
  ParallelHeadSharedMultiQueueFunctor<T> implementation,
  List<ReadyValidContract> ingressContracts,
) {
  // The core constructs one storage instance per input, in input order.
  final contracts = ingressContracts.iterator;
  return ParallelHeadSharedMultiQueueActionFunctor(
    implementation.identity,
    ({
      required clk,
      required reset,
      required flush,
      required enqueue,
      required enqueueData,
      required dequeue,
      required dequeueQueue,
      required queueCount,
      required capacity,
      required name,
    }) {
      if (!contracts.moveNext()) {
        throw StateError('Storage constructed without an ingress contract.');
      }
      final enqueuePort = ReadyValidInterface<PoolRequest<T>>(
        enqueueData.cloneTyped(),
        contract: contracts.current,
      );
      final dequeuePort = ReadyAndValidInterface<Logic>(dequeueQueue.clone());
      enqueuePort.valid <= enqueue;
      enqueuePort.data <= enqueueData;
      dequeuePort.valid <= dequeue;
      dequeuePort.data <= dequeueQueue;
      final queue = implementation(
        clk: clk,
        reset: reset,
        flush: flush,
        enqueue: enqueuePort,
        dequeueRequest: dequeuePort,
        queueCount: queueCount,
        capacity: capacity,
        name: name,
      );
      return _LegacyQueueActions(queue, enqueuePort, dequeuePort);
    },
  );
}

class _LegacyQueueActions<T extends Logic>
    implements ParallelHeadSharedMultiQueueAction<T> {
  final ParallelHeadSharedMultiQueue<T> queue;
  final ReadyValidInterface<PoolRequest<T>> enqueue;
  final ReadyValidInterface<Logic> dequeue;

  _LegacyQueueActions(this.queue, this.enqueue, this.dequeue);

  @override
  Logic get canEnqueue => enqueue.ready;
  @override
  Logic get canDequeue => dequeue.ready;
  @override
  List<T> get queueHeads => queue.queueHeads;
  @override
  Logic get headAvailableQueues => queue.headAvailableQueues;
  @override
  Logic get dequeueAcceptedQueues => queue.dequeueAcceptedQueues;
  @override
  Logic get nonEmptyQueues => queue.nonEmptyQueues;
  @override
  Logic get headRefillPendingQueues => queue.headRefillPendingQueues;
  @override
  List<Logic> get queueOccupancies => queue.queueOccupancies;
  @override
  Logic get occupancy => queue.occupancy;
  @override
  Logic get availableCount => queue.availableCount;
  @override
  Logic get empty => queue.empty;
  @override
  Logic get full => queue.full;
  @override
  Logic get invalidEnqueueQueue => queue.invalidEnqueueQueue;
}
