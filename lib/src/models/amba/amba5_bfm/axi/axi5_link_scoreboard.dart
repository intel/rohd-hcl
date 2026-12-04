// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// axi5_link_scoreboard.dart
// Compares accepted beats on both sides of a transparent AXI5 path.
//
// 2026 December 4
// Author: Desmond A. Kirkpatrick and Copilot

import 'dart:async';

import 'package:collection/collection.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_vf/rohd_vf.dart';

/// Four-state transmitter pin values for one accepted AXI5 beat.
typedef Axi5BeatSample = Map<String, LogicValue>;

/// Passively compares accepted beats on both sides of a transparent AXI5 path.
///
/// Both sides share a clock and reset but may accept at different cycles.
/// AR, AW, and W preserve FIFO order within each resource plane. R and B
/// preserve order within each ID, so different IDs may progress independently.
/// All payload bits are compared, including inactive data lanes. Credit
/// returns, credit source selection, and other handshake pins are link-local.
///
/// This complements [Axi5ChannelChecker] and [Axi5TransactionChecker]; it
/// does not check the legality of operations or their effect on memory.
/// {@category Models}
class Axi5LinkScoreboard extends Component {
  /// System signals shared by the two observed boundaries.
  final Axi5SystemInterface sys;

  /// Whether to log each observed mismatch at `SEVERE`.
  final bool reportViolations;

  late final List<_ChannelComparison> _channels;
  final _failures = <FlowFailure<Axi5BeatSample>>[];
  int _cycle = 0;

  /// Failures observed so far, retained across reset.
  List<FlowFailure<Axi5BeatSample>> get failures =>
      UnmodifiableListView(_failures);

  /// Observes a manager-facing and a subordinate-facing link.
  ///
  /// These must have compatible pin layouts. Use [Axi5PinProfile.axi5Lite]
  /// for Lite endpoints.
  Axi5LinkScoreboard({
    required this.sys,
    required Component? parent,
    Axi5ReadCluster? managerRead,
    Axi5ReadCluster? subordinateRead,
    Axi5WriteCluster? managerWrite,
    Axi5WriteCluster? subordinateWrite,
    Axi5PinProfile profile = Axi5PinProfile.axi5,
    this.reportViolations = true,
    String name = 'axi5LinkScoreboard',
  }) : super(name, parent) {
    final issues = checkAxi5EndpointCompatibility(
      managerSys: sys,
      subordinateSys: sys,
      managerRead: managerRead,
      subordinateRead: subordinateRead,
      managerWrite: managerWrite,
      subordinateWrite: subordinateWrite,
      profile: profile,
    );
    if (issues.isNotEmpty) {
      throw ArgumentError(issues.join('\n'));
    }
    _channels = [
      if (managerRead != null && subordinateRead != null) ...[
        _ChannelComparison(managerRead.ar, subordinateRead.ar),
        _ChannelComparison(managerRead.r, subordinateRead.r),
      ],
      if (managerWrite != null && subordinateWrite != null) ...[
        _ChannelComparison(managerWrite.aw, subordinateWrite.aw),
        _ChannelComparison(managerWrite.w, subordinateWrite.w),
        _ChannelComparison(managerWrite.b, subordinateWrite.b),
      ],
    ];
  }

  /// Returns unmatched expectations in the current reset epoch.
  ///
  /// Call after draining the path and check this alongside [failures].
  /// Reset discards in-flight beats without treating them as drops.
  List<FlowFailure<Axi5BeatSample>> verifyComplete() => List.unmodifiable([
        for (final channel in _channels)
          ...channel.scoreboard
              .verifyComplete(cycle: _cycle, endpoint: channel.destination),
      ]);

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));

    var wasInReset = false;
    while (!Simulator.simulationHasEnded) {
      await sys.clk.nextPosedge;
      if (Simulator.simulationHasEnded) {
        return;
      }
      final inReset = sys.resetN.previousValue != LogicValue.one;
      if (inReset && !wasInReset) {
        for (final channel in _channels) {
          channel.clear();
        }
      } else if (!inReset && !wasInReset) {
        for (final channel in _channels) {
          for (final failure in channel.sample(sys, _cycle)) {
            _failures.add(failure);
            if (reportViolations) {
              logger.severe('$failure '
                  'Expected: ${failure.expected}; actual: ${failure.actual}.');
            }
          }
        }
      }
      wasInReset = inReset;
      _cycle++;
    }
  }
}

class _ChannelComparison {
  final Axi5TransportInterface _manager;
  final Axi5TransportInterface _subordinate;

  late final _reverse = _manager.prefix == 'R' || _manager.prefix == 'B';
  late final _source = _reverse ? _subordinate : _manager;
  late final _destination = _reverse ? _manager : _subordinate;
  late final _key = '${_manager.prefix}${_reverse ? 'ID' : 'RP'}';
  late final _sourcePins = _payloadPins(_source);
  late final _destinationPins = _payloadPins(_destination);

  late FlowScoreboard<Axi5BeatSample, BigInt> scoreboard = _newScoreboard();

  _ChannelComparison(this._manager, this._subordinate);

  String get destination =>
      '${_manager.prefix} at ${_reverse ? 'manager' : 'subordinate'}';

  void clear() => scoreboard = _newScoreboard();

  FlowScoreboard<Axi5BeatSample, BigInt> _newScoreboard() =>
      FlowScoreboard<Axi5BeatSample, BigInt>.perKey(
        keyOf: (value) => value[_key]?.toBigInt() ?? BigInt.zero,
        equals: const MapEquality<String, LogicValue>().equals,
      );

  static Map<String, Logic> _payloadPins(Axi5TransportInterface channel) {
    final transmitter =
        channel.main ? PairDirection.fromProvider : PairDirection.fromConsumer;
    final excluded = {
      for (final suffix in ['VALID', 'PENDING', 'SHAREDCRD'])
        '${channel.prefix}$suffix',
    };
    return {
      for (final entry in channel.getPorts([transmitter]).entries)
        if (!excluded.contains(entry.key)) entry.key: entry.value,
    };
  }

  Iterable<FlowFailure<Axi5BeatSample>> sample(
      Axi5SystemInterface sys, int cycle) sync* {
    for (final (expected, endpoint, pins, label) in [
      (
        true,
        _source,
        _sourcePins,
        '${_manager.prefix} at ${_reverse ? 'subordinate' : 'manager'}'
      ),
      (false, _destination, _destinationPins, destination),
    ]) {
      if (!endpoint.sampledTransfer(sys)) {
        continue;
      }
      final beat = Map<String, LogicValue>.unmodifiable({
        for (final entry in pins.entries)
          entry.key: entry.value.previousValue ??
              (throw StateError('$label: ${entry.key} has no sampled value.')),
      });
      if (beat[_key]?.isValid == false) {
        yield FlowFailure(
            id: 'axi5.scoreboard.unknown_key',
            cycle: cycle,
            endpoint: label,
            message: '$_key must be known to match a transfer.',
            expected: expected ? beat : null,
            actual: expected ? null : beat);
      } else if (expected) {
        scoreboard.expect(beat);
      } else {
        final seen = scoreboard.failures.length;
        scoreboard.observe(beat, cycle: cycle, endpoint: label);
        yield* scoreboard.failures.skip(seen);
      }
    }
  }
}
