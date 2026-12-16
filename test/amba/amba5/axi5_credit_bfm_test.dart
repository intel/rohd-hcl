// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// axi5_credit_bfm_test.dart
// Tests AXI5 credited bus functional models.
//
// 2026 November 26
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:logging/logging.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_vf/rohd_vf.dart';
import 'package:test/test.dart';

class _CreditTest extends Test {
  final sys = Axi5SystemInterface();
  late final Future<void> Function() scenario;

  _CreditTest()
      : super('axi5Credit', randomSeed: 123, printLevel: Level.SEVERE) {
    sys.clk <= SimpleClockGenerator(10).clk;
    sys.resetN.put(0);
  }

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));
    final objection = phase.raiseObjection('scenario');
    await sys.clk.waitCycles(2);
    await sys.clk.nextNegedge;
    sys.resetN.inject(1);
    await sys.clk.nextPosedge;
    await scenario();
    await sys.clk.waitCycles(2);
    objection.drop();
  }
}

Future<void> _run(_CreditTest test) async {
  Simulator.setMaxSimTime(4000);
  await test.start();
}

Future<void> _driveEdge(_CreditTest test, Map<Logic, int> signals) async {
  await test.sys.clk.nextNegedge;
  for (final entry in signals.entries) {
    entry.key.put(entry.value);
  }
  await test.sys.clk.nextPosedge;
}

Future<bool> _grant(
  _CreditTest test,
  Axi5TransportInterface channel, {
  int dedicated = 0,
  bool shared = false,
}) async {
  await test.sys.clk.nextNegedge;
  channel.crdt!.inject(dedicated);
  channel.crdtSh?.inject(shared);
  await test.sys.clk.nextPosedge;
  final transferred = channel.valid.previousValue == LogicValue.one;
  await test.sys.clk.nextNegedge;
  channel.crdt!.inject(0);
  channel.crdtSh?.inject(0);
  return transferred;
}

Axi5ArChannelPacket _read(int address, {int plane = 0, bool? sharedCredit}) =>
    Axi5ArChannelPacket(
      request: Axi5RequestSignalsStruct(addr: address),
      prot: Axi5ProtSignalsStruct(),
      memAttr: Axi5MemoryAttributeSignalsStruct(),
      credit: Axi5CreditSelection(
        resourcePlane: plane,
        sharedCredit: sharedCredit,
      ),
    );

class _TransactionBus {
  final Axi5SystemInterface sys;
  final bool credited;
  late final ar = Axi5ArChannelInterface(
    config: Axi5ArChannelConfig(useIdUnq: true),
    atomicMixInEnable: true,
    idMixInEnable: true,
    useCrediting: credited,
    numRp: _planes,
  );
  late final aw = Axi5AwChannelInterface(
    config: Axi5AwChannelConfig(useIdUnq: true, atOpWidth: 6),
    atomicMixInEnable: true,
    idMixInEnable: true,
    useCrediting: credited,
    numRp: _planes,
  );
  late final w = Axi5WChannelInterface(
    config: Axi5WChannelConfig(strbWidth: 8),
    useCrediting: credited,
    numRp: _planes,
  );
  late final r = Axi5RChannelInterface(
    config: Axi5RChannelConfig(useIdUnq: true),
    idMixInEnable: true,
    useCrediting: credited,
  );
  late final b = Axi5BChannelInterface(
    config: Axi5BChannelConfig(useIdUnq: true),
    idMixInEnable: true,
    useCrediting: credited,
  );

  _TransactionBus(this.sys, {this.credited = true}) {
    for (final channel in _channels) {
      channel.valid.put(0);
      channel.ready?.put(1);
      channel.pending?.put(1);
      channel.crdt?.put(0);
    }
    r.resp?.put(Axi5RespField.okay.value);
    b.resp?.put(Axi5RespField.okay.value);
  }

  int get _planes => credited ? 2 : 1;
  List<Axi5TransportInterface> get _channels => [ar, aw, w, r, b];

  Axi5TransactionChecker checker(
    Component parent, {
    int maxTransactionBytes = 4096,
    bool readInterleavingDisabled = false,
  }) =>
      Axi5TransactionChecker(
        sys: sys,
        parent: parent,
        read: Axi5ReadCluster(ar: ar, r: r),
        write: Axi5WriteCluster(aw: aw, w: w, b: b),
        maxTransactionBytes: maxTransactionBytes,
        readInterleavingDisabled: readInterleavingDisabled,
        reportViolations: false,
      );

  Future<void> edge(Map<Logic, int> signals) async {
    for (final entry in signals.entries) {
      entry.key.put(entry.value);
    }
    await sys.clk.nextPosedge;
    await sys.clk.nextNegedge;
    for (final channel in _channels) {
      channel.valid.put(0);
      channel.crdt?.put(0);
    }
  }

  Future<void> grantCredits() async {
    for (var cycle = 0; cycle < 5; cycle++) {
      await edge({for (final channel in _channels) channel.crdt!: -1});
    }
  }

  Map<Logic, int> readAddress(int id, {int plane = 0, int beats = 1}) => {
        ar.valid: 1,
        ar.id!: id,
        ar.idUnq!: 0,
        ar.addr: 0,
        ar.size!: Axi5SizeField.bit64.value,
        ar.burst!: Axi5BurstField.incr.value,
        ar.cache!: 0,
        ar.lock!: 0,
        ar.len!: beats - 1,
        if (ar.rp case final rp?) rp: plane,
      };

  Map<Logic, int> writeAddress(int id, {int plane = 0, int beats = 1}) => {
        aw.valid: 1,
        aw.id!: id,
        aw.idUnq!: 0,
        aw.addr: 0,
        aw.size!: Axi5SizeField.bit64.value,
        aw.burst!: Axi5BurstField.incr.value,
        aw.cache!: 0,
        aw.lock!: 0,
        aw.atOp!: 0,
        aw.len!: beats - 1,
        if (aw.rp case final rp?) rp: plane,
      };

  Map<Logic, int> writeBeat({
    int plane = 0,
    int last = 1,
    int strobes = 0xff,
  }) =>
      {
        w.valid: 1,
        w.last!: last,
        w.strb!: strobes,
        if (w.rp case final rp?) rp: plane,
      };

  Map<Logic, int> readBeat(int id, {int last = 1, int data = 0}) => {
        r.valid: 1,
        r.id!: id,
        r.idUnq!: 0,
        r.resp!: Axi5RespField.okay.value,
        r.last!: last,
        r.data: data,
      };

  Map<Logic, int> writeResponse(int id) => {
        b.valid: 1,
        b.id!: id,
        b.idUnq!: 0,
        b.resp!: Axi5RespField.okay.value,
      };
}

void main() {
  setUp(() {
    Logger.root.level = Level.WARNING;
  });
  tearDown(Test.reset);

  test(
    'checks reverse-channel sidebands through ready-mode acceptance',
    () async {
      final test = _CreditTest();
      final r = Axi5RChannelInterface(
        config: Axi5RChannelConfig(),
        userMixInEnable: true,
      );
      r.valid.put(0);
      r.ready!.put(0);
      final checker = Axi5ChannelChecker(
        sys: test.sys,
        channel: r,
        parent: test,
        reportViolations: false,
      );
      test.scenario = () async {
        await _driveEdge(test, {r.valid: 1, r.data: 0x12, r.user!: 1});
        await _driveEdge(test, {r.ready!: 1});
        await _driveEdge(test, {r.ready!: 0, r.data: 0x34});
        await _driveEdge(test, {r.ready!: 1, r.user!: 2});
        await _driveEdge(test, {r.ready!: 0});
        await _driveEdge(test, {r.valid: 0});
      };
      await _run(test);
      expect(checker.violations, [
        startsWith('rv.payload_stable_while_stalled at R '),
        startsWith('rv.valid_held_while_stalled at R '),
      ]);
    },
  );

  test(
    'reset clears a stalled offer and requires VALID low through release',
    () async {
      final test = _CreditTest();
      final ar = Axi5ArChannelInterface(config: Axi5ArChannelConfig());
      ar.valid.put(0);
      ar.ready!.put(0);
      final checker = Axi5ChannelChecker(
        sys: test.sys,
        channel: ar,
        parent: test,
        reportViolations: false,
      );
      test.scenario = () async {
        await _driveEdge(test, {ar.valid: 1, ar.addr: 0x100});
        await _driveEdge(test, {test.sys.resetN: 0, ar.valid: 0});
        await _driveEdge(test, {test.sys.resetN: 1});
        await _driveEdge(test, {ar.valid: 1, ar.addr: 0x200, ar.ready!: 1});
        await _driveEdge(test, {test.sys.resetN: 0, ar.ready!: 0});
        await _driveEdge(test, {test.sys.resetN: 1, ar.ready!: 1});
        await _driveEdge(test, {ar.valid: 0});
      };
      await _run(test);
      expect(checker.violations, [
        startsWith('axi5.valid_in_reset at AR '),
        startsWith('axi5.valid_in_reset at AR '),
      ]);
    },
  );

  test('ready driver holds VALID low through the reset-release edge', () async {
    final test = _CreditTest();
    final ar = Axi5ArChannelInterface(config: Axi5ArChannelConfig());
    ar.ready!.put(1);
    final sender = Axi5MainArChannelAgent(sys: test.sys, ar: ar, parent: test);
    final checker = Axi5ChannelChecker(
      sys: test.sys,
      channel: ar,
      parent: test,
      reportViolations: false,
    );
    test.scenario = () async {
      test.sys.resetN.put(0);
      final packet = _read(0x100);
      sender.sequencer.add(packet);
      await test.sys.clk.nextPosedge;
      test.sys.resetN.put(1);
      await test.sys.clk.nextPosedge;
      expect(ar.valid.previousValue, LogicValue.zero);
      await test.sys.clk.nextPosedge;
      expect(ar.valid.previousValue, LogicValue.one);
      await packet.completed;
    };
    await _run(test);
    expect(checker.violations, isEmpty);
  });

  test('legacy AXI5 toggles pause and resume utilization statistics', () async {
    final test = _CreditTest();
    final ar = Axi5ArChannelInterface(config: Axi5ArChannelConfig());
    final ac = Axi5AcChannelInterface();
    final cr = Axi5CrChannelInterface();
    ar.ready!.put(1);
    ac.ready!.put(1);
    cr.ready!.put(1);
    final arSender = Axi5MainArChannelAgent(
      sys: test.sys,
      ar: ar,
      parent: test,
    );
    final acSender = Axi5SubordinateAcChannelAgent(
      sys: test.sys,
      ac: ac,
      parent: test,
    );
    final crSender = Axi5MainCrChannelAgent(
      sys: test.sys,
      cr: cr,
      parent: test,
    );
    final toggles = [
      // Exercise compatibility on the shared channel driver.
      // ignore: deprecated_member_use_from_same_package
      arSender.driver.toggleLinkUtilization,
      // Exercise compatibility on the standalone AC driver.
      // ignore: deprecated_member_use_from_same_package
      acSender.driver.toggleLinkUtilization,
      // Exercise compatibility on the standalone CR driver.
      // ignore: deprecated_member_use_from_same_package
      crSender.driver.toggleLinkUtilization,
    ];

    List<num> utilization() => [
          arSender.driver.linkUtilization,
          acSender.driver.linkUtilization,
          crSender.driver.linkUtilization,
        ];

    Future<void> transfer() async {
      final read = _read(0x100);
      final snoop = Axi5AcChannelPacket(addr: 0x100, vmidExt: 0);
      arSender.sequencer.add(read);
      acSender.sequencer.add(snoop);
      await Future.wait([read.completed, snoop.completed]);
      final response = Axi5CrChannelPacket();
      crSender.sequencer.add(response);
      await response.completed;
    }

    test.scenario = () async {
      for (final toggle in toggles) {
        toggle(on: false);
      }
      await transfer();
      expect(utilization(), everyElement(isNaN));

      for (final toggle in toggles) {
        toggle();
      }
      await transfer();
      expect(utilization(), everyElement(1));
    };
    await _run(test);
  });

  test('checks PENDING, actual RP, and credited reset pins', () async {
    final test = _CreditTest();
    final ar = Axi5ArChannelInterface(
      config: Axi5ArChannelConfig(),
      useCrediting: true,
      numRp: 3,
      sharedCredits: true,
    );
    ar.valid.put(0);
    ar.pending!.put(1);
    ar.rp!.put(0);
    ar.sharedCrd!.put(0);
    ar.crdt!.put(0);
    ar.crdtSh!.put(0);
    final checker = Axi5ChannelChecker(
      sys: test.sys,
      channel: ar,
      parent: test,
      reportViolations: false,
    );
    test.scenario = () async {
      await _driveEdge(test, {ar.crdt!: 1, ar.crdtSh!: 1, ar.pending!: 0});
      await _driveEdge(test, {
        ar.valid: 1,
        ar.crdt!: 0,
        ar.crdtSh!: 0,
        ar.pending!: 1,
      });
      await _driveEdge(test, {ar.rp!: 3, ar.sharedCrd!: 1});
      await _driveEdge(test, {test.sys.resetN: 0, ar.crdtSh!: 1});
      await _driveEdge(test, {
        test.sys.resetN: 1,
        ar.valid: 0,
        ar.crdtSh!: 0,
        ar.crdt!: 1,
      });
      await _driveEdge(test, {ar.crdt!: 4});
      await _driveEdge(test, {
        ar.valid: 1,
        ar.rp!: 2,
        ar.sharedCrd!: 0,
        ar.crdt!: 0,
      });
      await _driveEdge(test, {ar.valid: 0});
    };
    await _run(test);
    expect(checker.violations, [
      startsWith('axi5.pending_before_valid at AR '),
      startsWith('axi5.resource_plane at AR '),
      startsWith('axi5.valid_in_reset at AR '),
      startsWith('axi5.credit_return_in_reset at AR '),
      startsWith('axi5.credit_return_in_reset at AR '),
    ]);
  });

  test(
    'credits for sends and returns must be available before the edge',
    () async {
      final test = _CreditTest();
      final r = Axi5RChannelInterface(
        config: Axi5RChannelConfig(),
        useCrediting: true,
      );
      r.valid.put(0);
      r.pending!.put(1);
      r.crdt!.put(0);
      final checker = Axi5ChannelChecker(
        sys: test.sys,
        channel: r,
        parent: test,
        reportViolations: false,
      );
      test.scenario = () async {
        await _driveEdge(test, {r.crdt!: 1});
        await _driveEdge(test, {test.sys.resetN: 0, r.crdt!: 0});
        await _driveEdge(test, {test.sys.resetN: 1});
        // The first grant cannot fund a send until the following edge.
        await _driveEdge(test, {r.valid: 1, r.crdt!: 1});
        await _driveEdge(test, {r.valid: 1, r.crdt!: 1});
        for (var i = 1; i < 15; i++) {
          await _driveEdge(test, {r.valid: 0});
        }
        await _driveEdge(test, {r.valid: 1});
        await _driveEdge(test, {r.valid: 0});
        await _driveEdge(test, {r.crdt!: 0});
      };
      await _run(test);
      expect(checker.violations, [
        startsWith('credit.no_credit at R '),
        startsWith('axi5.credit_return_before_available at R '),
        startsWith('credit.overflow at R '),
      ]);
    },
  );

  test('matches early and interleaved W data by resource plane', () async {
    final test = _CreditTest();
    final bus = _TransactionBus(test.sys);
    final checker = bus.checker(test);
    test.scenario = () async {
      await bus.grantCredits();
      await bus.edge(bus.writeBeat(plane: 1, last: 0));
      await bus.edge(bus.writeAddress(1, beats: 2));
      await bus.edge(bus.writeBeat(last: 0));
      await bus.edge(bus.writeAddress(2, plane: 1, beats: 2));
      await bus.edge(bus.writeBeat(plane: 1));
      await bus.edge({...bus.writeResponse(2), ...bus.writeBeat()});
      await bus.edge(bus.writeResponse(1));
      await bus.edge(bus.writeAddress(1, plane: 1));
      await bus.edge(bus.writeBeat(plane: 1));
      await bus.edge(bus.writeResponse(1));
      expect(checker.violations, isEmpty);
    };
    await _run(test);
  });

  test('ready-mode accounting ignores a stalled write response', () async {
    final test = _CreditTest();
    final bus = _TransactionBus(test.sys, credited: false);
    final checker = bus.checker(test);
    test.scenario = () async {
      await bus.edge(bus.writeBeat());
      await bus.edge(bus.writeAddress(1));
      await bus.edge({...bus.writeResponse(1), bus.b.ready!: 0});
      await bus.edge({...bus.writeResponse(1), bus.b.ready!: 1});
      expect(checker.violations, isEmpty);
    };
    await _run(test);
  });

  test(
    'responses require prior request and data acceptance even if stalled',
    () async {
      final test = _CreditTest();
      final bus = _TransactionBus(test.sys, credited: false);
      final checker = bus.checker(test);
      test.scenario = () async {
        await bus.edge({
          ...bus.readAddress(1),
          ...bus.readBeat(1),
          bus.r.ready!: 0,
        });
        expect(checker.violations, [contains('R ID 1 has no outstanding AR')]);
        await bus.edge({...bus.readBeat(1), bus.r.ready!: 1});
        await bus.edge(bus.writeAddress(2, beats: 2));
        await bus.edge(bus.writeBeat(last: 0));
        await bus.edge({
          ...bus.writeBeat(),
          ...bus.writeResponse(2),
          bus.b.ready!: 0,
        });
        await bus.edge({...bus.writeResponse(2), bus.b.ready!: 1});
      };
      await _run(test);
      expect(checker.violations, [
        contains('R ID 1 has no outstanding AR'),
        contains('B ID 2 arrived before its write data'),
      ]);
    },
  );

  test(
    'validates burst geometry, including the last byte in a 4 KiB page',
    () async {
      final test = _CreditTest();
      final bus = _TransactionBus(test.sys, credited: false);
      final checker = bus.checker(test);
      test.scenario = () async {
        await bus.edge({...bus.readAddress(1), bus.ar.addr: 0xfff});
        await bus.edge(bus.readBeat(1));
        await bus.edge({
          ...bus.readAddress(2, beats: 4),
          bus.ar.addr: 0xffc,
          bus.ar.size!: Axi5SizeField.bit32.value,
          bus.ar.burst!: Axi5BurstField.wrap.value,
        });
        expect(checker.violations, isEmpty);
        await bus.edge({...bus.readAddress(3, beats: 2), bus.ar.addr: 0xfff});
        await bus.edge({
          ...bus.writeAddress(4, beats: 17),
          bus.aw.burst!: Axi5BurstField.fixed.value,
        });
        await bus.edge({
          ...bus.readAddress(5, beats: 3),
          bus.ar.burst!: Axi5BurstField.wrap.value,
        });
        await bus.edge({
          ...bus.readAddress(6, beats: 4),
          bus.ar.addr: 0xffc,
          bus.ar.burst!: Axi5BurstField.wrap.value,
        });
        await bus.edge({...bus.readAddress(7), bus.ar.burst!: 3});
        await bus.edge({...bus.readAddress(8), bus.ar.cache!: 4});
        await bus.edge({
          ...bus.writeAddress(9),
          bus.aw.size!: Axi5SizeField.bit128.value,
          bus.aw.ready!: 0,
        });
      };
      await _run(test);
      expect(checker.violations, [
        contains('AR burst crosses a 4096-byte boundary'),
        contains(
          'AWBURST FIXED requires an ordinary access of at most 16 beats',
        ),
        contains('ARBURST WRAP requires 2, 4, 8, or 16 beats'),
        contains('ARADDR must be aligned to the 8-byte WRAP size'),
        contains('ARBURST has reserved encoding 3'),
        contains('ARCACHE has reserved encoding 4'),
        contains('AWSIZE selects 16 bytes, exceeding 8 lanes'),
      ]);
    },
  );

  test(
    'checks the declared transaction size and address boundary separately',
    () async {
      final test = _CreditTest();
      final bus = _TransactionBus(test.sys, credited: false);
      final checker = bus.checker(test, maxTransactionBytes: 64);
      test.scenario = () async {
        final fixed = Axi5BurstField.fixed.value;
        await bus.edge({...bus.readAddress(1, beats: 8), bus.ar.burst!: fixed});
        await bus.edge({...bus.readAddress(2, beats: 9), bus.ar.burst!: fixed});
        await bus.edge({...bus.readAddress(3, beats: 2), bus.ar.addr: 0x3c});
      };
      await _run(test);
      expect(checker.violations, [
        contains('AR burst size 72 exceeds 64 bytes'),
        contains('AR burst crosses a 64-byte boundary'),
      ]);
    },
  );

  test(
    'uses the matched plane and beat address for write strobe masks',
    () async {
      final test = _CreditTest();
      final bus = _TransactionBus(test.sys);
      final checker = bus.checker(test);
      test.scenario = () async {
        await bus.grantCredits();
        await bus.edge(bus.writeBeat(plane: 1, last: 0, strobes: 0x80));
        await bus.edge(bus.writeBeat(plane: 1, strobes: 0));
        await bus.edge({
          ...bus.writeAddress(1, plane: 1, beats: 2),
          bus.aw.addr: 7,
          bus.aw.size!: Axi5SizeField.bit32.value,
        });
        await bus.edge(bus.writeResponse(1));
        await bus.edge({
          ...bus.writeAddress(2, beats: 2),
          bus.aw.addr: 6,
          bus.aw.size!: Axi5SizeField.bit16.value,
          bus.aw.burst!: Axi5BurstField.wrap.value,
        });
        await bus.edge(bus.writeBeat(last: 0, strobes: 0xc0));
        await bus.edge(bus.writeBeat(strobes: 0x30));
        await bus.edge(bus.writeResponse(2));
        expect(checker.violations, isEmpty);
        await bus.edge({
          ...bus.writeAddress(3, plane: 1, beats: 2),
          bus.aw.addr: 3,
          bus.aw.size!: Axi5SizeField.bit16.value,
          bus.aw.burst!: Axi5BurstField.fixed.value,
        });
        await bus.edge(bus.writeBeat(plane: 1, last: 0, strobes: 8));
        await bus.edge(bus.writeBeat(plane: 1, strobes: 0x10));
        await bus.edge(bus.writeResponse(3));
        await bus.edge(bus.writeBeat(strobes: 0x03));
        await bus.edge({
          ...bus.writeAddress(4),
          bus.aw.addr: 2,
          bus.aw.size!: Axi5SizeField.bit16.value,
        });
        await bus.edge(bus.writeResponse(4));
      };
      await _run(test);
      expect(checker.violations, [
        contains(
          'W ID 3 on plane 1 beat 2 has WSTRB 0x10 '
          'outside allowed byte lanes 0x8',
        ),
        contains(
          'W ID 4 on plane 0 beat 1 has WSTRB 0x3 '
          'outside allowed byte lanes 0xc',
        ),
      ]);
    },
  );

  test('IDUNQ protects outstanding IDs and is echoed on responses', () async {
    final test = _CreditTest();
    final bus = _TransactionBus(test.sys, credited: false);
    final checker = bus.checker(test);
    test.scenario = () async {
      await bus.edge({...bus.readAddress(1, beats: 2), bus.ar.idUnq!: 1});
      await bus.edge({...bus.readAddress(1), bus.ar.ready!: 0});
      await bus.edge(bus.readBeat(1, last: 0));
      await bus.edge({...bus.readBeat(1), bus.r.idUnq!: 1});
      await bus.edge({...bus.readAddress(1), bus.ar.ready!: 1});
      await bus.edge(bus.readBeat(1));

      await bus.edge({...bus.writeAddress(2), ...bus.writeBeat()});
      await bus.edge({...bus.writeResponse(2), bus.b.ready!: 0});
      await bus.edge({
        ...bus.writeAddress(2),
        bus.aw.idUnq!: 1,
        bus.aw.ready!: 0,
        ...bus.writeResponse(2),
      });
      await bus.edge({...bus.writeResponse(2), bus.b.ready!: 1});
      await bus.edge({
        ...bus.writeAddress(2),
        bus.aw.idUnq!: 1,
        bus.aw.ready!: 1,
        ...bus.writeBeat(),
      });
      await bus.edge(bus.writeResponse(2));
    };
    await _run(test);
    expect(checker.violations, [
      contains('AR ID 1 overlaps an outstanding IDUNQ'),
      contains('R ID 1 has mismatched RIDUNQ'),
      contains('AW ID 2 overlaps an outstanding IDUNQ'),
      contains('B ID 2 has mismatched BIDUNQ'),
    ]);
  });

  test(
    'validates response codes and exclusive reads without truncating errors',
    () async {
      final test = _CreditTest();
      final bus = _TransactionBus(test.sys, credited: false);
      final checker = bus.checker(test);
      test.scenario = () async {
        await bus.edge(bus.readAddress(1, beats: 2));
        await bus.edge({
          ...bus.readBeat(1, last: 0),
          bus.r.resp!: Axi5RespField.decErr.value,
        });
        await bus.edge({
          ...bus.readBeat(1),
          bus.r.resp!: Axi5RespField.slvErr.value,
        });
        await bus.edge({...bus.readAddress(2, beats: 2), bus.ar.lock!: 1});
        await bus.edge({
          ...bus.readBeat(2, last: 0),
          bus.r.resp!: Axi5RespField.exOkay.value,
        });
        await bus.edge(bus.readBeat(2));
        await bus.edge({...bus.writeAddress(3), ...bus.writeBeat()});
        await bus.edge({...bus.writeResponse(3), bus.b.resp!: 6});
        await bus.edge({...bus.writeAddress(4), ...bus.writeBeat()});
        await bus.edge({
          ...bus.writeResponse(4),
          bus.b.resp!: Axi5RespField.exOkay.value,
        });
        await bus.edge({
          ...bus.readAddress(5),
          bus.ar.lock!: 1,
          bus.ar.addr: 4,
        });
      };
      await _run(test);
      expect(checker.violations, [
        contains('R ID 2 mixes EXOKAY with other read responses'),
        contains('BRESP 6 is not permitted for a baseline burst'),
        contains('BRESP EXOKAY requires an exclusive request'),
        contains('AR exclusive access requires an aligned power-of-two size'),
      ]);
    },
  );

  test(
    'reports unsupported or unknown fields without assuming defaults',
    () async {
      final test = _CreditTest();
      final bus = _TransactionBus(test.sys, credited: false);
      final checker = bus.checker(test);
      test.scenario = () async {
        await bus.edge({...bus.writeAddress(1), bus.aw.atOp!: 0x20});
        final unknownSize = bus.readAddress(2)..remove(bus.ar.size);
        bus.ar.size!.put(LogicValue.x, fill: true);
        await bus.edge(unknownSize);
        await bus.edge(bus.readBeat(2));
        await bus.edge(bus.readAddress(3));
        await bus.edge(bus.readBeat(3));
      };
      await _run(test);
      expect(checker.violations, [
        contains('AWATOP uses an unsupported AXI5 profile'),
        contains('${bus.ar.size!.name} must be known'),
      ]);
    },
  );

  test('enforces the optional no-interleaving read property', () async {
    final test = _CreditTest();
    final bus = _TransactionBus(test.sys);
    final checker = bus.checker(test, readInterleavingDisabled: true);
    test.scenario = () async {
      await bus.grantCredits();
      await bus.edge(bus.readAddress(1, beats: 2));
      await bus.edge(bus.readAddress(2, plane: 1));
      await bus.edge(bus.readBeat(1, last: 0));
      await bus.edge(bus.readBeat(2));
      await bus.edge(bus.readBeat(1));
      await bus.edge(bus.readAddress(3));
      await bus.edge(bus.readBeat(3));
    };
    await _run(test);
    expect(checker.violations, [
      contains('R ID 2 interleaves read data with ID 1'),
    ]);
  });

  test('interleaved R beats remain in their corresponding ID bursts', () async {
    final test = _CreditTest();
    final bus = _TransactionBus(test.sys);
    final checker = bus.checker(test);
    final monitor = Axi5RChannelMonitor(sys: test.sys, r: bus.r, parent: test);
    final responses = <Axi5RChannelPacket>[];
    monitor.stream.listen(responses.add);
    test.scenario = () async {
      await bus.grantCredits();
      await bus.edge(bus.readAddress(1, beats: 2));
      await bus.edge(bus.readAddress(2, plane: 1));
      await bus.edge(bus.readBeat(1, last: 0, data: 0x11));
      await bus.edge(bus.readBeat(2, data: 0x21));
      await bus.edge(bus.readBeat(1, data: 0x12));
      // The final R transfer frees ID 1 to use another plane.
      await bus.edge(bus.readAddress(1, plane: 1));
      await bus.edge(bus.readBeat(1, data: 0x13));
      expect(responses.map((response) => response.id!.id), [2, 1, 1]);
      expect(
        responses.map((response) => response.data.map((beat) => beat.data)),
        [
          [BigInt.from(0x21)],
          [BigInt.from(0x11), BigInt.from(0x12)],
          [BigInt.from(0x13)],
        ],
      );
      expect(checker.violations, isEmpty);
    };
    await _run(test);
  });

  test(
    'reports AR and AW plane changes before their final responses',
    () async {
      final test = _CreditTest();
      final bus = _TransactionBus(test.sys);
      final checker = bus.checker(test);
      test.scenario = () async {
        await bus.grantCredits();
        await bus.edge({
          ...bus.readAddress(3, beats: 2),
          ...bus.writeAddress(3, plane: 1),
        });
        await bus.edge({
          ...bus.readAddress(3),
          ...bus.writeAddress(3, plane: 1),
        });
        await bus.edge({
          ...bus.readBeat(3, last: 0),
          ...bus.writeBeat(plane: 1),
        });
        await bus.edge({
          ...bus.readBeat(3),
          ...bus.writeResponse(3),
          ...bus.writeBeat(plane: 1),
        });
        expect(checker.violations, isEmpty);
        await bus.edge({
          ...bus.readAddress(3, plane: 1),
          ...bus.writeAddress(3),
        });
        expect(checker.violations, [
          contains('AR ID 3 changes resource plane to 1'),
          contains('AW ID 3 changes resource plane to 0'),
        ]);

        await bus.edge({test.sys.resetN: 0});
        await bus.edge({test.sys.resetN: 1});
        await bus.grantCredits();
        await bus.edge({
          ...bus.readAddress(3, plane: 1),
          ...bus.writeAddress(3, plane: 1),
        });
        await bus.edge({...bus.readBeat(3), ...bus.writeBeat(plane: 1)});
        await bus.edge(bus.writeResponse(3));
        expect(checker.violations, hasLength(2));
      };
      await _run(test);
    },
  );

  test(
    'reports B before the matching plane finishes and malformed LAST',
    () async {
      final test = _CreditTest();
      final bus = _TransactionBus(test.sys);
      final checker = bus.checker(test);
      test.scenario = () async {
        await bus.grantCredits();
        await bus.edge({
          ...bus.writeAddress(1),
          ...bus.readAddress(2, beats: 2),
        });
        await bus.edge({...bus.writeBeat(plane: 1), ...bus.readBeat(2)});
        await bus.edge(bus.writeResponse(1));
        await bus.edge(bus.writeBeat());
        await bus.edge(bus.writeResponse(1));
        await bus.edge(bus.writeAddress(3, plane: 1, beats: 2));
        await bus.edge({...bus.writeBeat(plane: 1), ...bus.readBeat(2)});
        await bus.edge(bus.writeResponse(3));
        expect(checker.violations, [
          contains('R ID 2 has incorrect RLAST at beat 1 of 2'),
          contains('B ID 1 arrived before its write data on plane 0'),
          contains('W ID 3 on plane 1 has incorrect WLAST at beat 1 of 2'),
        ]);
      };
      await _run(test);
    },
  );

  for (final credited in [false, true]) {
    test(
      'preserves per-beat responses and busy levels (credited: $credited)',
      () async {
        final test = _CreditTest();
        final r = Axi5RChannelInterface(
          config: Axi5RChannelConfig(useBusy: true, respWidth: 2),
          useCrediting: credited,
        );
        final b = Axi5BChannelInterface(
          config: Axi5BChannelConfig(useBusy: true, respWidth: 2),
          useCrediting: credited,
        );
        final readSender = Axi5SubordinateRChannelAgent(
          sys: test.sys,
          r: r,
          parent: test,
        );
        final writeSender = Axi5SubordinateBChannelAgent(
          sys: test.sys,
          b: b,
          parent: test,
        );
        final reads = <Axi5RChannelPacket>[];
        final writes = <Axi5BChannelPacket>[];
        Axi5MainRChannelAgent(
          sys: test.sys,
          r: r,
          parent: test,
        ).monitor.stream.listen(reads.add);
        Axi5MainBChannelAgent(
          sys: test.sys,
          b: b,
          parent: test,
        ).monitor.stream.listen(writes.add);
        test.scenario = () async {
          final read = Axi5RChannelPacket(
            response: Axi5ResponseSignalsStruct(
              resp: Axi5RespField.slvErr.value,
              busy: true,
            ),
            data: [
              Axi5DataSignalsStruct(
                data: BigInt.zero,
                response: Axi5ResponseSignalsStruct(
                  resp: Axi5RespField.decErr.value,
                  busyLevel: 3,
                ),
              ),
              Axi5DataSignalsStruct(data: BigInt.zero),
              Axi5DataSignalsStruct(
                data: BigInt.one,
                response: Axi5ResponseSignalsStruct(
                  resp: Axi5RespField.okay.value,
                  busyLevel: 2,
                ),
              ),
            ],
          ).clone();
          final write = Axi5BChannelPacket(
            response: Axi5ResponseSignalsStruct(
              resp: Axi5RespField.okay.value,
              busyLevel: 3,
            ),
          );
          readSender.sequencer.add(read);
          writeSender.sequencer.add(write);
          await Future.wait([read.completed, write.completed]);
        };
        await _run(test);
        final read = reads.single.clone();
        expect(read.data.map((beat) => beat.response!.resp), [
          Axi5RespField.decErr.value,
          Axi5RespField.slvErr.value,
          Axi5RespField.okay.value,
        ]);
        expect(read.data.map((beat) => beat.response!.busyLevel), [3, 1, 2]);
        expect(read.response!.resp, Axi5RespField.okay.value);
        expect(writes.single.response.busyLevel, 3);
      },
    );
  }

  test(
    'AXI5 BFMs capture and replay wide address, USER, and strobe bits',
    () async {
      final test = _CreditTest();
      final ar = Axi5ArChannelInterface(
        config: Axi5ArChannelConfig(addrWidth: 64, userWidth: 128),
        userMixInEnable: true,
      );
      final w = Axi5WChannelInterface(
        config: Axi5WChannelConfig(
          dataWidth: 1024,
          strbWidth: 128,
          userWidth: 512,
        ),
        userMixInEnable: true,
      );
      ar.ready!.put(1);
      w.ready!.put(1);
      final reader = Axi5MainArChannelAgent(
        sys: test.sys,
        ar: ar,
        parent: test,
      );
      final writer = Axi5MainWChannelAgent(sys: test.sys, w: w, parent: test);
      final reads = <Axi5ArChannelPacket>[];
      final writes = <Axi5WChannelPacket>[];
      Axi5ArChannelMonitor(
        sys: test.sys,
        ar: ar,
        parent: test,
      ).stream.listen(reads.add);
      Axi5WChannelMonitor(
        sys: test.sys,
        w: w,
        parent: test,
      ).stream.listen(writes.add);

      final address = (BigInt.one << 63) | BigInt.from(0x80);
      final arUser = (BigInt.one << 125) | BigInt.one;
      final writeUser = (BigInt.one << 511) | (BigInt.one << 69);
      final data = (BigInt.one << 1023) | BigInt.from(0x35);
      final strobes = (BigInt.one << 127) | (BigInt.one << 70) | BigInt.one;
      test.scenario = () async {
        final firstRead = Axi5ArChannelPacket(
          request: Axi5RequestSignalsStruct.wide(addr: address),
          prot: Axi5ProtSignalsStruct(),
          memAttr: Axi5MemoryAttributeSignalsStruct(),
          user: Axi5UserSignalsStruct.wide(user: arUser),
        );
        final firstWrite = Axi5WChannelPacket(
          user: Axi5UserSignalsStruct.wide(user: writeUser),
          data: [
            Axi5DataSignalsStruct.wide(data: data, strb: strobes),
            Axi5DataSignalsStruct(data: data >> 1),
          ],
        );
        Future<void> transfer(
          Axi5ArChannelPacket read,
          Axi5WChannelPacket write,
        ) async {
          reader.sequencer.add(read);
          writer.sequencer.add(write);
          await Future.wait([read.completed, write.completed]);
          await test.sys.clk.nextNegedge;
        }

        await transfer(firstRead, firstWrite);
        await transfer(reads.single.clone(), writes.single.clone());
        expect(reads.map((packet) => packet.request.address), [
          address,
          address,
        ]);
        expect(reads.map((packet) => packet.user!.userValue), [arUser, arUser]);
        expect(writes.map((packet) => packet.user!.userValue), [
          writeUser,
          writeUser,
        ]);
        expect(writes, hasLength(2));
        for (final packet in writes) {
          expect(packet.data.map((beat) => beat.data), [data, data >> 1]);
          expect(packet.data.map((beat) => beat.strobes), [
            strobes,
            (BigInt.one << 128) - BigInt.one,
          ]);
        }
        // Check the legacy address view does not truncate.
        // ignore: deprecated_member_use_from_same_package
        expect(() => reads.first.request.addr, throwsStateError);
        // Check the legacy strobe view does not truncate.
        // ignore: deprecated_member_use_from_same_package
        expect(() => writes.first.data.first.strb, throwsStateError);
        // Check the legacy USER view does not truncate.
        // ignore: deprecated_member_use_from_same_package
        expect(() => writes.first.user!.user, throwsStateError);
      };
      await _run(test);
    },
  );

  test(
    'AR waits for credits, bypasses blocked planes, and chooses shared',
    () async {
      final test = _CreditTest();
      final ar = Axi5ArChannelInterface(
        config: Axi5ArChannelConfig(),
        useCrediting: true,
        numRp: 2,
        sharedCredits: true,
      );
      ar.crdt!.put(0);
      ar.crdtSh!.put(0);
      final sender = Axi5MainArChannelAgent(
        sys: test.sys,
        ar: ar,
        parent: test,
      );
      final monitor = Axi5ArChannelMonitor(sys: test.sys, ar: ar, parent: test);
      final received = <Axi5ArChannelPacket>[];
      monitor.stream.listen(received.add);
      var previousPending = false;
      test.sys.clk.posedge.listen((_) {
        if (test.sys.resetN.previousValue == LogicValue.one &&
            ar.valid.previousValue == LogicValue.one) {
          expect(previousPending, isTrue);
        }
        previousPending = ar.pending!.previousValue == LogicValue.one;
      });
      test.scenario = () async {
        final first = _read(0x10);
        final otherPlane = _read(0x20, plane: 1);
        final dedicatedOnly = _read(0x30, sharedCredit: false);
        sender.sequencer
          ..add(first)
          ..add(otherPlane)
          ..add(dedicatedOnly);
        await test.sys.clk.waitCycles(4);
        expect(received, isEmpty);
        expect(ar.valid.value, LogicValue.zero);

        expect(await _grant(test, ar, dedicated: 2), isFalse);
        await otherPlane.completed;
        await test.sys.clk.nextNegedge;
        expect(received.map((packet) => packet.request.address), [
          BigInt.from(0x20),
        ]);

        await _grant(test, ar, shared: true);
        await first.completed;
        await test.sys.clk.waitCycles(2);
        expect(received.map((packet) => packet.request.address), [
          BigInt.from(0x20),
          BigInt.from(0x10),
        ]);
        await _grant(test, ar, dedicated: 1);
        await dedicatedOnly.completed;
        await test.sys.clk.nextNegedge;
        expect(received.map((packet) => packet.credit!.resourcePlane), [
          1,
          0,
          0,
        ]);
        expect(received.map((packet) => packet.credit!.sharedCredit), [
          false,
          true,
          false,
        ]);
        expect(sender.driver.creditChecker!.credits, [0, 0, 0]);
        expect(sender.driver.creditChecker!.violations, isEmpty);
        final copy = received[1].clone();
        expect(copy.credit!.resourcePlane, 0);
        expect(copy.credit!.sharedCredit, isTrue);
      };
      await _run(test);
    },
  );

  test(
    'W accounts per beat and reassembles interleaved resource planes',
    () async {
      final test = _CreditTest();
      final w = Axi5WChannelInterface(
        config: Axi5WChannelConfig(),
        useCrediting: true,
        numRp: 2,
      );
      w.crdt!.put(0);
      final sender = Axi5MainWChannelAgent(sys: test.sys, w: w, parent: test);
      final monitor = Axi5WChannelMonitor(sys: test.sys, w: w, parent: test);
      final received = <Axi5WChannelPacket>[];
      monitor.stream.listen(received.add);
      test.scenario = () async {
        final first = Axi5WChannelPacket(
          data: [
            Axi5DataSignalsStruct(data: BigInt.from(11)),
            Axi5DataSignalsStruct(data: BigInt.from(12)),
          ],
        );
        final otherPlane = Axi5WChannelPacket(
          credit: const Axi5CreditSelection(resourcePlane: 1),
          data: [Axi5DataSignalsStruct(data: BigInt.from(21))],
        );
        sender.sequencer
          ..add(first)
          ..add(otherPlane);
        await _grant(test, w, dedicated: 3);
        await otherPlane.completed;
        await test.sys.clk.nextNegedge;
        expect(received, hasLength(1));
        expect(received.single.credit!.resourcePlane, 1);
        expect(received.single.data.map((beat) => beat.data), [
          BigInt.from(21),
        ]);
        expect(sender.driver.creditChecker!.credits, [0, 0]);

        await _grant(test, w, dedicated: 1);
        await first.completed;
        await test.sys.clk.nextNegedge;
        expect(received, hasLength(2));
        expect(received.last.credit!.resourcePlane, 0);
        expect(received.last.data.map((beat) => beat.data), [
          BigInt.from(11),
          BigInt.from(12),
        ]);
        expect(received.last.data.map((beat) => beat.last), [false, true]);
        expect(sender.driver.creditChecker!.violations, isEmpty);
      };
      await _run(test);
    },
  );

  test(
    'W preserves per-beat shared selection through clones and tracking',
    () async {
      final test = _CreditTest();
      final w = Axi5WChannelInterface(
        config: Axi5WChannelConfig(dataWidth: 32, strbWidth: 4),
        useCrediting: true,
        numRp: 2,
        sharedCredits: true,
      );
      w.crdt!.put(0);
      w.crdtSh!.put(0);
      final sender = Axi5MainWChannelAgent(sys: test.sys, w: w, parent: test);
      final monitor = Axi5WChannelMonitor(sys: test.sys, w: w, parent: test);
      final received = <Axi5WChannelPacket>[];
      monitor.stream.listen(received.add);
      test.scenario = () async {
        final packet = Axi5WChannelPacket(
          credit: const Axi5CreditSelection(
            resourcePlane: 1,
            sharedCredit: false,
          ),
          data: [
            Axi5DataSignalsStruct(data: BigInt.from(0x12), strb: 1),
            Axi5DataSignalsStruct(
              data: BigInt.from(0x34),
              strb: 2,
              credit: const Axi5CreditSelection(
                resourcePlane: 1,
                sharedCredit: true,
              ),
            ),
          ],
        ).clone();
        sender.sequencer.add(packet);
        await _grant(test, w, dedicated: 2, shared: true);
        await packet.completed;
        await test.sys.clk.nextNegedge;
        final observed = received.single.clone();
        expect(observed.data.map((beat) => beat.credit!.resourcePlane), [1, 1]);
        expect(observed.data.map((beat) => beat.credit!.sharedCredit), [
          false,
          true,
        ]);
        expect(observed.data.map((beat) => beat.data), [
          BigInt.from(0x12),
          BigInt.from(0x34),
        ]);
        expect(observed.data.map((beat) => beat.strobes), [
          BigInt.one,
          BigInt.two,
        ]);
        expect(
          observed.trackerString(
            const TrackerField(Axi5WChannelTracker.creditField),
          ),
          '1:dedicated,1:shared',
        );
        expect(sender.driver.creditChecker!.credits, [0, 0, 0]);
        expect(sender.driver.creditChecker!.violations, isEmpty);
      };
      await _run(test);
    },
  );

  test('reset aborts a partial W packet and requires fresh credits', () async {
    final test = _CreditTest();
    final w = Axi5WChannelInterface(
      config: Axi5WChannelConfig(),
      useCrediting: true,
    );
    w.crdt!.put(0);
    final sender = Axi5MainWChannelAgent(sys: test.sys, w: w, parent: test);
    final monitor = Axi5WChannelMonitor(sys: test.sys, w: w, parent: test);
    final received = <Axi5WChannelPacket>[];
    monitor.stream.listen(received.add);
    test.scenario = () async {
      final partial = Axi5WChannelPacket(
        data: [
          Axi5DataSignalsStruct(data: BigInt.from(11)),
          Axi5DataSignalsStruct(data: BigInt.from(12)),
        ],
      );
      final aborted = expectLater(partial.completed, throwsStateError);
      sender.sequencer.add(partial);
      await _grant(test, w, dedicated: 1);
      await test.sys.clk.nextPosedge;
      await test.sys.clk.nextNegedge;
      test.sys.resetN.inject(0);
      await test.sys.clk.waitCycles(2);
      await test.sys.clk.nextNegedge;
      expect(w.valid.value, LogicValue.zero);
      expect(sender.driver.creditChecker!.credits, [0]);
      test.sys.resetN.inject(1);
      await aborted;

      final fresh = Axi5WChannelPacket(
        data: [Axi5DataSignalsStruct(data: BigInt.from(33))],
      );
      sender.sequencer.add(fresh);
      await test.sys.clk.waitCycles(3);
      expect(received, isEmpty);
      await _grant(test, w, dedicated: 1);
      await fresh.completed;
      await test.sys.clk.nextNegedge;
      expect(received.single.data.map((beat) => beat.data), [BigInt.from(33)]);
      expect(sender.driver.creditChecker!.violations, isEmpty);
    };
    await _run(test);
  });

  test(
    'receiver revokes and reprovisions dedicated and shared credits',
    () async {
      final test = _CreditTest();
      final ar = Axi5ArChannelInterface(
        config: Axi5ArChannelConfig(),
        useCrediting: true,
        numRp: 2,
        sharedCredits: true,
      );
      final sender = Axi5MainArChannelAgent(
        sys: test.sys,
        ar: ar,
        parent: test,
      );
      final receiver = Axi5CreditDriver(
        parent: test,
        sys: test.sys,
        trans: ar,
        creditsPerResourcePlane: [2, 2],
      );
      test.scenario = () async {
        await test.sys.clk.waitCycles(4);
        await test.sys.clk.nextNegedge;
        expect(sender.driver.creditChecker!.credits, [2, 2, 1]);
        receiver.disable();
        final packet = _read(0x40, plane: 1, sharedCredit: true);
        sender.sequencer.add(packet);
        await packet.completed;
        await test.sys.clk.nextNegedge;
        expect(sender.driver.creditChecker!.credits, [2, 2, 0]);

        test.sys.resetN.inject(0);
        await test.sys.clk.waitCycles(2);
        await test.sys.clk.nextNegedge;
        expect(ar.crdt!.value.toInt(), 0);
        expect(ar.crdtSh!.value, LogicValue.zero);
        test.sys.resetN.inject(1);
        await test.sys.clk.waitCycles(2);
        expect(sender.driver.creditChecker!.credits, [0, 0, 0]);
        receiver.enable();
        await test.sys.clk.waitCycles(4);
        await test.sys.clk.nextNegedge;
        expect(sender.driver.creditChecker!.credits, [2, 2, 1]);
        expect(sender.driver.creditChecker!.violations, isEmpty);
        expect(receiver.checker.violations, isEmpty);
      };
      await _run(test);
    },
  );

  test('credited burst progress refreshes the driver timeout', () async {
    final test = _CreditTest();
    final w = Axi5WChannelInterface(
      config: Axi5WChannelConfig(),
      useCrediting: true,
    );
    final sender = Axi5MainWChannelAgent(
      sys: test.sys,
      w: w,
      parent: test,
      timeoutCycles: 8,
    );
    final receiver = Axi5SubordinateWChannelAgent(
      sys: test.sys,
      w: w,
      parent: test,
    );
    final received = <Axi5WChannelPacket>[];
    receiver.monitor.stream.listen(received.add);
    test.scenario = () async {
      final packet = Axi5WChannelPacket(
        data: List.generate(
          16,
          (beat) => Axi5DataSignalsStruct(data: BigInt.from(beat)),
        ),
      );
      sender.sequencer.add(packet);
      await packet.completed;
      await test.sys.clk.nextNegedge;
      expect(
        received.single.data.map((beat) => beat.data),
        packet.data.map((beat) => beat.data),
      );
      expect(sender.driver.creditChecker!.violations, isEmpty);
    };
    await _run(test);
  });

  test('agents reject mode mismatches and receiver credit bounds', () {
    final test = _CreditTest();
    final ar = Axi5ArChannelInterface(
      config: Axi5ArChannelConfig(),
      useCrediting: true,
      numRp: 2,
    );
    expect(
      () => Axi5SubordinateArChannelAgent(
        sys: test.sys,
        ar: ar,
        parent: test,
        useCredit: false,
      ),
      throwsArgumentError,
    );
    expect(
      () => Axi5ReadyDriver(parent: test, sys: test.sys, trans: ar),
      throwsArgumentError,
    );
    for (final credits in [
      [0, 1],
      [16, 1],
      [1],
    ]) {
      expect(
        () => Axi5CreditDriver(
          parent: test,
          sys: test.sys,
          trans: ar,
          creditsPerResourcePlane: credits,
        ),
        throwsArgumentError,
      );
    }
    expect(
      () => Axi5CreditDriver(
        parent: test,
        sys: test.sys,
        trans: ar,
        creditsPerResourcePlane: [15, 1],
      ),
      returnsNormally,
    );
  });
}
