// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// axi5_flow_control.dart
// Provides AXI5 BFM flow-control scheduling and accounting.
//
// 2026 November 26
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_vf/rohd_vf.dart';

/// Clock-edge sampling shared by AXI5 drivers and monitors.
extension Axi5TransportSampling on Axi5TransportInterface {
  /// Resolves an optional legacy agent setting against the actual wire shape.
  bool resolveCreditMode({bool? requested}) {
    if (requested != null && requested != useCrediting) {
      throw ArgumentError(
          '$prefix agent credit mode must match its interface.');
    }
    return useCrediting;
  }

  /// Whether a transfer was accepted at the current rising clock edge.
  bool sampledTransfer(Axi5SystemInterface sys) {
    if (sys.resetN.previousValue != LogicValue.one) {
      return false;
    }
    final sampledValid = valid.previousValue;
    if (sampledValid == null || !sampledValid.isValid) {
      throw StateError('$prefix VALID must be known outside reset.');
    }
    if (!sampledValid.toBool()) {
      return false;
    }
    if (useCrediting) {
      return true;
    }
    final sampledReady = ready!.previousValue;
    if (sampledReady == null || !sampledReady.isValid) {
      throw StateError('$prefix READY must be known for an offered transfer.');
    }
    return sampledReady.toBool();
  }

  /// Actual credit selection on a sampled transfer, or null in ready mode.
  Axi5CreditSelection? get sampledCredit {
    if (!useCrediting) {
      return null;
    }
    final plane = rp == null ? 0 : rp!.previousValue!.toInt();
    if (plane >= numRp) {
      throw StateError('$prefix resource plane $plane is not configured.');
    }
    return Axi5CreditSelection(
        resourcePlane: plane,
        sharedCredit:
            !(sharedCrd == null) && sharedCrd!.previousValue!.toBool());
  }
}

/// Shared ready/credit scheduling for AXI5 AR, AW, W, R, and B drivers.
///
/// Credited scheduling preserves order within a resource plane but permits
/// another plane to progress when an earlier packet runs out of credits.
/// Packets remain in the VF pending queue until their final beat transfers.
abstract class Axi5ChannelDriver<PacketType extends Axi5ChannelPacket>
    extends PendingClockedDriver<PacketType> {
  /// Clock and active-low reset.
  Axi5SystemInterface get sys;

  /// Channel whose payload is driven by the concrete driver.
  Axi5TransportInterface get channel;

  /// VF accounting used to decide credited eligibility and report violations.
  late final CreditChannelChecker? creditChecker;

  final int? _timeoutCycles;

  /// Maximum cycles without beat or queue activity while outside reset.
  @override
  int? get timeoutCycles => _timeoutCycles;

  late final QuiesceObjector? _transferActivity;

  /// Whether offered-cycle and transferred-cycle statistics are collected.
  bool linkUtilizationEnabled = true;

  /// Sets whether link utilization statistics are collected.
  @Deprecated('Use linkUtilizationEnabled instead.')
  // Keep the released method signature during migration.
  // ignore: use_setters_to_change_properties
  void toggleLinkUtilization({bool on = true}) => linkUtilizationEnabled = on;

  int _offeredCycles = 0;
  int _transferredCycles = 0;

  /// Fraction of requested cycles that transferred a beat.
  num get linkUtilization => _transferredCycles / _offeredCycles;

  final Map<PacketType, int> _beats = {};
  final Set<PacketType> _validated = {};

  /// Creates a channel driver with the standard VF pending-queue lifecycle.
  Axi5ChannelDriver(
    super.name,
    super.parent, {
    required super.clk,
    required super.sequencer,
    int? timeoutCycles,
    super.dropDelayCycles,
  })  : _timeoutCycles = timeoutCycles,
        super(timeoutCycles: null) {
    // Queue ownership lasts for a burst; timeout activity is per beat.
    _transferActivity = timeoutCycles == null
        ? null
        : QuiesceObjector(
            () =>
                pendingSeqItems.isNotEmpty &&
                sys.resetN.value == LogicValue.one,
            parent: this,
            name: 'transferProgress', timeout: () async {
            await clk.waitCycles(timeoutCycles);
          });
    final flow = channel.creditFlow;
    creditChecker = flow == null
        ? null
        : CreditChannelChecker('creditChecker', this,
            clk: clk,
            reset: ~sys.resetN,
            debit: flow.debit,
            creditReturn: flow.creditReturn,
            configuration: CreditChannelCheckConfiguration.uniform(
                poolCount: flow.poolCount,
                initialCredits: 0,
                maximumCredits: Axi5TransportInterface.maxCreditsPerPool));
  }

  /// Initializes the channel-specific payload outputs.
  void initializePayload();

  /// Drives one beat's payload without waiting for its transfer.
  void drivePayload(PacketType packet, int beat);

  void _validate(PacketType packet) {
    if (!_validated.add(packet)) {
      return;
    }
    if (packet.beatCount < 1) {
      throw ArgumentError('An AXI packet must contain at least one beat.');
    }
    final firstPlane = packet.creditForBeat(0).resourcePlane;
    for (var beat = 0; beat < packet.beatCount; beat++) {
      final selection = packet.creditForBeat(beat);
      if (selection.resourcePlane != firstPlane ||
          selection.resourcePlane < 0 ||
          selection.resourcePlane >=
              (channel.useCrediting ? channel.numRp : 1) ||
          ((selection.sharedCredit ?? false) && !channel.sharedCredits) ||
          (!channel.useCrediting && selection.sharedCredit != null)) {
        throw ArgumentError(
            '${channel.prefix} packet credit selection must use a configured '
            'plane and credit source, with the same plane for every beat.');
      }
    }
  }

  int? _eligiblePool(Axi5CreditSelection selection) {
    final credits = creditChecker!.credits;
    if (selection.sharedCredit != true &&
        credits[selection.resourcePlane] > 0) {
      return selection.resourcePlane;
    }
    if ((selection.sharedCredit ?? true) &&
        channel.sharedCredits &&
        credits[channel.numRp] > 0) {
      return channel.numRp;
    }
    return null;
  }

  PacketType? _nextPacket() {
    final seenPlanes = <int>{};
    for (final packet in pendingSeqItems) {
      _validate(packet);
      if (!channel.useCrediting) {
        return packet;
      }
      final selection = packet.creditForBeat(_beats[packet] ?? 0);
      if (seenPlanes.add(selection.resourcePlane) &&
          _eligiblePool(selection) != null) {
        return packet;
      }
    }
    return null;
  }

  void _abortPartialPackets() {
    for (final entry in _beats.entries) {
      if (entry.value > 0) {
        final error = StateError(
            'Reset interrupted ${channel.prefix} after ${entry.value} beats.');
        logger.warning(error);
        pendingSeqItems.remove(entry.key);
        entry.key.fail(error);
        _validated.remove(entry.key);
      }
    }
    _beats.clear();
    _transferActivity?.consider();
  }

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));
    initializePayload();
    Simulator.injectAction(() {
      channel.valid.put(0);
      channel.pending?.put(1);
      channel.rp?.put(0);
      channel.sharedCrd?.put(0);
    });

    var resetObserved = false;
    var resetReleased = sys.resetN.value == LogicValue.one;
    final resetSubscription = sys.resetN.negedge.listen((_) {
      resetObserved = true;
      resetReleased = false;
      channel.valid.inject(0);
      _transferActivity?.consider();
    });
    final resetReleaseSubscription =
        sys.resetN.posedge.listen((_) => _transferActivity?.consider());
    // IHI 0022L A2.1 requires VALID low through the release edge.
    final releaseEdgeSubscription = clk.posedge.listen((_) {
      resetReleased = sys.resetN.previousValue == LogicValue.one &&
          sys.resetN.value == LogicValue.one;
    });
    Simulator.registerEndOfSimulationAction(resetSubscription.cancel);
    Simulator.registerEndOfSimulationAction(resetReleaseSubscription.cancel);
    Simulator.registerEndOfSimulationAction(releaseEdgeSubscription.cancel);

    PacketType? held;
    var pendingCount = 0;
    while (!Simulator.simulationHasEnded) {
      await clk.nextNegedge;
      if (Simulator.simulationHasEnded) {
        return;
      }
      if (resetObserved || sys.resetN.value != LogicValue.one) {
        _abortPartialPackets();
        held = null;
        resetObserved = false;
        channel.valid.inject(0);
      }
      if (!resetReleased || sys.resetN.value != LogicValue.one) {
        continue;
      }
      if (pendingSeqItems.length != pendingCount) {
        pendingCount = pendingSeqItems.length;
        _transferActivity?.consider();
      }
      if (pendingSeqItems.isNotEmpty && linkUtilizationEnabled) {
        _offeredCycles++;
      }
      final packet = held ?? _nextPacket();
      if (packet == null) {
        channel.valid.inject(0);
        continue;
      }
      final beat = _beats[packet] ?? 0;
      if (held == null) {
        final selection = packet.creditForBeat(beat);
        final pool = channel.useCrediting ? _eligiblePool(selection)! : 0;
        drivePayload(packet, beat);
        Simulator.injectAction(() {
          channel.rp?.put(selection.resourcePlane);
          channel.sharedCrd?.put(pool == channel.numRp);
          channel.valid.put(1);
        });
      }

      await clk.nextPosedge;
      if (Simulator.simulationHasEnded) {
        return;
      }
      if (resetObserved || sys.resetN.value != LogicValue.one) {
        continue;
      }
      if (!channel.sampledTransfer(sys)) {
        held = packet;
        continue;
      }
      if (linkUtilizationEnabled) {
        _transferredCycles++;
      }
      held = null;
      channel.valid.inject(0);
      if (beat + 1 == packet.beatCount) {
        _beats.remove(packet);
        _validated.remove(packet);
        pendingSeqItems.remove(packet);
        packet.complete();
      } else {
        _beats[packet] = beat + 1;
      }
      pendingCount = pendingSeqItems.length;
      _transferActivity?.consider();
    }
  }
}

/// Receiver-side AXI5 credit provisioning and beat-by-beat credit recycling.
///
/// This BFM consumes each received beat immediately. Returns are registered:
/// neither a newly granted credit nor a newly consumed credit can be reused
/// in the same sampled cycle. Reset revokes the old epoch and reprovisions it.
class Axi5CreditDriver extends Component {
  /// Clock and active-low reset.
  final Axi5SystemInterface sys;

  /// Credited channel whose return signals are driven.
  final Axi5TransportInterface trans;

  /// Receiver capacity dedicated to each resource plane, from 1 to 15.
  final List<int> creditsPerResourcePlane;

  /// Receiver shared capacity, from 0 to 15.
  final int sharedCreditCount;

  /// Probability of returning each available credit in a cycle.
  final num returnFrequency;

  /// VF conservation and protocol-bound checks.
  late final CreditChannelChecker checker;

  bool _disabled = false;

  /// Creates a credited receiver with one slot per pool by default.
  Axi5CreditDriver({
    required Component parent,
    required this.sys,
    required this.trans,
    List<int>? creditsPerResourcePlane,
    int? sharedCreditCount,
    this.returnFrequency = 1.0,
    String name = 'axi5CreditDriver',
  })  : creditsPerResourcePlane = List.unmodifiable(
            creditsPerResourcePlane ?? List.filled(trans.numRp, 1)),
        sharedCreditCount = sharedCreditCount ?? (trans.sharedCredits ? 1 : 0),
        super(name, parent) {
    if (!trans.useCrediting ||
        this.creditsPerResourcePlane.length != trans.numRp ||
        this.creditsPerResourcePlane.any((count) =>
            count < 1 || count > Axi5TransportInterface.maxCreditsPerPool) ||
        this.sharedCreditCount < 0 ||
        this.sharedCreditCount > Axi5TransportInterface.maxCreditsPerPool ||
        (!trans.sharedCredits && this.sharedCreditCount != 0) ||
        !returnFrequency.isFinite ||
        returnFrequency < 0 ||
        returnFrequency > 1) {
      throw ArgumentError('Invalid AXI credited receiver configuration.');
    }
    final flow = trans.creditFlow!;
    checker = CreditChannelChecker('creditChecker', this,
        clk: sys.clk,
        reset: ~sys.resetN,
        debit: flow.debit,
        creditReturn: flow.creditReturn,
        configuration: CreditChannelCheckConfiguration.uniform(
            poolCount: flow.poolCount,
            initialCredits: 0,
            maximumCredits: Axi5TransportInterface.maxCreditsPerPool));
  }

  /// Stops granting credits; already granted credits remain usable.
  void disable() => _disabled = true;

  /// Resumes granting available credits.
  void enable() => _disabled = false;

  List<int> _capacity() => [
        ...creditsPerResourcePlane,
        if (trans.sharedCredits) sharedCreditCount,
      ];

  void _clearReturns() {
    trans.crdt!.inject(0);
    trans.crdtSh?.inject(0);
  }

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));
    _clearReturns();
    var available = _capacity();
    var previousPending = false;
    final resetSubscription = sys.resetN.negedge.listen((_) {
      available = _capacity();
      _clearReturns();
    });
    Simulator.registerEndOfSimulationAction(resetSubscription.cancel);

    while (!Simulator.simulationHasEnded) {
      await sys.clk.nextPosedge;
      if (Simulator.simulationHasEnded) {
        return;
      }
      if (sys.resetN.previousValue != LogicValue.one ||
          sys.resetN.value != LogicValue.one) {
        available = _capacity();
        previousPending = false;
        _clearReturns();
        continue;
      }
      final flow = trans.creditFlow!;
      final returned = flow.creditReturn.previousValue!;
      final debit = flow.debit.previousValue!;
      if (trans.sampledTransfer(sys)) {
        // Sampling the AXI plane also validates it when a shared pool is used.
        trans.sampledCredit;
        if (!previousPending) {
          throw StateError(
              '${trans.prefix} VALID was not preceded by PENDING.');
        }
      }
      previousPending = trans.pending!.previousValue!.toBool();
      for (var pool = 0; pool < available.length; pool++) {
        if (returned[pool].toBool()) {
          available[pool]--;
        }
        if (debit[pool].toBool()) {
          available[pool]++;
        }
      }

      await sys.clk.nextNegedge;
      if (Simulator.simulationHasEnded) {
        return;
      }
      if (sys.resetN.value != LogicValue.one) {
        _clearReturns();
        continue;
      }
      var returns = 0;
      for (var pool = 0; pool < available.length; pool++) {
        if (!_disabled &&
            available[pool] > 0 &&
            (returnFrequency == 1 ||
                Test.random!.nextDouble() < returnFrequency)) {
          returns |= 1 << pool;
        }
      }
      trans.crdt!.inject(returns & ((1 << trans.numRp) - 1));
      trans.crdtSh?.inject((returns >> trans.numRp) & 1);
    }
  }
}
