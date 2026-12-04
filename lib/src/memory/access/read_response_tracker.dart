// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// read_response_tracker.dart
// Ordered metadata tracking for raw synchronous-memory responses.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Associates issued read metadata with ordered raw-memory responses.
///
/// Raw synchronous-memory responses have no request tag or response `ready`.
/// This tracker retains `requestMetadata` for each `requestIssued` event and
/// exposes the oldest metadata with [trackedResponseValid].
/// `maximumOutstanding` must match the request limiter protecting the memory
/// port. Reset clears pending metadata. Reset the memory too or drain any old
/// responses before issuing new reads; the raw response has no identity.
/// {@category Memory}
class ReadResponseTracker<T extends Logic> extends Module {
  /// Maximum metadata entries retained for outstanding reads.
  final int maximumOutstanding;

  /// High when [responseMetadata] corresponds to the raw response.
  Logic get trackedResponseValid => output('trackedResponseValid');

  /// Metadata associated with the oldest outstanding request.
  late final T responseMetadata;

  /// Number of requests currently awaiting a response.
  Logic get outstanding => output('outstanding');

  /// High if a response has no retained request metadata.
  Logic get unexpectedResponse => output('unexpectedResponse');

  /// High if a caller issues more requests than the configured capacity.
  Logic get overflowRequest => output('overflowRequest');

  /// Creates an ordered read-response metadata tracker.
  ReadResponseTracker({
    required Logic clk,
    required Logic reset,
    required Logic requestIssued,
    required T requestMetadata,
    required Logic responseValid,
    required this.maximumOutstanding,
    super.name = 'read_response_tracker',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
              'ReadResponseTracker_M${maximumOutstanding}_', [requestMetadata]),
        ) {
    if (maximumOutstanding < 1) {
      throw ArgumentError.value(
        maximumOutstanding,
        'maximumOutstanding',
        'Must be positive.',
      );
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localRequestIssued = addInput('requestIssued', requestIssued);
    final localRequestMetadata =
        addTypedInput<T>('requestMetadata', requestMetadata);
    final localResponseValid = addInput('responseValid', responseValid);
    final countWidth = max(1, (maximumOutstanding + 1).log2Ceil);
    final pointerWidth = max(1, maximumOutstanding.log2Ceil);
    final outstandingRegister =
        Logic(name: '${name}_outstanding', width: countWidth);
    final readPointer =
        Logic(name: '${name}_read_pointer', width: pointerWidth);
    final writePointer =
        Logic(name: '${name}_write_pointer', width: pointerWidth);
    final metadata = List.generate(
      maximumOutstanding,
      (index) =>
          localRequestMetadata.cloneTyped(name: '${name}_metadata_$index'),
      growable: false,
    );
    final hasOutstanding = outstandingRegister.neq(0);
    final responseRetiresRequest = localResponseValid & hasOutstanding;
    final full = outstandingRegister.eq(maximumOutstanding);
    final requestTracked =
        localRequestIssued & (~full | responseRetiresRequest);

    var selectedMetadata = localRequestMetadata.cloneTyped(
        name: '${name}_metadata_default')
      ..gets(Const(0, width: requestMetadata.width));
    for (var index = maximumOutstanding - 1; index >= 0; index--) {
      selectedMetadata = mux<T>(
        readPointer.eq(index),
        metadata[index],
        selectedMetadata,
        outputGenerator: localRequestMetadata.cloneTyped,
      );
    }
    addOutput('trackedResponseValid') <=
        localResponseValid & hasOutstanding & ~localReset;
    responseMetadata =
        addTypedPayloadOutput(this, 'responseMetadata', localRequestMetadata);
    responseMetadata <= selectedMetadata;
    addOutput('outstanding', width: countWidth) <= outstandingRegister;
    addOutput('unexpectedResponse') <=
        localResponseValid & ~hasOutstanding & ~localReset;
    addOutput('overflowRequest') <=
        localRequestIssued & full & ~responseRetiresRequest;

    final lastIndex = Const(maximumOutstanding - 1, width: pointerWidth);
    final nextReadPointer = mux(
      readPointer.eq(lastIndex),
      Const(0, width: pointerWidth),
      readPointer + 1,
    );
    final nextWritePointer = mux(
      writePointer.eq(lastIndex),
      Const(0, width: pointerWidth),
      writePointer + 1,
    );
    Sequential(localClk, reset: localReset, resetValues: {
      outstandingRegister: 0,
      readPointer: 0,
      writePointer: 0,
      for (final entry in metadata) entry: 0,
    }, [
      If(requestTracked, then: [
        for (var index = 0; index < maximumOutstanding; index++)
          If(writePointer.eq(index), then: [
            metadata[index] < localRequestMetadata,
          ]),
        writePointer < nextWritePointer,
      ]),
      If(responseRetiresRequest, then: [readPointer < nextReadPointer]),
      If(requestTracked & ~responseRetiresRequest, then: [
        outstandingRegister < outstandingRegister + 1,
      ]),
      If(~requestTracked & responseRetiresRequest, then: [
        outstandingRegister < outstandingRegister - 1,
      ]),
    ]);
  }
}
