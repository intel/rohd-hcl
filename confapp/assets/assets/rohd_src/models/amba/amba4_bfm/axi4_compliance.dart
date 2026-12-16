// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// axi4_compliance.dart
// Shares AXI4 channel checks and burst sampling.
//
// 2026 December 4
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:collection';

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/models/amba/axi_burst_geometry.dart';
import 'package:rohd_vf/rohd_vf.dart';

/// A sampled request and its accepted beat count.
class Axi4BurstState {
  /// Request identifier, or zero when absent.
  final BigInt id;

  /// Number of expected data beats.
  final int length;

  /// Whether this request used the exclusive lock encoding.
  final bool exclusive;

  /// Decoded geometry, when available for this profile and request.
  final AxiBurstGeometry? geometry;

  /// Number of accepted beats matched to the request.
  int beats = 0;

  /// Whether the final write data beat with a legal LAST was accepted.
  bool writeDataAccepted = false;

  /// Captures the request fields used by the checker.
  Axi4BurstState(this.id, this.length, this.geometry,
      {required this.exclusive});

  /// Whether the next beat is the final one.
  bool get expectsLast => beats + 1 == length;
}

/// Internal base for the read and write checkers.
abstract class Axi4ComplianceChecker extends Component {
  /// AXI4 clock and active-low reset.
  final Axi4SystemInterface sIntf;

  /// Whether to log each violation at `SEVERE`.
  final bool reportViolations;

  final List<Axi4ChannelInterface> _channels;
  final _violations = <String>[];
  int _cycle = 0;

  /// Diagnostics in observation order, retained across reset.
  List<String> get violations => UnmodifiableListView(_violations);

  /// Sets up the VF stall checks for the supplied channels.
  Axi4ComplianceChecker(
    super.name,
    super.parent,
    this.sIntf,
    this._channels, {
    this.reportViolations = true,
  }) {
    final reset = ~sIntf.resetN;
    for (final channel in _channels) {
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
        '${channel.prefix}Stall',
        this,
        clk: sIntf.clk,
        reset: reset,
        ready: channel.ready,
        valid: channel.valid,
        data: payload.isEmpty ? Const(0) : payload.rconcat(),
        codec: LogicValueReadyValidChannelCodec<Logic>(),
        configuration: ReadyValidChannelCheckConfiguration(
          controlsMustBeKnown: false,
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

    var awaitingRelease = false;
    while (!Simulator.simulationHasEnded) {
      await sIntf.clk.nextPosedge;
      if (Simulator.simulationHasEnded) {
        return;
      }
      final resetN = sIntf.resetN.previousValue;
      if (resetN != LogicValue.one) {
        resetTransactions();
        awaitingRelease = true;
        if (resetN != LogicValue.zero) {
          report('ARESETn must be known (sampled $resetN).');
        }
      }
      if ((resetN?.isValid ?? false) && awaitingRelease) {
        for (final channel in _channels) {
          if (channel.valid.previousValue != LogicValue.zero) {
            report('${channel.prefix}VALID must be low through reset release.');
          }
        }
      } else if (resetN == LogicValue.one) {
        sampleTransactions();
      }
      if (resetN == LogicValue.one) {
        awaitingRelease = false;
      }
      _cycle++;
    }
  }

  /// Clears pending requests and data on reset.
  @protected
  void resetTransactions();

  /// Checks the current edge after reset.
  @protected
  void sampleTransactions();

  /// The current sampled cycle.
  @protected
  int get cycle => _cycle;

  /// Reports a malformed sample; delayed W matching can name its own cycle.
  @protected
  void report(String message, {int? atCycle}) =>
      _record('Cycle ${atCycle ?? _cycle}: $message');

  void _record(String violation) {
    _violations.add(violation);
    if (reportViolations) {
      logger.severe(violation);
    }
  }

  /// Samples a known pin, using zero only for an absent optional field.
  @protected
  LogicValue? sample(Logic? signal) {
    if (signal == null) {
      return LogicValue.zero;
    }
    final value = signal.previousValue;
    if (value == null || !value.isValid) {
      report('${signal.name} must be known (sampled $value).');
      return null;
    }
    return value;
  }

  /// Null means no offer; false means an offer that did not transfer.
  @protected
  bool? acceptedIfOffered(Axi4ChannelInterface channel) {
    if (sample(channel.valid) != LogicValue.one) {
      return null;
    }
    return sample(channel.ready) == LogicValue.one;
  }

  /// Checks the offered request and returns its state only on acceptance.
  @protected
  Axi4BurstState? acceptedRequest(
      Axi4RequestChannelInterface request, int busBytes) {
    final accepted = acceptedIfOffered(request);
    if (accepted == null) {
      return null;
    }
    final id = sample(request.id)?.toBigInt();
    final len = sample(request.len)?.toInt();
    if (id == null || len == null) {
      return null;
    }
    final length = len + 1;
    final ordinary = request is! Ace4RequestChannel;
    final exclusive = ordinary && sample(request.lock) == LogicValue.one;
    final geometry = _geometry(request, busBytes, length, ordinary: ordinary);
    return accepted
        ? Axi4BurstState(id, length, geometry, exclusive: exclusive)
        : null;
  }

  AxiBurstGeometry? _geometry(
    Axi4RequestChannelInterface request,
    int busBytes,
    int length, {
    required bool ordinary,
  }) {
    final prefix = request.prefix;
    final sizeCode = sample(request.size)?.toInt();
    if (sizeCode == null) {
      return null;
    }
    if (sizeCode < 0 || sizeCode > Axi4SizeField.bit1024.value) {
      report('${prefix}SIZE has invalid encoding $sizeCode.');
      return null;
    }
    final size = request.size == null ? busBytes : 1 << sizeCode;
    if (size > busBytes) {
      report('${prefix}SIZE selects $size bytes, exceeding $busBytes lanes.');
      return null;
    }
    if (!ordinary) {
      return null;
    }

    final start = sample(request.addr)?.toBigInt();
    final burst = request.burst;
    final typeCode =
        burst == null ? Axi4BurstField.incr.value : sample(burst)?.toInt();
    if (start == null || typeCode == null) {
      return null;
    }
    final type = AxiBurstType.decode(typeCode);
    if (type == null) {
      report('${prefix}BURST has reserved encoding $typeCode.');
      return null;
    }
    final geometry = AxiBurstGeometry(start, size, size * length, type);
    if (type == AxiBurstType.fixed && length > 16) {
      report('${prefix}BURST FIXED permits at most 16 beats (got $length).');
    }
    if (type == AxiBurstType.wrap) {
      if (!const {2, 4, 8, 16}.contains(length)) {
        report('${prefix}BURST WRAP requires 2, 4, 8, or 16 beats '
            '(got $length).');
        return null;
      }
      if (start != geometry.aligned) {
        report('${prefix}ADDR must be aligned to the $size-byte WRAP size.');
        return null;
      }
    }
    if (geometry.crossesBoundary(4096)) {
      report('$prefix burst crosses a 4096-byte boundary.');
    }
    return geometry;
  }

  /// Checks a LAST field when the pin was present and known.
  @protected
  void checkLast(
    String prefix,
    Axi4BurstState burst,
    LogicValue? last, {
    int? atCycle,
  }) {
    if (last != null && last.toBool() != burst.expectsLast) {
      report(
        '$prefix ID ${burst.id} has incorrect ${prefix}LAST at beat '
        '${burst.beats + 1} of ${burst.length}.',
        atCycle: atCycle,
      );
    }
  }

  /// Checks a baseline response's encoding and exclusive qualification.
  @protected
  void checkResponse(String prefix, Axi4BurstState burst, Logic? response) {
    final code = sample(response)?.toBigInt();
    if (code == null) {
      return;
    }
    if (code > BigInt.from(Axi4RespField.decErr.value)) {
      report('${prefix}RESP has reserved encoding $code.');
    } else if (code == BigInt.from(Axi4RespField.exOkay.value) &&
        !burst.exclusive) {
      report('${prefix}RESP EXOKAY requires an exclusive request.');
    }
  }
}
