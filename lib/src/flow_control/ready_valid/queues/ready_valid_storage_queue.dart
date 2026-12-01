// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_storage_queue.dart
// Ready/valid queue with a late-bound storage implementation.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Requested shape and behavior for [ReadyValidStorageQueue] storage.
class ReadyValidStorageQueueRequest {
  /// Width of one retained item.
  final int dataWidth;

  /// Number of entries requested from the core storage implementation.
  final int depth;

  /// Requested registered storage-output latency.
  final int requestedOutputLatency;

  /// Creates a storage queue request.
  ReadyValidStorageQueueRequest(
      {required this.dataWidth,
      required this.depth,
      required this.requestedOutputLatency}) {
    if (dataWidth < 1 || depth < 1 || requestedOutputLatency < 1) {
      throw ArgumentError('Data width, depth, and requested output latency '
          'must be positive.');
    }
  }
}

/// Effective capacity and timing of a storage queue implementation.
class ReadyValidStorageQueueContract {
  /// Total entries retained by the implementation and its internal pipelines.
  final int capacity;

  /// Accepted-input to offered-output latency without backpressure.
  final int minimumOutputLatency;

  /// Implementation-specific resolved details, if any.
  ///
  /// Generic queue composition does not interpret this value.
  final Object? implementationDetails;

  /// Creates a resolved storage contract.
  const ReadyValidStorageQueueContract(
      {required this.capacity,
      required this.minimumOutputLatency,
      this.implementationDetails});

  /// Returns implementation-specific details when they have type [DetailType].
  DetailType? detailsAs<DetailType>() {
    final details = implementationDetails;
    return details is DetailType ? details : null;
  }
}

/// Builds the storage portion of a [ReadyValidStorageQueue].
typedef ReadyValidStorageQueueBuilder<LogicType extends Logic> = void Function({
  required Logic clk,
  required Logic reset,
  required Logic flush,
  required ReadyValidInterface<LogicType> upstream,
  required ReadyValidInterface<LogicType> downstream,
  required int depth,
  required int requestedOutputLatency,
  required String name,
});

/// Resolves the effective contract for a storage queue request.
typedef ReadyValidStorageQueueResolver = ReadyValidStorageQueueContract
    Function(ReadyValidStorageQueueRequest request);

/// A late-bound storage queue implementation.
class ReadyValidStorageQueueFunctor<LogicType extends Logic> {
  final Function _build;
  final ReadyValidStorageQueueResolver _resolve;

  /// Stable SystemVerilog-safe implementation identity.
  final String identity;

  /// Creates a storage queue implementation descriptor.
  const ReadyValidStorageQueueFunctor(
      {required this.identity,
      required ReadyValidStorageQueueResolver resolve,
      required ReadyValidStorageQueueBuilder<LogicType> build})
      : _resolve = resolve,
        _build = build;

  /// Resolves [request] without instantiating hardware.
  ReadyValidStorageQueueBinding<LogicType> resolve(
      ReadyValidStorageQueueRequest request) {
    if (!RegExp(r'^[A-Za-z][A-Za-z0-9_]*$').hasMatch(identity)) {
      throw ArgumentError.value(identity, 'identity',
          'Must be a valid SystemVerilog identifier fragment.');
    }
    final contract = _resolve(request);
    if (contract.capacity < request.depth ||
        contract.minimumOutputLatency < 1) {
      throw StateError('Storage implementation $identity returned an invalid '
          'capacity or latency contract.');
    }
    return ReadyValidStorageQueueBinding._(this, request, contract);
  }
}

/// A resolved storage queue implementation.
class ReadyValidStorageQueueBinding<LogicType extends Logic> {
  /// Implementation that owns this binding.
  final ReadyValidStorageQueueFunctor<LogicType> implementation;

  /// Request from which this binding was resolved.
  final ReadyValidStorageQueueRequest request;

  /// Effective capacity and timing contract.
  final ReadyValidStorageQueueContract contract;

  ReadyValidStorageQueueBinding._(
      this.implementation, this.request, this.contract);

  /// Stable implementation identity.
  String get identity => implementation.identity;

  /// Instantiates this binding on compatible ready/valid interfaces.
  void instantiate(
      {required Logic clk,
      required Logic reset,
      required Logic flush,
      required ReadyValidInterface<LogicType> upstream,
      required ReadyValidInterface<LogicType> downstream,
      required String name}) {
    if (upstream.data.width != request.dataWidth ||
        downstream.data.width != request.dataWidth) {
      throw ArgumentError('Bound queue interfaces do not match the resolved '
          'storage request.');
    }
    if (!rohdPayloadsCompatible([upstream.data, downstream.data],
        ignoreConstantNames: true)) {
      throw ArgumentError('Bound queue payload schemas must be compatible.');
    }
    final build =
        implementation._build as ReadyValidStorageQueueBuilder<LogicType>;
    build(
        clk: clk,
        reset: reset,
        flush: flush,
        upstream: upstream,
        downstream: downstream,
        depth: request.depth,
        requestedOutputLatency: request.requestedOutputLatency,
        name: name);
  }
}

/// Creates queue storage selected by [MemoryConfiguration].
///
/// The response buffer turns raw unbackpressured memory responses into an
/// irrevocable stream, so this controller works with flop-backed storage,
/// behavioral SRAM models, inferred memories, and external macros.
/// [maximumOutstandingReads] selects a bounded read-ahead window and defaults
/// to one for conservative compatibility.
ReadyValidStorageQueueFunctor<LogicType>
    readyValidSynchronousMemoryStorageQueueImplementation<
            LogicType extends Logic>(
        {SynchronousMemoryFunctor? memoryFunctor,

        /// Logical backing policy used when an implementation is omitted.
        MemoryConfiguration? memoryConfiguration,

        /// Same-address collision behavior required from the memory.
        SynchronousRamReadUnderWrite readUnderWrite =
            SynchronousRamReadUnderWrite.undefined,

        /// Maximum raw reads that may await a response or remain buffered.
        int maximumOutstandingReads = 1}) {
  if (maximumOutstandingReads < 1) {
    throw ArgumentError.value(maximumOutstandingReads,
        'maximumOutstandingReads', 'Must be positive.');
  }
  final configuration = resolveMemoryConfiguration(memoryConfiguration);
  final implementationIdentity =
      memoryFunctor?.identity ?? configuration.implementationIdentity;
  return ReadyValidStorageQueueFunctor<LogicType>(
      identity: 'synchronous_${implementationIdentity}_'
          'O${maximumOutstandingReads}_U${readUnderWrite.name}',
      resolve: (request) {
        final addressWidth = max(1, request.depth.log2Ceil);
        final memoryRequest = SynchronousMemoryRequest(
            dataWidth: request.dataWidth,
            addrWidth: addressWidth,
            depth: request.depth,
            writePortCount: 1,
            readPortCount: 1,
            maskedWritePorts: const [false],
            readLatency: request.requestedOutputLatency,
            readUnderWrite: readUnderWrite);
        final memoryBinding = memoryFunctor?.resolve(memoryRequest) ??
            configuration.resolve(memoryRequest);
        return ReadyValidStorageQueueContract(
            capacity: request.depth + maximumOutstandingReads,
            minimumOutputLatency: memoryBinding.contract.readLatency + 1,
            implementationDetails: memoryBinding.contract);
      },
      build: (
          {required clk,
          required reset,
          required flush,
          required upstream,
          required downstream,
          required depth,
          required requestedOutputLatency,
          required name}) {
        final storageReset = (reset | flush).named('${name}_storage_reset');
        final addressWidth = max(1, depth.log2Ceil);
        final write = DataPortInterface(upstream.data.width, addressWidth);
        final read = SynchronousReadDataPortInterface(
          upstream.data.width,
          addressWidth,
        );
        final responseData = cloneInterfacePayload(upstream.data);
        responseData <= read.data;
        final responseBuffer = MemoryFrontBuffer<LogicType>(
          clk: clk,
          reset: storageReset,
          responseValid: read.valid,
          responseData: responseData,
          downstream: downstream,
          depth: maximumOutstandingReads,
          name: '${name}_response_buffer',
        );
        final countWidth = max(1, (depth + 1).log2Ceil);
        final memoryCount =
            Logic(name: '${name}_memory_count', width: countWidth);
        final readPointer =
            Logic(name: '${name}_read_pointer', width: addressWidth);
        final writePointer =
            Logic(name: '${name}_write_pointer', width: addressWidth);
        final readRequest = Logic(name: '${name}_read_request');
        final readLimiter = OutstandingRequestLimiter(
          clk: clk,
          reset: storageReset,
          requestRequested: readRequest,
          responseValid: read.valid,
          maximumOutstanding: maximumOutstandingReads,
          name: '${name}_read_limiter',
        );
        final responseCountWidth = max(
          responseBuffer.occupancy.width,
          readLimiter.outstanding.width,
        );
        final bufferedOrOutstanding =
            (responseBuffer.occupancy.zeroExtend(responseCountWidth + 1) +
                    readLimiter.outstanding.zeroExtend(responseCountWidth + 1))
                .named('${name}_buffered_or_outstanding');
        final canReserveResponse =
            (bufferedOrOutstanding.lt(maximumOutstandingReads) |
                    downstream.accepted)
                .named('${name}_can_reserve_response');
        readRequest <= memoryCount.neq(0) & canReserveResponse;
        final readIssue = readLimiter.requestIssued;
        upstream.ready <= memoryCount.lt(Const(depth, width: countWidth));
        write.en <= upstream.accepted;
        write.addr <= writePointer;
        write.data <= upstream.data;
        read.en <= readIssue;
        read.addr <= readPointer;

        final memoryRequest = SynchronousMemoryRequest(
            dataWidth: upstream.data.width,
            addrWidth: addressWidth,
            depth: depth,
            writePortCount: 1,
            readPortCount: 1,
            maskedWritePorts: const [false],
            readLatency: requestedOutputLatency,
            readUnderWrite: readUnderWrite);
        final memoryBinding = memoryFunctor?.resolve(memoryRequest) ??
            configuration.resolve(memoryRequest);
        final instantiateMemory = memoryBinding.instantiate;
        instantiateMemory(
            clk: clk,
            reset: storageReset,
            writePorts: [write],
            readPorts: [read],
            name: '${name}_memory');

        final lastAddress = Const(depth - 1, width: addressWidth);
        final nextReadPointer = mux(
          readPointer.eq(lastAddress),
          Const(0, width: addressWidth),
          readPointer + 1,
        ).named('${name}_next_read_pointer');
        final nextWritePointer = mux(
          writePointer.eq(lastAddress),
          Const(0, width: addressWidth),
          writePointer + 1,
        ).named('${name}_next_write_pointer');
        Sequential(clk, reset: storageReset, resetValues: {
          memoryCount: 0,
          readPointer: 0,
          writePointer: 0,
        }, [
          If(upstream.accepted & ~readIssue, then: [
            memoryCount < memoryCount + 1,
          ]),
          If(~upstream.accepted & readIssue, then: [
            memoryCount < memoryCount - 1,
          ]),
          If(upstream.accepted, then: [writePointer < nextWritePointer]),
          If(readIssue, then: [readPointer < nextReadPointer]),
        ]);
      });
}

/// Builds portable registered storage for [ReadyValidStorageQueue].
///
/// This is the default late binding. It is deliberately expressed with public
/// ready/valid components; target flows can replace it with a builder that
/// instantiates an inferred SRAM or external macro with the same contract.
void _readyValidPortableStorageQueueBuilder<LogicType extends Logic>({
  required Logic clk,
  required Logic reset,
  required Logic flush,
  required ReadyValidInterface<LogicType> upstream,
  required ReadyValidInterface<LogicType> downstream,
  required int depth,
  required int requestedOutputLatency,
  required String name,
}) {
  final queueOutput =
      ReadyAndValidInterface<LogicType>(cloneInterfacePayload(upstream.data));
  ReadyValidQueue<LogicType>(
      clk: clk,
      reset: reset,
      flush: flush,
      upstream: upstream,
      downstream: queueOutput,
      depth: depth,
      name: '${name}_queue');
  if (requestedOutputLatency == 1) {
    downstream.valid <= queueOutput.valid;
    downstream.data <= queueOutput.data;
    queueOutput.ready <= downstream.ready;
  } else {
    ReadyValidElasticPipeline<LogicType>(
        clk: clk,
        reset: reset | flush,
        upstream: queueOutput,
        downstream: downstream,
        depth: requestedOutputLatency - 1,
        name: '${name}_read_latency');
  }
}

/// Creates portable register-backed FIFO storage.
ReadyValidStorageQueueFunctor<LogicType>
    readyValidPortableStorageQueueImplementation<LogicType extends Logic>() =>
        ReadyValidStorageQueueFunctor<LogicType>(
            identity: 'portableRegisters',
            resolve: (request) => ReadyValidStorageQueueContract(
                capacity:
                    request.depth + max(0, request.requestedOutputLatency - 1),
                minimumOutputLatency: request.requestedOutputLatency),
            build: _readyValidPortableStorageQueueBuilder<LogicType>);

/// A ready/valid queue with late-bound core storage and output staging.
///
/// The queue accepts one upstream item and retires one downstream item per
/// cycle. [requestedStorageLatency] is the output latency requested from the
/// selected core storage implementation. [minimumOutputLatency] reports the
/// resolved accepted-input to offered-output latency, including
/// [outputBufferDepth].
/// [occupancy] and [capacity] include implementation-owned response slots and
/// the outer output buffer; watermarks apply to that resolved total.
///
/// The public interface deliberately specifies transaction behavior rather
/// than a backing architecture. The [storageImplementation] constructor
/// argument is a late-bound implementation seam whose default is portable
/// registered RTL.
/// {@category Memory}
class ReadyValidStorageQueue<LogicType extends Logic> extends Module
    implements ReadyValidStorageStatus {
  /// Number of entries requested from the core storage implementation.
  final int storageDepth;

  /// Output latency requested from the selected core storage implementation.
  final int requestedStorageLatency;

  /// Number of elastic stages after core storage.
  final int outputBufferDepth;

  /// Selected core-storage implementation.
  final ReadyValidStorageQueueFunctor<LogicType> storageImplementation;

  /// Resolved core-storage capacity and timing.
  final ReadyValidStorageQueueBinding<LogicType> storageBinding;

  /// Minimum accepted-input to offered-output latency without backpressure.
  int get minimumOutputLatency =>
      storageBinding.contract.minimumOutputLatency + outputBufferDepth;

  /// Resolved implementation-specific details, if supplied by the binding.
  Object? get implementationDetails =>
      storageBinding.contract.implementationDetails;

  /// Total capacity, including storage and output stages.
  @override
  final int capacity;

  /// Occupancy at or above this value asserts [almostFull].
  final int almostFullThreshold;

  /// Occupancy at or below this value asserts [almostEmpty].
  final int almostEmptyThreshold;

  /// Upstream interface accepted by this queue.
  late final ReadyValidInterface<LogicType> upstream;

  /// Irrevocable downstream output interface.
  late final IrrevocableReadyValidInterface<LogicType> downstream;

  /// Total number of retained entries.
  @override
  Logic get occupancy => output('occupancy');

  /// High when no entry is retained.
  @override
  Logic get empty => output('empty');

  /// High when every storage or output-buffer slot is retained.
  @override
  Logic get full => output('full');

  /// High when [occupancy] is at least [almostFullThreshold].
  Logic get almostFull => output('almostFull');

  /// High when [occupancy] is at most [almostEmptyThreshold].
  Logic get almostEmpty => output('almostEmpty');

  /// Optional synchronous flush input that discards all retained entries.
  late final Logic flush;

  /// Creates a queue from a resolved storage implementation.
  factory ReadyValidStorageQueue(
      {required Logic clk,
      required Logic reset,
      required ReadyValidInterface<LogicType> upstream,
      required ReadyValidInterface<LogicType> downstream,
      required int storageDepth,
      int requestedStorageLatency = 1,
      int outputBufferDepth = 1,
      ReadyValidStorageQueueFunctor<LogicType>? storageImplementation,
      int? almostFullThreshold,
      int? almostEmptyThreshold,
      Logic? flush,
      String name = 'ready_valid_storage_queue'}) {
    if (storageDepth < 1 ||
        requestedStorageLatency < 1 ||
        outputBufferDepth < 0) {
      throw ArgumentError('storageDepth and requestedStorageLatency must be '
          'positive; outputBufferDepth must not be negative.');
    }
    final selectedStorage = storageImplementation ??
        readyValidPortableStorageQueueImplementation<LogicType>();
    final storageBinding = selectedStorage.resolve(
        ReadyValidStorageQueueRequest(
            dataWidth: upstream.data.width,
            depth: storageDepth,
            requestedOutputLatency: requestedStorageLatency));
    final resolvedFullThreshold = almostFullThreshold ??
        storageBinding.contract.capacity + outputBufferDepth;
    return ReadyValidStorageQueue<LogicType>._(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        storageDepth: storageDepth,
        requestedStorageLatency: requestedStorageLatency,
        outputBufferDepth: outputBufferDepth,
        storageImplementation: selectedStorage,
        storageBinding: storageBinding,
        almostFullThreshold: almostFullThreshold,
        almostEmptyThreshold: almostEmptyThreshold,
        flush: flush,
        name: name,
        definitionName: 'ReadyValidStorageQueue_D${storageDepth}_'
            'L${requestedStorageLatency}_B${outputBufferDepth}_'
            'S${selectedStorage.identity}_'
            'AF${resolvedFullThreshold}_'
            'AE${almostEmptyThreshold ?? 0}_'
            '${flush == null ? 'NoFlush' : 'Flush'}_${upstream.data.name}_'
            '${payloadShapesIdentity([upstream.data, downstream.data])}');
  }

  ReadyValidStorageQueue._(
      {required Logic clk,
      required Logic reset,
      required ReadyValidInterface<LogicType> upstream,
      required ReadyValidInterface<LogicType> downstream,
      required this.storageDepth,
      required this.requestedStorageLatency,
      required this.outputBufferDepth,
      required this.storageImplementation,
      required this.storageBinding,
      required String name,
      required String definitionName,
      int? almostFullThreshold,
      int? almostEmptyThreshold,
      Logic? flush})
      : capacity = storageBinding.contract.capacity + outputBufferDepth,
        almostFullThreshold = almostFullThreshold ??
            storageBinding.contract.capacity + outputBufferDepth,
        almostEmptyThreshold = almostEmptyThreshold ?? 0,
        super(definitionName: definitionName, name: name) {
    if (this.almostFullThreshold < 0 ||
        this.almostFullThreshold > capacity ||
        this.almostEmptyThreshold < 0 ||
        this.almostEmptyThreshold > capacity) {
      throw ArgumentError('Watermarks must be within the total capacity.');
    }
    if (!rohdPayloadsCompatible([upstream.data, downstream.data],
        ignoreConstantNames: true)) {
      throw ArgumentError(
          'Queue input and output payloads must be compatible.');
    }
    upstream.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    downstream.requireConsumerComposableWith(ReadyValidContract.irrevocable,
        providerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.flush = flush == null ? Const(0) : addInput('flush', flush);
    final storageReset =
        (localReset | this.flush).named('${name}_storage_reset');
    this.upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    this.downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<LogicType>(
          cloneInterfacePayload(downstream.data)),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );
    final countWidth = max(1, (capacity + 1).log2Ceil);
    addOutput('occupancy', width: countWidth);
    addOutput('empty');
    addOutput('full');
    addOutput('almostFull');
    addOutput('almostEmpty');

    final storageInput =
        ReadyAndValidInterface<LogicType>(this.upstream.data.cloneTyped());
    final storageOutput =
        ReadyAndValidInterface<LogicType>(this.upstream.data.cloneTyped());
    storageBinding.instantiate(
        clk: localClk,
        reset: localReset,
        flush: this.flush,
        upstream: storageInput,
        downstream: storageOutput,
        name: '${name}_storage');
    storageInput.valid <= this.upstream.valid & ~this.flush;
    storageInput.data <= this.upstream.data;
    this.upstream.ready <= storageInput.ready & ~this.flush;

    if (outputBufferDepth == 0) {
      this.downstream.valid <= storageOutput.valid;
      this.downstream.data <= storageOutput.data;
      storageOutput.ready <= this.downstream.ready;
    } else {
      ReadyValidElasticPipeline<LogicType>(
          clk: localClk,
          reset: storageReset,
          upstream: storageOutput,
          downstream: this.downstream,
          depth: outputBufferDepth,
          name: '${name}_front_buffer');
    }

    final inputAccepted = this.upstream.accepted;
    final outputAccepted = this.downstream.accepted;
    final inputOnlyAccepted =
        (inputAccepted & ~outputAccepted).named('${name}_input_only_accepted');
    final outputOnlyAccepted =
        (~inputAccepted & outputAccepted).named('${name}_output_only_accepted');
    empty <= occupancy.eq(0);
    full <= occupancy.eq(capacity);
    almostFull <=
        occupancy.gte(Const(this.almostFullThreshold, width: countWidth));
    almostEmpty <=
        occupancy.lte(Const(this.almostEmptyThreshold, width: countWidth));
    Sequential(localClk, reset: storageReset, resetValues: {
      occupancy: 0
    }, [
      If(inputOnlyAccepted, then: [occupancy < occupancy + 1]),
      If(outputOnlyAccepted, then: [occupancy < occupancy - 1]),
    ]);
  }
}
