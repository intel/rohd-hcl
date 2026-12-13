// Copyright (C) 2024-2025 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// axi4_s_driver.dart
// A driver for AXI-S transactions.
//
// 2025 August
// Author: Josh Kimmel <joshua1.kimmel@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/exceptions.dart';
import 'package:rohd_hcl/src/interfaces/interfaces.dart';
import 'package:rohd_hcl/src/models/amba/amba4_bfm/axi4_bfm.dart';
import 'package:rohd_hcl/src/models/amba/axi_stream_packet_driver.dart';
import 'package:rohd_vf/rohd_vf.dart';

/// A driver for the [Axi4StreamInterface] interface.
class Axi4StreamDriver extends AxiStreamPacketDriver<Axi4StreamPacket> {
  /// AXI4 System Interface.
  final Axi4SystemInterface sIntf;

  /// AXI4 Stream Interface.
  final Axi4StreamInterface rIntf;

  /// Creates a new [Axi4StreamDriver].
  Axi4StreamDriver({
    required Component parent,
    required this.sIntf,
    required this.rIntf,
    required super.sequencer,
    super.timeoutCycles = 500,
    super.dropDelayCycles = 30,
    String name = 'axi4StreamDriver',
  }) : super(
          name,
          parent,
          clk: sIntf.clk,
          resetN: sIntf.resetN,
          valid: rIntf.valid,
          ready: rIntf.ready,
        );

  @override
  void initializePayload() {
    rIntf.id?.put(0);
    rIntf.data.put(0);
    rIntf.user?.put(0);
    rIntf.strb.put(0);
    rIntf.keep.put(0);
    rIntf.dest?.put(0);
    rIntf.last.put(0);
  }

  @override
  AxiStreamOffer prepareOffer(Axi4StreamPacket packet) {
    final width = rIntf.dataWidth;
    final lanes = rIntf.strbWidth;
    final length = max(1, (packet.data.width + width - 1) ~/ width);
    final maskWidth = length * lanes;
    final userByBeat = packet.userByBeat;
    if ((packet.keep?.width ?? 0) > maskWidth ||
        (packet.strb?.width ?? 0) > maskWidth) {
      throw RohdHclException('AXI-Stream byte masks exceed the packet lanes.');
    }
    if (userByBeat != null && userByBeat.length != length) {
      throw RohdHclException('AXI-Stream userByBeat needs one value per beat.');
    }
    final data = packet.data.zeroExtend(length * width);
    final byteCount = (packet.data.width + 7) ~/ 8;
    final keep = packet.keep?.zeroExtend(maskWidth) ??
        LogicValue.ofBigInt((BigInt.one << byteCount) - BigInt.one, maskWidth);
    final strb = packet.strb?.zeroExtend(maskWidth) ?? keep;
    validateAxiStreamQualifiers(keep, strb);

    return (
      length: length,
      drive: (beat) {
        final start = beat * lanes;
        final end = start + lanes;
        rIntf.id?.put(packet.id ?? 0);
        rIntf.user?.put(userByBeat?[beat] ?? packet.user ?? 0);
        rIntf.data.put(data.getRange(beat * width, (beat + 1) * width));
        rIntf.strb.put(strb.getRange(start, end));
        rIntf.keep.put(keep.getRange(start, end));
        rIntf.dest?.put(packet.dest ?? 0);
        rIntf.last.put(beat + 1 == length);
      },
    );
  }
}
