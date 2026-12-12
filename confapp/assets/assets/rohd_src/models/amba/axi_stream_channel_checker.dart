// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// axi_stream_channel_checker.dart
// Checks sampled AXI4-Stream and AXI5-Stream channel rules.
//
// 2026 December 4
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:collection';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/models/amba/axi_stream_packet_driver.dart'
    show axiStreamReleaseEdges;
import 'package:rohd_vf/rohd_vf.dart';

/// Passively checks an AXI-Stream link at rising clock edges.
///
/// Composes ROHD-VF stall checking with reset, byte qualifier, framing, and
/// optional wake-up rules from public Arm IHI 0051B. It neither drives pins
/// nor checks combinational paths, parity, or end-to-end data preservation.
class AxiStreamChannelChecker extends Component {
  final Logic _clk;
  final Logic _resetN;
  final PairInterface _stream;
  final bool _continuousPackets;

  /// Whether to log each violation at `SEVERE`.
  final bool reportViolations;

  late final Logic _valid = _stream.port('TVALID');
  late final Logic _ready = _stream.port('TREADY');
  late final Logic? _keep = _stream.tryPort('TKEEP');
  late final Logic? _strb = _stream.tryPort('TSTRB');
  late final Logic? _last = _stream.tryPort('TLAST');
  late final Logic? _id = _stream.tryPort('TID');
  late final Logic? _dest = _stream.tryPort('TDEST');
  late final Logic? _wakeup = _stream.tryPort('TWAKEUP');

  late final LogicValue _allLanes;
  final _violations = <String>[];

  /// Diagnostics in observation order, retained across reset.
  List<String> get violations => UnmodifiableListView(_violations);

  /// Checks the supplied AXI4-Stream pin bundle.
  ///
  /// Set [userBitsPerByte] for byte-associated TUSER. Otherwise TUSER is
  /// treated as transfer-associated information.
  AxiStreamChannelChecker.axi4({
    required Axi4SystemInterface sys,
    required Axi4StreamInterface stream,
    required Component? parent,
    int? userBitsPerByte,
    bool reportViolations = true,
    String name = 'axiStreamChannelChecker',
  }) : this._(name, parent, sys.clk, sys.resetN, stream,
            userBitsPerByte: userBitsPerByte,
            reportViolations: reportViolations);

  /// Checks the supplied AXI5-Stream pin bundle.
  ///
  /// Set [continuousPackets] for a link declaring `Continuous_Packets`.
  /// Set [userBitsPerByte] for byte-associated TUSER.
  AxiStreamChannelChecker.axi5({
    required Axi5SystemInterface sys,
    required Axi5StreamInterface stream,
    required Component? parent,
    int? userBitsPerByte,
    bool continuousPackets = false,
    bool reportViolations = true,
    String name = 'axiStreamChannelChecker',
  }) : this._(name, parent, sys.clk, sys.resetN, stream,
            userBitsPerByte: userBitsPerByte,
            continuousPackets: continuousPackets,
            reportViolations: reportViolations);

  AxiStreamChannelChecker._(
    super.name,
    super.parent,
    this._clk,
    this._resetN,
    this._stream, {
    required this.reportViolations,
    required int? userBitsPerByte,
    bool continuousPackets = false,
  }) : _continuousPackets = continuousPackets {
    final data = _stream.tryPort('TDATA');
    final user = _stream.tryPort('TUSER');
    final byteCount = data == null ? _keep?.width ?? 1 : data.width ~/ 8;
    if (byteCount < 1 ||
        (data != null && data.width % 8 != 0) ||
        (_keep != null && _keep.width != byteCount) ||
        (_strb != null && (data == null || _strb.width != byteCount))) {
      throw ArgumentError('AXI-Stream data and qualifier widths disagree.');
    }
    if (continuousPackets && _strb != null) {
      throw ArgumentError('Continuous AXI-Stream packets cannot have TSTRB.');
    }
    if (userBitsPerByte != null &&
        (userBitsPerByte < 1 || user?.width != userBitsPerByte * byteCount)) {
      throw ArgumentError('TUSER must have userBitsPerByte bits per lane.');
    }

    _allLanes = LogicValue.filled(byteCount, LogicValue.one);
    final keep = _keep ?? Const(_allLanes);
    final strobes = _strb ?? keep;
    final payload = [
      for (final entry
          in _stream.getPorts([PairDirection.fromProvider]).entries)
        if (entry.key != 'TVALID' &&
            entry.key != 'TDATA' &&
            entry.key != 'TWAKEUP' &&
            (entry.key != 'TUSER' || userBitsPerByte == null))
          entry.value,
      if (data != null) ..._activeLanes(data, keep & strobes, 8),
      if (user != null && userBitsPerByte != null)
        ..._activeLanes(user, keep, userBitsPerByte),
    ];
    ReadyValidChannelChecker<Logic, LogicValue>(
      'streamStall',
      this,
      clk: _clk,
      reset: ~_resetN,
      ready: _ready,
      valid: _valid,
      data: payload.isEmpty ? Const(0) : payload.rconcat(),
      codec: LogicValueReadyValidChannelCodec<Logic>(),
      configuration: ReadyValidChannelCheckConfiguration(
        controlsMustBeKnown: false,
        transfersForbiddenDuringReset: false,
        validMustRemainAssertedWhileStalled: true,
        payloadMustRemainStableWhileStalled: true,
      ),
      endpoint: 'AXI-Stream',
      reportViolations: false,
    ).violationStream.listen((violation) => _record('$violation'));
  }

  List<Logic> _activeLanes(Logic data, Logic lanes, int width) => [
        for (var lane = 0; lane < lanes.width; lane++)
          mux(lanes[lane], data.getRange(lane * width, (lane + 1) * width),
              Const(0, width: width)),
      ];

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));

    var cycle = -1;
    var releaseEdges =
        _resetN.value == LogicValue.one ? axiStreamReleaseEdges : 0;
    var holdWakeup = false;
    (BigInt, BigInt)? openPacket;
    while (!Simulator.simulationHasEnded) {
      await _clk.nextPosedge;
      if (Simulator.simulationHasEnded) {
        return;
      }
      cycle++;
      final resetN = _resetN.previousValue;
      final valid = _valid.previousValue;
      if (resetN != LogicValue.one || releaseEdges < axiStreamReleaseEdges) {
        if (resetN == LogicValue.one) {
          releaseEdges++;
        } else {
          releaseEdges = 0;
        }
        openPacket = null;
        holdWakeup = false;
        if (resetN?.isValid != true) {
          _report('reset_known', cycle, 'ARESETn must be known.');
        } else if (valid != LogicValue.zero) {
          _report('valid_in_reset', cycle,
              'TVALID must be low during reset and its release window.');
        }
        continue;
      }

      final ready = _ready.previousValue;
      final wakeup = _wakeup?.previousValue;
      if (holdWakeup && wakeup != LogicValue.one) {
        _report('wakeup_held', cycle,
            'TWAKEUP must stay high until the offered beat sees TREADY.');
      }
      if (ready == LogicValue.one) {
        holdWakeup = false;
      }
      if (valid == LogicValue.zero) {
        continue;
      }
      if (valid != LogicValue.one || ready?.isValid != true) {
        _report('controls_known', cycle, 'TVALID and TREADY must be known.');
      }
      if (valid != LogicValue.one) {
        continue;
      }
      _sample(_wakeup, LogicValue.zero, cycle);
      if (wakeup == LogicValue.one && ready != LogicValue.one) {
        holdWakeup = true;
      }

      final keep = _sample(_keep, _allLanes, cycle);
      final strb = _strb == null ? keep : _sample(_strb, _allLanes, cycle);
      if (keep != null &&
          strb != null &&
          (strb & ~keep).or() == LogicValue.one) {
        _report('strb_outside_keep', cycle,
            'TSTRB $strb selects lanes outside TKEEP $keep.');
      }
      final last = _sample(_last, LogicValue.one, cycle);
      final id = _sample(_id, LogicValue.zero, cycle)?.toBigInt();
      final dest = _sample(_dest, LogicValue.zero, cycle)?.toBigInt();
      if (_continuousPackets && last != null && id != null && dest != null) {
        final key = (id, dest);
        if (openPacket != null && key != openPacket) {
          _report('continuous_identity', cycle,
              'TID or TDEST changed before the prior packet ended.');
        }
        if (keep != null) {
          final mask = keep.toBigInt();
          if (last == LogicValue.zero
              ? keep != _allLanes
              : (mask & (mask + BigInt.one)) != BigInt.zero) {
            _report('continuous_keep', cycle,
                'Only the last beat may omit contiguous upper byte lanes.');
          }
        }
        if (ready == LogicValue.one) {
          openPacket = last == LogicValue.one ? null : key;
        }
      }
    }
  }

  LogicValue? _sample(Logic? pin, LogicValue absent, int cycle) {
    if (pin == null) {
      return absent;
    }
    final value = pin.previousValue;
    if (value == null || !value.isValid) {
      _report('sideband_known', cycle, '${pin.name} is unknown on an offer.');
      return null;
    }
    return value;
  }

  void _report(String rule, int cycle, String message) =>
      _record('axis.$rule at cycle $cycle: $message');

  void _record(String violation) {
    _violations.add(violation);
    if (reportViolations) {
      logger.severe(violation);
    }
  }
}
