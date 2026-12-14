// Copyright (C) 2023-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// apb_test.dart
// Tests for the APB interface.
//
// 2023 May 19
// Author: Max Korbel <max.korbel@intel.com>

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_vf/rohd_vf.dart';
import 'package:test/test.dart';

import '../environment/icarus_test_utils.dart';

class ApbCompleterTestModule extends Module {
  ApbCompleterTestModule(ApbInterface intf) {
    intf = addInterfacePorts(
      intf,
      inputTags: {ApbDirection.misc, ApbDirection.fromRequester},
      outputTags: {ApbDirection.fromCompleter},
    );
  }
}

class ApbRequesterTest extends Module {
  ApbRequesterTest(ApbInterface intf) {
    intf = addInterfacePorts(
      intf,
      inputTags: {ApbDirection.misc, ApbDirection.fromCompleter},
      outputTags: {ApbDirection.fromRequester},
    );
  }
}

class ApbPair extends Module {
  ApbPair(Logic clk, Logic reset) {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);

    final apb = ApbInterface(
      includeSlvErr: true,
      userDataWidth: 10,
      userReqWidth: 11,
      userRespWidth: 12,
    );
    apb.clk <= clk;
    apb.resetN <= ~reset;

    ApbCompleterTestModule(apb);
    ApbRequesterTest(apb);
  }
}

class ApbCsrCompleterHwTest extends Test {
  late final ApbInterface intf;
  late final ApbRequesterAgent requester;
  late final DataPortInterface csrRd;
  late final DataPortInterface csrWr;
  late final ApbCompleter completer;
  late final Module csrs;
  late final ApbComplianceChecker checker;

  final int dataWidth = 32;
  final int addrWidth = 32;

  late final int numTransfers;

  final int interTxnDelay;

  String get outFolder => 'tmp_test/apbhw/$name/';

  ApbCsrCompleterHwTest(
    super.name, {
    ApbInterface? interface,
    this.interTxnDelay = 0,
    int apbClkLatency = 0,
    bool softwareCsrs = false,
  }) : super(randomSeed: 123) {
    intf = interface ?? ApbInterface(includeSlvErr: true);

    intf.clk <= SimpleClockGenerator(10).clk;

    csrRd = DataPortInterface(dataWidth, addrWidth);
    csrWr = DataPortInterface(dataWidth, addrWidth);

    requester = ApbRequesterAgent(intf: intf, parent: this);

    final blockConfig = CsrBlockConfig(
      name: 'test',
      baseAddr: 0x0,
      registers: [
        CsrInstanceConfig(
          arch: CsrConfig(
            name: 'reg0',
            access: CsrAccess.readWrite,
            fields: const [],
            isBackdoorWritable: false,
          ),
          addr: 0x0,
          width: dataWidth,
          resetValue: 0xa,
        ),
        CsrInstanceConfig(
          arch: CsrConfig(
            name: 'reg1',
            access: CsrAccess.readWrite,
            fields: const [],
            isBackdoorWritable: false,
          ),
          addr: 0x4,
          width: dataWidth,
          resetValue: 0xb,
        ),
      ],
    );
    csrs = softwareCsrs
        ? CsrTop(
            config: CsrTopConfig(
              name: 'test',
              blockSize: 8,
              blocks: [blockConfig],
            ),
            clk: intf.clk,
            reset: ~intf.resetN,
            frontWrite: csrWr,
            frontRead: csrRd,
            implementationConfiguration: CsrImplementationConfiguration.model,
          )
        : CsrBlock(
            config: blockConfig,
            clk: intf.clk,
            reset: ~intf.resetN,
            frontWrite: csrWr,
            frontRead: csrRd,
          );

    completer = ApbCsrCompleter(
      apb: intf,
      csrRd: csrRd,
      csrWr: csrWr,
      name: 'apb_csr_completer',
      responseLatency: apbClkLatency,
    );

    final monitor = ApbMonitor(intf: intf, parent: this);

    Directory(outFolder).createSync(recursive: true);

    final tracker = ApbTracker(
      intf: intf,
      dumpTable: false,
      outputFolder: outFolder,
    );

    numTransfers = blockConfig.registers.length;

    checker = ApbComplianceChecker(intf, parent: this);

    Simulator.registerEndOfSimulationAction(() async {
      await tracker.terminate();

      final jsonStr =
          File('$outFolder/apbTracker.tracker.json').readAsStringSync();
      final jsonContents = json.decode(jsonStr) as Map<String, dynamic>;
      final records = jsonContents['records'] as List<Object?>;
      expect(records.length, 2 * numTransfers);

      Directory(outFolder).deleteSync(recursive: true);
    });

    monitor.stream.listen(tracker.record);
  }

  int numTransfersCompleted = 0;

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));

    final obj = phase.raiseObjection('apbHwTestObj');

    await _resetFlow();

    final randomData = List.generate(
      numTransfers,
      (index) =>
          LogicValue.ofInt(Test.random!.nextInt(1 << dataWidth), dataWidth),
    );

    // normal writes
    for (var i = 0; i < numTransfers; i++) {
      final addr = i * 4;
      final wrPkt = ApbWritePacket(
        addr: LogicValue.ofInt(addr, addrWidth),
        data: randomData[i],
      );

      requester.sequencer.add(wrPkt);

      unawaited(
        wrPkt.completed.then((value) {
          numTransfersCompleted++;
        }),
      );

      await intf.clk.waitCycles(interTxnDelay);
    }

    // normal reads that check data
    for (var i = 0; i < numTransfers; i++) {
      final addr = i * 4;
      final rdPkt = ApbReadPacket(addr: LogicValue.ofInt(addr, addrWidth));
      requester.sequencer.add(rdPkt);

      unawaited(
        rdPkt.completed.then((value) {
          expect(rdPkt.returnedData, randomData[i]);

          numTransfersCompleted++;
        }),
      );

      await intf.clk.waitCycles(interTxnDelay);
    }

    obj.drop();
  }

  Future<void> _resetFlow() async {
    intf.resetN.inject(1);
    await intf.clk.waitCycles(2);
    intf.resetN.inject(0);
    await intf.clk.waitCycles(3);
    intf.resetN.inject(1);
  }

  @override
  void check() {
    expect(numTransfersCompleted, numTransfers * 2);
    expect(checker.violations, isEmpty);
  }
}

void main() {
  test('address decoder routes waits, errors and misses without aliasing',
      () async {
    final src = ApbInterface.apb4(addrWidth: 8, includeSlvErr: true);
    final a = src.clone();
    final b = src.clone();
    final decoder = ApbAddressDecoder(src, [
      (base: 4, size: 12, bus: a),
      (base: 248, size: 8, bus: b),
    ]);
    await decoder.build();
    a.ready.put(0);
    a.rData.put(0x55);
    a.slvErr!.put(1);
    b.ready.put(1);
    b.rData.put(0xaa);
    b.slvErr!.put(0);
    src.sel.single.put(1);
    src.addr.put(15);
    src.enable.put(0);
    src.wData.put(0x3141);
    src.strb.put(3);
    await Simulator.tick();
    expect(a.sel.single.value, LogicValue.one);
    expect(b.sel.single.value, LogicValue.zero);
    expect(a.wData.value.toInt(), 0x3141);
    expect(a.strb.value.toInt(), 3);
    src.enable.put(1);
    await Simulator.tick();
    expect(src.ready.value, LogicValue.zero);
    expect(src.slvErr!.value, LogicValue.zero);
    a.ready.put(1);
    await Simulator.tick();
    expect(src.ready.value, LogicValue.one);
    expect(src.rData.value.toInt(), 0x55);
    expect(src.slvErr!.value, LogicValue.one);
    for (final (addr, hit) in [(16, false), (255, true)]) {
      src.enable.put(0);
      src.addr.put(addr);
      await Simulator.tick();
      expect(src.slvErr!.value, LogicValue.zero);
      src.enable.put(1);
      await Simulator.tick();
      expect(a.sel.single.value, LogicValue.zero);
      expect(b.sel.single.value.toBool(), hit);
      expect(src.ready.value, LogicValue.one);
      expect(src.rData.value.toInt(), hit ? 0xaa : 0);
      expect(src.slvErr!.value.toBool(), !hit);
    }
  });

  test('address decoder rejects overlapping and out-of-range windows', () {
    for (final base in [11, 253]) {
      final src = ApbInterface.apb4(addrWidth: 8, includeSlvErr: true);
      expect(
          () => ApbAddressDecoder(src, [
                (base: 4, size: 8, bus: src.clone()),
                (base: base, size: 4, bus: src.clone()),
              ]),
          throwsArgumentError);
    }
  });
  const mandatoryPins = [
    'PCLK',
    'PRESETn',
    'PADDR',
    'PSEL0',
    'PENABLE',
    'PWRITE',
    'PWDATA',
    'PRDATA',
  ];

  tearDown(() async {
    await Simulator.reset();
  });

  Future<void> runTest(
    ApbCsrCompleterHwTest apbTest, {
    bool dumpWaves = false,
  }) async {
    Simulator.setMaxSimTime(3000);

    await apbTest.completer.build();
    if (dumpWaves) {
      apbTest.completer.dumpWaves();
    }

    await apbTest.start();
  }

  test('connect apb modules', () async {
    final abpPair = ApbPair(Logic(), Logic());
    await abpPair.build();
  });

  test('abp optional ports null', () {
    final apb = ApbInterface();
    expect(apb.aUser, isNull);
    expect(apb.bUser, isNull);
    expect(apb.rUser, isNull);
    expect(apb.wUser, isNull);
    expect(apb.slvErr, isNull);
    expect(apb.wakeup, isNull);
    expect(apb.getPorts([ApbDirection.fromCompleter]), contains('PWAKEUP'));
  });

  test('APB5 optional PNSE getter and modules', () async {
    final legacy = ApbInterface();
    expect(legacy.nsePort, same(legacy.nse));

    final withNse = ApbInterface.apb5(rmeSupport: true);
    expect(withNse.nsePort, same(withNse.nse));
    expect(withNse.clone().nsePort, isNotNull);

    final withoutNse = ApbInterface.apb5();
    expect(withoutNse.nsePort, isNull);
    expect(() => withoutNse.nse, throwsA(anything));
    expect(withoutNse.clone().nsePort, isNull);

    withoutNse.clk <= Logic();
    withoutNse.resetN <= Logic();
    await ApbCompleterTestModule(withoutNse).build();
    await ApbRequesterTest(withoutNse).build();
  });

  test(
    'versioned APB interfaces elaborate and clone the revision pin sets',
    () {
      final profiles = [
        (ApbVersion.apb2, ApbInterface.apb2(), <String>[]),
        (
          ApbVersion.apb3,
          ApbInterface.apb3(includeSlvErr: true),
          ['PREADY', 'PSLVERR'],
        ),
        (
          ApbVersion.apb4,
          ApbInterface.apb4(dataWidth: 16, numSelects: 2),
          ['PREADY', 'PPROT', 'PSTRB', 'PSEL1'],
        ),
        (
          ApbVersion.apb5,
          ApbInterface.apb5(
            includeWakeup: true,
            rmeSupport: true,
            userReqWidth: 6,
            userDataWidth: 4,
            userRespWidth: 2,
          ),
          [
            'PREADY',
            'PPROT',
            'PSTRB',
            'PWAKEUP',
            'PNSE',
            'PAUSER',
            'PWUSER',
            'PRUSER',
            'PBUSER',
          ],
        ),
      ];
      for (final (version, apb, extra) in profiles) {
        expect(apb.ports.keys, unorderedEquals([...mandatoryPins, ...extra]));
        final copy = apb.clone();
        expect(copy.version, version);
        for (final tag in ApbDirection.values) {
          Map<String, int> widths(ApbInterface bus) =>
              bus.getPorts([tag]).map((name, pin) => MapEntry(name, pin.width));
          expect(widths(copy), widths(apb));
        }
      }
      final apb4 = profiles[2].$2;
      expect(apb4.strbPort!.width, 2);
      final apb5 = profiles.last.$2;
      expect(apb5.wakeup!.width, 1);
      expect(apb5.getPorts([ApbDirection.fromRequester]), contains('PWAKEUP'));
      expect(
        apb5.getPorts([ApbDirection.fromCompleter]),
        isNot(contains('PWAKEUP')),
      );
      expect(apb5.wUser!.width, 4);
      expect(apb5.rUser!.width, 4);
      expect(apb5.aUser!.width, 6);
      expect(apb5.bUser!.width, 2);
    },
  );

  test('APB5 permits omitted extensions but requires protection for RME', () {
    final apb = ApbInterface.apb5(
      includeReady: false,
      includeProt: false,
      includeStrb: false,
    );
    expect(apb.clone().ports.keys, unorderedEquals(mandatoryPins));
    expect(
      () => ApbInterface.apb5(rmeSupport: true, includeProt: false),
      throwsArgumentError,
    );
    expect(() => ApbInterface.apb2(numSelects: 0), throwsArgumentError);
  });

  test('APB5 parity pins follow payload widths, presence, and direction', () {
    final apb = ApbInterface.apb5(
      includeParity: true,
      addrWidth: 9,
      dataWidth: 16,
      numSelects: 2,
      includeSlvErr: true,
      includeWakeup: true,
      rmeSupport: true,
      userReqWidth: 9,
      userDataWidth: 10,
      userRespWidth: 17,
    );
    const widths = {
      'PADDRCHK': 2,
      'PCTRLCHK': 1,
      'PSEL0CHK': 1,
      'PSEL1CHK': 1,
      'PENABLECHK': 1,
      'PWDATACHK': 2,
      'PSTRBCHK': 1,
      'PREADYCHK': 1,
      'PRDATACHK': 2,
      'PSLVERRCHK': 1,
      'PWAKEUPCHK': 1,
      'PAUSERCHK': 2,
      'PWUSERCHK': 2,
      'PRUSERCHK': 2,
      'PBUSERCHK': 3,
    };
    expect(apb.parityPayloads.keys, unorderedEquals(widths.keys));
    for (final bus in [apb, apb.clone()]) {
      expect(bus.includeParity, isTrue);
      for (final entry in widths.entries) {
        expect(bus.port(entry.key).width, entry.value);
      }
      final requester = bus.getPorts([ApbDirection.fromRequester]);
      final completer = bus.getPorts([ApbDirection.fromCompleter]);
      expect(requester, contains('PSEL1CHK'));
      expect(requester, contains('PWAKEUPCHK'));
      expect(completer, contains('PRUSERCHK'));
      expect(completer, isNot(contains('PWAKEUPCHK')));
      expect(
        bus.getPorts([ApbDirection.fromRequesterExceptSelect]),
        isNot(contains('PSEL1CHK')),
      );
    }
    final minimal = ApbInterface.apb5(
      includeParity: true,
      includeReady: false,
      includeProt: false,
      includeStrb: false,
    );
    expect(
        minimal.parityPayloads.keys,
        unorderedEquals([
          'PADDRCHK',
          'PCTRLCHK',
          'PSEL0CHK',
          'PENABLECHK',
          'PWDATACHK',
          'PRDATACHK',
        ]));
    expect(minimal.parityPayloads['PCTRLCHK'], [minimal.write]);
    for (final bus in [
      ApbInterface(),
      ApbInterface.apb2(),
      ApbInterface.apb3(),
      ApbInterface.apb4(),
      ApbInterface.apb5(),
    ]) {
      expect(bus.parityPayloads, isEmpty);
      expect(() => ApbParityChecker(bus), throwsArgumentError);
    }
    expect(
      () => ApbParityGenerator(apb, direction: ApbDirection.misc),
      throwsArgumentError,
    );
  });

  test('apb csr completer - zero latency', () async {
    await runTest(ApbCsrCompleterHwTest('test'));
  });

  test('apb csr completer - non zero latency', () async {
    await runTest(ApbCsrCompleterHwTest('test', apbClkLatency: 1));
  });

  test('APB5 CSR completer generates response parity with delayed reads',
      () async {
    final apbTest = ApbCsrCompleterHwTest(
      'apb5-parity-csr',
      interface: ApbInterface.apb5(
        includeParity: true,
        includeWakeup: true,
        includeSlvErr: true,
        rmeSupport: true,
        userReqWidth: 9,
        userDataWidth: 10,
        userRespWidth: 17,
      ),
      apbClkLatency: 1,
    );
    await runTest(apbTest);
    final dut = apbTest.completer;
    final name = dut.name;
    checkIverilogVector(dut, [
      Vector({
        '${name}_PCLK': 0,
        '${name}_PRESETn': 0,
        '${name}_rd_data': 0x80010055,
      }, {
        '${name}_PRDATACHK': 3,
        '${name}_PSLVERRCHK': 1,
        '${name}_PRUSERCHK': 3,
        '${name}_PBUSERCHK': 7,
      }),
    ]);
  });

  test('APB3 CSR completer uses whole-word writes without PSTRB', () async {
    final test = ApbCsrCompleterHwTest(
      'apb3-csr',
      interface: ApbInterface.apb3(),
      apbClkLatency: 1,
    );
    await runTest(test);

    final dut = test.completer;
    final name = dut.name;
    final clk = '${name}_PCLK';
    final enable = '${name}_PENABLE';
    const data = 0x12345678;
    checkIverilogVector(dut, [
      Vector({clk: 0, '${name}_PRESETn': 0}, {}),
      Vector({clk: 1}, {}),
      Vector({
        clk: 0,
        '${name}_PRESETn': 1,
        '${name}_PSEL0': 1,
        enable: 0,
        '${name}_PWRITE': 1,
        '${name}_PADDR': 4,
        '${name}_PWDATA': data,
      }, {}),
      Vector({clk: 1}, {}),
      Vector(
        {clk: 0, enable: 1},
        {
          '${name}_PREADY': 0,
          '${name}_wr_en': 1,
          '${name}_wr_addr': 4,
          '${name}_wr_data': data,
          '${name}_rd_en': 0,
        },
      ),
      Vector({clk: 1}, {'${name}_PREADY': 1}),
    ]);
  });

  for (final latency in [0, 1]) {
    test('apb software csr completer - latency $latency', () async {
      await runTest(
        ApbCsrCompleterHwTest(
          'software_test',
          apbClkLatency: latency,
          softwareCsrs: true,
        ),
      );
    });
  }
}
