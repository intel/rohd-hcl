// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// lti_compliance_test.dart
// Exercises LTI link states, credit epochs, and transaction dependencies.
//
// 2026 December 4
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_vf/rohd_vf.dart';
import 'package:test/test.dart';

class _LtiTrace extends Test {
  final sys = Axi5SystemInterface();
  final link = LtiCluster(
    la: LtiLaChannelInterface(
      config: LtiLaChannelConfig(addrWidth: 32, idWidth: 4, ogWidth: 2),
      idMixInEnable: true,
      vcCount: 3,
    ),
    lr: LtiLrChannelInterface(
      config: LtiLrChannelConfig(addrWidth: 32, idWidth: 4),
      idMixInEnable: true,
      vcCount: 3,
    ),
    lc: LtiLcChannelInterface(config: LtiLcChannelConfig(tagWidth: 1)),
    lt: LtiLtChannelInterface(config: LtiLtChannelConfig(tagWidth: 1)),
    lm: LtiManagementInterface(),
  );
  late final LtiComplianceChecker checker;
  late final Future<void> Function() scenario;

  LtiLaChannelInterface get la => link.la;
  LtiLrChannelInterface get lr => link.lr;
  LtiLcChannelInterface get lc => link.lc;
  LtiLtChannelInterface get lt => link.lt!;
  LtiManagementInterface get lm => link.lm;
  List<LtiTransportInterface> get _channels => [la, lr, lc, lt];

  _LtiTrace() : super('ltiTrace', randomSeed: 123) {
    sys.clk <= SimpleClockGenerator(10).clk;
    sys.resetN.put(0);
    for (final pin in [
      ...lm.ports.values,
      for (final channel in _channels) ...channel.ports.values,
    ]) {
      pin.put(0);
    }
    checker = LtiComplianceChecker(
        sys: sys, link: link, parent: this, reportViolations: false);
  }

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));
    final objection = phase.raiseObjection('LTI wire trace');
    try {
      await sys.clk.waitCycles(2);
      sys.resetN.inject(1);
      await sys.clk.nextNegedge;
      await edge({});
      await scenario();
      await edge({});
    } finally {
      objection.drop();
    }
  }

  Future<void> edge(Map<Logic, int> values) async {
    for (final channel in _channels) {
      channel.valid.put(values[channel.valid] ?? 0);
      channel.credit!.put(values[channel.credit] ?? 0);
    }
    for (final entry in values.entries) {
      entry.key.put(entry.value);
    }
    await sys.clk.nextPosedge;
    await sys.clk.nextNegedge;
  }

  Future<void> open() async {
    await edge({lm.openReq: 1});
    await edge({lm.openAck: 1});
  }

  Future<void> provision() async {
    for (var i = 0; i < 3; i++) {
      await edge({la.credit!: 7, lr.credit!: 7, lc.credit!: 1, lt.credit!: 1});
    }
  }

  Map<Logic, int> request(int id, {int vc = 0, int? group}) => {
        la.valid: 1,
        la.id!: id,
        la.vc!: vc,
        la.ogv: group == null ? 0 : 1,
        la.og!: group ?? 0,
      };

  Map<Logic, int> response(int id, {int vc = 0, int tag = 0}) => {
        lr.valid: 1,
        lr.id!: id,
        lr.vc!: vc,
        lr.ctag: tag,
      };

  Map<Logic, int> completion(int tag) => {lc.valid: 1, lc.ctag: tag};
}

void main() {
  setUp(() => Simulator.setMaxSimTime(4000));
  tearDown(Test.reset);

  test('matches same-edge LR, group-ordered requests, and counted CTAGs',
      () async {
    final trace = _LtiTrace();
    trace.scenario = () async {
      await trace.open();
      await trace.provision();
      await trace.edge({...trace.request(1), ...trace.response(1)});
      await trace.edge(trace.request(1, vc: 2, group: 2));
      await trace.edge(trace.request(1, vc: 2, group: 2));
      await trace.edge(trace.response(1, vc: 2, tag: 1));
      await trace.edge(trace.response(1, vc: 2, tag: 1));
      await trace.edge(trace.request(2, vc: 1));
      await trace.edge({
        ...trace.response(2, vc: 1),
        ...trace.request(2, vc: 1),
      });
      await trace.edge(trace.response(2, vc: 1));
      await trace.edge({...trace.completion(1), trace.lc.credit!: 1});
      await trace.edge(trace.completion(0));
      await trace.edge({...trace.completion(0), trace.lc.credit!: 1});
      await trace.edge(trace.completion(1));
      await trace.edge(trace.completion(0));
      await trace.edge({trace.lm.openReq: 0, trace.lt.valid: 1});
      await trace.edge({trace.lm.openAck: 0});
    };
    await trace.start();
    expect(trace.checker.violations, isEmpty);
  });

  test('rejects invalid LTI states, response VC, and early completion',
      () async {
    final trace = _LtiTrace();
    trace.scenario = () async {
      await trace.edge({
        trace.lm.openReq: 1,
        trace.lm.askClose: 1,
        trace.la.credit!: 1,
      });
      await trace.edge({trace.lm.openAck: 1, trace.lm.askClose: 0});
      await trace.provision();
      await trace.edge(trace.request(2, vc: 3));
      await trace.edge(trace.request(2, vc: 1));
      await trace.edge(trace.request(2, vc: 1));
      await trace.edge(trace.response(2));
      await trace.edge({
        ...trace.response(2, vc: 1, tag: 1),
        ...trace.completion(1),
      });
      await trace.edge({trace.lm.openReq: 0, trace.lr.credit!: 1});
      await trace.edge({trace.lm.openAck: 0});
    };
    await trace.start();
    expect(trace.checker.violations, [
      contains('LMASKCLOSE requires LMOPENACK'),
      contains('LACREDIT is not allowed in opening'),
      contains('LA VC 3 is not configured'),
      contains('LA ID 2 on VC 1 reused without a matching order group'),
      contains('LR ID 2 on VC 0 has no matching LA request'),
      contains('LC tag 1 has no earlier outstanding LR response'),
      contains('LMOPENREQ dropped with outstanding LTI transactions'),
      contains('LRCREDIT is not allowed in closing'),
    ]);
  });

  test('resets credit epochs at close and enforces pre-edge capacity',
      () async {
    final trace = _LtiTrace();
    trace.scenario = () async {
      await trace.open();
      await trace.provision();
      await trace.edge({trace.lm.openReq: 0});
      await trace.edge({trace.lm.openAck: 0});
      await trace.open();
      await trace.edge({...trace.request(1), trace.la.credit!: 1});

      for (var i = 1; i < LtiTransportInterface.maxCreditsPerVc; i++) {
        await trace.edge({trace.la.credit!: 1});
      }
      await trace.edge({...trace.request(2), trace.la.credit!: 1});
      await trace.edge({trace.la.credit!: 1});
    };
    await trace.start();
    expect(trace.checker.violations, [
      startsWith('credit.no_credit at LA'),
      contains('LA VC 0 cannot return a credit on the edge'),
      startsWith('credit.overflow at LA'),
    ]);
  });

  test('rejects skipped management phases', () async {
    final trace = _LtiTrace();
    trace.scenario = () async {
      await trace.edge({trace.lm.openReq: 1, trace.lm.openAck: 1});
      await trace.edge({trace.lm.openReq: 0, trace.lm.openAck: 0});
      await trace.edge({trace.sys.resetN: 0, trace.lm.openReq: 1});
      await trace.edge({trace.sys.resetN: 1, trace.la.credit!: 1});
      await trace.edge({trace.lm.openReq: 0});
    };
    await trace.start();
    expect(trace.checker.violations, [
      contains('Illegal LTI link transition closed -> open'),
      contains('Illegal LTI link transition open -> closed'),
      contains('LMOPENREQ must be low at reset release'),
      contains('LACREDIT must be low at reset release'),
    ]);
  });
}
