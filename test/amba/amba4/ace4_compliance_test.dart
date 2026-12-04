// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ace4_compliance_test.dart
// Exercises ACE4 snoop data and acknowledgement dependencies.
//
// 2026 December 4
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_vf/rohd_vf.dart';
import 'package:test/test.dart';

class _SnoopTrace extends Test {
  final sys = Axi4SystemInterface();
  final ace = Ace4Cluster(legacyMode: false);
  late final Ace4ComplianceChecker checker;
  late final Future<void> Function() scenario;

  Ace4AcChannelInterface get ac => ace.snoop.acIntf;
  Ace4CrChannelInterface get cr => ace.snoop.crIntf;
  Ace4CdChannelInterface get cd => ace.snoop.cdIntf;
  Axi4BaseRChannelInterface get r => ace.read.rIntf;
  Axi4BaseBChannelInterface get b => ace.write.bIntf;

  _SnoopTrace() : super('aceTrace', randomSeed: 123) {
    sys.clk <= SimpleClockGenerator(10).clk;
    sys.resetN.put(0);
    for (final pin in [ace.rack!, ace.wack!]) {
      pin.put(0);
    }
    for (final channel in <Axi4ChannelInterface>[
      ace.read.arIntf,
      ace.write.awIntf,
      ace.write.wIntf,
      ac,
      cr,
      cd,
      r,
      b,
    ]) {
      for (final pin in channel.ports.values) {
        pin.put(0);
      }
      channel.ready.put(1);
    }
    checker = Ace4ComplianceChecker(
      sys,
      ace,
      parent: this,
      cacheLineBytes: 16,
      requireDrained: true,
      reportViolations: false,
    );
  }

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));
    final objection = phase.raiseObjection('snoop trace');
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
    for (final pin in [
      ac.valid,
      cr.valid,
      cd.valid,
      r.valid,
      b.valid,
      ace.rack!,
      ace.wack!,
    ]) {
      if (!values.containsKey(pin)) {
        pin.put(0);
      }
    }
    for (final entry in values.entries) {
      entry.key.put(entry.value);
    }
    await sys.clk.nextPosedge;
    await sys.clk.nextNegedge;
  }

  Map<Logic, int> snoop({int address = 0, int opcode = 1}) =>
      {ac.valid: 1, ac.addr: address, ac.snoop!: opcode};

  Map<Logic, int> data({int last = 0, int ready = 1}) =>
      {cd.valid: 1, cd.last!: last, cd.ready: ready};

  Map<Logic, int> response(int flags, {int ready = 1}) =>
      {cr.valid: 1, cr.resp!: flags, cr.ready: ready};
}

void main() {
  setUp(() => Simulator.setMaxSimTime(4000));
  tearDown(Test.reset);

  test('matches a stalled early CD burst to the later data-bearing CR',
      () async {
    final trace = _SnoopTrace();
    trace.scenario = () async {
      await trace.edge(trace.snoop());
      await trace.edge(trace.snoop(address: 0x10));
      await trace.edge(trace.data(ready: 0));
      await trace.edge(trace.data());
      await trace.edge({...trace.data(last: 1), ...trace.response(0)});
      await trace.edge(trace.response(1));
      await trace.edge({trace.r.valid: 1, trace.r.last!: 1, trace.b.valid: 1});
      await trace.edge({trace.ace.rack!: 1, trace.ace.wack!: 1});
    };
    await trace.start();
    expect(trace.checker.violations, isEmpty);
  });

  test('requires an earlier AC and a legal full-line CD response', () async {
    final trace = _SnoopTrace();
    trace.scenario = () async {
      await trace.edge({
        ...trace.snoop(opcode: 7),
        ...trace.response(8, ready: 0),
        ...trace.data(last: 1, ready: 0),
      });
      await trace.edge({...trace.response(8), ...trace.data(last: 1)});
      await trace.edge(trace.snoop(address: 0x10));
      await trace.edge(trace.response(1));
      await trace.edge(trace.data(last: 1));
      await trace.edge(trace.snoop(opcode: 14));
      await trace.edge(trace.response(2));
    };
    await trace.start();
    expect(trace.checker.violations, [
      contains('CR response has no accepted snoop'),
      contains('CD data has no earlier snoop'),
      contains('CRRESP IsShared is illegal'),
      contains('CD data has no earlier snoop'),
      contains('CDLAST is incorrect at beat 1 of 2'),
      contains('Illegal CRRESP flags for DVM snoop 14'),
    ]);
  });

  test('reset discards old snoops and end check detects missing CD and ACK',
      () async {
    final trace = _SnoopTrace();
    trace.scenario = () async {
      await trace.edge(trace.snoop());
      await trace.edge(trace.response(1));
      await trace.edge(trace.data());
      await trace.edge({trace.sys.resetN: 0});
      await trace.edge({trace.sys.resetN: 1});
      await trace.edge(trace.snoop());
      await trace.edge({...trace.response(1), trace.b.valid: 1});
    };
    await trace.start();
    expect(trace.checker.violations, [
      allOf(contains('Undrained ACE traffic'), contains('1 awaiting CD'),
          contains('partial CD false'), contains('WACK 1')),
    ]);
  });

  test('orders same-line AXI responses and snoops through CR, RACK and WACK',
      () async {
    final trace = _SnoopTrace();
    final ar = trace.ace.read.arIntf;
    final aw = trace.ace.write.awIntf;
    final w = trace.ace.write.wIntf;
    trace.scenario = () async {
      await trace.edge({
        ar.valid: 1,
        ar.addr: 8,
        ar.len!: 1,
        ar.size!: 3,
        ar.burst!: Axi4BurstField.wrap.value,
        ar.port('ARDOMAIN'): 1,
        ar.port('ARSNOOP'): 1,
      });
      await trace.edge(trace.snoop());
      await trace.edge({...trace.response(0), trace.r.valid: 1});
      expect(trace.checker.violations,
          [contains('R offered for a cache line before its CR')]);
      await trace.edge({trace.r.valid: 1, trace.r.last!: 1});
      // The same numerical address in the other security space is not
      // the same cache line.
      await trace.edge({...trace.snoop(), trace.ac.prot: 2});
      await trace.edge(trace.response(0));
      await trace.edge({...trace.snoop(), trace.ac.prot: 0});
      await trace.edge({...trace.response(0), trace.ace.rack!: 1});
      await trace.edge(trace.snoop());
      await trace.edge(trace.response(0));
      await trace.edge({
        aw.valid: 1,
        aw.addr: 0x40,
        aw.size!: 3,
        aw.burst!: Axi4BurstField.incr.value,
        aw.port('AWDOMAIN'): 1,
      });
      await trace.edge({w.valid: 1, w.last!: 1, w.strb: 0xff});
      await trace.edge({trace.b.valid: 1, trace.b.ready: 0});
      await trace.edge({
        ...trace.snoop(address: 0x40),
        trace.b.valid: 1,
        trace.b.ready: 1,
      });
      await trace.edge({...trace.response(0), trace.ace.wack!: 1});
    };
    await trace.start();
    expect(trace.checker.violations, [
      contains('R offered for a cache line before its CR'),
      contains('AC offered for a cache line before its response ACK'),
      contains('AC offered for a cache line before its response ACK'),
    ]);
  });
}
