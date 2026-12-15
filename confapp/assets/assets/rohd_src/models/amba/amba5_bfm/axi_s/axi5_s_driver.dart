// Copyright (C) 2024-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// axi5_s_driver.dart
// A driver for AXI-S transactions.
//
// 2025 August
// Author: Josh Kimmel <joshua1.kimmel@intel.com>

// Driver methods schedule protocol actions rather than assign plain properties.
// ignore_for_file: use_setters_to_change_properties

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/models/amba/axi_stream_packet_driver.dart';
import 'package:rohd_vf/rohd_vf.dart';

/// A driver for the [Axi5StreamInterface] interface.
class Axi5StreamDriver extends AxiStreamPacketDriver<Axi5StreamPacket> {
  /// AXI5 System Interface.
  final Axi5SystemInterface sys;

  /// AXI5 Stream Interface.
  final Axi5StreamInterface stream;

  /// Fraction of offered cycles that transferred a beat.
  num get linkUtilization => _linkValidAndReadyCount / _linkValidCount;
  int _linkValidCount = 0;
  int _linkValidAndReadyCount = 0;

  /// Should we capture link utilization.
  ///
  /// This is helpful to exclude certain time windows from the aggregate
  /// calculation.
  void toggleLinkUtilization({bool on = true}) => _linkUtilizationEnabled = on;
  bool _linkUtilizationEnabled = true;

  /// Creates a new [Axi5StreamDriver].
  Axi5StreamDriver({
    required Component parent,
    required this.sys,
    required this.stream,
    required super.sequencer,
    super.timeoutCycles = 500,
    super.dropDelayCycles = 30,
    String name = 'axi5StreamDriver',
  }) : super(
          name,
          parent,
          clk: sys.clk,
          resetN: sys.resetN,
          valid: stream.valid,
          ready: stream.ready!,
          wakeup: stream.wakeup,
        );

  @override
  void initializePayload() {
    stream.id?.put(0);
    stream.data?.put(0);
    stream.user?.put(0);
    stream.strb?.put(0);
    stream.keep?.put(0);
    stream.dest?.put(0);
    stream.last?.put(0);
  }

  @override
  void sampledOffer({required bool accepted}) {
    if (_linkUtilizationEnabled) {
      _linkValidCount++;
      if (accepted) {
        _linkValidAndReadyCount++;
      }
    }
  }

  @override
  AxiStreamOffer prepareOffer(Axi5StreamPacket packet) {
    final laneCount = stream.keep?.width ?? stream.strbWidth;
    final keep = stream.keep != null && packet.keep != null
        ? LogicValue.ofInt(packet.keep!, laneCount)
        : LogicValue.filled(laneCount, LogicValue.one);
    final strb = stream.strb != null && packet.strb != null
        ? LogicValue.ofInt(packet.strb!, laneCount)
        : keep;
    validateAxiStreamQualifiers(keep, strb);
    return (
      length: 1,
      drive: (_) {
        stream.id?.put(packet.id ?? 0);
        stream.user?.put(packet.user ?? 0);
        stream.data?.put(packet.data);
        stream.strb?.put(strb);
        stream.keep?.put(keep);
        stream.dest?.put(packet.dest ?? 0);
        stream.last?.put(packet.last ?? true);
        stream.wakeup?.put(packet.wakeup ?? false);
      },
    );
  }
}
