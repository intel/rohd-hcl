// Copyright (C) 2024-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_transmitter_agent.dart
// Legacy transmitter agent for ready/valid protocol verification.
//
// 2024 January 8
// Author: Max Korbel <max.korbel@intel.com>

import 'package:rohd_hcl/src/models/ready_valid_bfm/ready_valid_agent.dart';
import 'package:rohd_hcl/src/models/ready_valid_bfm/ready_valid_packet.dart';
import 'package:rohd_hcl/src/models/ready_valid_bfm/ready_valid_transmitter_driver.dart';
import 'package:rohd_vf/rohd_vf.dart';

/// Legacy ready/valid source agent.
@Deprecated('Use ReadyValidChannelSourceAgent with '
    'LogicValueReadyValidChannelCodec from package:rohd_vf/rohd_vf.dart.')
class ReadyValidTransmitterAgent extends ReadyValidAgent {
  /// Sequencer supplying legacy ready/valid packets.
  late final Sequencer<ReadyValidPacket> sequencer;

  /// Creates a legacy ready/valid source agent.
  @Deprecated('Use ReadyValidChannelSourceAgent with '
      'LogicValueReadyValidChannelCodec from package:rohd_vf/rohd_vf.dart.')
  ReadyValidTransmitterAgent({
    required super.clk,
    required super.reset,
    required super.ready,
    required super.valid,
    required super.data,
    required super.parent,
    double blockRate = 0,
    super.name = 'readyValidTransmitterAgent',
  }) {
    sequencer = Sequencer<ReadyValidPacket>('sequencer', this);
    ReadyValidTransmitterDriver(
      clk: clk,
      reset: reset,
      ready: ready,
      valid: valid,
      data: data,
      sequencer: sequencer,
      blockRate: blockRate,
      parent: this,
    );
  }
}
