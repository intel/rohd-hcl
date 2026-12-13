// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// axi4_compliance_test.dart
// Exercises legal and malformed AXI4 and AXI4-Lite pin traces.
//
// 2026 December 4
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_vf/rohd_vf.dart';
import 'package:test/test.dart';

class _Trace extends Test {
  final sys = Axi4SystemInterface();
  final Axi4BaseCluster bus;
  late final Axi4ReadComplianceChecker reads;
  late final Axi4WriteComplianceChecker writes;
  late final Future<void> Function() scenario;

  Axi4BaseArChannelInterface get ar => bus.read.arIntf;
  Axi4BaseRChannelInterface get r => bus.read.rIntf;
  Axi4BaseAwChannelInterface get aw => bus.write.awIntf;
  Axi4BaseWChannelInterface get w => bus.write.wIntf;
  Axi4BaseBChannelInterface get b => bus.write.bIntf;
  List<Axi4ChannelInterface> get _channels => [ar, r, aw, w, b];

  _Trace(this.bus) : super('axi4Trace', randomSeed: 123) {
    sys.clk <= SimpleClockGenerator(10).clk;
    sys.resetN.put(0);
    for (final channel in _channels) {
      for (final pin in channel.ports.values) {
        pin.put(0);
      }
      channel.ready.put(1);
    }
    reads = Axi4ReadComplianceChecker(
      sys,
      ar,
      r,
      parent: this,
      reportViolations: false,
    );
    writes = Axi4WriteComplianceChecker(
      sys,
      aw,
      w,
      b,
      parent: this,
      reportViolations: false,
    );
  }

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));
    final objection = phase.raiseObjection('AXI4 trace');
    try {
      await sys.clk.waitCycles(2);
      await sys.clk.nextNegedge;
      sys.resetN.put(1);
      await sys.clk.nextPosedge;
      await sys.clk.nextNegedge;
      await scenario();
    } finally {
      for (final channel in _channels) {
        channel.valid.put(0);
      }
      objection.drop();
    }
  }

  Future<void> edge(Map<Logic, int> values) async {
    for (final channel in _channels) {
      if (!values.containsKey(channel.valid)) {
        channel.valid.put(0);
      }
    }
    for (final entry in values.entries) {
      entry.key.put(entry.value);
    }
    await sys.clk.nextPosedge;
    await sys.clk.nextNegedge;
  }

  Map<Logic, int> request(
    Axi4RequestChannelInterface channel, {
    int id = 0,
    int address = 0,
    int length = 1,
    int size = 3,
    Axi4BurstField burst = Axi4BurstField.incr,
    int ready = 1,
  }) =>
      {
        channel.valid: 1,
        channel.ready: ready,
        channel.addr: address,
        if (channel.id case final pin?) pin: id,
        if (channel.len case final pin?) pin: length - 1,
        if (channel.size case final pin?) pin: size,
        if (channel.burst case final pin?) pin: burst.value,
      };

  Map<Logic, int> readBeat({
    int id = 0,
    int last = 1,
    int ready = 1,
    Axi4RespField response = Axi4RespField.okay,
  }) =>
      {
        r.valid: 1,
        r.ready: ready,
        r.resp!: response.value,
        if (r.id case final pin?) pin: id,
        if (r.last case final pin?) pin: last,
      };

  Map<Logic, int> writeBeat({int last = 1, int strobes = 0xff}) => {
        w.valid: 1,
        w.strb: strobes,
        if (w.last case final pin?) pin: last,
      };

  Map<Logic, int> writeResponse({int id = 0, int ready = 1}) => {
        b.valid: 1,
        b.ready: ready,
        if (b.id case final pin?) pin: id,
      };
}

void main() {
  setUp(() => Simulator.setMaxSimTime(4000));
  tearDown(Test.reset);

  test(
    'stalled AR and R are each counted once, including error data',
    () async {
      final trace = _Trace(Axi4Cluster());
      trace.scenario = () async {
        for (final ready in [0, 0, 1]) {
          await trace.edge(
            trace.request(trace.ar, id: 2, length: 2, ready: ready),
          );
        }
        for (final ready in [0, 0, 1]) {
          await trace.edge(
            trace.readBeat(
              id: 2,
              last: 0,
              ready: ready,
              response: Axi4RespField.slvErr,
            ),
          );
        }
        await trace.edge(trace.readBeat(id: 2, response: Axi4RespField.decErr));
        expect(trace.reads.violations, isEmpty);
        await trace.edge(trace.readBeat(id: 2));
      };
      await trace.start();
      expect(trace.reads.violations, [
        contains('R ID 2 has no outstanding AR'),
      ]);
    },
  );

  test('allows W before AW but not B on the edge accepting final W', () async {
    final trace = _Trace(Axi4Cluster());
    trace.scenario = () async {
      await trace.edge(trace.writeBeat(last: 0));
      await trace.edge(trace.writeBeat());
      await trace.edge(trace.request(trace.aw, id: 1, length: 2));
      await trace.edge(trace.writeResponse(id: 1, ready: 0));
      await trace.edge(trace.writeResponse(id: 1));
      expect(trace.writes.violations, isEmpty);

      await trace.edge(trace.request(trace.aw, id: 3));
      await trace.edge({...trace.writeBeat(), trace.w.ready: 0});
      await trace.edge({
        ...trace.writeBeat(),
        trace.w.ready: 1,
        ...trace.writeResponse(id: 3, ready: 0),
      });
      await trace.edge(trace.writeResponse(id: 3));
      await trace.edge(trace.writeResponse(id: 3));
    };
    await trace.start();
    expect(trace.writes.violations, [
      contains('B ID 3 arrived before its final write data was accepted'),
      contains('B ID 3 has no outstanding AW'),
    ]);
  });

  test(
    'checks 4 KiB boundaries, wrap alignment, and actual write lanes',
    () async {
      final trace = _Trace(Axi4Cluster());
      trace.scenario = () async {
        await trace.edge(trace.request(trace.ar, address: 0xfff));
        await trace.edge(trace.readBeat());
        expect(trace.reads.violations, isEmpty);
        await trace.edge(
          trace.request(trace.ar, address: 0xfff, id: 1, length: 2),
        );
        await trace.edge(
          trace.request(
            trace.ar,
            id: 2,
            address: 3,
            size: 1,
            length: 2,
            burst: Axi4BurstField.wrap,
          ),
        );
        await trace.edge(
          trace.request(
            trace.ar,
            id: 3,
            length: 17,
            burst: Axi4BurstField.fixed,
          ),
        );
        await trace.edge(trace.writeBeat(last: 0, strobes: 0xc0));
        await trace.edge(
          trace.request(
            trace.aw,
            id: 4,
            address: 6,
            size: 1,
            length: 2,
            burst: Axi4BurstField.wrap,
          ),
        );
        expect(trace.writes.violations, isEmpty);
        await trace.edge(trace.writeBeat(last: 0, strobes: 3));
        await trace.edge(trace.writeResponse(id: 4));
        await trace.edge(trace.request(trace.aw, id: 5, size: 4));
      };
      await trace.start();
      expect(trace.reads.violations, [
        contains('AR burst crosses a 4096-byte boundary'),
        contains('ARADDR must be aligned to the 2-byte WRAP size'),
        contains('ARBURST FIXED permits at most 16 beats'),
      ]);
      expect(trace.writes.violations, [
        contains('W ID 4 has incorrect WLAST at beat 2 of 2'),
        contains('W ID 4 beat 2 has WSTRB 0x3 outside allowed byte lanes 0x30'),
        contains('B ID 4 arrived before its final write data was accepted'),
        contains('AWSIZE selects 16 bytes, exceeding 8 lanes'),
      ]);
    },
  );

  test(
    'checks R offers before acceptance and holds RUSER through it',
    () async {
      final trace = _Trace(Axi4Cluster());
      trace.scenario = () async {
        await trace.edge({
          ...trace.request(trace.ar, id: 1),
          ...trace.readBeat(id: 1, ready: 0),
          trace.r.user!: 1,
        });
        await trace.edge({...trace.readBeat(id: 1), trace.r.user!: 2});
      };
      await trace.start();
      expect(trace.reads.violations, [
        contains('R ID 1 has no outstanding AR'),
        startsWith('rv.payload_stable_while_stalled at R '),
      ]);
    },
  );

  test('reset clears outstanding requests and requires VALID low', () async {
    final trace = _Trace(Axi4Cluster());
    trace.scenario = () async {
      await trace.edge(trace.request(trace.ar, id: 4));
      await trace.edge({
        trace.sys.resetN: 0,
        ...trace.request(trace.ar, id: 5, ready: 0),
      });
      await trace.edge({
        trace.sys.resetN: 1,
        ...trace.readBeat(id: 4),
      });
      await trace.edge(trace.readBeat(id: 4));
    };
    await trace.start();
    expect(trace.reads.violations, [
      contains('ARVALID must be low through reset release'),
      contains('RVALID must be low through reset release'),
      contains('R ID 4 has no outstanding AR'),
    ]);
  });

  test(
    'AXI4-Lite tracks implicit single-beat requests with absent LAST',
    () async {
      final trace = _Trace(Axi4LiteCluster(useLast: false));
      trace.scenario = () async {
        await trace.edge(trace.writeBeat(strobes: 2));
        await trace.edge(trace.request(trace.aw));
        await trace.edge(trace.writeResponse());
        await trace.edge(trace.request(trace.ar));
        await trace.edge(trace.readBeat(response: Axi4RespField.exOkay));
        await trace.edge(trace.request(trace.ar));
        await trace.edge(trace.readBeat());
      };
      await trace.start();
      expect(trace.writes.violations, isEmpty);
      expect(trace.reads.violations, [
        contains('RRESP EXOKAY requires an exclusive request'),
      ]);
    },
  );
}
