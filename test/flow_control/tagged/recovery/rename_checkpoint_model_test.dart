// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// rename_checkpoint_model_test.dart
// Tests behavioral backing for checkpoint snapshots.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('model-backed checkpoint snapshots match flop behavior', () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(0);
    final captureValid = List.generate(2, (_) => Logic()..put(0));
    final captureTag = List.generate(2, (_) => Logic(width: 2)..put(0));
    final mappings = List.generate(
        2, (_) => List.generate(3, (_) => Logic(width: 4)..put(0)));
    final releaseValid = Logic()..put(0);
    final releaseTag = Logic(width: 2)..put(0);
    final invalidateValid = Logic()..put(0);
    final invalidateMask = Logic(width: 3)..put(0);
    final clearValid = Logic()..put(0);
    final clearTag = Logic(width: 2)..put(0);
    final selected = Logic(width: 2)..put(0);

    RenameCheckpointBank build(RegisterFileFunctor? storage) {
      final captures = List.generate(2, (lane) {
        final port = ReadyAndValidInterface(Logic(width: 2));
        port.valid <= captureValid[lane];
        port.data <= captureTag[lane];
        return port;
      });
      final release = ReadyAndValidInterface(TagRelease(tagWidth: 2));
      release.valid <= releaseValid;
      release.data.tag <= releaseTag;
      final invalidate = ReadyAndValidInterface(Logic(width: 3));
      invalidate.valid <= invalidateValid;
      invalidate.data <= invalidateMask;
      final clear = ReadyAndValidInterface(TagRelease(tagWidth: 2));
      clear.valid <= clearValid;
      clear.data.tag <= clearTag;
      return RenameCheckpointBank(
        clk: clk,
        reset: reset,
        capture: captures[0],
        additionalCaptures: [captures[1]],
        release: release,
        invalidate: invalidate,
        clearEntries: [clear],
        liveMappings: mappings[0],
        additionalLiveMappings: [mappings[1]],
        selectedCheckpoint: selected,
        checkpointCount: 3,
        storageImplementation: storage,
      );
    }

    final flop = build(null);
    final model = build(registerFileModelFunctor);
    await flop.build();
    await model.build();
    void compare(int cycle, String phase) {
      for (var index = 0; index < 3; index++) {
        expect(model.selectedMappings[index].value,
            flop.selectedMappings[index].value,
            reason: '$cycle $phase mapping $index');
      }
      expect(model.selectedValid.value, flop.selectedValid.value);
      expect(model.invalidCapture.value, flop.invalidCapture.value);
      expect(model.overwrite.value, flop.overwrite.value);
      expect(model.invalidRelease.value, flop.invalidRelease.value);
      expect(model.doubleRelease.value, flop.doubleRelease.value);
    }

    final random = Random(1977);
    final controls = ['0', '1', 'x', 'z'];
    final tags = ['00', '01', '10', '11', '0x', 'z0'];
    final values = ['0000', '1001', '0110', '10xz'];
    String choose(List<String> values) => values[random.nextInt(values.length)];
    for (var cycle = 0; cycle < 100; cycle++) {
      final time = 2 + cycle * 5;
      Simulator.registerAction(time, () {
        reset.put(LogicValue.ofString(cycle == 0
            ? '1'
            : cycle % 27 == 0
                ? 'x'
                : '0'));
        for (var lane = 0; lane < 2; lane++) {
          captureValid[lane].put(LogicValue.ofString(choose(controls)));
          captureTag[lane].put(LogicValue.ofString(choose(tags)));
          for (final mapping in mappings[lane]) {
            mapping.put(LogicValue.ofString(choose(values)));
          }
        }
        releaseValid.put(LogicValue.ofString(choose(controls)));
        releaseTag.put(LogicValue.ofString(choose(tags)));
        invalidateValid.put(LogicValue.ofString(choose(controls)));
        invalidateMask.put(random.nextInt(8));
        clearValid.put(LogicValue.ofString(choose(controls)));
        clearTag.put(LogicValue.ofString(choose(tags)));
        selected.put(LogicValue.ofString(choose(tags)));
      });
      Simulator.registerAction(time + 1, () {
        compare(cycle, 'before');
        clk.put(1);
      });
      Simulator.registerAction(time + 2, () {
        compare(cycle, 'after');
        clk.put(0);
      });
    }
    await Simulator.run();
  });
}
