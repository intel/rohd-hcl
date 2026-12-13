// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_identity_fixture.dart
// Shared ready/valid identity fixture for tests.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

/// A combinational identity path used for ready/valid RTL parity tests.
class ReadyValidIdentityFixture extends Module {
  /// Creates an identity ready/valid channel.
  ReadyValidIdentityFixture(
      {required Logic clk,
      required Logic reset,
      required Logic upstreamValid,
      required Logic upstreamData,
      required Logic downstreamReady,
      super.name = 'readyValidIdentityFixture'})
      : super(
            definitionName:
                'ReadyValidIdentityFixture_W${upstreamData.width}') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    upstreamValid = addInput('upstreamValid', upstreamValid);
    upstreamData =
        addInput('upstreamData', upstreamData, width: upstreamData.width);
    downstreamReady = addInput('downstreamReady', downstreamReady);

    final upstreamReady = addOutput('upstreamReady');
    final downstreamValid = addOutput('downstreamValid');
    final downstreamData =
        addOutput('downstreamData', width: upstreamData.width);
    upstreamReady <= downstreamReady;
    downstreamValid <= upstreamValid;
    downstreamData <= upstreamData;
  }
}
