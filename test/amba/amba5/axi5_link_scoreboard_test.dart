// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// axi5_link_scoreboard_test.dart
// Checks compatibility and loss, mutation, and ordering across AXI5 links.
//
// 2026 December 4
// Author: Desmond A. Kirkpatrick and Copilot

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_vf/rohd_vf.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Test.reset);

  test('compatible endpoints can use distinct pin bundles', () {
    final manager = _Endpoint(credited: true);
    final subordinate = _Endpoint(credited: true);
    expect(_checkEndpoints(manager, subordinate), isEmpty);

    final liteRead = Axi5ReadCluster(
      ar: Axi5LiteArChannelInterface(config: Axi5LiteArChannelConfig()),
      r: Axi5LiteRChannelInterface(
        config: Axi5LiteRChannelConfig(respWidth: 2),
      ),
    );
    expect(
        checkAxi5EndpointCompatibility(
          managerSys: Axi5SystemInterface(),
          subordinateSys: Axi5SystemInterface(),
          managerRead: liteRead,
          subordinateRead: liteRead.clone(),
          profile: Axi5PinProfile.axi5Lite,
        ),
        isEmpty);
  });

  test('rejects individually valid but incompatible shapes', () {
    final manager = _Endpoint(credited: true);
    final subordinate = _Endpoint(
        credited: true, planes: 3, dataWidth: 64, writeStrobes: false);
    expect(
        _checkEndpoints(manager, subordinate),
        unorderedEquals([
          contains('ARCRDT differs across endpoints'),
          contains('ARRP differs across endpoints'),
          contains('RDATA differs across endpoints'),
          contains('AWCRDT differs across endpoints'),
          contains('AWRP differs across endpoints'),
          contains('WCRDT differs across endpoints'),
          contains('WRP differs across endpoints'),
          contains('WDATA differs across endpoints'),
          contains('WSTRB differs across endpoints'),
        ]));

    final ready = _Endpoint();
    expect(_checkEndpoints(manager, ready),
        contains(contains('ARREADY differs across endpoints')));
    expect(
        checkAxi5EndpointCompatibility(
          managerSys: Axi5SystemInterface(),
          subordinateSys: Axi5SystemInterface(),
          managerRead: manager.read,
          managerWrite: manager.write,
          subordinateWrite: manager.write.clone(),
        ),
        ['Read channels must be present on both endpoints.']);
  });

  test('compares both directions across stalls and different-ID reordering',
      () async {
    final test = _LinkTest();
    final mgr = test.manager;
    final sub = test.subordinate;
    final data = (BigInt.one << 1023) | BigInt.from(0x35);
    final strobes = (BigInt.one << 127) | BigInt.one;
    test.scenario = () async {
      await test.edge({...mgr.ar(1), ...mgr.aw(2)});
      await test.edge({
        ...sub.ar(1),
        ...mgr.ar(3, address: 0x80),
        ...sub.aw(2),
        sub.write.aw.ready!: 0,
        ...mgr.w(data, strobes),
      });
      await test.edge({
        ...sub.aw(2),
        sub.write.aw.ready!: 1,
        ...sub.ar(3, address: 0x80),
      });
      await test.edge(sub.w(data, strobes));
      await test.edge({...sub.r(1, data), ...sub.b(2)});
      await test.edge({...sub.r(3, BigInt.two), ...mgr.b(2)});
      await test.edge(mgr.r(3, BigInt.two));
      await test.edge(mgr.r(1, data));

      expect(test.scoreboard.failures, isEmpty);
      expect(test.scoreboard.verifyComplete(), isEmpty);
    };
    await _run(test);
  });

  test('keeps plane order independent and ignores which credit pool was used',
      () async {
    final test = _LinkTest(credited: true);
    final mgr = test.manager;
    final sub = test.subordinate;
    test.scenario = () async {
      await test.edge({
        for (final side in [mgr, sub])
          for (final channel in <Axi5TransportInterface>[
            side.write.aw,
            side.write.w
          ]) ...{
            channel.crdt!: 3,
            if (channel.crdtSh case final shared?) shared: 1,
          },
      });
      await test.edge({
        ...mgr.aw(1),
        ...mgr.w(BigInt.one, BigInt.one),
      });
      await test.edge({
        ...mgr.aw(2, plane: 1),
        ...mgr.w(BigInt.two, BigInt.one, plane: 1),
      });
      await test.edge({
        ...sub.aw(2, plane: 1),
        ...sub.w(BigInt.two, BigInt.one, plane: 1),
        sub.write.w.sharedCrd!: 1,
      });
      await test.edge({
        ...sub.aw(1),
        ...sub.w(BigInt.one, BigInt.one),
        sub.write.w.sharedCrd!: 0,
      });

      expect(test.scoreboard.failures, isEmpty);
      expect(test.scoreboard.verifyComplete(), isEmpty);
    };
    await _run(test);
  });

  test('reports wide corruption, same-ID reordering, duplicates, and drops',
      () async {
    final test = _LinkTest();
    final mgr = test.manager;
    final sub = test.subordinate;
    final strobe = (BigInt.one << 127) | BigInt.one;
    final corruptedStrobe = strobe ^ (BigInt.one << 96);
    test.scenario = () async {
      await test.edge({...mgr.w(BigInt.zero, strobe), ...sub.r(1, BigInt.one)});
      await test.edge({
        ...sub.w(BigInt.zero, corruptedStrobe),
        ...sub.r(1, BigInt.two),
      });
      await test.edge({...mgr.r(1, BigInt.two), ...mgr.ar(2)});
      await test.edge(mgr.r(1, BigInt.one));
      await test.edge(mgr.r(1, BigInt.one));
      final unknown = LogicValue.ofString("${'0' * 1023}x");
      final highImpedance = LogicValue.ofString("${'0' * 1023}z");
      await test.edge(sub.r(3, unknown));
      await test.edge(mgr.r(3, highImpedance));

      final failures = test.scoreboard.failures;
      expect(failures.map((failure) => failure.id), [
        'scoreboard.mismatch',
        'scoreboard.order',
        'scoreboard.unexpected',
        'scoreboard.mismatch',
      ]);
      expect(failures.first.expected!['WSTRB']!.toBigInt(), strobe);
      expect(failures.first.actual!['WSTRB']!.toBigInt(), corruptedStrobe);
      expect(failures.last.expected!['RDATA'], unknown);
      expect(failures.last.actual!['RDATA'], highImpedance);
      final missing = test.scoreboard.verifyComplete().single;
      expect(missing.id, 'scoreboard.missing');
      expect(missing.endpoint, 'AR at subordinate');

      await test.edge({test.sys.resetN: 0});
      await test.edge({test.sys.resetN: 1});
      expect(test.scoreboard.verifyComplete(), isEmpty);
      expect(test.scoreboard.failures, hasLength(4));
    };
    await _run(test);
  });
}

Future<void> _run(_LinkTest test) async {
  Simulator.setMaxSimTime(1000);
  await test.start();
}

List<String> _checkEndpoints(_Endpoint manager, _Endpoint subordinate) =>
    checkAxi5EndpointCompatibility(
      managerSys: Axi5SystemInterface(),
      subordinateSys: Axi5SystemInterface(),
      managerRead: manager.read,
      subordinateRead: subordinate.read,
      managerWrite: manager.write,
      subordinateWrite: subordinate.write,
    );

class _LinkTest extends Test {
  final sys = Axi5SystemInterface();
  final _Endpoint manager;
  final _Endpoint subordinate;
  late final Axi5LinkScoreboard scoreboard;
  late final Future<void> Function() scenario;

  _LinkTest({bool credited = false})
      : manager = _Endpoint(credited: credited),
        subordinate = _Endpoint(credited: credited),
        super('axi5Link', randomSeed: 1) {
    sys.clk <= SimpleClockGenerator(10).clk;
    sys.resetN.put(0);
    scoreboard = Axi5LinkScoreboard(
      sys: sys,
      parent: this,
      managerRead: manager.read,
      subordinateRead: subordinate.read,
      managerWrite: manager.write,
      subordinateWrite: subordinate.write,
      reportViolations: false,
    );
  }

  Future<void> edge(Map<Logic, Object> pins) async {
    for (final side in [manager, subordinate]) {
      for (final channel in side.channels) {
        channel.valid.put(0);
        channel.crdt?.put(0);
        channel.crdtSh?.put(0);
      }
    }
    for (final entry in pins.entries) {
      entry.key.put(entry.value);
    }
    await sys.clk.nextPosedge;
    await sys.clk.nextNegedge;
  }

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));
    final objection = phase.raiseObjection('transparent AXI5 path');
    await sys.clk.nextPosedge;
    await sys.clk.nextNegedge;
    await edge({sys.resetN: 1});
    await scenario();
    objection.drop();
  }
}

class _Endpoint {
  late final Axi5ReadCluster read;
  late final Axi5WriteCluster write;

  _Endpoint({
    bool credited = false,
    int planes = 2,
    int dataWidth = 1024,
    bool writeStrobes = true,
  }) {
    read = Axi5ReadCluster(
      ar: Axi5ArChannelInterface(
          config: Axi5ArChannelConfig(),
          idMixInEnable: true,
          useCrediting: credited,
          numRp: credited ? planes : 0),
      r: Axi5RChannelInterface(
          config: Axi5RChannelConfig(dataWidth: dataWidth, respWidth: 2),
          idMixInEnable: true,
          useCrediting: credited),
    );
    write = Axi5WriteCluster(
      aw: Axi5AwChannelInterface(
          config: Axi5AwChannelConfig(),
          idMixInEnable: true,
          useCrediting: credited,
          numRp: credited ? planes : 0),
      w: Axi5WChannelInterface(
          config: Axi5WChannelConfig(
            dataWidth: dataWidth,
            strbWidth: writeStrobes ? dataWidth ~/ 8 : 0,
          ),
          useCrediting: credited,
          sharedCredits: credited,
          numRp: credited ? planes : 0),
      b: Axi5BChannelInterface(
          config: Axi5BChannelConfig(respWidth: 2),
          idMixInEnable: true,
          useCrediting: credited),
    );
    for (final channel in channels) {
      for (final pin in channel.ports.values) {
        pin.put(0);
      }
      channel.ready?.put(1);
      channel.pending?.put(1);
    }
  }

  List<Axi5TransportInterface> get channels =>
      [read.ar, read.r, write.aw, write.w, write.b];

  Map<Logic, Object> ar(int id, {int address = 0}) => {
        read.ar.valid: 1,
        read.ar.id!: id,
        read.ar.addr: address,
        read.ar.size!: Axi5SizeField.fromSize(read.r.dataWidth).value,
        read.ar.burst!: Axi5BurstField.incr.value,
      };

  Map<Logic, Object> aw(int id, {int plane = 0}) => {
        write.aw.valid: 1,
        write.aw.id!: id,
        write.aw.size!: Axi5SizeField.fromSize(write.w.dataWidth).value,
        write.aw.burst!: Axi5BurstField.incr.value,
        if (write.aw.rp case final rp?) rp: plane,
      };

  Map<Logic, Object> w(BigInt data, BigInt strb, {int plane = 0}) => {
        write.w.valid: 1,
        write.w.data: data,
        write.w.strb!: strb,
        write.w.last!: 1,
        if (write.w.rp case final rp?) rp: plane,
      };

  Map<Logic, Object> r(int id, Object data) =>
      {read.r.valid: 1, read.r.id!: id, read.r.last!: 1, read.r.data: data};

  Map<Logic, Object> b(int id) => {write.b.valid: 1, write.b.id!: id};
}
