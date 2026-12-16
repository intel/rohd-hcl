// Copyright (C) 2023-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// apb_bfm_test.dart
// Tests for the APB BFM.
//
// 2023 June 12
// Author: Max Korbel <max.korbel@intel.com>

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_vf/rohd_vf.dart';
import 'package:test/test.dart';

import 'apb_test.dart';

class ApbBfmTest extends Test {
  late final ApbInterface intf;
  late final ApbRequesterAgent requester;
  final _transferTimes = <int>[];
  final _completionTimes = <int>[];

  final storage = SparseMemoryStorage(
    addrWidth: 32,
    dataWidth: 32,
    onInvalidRead: (addr, dataWidth) =>
        LogicValue.filled(dataWidth, LogicValue.zero),
  );

  final int numTransfers;

  final bool withStrobes;

  final int interTxnDelay;

  final bool withRandomRspDelays;

  final bool withErrors;

  late final ApbComplianceChecker checker;

  String get outFolder => 'tmp_test/apbbfm/$name/';

  ApbBfmTest(
    super.name, {
    ApbInterface? interface,
    this.numTransfers = 10,
    this.withStrobes = false,
    this.interTxnDelay = 0,
    this.withRandomRspDelays = false,
    this.withErrors = false,
  }) : super(randomSeed: 123, printLevel: Level.SEVERE) {
    intf = interface ?? ApbInterface(includeSlvErr: true);

    intf.clk <= SimpleClockGenerator(10).clk;

    final ready = intf.readyPort;
    intf.clk.posedge.listen((_) {
      if (intf.resetN.previousValue == LogicValue.one &&
          intf.sel.first.previousValue == LogicValue.one &&
          intf.enable.previousValue == LogicValue.one &&
          (ready == null || ready.previousValue == LogicValue.one)) {
        _transferTimes.add(Simulator.time);
      }
    });

    requester = ApbRequesterAgent(intf: intf, parent: this);

    ApbCompleterAgent(
      intf: intf,
      parent: this,
      storage: storage,
      responseDelay:
          withRandomRspDelays ? (request) => Test.random!.nextInt(5) : null,
      respondWithError: withErrors ? (request) => true : null,
      invalidReadDataOnError: !intf.includeParity,
    );

    final monitor = ApbMonitor(intf: intf, parent: this);

    Directory(outFolder).createSync(recursive: true);

    final tracker = ApbTracker(
      intf: intf,
      dumpTable: false,
      outputFolder: outFolder,
    );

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

    final obj = phase.raiseObjection('apbBfmTestObj');

    await _resetFlow();

    if (intf.strbPort == null) {
      final sparseWrite = ApbWritePacket(
        addr: LogicValue.ofInt(0, 32),
        data: LogicValue.ofInt(0x1234, 32),
        strobe: LogicValue.ofInt(1, 4),
      );
      final failed = expectLater(sparseWrite.completed, throwsArgumentError);
      requester.sequencer.add(sparseWrite);
      await failed;
    }

    final randomStrobes = List.generate(
        numTransfers, (index) => LogicValue.ofInt(Test.random!.nextInt(16), 4));

    final randomData = List.generate(numTransfers,
        (index) => LogicValue.ofInt(Test.random!.nextInt(1 << 32), 32));

    LogicValue strobedData(LogicValue originalData, LogicValue strobe) => [
          for (var i = 0; i < 4; i++)
            if (strobe[i].toBool())
              originalData.getRange(i * 8, i * 8 + 8)
            else
              LogicValue.filled(8, LogicValue.zero)
        ].rconcat();

    // normal writes
    for (var i = 0; i < numTransfers; i++) {
      final wrPkt = ApbWritePacket(
        addr: LogicValue.ofInt(i * 4, 32),
        data: randomData[i],
        strobe: withStrobes ? randomStrobes[i] : null,
      );

      requester.sequencer.add(wrPkt);

      unawaited(
        wrPkt.completed.then((value) {
          expect(
            wrPkt.returnedSlvErr?.toBool(),
            intf.includeSlvErr ? withErrors : null,
          );
          _completionTimes.add(Simulator.time);
          numTransfersCompleted++;
        }),
      );

      await intf.clk.waitCycles(interTxnDelay);
    }

    // normal reads that check data
    for (var i = 0; i < numTransfers; i++) {
      final rdPkt = ApbReadPacket(addr: LogicValue.ofInt(i * 4, 32));
      requester.sequencer.add(rdPkt);

      unawaited(
        rdPkt.completed.then((value) {
          final expected = withStrobes
              ? strobedData(randomData[i], randomStrobes[i])
              : randomData[i];
          expect(
            rdPkt.returnedData,
            withErrors
                ? LogicValue.filled(
                    32, intf.includeParity ? LogicValue.zero : LogicValue.x)
                : expected,
          );

          expect(
            rdPkt.returnedSlvErr?.toBool(),
            intf.includeSlvErr ? withErrors : null,
          );
          _completionTimes.add(Simulator.time);
          numTransfersCompleted++;
        }),
      );

      await intf.clk.waitCycles(interTxnDelay);
    }

    obj.drop();
  }

  Future<void> _resetFlow() async {
    await intf.clk.waitCycles(2);
    intf.resetN.inject(0);
    await intf.clk.waitCycles(3);
    intf.resetN.inject(1);
  }

  @override
  void check() {
    expect(numTransfersCompleted, numTransfers * 2);
    expect(_completionTimes, _transferTimes);
    expect(checker.violations, isEmpty);

    if (withErrors) {
      expect(storage.isEmpty, true);
    }
  }
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  Future<void> runTest(ApbBfmTest apbBfmTest, {bool dumpWaves = false}) async {
    Simulator.setMaxSimTime(3000);

    if (dumpWaves) {
      final mod = ApbCompleterTestModule(apbBfmTest.intf);
      await mod.build();
      mod.dumpWaves();
    }

    await apbBfmTest.start();
  }

  test('simple writes and reads', () async {
    await runTest(ApbBfmTest('simple'));
  });

  test('writes with strobes', () async {
    await runTest(ApbBfmTest('strobes', numTransfers: 20, withStrobes: true));
  });

  test('writes and reads with 1 cycle delays', () async {
    await runTest(ApbBfmTest('delay1', interTxnDelay: 1));
  });

  test('writes and reads with 2 cycle delays', () async {
    await runTest(ApbBfmTest('delay2', interTxnDelay: 2));
  });

  test('writes and reads with 3 cycle delays', () async {
    await runTest(ApbBfmTest('delay3', interTxnDelay: 3));
  });

  test('writes and reads with big delays', () async {
    await runTest(ApbBfmTest('delay5', interTxnDelay: 5));
  });

  test('random response delays', () async {
    await runTest(ApbBfmTest(
      'randrsp',
      numTransfers: 20,
      withRandomRspDelays: true,
    ));
  });

  test('random everything', () async {
    await runTest(ApbBfmTest(
      'randeverything',
      numTransfers: 20,
      withRandomRspDelays: true,
      withStrobes: true,
      interTxnDelay: 3,
    ));
  });

  test('with errors', () async {
    await runTest(ApbBfmTest('werr', withErrors: true));
  });

  test(
    'APB2 completes fixed-length transfers without ready or strobes',
    () async {
      await runTest(ApbBfmTest('apb2', interface: ApbInterface.apb2()));
    },
  );

  test('APB3 waits for ready and supports errors without strobes', () async {
    await runTest(
      ApbBfmTest(
        'apb3',
        interface: ApbInterface.apb3(includeSlvErr: true),
        withRandomRspDelays: true,
        withErrors: true,
      ),
    );
  });

  test('APB4 accepts sparse writes without the protection pin', () async {
    await runTest(
      ApbBfmTest(
        'apb4',
        interface: ApbInterface.apb4(includeProt: false),
        withStrobes: true,
      ),
    );
  });

  test('APB5 supports an always-ready link with sparse writes', () async {
    await runTest(
      ApbBfmTest(
        'apb5',
        interface: ApbInterface.apb5(includeReady: false),
        withStrobes: true,
      ),
    );
  });

  test('APB5 parity covers sparse writes, waits, and optional sidebands',
      () async {
    await runTest(ApbBfmTest(
      'apb5-parity',
      interface: ApbInterface.apb5(
        includeParity: true,
        includeWakeup: true,
        rmeSupport: true,
        userReqWidth: 9,
        userDataWidth: 10,
        userRespWidth: 17,
      ),
      withStrobes: true,
      withRandomRspDelays: true,
    ));
  });

  test('APB5 parity works without ready, strobes, or protection', () async {
    await runTest(ApbBfmTest(
      'apb5-minimal-parity',
      interface: ApbInterface.apb5(
        includeParity: true,
        includeReady: false,
        includeStrb: false,
        includeProt: false,
      ),
    ));
  });

  test('APB5 error responses can retain valid read-data parity', () async {
    await runTest(ApbBfmTest(
      'apb5-error-parity',
      interface: ApbInterface.apb5(includeParity: true, includeSlvErr: true),
      withErrors: true,
      withRandomRspDelays: true,
    ));
  });
}
