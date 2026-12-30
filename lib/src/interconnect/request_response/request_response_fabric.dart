// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// request_response_fabric.dart
// Typed address routing and transaction ownership for a non-coherent fabric.
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A payload offered to or by an action-driven [RequestResponseFabric].
/// {@category Interconnect}
typedef FabricOffer<Payload extends Logic> = ({Logic valid, Payload payload});

/// A client reply with a fabric-generated address-decode status.
/// {@category Interconnect}
class FabricResponse<Payload extends Logic> extends LogicStructure {
  /// High for an unmapped request. In that case [data] is zero and ignored.
  Logic get decodeError => elements[0];

  /// The manager's response payload when [decodeError] is low.
  Payload get data => elements[1] as Payload;

  /// Creates a typed fabric reply.
  FabricResponse(Payload data, {String? name})
      : super([Logic(name: 'decode_error'), data],
            name: name ?? '${data.name}_fabric_response');

  @override
  FabricResponse<Payload> clone({String? name}) =>
      FabricResponse(cloneTypedPayload(data), name: name ?? this.name);
}

/// Routes single-beat requests by address and replies by client and tag.
///
/// The manager's [ResourceTransaction.resource] is the originating client
/// index. The manager must echo the resource and the original local tag in
/// its response, no earlier than the edge after its request is taken.
/// Different local tags can complete independently, so managers may reply
/// in any order. A client cannot reuse its tag until the cycle after its
/// reply is taken. For one target that always replies in request order,
/// [RequestResponseRouter] needs no tags.
///
/// Output offers are retained until serviced. Unmapped requests are answered
/// locally. Invalid manager replies are accepted, flagged, and discarded
/// without retiring an ID. Synchronous reset discards buffered work and
/// suppresses transfers; clients and managers must reset outstanding work
/// together with the fabric.
/// {@category Interconnect}
class RequestResponseFabric<RequestType extends Logic,
    ResponseType extends Logic> extends Module {
  /// Number of client ports.
  final int clientCount;

  /// Number of manager ports, excluding the internal decode-error responder.
  final int managerCount;

  /// One bit per client whose request is taken on this edge.
  Logic get clientRequestAccepted => output('clientRequestAccepted');

  /// One bit per manager whose reply is taken on this edge, even if invalid.
  Logic get managerResponseAccepted => output('managerResponseAccepted');

  /// One bit per manager offering a reply without matching issued ownership.
  Logic get invalidResponse => output('invalidResponse');

  /// Retained requests indexed by manager.
  late final List<FabricOffer<ResourceTransaction<RequestType>>> requestOffers;

  /// Retained replies indexed by client.
  late final List<FabricOffer<Tagged<FabricResponse<ResponseType>>>>
      clientResponses;

  /// Creates a same-clock, action-driven request/response fabric.
  ///
  /// [addressOf] extracts an unsigned address from a registered request.
  /// Use a distinct SystemVerilog-safe [addressOfName] for each extractor.
  /// [addressMap] contains disjoint inclusive ranges.
  RequestResponseFabric({
    required Logic clk,
    required Logic reset,
    required List<FabricOffer<Tagged<RequestType>>> clientRequests,
    required Logic clientResponseServices,
    required List<FabricOffer<ResourceTransaction<ResponseType>>>
        managerResponses,
    required Logic managerRequestServices,
    required TransactionKeyGenerator<RequestType> addressOf,
    required String addressOfName,
    required List<RouteTableEntry> addressMap,
    super.name = 'request_response_fabric',
  })  : clientCount = clientRequests.length,
        managerCount = managerResponses.length,
        super(
          definitionName: widthQualifiedDefinitionName(
            'RequestResponseFabric_C${clientRequests.length}_'
            'M${managerResponses.length}_A${addressOfName}_',
            [
              for (final request in clientRequests) request.payload,
              for (final response in managerResponses) response.payload,
            ],
          ),
        ) {
    if (clientCount == 0 ||
        managerCount == 0 ||
        clientResponseServices.width != clientCount ||
        managerRequestServices.width != managerCount ||
        [
          ...clientRequests.map((port) => port.valid),
          ...managerResponses.map((port) => port.valid)
        ].any((valid) => valid.width != 1)) {
      throw ArgumentError(
        'Provide nonempty client and manager lists with one-bit offers '
        'and one service bit per port.',
      );
    }
    if (!RegExp(r'^[A-Za-z][A-Za-z0-9_]*$').hasMatch(addressOfName)) {
      throw ArgumentError.value(
        addressOfName,
        'addressOfName',
        'Must be a valid identifier fragment.',
      );
    }
    final localTagWidth = clientRequests.first.payload.tagWidth;
    if (clientRequests.any((port) => port.payload.tagWidth != localTagWidth) ||
        managerResponses.any((port) =>
            port.payload.tagWidth != localTagWidth ||
            port.payload.resourceCount != clientCount)) {
      throw ArgumentError(
        'All tag widths must match, and each manager response must have '
        'one selectable resource per client.',
      );
    }
    final sortedRanges = [...addressMap]
      ..sort((first, second) => first.start.compareTo(second.start));
    for (var index = 1; index < sortedRanges.length; index++) {
      if (sortedRanges[index].start <= sortedRanges[index - 1].end) {
        throw ArgumentError('The fabric address ranges must not overlap.');
      }
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final running = ~localReset;
    final requestTakes = addInput(
        'managerRequestServices', managerRequestServices,
        width: managerCount);
    final responseTakes = addInput(
        'clientResponseServices', clientResponseServices,
        width: clientCount);
    final requests = [
      for (final (client, port) in clientRequests.indexed)
        (
          valid: addInput('clientRequestValid$client', port.valid) & running,
          payload: addTypedInput('clientRequest$client', port.payload),
        ),
    ];
    final responses = [
      for (final (manager, port) in managerResponses.indexed)
        (
          valid: addInput('managerResponseValid$manager', port.valid) & running,
          payload: addTypedInput('managerResponse$manager', port.payload),
        ),
    ];
    final requestSchema = _fabricSchema(
        [for (final request in requests) request.payload.data], 'Request');
    final responseSchema = _fabricSchema(
        [for (final response in responses) response.payload.data], 'Response');
    final addresses = [
      for (final request in requests) addressOf(request.payload.data),
    ];
    if (addresses.any((address) => address.width != addresses.first.width)) {
      throw ArgumentError('All extracted addresses must have the same width.');
    }

    final clientWidth = max(1, (clientCount - 1).bitLength);
    final stateAddressWidth = clientWidth + localTagWidth;
    final slotCount = BigInt.from(clientCount) << localTagWidth;
    if (!slotCount.isValidInt) {
      throw ArgumentError('The client and tag geometry exceeds the ID table.');
    }
    Logic slot(Logic client, Logic tag) => [client, tag].concat();
    Logic clientId(int client) => Const(client, width: clientWidth);

    // Zero is free, one is reserved without an expected manager reply, and
    // values starting at two identify the manager that accepted the request.
    const reserved = 1;
    int issuedTo(int manager) => manager + 2;
    final stateWidth = issuedTo(managerCount - 1).bitLength;
    DataPortInterface<Logic> statePort(Logic enable, Logic address) =>
        DataPortInterface<Logic>(stateWidth, stateAddressWidth)
          ..en.gets(enable)
          ..addr.gets(address);
    DataPortInterface<Logic> update(Logic enable, Logic address, int state) =>
        statePort(enable, address)..data.gets(Const(state, width: stateWidth));

    final requestSlots = [
      for (final (client, request) in requests.indexed)
        slot(clientId(client), request.payload.tag),
    ];
    final requestStates = [
      for (final (client, request) in requests.indexed)
        statePort(request.valid, requestSlots[client]),
    ];
    final requestRoutes = [
      for (final (client, address) in addresses.indexed)
        TableRouteComputer(
          address: address,
          outputCount: managerCount,
          entries: sortedRanges,
          name: 'decode_$client',
        ),
    ];

    final requestCapacity = Logic(width: managerCount + 1);
    final requestSwitch = Switch<ResourceTransaction<RequestType>>(
      clk: localClk,
      reset: localReset,
      inputData: [
        for (final (client, request) in requests.indexed)
          ResourceTransaction(
            cloneTypedPayload(requestSchema),
            tagWidth: localTagWidth,
            resourceCount: clientCount,
          )
            ..tag.gets(request.payload.tag)
            ..resource.gets(clientId(client))
            ..data.gets(request.payload.data),
      ],
      inputOffers: [
        for (final (client, request) in requests.indexed)
          request.valid & requestStates[client].data.eq(0),
      ].rconcat(),
      destinations: [
        for (final route in requestRoutes)
          mux(
            route.noMatch,
            Const(managerCount, width: managerCount.bitLength),
            route.outputPort.zeroExtend(managerCount.bitLength),
          ),
      ],
      outputServices: requestCapacity,
      name: 'request_switch',
    );
    addOutput('clientRequestAccepted', width: clientCount) <=
        requestSwitch.inputAccepted;

    final managerQueues = [
      for (var manager = 0; manager < managerCount; manager++)
        StorageQueue(
          clk: localClk,
          reset: localReset,
          enqueue: requestSwitch.outputAccepted[manager],
          enqueueData: requestSwitch.outputData[manager],
          dequeue: requestTakes[manager] & running,
          storageDepth: 1,
          outputBufferDepth: 0,
          name: 'manager_$manager',
        ),
    ];
    ResourceTransaction<FabricResponse<ResponseType>> result(
        Logic client, Logic tag, Logic data,
        {required bool decodeError}) {
      final payload = FabricResponse(cloneTypedPayload(responseSchema))
        ..decodeError.gets(Const(decodeError))
        ..data.gets(data);
      return ResourceTransaction(payload,
          tagWidth: localTagWidth, resourceCount: clientCount)
        ..resource.gets(client)
        ..tag.gets(tag);
    }

    final unmapped = requestSwitch.outputData[managerCount];
    final popError = Logic(name: 'take_error');
    final decodeErrors = StorageQueue(
      clk: localClk,
      reset: localReset,
      enqueue: requestSwitch.outputAccepted[managerCount],
      enqueueData: result(unmapped.resource, unmapped.tag,
          Const(0, width: responseSchema.width),
          decodeError: true),
      dequeue: popError,
      storageDepth: 1,
      outputBufferDepth: 0,
      name: 'decode_errors',
    );
    requestCapacity <=
        [
          for (final queue in managerQueues) queue.canEnqueue,
          decodeErrors.canEnqueue,
        ].rconcat();

    final replySlots = [
      for (final reply in responses)
        slot(reply.payload.resource, reply.payload.tag),
    ];
    final inClientRange = [
      for (final reply in responses)
        if (clientCount.bitLength > clientWidth)
          Const(1)
        else
          reply.payload.resource.lt(clientCount),
    ];
    final replyStates = [
      for (final (manager, reply) in responses.indexed)
        statePort(reply.valid & inClientRange[manager], replySlots[manager]),
    ];
    final expected = [
      for (var manager = 0; manager < managerCount; manager++)
        inClientRange[manager] &
            replyStates[manager].data.eq(issuedTo(manager)),
    ];
    final invalid = [
      for (final (manager, reply) in responses.indexed)
        reply.valid & ~expected[manager],
    ].rconcat();
    addOutput('invalidResponse', width: managerCount) <= invalid;

    final replyCapacity = Logic(width: clientCount);
    final responseSwitch = Switch(
      clk: localClk,
      reset: localReset,
      inputData: [
        for (final reply in responses)
          result(reply.payload.resource, reply.payload.tag, reply.payload.data,
              decodeError: false),
        decodeErrors.head,
      ],
      inputOffers: [
        for (final (manager, reply) in responses.indexed)
          reply.valid & expected[manager],
        decodeErrors.headValid & running,
      ].rconcat(),
      destinations: [
        for (final reply in responses) reply.payload.resource,
        decodeErrors.head.resource,
      ],
      outputServices: replyCapacity,
      name: 'response_switch',
    );
    popError <= responseSwitch.inputAccepted[managerCount];
    addOutput('managerResponseAccepted', width: managerCount) <=
        (responseSwitch.inputAccepted.getRange(0, managerCount) | invalid);

    final replyQueues = [
      for (final (client, reply) in responseSwitch.outputData.indexed)
        StorageQueue(
          clk: localClk,
          reset: localReset,
          enqueue: responseSwitch.outputAccepted[client],
          enqueueData: Tagged(
            cloneTypedPayload(reply.data),
            tagWidth: localTagWidth,
          )
            ..tag.gets(reply.tag)
            ..data.gets(reply.data),
          dequeue: responseTakes[client] & running,
          storageDepth: 1,
          outputBufferDepth: 0,
          name: 'client_$client',
        ),
    ];
    replyCapacity <=
        [
          for (final queue in replyQueues) queue.canEnqueue,
        ].rconcat();

    RegisterFile<Logic>(
      localClk,
      localReset,
      [
        for (var client = 0; client < clientCount; client++)
          update(requestSwitch.inputAccepted[client], requestSlots[client],
              reserved),
        for (final (manager, queue) in managerQueues.indexed)
          update(queue.headValid & requestTakes[manager] & running,
              slot(queue.head.resource, queue.head.tag), issuedTo(manager)),
        for (var manager = 0; manager < managerCount; manager++)
          update(responseSwitch.inputAccepted[manager], replySlots[manager],
              reserved),
        for (final (client, queue) in replyQueues.indexed)
          update(queue.headValid & responseTakes[client] & running,
              slot(clientId(client), queue.head.tag), 0),
      ],
      [...requestStates, ...replyStates],
      entryCount: slotCount.toInt(),
      resetValue: 0,
      name: 'ownership',
    );

    FabricOffer<T> expose<T extends Logic>(StorageQueue<T> queue, String port) {
      final payload = addTypedPayloadOutput(this, port, queue.head);
      payload <= queue.head;
      return (
        valid: addOutput('${port}Valid')..gets(queue.headValid & running),
        payload: payload,
      );
    }

    requestOffers = List.unmodifiable([
      for (final (manager, queue) in managerQueues.indexed)
        expose(queue, 'managerRequest$manager'),
    ]);
    clientResponses = List.unmodifiable([
      for (final (client, queue) in replyQueues.indexed)
        expose(queue, 'clientResponse$client'),
    ]);
  }
}

T _fabricSchema<T extends Logic>(List<T> schemas, String direction) {
  if (!rohdPayloadsCompatible(schemas, allowRenamedClones: true)) {
    throw ArgumentError('$direction payload shapes are incompatible.');
  }
  return schemas.firstWhere((schema) => schema is LogicStructure,
      orElse: () => schemas.first);
}
