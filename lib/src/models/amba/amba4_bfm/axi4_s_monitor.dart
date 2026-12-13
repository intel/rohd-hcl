// Copyright (C) 2024-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// axi4_s_monitor.dart
// A monitor that watches the AXI-S interface.
//
// 2025 August
// Author: Josh Kimmel <joshua1.kimmel@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_vf/rohd_vf.dart';

typedef _Beat = ({
  LogicValue data,
  LogicValue strb,
  LogicValue keep,
  LogicValue? user,
});

/// Reassembles accepted AXI4-Stream beats by `(TID, TDEST)` through TLAST.
class Axi4StreamMonitor extends Monitor<Axi4StreamPacket> {
  /// AXI4 System Interface.
  final Axi4SystemInterface sIntf;

  /// AXI4 Stream Interface.
  final Axi4StreamInterface rIntf;

  final _frames = <(LogicValue?, LogicValue?), List<_Beat>>{};

  /// Creates a new [Axi4StreamMonitor] on [rIntf].
  Axi4StreamMonitor(
      {required this.sIntf,
      required this.rIntf,
      required Component parent,
      String name = 'axi4StreamMonitor'})
      : super(name, parent);

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));

    while (!Simulator.simulationHasEnded) {
      await sIntf.clk.nextPosedge;
      if (Simulator.simulationHasEnded) {
        return;
      }
      if (sIntf.resetN.previousValue != LogicValue.one) {
        _frames.clear();
        continue;
      }
      if (rIntf.valid.previousValue != LogicValue.one ||
          rIntf.ready.previousValue != LogicValue.one) {
        continue;
      }
      final id = rIntf.id?.previousValue;
      final dest = rIntf.dest?.previousValue;
      final key = (id, dest);
      final user = rIntf.user?.previousValue;
      final frame = _frames.putIfAbsent(key, () => [])
        ..add((
          data: rIntf.data.previousValue!,
          strb: rIntf.strb.previousValue!,
          keep: rIntf.keep.previousValue!,
          user: user,
        ));
      if (rIntf.last.previousValue == LogicValue.one) {
        _frames.remove(key);
        final users = user == null ? null : frame.map((beat) => beat.user!);
        add(Axi4StreamPacket(
          data: [for (final beat in frame) beat.data].rconcat(),
          strb: [for (final beat in frame) beat.strb].rconcat(),
          keep: [for (final beat in frame) beat.keep].rconcat(),
          id: id,
          dest: dest,
          user: user,
          userByBeat: users?.toList(),
        ));
      }
    }
  }
}
