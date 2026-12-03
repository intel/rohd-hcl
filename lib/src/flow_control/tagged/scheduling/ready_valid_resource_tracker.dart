// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_resource_tracker.dart
// Bounded keyed resource attribution across request/response lifecycles.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Tracks one outstanding resource-attributed request for every response key.
///
/// A request is accepted only if its key is in range and unallocated. Its
/// resource is retained until an accepted matching response satisfies
/// `responseCompletion`. Every matched response receives the restored resource;
/// the completed response emits the corresponding one-hot [creditReturn] bit.
/// An optional cancellation quarantines a matching key until its stale response
/// completes; canceled response beats are consumed without being forwarded.
/// A response without an allocated key is consumed and reported through
/// [invalidResponse].
/// Request and response payload schemas are checked independently against
/// their corresponding outputs.
/// {@category Flow Control}
class ReadyValidResourceTracker<RequestType extends Logic,
    ResponseType extends Logic> extends Module {
  /// Number of independently returned resource-credit pools.
  final int resourceCount;

  /// Number of keys that can have a request in flight.
  final int maxTrackedKeys;

  /// Resource-attributed input requests.
  late final ReadyValidInterface<ResourceTransaction<RequestType>>
      upstreamRequests;

  /// Resource-attributed forwarded requests.
  late final ReadyValidInterface<ResourceTransaction<RequestType>>
      downstreamRequests;

  /// Tagged input responses.
  late final ReadyValidInterface<Tagged<ResponseType>> downstreamResponses;

  /// Responses with the originating resource restored.
  late final ReadyValidInterface<ResourceTransaction<ResponseType>>
      upstreamResponses;

  /// Optional accepted cancellation stream for active request tags.
  ///
  /// This component currently uses [TagCancel.tag] and ignores its
  /// policy-defined reason.
  late final ReadyValidInterface<TagCancel>? cancellation;

  /// One return-credit bit per resource.
  Logic get creditReturn => output('creditReturn');

  /// High for a valid request whose key is already in flight.
  Logic get duplicateRequest => output('duplicateRequest');

  /// High for a valid request selecting an unsupported key or resource.
  Logic get invalidRequest => output('invalidRequest');

  /// High for a valid response with no allocated request key.
  Logic get invalidResponse => output('invalidResponse');

  /// High when an optional cancellation quarantines an outstanding key.
  Logic get cancelAccepted => output('cancelAccepted');

  /// High when an optional cancellation names no active key.
  Logic get cancelMiss => output('cancelMiss');

  /// High when an accepted downstream response beat is drained for a canceled
  /// lifecycle.
  Logic get canceledResponse => output('canceledResponse');

  /// Creates a bounded keyed resource tracker.
  ReadyValidResourceTracker(
      {required Logic clk,
      required Logic reset,
      required ReadyValidInterface<ResourceTransaction<RequestType>>
          upstreamRequests,
      required ReadyValidInterface<ResourceTransaction<RequestType>>
          downstreamRequests,
      required ReadyValidInterface<Tagged<ResponseType>> downstreamResponses,
      required ReadyValidInterface<ResourceTransaction<ResponseType>>
          upstreamResponses,
      required this.resourceCount,
      required this.maxTrackedKeys,
      ReadyValidInterface<TagCancel>? cancellation,
      TransactionCompletionPredicate<ResponseType> responseCompletion =
          completesTransactionOnEveryBeat,
      String name = 'ready_valid_resource_tracker'})
      : super(
            definitionName: schemaQualifiedDefinitionName(
              'ReadyValidResourceTracker_R${resourceCount}_'
              'K${maxTrackedKeys}_${upstreamRequests.data.tag.width}_',
              [
                upstreamRequests.data,
                downstreamRequests.data,
                downstreamResponses.data,
                upstreamResponses.data,
              ],
            ),
            name: name) {
    if (resourceCount < 1 || maxTrackedKeys < 1) {
      throw ArgumentError(
          'Resource count and tracked-key count must be positive.');
    }
    final requiredKeyWidth = max(1, maxTrackedKeys.log2Ceil);
    if (upstreamRequests.data.resourceCount != resourceCount ||
        downstreamRequests.data.resourceCount != resourceCount ||
        upstreamResponses.data.resourceCount != resourceCount ||
        upstreamRequests.data.tag.width != downstreamRequests.data.tag.width ||
        upstreamRequests.data.tag.width != downstreamResponses.data.tag.width ||
        upstreamRequests.data.tag.width != upstreamResponses.data.tag.width ||
        upstreamRequests.data.tag.width < requiredKeyWidth) {
      throw ArgumentError('Resource counts and tag widths must support the '
          'configured resource and key spaces.');
    }
    if (!rohdPayloadsCompatible(
            [upstreamRequests.data.data, downstreamRequests.data.data],
            allowRenamedClones: true) ||
        !rohdPayloadsCompatible(
            [downstreamResponses.data.data, upstreamResponses.data.data],
            allowRenamedClones: true)) {
      throw ArgumentError('Request and response payloads must be compatible '
          'with their corresponding outputs.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    if (cancellation != null &&
        cancellation.data.tag.width != upstreamRequests.data.tag.width) {
      throw ArgumentError.value(cancellation, 'cancellation',
          'Must have the same width as the request tag.');
    }
    cancellation?.requireProviderComposableWith(
        ReadyValidContract.readyAndValid,
        consumerName: '$name cancellation');
    this.cancellation = cancellation == null
        ? null
        : addPairInterface(cancellation, PairRole.consumer,
            uniquify: (original) => 'cancellation_$original');
    if (this.cancellation != null) {
      this.cancellation!.ready <= Const(1);
    }
    final localCancelValid = this.cancellation?.accepted ?? Const(0);
    final localCancelTag = this.cancellation == null
        ? Const(0, width: upstreamRequests.data.tag.width)
        : this.cancellation!.data.tag;
    this.upstreamRequests = addPairInterface(
        upstreamRequests, PairRole.consumer,
        uniquify: (original) => 'upstream_request_$original');
    this.downstreamRequests = addPairInterface(
        downstreamRequests, PairRole.provider,
        uniquify: (original) => 'downstream_request_$original');
    this.downstreamResponses = addPairInterface(
        downstreamResponses, PairRole.consumer,
        uniquify: (original) => 'downstream_response_$original');
    this.upstreamResponses = addPairInterface(
        upstreamResponses, PairRole.provider,
        uniquify: (original) => 'upstream_response_$original');
    addOutput('creditReturn', width: resourceCount);
    addOutput('duplicateRequest');
    addOutput('invalidRequest');
    addOutput('invalidResponse');
    addOutput('cancelAccepted');
    addOutput('cancelMiss');
    addOutput('canceledResponse');

    final lifecycleAllocation = ReadyAndValidInterface<Tagged<Logic>>(Tagged(
        Logic(
            name: 'ownedResource',
            width: this.upstreamRequests.data.resource.width),
        tagWidth: this.upstreamRequests.data.tag.width,
        name: 'resourceOwnership'));
    final lifecycleCancel = ReadyAndValidInterface<TagCancel>(TagCancel(
        tagWidth: this.upstreamRequests.data.tag.width,
        name: 'resourceCancellation'));
    final lifecycleRelease = ReadyAndValidInterface<TagRelease>(TagRelease(
        tagWidth: this.upstreamRequests.data.tag.width,
        name: 'resourceRelease'));
    final lifecycle = TaggedLifecycleTracker<Logic>(
        clk: localClk,
        reset: localReset,
        allocation: lifecycleAllocation,
        cancel: lifecycleCancel,
        release: lifecycleRelease,
        lookupTag: this.downstreamResponses.data.tag,
        capacity: maxTrackedKeys,
        name: '${name}_lifecycle');
    final requestMatches = List.generate(
        maxTrackedKeys,
        (index) => this
            .upstreamRequests
            .data
            .tag
            .eq(Const(index, width: this.upstreamRequests.data.tag.width))
            .named('${name}_request_matches_$index'));
    final responseMatches = List.generate(
        maxTrackedKeys,
        (index) => (lifecycle.liveTags[index] &
                this.downstreamResponses.data.tag.eq(Const(index,
                    width: this.downstreamResponses.data.tag.width)))
            .named('${name}_response_matches_$index'));
    final cancelMatches = List.generate(
        maxTrackedKeys,
        (index) => (lifecycle.liveTags[index] &
                ~lifecycle.canceledTags[index] &
                localCancelTag.eq(
                    Const(index, width: this.upstreamRequests.data.tag.width)))
            .named('${name}_cancel_matches_$index'));
    final requestKnown =
        requestMatches.rconcat().or().named('${name}_request_known');
    final requestAllocated = List.generate(maxTrackedKeys,
            (index) => requestMatches[index] & lifecycle.liveTags[index])
        .rconcat()
        .or()
        .named('${name}_request_allocated');
    final resourceCountIsPowerOfTwo =
        (resourceCount & (resourceCount - 1)) == 0;
    final resourceKnown = (resourceCountIsPowerOfTwo
            ? Const(1)
            : this.upstreamRequests.data.resource.lt(Const(resourceCount,
                width: this.upstreamRequests.data.resource.width)))
        .named('${name}_resource_known');
    final activeResponseMatches = List.generate(
        maxTrackedKeys,
        (index) => (responseMatches[index] & ~lifecycle.canceledTags[index])
            .named('${name}_active_response_matches_$index'));
    final canceledResponseMatches = List.generate(
        maxTrackedKeys,
        (index) => (responseMatches[index] & lifecycle.canceledTags[index])
            .named('${name}_canceled_response_matches_$index'));
    final responseMapped =
        activeResponseMatches.rconcat().or().named('${name}_response_mapped');
    final responseCanceled = canceledResponseMatches
        .rconcat()
        .or()
        .named('${name}_response_canceled');
    final requestAccepted = Logic(name: '${name}_request_accepted');
    final responseAccepted = Logic(name: '${name}_response_accepted');
    final responseComplete =
        responseCompletion(this.downstreamResponses.data.data)
            .named('${name}_response_complete');
    if (responseComplete.width != 1) {
      throw ArgumentError.value(responseCompletion, 'responseCompletion',
          'Must produce a one-bit completion predicate.');
    }
    final responseCompleted = (responseAccepted & responseComplete)
        .named('${name}_response_completed');
    final requestCompletesResponse = (List.generate(
              maxTrackedKeys,
              (index) => requestMatches[index] & responseMatches[index],
            ).rconcat().or() &
            responseCompleted)
        .named('${name}_request_completes_response');
    final requestAvailable = (requestKnown &
            (~requestAllocated | requestCompletesResponse) &
            resourceKnown)
        .named('${name}_request_available');

    this.downstreamRequests.valid <=
        this.upstreamRequests.valid & requestAvailable;
    this.upstreamRequests.ready <=
        this.downstreamRequests.ready & requestAvailable;
    this.downstreamRequests.data <= this.upstreamRequests.data;
    duplicateRequest <=
        this.upstreamRequests.valid &
            requestKnown &
            requestAllocated &
            ~requestCompletesResponse;
    invalidRequest <=
        this.upstreamRequests.valid & ~requestAvailable & ~requestAllocated;

    this.upstreamResponses.valid <=
        this.downstreamResponses.valid & responseMapped;
    this.downstreamResponses.ready <=
        this.upstreamResponses.ready | ~responseMapped | responseCanceled;
    this.upstreamResponses.data.data <= this.downstreamResponses.data.data;
    this.upstreamResponses.data.tag <= this.downstreamResponses.data.tag;
    Logic responseResource =
        Const(0, width: this.upstreamResponses.data.resource.width);
    for (var index = maxTrackedKeys - 1; index >= 0; index--) {
      responseResource = mux(responseMatches[index], lifecycle.entryData[index],
              responseResource)
          .named('${name}_response_resource_$index');
    }
    this.upstreamResponses.data.resource <= responseResource;
    invalidResponse <=
        this.downstreamResponses.valid & ~responseMapped & ~responseCanceled;

    final creditReturns = List<Logic>.generate(resourceCount, (_) => Const(0));
    for (var resource = 0; resource < resourceCount; resource++) {
      for (var key = 0; key < maxTrackedKeys; key++) {
        final resourceMatches = lifecycle.entryData[key]
            .eq(Const(resource, width: lifecycle.entryData[key].width))
            .named('${name}_resource_${resource}_matches_key_$key');
        creditReturns[resource] = (creditReturns[resource] |
                (responseCompleted & responseMatches[key] & resourceMatches))
            .named('${name}_credit_return_${resource}_through_$key');
      }
    }
    creditReturn <= creditReturns.rconcat();

    requestAccepted <=
        this.upstreamRequests.valid & this.upstreamRequests.ready;
    responseAccepted <=
        this.downstreamResponses.valid &
            (responseMapped | responseCanceled) &
            this.downstreamResponses.ready;
    final cancellationMapped =
        cancelMatches.rconcat().or().named('${name}_cancellation_mapped');
    final cancellationCompletesResponse = (responseCompleted &
            List.generate(maxTrackedKeys,
                    (index) => cancelMatches[index] & responseMatches[index])
                .rconcat()
                .or())
        .named('${name}_cancellation_completes_response');
    final cancellationAccepted =
        (localCancelValid & cancellationMapped & ~cancellationCompletesResponse)
            .named('${name}_cancellation_accepted');
    cancelAccepted <= cancellationAccepted;
    cancelMiss <= localCancelValid & ~cancellationMapped;
    canceledResponse <= responseAccepted & responseCanceled;
    lifecycleAllocation.valid <= requestAccepted;
    lifecycleAllocation.data.data <= this.upstreamRequests.data.resource;
    lifecycleAllocation.data.tag <= this.upstreamRequests.data.tag;
    lifecycleCancel.valid <= cancellationAccepted;
    lifecycleCancel.data.tag <= localCancelTag;
    lifecycleCancel.data.reason <= Const(0);
    lifecycleRelease.valid <= responseCompleted;
    lifecycleRelease.data.tag <= this.downstreamResponses.data.tag;
  }
}
