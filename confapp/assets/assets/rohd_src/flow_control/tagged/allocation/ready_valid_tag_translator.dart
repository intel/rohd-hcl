// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_tag_translator.dart
// Protocol-neutral compact tag allocation and response matching.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Translates caller tags to a bounded compact tag space and restores them.
///
/// A request is accepted only while an unallocated compact tag exists and the
/// downstream request consumer accepts it. The original tag remains reserved
/// until a response bearing the compact tag satisfies `responseCompletion`.
/// Invalid response tags are consumed and flagged by [invalidResponse].
/// A stalled request retains its compact tag; request valid and payload retain
/// the input provider's contract. Cancellation quarantines its matching mapping
/// unless that mapping's final response transfers on the same edge.
/// {@category Flow Control}
class ReadyValidTagTranslator<RequestType extends Logic,
    ResponseType extends Logic> extends Module {
  /// Maximum number of mapped requests that may be in flight.
  final int maxInFlight;

  /// Width of generated compact tags.
  final int compactTagWidth;

  /// Stable identity of the compact-tag allocation policy.
  final String allocationPolicyName;

  /// Request channel carrying caller-owned tags.
  late final ReadyValidInterface<Tagged<RequestType>> upstreamRequests;

  /// Request channel carrying compact tags.
  late final ReadyValidInterface<Tagged<RequestType>> downstreamRequests;

  /// Response channel carrying compact tags.
  late final ReadyValidInterface<Tagged<ResponseType>> downstreamResponses;

  /// Response channel with caller tags restored.
  late final ReadyValidInterface<Tagged<ResponseType>> upstreamResponses;

  /// Optional accepted cancellation stream for caller-owned tags.
  ///
  /// This component currently uses [TagCancel.tag] and ignores its
  /// policy-defined reason.
  late final ReadyValidInterface<TagCancel>? cancellation;

  static String _cancellationLabel(
          ReadyValidInterface<TagCancel>? cancellation) =>
      cancellation == null
          ? 'NoCancel'
          : 'CancelR${cancellation.data.reasonWidth}';

  /// High when an accepted downstream response has no outstanding mapping.
  Logic get invalidResponse => output('invalidResponse');

  /// High when a request selects no configured compact-tag domain.
  Logic get invalidRequestDomain => output('invalidRequestDomain');

  /// High when an optional cancellation quarantines an outstanding caller tag.
  Logic get cancelAccepted => output('cancelAccepted');

  /// High when an optional cancellation names no outstanding caller tag.
  Logic get cancelMiss => output('cancelMiss');

  /// High when a response drains a previously canceled mapping.
  Logic get canceledResponse => output('canceledResponse');

  /// High when an outstanding mapping is quarantined due to its timeout.
  Logic get timedOut => output('timedOut');

  /// One bit per compact tag that timed out in the current cycle.
  Logic get timedOutCompactTags => output('timedOutCompactTags');

  /// Caller tag selected by the current timeout event.
  ///
  /// When multiple mappings expire together, this exposes the lowest compact
  /// tag's caller identity and [timedOutCompactTags] preserves every timeout.
  Logic get timedOutCallerTag => output('timedOutCallerTag');

  /// High while draining a stale response for a timed-out mapping.
  Logic get timedOutResponse => output('timedOutResponse');

  /// Creates a bounded tag translator.
  ///
  /// Give each custom [responseCompletion] policy a distinct, stable
  /// SystemVerilog-safe [responseCompletionName] for its generated definition.
  ReadyValidTagTranslator(
      {required Logic clk,
      required Logic reset,
      required ReadyValidInterface<Tagged<RequestType>> upstreamRequests,
      required ReadyValidInterface<Tagged<RequestType>> downstreamRequests,
      required ReadyValidInterface<Tagged<ResponseType>> downstreamResponses,
      required ReadyValidInterface<Tagged<ResponseType>> upstreamResponses,
      required this.maxInFlight,
      ReadyValidInterface<TagCancel>? cancellation,
      Logic? requestDomain,
      List<int>? compactTagDomains,
      int? timeoutCycles,
      TransactionCompletionPredicate<ResponseType> responseCompletion =
          completesTransactionOnEveryBeat,
      String responseCompletionName = 'everyBeat',
      IndexAllocationGenerator allocationGenerator =
          lowestFreeIndexAllocationGenerator,
      this.allocationPolicyName = 'lowestFree',
      String name = 'ready_valid_tag_translator'})
      : compactTagWidth = max(1, maxInFlight.log2Ceil),
        super(
            definitionName: 'ReadyValidTagTranslator_N${maxInFlight}_'
                '${upstreamRequests.data.tag.width}_'
                '${downstreamRequests.data.tag.width}_'
                'P${allocationPolicyName}_C${responseCompletionName}_'
                'Timeout${timeoutCycles ?? 0}_'
                'Domains${compactTagDomains?.join('x') ?? 'none'}_'
                '${_cancellationLabel(cancellation)}_'
                'Req${upstreamRequests.data.data.width}_'
                'Rsp${downstreamResponses.data.data.width}',
            name: name) {
    if (maxInFlight < 1) {
      throw ArgumentError.value(
          maxInFlight, 'maxInFlight', 'Must be positive.');
    }
    if (!RegExp(r'^[A-Za-z][A-Za-z0-9_]*$').hasMatch(allocationPolicyName)) {
      throw ArgumentError.value(allocationPolicyName, 'allocationPolicyName',
          'Must be a valid SystemVerilog identifier fragment.');
    }
    if (!identical(allocationGenerator, lowestFreeIndexAllocationGenerator) &&
        allocationPolicyName == 'lowestFree') {
      throw ArgumentError.value(allocationPolicyName, 'allocationPolicyName',
          'A custom allocation generator requires a distinct policy name.');
    }
    if (!RegExp(r'^[A-Za-z][A-Za-z0-9_]*$').hasMatch(responseCompletionName)) {
      throw ArgumentError.value(
          responseCompletionName,
          'responseCompletionName',
          'Must be a valid SystemVerilog identifier fragment.');
    }
    if (!identical(responseCompletion, completesTransactionOnEveryBeat) &&
        responseCompletionName == 'everyBeat') {
      throw ArgumentError.value(
          responseCompletionName,
          'responseCompletionName',
          'A custom completion predicate requires a distinct policy name.');
    }
    if (downstreamRequests.data.tag.width != compactTagWidth ||
        downstreamResponses.data.tag.width != compactTagWidth ||
        upstreamResponses.data.tag.width != upstreamRequests.data.tag.width) {
      throw ArgumentError(
          'Compact tags must have width $compactTagWidth and upstream '
          'request and response tag widths must match.');
    }
    if (!rohdPayloadsCompatible(
            [upstreamRequests.data.data, downstreamRequests.data.data],
            ignoreConstantNames: true) ||
        !rohdPayloadsCompatible(
            [downstreamResponses.data.data, upstreamResponses.data.data],
            ignoreConstantNames: true)) {
      throw ArgumentError('Request and response payloads must be compatible.');
    }
    if ((requestDomain == null) != (compactTagDomains == null)) {
      throw ArgumentError(
          'requestDomain and compactTagDomains must be provided together.');
    }
    if (compactTagDomains != null &&
        (compactTagDomains.length != maxInFlight ||
            compactTagDomains.any((domain) => domain < 0))) {
      throw ArgumentError.value(compactTagDomains, 'compactTagDomains',
          'Must provide one non-negative domain for every compact tag.');
    }
    if (timeoutCycles != null && timeoutCycles < 1) {
      throw ArgumentError.value(
          timeoutCycles, 'timeoutCycles', 'Must be at least one.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    if (cancellation != null &&
        cancellation.data.tag.width != upstreamRequests.data.tag.width) {
      throw ArgumentError.value(cancellation, 'cancellation',
          'Must have the same width as the upstream request tag.');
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
    final domainWidth = compactTagDomains == null
        ? 1
        : max(1, (compactTagDomains.reduce(max) + 1).log2Ceil);
    if (requestDomain != null && requestDomain.width != domainWidth) {
      throw ArgumentError.value(requestDomain, 'requestDomain',
          'Must have width $domainWidth for compactTagDomains.');
    }
    final localRequestDomain = requestDomain == null
        ? Const(0, width: domainWidth)
        : addInput('requestDomain', requestDomain, width: domainWidth);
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
    addOutput('invalidResponse');
    addOutput('invalidRequestDomain');
    addOutput('cancelAccepted');
    addOutput('cancelMiss');
    addOutput('canceledResponse');
    addOutput('timedOut');
    addOutput('timedOutCompactTags', width: maxInFlight);
    addOutput('timedOutCallerTag', width: this.upstreamRequests.data.tag.width);
    addOutput('timedOutResponse');

    final timedOutState =
        List.generate(maxInFlight, (index) => Logic(name: 'timed_out_$index'));
    final lifecycleAllocation = ReadyAndValidInterface<Tagged<Logic>>(Tagged(
        Logic(name: 'callerTag', width: this.upstreamRequests.data.tag.width),
        tagWidth: compactTagWidth,
        name: 'tagMapping'));
    final lifecycleCancel = ReadyAndValidInterface<TagCancel>(
        TagCancel(tagWidth: compactTagWidth, name: 'mappingCancellation'));
    final lifecycleCancellationMask = ReadyAndValidInterface<Logic>(
        Logic(name: 'cancellationMask', width: maxInFlight));
    final lifecycleRelease = ReadyAndValidInterface<TagRelease>(
        TagRelease(tagWidth: compactTagWidth, name: 'mappingRelease'));
    final lifecycle = TaggedLifecycleTracker<Logic>(
        clk: localClk,
        reset: localReset,
        allocation: lifecycleAllocation,
        cancel: lifecycleCancel,
        cancellationMask: lifecycleCancellationMask,
        release: lifecycleRelease,
        lookupTag: this.downstreamResponses.data.tag,
        capacity: maxInFlight,
        name: 'lifecycle');
    lifecycleCancel.valid <= Const(0);
    lifecycleCancel.data.tag <= Const(0, width: compactTagWidth);
    lifecycleCancel.data.reason <= Const(0);
    final requestAccepted = Logic(name: 'request_accepted');
    final domainMatches = List.generate(
        maxInFlight,
        (index) => (compactTagDomains == null
                ? Const(1)
                : localRequestDomain
                    .eq(Const(compactTagDomains[index], width: domainWidth)))
            .named('domain_matches_$index'));
    final responseMatches = List.generate(
        maxInFlight, (index) => Logic(name: 'response_match_$index'));
    Combinational([
      for (var index = 0; index < maxInFlight; index++)
        responseMatches[index] <
            lifecycle.liveTags[index] &
                this
                    .downstreamResponses
                    .data
                    .tag
                    .eq(Const(index, width: compactTagWidth)),
    ]);
    final responseComplete =
        responseCompletion(this.downstreamResponses.data.data)
            .named('response_complete');
    if (responseComplete.width != 1) {
      throw ArgumentError.value(responseCompletion, 'responseCompletion',
          'Must produce a one-bit completion predicate.');
    }
    final responseCompleted = (this.downstreamResponses.valid &
            responseMatches.rconcat().or() &
            this.downstreamResponses.ready &
            responseComplete)
        .named('response_completed');
    final availableTags = List.generate(
        maxInFlight,
        (index) =>
            (~lifecycle.liveTags[index] |
                (responseCompleted & responseMatches[index])) &
            domainMatches[index]);
    final allocationCandidate = allocationGenerator(
        available: availableTags,
        accepted: requestAccepted,
        clk: localClk,
        reset: localReset,
        name: 'allocation');
    if (allocationCandidate.length != maxInFlight) {
      throw ArgumentError.value(allocationGenerator, 'allocationGenerator',
          'Must produce one grant bit for each compact tag.');
    }
    final allocation = GrantRetainer(
      clk: localClk,
      reset: localReset,
      candidate: allocationCandidate.rconcat(),
      requests: availableTags.rconcat(),
      capture: this.downstreamRequests.stalled,
      release: requestAccepted,
      name: 'request_allocation',
    );
    final allocateGrant = [
      for (var index = 0; index < maxInFlight; index++) allocation.grant[index],
    ];
    final cancelMatches = List.generate(
        maxInFlight, (index) => Logic(name: 'cancel_match_$index'));

    Combinational([
      for (var index = 0; index < maxInFlight; index++)
        cancelMatches[index] <
            lifecycle.liveTags[index] &
                ~lifecycle.canceledTags[index] &
                lifecycle.entryData[index].eq(localCancelTag),
    ]);

    final allocationAvailable =
        allocateGrant.rconcat().or().named('allocation_available');
    this.downstreamRequests.valid <=
        this.upstreamRequests.valid & allocationAvailable;
    this.upstreamRequests.ready <=
        this.downstreamRequests.ready & allocationAvailable;
    this.downstreamRequests.data.data <= this.upstreamRequests.data.data;
    Logic compactTag = Const(0, width: compactTagWidth);
    for (var index = maxInFlight - 1; index >= 0; index--) {
      compactTag = mux(allocateGrant[index],
              Const(index, width: compactTagWidth), compactTag)
          .named('compact_tag_$index');
    }
    this.downstreamRequests.data.tag <= compactTag;
    final domainAvailable =
        domainMatches.rconcat().or().named('domain_available');
    invalidRequestDomain <= this.upstreamRequests.valid & ~domainAvailable;

    final activeResponseMatches = List.generate(
        maxInFlight,
        (index) => (responseMatches[index] & ~lifecycle.canceledTags[index])
            .named('active_response_matches_$index'));
    final canceledResponseMatches = List.generate(
        maxInFlight,
        (index) => (responseMatches[index] & lifecycle.canceledTags[index])
            .named('canceled_response_matches_$index'));
    final timedOutResponseMatches = List.generate(
        maxInFlight,
        (index) => (canceledResponseMatches[index] & timedOutState[index])
            .named('timed_out_response_matches_$index'));
    final responseMapped =
        activeResponseMatches.rconcat().or().named('response_mapped');
    final responseCanceled =
        canceledResponseMatches.rconcat().or().named('response_canceled');
    final responseTimedOut =
        timedOutResponseMatches.rconcat().or().named('response_timed_out');
    this.upstreamResponses.valid <=
        this.downstreamResponses.valid & responseMapped;
    this.downstreamResponses.ready <=
        this.upstreamResponses.ready | ~responseMapped | responseCanceled;
    this.upstreamResponses.data.data <= this.downstreamResponses.data.data;
    var restoredTag = lifecycle.entryData.last;
    for (var index = maxInFlight - 2; index >= 0; index--) {
      restoredTag = mux(activeResponseMatches[index],
              lifecycle.entryData[index], restoredTag)
          .named('restored_tag_$index');
    }
    this.upstreamResponses.data.tag <= restoredTag;
    invalidResponse <=
        this.downstreamResponses.valid & ~responseMapped & ~responseCanceled;
    canceledResponse <= this.downstreamResponses.valid & responseCanceled;
    timedOutResponse <= this.downstreamResponses.valid & responseTimedOut;

    requestAccepted <=
        this.upstreamRequests.valid & this.upstreamRequests.ready;
    final cancellationMapped =
        cancelMatches.rconcat().or().named('cancellation_mapped');
    final cancellationCompletesResponse = (responseCompleted &
            List.generate(maxInFlight,
                    (index) => cancelMatches[index] & responseMatches[index])
                .rconcat()
                .or())
        .named('cancellation_completes_response');
    // Only the final response of the canceled mapping wins this race.
    final cancellationAccepted =
        (localCancelValid & cancellationMapped & ~cancellationCompletesResponse)
            .named('cancellation_accepted');
    final timeoutWidth =
        timeoutCycles == null ? 1 : max(1, timeoutCycles.log2Ceil);
    final timeoutCounters = timeoutCycles == null
        ? <Logic>[]
        : List.generate(maxInFlight,
            (index) => Logic(name: 'timeout_$index', width: timeoutWidth));
    final timedOutEntries = timeoutCycles == null
        ? List<Logic>.filled(maxInFlight, Const(0))
        : List.generate(
            maxInFlight,
            (index) => (lifecycle.liveTags[index] &
                    ~lifecycle.canceledTags[index] &
                    timeoutCounters[index].eq(timeoutCycles - 1) &
                    ~(responseCompleted & responseMatches[index]))
                .named('timed_out_entry_$index'));
    final timeoutOccurred =
        timedOutEntries.rconcat().or().named('timeout_occurred');
    Logic timeoutCallerTag =
        Const(0, width: this.upstreamRequests.data.tag.width);
    for (var index = maxInFlight - 1; index >= 0; index--) {
      timeoutCallerTag = mux(timedOutEntries[index], lifecycle.entryData[index],
              timeoutCallerTag)
          .named('timeout_caller_tag_$index');
    }
    cancelAccepted <= cancellationAccepted;
    cancelMiss <= localCancelValid & ~cancellationMapped;
    timedOut <= timeoutOccurred;
    timedOutCompactTags <= timedOutEntries.rconcat();
    timedOutCallerTag <= timeoutCallerTag;
    lifecycleAllocation.valid <= requestAccepted;
    lifecycleAllocation.data.data <= this.upstreamRequests.data.tag;
    lifecycleAllocation.data.tag <= compactTag;
    lifecycleCancellationMask.valid <= cancellationAccepted | timeoutOccurred;
    lifecycleCancellationMask.data <=
        List.generate(
            maxInFlight,
            (index) =>
                (cancellationAccepted & cancelMatches[index]) |
                timedOutEntries[index]).rconcat();
    lifecycleRelease.valid <= responseCompleted;
    lifecycleRelease.data.tag <= this.downstreamResponses.data.tag;
    Sequential(localClk, reset: localReset, resetValues: {
      for (final entry in timedOutState) entry: 0,
      for (final counter in timeoutCounters) counter: 0
    }, [
      for (var index = 0; index < maxInFlight; index++) ...[
        timedOutState[index] <
            (timedOutState[index] | timedOutEntries[index]) &
                ~(responseCompleted & responseMatches[index]),
        if (timeoutCycles != null)
          If(requestAccepted & allocateGrant[index], then: [
            timeoutCounters[index] < 0,
          ], orElse: [
            If(responseCompleted & responseMatches[index], then: [
              timeoutCounters[index] < 0,
            ], orElse: [
              If(
                  lifecycle.liveTags[index] &
                      ~lifecycle.canceledTags[index] &
                      ~timeoutCounters[index].eq(timeoutCycles - 1),
                  then: [
                    timeoutCounters[index] <
                        timeoutCounters[index] + Const(1, width: timeoutWidth),
                  ])
            ])
          ]),
      ]
    ]);
  }
}
