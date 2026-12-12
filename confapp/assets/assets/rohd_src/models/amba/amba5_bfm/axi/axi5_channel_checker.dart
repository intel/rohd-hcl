// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// axi5_channel_checker.dart
// Checks sampled AXI5 channel transport rules.
//
// 2026 December 4
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:collection';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_vf/rohd_vf.dart';

/// Passively checks one AXI5 memory-mapped channel at rising clock edges.
///
/// Uses the VF ready/valid and credit checkers with AXI-specific rules from
/// public Arm IHI 0022L, sections A2.1, A2.3, and A2.4. It does not check
/// asynchronous timing, combinational paths, or cross-channel transactions.
class Axi5ChannelChecker extends Component {
  /// Rising-edge clock and active-low reset.
  final Axi5SystemInterface sys;

  /// One AR, AW, W, R, or B channel.
  final Axi5TransportInterface channel;

  /// Whether to log each violation at `SEVERE`.
  final bool reportViolations;

  late final CreditChannelChecker? _creditChecker;
  final _violations = <String>[];

  /// Diagnostics in sampling order, retained across reset.
  List<String> get violations => UnmodifiableListView(_violations);

  /// Checks [channel] without changing its drivers or receivers.
  Axi5ChannelChecker({
    required this.sys,
    required this.channel,
    required Component? parent,
    this.reportViolations = true,
    String? name,
  }) : super(name ?? 'axi5${channel.prefix}ChannelChecker', parent) {
    if (channel is! Axi5ArChannelInterface &&
        channel is! Axi5AwChannelInterface &&
        channel is! Axi5WChannelInterface &&
        channel is! Axi5RChannelInterface &&
        channel is! Axi5BChannelInterface) {
      throw ArgumentError('Expected an AXI5 AR, AW, W, R, or B channel.');
    }

    final reset = ~sys.resetN;
    final flow = channel.creditFlow;
    if (flow != null) {
      final checker = _creditChecker = CreditChannelChecker(
        'credit',
        this,
        clk: sys.clk,
        reset: reset,
        debit: flow.debit,
        creditReturn: flow.creditReturn,
        configuration: CreditChannelCheckConfiguration.uniform(
            poolCount: flow.poolCount,
            initialCredits: 0,
            maximumCredits: Axi5TransportInterface.maxCreditsPerPool),
        endpoint: channel.prefix,
        reportViolations: false,
      );
      checker.violationStream.listen((violation) => _record('$violation'));
    } else {
      _creditChecker = null;
      final payload = channel
          .getPorts([
            if (channel.main)
              PairDirection.fromProvider
            else
              PairDirection.fromConsumer,
          ])
          .values
          .where((port) => !identical(port, channel.valid))
          .toList();
      ReadyValidChannelChecker<Logic, LogicValue>(
        'readyValid',
        this,
        clk: sys.clk,
        reset: reset,
        ready: channel.ready!,
        valid: channel.valid,
        data: payload.isEmpty ? Const(0) : payload.rconcat(),
        codec: LogicValueReadyValidChannelCodec<Logic>(),
        configuration: ReadyValidChannelCheckConfiguration(
          transfersForbiddenDuringReset: false,
          validMustRemainAssertedWhileStalled: true,
          payloadMustRemainStableWhileStalled: true,
        ),
        endpoint: channel.prefix,
        reportViolations: false,
      ).violationStream.listen((violation) => _record('$violation'));
    }
  }

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));

    final creditChecker = _creditChecker;
    final startingCredits = creditChecker?.credits.toList() ?? <int>[];
    if (creditChecker != null) {
      // Capture the balance before VF updates it at the same rising edge.
      final snapshot = Simulator.preTick
          .listen((_) => startingCredits.setAll(0, creditChecker.credits));
      Simulator.registerEndOfSimulationAction(snapshot.cancel);
    }

    var cycle = 0;
    var wasInReset = false;
    LogicValue? previousPending;
    while (!Simulator.simulationHasEnded) {
      await sys.clk.nextPosedge;
      if (Simulator.simulationHasEnded) {
        return;
      }

      final resetN = sys.resetN.previousValue;
      final inReset = resetN == LogicValue.zero;
      final valid = channel.valid.previousValue;
      if (inReset || (wasInReset && resetN == LogicValue.one)) {
        if (valid != LogicValue.zero) {
          _report('axi5.valid_in_reset', cycle,
              'VALID must stay low through reset release ($valid).');
        }
        final returned = creditChecker?.creditReturn.previousValue;
        if (returned != null && returned.or() != LogicValue.zero) {
          _report(
              'axi5.credit_return_in_reset',
              cycle,
              'CRDT and CRDTSH must be low through the first edge out of reset '
                  '(returned $returned).');
        }
      } else if (resetN != LogicValue.one) {
        _report('axi5.reset_known', cycle, 'ARESETn must be known ($resetN).');
      } else if (creditChecker != null) {
        if (valid == LogicValue.one) {
          if (previousPending != null && previousPending != LogicValue.one) {
            _report('axi5.pending_before_valid', cycle,
                'VALID requires PENDING one cycle earlier ($previousPending).');
          }
          final plane = channel.rp?.previousValue;
          if (channel.rp != null &&
              (plane == null ||
                  !plane.isValid ||
                  plane.toInt() >= channel.numRp)) {
            _report('axi5.resource_plane', cycle,
                'Invalid RP $plane for ${channel.numRp} configured planes.');
          }
          _checkConcurrentReturn(creditChecker, startingCredits, cycle);
        } else if (valid != LogicValue.zero) {
          _report('axi5.valid_known', cycle, 'VALID must be known ($valid).');
        }
      }
      wasInReset = inReset;
      previousPending = channel.pending?.previousValue;
      cycle++;
    }
  }

  void _checkConcurrentReturn(
      CreditChannelChecker checker, List<int> startingCredits, int cycle) {
    final debit = checker.debit.previousValue;
    final returned = checker.creditReturn.previousValue;
    if (debit == null ||
        !debit.isValid ||
        returned == null ||
        !returned.isValid) {
      return;
    }
    for (var pool = 0; pool < startingCredits.length; pool++) {
      if (startingCredits[pool] == Axi5TransportInterface.maxCreditsPerPool &&
          debit[pool] == LogicValue.one &&
          returned[pool] == LogicValue.one) {
        _report(
            'axi5.credit_return_before_available',
            cycle,
            'Credit pool $pool was full before this cycle; the credit '
                'consumed now cannot be returned on the same edge.');
      }
    }
  }

  void _report(String rule, int cycle, String message) =>
      _record('$rule at ${channel.prefix} cycle $cycle: $message');

  void _record(String violation) {
    _violations.add(violation);
    if (reportViolations) {
      logger.severe(violation);
    }
  }
}
