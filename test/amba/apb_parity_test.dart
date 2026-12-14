// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// apb_parity_test.dart
// Tests APB5 parity generation, fault detection, and sampled enable windows.
//
// 2026 December 4
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_vf/rohd_vf.dart';
import 'package:test/test.dart';

import '../environment/icarus_test_utils.dart';

int _oddByteParity(LogicValue data) {
  var code = 0;
  for (var start = 0; start < data.width; start += 8) {
    final byte = data.getRange(start, (start + 8).clamp(0, data.width));
    var ones = 0;
    for (var bit = 0; bit < byte.width; bit++) {
      if (byte[bit] == LogicValue.one) {
        ones++;
      }
    }
    if (ones.isEven) {
      code |= 1 << (start ~/ 8);
    }
  }
  return code;
}

ApbInterface _fullParityInterface() => ApbInterface.apb5(
      includeParity: true,
      addrWidth: 9,
      numSelects: 2,
      includeWakeup: true,
      includeSlvErr: true,
      rmeSupport: true,
      userReqWidth: 9,
      userDataWidth: 10,
      userRespWidth: 17,
    );

class _ParityHarness extends Module {
  final masks = <String, Logic>{};
  late final ApbParityChecker checker;

  _ParityHarness(ApbInterface pins) {
    final apb = pins.clone();
    final generated = pins.clone();
    for (final entry in pins.ports.entries) {
      if (!pins.parityPayloads.containsKey(entry.key)) {
        final input =
            addInput(entry.key, entry.value, width: entry.value.width);
        apb.port(entry.key) <= input;
        generated.port(entry.key) <= input;
      }
    }
    ApbParityGenerator(generated, direction: ApbDirection.fromRequester);
    ApbParityGenerator(generated, direction: ApbDirection.fromCompleter);
    for (final check in pins.parityPayloads.keys) {
      final width = pins.port(check).width;
      final mask = Logic(width: width)..put(0);
      masks[check] = mask;
      apb.port(check) <=
          generated.port(check) ^ addInput('fault_$check', mask, width: width);
      pins.port(check) <=
          (addOutput(check, width: width)..gets(apb.port(check)));
    }
    checker = ApbParityChecker(apb);
    addOutput('request_error') <= checker.requestError;
    addOutput('response_error') <= checker.responseError;
    addOutput('error') <= checker.error;
  }
}

class _ParityTrace extends Test {
  final intf = _fullParityInterface();
  late final ApbComplianceChecker checker;
  late final Future<void> Function() scenario;

  _ParityTrace() : super('apbParityTrace', randomSeed: 123) {
    for (final pin in intf.ports.values) {
      if (pin != intf.clk) {
        pin.put(0);
      }
    }
    intf.clk <= SimpleClockGenerator(10).clk;
    checker = ApbComplianceChecker(intf, parent: this, reportViolations: false);
  }

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));
    final objection = phase.raiseObjection('parity trace');
    try {
      await intf.clk.waitCycles(2);
      intf.resetN.inject(1);
      await intf.clk.nextNegedge;
      await edge({});
      await scenario();
      await edge({'PSEL0': 0, 'PSEL1': 0, 'PENABLE': 0});
    } finally {
      objection.drop();
    }
  }

  Future<void> edge(
    Map<String, Object> values, {
    List<String> corrupt = const [],
    Map<String, Object> afterParity = const {},
  }) async {
    for (final entry in values.entries) {
      intf.port(entry.key).put(entry.value);
    }
    for (final entry in intf.parityPayloads.entries) {
      final payload = entry.value.map((pin) => pin.value).toList().rconcat();
      final check = intf.port(entry.key);
      check.put(payload.isValid
          ? LogicValue.ofInt(_oddByteParity(payload), check.width)
          : LogicValue.filled(check.width, LogicValue.x));
    }
    for (final pin in corrupt) {
      final check = intf.port(pin);
      check.put(check.value ^ LogicValue.ofInt(1, check.width));
    }
    for (final entry in afterParity.entries) {
      intf.port(entry.key).put(entry.value);
    }
    await intf.clk.nextPosedge;
    await intf.clk.nextNegedge;
  }
}

void main() {
  setUp(() => Simulator.setMaxSimTime(4000));
  tearDown(Test.reset);

  test('nested parity hardware agrees with byte references and generated RTL',
      () async {
    final pins = _fullParityInterface();
    for (final pin in pins.ports.values) {
      if (!pins.parityPayloads.containsKey(pin.name)) {
        pin.put(0);
      }
    }
    final dut = _ParityHarness(pins);
    await dut.build();
    pins.resetN.put(1);
    pins.sel[0].put(1);
    pins.write.put(1);
    pins.addr.put(0x101);
    pins.prot.put(3);
    pins.nse.put(1);
    pins.wData.put(0x80010055);
    pins.strb.put(1);
    pins.aUser!.put(0x101);
    pins.wUser!.put(0x155);
    pins.rUser!.put(0x2aa);
    pins.bUser!.put(0x10001);
    for (final entry in pins.parityPayloads.entries) {
      final data = entry.value.map((pin) => pin.value).toList().rconcat();
      expect(pins.port(entry.key).value.toInt(), _oddByteParity(data),
          reason: entry.key);
    }
    expect(dut.checker.error.value, LogicValue.zero);

    for (var byte = 0; byte < 4; byte++) {
      dut.masks['PWDATACHK']!.put(1 << byte);
      expect(dut.checker.requestError.value, LogicValue.one,
          reason: 'write byte $byte, including unstrobed bytes');
    }
    dut.masks['PWDATACHK']!.put(0);
    dut.masks['PRDATACHK']!.put(1);
    expect(dut.checker.responseError.value, LogicValue.zero);
    pins.enable.put(1);
    pins.ready.put(1);
    pins.write.put(0);
    pins.strb.put(0);
    expect(dut.checker.responseError.value, LogicValue.one);
    pins.resetN.put(0);
    expect(dut.checker.error.value, LogicValue.zero);
    pins.resetN.put(1);
    pins.rData.put(LogicValue.filled(32, LogicValue.x));
    expect(dut.checker.responseError.value.isValid, isFalse);

    final initial = {
      for (final entry in dut.inputs.entries) entry.key: 0,
      'PRESETn': 1,
      'PSEL0': 1,
      'PWRITE': 1,
      'PADDR': 0x101,
      'PWDATA': 0x80010055,
      'PSTRB': 1,
    };
    final vectors = [
      Vector(initial, {
        'PADDRCHK': 0,
        'PCTRLCHK': 0,
        'PSEL0CHK': 0,
        'PSEL1CHK': 1,
        'PWDATACHK': 3,
        'PSTRBCHK': 0,
        'request_error': 0,
        'response_error': 0,
        'error': 0,
      }),
      Vector({'fault_PWDATACHK': 8}, {'request_error': 1, 'error': 1}),
      Vector({'PSEL0': 0}, {'request_error': 0, 'error': 0}),
      Vector({'fault_PSEL1CHK': 1}, {'request_error': 1, 'error': 1}),
      Vector({'PRESETn': 0}, {'request_error': 0, 'error': 0}),
      Vector({
        'PRESETn': 1,
        'fault_PSEL1CHK': 0,
        'fault_PWDATACHK': 0,
        'PSEL0': 1,
        'PWRITE': 0,
        'PSTRB': 0,
        'PENABLE': 1,
        'PREADY': 0,
        'fault_PRDATACHK': 1,
      }, {
        'error': 0
      }),
      Vector({'PREADY': 1}, {'response_error': 1, 'error': 1}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    checkIverilogVector(dut, vectors);
  });

  test('request checks apply in setup and cover every write byte', () async {
    final trace = _ParityTrace();
    trace.scenario = () async {
      await trace.edge({
        'PSEL0': 1,
        'PWRITE': 1,
        'PSTRB': 1,
      }, corrupt: [
        'PADDRCHK',
        'PCTRLCHK',
        'PENABLECHK',
        'PSTRBCHK',
        'PAUSERCHK',
        'PWUSERCHK',
      ], afterParity: {
        'PWDATA': 1 << 24,
      });
      await trace.edge({'PENABLE': 1, 'PREADY': 0});
      await trace.edge({'PREADY': 1});
    };
    await trace.start();
    expect(
        trace.checker.violations,
        unorderedEquals([
          for (final pin in [
            'PADDRCHK',
            'PCTRLCHK',
            'PENABLECHK',
            'PWDATACHK',
            'PSTRBCHK',
            'PAUSERCHK',
            'PWUSERCHK',
          ])
            startsWith('apb.parity.$pin:'),
        ]));
  });

  test('response checks distinguish setup, waits, read, and write completion',
      () async {
    final trace = _ParityTrace();
    const responses = [
      'PRDATACHK',
      'PSLVERRCHK',
      'PRUSERCHK',
      'PBUSERCHK',
    ];
    trace.scenario = () async {
      await trace.edge({
        'PSEL0': 1
      }, corrupt: [
        'PREADYCHK',
        ...responses,
        'PWDATACHK',
        'PSTRBCHK',
        'PWUSERCHK',
      ]);
      await trace.edge({'PENABLE': 1}, corrupt: responses);
      await trace.edge({}, corrupt: ['PREADYCHK', ...responses]);
      await trace.edge({'PREADY': 1}, corrupt: responses);
      await trace.edge({'PSEL0': 0, 'PENABLE': 0});
      await trace.edge({'PSEL0': 1, 'PWRITE': 1}, corrupt: responses);
      await trace.edge({'PENABLE': 1}, corrupt: responses);
    };
    await trace.start();
    expect(trace.checker.violations, [
      startsWith('apb.parity.PREADYCHK:'),
      startsWith('apb.parity.PRDATACHK:'),
      startsWith('apb.parity.PSLVERRCHK:'),
      startsWith('apb.parity.PRUSERCHK:'),
      startsWith('apb.parity.PBUSERCHK:'),
      startsWith('apb.parity.PSLVERRCHK:'),
      startsWith('apb.parity.PBUSERCHK:'),
    ]);
  });

  test('idle select and wakeup checks detect faults and unknowns, not reset',
      () async {
    final trace = _ParityTrace();
    trace.scenario = () async {
      await trace.edge({}, corrupt: ['PSEL1CHK', 'PWAKEUPCHK']);
      await trace.edge({'PRESETn': 0},
          corrupt: ['PSEL0CHK', 'PSEL1CHK', 'PWAKEUPCHK']);
      await trace.edge({'PRESETn': 1});
      await trace.edge({}, afterParity: {'PWAKEUPCHK': LogicValue.x});
      await trace
          .edge({'PSEL0': 1, 'PAUSER': LogicValue.filled(9, LogicValue.x)});
      await trace.edge({'PAUSER': 0, 'PENABLE': 1, 'PREADY': 1},
          afterParity: {'PRDATA': LogicValue.filled(32, LogicValue.x)});
    };
    await trace.start();
    expect(trace.checker.violations, [
      startsWith('apb.parity.PSEL1CHK:'),
      startsWith('apb.parity.PWAKEUPCHK:'),
      startsWith('apb.parity.PWAKEUPCHK:'),
      startsWith('apb.parity.PAUSERCHK:'),
      startsWith('apb.parity.PRDATACHK:'),
    ]);
  });
}
