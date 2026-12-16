// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// case_associative_memory_test.dart
// Tests for exact-case associative memory compatibility with legacy CAM.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

// The reference is deliberately the deprecated CAM.
// ignore_for_file: deprecated_member_use_from_same_package

enum _Kind { legacy, rtl, model }

class _Key extends LogicStructure {
  _Key({String name = 'key'})
      : super([Logic(name: 'low', width: 4), Logic(name: 'high', width: 4)],
            name: name);

  @override
  _Key clone({String? name}) => _Key(name: name ?? this.name);
}

class _Harness extends Module {
  _Harness(_Kind kind)
      : super(name: 'case_cam_harness', definitionName: 'CaseCamHarness') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final writes = List.generate(2, (i) {
      final port =
          TypedAssociativeUpdatePortInterface(Logic(width: 4), indexWidth: 2);
      port.en <= addInput('we$i', Logic());
      port.index <= addInput('addr$i', Logic(width: 2), width: 2);
      port.key <= addInput('data$i', Logic(width: 4), width: 4);
      port.entryValid <= addInput('valid$i', Logic());
      return port;
    });
    final lookup =
        TypedAssociativeLookupPortInterface(Logic(width: 4), indexWidth: 2);
    lookup.key <= addInput('key', Logic(width: 4), width: 4);
    lookup.en <= addInput('lookupEn', Logic());
    addOutput('hit') <= lookup.hit;
    addOutput('index', width: 2) <= lookup.index;
    if (kind == _Kind.legacy) {
      final oldWrites = [
        for (final write in writes)
          TagInterface<Logic>(2, 4)
            ..en.gets(write.en)
            ..idx.gets(write.index)
            ..tag.gets(write.key)
            ..hit.gets(write.entryValid),
      ];
      final oldLookup = TagInterface<Logic>(2, 4)
        ..en.gets(lookup.en)
        ..tag.gets(lookup.key);
      lookup.hit <= oldLookup.hit;
      lookup.index <= oldLookup.idx;
      final cam = Cam<Logic>(clk, reset, oldWrites, [oldLookup],
          numEntries: 3, enableValidTracking: true);
      addOutput('count', width: 2) <= cam.validCount!;
      addOutput('full') <= cam.full!;
      addOutput('empty') <= cam.empty!;
    } else {
      final cam = MemoryConfigurationScope.run(
          MemoryConfiguration(
              backing: kind == _Kind.model
                  ? MemoryBacking.model
                  : MemoryBacking.flop),
          () => CaseAssociativeMemory(clk, reset, writes, [lookup],
              entryCount: 3, enableValidTracking: true));
      addOutput('count', width: 2) <= cam.validCount!;
      addOutput('full') <= cam.full!;
      addOutput('empty') <= cam.empty!;
    }
  }
}

void main() {
  tearDown(Simulator.reset);

  test('deprecated Cam, RTL and model agree through edge cases', () async {
    final instances = [for (final kind in _Kind.values) _Harness(kind)];
    for (final instance in instances) {
      await instance.build();
    }
    final stimuli = <Map<String, dynamic>>[
      {
        'clk': 0,
        'reset': 1,
        'we0': 0,
        'we1': 0,
        'addr0': 0,
        'addr1': 0,
        'data0': 0,
        'data1': 0,
        'valid0': 0,
        'valid1': 0,
        'key': 5,
        'lookupEn': 0,
      },
      {'clk': 1},
      {
        'clk': 0,
        'reset': 0,
        'we0': 1,
        'we1': 1,
        'addr0': 0,
        'addr1': 1,
        'data0': 5,
        'data1': 5,
        'valid0': 1,
        'valid1': 1,
      },
      {'clk': 1},
      {'clk': 0, 'addr0': 0, 'addr1': 0, 'data0': 3, 'data1': 7, 'key': 7},
      {'clk': 1},
      {'clk': 0, 'we1': 0, 'addr0': 1, 'valid0': 0, 'key': 5},
      {'clk': 1},
      {
        'clk': 0,
        'valid0': 1,
        'data0': LogicValue.ofString('10x1'),
        'key': LogicValue.ofString('10x1'),
        'lookupEn': LogicValue.x,
      },
      {'clk': 1},
      // Z is normalized to X when stored.
      {'clk': 0, 'data0': LogicValue.ofString('10z1')},
      {'clk': 1},
      {'clk': 0, 'key': LogicValue.ofString('10z1'), 'we0': 0},
      // Unknown update selection corrupts affected state.
      {'we1': 1, 'addr1': LogicValue.ofString('x0'), 'valid1': 1},
      {'clk': 1},
      {'clk': 0, 'reset': LogicValue.x, 'we1': 0},
      {'clk': 1},
      {'clk': LogicValue.x},
      {'clk': 0, 'reset': 1},
      {'clk': 1},
    ];
    for (final (step, values) in stimuli.indexed) {
      Simulator.registerAction(1 + step * 10, () {
        for (final instance in instances) {
          for (final value in values.entries) {
            instance.input(value.key).put(value.value);
          }
        }
        unawaited(Simulator.postTick.first.then((_) {
          for (final reference in instances.first.outputs.entries) {
            for (final instance in instances.skip(1)) {
              expect(
                  instance.output(reference.key).value, reference.value.value,
                  reason: 'step $step ${reference.key}');
            }
          }
          void check(String name, dynamic value) => expect(
              instances.first.output(name).value,
              value is LogicValue
                  ? value
                  : LogicValue.ofInt(
                      value as int, instances.first.output(name).width),
              reason: 'step $step $name');
          switch (step) {
            case 1:
              check('empty', 1);
            case 3:
              check('count', 2);
              check('hit', 1);
              check('index', 0);
            case 5:
              check('hit', 1);
              check('index', 0);
            case 7:
              check('hit', 0);
            case 9:
            case 11:
              check('hit', 1);
              check('index', 1);
            case 12:
              check('hit', 0);
            case 19:
              check('empty', 1);
          }
        }));
      });
    }
    await Simulator.run();
    expect(instances[1].dumpSystemVerilog(), contains('case'));
    final model = instances[2].dumpSystemVerilog();
    expect(model, contains('always @(clk)'));
  });

  test('randomized four-state legacy/RTL/model miter', () async {
    final instances = [for (final kind in _Kind.values) _Harness(kind)];
    for (final instance in instances) {
      await instance.build();
    }
    final random = Random(53);
    LogicValue value(int width) {
      const bits = '00001111xz';
      return LogicValue.ofString(
          List.generate(width, (_) => bits[random.nextInt(bits.length)])
              .join());
    }

    for (var cycle = 0; cycle < 150; cycle++) {
      final values = <String, dynamic>{
        'clk': 0,
        'reset': cycle % 31 == 0 ? 1 : 0,
        'key': value(4),
        'lookupEn': value(1),
        for (var i = 0; i < 2; i++) ...{
          'we$i': value(1),
          'addr$i': value(2),
          'data$i': value(4),
          'valid$i': value(1),
        }
      };
      for (var half = 0; half < 2; half++) {
        Simulator.registerAction(1 + cycle * 20 + half * 10, () {
          for (final instance in instances) {
            for (final v in (half == 0 ? values : {'clk': 1}).entries) {
              instance.input(v.key).put(v.value);
            }
          }
          unawaited(Simulator.postTick.first.then((_) {
            for (final output in instances.first.outputs.entries) {
              for (final instance in instances.skip(1)) {
                expect(instance.output(output.key).value, output.value.value,
                    reason: 'cycle $cycle half $half ${output.key}');
              }
            }
          }));
        });
      }
    }
    await Simulator.run();
  });

  for (final backing in [MemoryBacking.flop, MemoryBacking.model]) {
    test('typed keys retain their schema with $backing', () async {
      final clk = Logic()..put(0);
      final reset = Logic()..put(1);
      final update = TypedAssociativeUpdatePortInterface(_Key(), indexWidth: 2);
      final lookup = TypedAssociativeLookupPortInterface(_Key(), indexWidth: 2);
      update.en.put(0);
      update.index.put(1);
      update.entryValid.put(1);
      update.key.put(0xa5);
      lookup.key.put(0xa5);
      lookup.en.put(0);
      final cam = CaseAssociativeMemory(clk, reset, [update], [lookup],
          entryCount: 3,
          memoryConfiguration: MemoryConfiguration(backing: backing));
      expect(cam.input('update_key_0'), isA<_Key>());
      expect(cam.input('lookup_key_0'), isA<_Key>());
      await cam.build();
      Simulator.registerAction(1, () => clk.put(1));
      Simulator.registerAction(11, () {
        clk.put(0);
        reset.put(0);
        update.en.put(1);
      });
      Simulator.registerAction(21, () => clk.put(1));
      Simulator.registerAction(31, () {
        expect(lookup.hit.value, LogicValue.one);
        expect(lookup.index.value.toInt(), 1);
      });
      await Simulator.run();
    });
  }

  test('validates geometry, match vectors and scoped backing', () {
    TypedAssociativeLookupPortInterface<Logic> lookup(
            {int indexWidth = 2, int? matches}) =>
        TypedAssociativeLookupPortInterface(Logic(width: 4),
            indexWidth: indexWidth, matchEntryCount: matches);
    expect(() => CaseAssociativeMemory(Logic(), Logic(), [], [], entryCount: 1),
        throwsArgumentError);
    expect(
        () => CaseAssociativeMemory(
            Logic(), Logic(), [], [lookup(indexWidth: 1)],
            entryCount: 3),
        throwsArgumentError);
    expect(
        () => CaseAssociativeMemory(Logic(), Logic(), [], [lookup(matches: 3)],
            entryCount: 3),
        throwsArgumentError);
    expect(
        () => CaseAssociativeMemory(Logic(), Logic(), [], [lookup()],
            memoryConfiguration: const MemoryConfiguration(
                backing: MemoryBacking.sram,
                sramFunctor: synchronousRegisterFileFunctor)),
        throwsUnsupportedError);
    final cam = MemoryConfigurationScope.run(
        const MemoryConfiguration(backing: MemoryBacking.model),
        () => CaseAssociativeMemory(Logic(), Logic(), [], [lookup()],
            entryCount: 3,
            memoryConfiguration:
                const MemoryConfiguration(backing: MemoryBacking.flop)));
    expect(cam.backing, MemoryBacking.flop);
    expect(cam.validCount, isNull);
    expect(cam.readLatency, 0);
  });

  test('exact-case generated RTL runs in Icarus', () async {
    final rtl = _Harness(_Kind.rtl);
    await rtl.build();
    final dir = Directory('build/case_cam_icarus_$pid');
    await dir.create(recursive: true);
    try {
      await File('${dir.path}/dut.sv').writeAsString(rtl.dumpSystemVerilog());
      await File('${dir.path}/tb.sv').writeAsString(r'''
module testbench;
  reg clk=0, reset=1, we0=0, we1=0, valid0=0, valid1=0, lookupEn=0;
  reg [1:0] addr0=0, addr1=0;
  reg [3:0] data0=0, data1=0, key=0;
  wire hit, full, empty;
  wire [1:0] index, count;
  CaseCamHarness dut(.*);
  initial begin
    #1 clk=1; #1 clk=0; reset=0;
    we0=1; valid0=1; addr0=1; data0=4'b10x1; key=4'b10x1;
    #1 clk=1; #1;
    if (hit !== 1 || index !== 1 || count !== 1)
      $fatal(1, "exact X-key lookup mismatch");
    clk=0; key=4'b10z1;
    #1;
    if (hit !== 0 || index !== 0)
      $fatal(1, "X/Z distinction mismatch");
    $finish;
  end
endmodule
''');
      if (!SimCompare.canRunIcarus()) {
        return;
      }
      final compile = await Process.run('iverilog', [
        '-g2012',
        '-s',
        'testbench',
        '-o',
        '${dir.path}/sim',
        '${dir.path}/dut.sv',
        '${dir.path}/tb.sv'
      ]);
      expect(compile.exitCode, 0,
          reason: '${compile.stdout}\n${compile.stderr}');
      final result = await Process.run('vvp', ['${dir.path}/sim']);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
