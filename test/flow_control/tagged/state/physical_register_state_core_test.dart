// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// physical_register_state_core_test.dart
// Tests direct and ready/valid physical-register writeback and wakeup.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../../environment/icarus_test_utils.dart';

enum _Boundary { actions, scheduledWakeups, readyValid }

Logic _result(ExecutionWritebackEvent<Logic> writeback) => writeback.result;

class _PhysicalStateHarness extends Module {
  static const capacity = 6;
  static const tagWidth = 3;
  static const valueWidth = 8;

  _PhysicalStateHarness(_Boundary boundary)
      : super(definitionName: 'PhysicalRegisterStateHarness_${boundary.name}') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final markBusy = addInput('markBusy', Logic());
    final busyTag =
        addInput('busyTag', Logic(width: tagWidth), width: tagWidth);
    final readTag =
        addInput('readTag', Logic(width: tagWidth), width: tagWidth);
    final restore = addInput('restore', Logic());
    final restoreBits =
        addInput('restoreBits', Logic(width: capacity), width: capacity);
    final writebacks = [
      for (var lane = 0; lane < 2; lane++) addInput('writeback$lane', Logic()),
    ];
    final wakeupTaken = [
      for (var lane = 0; lane < 2; lane++)
        addInput('wakeupTaken$lane', Logic()),
    ];
    final writebackData = [
      for (var lane = 0; lane < 2; lane++)
        ExecutionWritebackEvent(
          Logic(name: 'result$lane', width: valueWidth),
          destinationWidth: tagWidth,
          domainWidth: 1,
        ),
    ];
    for (var lane = 0; lane < 2; lane++) {
      writebackData[lane].result <=
          addInput('result$lane', Logic(width: valueWidth), width: valueWidth);
      writebackData[lane].destination <=
          addInput('destination$lane', Logic(width: tagWidth), width: tagWidth);
      writebackData[lane].domain <= Const(0);
      writebackData[lane].exception <= addInput('exception$lane', Logic());
      writebackData[lane].replay <= Const(0);
    }

    final Module state;
    final List<Logic> canWriteback;
    final List<Logic> wakeupValid;
    final WakeupEvent<Logic> wakeup;
    final Logic queryBusy;
    final Logic readValue;
    if (boundary == _Boundary.readyValid) {
      final busy = ReadyAndValidInterface(Logic(width: tagWidth))
        ..valid.gets(markBusy)
        ..data.gets(busyTag);
      final writebackChannels = [
        for (var lane = 0; lane < 2; lane++)
          ReadyAndValidInterface(writebackData[lane])
            ..valid.gets(writebacks[lane]),
      ];
      final wakeups = [
        for (var lane = 0; lane < 2; lane++)
          ReadyAndValidInterface(
              WakeupEvent(Logic(width: valueWidth), tagWidth: tagWidth))
            ..ready.gets(wakeupTaken[lane]),
      ];
      final restoreChannel = ReadyAndValidInterface(Logic(width: capacity))
        ..valid.gets(restore)
        ..data.gets(restoreBits);
      final shell = ReadyValidPhysicalRegisterState<Logic>(
        clk: clk,
        reset: reset,
        markBusy: [busy],
        writebacks: writebackChannels,
        readTags: [readTag],
        capacity: capacity,
        valueWidth: valueWidth,
        wakeups: wakeups,
        restore: restoreChannel,
        wakeupValue: _result,
        policyIdentity: 'extractResult',
      );
      state = shell;
      canWriteback = [
        for (final channel in writebackChannels) channel.ready,
      ];
      wakeupValid = [for (final channel in wakeups) channel.valid];
      wakeup = wakeups.first.data;
      queryBusy = shell.queryBusy.single;
      readValue = shell.readValues.single;
      addOutput('busyResources', width: capacity) <= shell.busyResources;
    } else {
      final core = PhysicalRegisterState<Logic>(
        clk: clk,
        reset: reset,
        markBusy: [markBusy],
        busyTags: [busyTag],
        writebacks: writebacks,
        writebackData: writebackData,
        readTags: [readTag],
        capacity: capacity,
        valueWidth: valueWidth,
        wakeupValue: _result,
        policyIdentity: 'extractResult',
        wakeupTransfers: boundary == _Boundary.scheduledWakeups
            ? const []
            : [
                for (var lane = 0; lane < 2; lane++)
                  StaticOrRuntimeParameter.runtime(wakeupTaken[lane],
                      name: 'wakeupTransfer$lane'),
              ],
        restore: restore,
        restoreBusyResources: restoreBits,
      );
      state = core;
      canWriteback = core.canWriteback;
      wakeupValid = core.wakeupValid;
      wakeup = core.wakeupData.first;
      queryBusy = core.queryBusy.single;
      readValue = core.readValues.single;
      addOutput('busyResources', width: capacity) <= core.busyResources;
    }

    for (var lane = 0; lane < 2; lane++) {
      addOutput('canWriteback$lane') <= canWriteback[lane];
      addOutput('wakeupValid$lane') <= wakeupValid[lane];
    }
    addOutput('wakeupTag', width: tagWidth) <= wakeup.tag;
    addOutput('wakeupValue', width: valueWidth) <= wakeup.data;
    addOutput('queryBusy') <= queryBusy;
    addOutput('readValue', width: valueWidth) <= readValue;
    addOutput('suppressedWritebacks', width: 2) <=
        state.output('suppressedWritebacks');
  }
}

Map<String, int> _idle() => {
      'clk': 0,
      'reset': 0,
      'markBusy': 0,
      'busyTag': 0,
      'readTag': 3,
      'restore': 0,
      'restoreBits': 0x08,
      for (var lane = 0; lane < 2; lane++) ...{
        'writeback$lane': 0,
        'wakeupTaken$lane': 0,
        'result$lane': 0,
        'destination$lane': 0,
        'exception$lane': 0,
      },
    };

void main() {
  tearDown(Simulator.reset);

  for (final boundary in [_Boundary.actions, _Boundary.readyValid]) {
    test('${boundary.name} hold writebacks for wakeups and order updates',
        () async {
      final dut = _PhysicalStateHarness(boundary);
      await dut.build();
      final vectors = [
        Vector({..._idle(), 'reset': 1}, {}),
        Vector(
            {'clk': 1}, {'queryBusy': 0, 'readValue': 0, 'busyResources': 0}),
        Vector({'clk': 0, 'reset': 0, 'markBusy': 1, 'busyTag': 3},
            {'queryBusy': 1}),
        Vector({'clk': 1}, {'queryBusy': 1, 'busyResources': 0x08}),
        // An eligible writeback is not taken until its wakeup is.
        Vector({
          'clk': 0,
          'markBusy': 0,
          'writeback0': 1,
          'destination0': 3,
          'result0': 0x5a,
        }, {
          'canWriteback0': 0,
          'wakeupValid0': 1,
          'wakeupValid1': 0,
          'wakeupTag': 3,
          'wakeupValue': 0x5a,
          'suppressedWritebacks': 0,
          'queryBusy': 1,
          'readValue': 0,
        }),
        Vector({'clk': 1}, {'queryBusy': 1, 'readValue': 0}),
        Vector({'clk': 0, 'wakeupTaken0': 1},
            {'canWriteback0': 1, 'queryBusy': 0, 'readValue': 0x5a}),
        Vector({'clk': 1},
            {'queryBusy': 0, 'readValue': 0x5a, 'busyResources': 0}),
        // An exceptional writeback is consumed without a wakeup or a write.
        Vector({
          'clk': 0,
          'wakeupTaken0': 0,
          'result0': 0xa5,
          'exception0': 1,
        }, {
          'canWriteback0': 1,
          'wakeupValid0': 0,
          'suppressedWritebacks': 1,
          'readValue': 0x5a,
        }),
        Vector({'clk': 1}, {'readValue': 0x5a}),
        // Readiness precedes reservation, and the last writeback lane's
        // value is stored, at the last register.
        Vector({
          'clk': 0,
          'exception0': 0,
          'wakeupTaken0': 1,
          'wakeupTaken1': 1,
          'markBusy': 1,
          'busyTag': 5,
          'destination0': 5,
          'result0': 0x11,
          'writeback1': 1,
          'destination1': 5,
          'result1': 0x22,
          'readTag': 5,
        }, {
          'canWriteback1': 1,
          'wakeupValid1': 1,
          'suppressedWritebacks': 0,
          'queryBusy': 1,
        }),
        Vector({'clk': 1}, {'queryBusy': 1, 'readValue': 0x22}),
        // A restore replaces the busy bitmap.
        Vector({
          'clk': 0,
          'markBusy': 0,
          'writeback0': 0,
          'writeback1': 0,
          'restore': 1,
          'readTag': 3,
        }, {
          'queryBusy': 1
        }),
        Vector({'clk': 1}, {'queryBusy': 1, 'busyResources': 0x08}),
        Vector({'clk': 0, 'restore': 0, 'readTag': 5},
            {'queryBusy': 0, 'readValue': 0x22}),
      ];
      await SimCompare.checkFunctionalVector(dut, vectors);
      checkIverilogVector(dut, vectors);
    });
  }

  test('scheduled wakeups take each writeback without a transfer input',
      () async {
    final dut = _PhysicalStateHarness(_Boundary.scheduledWakeups);
    await dut.build();
    final core =
        dut.subModules.whereType<PhysicalRegisterState<Logic>>().single;
    expect(core.tryInput('wakeupTransfer0'), isNull);
    final vectors = [
      Vector({..._idle(), 'reset': 1}, {}),
      Vector({'clk': 1}, {'queryBusy': 0}),
      Vector({'clk': 0, 'reset': 0, 'markBusy': 1, 'busyTag': 3},
          {'queryBusy': 1}),
      Vector({'clk': 1}, {'queryBusy': 1}),
      Vector({
        'clk': 0,
        'markBusy': 0,
        'writeback0': 1,
        'destination0': 3,
        'result0': 0x5a,
      }, {
        'canWriteback0': 1,
        'wakeupValid0': 1,
        'wakeupValue': 0x5a,
        'queryBusy': 0,
        'readValue': 0x5a,
      }),
      Vector({'clk': 1}, {'queryBusy': 0, 'readValue': 0x5a}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    checkIverilogVector(dut, vectors);
  });

  test('rejects wakeup transfers without a value and mismatched geometry', () {
    PhysicalRegisterState<Logic> create({
      int destinationWidth = 3,
      int resultWidth = 8,
      bool wakeupValue = false,
      String policyIdentity = 'extractResult',
      List<StaticOrRuntimeParameter?> wakeupTransfers = const [],
    }) =>
        PhysicalRegisterState<Logic>(
          clk: Logic(),
          reset: Logic(),
          markBusy: [Logic()],
          busyTags: [Logic(width: 3)],
          writebacks: [Logic()],
          writebackData: [
            ExecutionWritebackEvent(Logic(width: resultWidth),
                destinationWidth: destinationWidth, domainWidth: 1),
          ],
          readTags: [Logic(width: 3)],
          capacity: 8,
          valueWidth: 8,
          wakeupValue: wakeupValue ? _result : null,
          policyIdentity: policyIdentity,
          wakeupTransfers: wakeupTransfers,
        );
    final taken = StaticOrRuntimeParameter.runtime(Logic(), name: 'taken');

    expect(create, returnsNormally);
    expect(() => create(wakeupValue: true, policyIdentity: 'default'),
        throwsArgumentError);
    expect(
        create(wakeupValue: true).definitionName,
        isNot(create(wakeupValue: true, wakeupTransfers: [taken])
            .definitionName));
    expect(() => create(destinationWidth: 4), throwsArgumentError);
    expect(() => create(wakeupTransfers: [taken]), throwsArgumentError);
    expect(() => create(wakeupValue: true, wakeupTransfers: [taken, taken]),
        throwsArgumentError);
    expect(
        () => create(wakeupValue: true, wakeupTransfers: [
              StaticOrRuntimeParameter.staticValue(value: false, name: 'taken')
            ]),
        throwsArgumentError);
    expect(() => create(resultWidth: 7), throwsArgumentError);
  });
}
