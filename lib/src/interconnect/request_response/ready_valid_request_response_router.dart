// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_request_response_router.dart
// Ordered request arbitration and response routing.
//
// 2026 August 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

String _requestResponseRouterDefinitionName<RequestType extends Logic,
            ResponseType extends Logic>(
        List<ReadyValidInterface<RequestType>> upstreamRequests,
        ReadyValidInterface<RequestType> downstreamRequests,
        ReadyValidInterface<ResponseType> downstreamResponses,
        List<ReadyValidInterface<ResponseType>> upstreamResponses,
        int maximumOutstanding,
        String responseCompletionName) =>
    widthQualifiedDefinitionName(
      'ReadyValidRequestResponseRouter_N${upstreamRequests.length}_'
      'D${maximumOutstanding}_C${responseCompletionName}_',
      [
        ...upstreamRequests.map((port) => port.data),
        downstreamRequests.data,
        downstreamResponses.data,
        ...upstreamResponses.map((port) => port.data),
      ],
    );

/// Arbitrates requests to one target and returns ordered responses to owners.
///
/// Every accepted request records its one-hot requester identity. Target
/// responses are routed to the oldest requester and retain that route across
/// backpressure and non-final response beats. `responseCompletion` retires the
/// route after an accepted final beat. The target must respond in request
/// acceptance order without interleaving replies, and cannot respond on the
/// same edge as its request when no older request is outstanding.
///
/// If the target may reply out of order, for example a cache that answers a
/// hit while an earlier miss is outstanding, use
/// [ReadyValidRequestResponseFabric] instead. It returns each reply to its
/// requester by client and tag, and also works with a single manager.
///
/// The router stores owners, not payloads. Request offers may change while
/// stalled; add a register slice if the target requires irrevocable offers.
/// While reset is high, no transfer is accepted and all owners are cleared
/// on the rising edge. The target must discard pre-reset work.
/// Responses received with no outstanding request outside reset are consumed
/// and reported through [invalidResponse].
/// {@category Interconnect}
class ReadyValidRequestResponseRouter<RequestType extends Logic,
    ResponseType extends Logic> extends Module {
  /// Number of independently arbitrated requesters.
  final int requesterCount;

  /// Maximum accepted requests awaiting response completion.
  final int maximumOutstanding;

  /// Request channels from initiators.
  late final List<ReadyValidInterface<RequestType>> upstreamRequests;

  /// Shared request channel to the target.
  late final ReadyValidInterface<RequestType> downstreamRequests;

  /// Shared response channel from the target.
  late final ReadyValidInterface<ResponseType> downstreamResponses;

  /// Response channels returned to initiators.
  late final List<ReadyValidInterface<ResponseType>> upstreamResponses;

  /// Protocol-neutral request arbitration and ordered response routing.
  late final RequestResponseRouter<RequestType, ResponseType> core;

  /// One-hot requester selected for the current request transfer.
  Logic get requestGrant => output('requestGrant');

  /// Number of accepted requests awaiting final response beats.
  Logic get outstanding => output('outstanding');

  /// High when a target response arrives without an outstanding request.
  Logic get invalidResponse => output('invalidResponse');

  /// Creates an ordered many-to-one request/response router.
  ///
  /// A custom [responseCompletion] needs a distinct, stable
  /// SystemVerilog-safe [responseCompletionName].
  ReadyValidRequestResponseRouter(
      {required Logic clk,
      required Logic reset,
      required List<ReadyValidInterface<RequestType>> upstreamRequests,
      required ReadyValidInterface<RequestType> downstreamRequests,
      required ReadyValidInterface<ResponseType> downstreamResponses,
      required List<ReadyValidInterface<ResponseType>> upstreamResponses,
      required this.maximumOutstanding,
      TransactionCompletionPredicate<ResponseType> responseCompletion =
          completesTransactionOnEveryBeat,
      String responseCompletionName = 'everyBeat',
      super.name = 'ready_valid_request_response_router'})
      : requesterCount = upstreamRequests.length,
        super(
            definitionName: _requestResponseRouterDefinitionName(
                upstreamRequests,
                downstreamRequests,
                downstreamResponses,
                upstreamResponses,
                maximumOutstanding,
                responseCompletionName)) {
    if (requesterCount < 1 ||
        upstreamResponses.length != requesterCount ||
        maximumOutstanding < 1) {
      throw ArgumentError(
          'Requester lists must be non-empty and equally sized, and '
          'maximumOutstanding must be positive.');
    }
    if (!RegExp(r'^[A-Za-z][A-Za-z0-9_]*$').hasMatch(responseCompletionName) ||
        (!identical(responseCompletion, completesTransactionOnEveryBeat) &&
            responseCompletionName == 'everyBeat')) {
      throw ArgumentError.value(
        responseCompletionName,
        'responseCompletionName',
        'Use a distinct identifier for a custom completion predicate.',
      );
    }
    if (!rohdPayloadsCompatible([
          ...upstreamRequests.map((port) => port.data),
          downstreamRequests.data,
        ], allowRenamedClones: true) ||
        !rohdPayloadsCompatible([
          downstreamResponses.data,
          ...upstreamResponses.map((port) => port.data),
        ], allowRenamedClones: true)) {
      throw ArgumentError(
          'Request or response payload shapes are incompatible.');
    }
    for (final response in upstreamResponses) {
      response.requireConsumerComposableWith(
        downstreamResponses.contract,
        providerName: '$name target response',
      );
    }
    for (var index = 0; index < requesterCount; index++) {
      upstreamRequests[index].requireProviderComposableWith(
        ReadyValidContract.validThenReady,
        consumerName: '$name request $index',
      );
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.upstreamRequests = UnmodifiableListView([
      for (var requester = 0; requester < requesterCount; requester++)
        addPairInterface(upstreamRequests[requester], PairRole.consumer,
            uniquify: (original) => 'request_${requester}_$original')
    ]);
    this.downstreamRequests = addPairInterface(
        downstreamRequests, PairRole.provider,
        uniquify: (original) => 'downstream_request_$original');
    this.downstreamResponses = addPairInterface(
        downstreamResponses, PairRole.consumer,
        uniquify: (original) => 'downstream_response_$original');
    this.upstreamResponses = UnmodifiableListView([
      for (var requester = 0; requester < requesterCount; requester++)
        addPairInterface(upstreamResponses[requester], PairRole.provider,
            uniquify: (original) => 'response_${requester}_$original')
    ]);
    addOutput('requestGrant', width: requesterCount);
    addOutput('invalidResponse');
    final outstandingWidth = (maximumOutstanding + 1).log2Ceil;
    addOutput('outstanding', width: outstandingWidth);

    final requestOffers = [
      for (var index = 0; index < requesterCount; index++)
        Logic(name: 'request_offer_$index'),
    ];
    final requestPayloads = [
      for (final request in this.upstreamRequests)
        cloneTypedPayload(request.data),
    ];
    final requestService = Logic(name: 'request_service');
    final responseOffer = Logic(name: 'response_offer');
    final responsePayload = cloneTypedPayload(this.downstreamResponses.data);
    final responseServices = [
      for (var index = 0; index < requesterCount; index++)
        Logic(name: 'response_service_$index'),
    ];
    final responseComplete =
        responseCompletion(responsePayload).named('response_complete');
    if (responseComplete.width != 1) {
      throw ArgumentError.value(responseCompletion, 'responseCompletion',
          'Must produce a one-bit completion predicate.');
    }
    core = RequestResponseRouter<RequestType, ResponseType>(
      clk: localClk,
      reset: localReset,
      requestOffers: requestOffers,
      requestPayloads: requestPayloads,
      requestService: requestService,
      responseOffer: responseOffer,
      responsePayload: responsePayload,
      responseComplete: responseComplete,
      responseServices: responseServices,
      maximumOutstanding: maximumOutstanding,
      name: 'core',
    );
    requestGrant <= core.requestGrant;
    outstanding <= core.outstanding;
    ReadyValidEgressAttachmentPolicy<RequestType>(
      requiresRetention: false,
      coreGatesTransfer: true,
    ).attach(
      downstream: this.downstreamRequests,
      offerValid: core.requestAvailable,
      payload: core.requestData,
      transfer: requestService,
    );
    ReadyValidIngressAttachmentPolicy<ResponseType>(
      supportsSameCycleReplacement: true,
      coreGatesAccept: true,
    ).attach(
      upstream: this.downstreamResponses,
      canAccept: core.responseCanAccept,
      accept: responseOffer,
      payload: responsePayload,
    );
    for (var requester = 0; requester < requesterCount; requester++) {
      ReadyValidIngressAttachmentPolicy<RequestType>(
        supportsSameCycleReplacement: true,
        coreGatesAccept: true,
      ).attach(
        upstream: this.upstreamRequests[requester],
        canAccept: core.requestAccepted[requester],
        accept: requestOffers[requester],
        payload: requestPayloads[requester],
      );
      ReadyValidEgressAttachmentPolicy<ResponseType>(
        requiresRetention: false,
        coreGatesTransfer: true,
      ).attach(
        downstream: this.upstreamResponses[requester],
        offerValid: core.responseAvailable[requester],
        payload: core.responseData,
        transfer: responseServices[requester],
      );
    }
    invalidResponse <= core.invalidResponse;
  }
}
