// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_port_arbiter.dart
// Bounded 1R1W synchronous-memory arbitration.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';
import 'dart:math';

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

SynchronousMemoryFunctor _selectMemoryPortArbiterFunctor(
  MemoryConfiguration? configuration, {
  required int dataWidth,
  required int addrWidth,
  required int depth,
  required int readLatency,
  required SynchronousRamReadUnderWrite readUnderWrite,
}) {
  final request = SynchronousMemoryRequest(
    dataWidth: dataWidth,
    addrWidth: addrWidth,
    entryCount: depth,
    writePortCount: 1,
    readPortCount: 1,
    maskedWritePorts: const [false],
    readLatency: readLatency,
    readUnderWrite: readUnderWrite,
  );
  return resolveMemoryConfiguration(configuration).selectFunctor(request);
}

/// Marks the scheduled clients in a definition name, as `S` among `R`.
String _scheduledClientsSuffix(
    int clientCount, List<StaticOrRuntimeParameter>? consumeResponses) {
  final retained = [
    for (var client = 0; client < clientCount; client++)
      consumeResponses != null &&
          client < consumeResponses.length &&
          transferIsRetained(consumeResponses[client]),
  ];
  return retained.contains(false)
      ? '_T${retained.map((retains) => retains ? 'R' : 'S').join()}'
      : '';
}

String _memoryPortArbiterMemoryIdentity(
  SynchronousMemoryFunctor? memoryFunctor,
  MemoryConfiguration? configuration, {
  required int dataWidth,
  required int addrWidth,
  required int depth,
  required int readLatency,
  required SynchronousRamReadUnderWrite readUnderWrite,
}) =>
    (memoryFunctor ??
            _selectMemoryPortArbiterFunctor(
              configuration,
              dataWidth: dataWidth,
              addrWidth: addrWidth,
              depth: depth,
              readLatency: readLatency,
              readUnderWrite: readUnderWrite,
            ))
        .identity;

/// One logical write request to [ReadyValidMemoryPortArbiter].
///
/// Use [MemoryWriteRequest.typed] to carry a structured word; [data] then
/// preserves that schema.
/// {@category Memory}
class MemoryWriteRequest<LogicType extends Logic> extends LogicStructure {
  /// Address to write.
  Logic get addr => elements[0];

  /// Data to write.
  LogicType get data => elements[1] as LogicType;

  /// Creates a write request shape with a packed word.
  MemoryWriteRequest({
    required int dataWidth,
    required int addrWidth,
    String name = 'synchronousMemoryWriteRequest',
  }) : super([
          Logic(name: 'addr', width: addrWidth),
          Logic(name: 'data', width: dataWidth),
        ], name: name) {
    if (LogicType != Logic) {
      throw ArgumentError(
          'Use MemoryWriteRequest.typed for a specialized payload type.');
    }
  }

  /// Creates a write request whose [data] preserves the schema of [data].
  ///
  /// [data] is a schema, not a driver.
  MemoryWriteRequest.typed(
    LogicType data, {
    required int addrWidth,
    String name = 'synchronousMemoryWriteRequest',
  }) : super([
          Logic(name: 'addr', width: addrWidth),
          cloneTypedPayload(data, name: 'data'),
        ], name: name);

  MemoryWriteRequest._clone(MemoryWriteRequest<LogicType> original,
      {String? name})
      : super([
          original.addr.clone(),
          cloneTypedPayload(original.data, name: original.data.name),
        ], name: name ?? original.name);

  @override
  MemoryWriteRequest<LogicType> clone({String? name}) =>
      MemoryWriteRequest<LogicType>._clone(this, name: name);
}

/// Scheduling policy for [ReadyValidMemoryPortArbiter].
enum MemoryArbitrationPolicy {
  /// Selects the lowest-index eligible client on each port every cycle.
  fixedPriority
}

/// Protocol-neutral action core shared by [ReadyValidMemoryPortArbiter].
///
/// Each client offers a read with `readOffers` and `readAddresses` and a
/// write with `writeOffers` and `writeRequests`. [readAccepted] and
/// [writeAccepted] report the offers that the fixed-priority scheduler
/// accepts this cycle. Responses keep the declared schema of
/// `responseSchema`; write data must share that schema.
///
/// How each client receives its responses is chosen when the core is
/// generated, by that client's entry in `consumeResponses`:
///
/// - With a runtime control, [responseAvailable] and [responseData] hold the
///   client's oldest response stable until that action consumes it. A read
///   is accepted only when the client can reserve a slot in its own
///   [responseBufferDepth]-deep response buffer, so a client that stops
///   consuming cannot overflow the shared memory response path. A response
///   is first presented one cycle after the memory returns it.
/// - With the control fixed true, or `consumeResponses` omitted, the client
///   is scheduled: it takes every response in the cycle the memory returns
///   it, [readLatency] cycles after its read is accepted. No response
///   buffer, reservation, or `consumeResponse` input is generated for that
///   client, and only [maximumOutstandingReads] bounds its reads.
/// {@category Memory}
class MemoryPortArbiter<LogicType extends Logic> extends Module {
  /// Width of one memory word.
  final int dataWidth;

  /// Width of one memory address.
  final int addrWidth;

  /// Number of physical memory entries.
  final int depth;

  /// Fixed latency of the bound backing memory.
  final int readLatency;

  /// Maximum raw responses awaiting return.
  final int maximumOutstandingReads;

  /// Per-client response-buffer capacity.
  final int responseBufferDepth;

  /// Arbitration policy on each physical port.
  final MemoryArbitrationPolicy policy;

  /// Required same-address read/write behavior of the backing memory.
  final SynchronousRamReadUnderWrite readUnderWrite;

  /// Backing 1R1W synchronous-memory implementation.
  late final SynchronousMemoryFunctor memoryFunctor;

  /// Resolved physical-memory implementation and effective timing.
  late final SynchronousMemoryBinding memoryBinding;

  /// Per-client read acceptance.
  late final List<Logic> readAccepted;

  /// Per-client write acceptance.
  late final List<Logic> writeAccepted;

  /// High while a client's response is presented.
  late final List<Logic> responseAvailable;

  /// Each client's presented response.
  late final List<LogicType> responseData;

  /// For each client, whether its responses are retained until a runtime
  /// `consumeResponses` action.
  late final List<bool> retainsResponse;

  /// Number of raw reads awaiting a memory response.
  Logic get outstandingReads => output('outstandingReads');

  /// High when the raw memory returned a response without an owner.
  Logic get unexpectedResponse => output('unexpectedResponse');

  /// High when a client response buffer could not retain its routed response.
  ///
  /// Null when no client retains its responses, since no buffer exists.
  Logic? get responseOverflow => tryOutput('responseOverflow');

  /// Creates a bounded 1R1W memory port arbitration core.
  MemoryPortArbiter({
    required Logic clk,
    required Logic reset,
    required List<Logic> readOffers,
    required List<Logic> readAddresses,
    required List<Logic> writeOffers,
    required List<MemoryWriteRequest<LogicType>> writeRequests,
    required LogicType responseSchema,
    required this.depth,
    required this.maximumOutstandingReads,
    List<StaticOrRuntimeParameter>? consumeResponses,
    SynchronousMemoryFunctor? memoryFunctor,
    MemoryConfiguration? memoryConfiguration,
    this.readLatency = 1,
    this.responseBufferDepth = 1,
    this.policy = MemoryArbitrationPolicy.fixedPriority,
    this.readUnderWrite = SynchronousRamReadUnderWrite.readFirst,
    super.name = 'memory_port_arbiter',
  })  : dataWidth = responseSchema.width,
        addrWidth = readAddresses.isEmpty ? 0 : readAddresses.first.width,
        super(
          definitionName: schemaQualifiedDefinitionName(
            'MemoryPortArbiter_R${readOffers.length}'
            '_W${writeOffers.length}_D$depth'
            '_A${readAddresses.isEmpty ? 0 : readAddresses.first.width}'
            '_L${readLatency}_M$maximumOutstandingReads'
            '_B${responseBufferDepth}_P${policy.name}'
            '_U${readUnderWrite.name}_S${_memoryPortArbiterMemoryIdentity(
              memoryFunctor,
              memoryConfiguration,
              dataWidth: responseSchema.width,
              addrWidth: readAddresses.isEmpty ? 0 : readAddresses.first.width,
              depth: depth,
              readLatency: readLatency,
              readUnderWrite: readUnderWrite,
            )}${_scheduledClientsSuffix(readOffers.length, consumeResponses)}_',
            [responseSchema, ...writeRequests.map((request) => request.data)],
          ),
        ) {
    final clientCount = readOffers.length;
    if (clientCount == 0) {
      throw ArgumentError('At least one read client is required.');
    }
    if (readAddresses.length != clientCount ||
        (consumeResponses != null && consumeResponses.length != clientCount)) {
      throw ArgumentError(
          'Every read client requires an address and a response consumer.');
    }
    final consumeControls = [
      for (var client = 0; client < clientCount; client++)
        resolveTransferControl(consumeResponses?[client],
            name: 'consumeResponse_$client'),
    ];
    retainsResponse = UnmodifiableListView(
        consumeControls.map((control) => control.isRuntime).toList());
    if (writeOffers.length != writeRequests.length) {
      throw ArgumentError('Every write offer requires one write request.');
    }
    if (depth < 1 || readLatency < 1 || maximumOutstandingReads < 1) {
      throw ArgumentError(
          'depth, readLatency, and maximumOutstandingReads must be positive.');
    }
    if (responseBufferDepth < 1) {
      throw ArgumentError.value(
          responseBufferDepth, 'responseBufferDepth', 'Must be positive.');
    }
    // A scheduled client reserves nothing, so reservations bound the reads
    // only when every client is retained.
    if (!retainsResponse.contains(false) &&
        maximumOutstandingReads > clientCount * responseBufferDepth) {
      throw ArgumentError.value(maximumOutstandingReads,
          'maximumOutstandingReads', 'Exceeds total response reservations.');
    }
    if (readAddresses.any((address) => address.width != addrWidth) ||
        writeRequests.any((request) => request.addr.width != addrWidth)) {
      throw ArgumentError('Read and write addresses must be $addrWidth bits.');
    }
    if (!rohdPayloadsCompatible([
      responseSchema,
      ...writeRequests.map((request) => request.data),
    ])) {
      throw ArgumentError(
          'Write data and read responses must share one payload schema.');
    }
    this.memoryFunctor = memoryFunctor ??
        _selectMemoryPortArbiterFunctor(
          memoryConfiguration,
          dataWidth: dataWidth,
          addrWidth: addrWidth,
          depth: depth,
          readLatency: readLatency,
          readUnderWrite: readUnderWrite,
        );

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final offers = [
      for (var client = 0; client < clientCount; client++)
        addInput('readOffer_$client', readOffers[client]),
    ];
    final addresses = [
      for (var client = 0; client < clientCount; client++)
        addInput('readAddress_$client', readAddresses[client],
            width: addrWidth),
    ];
    // Null for a scheduled client, which generates no response retention.
    final consumes = [
      for (final control in consumeControls) control.getRuntimeInput(this),
    ];
    final writes = [
      for (var client = 0; client < writeOffers.length; client++)
        addInput('writeOffer_$client', writeOffers[client]),
    ];
    final writeData = [
      for (var client = 0; client < writeRequests.length; client++)
        addTypedInput('writeRequest_$client', writeRequests[client]),
    ];
    final ownerWidth = max(1, clientCount.log2Ceil);

    final memoryRead = SynchronousReadDataPortInterface<LogicType>.typed(
        responseSchema, addrWidth);
    final memoryWrite =
        DataPortInterface<LogicType>.typed(responseSchema, addrWidth);
    final readRequested = Logic(name: '${name}_read_requested');
    final requestOwner = Logic(name: '${name}_read_owner', width: ownerWidth);
    final readLimiter = OutstandingRequestLimiter(
      clk: localClk,
      reset: localReset,
      requestRequested: readRequested,
      responseValid: memoryRead.valid,
      maximumOutstanding: maximumOutstandingReads,
      name: '${name}_read_limiter',
    );
    final responseTracker = ReadResponseTracker<Logic>(
      clk: localClk,
      reset: localReset,
      requestIssued: readLimiter.requestIssued,
      requestMetadata: requestOwner,
      responseValid: memoryRead.valid,
      maximumOutstanding: maximumOutstandingReads,
      name: '${name}_response_tracker',
    );

    final responseBuffers = <MemoryFrontBuffer<LogicType>>[];
    // Null for a scheduled client, which reserves nothing.
    final clientCanReserve = <Logic?>[];
    responseAvailable = [];
    responseData = [];
    for (var client = 0; client < clientCount; client++) {
      final consume = consumes[client];
      if (consume == null) {
        // The client takes the raw memory response in the cycle it returns.
        final responseForClient = (memoryRead.valid &
                responseTracker.trackedResponseValid &
                responseTracker.responseMetadata
                    .eq(Const(client, width: ownerWidth)))
            .named('${name}_response_for_$client');
        responseAvailable.add(
            addOutput('responseAvailable_$client')..gets(responseForClient));
        responseData.add(
            addTypedPayloadOutput(this, 'responseData_$client', responseSchema)
              ..gets(memoryRead.data));
        clientCanReserve.add(null);
        continue;
      }
      final held = IrrevocableReadyValidInterface<LogicType>(
          responseSchema.cloneTyped(name: '${name}_held_$client'));
      held.ready <= consume;
      final retainedForClient = memoryRead.valid &
          responseTracker.trackedResponseValid &
          responseTracker.responseMetadata.eq(Const(client, width: ownerWidth));
      final buffer = MemoryFrontBuffer<LogicType>(
        clk: localClk,
        reset: localReset,
        responseValid: retainedForClient,
        responseData: memoryRead.data,
        downstream: held,
        depth: responseBufferDepth,
        name: '${name}_response_$client',
      );
      responseBuffers.add(buffer);
      responseAvailable
          .add(addOutput('responseAvailable_$client')..gets(held.valid));
      responseData.add(
          addTypedPayloadOutput(this, 'responseData_$client', responseSchema)
            ..gets(held.data));
      final countWidth = max(1, (responseBufferDepth + 1).log2Ceil);
      final outstanding = Logic(
          name: '${name}_client_${client}_outstanding', width: countWidth);
      final reserved = buffer.occupancy.zeroExtend(countWidth + 1) +
          outstanding.zeroExtend(countWidth + 1);
      clientCanReserve.add(reserved.lt(responseBufferDepth));
      final issuedForClient = readLimiter.requestIssued &
          requestOwner.eq(Const(client, width: ownerWidth));
      Sequential(localClk, reset: localReset, resetValues: {
        outstanding: 0,
      }, [
        If(issuedForClient & ~retainedForClient,
            then: [outstanding < outstanding + 1]),
        If(~issuedForClient & retainedForClient,
            then: [outstanding < outstanding - 1]),
      ]);
    }
    // A scheduled client is eligible whenever it offers a read.
    Logic eligible(int client) {
      final canReserve = clientCanReserve[client];
      return canReserve == null ? offers[client] : offers[client] & canReserve;
    }

    final readSelect = List.generate(
        clientCount, (client) => Logic(name: '${name}_read_select_$client'));
    switch (policy) {
      case MemoryArbitrationPolicy.fixedPriority:
        Combinational([
          for (var client = 0; client < clientCount; client++)
            readSelect[client] <
                eligible(client) &
                    List.generate(client, (earlier) => ~eligible(earlier))
                        .fold<Logic>(
                            Const(1), (allClear, clear) => allClear & clear)
        ]);
    }
    readRequested <= readSelect.rconcat().or();
    readAccepted = [
      for (var client = 0; client < clientCount; client++)
        addOutput('readAccepted_$client')
          ..gets(readSelect[client] & readLimiter.requestReady),
    ];
    memoryRead.en <= readLimiter.requestIssued;
    var selectedReadAddress = addresses.last;
    Logic selectedOwner = Const(clientCount - 1, width: ownerWidth);
    for (var client = clientCount - 2; client >= 0; client--) {
      selectedReadAddress =
          mux(readSelect[client], addresses[client], selectedReadAddress);
      selectedOwner = mux(
          readSelect[client], Const(client, width: ownerWidth), selectedOwner);
    }
    memoryRead.addr <= selectedReadAddress;
    requestOwner <= selectedOwner;

    final writeSelect = List.generate(
        writes.length, (client) => Logic(name: '${name}_write_select_$client'));
    Combinational([
      for (var client = 0; client < writes.length; client++)
        writeSelect[client] <
            writes[client] &
                List.generate(client, (earlier) => ~writes[earlier])
                    .fold<Logic>(
                        Const(1), (allClear, clear) => allClear & clear)
    ]);
    memoryWrite.en <=
        (writes.isEmpty ? Const(0) : writeSelect.rconcat().or()) & ~localReset;
    var selectedWriteAddress =
        writes.isEmpty ? Const(0, width: addrWidth) : writeData.last.addr;
    var selectedWriteData = writes.isEmpty
        ? Const(0, width: dataWidth)
        : writeData.last.data.packed;
    for (var client = writes.length - 2; client >= 0; client--) {
      selectedWriteAddress = mux(
          writeSelect[client], writeData[client].addr, selectedWriteAddress);
      selectedWriteData = mux(writeSelect[client],
          writeData[client].data.packed, selectedWriteData);
    }
    memoryWrite.addr <= selectedWriteAddress;
    connectPackedPayload(memoryWrite.data, selectedWriteData);
    writeAccepted = [
      for (var client = 0; client < writes.length; client++)
        addOutput('writeAccepted_$client')
          ..gets(writeSelect[client] & ~localReset),
    ];

    addOutput('outstandingReads', width: readLimiter.outstanding.width) <=
        readLimiter.outstanding;
    addOutput('unexpectedResponse') <=
        readLimiter.unexpectedResponse | responseTracker.unexpectedResponse;
    if (responseBuffers.isNotEmpty) {
      addOutput('responseOverflow') <=
          responseBuffers
              .map((buffer) => buffer.overflow)
              .toList()
              .rconcat()
              .or();
    }
    memoryBinding = this.memoryFunctor(
      clk: localClk,
      reset: localReset,
      writePorts: [memoryWrite],
      readPorts: [memoryRead],
      entryCount: depth,
      readLatency: readLatency,
      readUnderWrite: readUnderWrite,
      name: '${name}_memory',
    );
  }
}

/// Shares one synchronous 1R1W memory port among ready/valid clients.
///
/// This is the ready/valid shell of [MemoryPortArbiter]. Read requests use
/// fixed-priority arbitration. Responses return in memory request order, and
/// the arbiter queues each accepted request's client owner beside the raw
/// memory response. Each client reserves a slot in its own
/// [responseBufferDepth]-deep irrevocable response buffer before its request is
/// issued; a stalled client therefore cannot overflow its response path.
/// Writes are independently fixed-priority arbitrated and may proceed while
/// reads are outstanding. The configured [maximumOutstandingReads] bounds the
/// total raw responses awaiting return.
///
/// Word and address widths come from the response and read-request payloads.
/// Read responses and write data must share one declared payload schema,
/// which the backing memory and response buffers preserve.
/// {@category Memory}
class ReadyValidMemoryPortArbiter<LogicType extends Logic> extends Module {
  /// Width of one memory word.
  final int dataWidth;

  /// Width of one memory address.
  final int addrWidth;

  /// Number of physical memory entries.
  final int depth;

  /// Fixed latency of the bound backing memory.
  final int readLatency;

  /// Maximum raw responses awaiting return.
  final int maximumOutstandingReads;

  /// Per-client response-buffer capacity.
  final int responseBufferDepth;

  /// Arbitration policy on each physical port.
  final MemoryArbitrationPolicy policy;

  /// Backing 1R1W synchronous-memory implementation.
  SynchronousMemoryFunctor get memoryFunctor => core.memoryFunctor;

  /// Resolved physical-memory implementation and effective timing.
  SynchronousMemoryBinding get memoryBinding => core.memoryBinding;

  /// Required same-address read/write behavior of the backing memory.
  final SynchronousRamReadUnderWrite readUnderWrite;

  /// Protocol-neutral arbitration core.
  late final MemoryPortArbiter<LogicType> core;

  /// Logical read-address request streams.
  @protected
  late final List<ReadyValidInterface<Logic>> readRequests;

  /// Logical irrevocable read-data response streams.
  @protected
  late final List<IrrevocableReadyValidInterface<LogicType>> readResponses;

  /// Logical write request streams.
  @protected
  late final List<ReadyValidInterface<MemoryWriteRequest<LogicType>>>
      writeRequests;

  /// Number of raw reads awaiting a memory response.
  Logic get outstandingReads => output('outstandingReads');

  /// High when the raw memory returned a response without an owner.
  Logic get unexpectedResponse => output('unexpectedResponse');

  /// High when a client response buffer could not retain its routed response.
  Logic get responseOverflow => output('responseOverflow');

  /// Creates a bounded 1R1W memory port arbiter.
  ReadyValidMemoryPortArbiter({
    required Logic clk,
    required Logic reset,
    required List<ReadyValidInterface<Logic>> readRequests,
    required List<ReadyValidInterface<LogicType>> readResponses,
    required List<ReadyValidInterface<MemoryWriteRequest<LogicType>>>
        writeRequests,
    required this.depth,
    required this.maximumOutstandingReads,
    SynchronousMemoryFunctor? memoryFunctor,
    MemoryConfiguration? memoryConfiguration,
    this.readLatency = 1,
    this.responseBufferDepth = 1,
    this.policy = MemoryArbitrationPolicy.fixedPriority,
    this.readUnderWrite = SynchronousRamReadUnderWrite.readFirst,
    super.name = 'ready_valid_memory_port_arbiter',
  })  : dataWidth = readResponses.isEmpty ? 0 : readResponses.first.data.width,
        addrWidth = readRequests.isEmpty ? 0 : readRequests.first.data.width,
        super(
          definitionName: schemaQualifiedDefinitionName(
            'ReadyValidMemoryPortArbiter_R${readRequests.length}'
            '_W${writeRequests.length}_D$depth'
            '_A${readRequests.isEmpty ? 0 : readRequests.first.data.width}'
            '_L${readLatency}_M$maximumOutstandingReads'
            '_B${responseBufferDepth}_P${policy.name}'
            '_U${readUnderWrite.name}_S${_memoryPortArbiterMemoryIdentity(
              memoryFunctor,
              memoryConfiguration,
              dataWidth: readResponses.firstOrNull?.data.width ?? 1,
              addrWidth: readRequests.firstOrNull?.data.width ?? 1,
              depth: depth,
              readLatency: readLatency,
              readUnderWrite: readUnderWrite,
            )}_',
            [
              ...readResponses.map((response) => response.data),
              ...writeRequests.map((request) => request.data.data),
            ],
          ),
        ) {
    if (readRequests.isEmpty || readResponses.isEmpty) {
      throw ArgumentError(
          'At least one read request and response is required.');
    }
    if (readRequests.length != readResponses.length) {
      throw ArgumentError('Every read request client requires one response.');
    }
    if (readRequests.any((request) => request.data.width != addrWidth)) {
      throw ArgumentError('Read request addresses must be $addrWidth bits.');
    }
    if (!rohdPayloadsCompatible([
      ...readResponses.map((response) => response.data),
      ...writeRequests.map((request) => request.data.data),
    ])) {
      throw ArgumentError(
          'Read responses and write data must share one payload schema.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final clientCount = readRequests.length;
    this.readRequests = UnmodifiableListView([
      for (var client = 0; client < clientCount; client++)
        addPairInterface(readRequests[client], PairRole.consumer,
            uniquify: (original) => 'readRequest_${client}_$original')
    ]);
    this.writeRequests = UnmodifiableListView([
      for (var client = 0; client < writeRequests.length; client++)
        addPairInterface(writeRequests[client], PairRole.consumer,
            uniquify: (original) => 'writeRequest_${client}_$original')
    ]);
    this.readResponses = UnmodifiableListView([
      for (var client = 0; client < clientCount; client++)
        addPairInterfaceFrom(
          IrrevocableReadyValidInterface<LogicType>(
              cloneInterfacePayload(readResponses[client].data)),
          readResponses[client],
          PairRole.provider,
          uniquify: (original) => 'readResponse_${client}_$original',
        ),
    ]);

    final readOffers = [
      for (var client = 0; client < clientCount; client++)
        Logic(name: '${name}_read_offer_$client'),
    ];
    final readAddresses = [
      for (var client = 0; client < clientCount; client++)
        this
            .readRequests[client]
            .data
            .cloneTyped(name: '${name}_read_address_$client'),
    ];
    final consumeResponses = [
      for (var client = 0; client < clientCount; client++)
        Logic(name: '${name}_consume_response_$client'),
    ];
    final writeOffers = [
      for (var client = 0; client < this.writeRequests.length; client++)
        Logic(name: '${name}_write_offer_$client'),
    ];
    final writePayloads = [
      for (var client = 0; client < this.writeRequests.length; client++)
        this
            .writeRequests[client]
            .data
            .cloneTyped(name: '${name}_write_request_$client'),
    ];
    final responseEgress =
        ReadyValidEgressAttachmentPolicy<LogicType>(coreGatesTransfer: true);
    core = MemoryPortArbiter<LogicType>(
      clk: localClk,
      reset: localReset,
      readOffers: readOffers,
      readAddresses: readAddresses,
      consumeResponses: [
        for (var client = 0; client < clientCount; client++)
          responseEgress.transferControl(consumeResponses[client],
              name: 'consumeResponse_$client'),
      ],
      writeOffers: writeOffers,
      writeRequests: writePayloads,
      responseSchema: this.readResponses.first.data,
      depth: depth,
      maximumOutstandingReads: maximumOutstandingReads,
      memoryFunctor: memoryFunctor,
      memoryConfiguration: memoryConfiguration,
      readLatency: readLatency,
      responseBufferDepth: responseBufferDepth,
      policy: policy,
      readUnderWrite: readUnderWrite,
      name: '${name}_core',
    );
    // The core arbitrates the raw offers, so each grant depends on its offer
    // and the core qualifies every action itself.
    for (var client = 0; client < clientCount; client++) {
      ReadyValidIngressAttachmentPolicy<Logic>(
        supportsSameCycleReplacement: false,
        coreGatesAccept: true,
      ).attach(
        upstream: this.readRequests[client],
        canAccept: core.readAccepted[client],
        accept: readOffers[client],
        payload: readAddresses[client],
      );
      // Each response endpoint keeps its own declared schema.
      final response = this
          .readResponses[client]
          .data
          .cloneTyped(name: '${name}_response_$client')
        ..gets(core.responseData[client]);
      responseEgress.attach(
        downstream: this.readResponses[client],
        offerValid: core.responseAvailable[client],
        payload: response,
        transfer: consumeResponses[client],
      );
    }
    for (var client = 0; client < this.writeRequests.length; client++) {
      ReadyValidIngressAttachmentPolicy<MemoryWriteRequest>(
        supportsSameCycleReplacement: false,
        coreGatesAccept: true,
      ).attach(
        upstream: this.writeRequests[client],
        canAccept: core.writeAccepted[client],
        accept: writeOffers[client],
        payload: writePayloads[client],
      );
    }
    addOutput('outstandingReads', width: core.outstandingReads.width) <=
        core.outstandingReads;
    addOutput('unexpectedResponse') <= core.unexpectedResponse;
    addOutput('responseOverflow') <= core.responseOverflow!;
  }
}
