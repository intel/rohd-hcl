// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// multi_port_model_backing_test.dart
// Model-backed multi-port memories compared with flop storage.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../environment/icarus_test_utils.dart';

void main() {
  tearDown(Simulator.reset);

  test('default multi-port backing remains synthesizable', () async {
    final harness = _FunctorHarness(
        Logic(), Logic(), Logic(), Logic(), Logic(width: 2), Logic(width: 8),
        implementation: multiPortSynchronousMemoryFunctor);
    await harness.build();
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'writeEnable': 0,
        'readEnable': 0,
        'address': 1,
        'writeData': 0x5a,
      }, {}),
      Vector({'clk': 1}, {'valid': 0, 'data': 0}),
      Vector({'clk': 0, 'reset': 0, 'writeEnable': 1}, {}),
      Vector({'clk': 1}, {}),
      Vector({'clk': 0, 'writeEnable': 0, 'readEnable': 1}, {}),
      Vector({'clk': 1}, {'valid': 1, 'data': 0x5a}),
    ];
    await SimCompare.checkFunctionalVector(harness, vectors);
    checkIverilogVector(harness, vectors);
  });

  test('multi-port model functor instantiates sparse backing', () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(1);
    final writeEnable = Logic()..put(0);
    final readEnable = Logic()..put(0);
    final address = Logic(width: 2)..put(1);
    final data = Logic(width: 8)..put(0x5a);
    final harness =
        _FunctorHarness(clk, reset, writeEnable, readEnable, address, data);
    await harness.build();
    expect(harness.binding.contract.implementationKind,
        SynchronousMemoryImplementationKind.simulationOnly);
    expect(
        harness.subModules
            .whereType<MultiPortSynchronousMemory>()
            .single
            .subModules
            .whereType<MemoryModel>(),
        hasLength(1));
    await _cycle(clk);
    reset.inject(0);
    writeEnable.inject(1);
    await _cycle(clk);
    writeEnable.inject(0);
    readEnable.inject(1);
    await _cycle(clk);
    expect(harness.output('valid').value, LogicValue.one);
    expect(harness.output('data').value.toInt(), 0x5a);
  });

  for (final collision in SynchronousRamReadUnderWrite.values) {
    for (final policy in SynchronousMemoryBankConflictPolicy.values) {
      test('multi-port $collision $policy', () async {
        final clk = Logic()..put(0);
        final reset = Logic()..put(0);
        final controls = List.generate(2, (_) => _PortControls());
        MultiPortSynchronousMemory build(RegisterFileFunctor? storage) {
          final writes = [
            for (final c in controls)
              MaskedDataPortInterface(8, 2)
                ..en.gets(c.write)
                ..addr.gets(c.address)
                ..data.gets(c.data)
                ..mask.gets(c.mask[0])
          ];
          final reads = [
            for (final c in controls)
              SynchronousReadDataPortInterface(8, 2)
                ..en.gets(c.read)
                ..addr.gets(c.address)
          ];
          return MultiPortSynchronousMemory(
            clk: clk,
            reset: reset,
            writePorts: writes,
            readPorts: reads,
            entryCount: 3,
            readLatency: 2,
            conflictPolicy: policy,
            readUnderWrite: collision,
            storageImplementation: storage,
          );
        }

        await _compare(
            clk, reset, controls, build(null), build(registerFileModelFunctor));
      });
    }

    for (final policy in TrueDualPortWriteConflictPolicy.values) {
      test('true dual-port $collision $policy', () async {
        final clk = Logic()..put(0);
        final reset = Logic()..put(0);
        final controls = List.generate(2, (_) => _PortControls());
        List<TrueDualPortMemoryPort> ports() => [
              for (final c in controls)
                TrueDualPortMemoryPort(8, 2, maskWidth: 2)
                  ..writeEn.gets(c.write)
                  ..readEn.gets(c.read)
                  ..addr.gets(c.address)
                  ..writeData.gets(c.data)
                  ..writeMask!.gets(c.mask)
            ];
        final flop = TrueDualPortSynchronousMemory(
          clk: clk,
          reset: reset,
          ports: ports(),
          entryCount: 3,
          readLatency: 2,
          writeConflictPolicy: policy,
          readUnderWrite: collision,
        );
        final model = trueDualPortMemoryModelFunctor(
          clk: clk,
          reset: reset,
          ports: ports(),
          entryCount: 3,
          readLatency: 2,
          writeConflictPolicy: policy,
          readUnderWrite: collision,
          name: 'model',
        );
        await _compare(clk, reset, controls, flop, model);
      });
    }
  }
}

Future<void> _cycle(Logic clk) async {
  await Simulator.tick();
  clk.inject(1);
  await Simulator.tick();
  clk.inject(0);
  await Simulator.tick();
}

class _FunctorHarness extends Module {
  late final MultiPortSynchronousMemoryBinding binding;

  _FunctorHarness(Logic clk, Logic reset, Logic writeEnable, Logic readEnable,
      Logic address, Logic data,
      {MultiPortSynchronousMemoryFunctor implementation =
          multiPortSynchronousMemoryModelFunctor}) {
    final write = DataPortInterface<Logic>(8, 2)
      ..en.gets(addInput('writeEnable', writeEnable))
      ..addr.gets(addInput('address', address, width: 2))
      ..data.gets(addInput('writeData', data, width: 8));
    final read = SynchronousReadDataPortInterface(8, 2)
      ..en.gets(addInput('readEnable', readEnable))
      ..addr.gets(input('address'));
    binding = implementation(
      clk: addInput('clk', clk),
      reset: addInput('reset', reset),
      writePorts: [write],
      readPorts: [read],
      entryCount: 3,
      readLatency: 1,
      readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
      name: 'model',
    );
    addOutput('valid') <= read.valid;
    addOutput('data', width: 8) <= read.data;
  }
}

class _PortControls {
  final write = Logic()..put(0);
  final read = Logic()..put(0);
  final address = Logic(width: 2)..put(0);
  final data = Logic(width: 8)..put(0);
  final mask = Logic(width: 2)..put(0);

  Iterable<Logic> get inputs => [write, read, address, data, mask];
}

Future<void> _compare(Logic clk, Logic reset, List<_PortControls> controls,
    Module flop, Module model) async {
  await flop.build();
  await model.build();
  expect(model.subModules.whereType<MemoryModel>(), hasLength(1));
  expect(model.outputs.keys, unorderedEquals(flop.outputs.keys));
  final random = Random(1977);
  const states = ['0', '1', 'x', 'z'];
  void compare(int cycle, String phase) {
    for (final name in flop.outputs.keys) {
      expect(model.output(name).value, flop.output(name).value,
          reason: '$cycle $phase $name');
    }
  }

  for (var cycle = 0; cycle < 60; cycle++) {
    final time = 2 + cycle * 5;
    Simulator.registerAction(time, () {
      reset.put(cycle == 0 || cycle == 30
          ? 1
          : cycle == 50
              ? LogicValue.x
              : 0);
      for (final input in controls.expand((control) => control.inputs)) {
        final choices = cycle < 30 ? states.take(2).toList() : states;
        input.put(LogicValue.ofString(List.generate(
                input.width, (_) => choices[random.nextInt(choices.length)])
            .join()));
      }
    });
    Simulator.registerAction(time + 1, () {
      compare(cycle, 'before');
      clk.put(1);
    });
    Simulator.registerAction(time + 2, () => compare(cycle, 'after'));
    Simulator.registerAction(time + 3, () => clk.put(0));
  }
  await Simulator.run();
}
