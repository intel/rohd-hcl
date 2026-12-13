// Copyright (C) 2024-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// lti_driver.dart
// Drivers for LTI channel interfaces.
//
// 2025 August
// Author: Josh Kimmel <joshua1.kimmel@intel.com>

// Driver methods schedule protocol actions rather than assign plain properties.
// ignore_for_file: use_setters_to_change_properties

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_vf/rohd_vf.dart';

/// Driver for the LTI LA channel interface.
class LtiLaChannelDriver extends PendingClockedDriver<LtiLaChannelPacket> {
  /// AXI5 System Interface.
  final Axi5SystemInterface sys;

  /// LTI LA Interface.
  final LtiLaChannelInterface la;

  /// User hook to determine if credits are available
  /// on a target virtual channel.
  late final bool Function(int vc) hasCredits;

  // By default, we always have a credit.
  static bool _defaultHasCredits(int vc) => true;

  /// User hook to determine to update credits
  /// on a particular virtual channel.
  late final void Function(int vc) updateCredits;

  // By default, we always have a credit.
  static void _defaultUpdateCredits(int vc) {}

  /// Capture link utilization/bandwidth over time
  ///
  /// Based on the % of cycles in which we want to send a transaction
  /// and actually can (i.e., credits available).
  num get linkUtilization => _linkValidAndReadyCount / _linkValidCount;
  int _linkValidCount = 0;
  int _linkValidAndReadyCount = 0;

  /// Should we capture link utilization.
  ///
  /// This is helpful to exclude certain time windows from the aggregate
  /// calculation.
  void toggleLinkUtilization({bool on = true}) => _linkUtilizationEnabled = on;
  bool _linkUtilizationEnabled = true;

  /// Creates a new [LtiLaChannelDriver].
  LtiLaChannelDriver({
    required Component parent,
    required this.sys,
    required this.la,
    required super.sequencer,
    super.timeoutCycles = 500,
    super.dropDelayCycles = 30,
    String name = 'ltiLaChannelDriver',
    this.hasCredits = _defaultHasCredits,
    this.updateCredits = _defaultUpdateCredits,
  }) : super(
          name,
          parent,
          clk: sys.clk,
        );

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));

    Simulator.injectAction(() {
      la.valid.put(0);
      la.addr.put(0);
      la.trans.put(0);
      la.attr.put(0);
      la.ogv.put(0);
      la.user?.put(0);
      la.id?.put(0);
      la.nse?.put(0);
      la.priv?.put(0);
      la.inst?.put(0);
      la.pas?.put(0);
      la.og?.put(0);
      la.tlBlock?.put(0);
      la.ident?.put(0);
      la.mmuValid?.put(0);
      la.mmuSecSid?.put(0);
      la.mmuSid?.put(0);
      la.mmuSsidV?.put(0);
      la.mmuSsid?.put(0);
      la.mmuAtSt?.put(0);
      la.mmuFlow?.put(0);
      la.mmuPasUnknown?.put(0);
      la.mmuPm?.put(0);
      la.loop?.put(0);
      la.vc?.put(0);
    });

    // wait for reset to complete before driving anything
    await sys.resetN.nextPosedge;

    while (!Simulator.simulationHasEnded) {
      if (pendingSeqItems.isNotEmpty) {
        await _drivePacket(pendingSeqItems.removeFirst());
      } else {
        await sys.clk.nextPosedge;
      }
    }
  }

  /// Drives a packet onto the interface.
  Future<void> _drivePacket(LtiLaChannelPacket packet) async {
    logger.info('Driving LA packet.');
    await _driveRequestPacket(packet);
  }

  Future<void> _driveRequestPacket(LtiLaChannelPacket packet) async {
    // wait until credits are available
    while (!hasCredits(packet.vc)) {
      if (_linkUtilizationEnabled) {
        _linkValidCount++;
      }
      await sys.clk.nextPosedge;
    }

    if (_linkUtilizationEnabled) {
      _linkValidCount++;
      _linkValidAndReadyCount++;
    }
    Simulator.injectAction(() {
      la.valid.put(1);
      la.addr.put(packet.addr);
      la.trans.put(packet.trans);
      la.attr.put(packet.attr);
      la.ogv.put(packet.ogV);
      la.user?.put(packet.user?.userValue ?? BigInt.zero);
      la.id?.put(packet.id?.id ?? 0);
      la.nse?.put(packet.prot?.nse ?? 0);
      la.priv?.put(packet.prot?.priv ?? 0);
      la.inst?.put(packet.prot?.inst ?? 0);
      la.pas?.put(packet.prot?.pas ?? 0);
      la.loop?.put(packet.debug?.loop ?? 0);
      la.og?.put(packet.og ?? 0);
      la.tlBlock?.put(packet.tlBlock ?? 0);
      la.ident?.put(packet.ident ?? 0);
      la.mmuValid?.put(packet.mmu?.mmuValid ?? 0);
      la.mmuSecSid?.put(packet.mmu?.mmuSecSid ?? 0);
      la.mmuSid?.put(packet.mmu?.mmuSid ?? 0);
      la.mmuSsidV?.put(packet.mmu?.mmuSsidV ?? 0);
      la.mmuSsid?.put(packet.mmu?.mmuSsid ?? 0);
      la.mmuAtSt?.put(packet.mmu?.mmuAtSt ?? 0);
      la.mmuFlow?.put(packet.mmu?.mmuFlow ?? 0);
      la.mmuPasUnknown?.put(packet.mmu?.mmuPasUnknown ?? 0);
      la.mmuPm?.put(packet.mmu?.mmuPm ?? 0);
      la.vc?.put(packet.vc);
    });
    updateCredits(packet.vc);

    await sys.clk.nextPosedge;

    // now we can release the request
    // in the future, we may want to wait for the response to complete
    Simulator.injectAction(() {
      la.valid.put(0);
      packet.complete();
    });
  }
}

/// Driver for the LTI LR channel interface.
class LtiLrChannelDriver extends PendingClockedDriver<LtiLrChannelPacket> {
  /// AXI5 System Interface.
  final Axi5SystemInterface sys;

  /// LTI LR Interface.
  final LtiLrChannelInterface lr;

  /// User hook to determine if credits are available
  /// on a target virtual channel.
  late final bool Function(int vc) hasCredits;

  // By default, we always have a credit.
  static bool _defaultHasCredits(int vc) => true;

  /// User hook to determine to update credits
  /// on a particular virtual channel.
  late final void Function(int vc) updateCredits;

  // By default, we always have a credit.
  static void _defaultUpdateCredits(int vc) {}

  /// Capture link utilization/bandwidth over time
  ///
  /// Based on the % of cycles in which we want to send a transaction
  /// and actually can (i.e., credits available).
  num get linkUtilization => _linkValidAndReadyCount / _linkValidCount;
  int _linkValidCount = 0;
  int _linkValidAndReadyCount = 0;

  /// Should we capture link utilization.
  ///
  /// This is helpful to exclude certain time windows from the aggregate
  /// calculation.
  void toggleLinkUtilization({bool on = true}) => _linkUtilizationEnabled = on;
  bool _linkUtilizationEnabled = true;

  /// Creates a new [LtiLrChannelDriver].
  LtiLrChannelDriver({
    required Component parent,
    required this.sys,
    required this.lr,
    required super.sequencer,
    super.timeoutCycles = 500,
    super.dropDelayCycles = 30,
    String name = 'ltiLrChannelDriver',
    this.hasCredits = _defaultHasCredits,
    this.updateCredits = _defaultUpdateCredits,
  }) : super(
          name,
          parent,
          clk: sys.clk,
        );

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));

    Simulator.injectAction(() {
      lr.valid.put(0);
      lr.addr.put(0);
      lr.hwAttr.put(0);
      lr.attr.put(0);
      lr.user?.put(0);
      lr.id?.put(0);
      lr.nse?.put(0);
      lr.priv?.put(0);
      lr.inst?.put(0);
      lr.pas?.put(0);
      lr.trace?.put(0);
      lr.loop?.put(0);
      lr.resp?.put(0);
      lr.busy?.put(0);
      lr.mecId?.put(0);
      lr.mpam?.put(0);
      lr.ctag.put(0);
      lr.size.put(0);
      lr.vc?.put(0);
    });

    // wait for reset to complete before driving anything
    await sys.resetN.nextPosedge;

    while (!Simulator.simulationHasEnded) {
      if (pendingSeqItems.isNotEmpty) {
        await _drivePacket(pendingSeqItems.removeFirst());
      } else {
        await sys.clk.nextPosedge;
      }
    }
  }

  /// Drives a packet onto the interface.
  Future<void> _drivePacket(LtiLrChannelPacket packet) async {
    logger.info('Driving LR packet.');
    await _driveRequestPacket(packet);
  }

  Future<void> _driveRequestPacket(LtiLrChannelPacket packet) async {
    // wait until credits are available
    while (!hasCredits(packet.vc)) {
      if (_linkUtilizationEnabled) {
        _linkValidCount++;
      }
      await sys.clk.nextPosedge;
    }

    if (_linkUtilizationEnabled) {
      _linkValidCount++;
      _linkValidAndReadyCount++;
    }
    Simulator.injectAction(() {
      lr.valid.put(1);
      lr.addr.put(packet.addr);
      lr.hwAttr.put(packet.hwattr);
      lr.attr.put(packet.attr);
      lr.user?.put(packet.user?.userValue ?? BigInt.zero);
      lr.id?.put(packet.id?.id ?? 0);
      lr.nse?.put(packet.prot?.nse ?? 0);
      lr.priv?.put(packet.prot?.priv ?? 0);
      lr.inst?.put(packet.prot?.inst ?? 0);
      lr.pas?.put(packet.prot?.pas ?? 0);
      lr.trace?.put(packet.debug?.trace ?? 0);
      lr.loop?.put(packet.debug?.loop ?? 0);
      lr.resp?.put(packet.response?.resp ?? 0);
      lr.busy?.put(packet.response?.busy ?? 0);
      lr.mecId?.put(packet.mecId ?? 0);
      lr.mpam?.put(packet.mpam ?? 0);
      lr.ctag.put(packet.ctag ?? 0);
      lr.size.put(packet.size);
      lr.vc?.put(packet.vc);
    });
    updateCredits(packet.vc);

    await sys.clk.nextPosedge;

    Simulator.injectAction(() {
      lr.valid.put(0);
      packet.complete();
    });
  }
}

/// Driver for the LTI LC channel interface.
class LtiLcChannelDriver extends PendingClockedDriver<LtiLcChannelPacket> {
  /// AXI5 System Interface.
  final Axi5SystemInterface sys;

  /// LTI LC Interface.
  final LtiLcChannelInterface lc;

  /// User hook to determine if credits are available
  /// LC channel has only one implicit VC.
  late final bool Function() hasCredits;

  // By default, we always have a credit.
  static bool _defaultHasCredits() => true;

  /// User hook to determine to update credits
  /// on a particular virtual channel.
  late final void Function() updateCredits;

  // By default, we always have a credit.
  static void _defaultUpdateCredits() {}

  /// Capture link utilization/bandwidth over time
  ///
  /// Based on the % of cycles in which we want to send a transaction
  /// and actually can (i.e., credits available).
  num get linkUtilization => _linkValidAndReadyCount / _linkValidCount;
  int _linkValidCount = 0;
  int _linkValidAndReadyCount = 0;

  /// Should we capture link utilization.
  ///
  /// This is helpful to exclude certain time windows from the aggregate
  /// calculation.
  void toggleLinkUtilization({bool on = true}) => _linkUtilizationEnabled = on;
  bool _linkUtilizationEnabled = true;

  /// Creates a new [LtiLcChannelDriver].
  LtiLcChannelDriver({
    required Component parent,
    required this.sys,
    required this.lc,
    required super.sequencer,
    super.timeoutCycles = 500,
    super.dropDelayCycles = 30,
    String name = 'ltiLcChannelDriver',
    this.hasCredits = _defaultHasCredits,
    this.updateCredits = _defaultUpdateCredits,
  }) : super(
          name,
          parent,
          clk: sys.clk,
        );

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));

    Simulator.injectAction(() {
      lc.valid.put(0);
      lc.user?.put(0);
      lc.ctag.put(0);
    });

    // wait for reset to complete before driving anything
    await sys.resetN.nextPosedge;

    while (!Simulator.simulationHasEnded) {
      if (pendingSeqItems.isNotEmpty) {
        await _drivePacket(pendingSeqItems.removeFirst());
      } else {
        await sys.clk.nextPosedge;
      }
    }
  }

  /// Drives a packet onto the interface.
  Future<void> _drivePacket(LtiLcChannelPacket packet) async {
    logger.info('Driving LC packet.');
    await _driveRequestPacket(packet);
  }

  Future<void> _driveRequestPacket(LtiLcChannelPacket packet) async {
    // wait until credits are available
    while (!hasCredits()) {
      if (_linkUtilizationEnabled) {
        _linkValidCount++;
      }
      await sys.clk.nextPosedge;
    }

    if (_linkUtilizationEnabled) {
      _linkValidCount++;
      _linkValidAndReadyCount++;
    }
    Simulator.injectAction(() {
      lc.valid.put(1);
      lc.user?.put(packet.user?.userValue ?? BigInt.zero);
      lc.ctag.put(packet.tag);
    });
    updateCredits();

    await sys.clk.nextPosedge;

    Simulator.injectAction(() {
      lc.valid.put(0);
      packet.complete();
    });
  }
}

/// Driver for the LTI LT channel interface.
class LtiLtChannelDriver extends PendingClockedDriver<LtiLtChannelPacket> {
  /// AXI5 System Interface.
  final Axi5SystemInterface sys;

  /// LTI LT Interface.
  final LtiLtChannelInterface lt;

  /// User hook to determine if credits are available
  /// LT channel has only one implicit VC.
  late final bool Function() hasCredits;

  // By default, we always have a credit.
  static bool _defaultHasCredits() => true;

  /// User hook to determine to update credits
  /// on a particular virtual channel.
  late final void Function() updateCredits;

  // By default, we always have a credit.
  static void _defaultUpdateCredits() {}

  /// Capture link utilization/bandwidth over time
  ///
  /// Based on the % of cycles in which we want to send a transaction
  /// and actually can (i.e., credits available).
  num get linkUtilization => _linkValidAndReadyCount / _linkValidCount;
  int _linkValidCount = 0;
  int _linkValidAndReadyCount = 0;

  /// Should we capture link utilization.
  ///
  /// This is helpful to exclude certain time windows from the aggregate
  /// calculation.
  void toggleLinkUtilization({bool on = true}) => _linkUtilizationEnabled = on;
  bool _linkUtilizationEnabled = true;

  /// Creates a new [LtiLtChannelDriver].
  LtiLtChannelDriver({
    required Component parent,
    required this.sys,
    required this.lt,
    required super.sequencer,
    super.timeoutCycles = 500,
    super.dropDelayCycles = 30,
    String name = 'ltiLtChannelDriver',
    this.hasCredits = _defaultHasCredits,
    this.updateCredits = _defaultUpdateCredits,
  }) : super(
          name,
          parent,
          clk: sys.clk,
        );

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));

    Simulator.injectAction(() {
      lt.valid.put(0);
      lt.user?.put(0);
      lt.ctag.put(0);
    });

    // wait for reset to complete before driving anything
    await sys.resetN.nextPosedge;

    while (!Simulator.simulationHasEnded) {
      if (pendingSeqItems.isNotEmpty) {
        await _drivePacket(pendingSeqItems.removeFirst());
      } else {
        await sys.clk.nextPosedge;
      }
    }
  }

  /// Drives a packet onto the interface.
  Future<void> _drivePacket(LtiLtChannelPacket packet) async {
    logger.info('Driving LT packet.');
    await _driveRequestPacket(packet);
  }

  Future<void> _driveRequestPacket(LtiLtChannelPacket packet) async {
    // wait until credits are available
    while (!hasCredits()) {
      if (_linkUtilizationEnabled) {
        _linkValidCount++;
      }
      await sys.clk.nextPosedge;
    }

    if (_linkUtilizationEnabled) {
      _linkValidCount++;
      _linkValidAndReadyCount++;
    }
    Simulator.injectAction(() {
      lt.valid.put(1);
      lt.user?.put(packet.user?.userValue ?? BigInt.zero);
      lt.ctag.put(packet.tag);
    });
    updateCredits();

    await sys.clk.nextPosedge;

    Simulator.injectAction(() {
      lt.valid.put(0);
      packet.complete();
    });
  }
}

/// A driver for credit returns on any [LtiTransportInterface] interface.
class LtiCreditDriver extends PendingClockedDriver<LtiCreditPacket> {
  /// AXI5 System Interface.
  final Axi5SystemInterface sys;

  /// LTI Interface.
  final LtiTransportInterface trans;

  /// Creates a new [LtiCreditDriver].
  LtiCreditDriver({
    required Component parent,
    required this.sys,
    required this.trans,
    required super.sequencer,
    super.timeoutCycles = 500,
    super.dropDelayCycles = 30,
    String name = 'ltiCreditDriver',
  }) : super(
          name,
          parent,
          clk: sys.clk,
        );

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));

    Simulator.injectAction(() {
      trans.credit!.put(0);
    });

    // wait for reset to complete before driving anything
    await sys.resetN.nextPosedge;

    // push the credit value onto the interface for exactly 1 cycle
    while (!Simulator.simulationHasEnded) {
      if (pendingSeqItems.isNotEmpty) {
        final crd = pendingSeqItems.removeFirst();
        Simulator.injectAction(() {
          trans.credit!.put(crd.credit);
        });
        await sys.clk.nextPosedge;
        Simulator.injectAction(() {
          trans.credit!.put(0);
        });
      } else {
        await sys.clk.nextPosedge;
      }
    }
  }
}

/// A driver for LTI Management signals.
class LtiManagementMainDriver extends Component {
  /// AXI5 System Interface.
  final Axi5SystemInterface sys;

  /// LTI Management Interface.
  final LtiManagementInterface lm;

  bool _openReq = false;
  bool _active = false;

  /// Creates a new [LtiManagementMainDriver].
  LtiManagementMainDriver({
    required Component parent,
    required this.sys,
    required this.lm,
    String name = 'ltiManagementMainDriver',
  }) : super(
          name,
          parent,
        );

  /// Toggle LMOPENREQ.
  void toggleOpenReq({required bool on}) => _openReq = on;

  /// Toggle LMACTIVE.
  void toggleActive({required bool on}) => _active = on;

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));

    Simulator.injectAction(() {
      lm.openReq.put(0);
      lm.active.put(0);
    });

    while (!Simulator.simulationHasEnded) {
      await sys.clk.nextPosedge;
      if (Simulator.simulationHasEnded) {
        return;
      }
      final released = sys.resetN.previousValue == LogicValue.one;
      Simulator.injectAction(() {
        final enabled = released && sys.resetN.value == LogicValue.one;
        lm.openReq.put(enabled && _openReq);
        lm.active.put(enabled && _active);
      });
    }
  }
}

/// A driver for LTI Management signals.
class LtiManagementSubDriver extends Component {
  /// AXI5 System Interface.
  final Axi5SystemInterface sys;

  /// LTI Management Interface.
  final LtiManagementInterface lm;

  bool _openAck = false;
  bool _askClose = false;

  /// Creates a new [LtiManagementSubDriver].
  LtiManagementSubDriver({
    required Component parent,
    required this.sys,
    required this.lm,
    String name = 'ltiManagementSubDriver',
  }) : super(
          name,
          parent,
        );

  /// Toggle LMOPENACK.
  void toggleOpenAck({required bool on}) => _openAck = on;

  /// Toggle LMASKCLOSE.
  void toggleAskClose({required bool on}) => _askClose = on;

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));

    Simulator.injectAction(() {
      lm.openAck.put(0);
      lm.askClose.put(0);
    });

    while (!Simulator.simulationHasEnded) {
      await sys.clk.nextPosedge;
      if (Simulator.simulationHasEnded) {
        return;
      }
      final released = sys.resetN.previousValue == LogicValue.one;
      Simulator.injectAction(() {
        final enabled = released && sys.resetN.value == LogicValue.one;
        lm.openAck.put(enabled && _openAck);
        lm.askClose.put(enabled && _askClose);
      });
    }
  }
}
