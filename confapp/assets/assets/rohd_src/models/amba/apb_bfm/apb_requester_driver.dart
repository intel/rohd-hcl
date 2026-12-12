// Copyright (C) 2023-2024 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// apb_requester_driver.dart
// A driver for APB requests.
//
// 2023 June 12
// Author: Max Korbel <max.korbel@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/interfaces/interfaces.dart';
import 'package:rohd_hcl/src/models/amba/apb_bfm/apb_packet.dart';
import 'package:rohd_vf/rohd_vf.dart';

/// A driver for the [ApbInterface] from the requester side.
///
/// Driven read packets will update the returned data into the same packet.
class ApbRequesterDriver extends PendingClockedDriver<ApbPacket> {
  /// The interface to drive.
  final ApbInterface intf;

  /// Creates a new [ApbRequesterDriver].
  ApbRequesterDriver({
    required Component parent,
    required this.intf,
    required super.sequencer,
    super.timeoutCycles = 500,
    super.dropDelayCycles = 30,
    String name = 'apbRequesterDriver',
  }) : super(
          name,
          parent,
          clk: intf.clk,
        ) {
    if (intf.includeParity) {
      ApbParityGenerator(intf, direction: ApbDirection.fromRequester);
    }
  }

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));

    Simulator.injectAction(() {
      _deselectAll();
      intf.enable.put(0);
      intf.write.put(0);
      intf.addr.put(0);
      intf.wData.put(0);
      intf.strbPort?.put(0);
      if (intf.includeParity) {
        intf.protPort?.put(0);
        intf.nsePort?.put(0);
        intf.wakeup?.put(0);
        intf.aUser?.put(0);
        intf.wUser?.put(0);
      }
    });

    // wait for reset to complete before driving anything
    await intf.resetN.nextPosedge;
    await intf.clk.nextPosedge;

    while (!Simulator.simulationHasEnded) {
      if (pendingSeqItems.isNotEmpty) {
        await _drivePacket(pendingSeqItems.removeFirst());
      } else {
        Simulator.injectAction(() {
          _deselectAll();
          intf.enable.put(0);
        });
        await intf.clk.nextPosedge;
      }
    }
  }

  /// Drives a packet onto the interface.
  Future<void> _drivePacket(ApbPacket packet) async {
    final strobes = intf.strbPort;
    if (strobes == null && packet is ApbWritePacket) {
      final allLanes = LogicValue.filled(intf.dataWidth ~/ 8, LogicValue.one);
      if (packet.strobe != allLanes) {
        final error = ArgumentError.value(
            packet.strobe.toString(), 'strobe', 'Sparse writes require PSTRB.');
        logger.warning(error);
        packet.fail(error);
        return;
      }
    }
    Simulator.injectAction(() {
      if (!intf.sel[packet.selectIndex].value.toBool()) {
        _select(packet.selectIndex);
      }
      intf.enable.put(0);
      intf.addr.put(packet.addr);

      if (packet is ApbWritePacket) {
        intf.write.put(1);
        intf.wData.put(packet.data);
        strobes?.put(packet.strobe);
      } else if (packet is ApbReadPacket) {
        intf.write.put(0);
        intf.wData.put(0);
        strobes?.put(0);
      }
    });

    await intf.clk.nextPosedge;

    // now, ACCESS
    intf.enable.inject(1);

    // PREADY, when present, is sampled on the access edge, not its own edge.
    final ready = intf.readyPort;
    do {
      await intf.clk.nextPosedge;
      if (Simulator.simulationHasEnded) {
        return;
      }
    } while (ready != null && !ready.previousValue!.toBool());

    if (packet is ApbWritePacket) {
      packet.complete(
        slvErr: intf.slvErr?.previousValue,
      );
    } else if (packet is ApbReadPacket) {
      packet.complete(
        data: intf.rData.previousValue,
        slvErr: intf.slvErr?.previousValue,
      );
    }

    // now we're done, since enable and ready are both high, move on
  }

  /// Selects [index] and deselects the rest.
  void _select(int index) {
    _deselectAll();
    intf.sel[index].put(1);
  }

  /// Clears all selects.
  void _deselectAll() {
    // zero out all the selects, which should mask everything else
    for (var i = 0; i < intf.numSelects; i++) {
      intf.sel[i].put(0);
    }
  }
}
