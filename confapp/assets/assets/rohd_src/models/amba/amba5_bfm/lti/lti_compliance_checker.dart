// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// lti_compliance_checker.dart
// Checks sampled LTI link management, credits, and transaction lifetimes.
//
// 2026 December 4
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:collection';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_vf/rohd_vf.dart';

enum _LinkState { closed, opening, open, closing }

typedef _CreditProbe = ({
  LtiTransportInterface channel,
  CreditChannelChecker checker,
  List<int> startingCredits,
});

/// Passively checks an LTI link using public Arm IHI 0089E.
///
/// Covers sampled link state, credit epochs and bounds, response association
/// by VC and ID, and completion counts by CTAG (B2 through B6, B8, and B9).
/// Checks LT transport when present, not translation-cache invalidation or
/// MMU behavior. Does not drive pins or prove forward progress.
class LtiComplianceChecker extends Component {
  /// Clock and active-low reset.
  final Axi5SystemInterface sys;

  /// Channels and management pins of the observed link.
  final LtiCluster link;

  /// Whether to log each violation at `SEVERE`.
  final bool reportViolations;

  final _creditChecks = <_CreditProbe>[];
  final _requests = <(int, BigInt), Queue<BigInt?>>{};
  final _completions = <BigInt, int>{};
  final _violations = <String>[];
  int _cycle = -1;

  /// Diagnostics in observation order, retained across reset and close.
  List<String> get violations => UnmodifiableListView(_violations);

  /// Checks a link with matching LA/LR VC counts and LR/LC/LT tag widths.
  LtiComplianceChecker({
    required this.sys,
    required this.link,
    required Component? parent,
    this.reportViolations = true,
    String name = 'ltiComplianceChecker',
  }) : super(name, parent) {
    final vcs = link.la.vcCount;
    if (vcs < 1 || vcs > 8 || vcs != link.lr.vcCount) {
      throw ArgumentError('LTI LA and LR must use the same 1-8 VCs.');
    }
    final idWidth = link.la.id?.width ?? 0;
    if (idWidth > 32 || idWidth != (link.lr.id?.width ?? 0)) {
      throw ArgumentError('LTI LA and LR must have equal ID widths (0-32).');
    }
    final tagWidth = link.lr.ctag.width;
    if (tagWidth < 1 ||
        tagWidth > 16 ||
        link.lc.ctag.width != tagWidth ||
        (link.lt?.ctag.width ?? tagWidth) != tagWidth) {
      throw ArgumentError('LTI LR, LC, and any LT need equal 1-16-bit tags.');
    }

    // ACK is low both in CLOSED and while opening, before any valid grants.
    final reset = ~(sys.resetN & link.lm.openAck);
    for (final channel in <LtiTransportInterface>[
      link.la,
      link.lr,
      link.lc,
      if (link.lt case final lt?) lt,
    ]) {
      final flow = channel.creditFlow!;
      final checker = CreditChannelChecker(
        '${channel.prefix}Credits',
        this,
        clk: sys.clk,
        reset: reset,
        debit: flow.debit,
        creditReturn: flow.creditReturn,
        configuration: CreditChannelCheckConfiguration.uniform(
          poolCount: flow.poolCount,
          initialCredits: 0,
          maximumCredits: LtiTransportInterface.maxCreditsPerVc,
        ),
        endpoint: channel.prefix,
        reportViolations: false,
      );
      checker.violationStream.listen((violation) => _record('$violation'));
      _creditChecks.add((
        channel: channel,
        checker: checker,
        startingCredits: List.filled(flow.poolCount, 0),
      ));
    }
  }

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));

    final snapshot = Simulator.preTick.listen((_) {
      for (final probe in _creditChecks) {
        probe.startingCredits.setAll(0, probe.checker.credits);
      }
    });
    Simulator.registerEndOfSimulationAction(snapshot.cancel);

    var previous = _LinkState.closed;
    var awaitingRelease = sys.resetN.value != LogicValue.one;
    while (!Simulator.simulationHasEnded) {
      await sys.clk.nextPosedge;
      if (Simulator.simulationHasEnded) {
        return;
      }
      _cycle++;
      final resetN = sys.resetN.previousValue;
      if (resetN != LogicValue.one) {
        if (resetN != LogicValue.zero) {
          _report('RESETn must be known.');
        }
        previous = _LinkState.closed;
        awaitingRelease = true;
        _requests.clear();
        _completions.clear();
        continue;
      }
      if (awaitingRelease) {
        _checkRelease();
        awaitingRelease = false;
        continue;
      }

      final request = _known(link.lm.openReq);
      final ack = _known(link.lm.openAck);
      final askClose = _known(link.lm.askClose);
      if (request == null || ack == null) {
        continue;
      }
      final state = switch ((request.toBool(), ack.toBool())) {
        (false, false) => _LinkState.closed,
        (true, false) => _LinkState.opening,
        (true, true) => _LinkState.open,
        (false, true) => _LinkState.closing,
      };
      final next =
          _LinkState.values[(previous.index + 1) % _LinkState.values.length];
      if (state != previous && state != next) {
        _report('Illegal LTI link transition '
            '${previous.name} -> ${state.name}.');
      }
      if (askClose == LogicValue.one && ack == LogicValue.zero) {
        _report('LMASKCLOSE requires LMOPENACK.');
      }
      if (previous == _LinkState.open &&
          request == LogicValue.zero &&
          (_requests.isNotEmpty || _completions.isNotEmpty)) {
        _report('LMOPENREQ dropped with outstanding LTI transactions.');
      }
      if (state == _LinkState.closed) {
        _requests.clear();
        _completions.clear();
      }
      previous = state;
      final transfers = <LtiTransportInterface, int>{
        for (final probe in _creditChecks)
          if (_sampleChannel(probe, state) case final vc?) probe.channel: vc,
      };

      // LC cannot use a response from this edge. LR can use a new LA,
      // provided there is no older matching request.
      if (transfers.containsKey(link.lc)) {
        final tag = _known(link.lc.ctag)?.toBigInt();
        if (tag != null && !_consume(_completions, tag)) {
          _report('LC tag $tag has no earlier outstanding LR response.');
        }
      }
      final responseVc = transfers[link.lr];
      final responseId = responseVc == null ? null : _id(link.lr.id);
      final matchesOlder = _requests.containsKey((responseVc, responseId));
      if (matchesOlder && responseVc != null && responseId != null) {
        _sampleResponse(responseVc, responseId);
      }
      if (transfers[link.la] case final vc?) {
        _sampleRequest(vc);
      }
      if (!matchesOlder && responseVc != null && responseId != null) {
        _sampleResponse(responseVc, responseId);
      }
      if (link.lt case final lt? when transfers.containsKey(lt)) {
        _known(lt.ctag);
      }
    }
  }

  void _checkRelease() {
    for (final pin in [
      link.lm.openReq,
      link.lm.openAck,
      link.lm.askClose,
      for (final probe in _creditChecks) ...[
        probe.channel.valid,
        probe.checker.creditReturn,
      ],
    ]) {
      if (pin.previousValue?.or() != LogicValue.zero) {
        _report('${pin.name} must be low at reset release.');
      }
    }
  }

  int? _sampleChannel(_CreditProbe probe, _LinkState state) {
    final channel = probe.channel;
    final prefix = channel.prefix;
    final valid = _known(channel.valid);
    final returned = _known(probe.checker.creditReturn);
    final open = state == _LinkState.open;
    final acceptingCredits = open ||
        (state == _LinkState.closing &&
            (channel == link.la || channel == link.lc));
    if (!acceptingCredits && returned?.or() == LogicValue.one) {
      _report('${prefix}CREDIT is not allowed in ${state.name}.');
    }
    if (valid != LogicValue.one) {
      return null;
    }
    if (!(open || (state == _LinkState.closing && channel == link.lt))) {
      _report('${prefix}VALID is not allowed in ${state.name}.');
      return null;
    }
    final vcPin = channel.vc;
    final vc = vcPin == null ? 0 : _known(vcPin)?.toInt();
    if (vc == null) {
      return null;
    }
    if (vc >= channel.vcCount) {
      _report('$prefix VC $vc is not configured.');
      return null;
    }
    if (returned?[vc] == LogicValue.one &&
        probe.startingCredits[vc] == LtiTransportInterface.maxCreditsPerVc) {
      _report('$prefix VC $vc cannot return a credit on the edge that '
          'consumes it from a full pool.');
    }
    return vc;
  }

  void _sampleRequest(int vc) {
    final la = link.la;
    final id = _id(la.id);
    if (id == null) {
      return;
    }
    final group = _known(la.ogv) == LogicValue.one ? _id(la.og) : null;
    final sameId = _requests.putIfAbsent((vc, id), Queue<BigInt?>.new);
    if (la.id != null &&
        sameId.isNotEmpty &&
        (group == null || sameId.any((pending) => pending != group))) {
      _report('LA ID $id on VC $vc reused without a matching order group.');
    }
    sameId.addLast(group);
  }

  void _sampleResponse(int vc, BigInt id) {
    final lr = link.lr;
    final tag = _known(lr.ctag)?.toBigInt();
    final response = _known(lr.resp!)?.toInt();
    if (response != null &&
        !LtiRespField.values.any((code) => code.value == response)) {
      _report('LRRESP $response is reserved.');
    }
    final key = (vc, id);
    final requests = _requests[key];
    if (requests == null) {
      _report('LR ID $id on VC $vc has no matching LA request.');
      return;
    }
    requests.removeFirst();
    if (requests.isEmpty) {
      _requests.remove(key);
    }
    if (tag != null) {
      _completions.update(tag, (count) => count + 1, ifAbsent: () => 1);
    }
  }

  bool _consume(Map<BigInt, int> pending, BigInt key) {
    final count = pending[key];
    if (count == null) {
      return false;
    }
    if (count == 1) {
      pending.remove(key);
    } else {
      pending[key] = count - 1;
    }
    return true;
  }

  BigInt? _id(Logic? pin) =>
      pin == null ? BigInt.zero : _known(pin)?.toBigInt();

  LogicValue? _known(Logic pin) {
    final value = pin.previousValue;
    if (value == null || !value.isValid) {
      _report('${pin.name} must be known.');
      return null;
    }
    return value;
  }

  void _report(String message) => _record('Cycle $_cycle: $message');

  void _record(String violation) {
    _violations.add(violation);
    if (reportViolations) {
      logger.severe(violation);
    }
  }
}
