// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// request_response_router.dart
// Protocol-neutral ordered request and response routing.
//
// 2026 December 9
// Author: Desmond A. Kirkpatrick and Copilot

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Routes requests to an ordered target and responses to their owners.
///
/// Each requester presents an offer and payload. [requestAvailable] presents
/// the round-robin selection when an owner slot is available; asserting
/// `requestService` accepts that selection and advances the arbiter.
/// [requestAccepted] identifies the accepted requester.
///
/// A `responseOffer` is presented only to the oldest owner. The corresponding
/// `responseServices` action accepts it; `responseComplete` retires the owner
/// on that acceptance. An offer without an owner is accepted and reported by
/// [invalidResponse]. The target must return complete responses in request
/// order, without interleaving, and must not respond on an empty owner's
/// request edge. The core retains owners, not request or response payloads.
/// For a target that may reply out of order, use [RequestResponseFabric],
/// which routes each reply by client and tag.
///
/// Reset suppresses transfers and clears owners on the rising edge. The target
/// must discard pre-reset work. A final response may free a full owner slot
/// for a new request on the same edge.
/// {@category Interconnect}
class RequestResponseRouter<RequestType extends Logic,
    ResponseType extends Logic> extends Module {
  /// Number of requesters and response recipients.
  final int requesterCount;

  /// Maximum number of accepted requests awaiting completion.
  final int maximumOutstanding;

  /// Current one-hot request grant, whether or not a slot is available.
  Logic get requestGrant => output('requestGrant');

  /// One-hot requests accepted on this edge.
  Logic get requestAccepted => output('requestAccepted');

  /// High when a selected request can be serviced.
  Logic get requestAvailable => output('requestAvailable');

  /// Payload of the current request selection.
  late final RequestType requestData;

  /// One bit per recipient presenting the current response offer.
  Logic get responseAvailable => output('responseAvailable');

  /// High when the response offer can be consumed.
  Logic get responseCanAccept => output('responseCanAccept');

  /// Response payload shared by the selected recipient.
  late final ResponseType responseData;

  /// Number of accepted requests awaiting final response beats.
  Logic get outstanding => output('outstanding');

  /// High when a response is offered without an outstanding request.
  Logic get invalidResponse => output('invalidResponse');

  /// Creates an ordered, action-driven router.
  RequestResponseRouter({
    required Logic clk,
    required Logic reset,
    required List<Logic> requestOffers,
    required List<RequestType> requestPayloads,
    required Logic requestService,
    required Logic responseOffer,
    required ResponseType responsePayload,
    required Logic responseComplete,
    required List<Logic> responseServices,
    required this.maximumOutstanding,
    super.name = 'request_response_router',
  })  : requesterCount = requestOffers.length,
        super(
          definitionName: widthQualifiedDefinitionName(
            'RequestResponseRouter_N${requestOffers.length}_'
            'D${maximumOutstanding}_',
            [...requestPayloads, responsePayload],
          ),
        ) {
    if (requesterCount < 1 ||
        requestPayloads.length != requesterCount ||
        responseServices.length != requesterCount ||
        maximumOutstanding < 1) {
      throw ArgumentError(
        'Requester lists must be non-empty and equally sized, and '
        'maximumOutstanding must be positive.',
      );
    }
    if ([
      ...requestOffers,
      ...responseServices,
      requestService,
      responseOffer,
      responseComplete,
    ].any((control) => control.width != 1)) {
      throw ArgumentError('Every router action and offer must be one bit.');
    }
    if (!rohdPayloadsCompatible(requestPayloads, allowRenamedClones: true)) {
      throw ArgumentError('Request payload shapes are incompatible.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localOffers = [
      for (var index = 0; index < requesterCount; index++)
        addInput('requestOffer_$index', requestOffers[index]),
    ];
    final localPayloads = [
      for (var index = 0; index < requesterCount; index++)
        addTypedInput('requestPayload_$index', requestPayloads[index]),
    ];
    final localRequestService = addInput('requestService', requestService);
    final localResponseOffer = addInput('responseOffer', responseOffer);
    final localResponsePayload = addTypedInput(
      'responsePayload',
      responsePayload,
    );
    final localResponseComplete = addInput(
      'responseComplete',
      responseComplete,
    );
    final localResponseServices = [
      for (var index = 0; index < requesterCount; index++)
        addInput('responseService_$index', responseServices[index]),
    ];

    addOutput('requestGrant', width: requesterCount);
    addOutput('requestAccepted', width: requesterCount);
    addOutput('requestAvailable');
    requestData = addTypedPayloadOutput(
      this,
      'requestData',
      localPayloads.first,
    );
    addOutput('responseAvailable', width: requesterCount);
    addOutput('responseCanAccept');
    responseData = addTypedPayloadOutput(
      this,
      'responseData',
      localResponsePayload,
    );
    addOutput('outstanding', width: max(1, (maximumOutstanding + 1).log2Ceil));
    addOutput('invalidResponse');

    final slotAvailable = Logic(name: 'slot_available');
    final muxCore = PolicyMuxCoreFunctor<RequestType>(
      inputCount: requesterCount,
      policy: roundRobinArbitrationPolicy,
    ).construct(
      PolicyMuxCoreRequest<RequestType>(
        clk: localClk,
        reset: localReset,
        requests: localOffers,
        payloads: localPayloads,
        service: localRequestService & slotAvailable,
      ),
      name: 'request_mux',
    );
    final retireOwner = Logic(name: 'retire_owner');
    final ownerFifo = Fifo<Logic>(
      localClk,
      localReset,
      writeEnable: muxCore.accepted,
      writeData: muxCore.grant,
      readEnable: retireOwner,
      depth: maximumOutstanding,
      generateOccupancy: true,
      name: 'owners',
    );
    slotAvailable <= ownerFifo.canEnqueue & ~localReset;
    requestGrant <= muxCore.grant;
    requestAccepted <= muxCore.acceptedGrant;
    requestAvailable <= muxCore.valid & slotAvailable;
    connectPackedPayload(requestData, muxCore.selectedData.packed);
    outstanding <= ownerFifo.occupancy!;
    responseData <= localResponsePayload;

    Logic selectedService = Const(0);
    final responseOffers = <Logic>[];
    for (var index = 0; index < requesterCount; index++) {
      responseOffers.add(
        localResponseOffer &
            ~ownerFifo.empty &
            ownerFifo.readData[index] &
            ~localReset,
      );
      selectedService = selectedService |
          (ownerFifo.readData[index] & localResponseServices[index]);
    }
    responseAvailable <= responseOffers.rconcat();
    responseCanAccept <= (ownerFifo.empty | selectedService) & ~localReset;
    invalidResponse <= localResponseOffer & ownerFifo.empty & ~localReset;
    retireOwner <=
        localResponseOffer &
            responseCanAccept &
            localResponseComplete &
            ~ownerFifo.empty;
  }
}
