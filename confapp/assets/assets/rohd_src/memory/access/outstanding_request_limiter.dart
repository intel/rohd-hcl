// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// outstanding_request_limiter.dart
// Admission control for raw request/response interfaces without response ready.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Limits requests whose responses cannot be backpressured.
///
/// A raw memory response has no `ready` signal. `requestIssued` therefore
/// admits `requestRequested` only while fewer than `maximumOutstanding`
/// responses are pending. A response can free capacity for a same-cycle
/// replacement request. Reset cancels all tracked requests.
/// {@category Memory}
class OutstandingRequestLimiter extends Module {
  /// Maximum requests that may await a response.
  final int maximumOutstanding;

  /// High when a new request may be issued.
  Logic get requestReady => output('requestReady');

  /// The request admitted by this limiter.
  Logic get requestIssued => output('requestIssued');

  /// Number of issued requests that have not yet received a response.
  Logic get outstanding => output('outstanding');

  /// High when a response arrives without an outstanding request.
  Logic get unexpectedResponse => output('unexpectedResponse');

  /// Creates raw-response request admission control.
  OutstandingRequestLimiter({
    required Logic clk,
    required Logic reset,
    required Logic requestRequested,
    required Logic responseValid,
    required this.maximumOutstanding,
    super.name = 'outstanding_request_limiter',
  }) : super(
          definitionName: 'OutstandingRequestLimiter_M$maximumOutstanding',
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
    final localRequestRequested =
        addInput('requestRequested', requestRequested);
    final localResponseValid = addInput('responseValid', responseValid);
    final issue = Logic(name: '${name}_issue');
    final window = InFlightWindowCore(
      clk: localClk,
      reset: localReset,
      issue: issue,
      retireCount: localResponseValid,
      maximumInFlight: maximumOutstanding,
      name: '${name}_window',
    );
    final issued =
        (localRequestRequested & window.canAccept).named('${name}_issued');
    issue <= issued;

    addOutput('requestReady') <= window.canAccept;
    addOutput('requestIssued') <= issued;
    addOutput('outstanding', width: window.occupancy.width) <= window.occupancy;
    addOutput('unexpectedResponse') <= window.invalidRetire;
  }
}
