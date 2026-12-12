// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// virtual_output_queue_switch.dart
// Action-driven input-queued switching with parallel virtual output queues.
//
// 2026 December 9
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Input-queued switch with protocol-independent enqueue and service actions.
///
/// Each `enqueue` offer is taken when its corresponding [canEnqueue] is high.
/// `outputServices` identifies outputs able to accept a head on this edge;
/// together with `outputEnable`, it gates matching. [outputSelected] and
/// [outputData] describe the heads selected for those services. Only selected
/// heads are dequeued and advance arbiter state. Output selections are not
/// retained: an independently stalled or irrevocable protocol needs its own
/// buffering around this core.
///
/// Reset and destructive flush suppress actions and clear the queues. Flush
/// does not reset arbiter policy state. Each input/output pair remains FIFO.
/// {@category Interconnect}
class VirtualOutputQueueSwitch<T extends Logic> extends Module {
  /// Number of physical inputs.
  final int inputCount;

  /// Number of physical outputs.
  final int outputCount;

  /// Enqueue admission for each input.
  late final List<Logic> canEnqueue;

  /// Selected payload for each output, meaningful while selected.
  late final List<T> outputData;

  /// One bit per selected and serviced output.
  Logic get outputSelected => output('outputSelected');

  /// Input-major matching grants.
  Logic get grant => output('grant');

  /// Input-major matches committed to an output service.
  Logic get committed => output('committed');

  /// One bit per input offering an invalid destination.
  Logic get invalidDestination => output('invalidDestination');

  /// One bit per input with a selected head that did not dequeue.
  Logic get invalidStorageCommit => output('invalidStorageCommit');

  /// Input-major bitmap of non-empty virtual queues.
  Logic get nonEmptyVoqs => output('nonEmptyVoqs');

  /// Input-major bitmap of serviceable queue heads.
  Logic get availableVoqHeads => output('availableVoqHeads');

  /// Creates a protocol-independent VOQ switch.
  VirtualOutputQueueSwitch({
    required Logic clk,
    required Logic reset,
    required List<Logic> enqueue,
    required List<PoolRequest<T>> enqueueData,
    required List<Logic> outputServices,
    required List<T> outputPayloads,
    required int inputCapacity,
    int? iterationCount,
    IterativeBipartiteArbiterPolicy arbiterPolicy =
        IterativeBipartiteArbiterPolicy.iSlip,
    ParallelHeadSharedMultiQueueActionFunctor<T>? storageImplementation,
    Logic? flush,
    Logic? outputEnable,
    super.name = 'virtual_output_queue_switch',
  })  : inputCount = enqueue.length,
        outputCount = outputServices.length,
        super(
          definitionName: schemaQualifiedDefinitionName(
            'VirtualOutputQueueSwitch_I${enqueue.length}_'
            'O${outputServices.length}_C${inputCapacity}_'
            'N${iterationCount ?? _defaultIterations(
                  enqueue.length,
                  outputServices.length,
                )}_'
            '${arbiterPolicy.name}_'
            '${storageImplementation?.identity ?? 'registerLinkedCachedHeads'}_'
            '${flush == null ? 'NoFlush' : 'Flush'}_'
            '${outputEnable == null ? 'All' : 'Enabled'}_',
            [...enqueueData, ...outputPayloads],
          ),
        ) {
    final iterations =
        iterationCount ?? _defaultIterations(inputCount, outputCount);
    if (inputCount < 1 ||
        outputCount < 1 ||
        inputCapacity < 1 ||
        iterations < 1 ||
        enqueueData.length != inputCount ||
        outputPayloads.length != outputCount) {
      throw ArgumentError('Switch dimensions and list lengths are invalid.');
    }
    if ([...enqueue, ...outputServices].any((action) => action.width != 1)) {
      throw ArgumentError('Every switch action must be one bit.');
    }
    if (enqueueData.any((data) => data.poolCount != outputCount)) {
      throw ArgumentError('Every ingress pool count must equal output count.');
    }
    if (!rohdPayloadsCompatible([
      ...enqueueData.map((data) => data.data),
      ...outputPayloads,
    ], allowRenamedClones: true)) {
      throw ArgumentError(
        'Every ingress and egress payload must be compatible.',
      );
    }
    if (outputEnable != null && outputEnable.width != outputCount) {
      throw ArgumentError('outputEnable must have one bit per output.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localFlush = flush == null ? Const(0) : addInput('flush', flush);
    final clear = localReset | localFlush;
    final localEnable = outputEnable == null
        ? Const(-1, width: outputCount)
        : addInput('outputEnable', outputEnable, width: outputCount);
    final localEnqueue = [
      for (var input = 0; input < inputCount; input++)
        addInput('enqueue_$input', enqueue[input]),
    ];
    final localData = [
      for (var input = 0; input < inputCount; input++)
        addTypedInput('enqueueData_$input', enqueueData[input]),
    ];
    final localServices = [
      for (var output = 0; output < outputCount; output++)
        addInput('outputService_$output', outputServices[output]),
    ];
    canEnqueue = UnmodifiableListView([
      for (var input = 0; input < inputCount; input++)
        addOutput('canEnqueue_$input'),
    ]);
    outputData = UnmodifiableListView([
      for (var output = 0; output < outputCount; output++)
        addTypedPayloadOutput(
          this,
          'outputData_$output',
          outputPayloads[output],
        ),
    ]);
    final matrixWidth = inputCount * outputCount;
    addOutput('outputSelected', width: outputCount);
    addOutput('grant', width: matrixWidth);
    addOutput('committed', width: matrixWidth);
    addOutput('invalidDestination', width: inputCount);
    addOutput('invalidStorageCommit', width: inputCount);
    addOutput('nonEmptyVoqs', width: matrixWidth);
    addOutput('availableVoqHeads', width: matrixWidth);

    final builder =
        storageImplementation ?? cachedHeadSharedMultiQueueCoreFunctor<T>();
    final dequeueActions = [
      for (var input = 0; input < inputCount; input++)
        Logic(name: '${name}_dequeue_$input'),
    ];
    final dequeueQueues = [
      for (var input = 0; input < inputCount; input++)
        Logic(
          name: '${name}_selected_output_$input',
          width: outputCount <= 1 ? 1 : (outputCount - 1).bitLength,
        ),
    ];
    final queues = [
      for (var input = 0; input < inputCount; input++)
        builder(
          clk: localClk,
          reset: localReset,
          flush: clear,
          enqueue: localEnqueue[input],
          enqueueData: localData[input],
          dequeue: dequeueActions[input],
          dequeueQueue: dequeueQueues[input],
          queueCount: outputCount,
          capacity: inputCapacity,
          name: '${name}_input_${input}_voqs',
        ),
    ];
    for (var input = 0; input < inputCount; input++) {
      canEnqueue[input] <= queues[input].canEnqueue;
    }

    final requestBits = [
      for (var input = 0; input < inputCount; input++)
        for (var output = 0; output < outputCount; output++)
          queues[input].headAvailableQueues[output] &
              localEnable[output] &
              localServices[output] &
              ~clear,
    ];
    final requests = requestBits.reversed.toList(growable: false).concat();
    final committedMatrix = Logic(
      name: '${name}_committed',
      width: matrixWidth,
    );
    final arbiter = IterativeBipartiteArbiter(
      clk: localClk,
      reset: localReset,
      requests: requests,
      committed: committedMatrix,
      inputCount: inputCount,
      outputCount: outputCount,
      iterationCount: iterations,
      policy: arbiterPolicy,
      name: '${name}_arbiter',
    );
    grant <= arbiter.grant;
    committed <= committedMatrix;
    final commitBits = <Logic>[];
    for (var input = 0; input < inputCount; input++) {
      Logic selectedOutput = Const(0, width: dequeueQueues[input].width);
      Logic dequeue = Const(0);
      for (var output = 0; output < outputCount; output++) {
        final commit =
            arbiter.grant[input * outputCount + output] & localServices[output];
        commitBits.add(commit);
        dequeue = dequeue | commit;
        selectedOutput = mux(
          commit,
          Const(output, width: selectedOutput.width),
          selectedOutput,
        );
      }
      dequeueActions[input] <= dequeue;
      dequeueQueues[input] <= selectedOutput;
    }
    committedMatrix <= commitBits.reversed.toList(growable: false).concat();

    final selectedOutputs = <Logic>[];
    for (var output = 0; output < outputCount; output++) {
      Logic selected = Const(0);
      var selectedData = queues.first.queueHeads[output].packed;
      for (var input = inputCount - 1; input >= 0; input--) {
        final choice = arbiter.grant[input * outputCount + output];
        selected = selected | choice;
        selectedData = mux(
          choice,
          queues[input].queueHeads[output].packed,
          selectedData,
        );
      }
      selectedOutputs.add(selected);
      connectPackedPayload(outputData[output], selectedData);
    }
    outputSelected <= selectedOutputs.rconcat();
    invalidDestination <=
        queues.map((queue) => queue.invalidEnqueueQueue).toList().rconcat();
    invalidStorageCommit <=
        [
          for (var input = 0; input < inputCount; input++)
            dequeueActions[input] & ~queues[input].canDequeue,
        ].rconcat();
    nonEmptyVoqs <=
        [
          for (final queue in queues)
            for (var output = 0; output < outputCount; output++)
              queue.nonEmptyQueues[output],
        ].reversed.toList(growable: false).concat();
    availableVoqHeads <=
        [
          for (final queue in queues)
            for (var output = 0; output < outputCount; output++)
              queue.headAvailableQueues[output],
        ].reversed.toList(growable: false).concat();
  }

  static int _defaultIterations(int inputs, int outputs) =>
      inputs < outputs ? inputs : outputs;
}
