// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_write_back_cache.dart
// Ready/valid shell for the write-back word cache.
//
// 2026 December 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// A [WriteBackCache] between a ready/valid client and a ready/valid store.
///
/// `requests` and `responses` face the client; `storeRequests` and
/// `storeResponses` face the store. Reads of cached words and all writes are
/// answered in the cycle after their request transfers, without store
/// traffic. See [WriteBackCache] for misses, write-back, [idle], and
/// response order.
///
/// Response and store-request offers are registered and held unchanged until
/// they transfer. `requests.ready` depends on the offered request, on
/// `responses.ready`, and on `storeResponses.valid`, so the request provider
/// must offer without waiting for `ready`. `storeResponses.ready` depends on
/// `responses.ready`. Add a register slice on a channel to cut one of these
/// paths.
/// {@category Memory}
@experimental
class ReadyValidWriteBackCache<T extends Logic, C extends Logic>
    extends Module {
  /// Requests from the client.
  late final ReadyValidInterface<WriteBackCacheRequest<T, C>> requests;

  /// Responses to the client.
  late final ReadyValidInterface<WriteBackCacheResponse<T, C>> responses;

  /// Operations issued to the store, one at a time.
  late final ReadyValidInterface<WriteBackCacheStoreRequest<T>> storeRequests;

  /// The store's response to each operation.
  late final ReadyValidInterface<T> storeResponses;

  /// The protocol-neutral cache.
  late final WriteBackCache<T, C> core;

  /// High when no request is unanswered and no accepted write is unstored.
  Logic get idle => output('idle');

  /// High when the store offers a response with no operation outstanding.
  Logic get unexpectedStoreResponse => output('unexpectedStoreResponse');

  /// Creates a write-back cache with `setCount` sets of `waysPerSet` words.
  ///
  /// The four interfaces are caller-owned links. The store request and
  /// response data use the client request's data schema.
  /// `memoryConfiguration` and `behavioralControl` select the [core]'s
  /// backing as for [WriteBackCache].
  ReadyValidWriteBackCache({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<WriteBackCacheRequest<T, C>> requests,
    required ReadyValidInterface<WriteBackCacheResponse<T, C>> responses,
    required ReadyValidInterface<WriteBackCacheStoreRequest<T>> storeRequests,
    required ReadyValidInterface<T> storeResponses,
    required int setCount,
    int waysPerSet = 1,
    bool hitUnderMiss = true,
    CacheWriteBackSchedule writeBack = CacheWriteBackSchedule.whenStoreFree,
    MemoryConfiguration? memoryConfiguration,
    bool? behavioralControl,
    super.name = 'ready_valid_write_back_cache',
  }) : super(
          definitionName: 'ReadyValid${WriteBackCache.definitionNameFor(
            requests.data,
            setCount: setCount,
            waysPerSet: waysPerSet,
            hitUnderMiss: hitUnderMiss,
            writeBack: writeBack,
            model: behavioralControl ??
                resolveMemoryConfiguration(memoryConfiguration).backing ==
                    MemoryBacking.model,
          )}',
        ) {
    requests.requireProviderComposableWith(
      ReadyValidContract.validThenReady,
      consumerName: '$name requests',
    );
    responses.requireConsumerComposableWith(
      ReadyValidContract.irrevocable,
      providerName: '$name responses',
    );
    storeRequests.requireConsumerComposableWith(
      ReadyValidContract.irrevocable,
      providerName: '$name store requests',
    );

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.requests = addPairInterface(requests, PairRole.consumer,
        uniquify: (original) => 'request_$original');
    this.responses = addPairInterface(responses, PairRole.provider,
        uniquify: (original) => 'response_$original');
    this.storeRequests = addPairInterface(storeRequests, PairRole.provider,
        uniquify: (original) => 'store_request_$original');
    this.storeResponses = addPairInterface(storeResponses, PairRole.consumer,
        uniquify: (original) => 'store_response_$original');
    addOutput('idle');
    addOutput('unexpectedStoreResponse');

    final requestOffer = Logic(name: 'request_offer');
    final requestPayload = this.requests.data.clone(name: 'request_payload');
    final responseService = Logic(name: 'response_service');
    final storeRequestService = Logic(name: 'store_request_service');
    final storeResponseOffer = Logic(name: 'store_response_offer');
    final storeResponsePayload =
        this.storeResponses.data.clone(name: 'store_response_payload') as T;
    core = WriteBackCache<T, C>(
      clk: localClk,
      reset: localReset,
      requestOffer: requestOffer,
      requestPayload: requestPayload,
      responseService: responseService,
      storeRequestService: storeRequestService,
      storeResponseOffer: storeResponseOffer,
      storeResponsePayload: storeResponsePayload,
      setCount: setCount,
      waysPerSet: waysPerSet,
      hitUnderMiss: hitUnderMiss,
      writeBack: writeBack,
      memoryConfiguration: memoryConfiguration,
      behavioralControl: behavioralControl,
      name: 'core',
    );
    idle <= core.idle;
    unexpectedStoreResponse <= core.unexpectedStoreResponse;
    ReadyValidIngressAttachmentPolicy<WriteBackCacheRequest<T, C>>(
      supportsSameCycleReplacement: true,
      coreGatesAccept: true,
    ).attach(
      upstream: this.requests,
      canAccept: core.requestAccepted,
      accept: requestOffer,
      payload: requestPayload,
    );
    ReadyValidEgressAttachmentPolicy<WriteBackCacheResponse<T, C>>(
      coreGatesTransfer: true,
    ).attach(
      downstream: this.responses,
      offerValid: core.responseAvailable,
      payload: core.responseData,
      transfer: responseService,
    );
    ReadyValidEgressAttachmentPolicy<WriteBackCacheStoreRequest<T>>(
      coreGatesTransfer: true,
    ).attach(
      downstream: this.storeRequests,
      offerValid: core.storeRequestAvailable,
      payload: core.storeRequestData,
      transfer: storeRequestService,
    );
    ReadyValidIngressAttachmentPolicy<T>(
      supportsSameCycleReplacement: true,
      coreGatesAccept: true,
    ).attach(
      upstream: this.storeResponses,
      canAccept: core.storeResponseCanAccept,
      accept: storeResponseOffer,
      payload: storeResponsePayload,
    );
  }
}
