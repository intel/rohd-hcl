// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// associative_invalidate_memory_test.dart
// Tests for associative memory invalidate-by-key behavior.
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

class _Harness extends Module {
  late final AssociativeInvalidateMemory memory;

  _Harness(MemoryBacking backing)
      : super(name: 'cam_harness', definitionName: 'CamInvalidateHarness') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final writes = List.generate(2, (i) {
      final port = DataPortInterface<Logic>(4, 2);
      port.en <= addInput('we$i', Logic());
      port.addr <= addInput('addr$i', Logic(width: 2), width: 2);
      port.data <= addInput('data$i', Logic(width: 4), width: 4);
      return port;
    });
    final lookups = List.generate(2, (i) {
      final port = AssociativeInvalidateLookupPort(indexWidth: 2, keyWidth: 4);
      port.key <= addInput('key$i', Logic(width: 4), width: 4);
      port.invalidate <= addInput('inv$i', Logic());
      addOutput('hit$i') <= port.hit;
      addOutput('index$i', width: 2) <= port.index;
      return port;
    });
    memory = MemoryConfigurationScope.run(
        MemoryConfiguration(backing: backing),
        () => AssociativeInvalidateMemory(clk, reset, writes, lookups,
            entryCount: 3, enableValidTracking: true));
    addOutput('count', width: 2) <= memory.validCount!;
    addOutput('full') <= memory.full!;
    addOutput('empty') <= memory.empty!;
  }
}

/// A configurable two-write, two-lookup harness.
class _SizedHarness extends Module {
  _SizedHarness(MemoryBacking backing,
      {required int entryCount, required int keyWidth})
      : super(name: 'sized_harness') {
    final indexWidth = max(1, (entryCount - 1).bitLength);
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final writes = List.generate(2, (i) {
      final port = DataPortInterface<Logic>(keyWidth, indexWidth);
      port.en <= addInput('we$i', Logic());
      port.addr <=
          addInput('addr$i', Logic(width: indexWidth), width: indexWidth);
      port.data <= addInput('data$i', Logic(width: keyWidth), width: keyWidth);
      return port;
    });
    final lookups = List.generate(2, (i) {
      final port = AssociativeInvalidateLookupPort(
          indexWidth: indexWidth, keyWidth: keyWidth);
      port.key <= addInput('key$i', Logic(width: keyWidth), width: keyWidth);
      port.invalidate <= addInput('inv$i', Logic());
      addOutput('hit$i') <= port.hit;
      addOutput('index$i', width: indexWidth) <= port.index;
      return port;
    });
    final memory = AssociativeInvalidateMemory(clk, reset, writes, lookups,
        entryCount: entryCount,
        enableValidTracking: true,
        memoryConfiguration: MemoryConfiguration(backing: backing));
    addOutput('count', width: memory.validCount!.width) <= memory.validCount!;
    addOutput('full') <= memory.full!;
    addOutput('empty') <= memory.empty!;
  }
}

void main() {
  tearDown(Simulator.reset);

  test('nested RTL/model equivalence, all-match invalidation and priority',
      () async {
    final rtl = _Harness(MemoryBacking.flop);
    final model = _Harness(MemoryBacking.model);
    await rtl.build();
    await model.build();
    expect(rtl.memory.readLatency, 0);
    expect(rtl.memory.backing, MemoryBacking.flop);
    expect(model.memory.backing, MemoryBacking.model);
    final stimuli = <Map<String, dynamic>>[
      {
        'clk': 0,
        'reset': 1,
        'we0': 0,
        'addr0': 0,
        'data0': 0,
        'we1': 0,
        'addr1': 0,
        'data1': 0,
        'key0': 5,
        'inv0': 0,
        'key1': 9,
        'inv1': 0,
      },
      {'clk': 1},
      // Port 1 writes data0 even though port 0 is disabled.
      {'clk': 0, 'reset': 0, 'we1': 1, 'addr1': 0, 'data0': 5, 'data1': 9},
      {'clk': 1},
      // Two writes to different addresses both use data0.
      {'clk': 0, 'we0': 1, 'addr0': 1, 'addr1': 2},
      {'clk': 1},
      // Invalidate all three duplicates while writing the same locations.
      {'clk': 0, 'inv0': 1, 'data0': 9},
      {'clk': 1},
      // Lookup key 9 was not installed due to invalidation priority.
      {'clk': 0, 'we0': 0, 'we1': 0, 'inv0': 0},
      // Concurrent duplicate-address writes still use port 0 data.
      {
        'we0': 1,
        'we1': 1,
        'addr0': 1,
        'addr1': 1,
        'data0': 6,
        'data1': 7,
        'key0': 6,
        'key1': 7
      },
      {'clk': 1},
      {'clk': 0, 'we0': 0, 'we1': 0, 'key0': LogicValue.ofString('x110')},
      // Unknown lookup is pessimistic, even if a known entry exists.
      {'key0': 6, 'we0': 1, 'addr0': 0, 'data0': LogicValue.ofString('10x1')},
      {'clk': 1},
      // Earlier unknown case item poisons a later known match.
      {'clk': 0, 'we0': 0},
      // Unknown reset synchronously poisons all state.
      {'reset': LogicValue.x},
      {'clk': 1},
      {'clk': 0, 'reset': 1},
      {'clk': 1},
      {'clk': 0, 'reset': 0, 'we0': 1, 'addr0': 0, 'data0': 5},
      {'clk': 1},
      {'clk': 0, 'addr0': 1, 'data0': 6},
      {'clk': 1},
      {'clk': 0, 'we0': 0, 'key0': 5, 'key1': 6, 'inv0': 1, 'inv1': 1},
      {'clk': 1},
      {'clk': 0, 'inv0': 0, 'inv1': 0, 'we0': 1, 'addr0': 0, 'data0': 9},
      {'clk': 1},
      {'clk': 0, 'we0': 0, 'key0': 9, 'inv0': LogicValue.x},
      {'clk': 1},
      {'clk': 0, 'reset': 1, 'inv0': 0},
      {'clk': 1},
      {
        'clk': 0,
        'reset': 0,
        'we0': 1,
        'addr0': 0,
        'data0': LogicValue.ofString('10z1')
      },
      {'clk': 1},
      {'clk': 0, 'we0': 0, 'key0': LogicValue.ofString('10z1')},
      {'clk': LogicValue.x},
      {'clk': 0},
      {'reset': 1},
      {'clk': 1},
    ];
    for (final (step, values) in stimuli.indexed) {
      Simulator.registerAction(10 * step + 1, () {
        for (final input in values.entries) {
          rtl.input(input.key).put(input.value);
          model.input(input.key).put(input.value);
        }
        unawaited(Simulator.postTick.first.then((_) {
          for (final output in rtl.outputs.entries) {
            expect(model.output(output.key).value, output.value.value,
                reason: 'step $step ${output.key}');
          }
          void check(String name, dynamic value) => expect(
              rtl.output(name).value,
              value is LogicValue
                  ? value
                  : LogicValue.ofInt(value as int, rtl.output(name).width),
              reason: 'step $step $name');
          switch (step) {
            case 1:
              check('count', 0);
              check('empty', 1);
            case 3:
              check('hit0', 1);
              check('index0', 0);
              check('hit1', 0);
            case 5:
              check('count', 3);
              check('full', 1);
              check('index0', 0);
            case 7:
              check('count', 0);
              check('hit0', 0);
              check('hit1', 0);
            case 10:
              check('hit0', 1);
              check('index0', 1);
              check('hit1', 0);
            case 11:
              check('hit0', LogicValue.x);
              check('index0', LogicValue.ofString('xx'));
            case 13:
              check('hit0', LogicValue.x);
            case 16:
              check('count', LogicValue.ofString('xx'));
            case 18:
              check('empty', 1);
            case 24:
              check('count', 0);
              check('empty', 1);
            case 28:
              check('hit0', LogicValue.x);
              check('count', LogicValue.ofString('xx'));
            case 33:
            case 34:
              check('hit0', LogicValue.x);
            case 38:
              check('empty', 1);
          }
        }));
      });
    }
    await Simulator.run();
    expect(rtl.dumpSystemVerilog(), contains('module'));
    final behavioral = model.dumpSystemVerilog();
    expect(behavioral, contains('always @(clk)'));
    expect(behavioral, contains("stored == {1'b1, lookup_key_0}"));
  });

  test('configuration and geometry validation', () {
    final port = AssociativeInvalidateLookupPort(indexWidth: 1, keyWidth: 4);
    expect(
        () => AssociativeInvalidateMemory(Logic(), Logic(), [], [port],
            entryCount: 3),
        throwsArgumentError);
    expect(
        () => AssociativeInvalidateMemory(Logic(), Logic(), [], [],
            entryCount: 1),
        throwsArgumentError);
    final memory = AssociativeInvalidateMemory(Logic(), Logic(), [], [port],
        entryCount: 1,
        memoryConfiguration: MemoryConfiguration.defaultConfiguration);
    expect(memory.validCount, isNull);
  });

  // Mostly known traffic exercises the sparse model: duplicate keys,
  // multi-entry invalidation, colliding writes, and out-of-range addresses.
  // Short X/Z bursts force the dense fallback, and later resets or rewrites
  // return it to the sparse form.
  for (final (entryCount, keyWidth) in [(5, 3), (64, 5)]) {
    test('known-value RTL/model equivalence with $entryCount entries',
        () async {
      final rtl = _SizedHarness(MemoryBacking.flop,
          entryCount: entryCount, keyWidth: keyWidth);
      final model = _SizedHarness(MemoryBacking.model,
          entryCount: entryCount, keyWidth: keyWidth);
      await rtl.build();
      await model.build();
      final random = Random(entryCount);
      final widths = {
        for (final port in rtl.inputs.values) port.name: port.width
      };
      var hits = 0;
      var invalidations = 0;
      for (var cycle = 0; cycle < 600; cycle++) {
        final values = <String, LogicValue>{
          for (final MapEntry(key: name, value: width) in widths.entries)
            if (name != 'clk')
              name: LogicValue.ofInt(random.nextInt(1 << width), width),
        };
        values['reset'] = LogicValue.ofBool(cycle == 0 || cycle % 211 == 0);
        for (var i = 0; i < 2; i++) {
          values['we$i'] = LogicValue.ofBool(random.nextInt(3) == 0);
          values['inv$i'] = LogicValue.ofBool(random.nextInt(8) == 0);
        }
        if (cycle % 97 >= 40 && cycle % 97 < 43) {
          final names = values.keys.where((n) => n != 'reset').toList();
          final name = names[random.nextInt(names.length)];
          values[name] = LogicValue.filled(widths[name]!, LogicValue.x);
        }
        if (values['inv0'] == LogicValue.one ||
            values['inv1'] == LogicValue.one) {
          invalidations++;
        }
        for (var half = 0; half < 2; half++) {
          Simulator.registerAction(1 + 20 * cycle + 10 * half, () {
            final step = half == 0 ? values : {'clk': LogicValue.one};
            if (half == 0) {
              rtl.input('clk').put(0);
              model.input('clk').put(0);
            }
            for (final entry in step.entries) {
              rtl.input(entry.key).put(entry.value);
              model.input(entry.key).put(entry.value);
            }
            unawaited(Simulator.postTick.first.then((_) {
              for (final output in rtl.outputs.entries) {
                expect(model.output(output.key).value, output.value.value,
                    reason: 'cycle $cycle half $half ${output.key}');
              }
              if (rtl.output('hit0').value == LogicValue.one) {
                hits++;
              }
            }));
          });
        }
      }
      await Simulator.run();
      expect(hits, greaterThan(20), reason: 'lookups hit');
      expect(invalidations, greaterThan(20), reason: 'invalidations');
    });
  }

  test('four-state randomized functional equivalence', () async {
    final rtl = _Harness(MemoryBacking.flop);
    final model = _Harness(MemoryBacking.model);
    await rtl.build();
    await model.build();
    final random = Random(31);
    LogicValue value(int width) => LogicValue.ofString(
        List.generate(width, (_) => '01xz'[random.nextInt(4)]).join());
    for (var cycle = 0; cycle < 100; cycle++) {
      final values = <String, dynamic>{
        'clk': 0,
        'reset': cycle == 0 ? 1 : (cycle % 23 == 0 ? LogicValue.x : 0),
        for (var i = 0; i < 2; i++) ...{
          'we$i': value(1),
          'addr$i': value(2),
          'data$i': value(4),
          'key$i': value(4),
          'inv$i': value(1),
        },
      };
      for (var half = 0; half < 2; half++) {
        Simulator.registerAction(1 + 20 * cycle + 10 * half, () {
          for (final entry in (half == 0 ? values : {'clk': 1}).entries) {
            rtl.input(entry.key).put(entry.value);
            model.input(entry.key).put(entry.value);
          }
          unawaited(Simulator.postTick.first.then((_) {
            for (final output in rtl.outputs.entries) {
              expect(model.output(output.key).value, output.value.value,
                  reason: 'cycle $cycle half $half ${output.key}');
            }
          }));
        });
      }
    }
    await Simulator.run();
  });

  test('generated RTL runs in Icarus', () async {
    final rtl = _Harness(MemoryBacking.flop);
    await rtl.build();
    final dir = Directory('build/cam_invalidate_icarus_$pid');
    await dir.create(recursive: true);
    try {
      await File('${dir.path}/dut.sv').writeAsString(rtl.dumpSystemVerilog());
      await File('${dir.path}/tb.sv').writeAsString(r'''
module testbench;
  reg clk=0, reset=1, we0=0, we1=0, inv0=0, inv1=0;
  reg [1:0] addr0=0, addr1=0;
  reg [3:0] data0=5, data1=9, key0=5, key1=9;
  wire hit0, hit1, full, empty;
  wire [1:0] index0, index1, count;
  CamInvalidateHarness dut(.*);
  initial begin
    #1 clk=1; #1 clk=0; reset=0;
    we1=1; addr1=0;
    #1 clk=1; #1 clk=0;
    we0=1; addr0=1; addr1=2;
    #1 clk=1; #1;
    if (count !== 3 || full !== 1 || hit0 !== 1 || index0 !== 0 ||
        hit1 !== 0) $fatal(1, "write or lookup mismatch");
    clk=0; inv0=1; data0=9;
    #1 clk=1; #1;
    if (count !== 0 || empty !== 1 || hit1 !== 0)
      $fatal(1, "invalidate priority mismatch");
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
