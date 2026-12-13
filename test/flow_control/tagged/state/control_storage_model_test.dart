// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// control_storage_model_test.dart
// Four-state comparisons of control-state storage implementations.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

/// The software models anywhere beneath [module].
Iterable<MemoryModel> _memoryModels(Module module) sync* {
  for (final child in module.subModules) {
    if (child is MemoryModel) {
      yield child;
    }
    yield* _memoryModels(child);
  }
}

void main() {
  tearDown(Simulator.reset);

  test('generation storage matches flops', () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(0);
    final valid = Logic()..put(0);
    final mask = Logic(width: 3)..put(0);
    final tag = Logic(width: 2)..put(0);
    final generation = Logic(width: 2)..put(0);
    MultiTagGenerationTracker build(RegisterFileFunctor? storage) {
      final release = ReadyAndValidInterface(Logic(width: 3));
      release.valid <= valid;
      release.data <= mask;
      final observed = GenerationalTag(tagWidth: 2, generationWidth: 2);
      observed.tag <= tag;
      observed.generation <= generation;
      return MultiTagGenerationTracker(
        clk: clk,
        reset: reset,
        releaseMask: release,
        allocationTags: [tag],
        observedIdentities: [observed],
        capacity: 3,
        generationWidth: 2,
        storageImplementation: storage,
      );
    }

    await _compare(clk, reset, [valid, mask, tag, generation], build(null),
        build(registerFileModelFunctor));
  });

  test('scoreboard storage matches flops', () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(0);
    final busyValid = Logic()..put(0);
    final busyTag = Logic(width: 2)..put(0);
    final otherBusyValid = Logic()..put(0);
    final otherBusyTag = Logic(width: 2)..put(0);
    final readyValid = Logic()..put(0);
    final readyTag = Logic(width: 2)..put(0);
    final otherReadyValid = Logic()..put(0);
    final otherReadyTag = Logic(width: 2)..put(0);
    final restoreValid = Logic()..put(0);
    final restoreData = Logic(width: 3)..put(0);
    ReadyValidMultiScoreboard build(RegisterFileFunctor? storage) {
      final busy = ReadyAndValidInterface(Logic(width: 2));
      busy.valid <= busyValid;
      busy.data <= busyTag;
      final otherBusy = ReadyAndValidInterface(Logic(width: 2));
      otherBusy.valid <= otherBusyValid;
      otherBusy.data <= otherBusyTag;
      final ready = ReadyAndValidInterface(TagRelease(tagWidth: 2));
      ready.valid <= readyValid;
      ready.data.tag <= readyTag;
      final otherReady = ReadyAndValidInterface(TagRelease(tagWidth: 2));
      otherReady.valid <= otherReadyValid;
      otherReady.data.tag <= otherReadyTag;
      final restore = ReadyAndValidInterface(Logic(width: 3));
      restore.valid <= restoreValid;
      restore.data <= restoreData;
      return ReadyValidMultiScoreboard(
        clk: clk,
        reset: reset,
        markBusy: [busy, otherBusy],
        markReady: [ready, otherReady],
        queryTags: [busyTag, readyTag],
        capacity: 3,
        restore: restore,
        storageImplementation: storage,
      );
    }

    await _compare(
        clk,
        reset,
        [
          busyValid,
          busyTag,
          otherBusyValid,
          otherBusyTag,
          readyValid,
          readyTag,
          otherReadyValid,
          otherReadyTag,
          restoreValid,
          restoreData
        ],
        build(null),
        build(registerFileModelFunctor));
  });
}

Future<void> _compare(Logic clk, Logic reset, List<Logic> inputs, Module flop,
    Module model) async {
  await flop.build();
  await model.build();
  expect(_memoryModels(model), hasLength(1));
  expect(model.outputs.keys, unorderedEquals(flop.outputs.keys));

  final random = Random(9348);
  const states = ['0', '1', 'x', 'z'];
  void compare(int cycle, String phase) {
    for (final name in flop.outputs.keys) {
      expect(model.output(name).value, flop.output(name).value,
          reason: '$cycle $phase $name');
    }
  }

  for (var cycle = 0; cycle < 80; cycle++) {
    final time = 2 + cycle * 5;
    Simulator.registerAction(time, () {
      reset.put(cycle == 0 || cycle == 40
          ? 1
          : cycle == 70
              ? LogicValue.x
              : 0);
      for (final input in inputs) {
        final choices = cycle < 40 ? states.take(2).toList() : states;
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
