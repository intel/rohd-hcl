// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// index_pool_model_test.dart
// Compares allocator ownership models with synthesizable implementations.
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

  for (final banked in [false, true]) {
    test('${banked ? 'banked' : 'flat'} model matches ownership flops',
        () async {
      final clk = Logic()..put(0);
      final reset = Logic()..put(0);
      final quiesce = Logic()..put(0);
      final allocationReady = List.generate(2, (_) => Logic()..put(0));
      final releaseValid = List.generate(2, (_) => Logic()..put(0));
      final releaseTag = List.generate(2, (_) => Logic(width: 3)..put(0));
      final restoreValid = Logic()..put(0);
      final restoreData = Logic(width: 5)..put(0);

      Module build({required bool model}) {
        final allocations = [
          for (final ready in allocationReady)
            ReadyAndValidInterface(Logic(width: 3))..ready.gets(ready)
        ];
        final releases = [
          for (var lane = 0; lane < 2; lane++)
            ReadyAndValidInterface(TagRelease(tagWidth: 3))
              ..valid.gets(releaseValid[lane])
              ..data.tag.gets(releaseTag[lane])
        ];
        final restore = ReadyAndValidInterface(Logic(width: 5))
          ..valid.gets(restoreValid)
          ..data.gets(restoreData);
        if (banked) {
          return ReadyValidBankedIndexPool(
            clk: clk,
            reset: reset,
            quiesce: quiesce,
            allocations: allocations,
            releases: releases,
            restore: restore,
            capacity: 5,
            initiallyAvailableIndices: [1, 2, 4],
            bankImplementation:
                model ? readyValidMultiIndexPoolModelFunctor : null,
          );
        }
        return ReadyValidMultiIndexPool(
          clk: clk,
          reset: reset,
          quiesce: quiesce,
          allocations: allocations,
          releases: releases,
          restore: restore,
          capacity: 5,
          initiallyAvailableIndices: [1, 2, 4],
          storageImplementation: model ? registerFileModelFunctor : null,
        );
      }

      final flop = build(model: false);
      final model = build(model: true);
      await flop.build();
      await model.build();
      expect(model.outputs.keys, unorderedEquals(flop.outputs.keys));
      if (banked) {
        expect(
            (model as ReadyValidBankedIndexPool)
                .banks
                .whereType<ReadyValidMultiIndexPool>()
                .every((bank) => _memoryModels(bank).isNotEmpty),
            isTrue);
      } else {
        expect(_memoryModels(model), hasLength(1));
      }

      final inputs = [
        quiesce,
        ...allocationReady,
        ...releaseValid,
        ...releaseTag,
        restoreValid,
        restoreData
      ];
      final random = Random(8391);
      const states = ['0', '1', 'x', 'z'];
      void compare(int cycle, String phase) {
        for (final name in flop.outputs.keys) {
          expect(model.output(name).value, flop.output(name).value,
              reason: '$cycle $phase $name');
        }
      }

      for (var cycle = 0; cycle < 100; cycle++) {
        final time = 2 + cycle * 5;
        Simulator.registerAction(time, () {
          if (cycle < 8) {
            reset.put(cycle == 0 ? 1 : 0);
            for (final input in inputs) {
              input.put(0);
            }
            if (cycle == 1) {
              allocationReady[0].put(1);
            } else if (cycle == 2) {
              allocationReady[0].put(1);
              releaseValid[0].put(1);
            } else if (cycle == 3) {
              allocationReady[1].put(1);
            } else if (cycle == 4) {
              quiesce.put(1);
              for (final ready in allocationReady) {
                ready.put(1);
              }
            } else if (cycle == 5) {
              quiesce.put(1);
              restoreValid.put(1);
              restoreData.put(0x15);
            } else if (cycle == 6) {
              for (final valid in releaseValid) {
                valid.put(1);
              }
            } else if (cycle == 7) {
              releaseValid[0].put(1);
              releaseTag[0].put(7);
            }
            return;
          }
          reset.put(cycle == 0 || cycle == 50
              ? 1
              : cycle == 90
                  ? LogicValue.x
                  : 0);
          for (final input in inputs) {
            final choices = cycle < 50 ? states.take(2).toList() : states;
            input.put(LogicValue.ofString(List.generate(
                    input.width, (_) => choices[random.nextInt(choices.length)])
                .join()));
          }
        });
        Simulator.registerAction(time + 1, () {
          compare(cycle, 'before');
          clk.put(1);
        });
        Simulator.registerAction(time + 2, () {
          compare(cycle, 'after');
          if (cycle == 5) {
            expect(
                flop.output('allocatedMask').value, LogicValue.ofInt(0x15, 5));
          }
        });
        Simulator.registerAction(time + 3, () => clk.put(0));
      }
      await Simulator.run();
    });
  }
}
