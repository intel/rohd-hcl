// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// axi_stream_packet_driver.dart
// Schedules AXI-Stream BFM offers and resets.
//
// 2026 December 4
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/exceptions.dart';
import 'package:rohd_vf/rohd_vf.dart';

/// Rising edges sampling reset released before TVALID may be driven.
///
/// IHI 0051B 2.8 places the first offer after the second such edge.
const axiStreamReleaseEdges = 2;

/// A prepared packet with a synchronous pin update for each beat.
typedef AxiStreamOffer = ({int length, void Function(int beat) drive});

/// VF sequencer item with a completion future for an AXI-Stream packet.
abstract class AxiStreamItem extends SequenceItem {
  final _completion = Completer<void>();

  /// Completes after the last scheduled beat or fails on interruption.
  Future<void> get completed => _completion.future;

  /// Records a completed packet.
  void complete() => _completion.complete();

  /// Reports a packet that could not be sent.
  void fail(Object error) => _completion.completeError(error);
}

/// Shared simulation-only scheduling for the AXI4 and AXI5 stream BFMs.
///
/// Keeps the active packet in VF's pending queue until it completes or fails.
abstract class AxiStreamPacketDriver<PacketType extends AxiStreamItem>
    extends PendingClockedDriver<PacketType> {
  final Logic _resetN;
  final Logic _valid;
  final Logic _ready;
  final Logic? _wakeup;

  final int? _timeoutCycles;
  late final QuiesceObjector? _progress;

  /// Maximum cycles without progress while sending a packet.
  @override
  int? get timeoutCycles => _timeoutCycles;

  /// Initializes the stream scheduler for a generation's packet type.
  AxiStreamPacketDriver(
    super.name,
    super.parent, {
    required super.sequencer,
    required super.clk,
    required Logic resetN,
    required Logic valid,
    required Logic ready,
    Logic? wakeup,
    int? timeoutCycles,
    super.dropDelayCycles,
  })  : _resetN = resetN,
        _valid = valid,
        _ready = ready,
        _wakeup = wakeup,
        _timeoutCycles = timeoutCycles,
        super(timeoutCycles: null) {
    _progress = timeoutCycles == null
        ? null
        : QuiesceObjector(
            () => pendingSeqItems.isNotEmpty && _resetN.value == LogicValue.one,
            name: 'streamProgress',
            parent: this,
            timeout: () => clk.waitCycles(timeoutCycles),
          );
  }

  /// Drives initial payload values within a simulator action.
  @protected
  void initializePayload();

  /// Validates and prepares a packet before asserting TVALID.
  @protected
  AxiStreamOffer prepareOffer(PacketType packet);

  /// Records a rising edge with an offered beat, for utilization statistics.
  @protected
  void sampledOffer({required bool accepted}) {}

  void _idle() {
    _valid.inject(0);
    _wakeup?.inject(0);
  }

  void _drive(AxiStreamOffer offer, int beat) {
    Simulator.injectAction(() {
      if (_resetN.value == LogicValue.one) {
        offer.drive(beat);
        _valid.put(1);
      }
    });
  }

  void _reject(PacketType packet, Object error) {
    logger.warning(error);
    pendingSeqItems.removeFirst();
    packet.fail(error);
    _progress?.consider();
  }

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));
    _idle();
    Simulator.injectAction(initializePayload);

    var resetObserved = false;
    final resetSubscription = _resetN.glitch.listen((change) {
      if (change.newValue != LogicValue.one) {
        resetObserved = true;
        _valid.put(0);
        _wakeup?.put(0);
        _progress?.consider();
      }
    });
    Simulator.registerEndOfSimulationAction(resetSubscription.cancel);

    var releaseEdges = 0;
    ({PacketType packet, AxiStreamOffer offer})? active;
    var beat = 0;
    while (!Simulator.simulationHasEnded) {
      await clk.nextPosedge;
      if (Simulator.simulationHasEnded) {
        return;
      }

      final resetReleased = _resetN.previousValue == LogicValue.one;
      final transmitting = active;
      var advanced = false;
      if (transmitting != null &&
          resetReleased &&
          _valid.previousValue == LogicValue.one) {
        final ready = _ready.previousValue;
        if (ready == null || !ready.isValid) {
          throw StateError('TREADY must be known on an offered beat.');
        }
        advanced = ready == LogicValue.one;
        sampledOffer(accepted: advanced);
        if (advanced && ++beat == transmitting.offer.length) {
          pendingSeqItems.removeFirst();
          transmitting.packet.complete();
          active = null;
        }
        if (advanced) {
          _progress?.consider();
        }
      }

      if (resetObserved || !resetReleased || _resetN.value != LogicValue.one) {
        releaseEdges = 0;
        resetObserved = false;
        if (active case final interrupted?) {
          _reject(
            interrupted.packet,
            StateError('Reset interrupted AXI-Stream after $beat beats.'),
          );
          active = null;
        }
        _idle();
        continue;
      }
      if (releaseEdges < axiStreamReleaseEdges &&
          ++releaseEdges < axiStreamReleaseEdges) {
        continue;
      }
      if (active case final ongoing?) {
        if (advanced) {
          _drive(ongoing.offer, beat);
        }
        continue;
      }
      if (pendingSeqItems.isEmpty) {
        _idle();
        continue;
      }

      final packet = pendingSeqItems.first;
      final AxiStreamOffer offer;
      try {
        offer = prepareOffer(packet);
      } on RohdHclException catch (error) {
        _reject(packet, error);
        _idle();
        continue;
      }
      active = (packet: packet, offer: offer);
      beat = 0;
      _drive(offer, beat);
      _progress?.consider();
    }
  }
}

/// Rejects an unknown or reserved combination of byte qualifiers.
void validateAxiStreamQualifiers(LogicValue keep, LogicValue strb) {
  if (!keep.isValid || !strb.isValid) {
    throw RohdHclException('AXI-Stream byte qualifiers must be known.');
  }
  if ((strb & ~keep).or() == LogicValue.one) {
    throw RohdHclException('TSTRB cannot select a lane outside TKEEP.');
  }
}
