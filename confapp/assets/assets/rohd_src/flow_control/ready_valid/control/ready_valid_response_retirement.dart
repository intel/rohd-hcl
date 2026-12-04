// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_response_retirement.dart
// Keyed completion-aware ordered response retirement.
//
// 2026 August 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Retires keyed responses in request order through a completion predicate.
///
/// Accepted `requestKey` values form an ordered token queue. Only a response
/// matching the oldest key may pass downstream; a multi-beat response retains
/// that token until `responseCompletion` is true on an accepted beat. This is
/// a retirement gate, so it backpressures later responses rather than storing
/// them. A binding that must absorb out-of-order responses composes per-key
/// buffering ahead of this gate.
/// {@category Flow Control}
class ReadyValidResponseRetirementGate<ResponseLogicType extends Logic>
    extends Module {
  /// Maximum outstanding request keys retained in order.
  final int depth;

  /// Response input.
  late final ReadyValidInterface<ResponseLogicType> upstream;

  /// Responses released in request order.
  late final ReadyValidInterface<ResponseLogicType> downstream;

  /// High when another request key can be accepted.
  Logic get requestReady => output('requestReady');

  /// High when a request key is accepted.
  Logic get requestAccepted => output('requestAccepted');

  /// Oldest key awaiting completion; undefined while [empty].
  Logic get headKey => output('headKey');

  /// High while no request key awaits a response.
  Logic get empty => output('empty');

  /// Creates a keyed response retirement gate.
  ReadyValidResponseRetirementGate(
      {required Logic clk,
      required Logic reset,
      required Logic requestValid,
      required Logic requestKey,
      required ReadyValidInterface<ResponseLogicType> upstream,
      required ReadyValidInterface<ResponseLogicType> downstream,
      required this.depth,
      required TransactionKeyGenerator<ResponseLogicType> responseKey,
      TransactionCompletionPredicate<ResponseLogicType> responseCompletion =
          completesTransactionOnEveryBeat,
      String name = 'ready_valid_response_retirement_gate'})
      : super(
            definitionName: 'ReadyValidResponseRetirementGate_D${depth}_'
                'K${requestKey.width}_${upstream.data.name}_'
                '${payloadShapesIdentity([upstream.data, downstream.data])}',
            name: name) {
    if (depth < 1) {
      throw ArgumentError.value(depth, 'depth', 'Must be positive.');
    }
    if (!rohdPayloadsCompatible([upstream.data, downstream.data],
        ignoreConstantNames: true)) {
      throw ArgumentError('Response payloads must be compatible.');
    }
    upstream.requireProviderComposableWith(ReadyValidContract.validThenReady,
        consumerName: '$name upstream');
    downstream.requireConsumerComposableWith(ReadyValidContract.readyAndValid,
        providerName: name);
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localRequestValid = addInput('requestValid', requestValid);
    final localRequestKey =
        addInput('requestKey', requestKey, width: requestKey.width);
    this.upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    this.downstream = addPairInterface(downstream, PairRole.provider,
        uniquify: (original) => 'downstream_$original');
    addOutput('requestReady');
    addOutput('requestAccepted');
    addOutput('headKey', width: requestKey.width);
    addOutput('empty');

    final responseKeyValue =
        responseKey(this.upstream.data).named('${name}_response_key');
    final completes = responseCompletion(this.upstream.data)
        .named('${name}_response_complete');
    if (responseKeyValue.width != requestKey.width || completes.width != 1) {
      throw ArgumentError('Response key must match requestKey width and '
          'completion must be one bit.');
    }
    final responseAccepted = Logic(name: '${name}_response_accepted');
    final requestAccepted = Logic(name: '${name}_request_accepted');
    final completesAccepted =
        (responseAccepted & completes).named('${name}_completes_accepted');
    final tokenFifo = Fifo(localClk, localReset,
        writeEnable: requestAccepted,
        writeData: localRequestKey,
        readEnable: completesAccepted,
        depth: depth,
        name: '${name}_keys');
    final keyMatches =
        (~tokenFifo.empty & tokenFifo.readData.eq(responseKeyValue))
            .named('${name}_key_matches');

    requestReady <= ~tokenFifo.full | completesAccepted;
    requestAccepted <= localRequestValid & requestReady;
    headKey <= tokenFifo.readData;
    empty <= tokenFifo.empty;
    this.downstream.valid <= this.upstream.valid & keyMatches;
    this.downstream.data <= this.upstream.data;
    this.upstream.ready <= keyMatches & this.downstream.ready;
    responseAccepted <= this.downstream.valid & this.downstream.ready;
  }
}

/// Captures bounded out-of-order responses and releases them in request order.
///
/// A request key can be outstanding once at a time. Accepted responses are
/// retained by key until that key is oldest in the request-order FIFO. A key
/// remains outstanding through non-final response beats and becomes available
/// only after its accepted final beat. This is appropriate for bounded key
/// spaces such as compact tags or source IDs; `keyCount` and
/// `responseDepthPerKey` make its storage cost explicit.
/// {@category Flow Control}
class ReadyValidBufferedResponseRetirement<ResponseLogicType extends Logic>
    extends Module {
  /// Number of supported response keys, starting from zero.
  final int keyCount;

  /// Maximum outstanding request keys retained in order.
  final int requestDepth;

  /// Buffered response beats available for each outstanding key.
  final int responseDepthPerKey;

  /// Response input, which may arrive out of request order.
  late final ReadyValidInterface<ResponseLogicType> upstream;

  /// Responses released in request order.
  late final ReadyValidInterface<ResponseLogicType> downstream;

  /// High when the presented request key can be accepted.
  Logic get requestReady => output('requestReady');

  /// High when a request key is accepted.
  Logic get requestAccepted => output('requestAccepted');

  /// High for a request key outside the configured key domain.
  Logic get invalidRequestKey => output('invalidRequestKey');

  /// High for a response key outside the configured key domain or not owned.
  Logic get invalidResponseKey => output('invalidResponseKey');

  /// Oldest request key awaiting a final response beat; undefined while empty.
  Logic get headKey => output('headKey');

  /// High while no request key awaits completion.
  Logic get empty => output('empty');

  /// Creates a bounded keyed response reorder and retirement block.
  ReadyValidBufferedResponseRetirement(
      {required Logic clk,
      required Logic reset,
      required Logic requestValid,
      required Logic requestKey,
      required ReadyValidInterface<ResponseLogicType> upstream,
      required ReadyValidInterface<ResponseLogicType> downstream,
      required this.keyCount,
      required this.requestDepth,
      required this.responseDepthPerKey,
      required TransactionKeyGenerator<ResponseLogicType> responseKey,
      TransactionCompletionPredicate<ResponseLogicType> responseCompletion =
          completesTransactionOnEveryBeat,
      String name = 'ready_valid_buffered_response_retirement'})
      : super(
            definitionName: 'ReadyValidBufferedResponseRetirement_K${keyCount}_'
                'R${requestDepth}_B${responseDepthPerKey}_'
                'W${requestKey.width}_${upstream.data.name}_'
                '${payloadShapesIdentity([upstream.data, downstream.data])}',
            name: name) {
    if (keyCount < 1 || requestDepth < 1 || responseDepthPerKey < 1) {
      throw ArgumentError('Key count and FIFO depths must be positive.');
    }
    if (!rohdPayloadsCompatible([upstream.data, downstream.data],
        ignoreConstantNames: true)) {
      throw ArgumentError('Response payloads must be compatible.');
    }
    final minimumKeyWidth = max(1, keyCount.log2Ceil);
    if (requestKey.width < minimumKeyWidth) {
      throw ArgumentError.value(
          requestKey, 'requestKey', 'Must represent every configured key.');
    }
    final keyWidth = requestKey.width;
    upstream.requireProviderComposableWith(ReadyValidContract.validThenReady,
        consumerName: '$name upstream');
    downstream.requireConsumerComposableWith(ReadyValidContract.readyAndValid,
        providerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localRequestValid = addInput('requestValid', requestValid);
    final localRequestKey =
        addInput('requestKey', requestKey, width: requestKey.width);
    this.upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    this.downstream = addPairInterface(downstream, PairRole.provider,
        uniquify: (original) => 'downstream_$original');
    addOutput('requestReady');
    addOutput('requestAccepted');
    addOutput('invalidRequestKey');
    addOutput('invalidResponseKey');
    addOutput('headKey', width: requestKey.width);
    addOutput('empty');

    final responseKeyValue =
        responseKey(this.upstream.data).named('${name}_response_key');
    final completes = responseCompletion(this.upstream.data)
        .named('${name}_response_complete');
    if (responseKeyValue.width != requestKey.width || completes.width != 1) {
      throw ArgumentError('Response key must match requestKey width and '
          'completion must be one bit.');
    }
    final requestMatches = List.generate(
        keyCount,
        (key) => localRequestKey
            .eq(Const(key, width: localRequestKey.width))
            .named('${name}_request_matches_$key'));
    final responseMatches = List.generate(
        keyCount,
        (key) => responseKeyValue
            .eq(Const(key, width: responseKeyValue.width))
            .named('${name}_response_matches_$key'));
    final requestKeyValid =
        requestMatches.rconcat().or().named('${name}_request_key_valid');
    final responseKeyValid =
        responseMatches.rconcat().or().named('${name}_response_key_valid');
    final requestAccepted = Logic(name: '${name}_request_accepted');
    final responseCompleted = Logic(name: '${name}_response_completed');
    final outstanding =
        List.generate(keyCount, (key) => Logic(name: '${name}_key_$key'));
    final requestTokens = ReadyAndValidInterface<Logic>(
        Logic(name: 'requestKey', width: keyWidth));
    final orderedTokens = IrrevocableReadyValidInterface<Logic>(
        Logic(name: 'orderedKey', width: keyWidth));
    final tokenQueue = ReadyValidQueue<Logic>(
        clk: localClk,
        reset: localReset,
        upstream: requestTokens,
        downstream: orderedTokens,
        depth: requestDepth,
        name: '${name}_requests');
    final completionInput =
        ValidThenReadyInterface<TaggedCompletion<ResponseLogicType>>(
            TaggedCompletion<ResponseLogicType>(
                this.upstream.data.cloneTyped(name: 'response'),
                tagWidth: keyWidth,
                name: 'capturedCompletion'));
    final selectedCompletion =
        IrrevocableReadyValidInterface<TaggedCompletion<ResponseLogicType>>(
            TaggedCompletion<ResponseLogicType>(
                this.upstream.data.cloneTyped(name: 'selectedResponse'),
                tagWidth: keyWidth,
                name: 'selectedCompletion'));
    final completionCancel = ReadyAndValidInterface<TagCancel>(
        TagCancel(tagWidth: keyWidth, name: 'completionCancel'));
    completionCancel.valid <= Const(0);
    completionCancel.data <= Const(0, width: completionCancel.data.width);
    ReadyValidTaggedCompletionBuffer<ResponseLogicType>(
        clk: localClk,
        reset: localReset,
        upstream: completionInput,
        cancel: completionCancel,
        selectedTag: orderedTokens.data,
        downstream: selectedCompletion,
        tagCount: keyCount,
        depthPerTag: responseDepthPerKey,
        name: '${name}_responses');
    final retiredCompletion =
        IrrevocableReadyValidInterface<TaggedCompletion<ResponseLogicType>>(
            TaggedCompletion<ResponseLogicType>(
                this.upstream.data.cloneTyped(name: 'retiredResponse'),
                tagWidth: keyWidth,
                name: 'retiredCompletion'));
    ReadyValidRetirementSelector<ResponseLogicType>(
        order: orderedTokens,
        completion: selectedCompletion,
        downstream: retiredCompletion,
        name: '${name}_selector');
    final headMatches = List.generate(
        keyCount,
        (key) => (orderedTokens.valid &
                orderedTokens.data.eq(Const(key, width: keyWidth)))
            .named('${name}_head_matches_$key'));

    final requestKeyCompletes = (List.generate(
              keyCount,
              (key) => requestMatches[key] & headMatches[key],
            ).rconcat().or() &
            responseCompleted)
        .named('${name}_request_key_completes');
    requestReady <=
        requestTokens.ready &
            requestKeyValid &
            (~List.generate(keyCount,
                        (key) => requestMatches[key] & outstanding[key])
                    .rconcat()
                    .or() |
                requestKeyCompletes);
    requestAccepted <= localRequestValid & requestReady;
    requestTokens.valid <= requestAccepted;
    requestTokens.data <= localRequestKey;
    invalidRequestKey <= localRequestValid & ~requestKeyValid;
    final responseOwned = List.generate(
            keyCount, (key) => responseMatches[key] & outstanding[key])
        .rconcat()
        .or()
        .named('${name}_response_owned');
    invalidResponseKey <=
        this.upstream.valid & ~(responseKeyValid & responseOwned);
    this.upstream.ready <=
        responseKeyValid & responseOwned & completionInput.ready;
    completionInput.valid <=
        this.upstream.valid & responseKeyValid & responseOwned;
    completionInput.data.data <= this.upstream.data;
    completionInput.data.tag <= responseKeyValue;
    completionInput.data.finalBeat <= completes;
    this.downstream.valid <= retiredCompletion.valid;
    this.downstream.data <= retiredCompletion.data.data;
    retiredCompletion.ready <= this.downstream.ready;
    responseCompleted <=
        retiredCompletion.accepted & retiredCompletion.data.finalBeat;
    headKey <= orderedTokens.data;
    empty <= tokenQueue.empty;

    Sequential(localClk, reset: localReset, resetValues: {
      for (final value in outstanding) value: 0
    }, [
      for (var key = 0; key < keyCount; key++)
        outstanding[key] <
            (outstanding[key] & ~(responseCompleted & headMatches[key])) |
                (requestAccepted & requestMatches[key]),
    ]);
  }
}
