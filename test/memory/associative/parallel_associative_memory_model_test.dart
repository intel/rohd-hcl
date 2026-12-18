// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// parallel_associative_memory_model_test.dart
// Cycle and four-state comparisons for parallel associative memories.
//
// 2026 November 8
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

import '../../environment/systemc_test_utils.dart';
import '../backend_miter_utils.dart';
import 'associative_model_miter_utils.dart';

LogicValue _alternateCodecValue(LogicValue value) => value;
const _alternateCodec = LogicValueCodec<LogicValue>(
    decode: _alternateCodecValue, encode: _alternateCodecValue);

class _ScalarHarness extends MiterDevice {
  late final ParallelAssociativeMemoryModel memory;

  _ScalarHarness(int entries, AssociativeMatchSelection selection)
      : super('sparse_scalar_cam') {
    final update =
        TypedAssociativeUpdatePortInterface(Logic(width: 3), indexWidth: 80)
          ..en.gets(stimulate('update_en_0', 1))
          ..index.gets(stimulate('update_index_0', 80))
          ..key.gets(stimulate('update_key_0', 3))
          ..entryValid.gets(stimulate('update_entryValid_0', 1));
    final lookup =
        TypedAssociativeLookupPortInterface(Logic(width: 3), indexWidth: 80)
          ..en.gets(stimulate('lookup_en_0', 1))
          ..key.gets(stimulate('lookup_key_0', 3));
    memory = parallelAssociativeMemoryModelFunctor(
      clk: clk,
      reset: reset,
      updatePorts: [update],
      lookupPorts: [lookup],
      entryCount: entries,
      lookupLatency: 0,
      duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
      matchSelection: selection,
      resultShape: AssociativeResultShape.selectedIndex,
      lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
      updateCollisionPolicy: AssociativeUpdateCollisionPolicy.highestPortWins,
      name: 'memory',
    ).memory! as ParallelAssociativeMemoryModel;
    observe('lookup_hit_0', lookup.hit);
    observe('lookup_index_0', lookup.index);
  }
}

class _Key extends LogicStructure {
  _Key({String name = 'key'})
      : super([Logic(name: 'low', width: 4), Logic(name: 'high', width: 4)],
            name: name);

  @override
  _Key clone({String? name}) => _Key(name: name ?? this.name);
}

class _Harness extends Module {
  late final AssociativeMemory memory;

  _Harness(
      {required bool behavioral,
      required int entries,
      required AssociativeMatchSelection selection,
      required AssociativeUpdateCollisionPolicy collision,
      int keyWidth = 4,
      int indexWidth = 2}) {
    final updates = List.generate(
        2,
        (_) => TypedAssociativeUpdatePortInterface(Logic(width: keyWidth),
            indexWidth: indexWidth));
    final lookups = List.generate(
        2,
        (_) => TypedAssociativeLookupPortInterface(Logic(width: keyWidth),
            indexWidth: indexWidth, matchEntryCount: entries));
    final sides = List.generate(
        2, (_) => AssociativeIndexedSideReadRequest(indexWidth: indexWidth));
    for (var i = 0; i < 2; i++) {
      updates[i].en <= addInput('we$i', Logic());
      updates[i].index <=
          addInput('wi$i', Logic(width: indexWidth), width: indexWidth);
      updates[i].key <=
          addInput('wk$i', Logic(width: keyWidth), width: keyWidth);
      updates[i].entryValid <= addInput('wv$i', Logic());
      lookups[i].en <= addInput('qe$i', Logic());
      lookups[i].key <=
          addInput('qk$i', Logic(width: keyWidth), width: keyWidth);
      sides[i].index <=
          addInput('side$i', Logic(width: indexWidth), width: indexWidth);
    }
    final factory = behavioral
        ? parallelAssociativeMemoryModelFunctor
        : parallelAssociativeMemoryFunctor;
    memory = factory(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      updatePorts: updates,
      lookupPorts: lookups,
      sideReadRequests: sides,
      requiresValidityMask: true,
      entryCount: entries,
      lookupLatency: 0,
      duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
      matchSelection: selection,
      resultShape: AssociativeResultShape.matchVectorAndSelectedIndex,
      lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
      updateCollisionPolicy: collision,
      name: 'memory',
    ).memory!;
    final sideProvider = memory as AssociativeMultiIndexedSideReadProvider;
    for (var i = 0; i < 2; i++) {
      addOutput('hit$i') <= lookups[i].hit;
      addOutput('index$i', width: indexWidth) <= lookups[i].index;
      addOutput('matches$i', width: entries) <= lookups[i].matchVector!;
      addOutput('sideKey$i', width: keyWidth) <=
          sideProvider.sideReadResponses[i].key;
      addOutput('sideValid$i') <= sideProvider.sideReadResponses[i].entryValid;
    }
    addOutput('validMask', width: entries) <=
        (memory as AssociativeValidityMaskProvider).validMask!;
    final (count, full, empty) = switch (memory) {
      // The released RTL functor returns the packed compatibility type.
      // ignore: deprecated_member_use_from_same_package
      ParallelAssociativeMemory(:final validCount, :final full, :final empty) =>
        (validCount, full, empty),
      ParallelAssociativeMemoryModel(
        :final validCount,
        :final full,
        :final empty
      ) =>
        (validCount, full, empty),
      final other => throw StateError(
          'Unexpected parallel associative memory: ${other.runtimeType}.'),
    };
    addOutput('count', width: (entries + 1).log2Ceil) <= count!;
    addOutput('full') <= full!;
    addOutput('empty') <= empty!;
  }
}

Future<void> _checkSystemC(_Harness software, List<Vector> trace) async {
  final model = software.memory as ParallelAssociativeMemoryModel;
  final inputNames = {
    'clk': 'clk',
    'reset': 'reset',
    for (var i = 0; i < 2; i++) ...{
      'update_en_$i': 'we$i',
      'update_index_$i': 'wi$i',
      'update_key_$i': 'wk$i',
      'update_entryValid_$i': 'wv$i',
      'lookup_en_$i': 'qe$i',
      'lookup_key_$i': 'qk$i',
      'side_read_index${i == 0 ? '' : '_$i'}': 'side$i',
    }
  };
  final outputNames = {
    for (var i = 0; i < 2; i++) ...{
      'lookup_hit_$i': 'hit$i',
      'lookup_index_$i': 'index$i',
      'lookup_matchVector_$i': 'matches$i',
      'side_read_key${i == 0 ? '' : '_$i'}': 'sideKey$i',
      'side_read_valid${i == 0 ? '' : '_$i'}': 'sideValid$i',
    },
    'valid_count': 'count',
    'full': 'full',
    'empty': 'empty',
    'valid_mask': 'validMask',
  };
  expect(model.description.inputPorts.keys, unorderedEquals(inputNames.keys));
  expect(model.description.outputPorts.keys, unorderedEquals(outputNames.keys));
  final modelInputs = inputNames.map((name, alias) => MapEntry(alias, name));
  final modelOutputs = outputNames.map((name, alias) => MapEntry(alias, name));
  await checkFourStateModelSystemC(
      model.description, model.generateSystemC(className: 'Dut'), [
    for (final vector in trace)
      Vector({
        for (final input in vector.inputValues.entries)
          modelInputs[input.key]!: input.value,
      }, {
        for (final output in vector.expectedOutputValues.entries)
          modelOutputs[output.key]!: output.value,
      }),
  ]);
}

Future<void> _checkBehavioralVerilog(
    _Harness software, List<Vector> trace) async {
  final model = software.memory as ParallelAssociativeMemoryModel;
  final names = {
    'clk': 'clk',
    'reset': 'reset',
    for (var i = 0; i < 2; i++) ...{
      'update_en_$i': 'we$i',
      'update_index_$i': 'wi$i',
      'update_key_$i': 'wk$i',
      'update_entryValid_$i': 'wv$i',
      'lookup_en_$i': 'qe$i',
      'lookup_key_$i': 'qk$i',
      'side_read_index${i == 0 ? '' : '_$i'}': 'side$i',
      'lookup_hit_$i': 'hit$i',
      'lookup_index_$i': 'index$i',
      'lookup_matchVector_$i': 'matches$i',
      'side_read_key${i == 0 ? '' : '_$i'}': 'sideKey$i',
      'side_read_valid${i == 0 ? '' : '_$i'}': 'sideValid$i',
    },
    'valid_count': 'count',
    'full': 'full',
    'empty': 'empty',
    'valid_mask': 'validMask',
  };
  final testbench = StringBuffer('module test;\n');
  for (final entry in {...software.inputs, ...software.outputs}.entries) {
    testbench.writeln('logic [${entry.value.width - 1}:0] ${entry.key};');
  }
  final connections =
      names.entries.map((entry) => '.${entry.key}(${entry.value})').join(',');
  testbench.writeln('Cam dut($connections);\ninitial begin');
  for (final (step, vector) in trace.indexed) {
    for (final input in vector.inputValues.entries) {
      final width = software.input(input.key).width;
      final bits =
          MemoryValueCodec.binary(LogicValue.of(input.value, width: width));
      testbench.writeln("${input.key}=$width'b$bits;");
    }
    testbench.writeln('#1;');
    for (final expected in vector.expectedOutputValues.entries) {
      final value = expected.value as LogicValue;
      final bits = MemoryValueCodec.binary(value);
      testbench.writeln("if (${expected.key} !== ${value.width}'b$bits) "
          '\$fatal(1,"vector $step ${expected.key}: %b",${expected.key});');
    }
  }
  testbench.writeln(r'$finish; end endmodule');
  final dir = await Directory.systemTemp.createTemp('parallel_assoc_verilog_');
  try {
    await File('${dir.path}/model.sv')
        .writeAsString(generateModelSystemVerilog(model, 'Cam')!);
    await File('${dir.path}/test.sv').writeAsString(testbench.toString());
    if (!SimCompare.canRunIcarus()) {
      return;
    }
    final compile = await Process.run(
        'iverilog', ['-g2012', '-o', 'test', 'model.sv', 'test.sv'],
        workingDirectory: dir.path);
    expect(compile.exitCode, 0, reason: '${compile.stdout}\n${compile.stderr}');
    final run = await Process.run('vvp', ['test'], workingDirectory: dir.path);
    expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
  } finally {
    await dir.delete(recursive: true);
  }
}

void main() {
  for (final selection in AssociativeMatchSelection.values) {
    test('deep sparse scalar CAM aggregates symbolic priority $selection',
        timeout: const Timeout(Duration(minutes: 3)), () async {
      const entries = (1 << 40) + 3;
      final device = _ScalarHarness(entries, selection);
      await device.build();
      final vectors = await recordMiterVectors(device, [
        {
          'clk': 0,
          'reset': 1,
          'update_en_0': 0,
          'update_index_0': 0,
          'update_key_0': 5,
          'update_entryValid_0': 1,
          'lookup_en_0': 1,
          'lookup_key_0': 5,
        },
        {'clk': 1},
        {'clk': 0, 'reset': 0, 'update_en_0': 1, 'update_index_0': entries - 1},
        {'clk': 1},
        {'clk': 0, 'update_index_0': 3},
        {'clk': 1},
        {
          'clk': 0,
          'update_index_0': LogicValue.ofInt(0, 80).withSet(0, LogicValue.x)
        },
        {'clk': 1},
        {'clk': 0, 'update_en_0': 0},
        {'clk': 1},
        {'clk': 0, 'reset': 1},
        {'clk': 1},
      ]);
      expect(
          vectors[5].expectedOutputValues['lookup_index_0'],
          LogicValue.ofInt(
              selection == AssociativeMatchSelection.lowestIndex
                  ? 3
                  : entries - 1,
              80));
      expect(vectors[7].expectedOutputValues['lookup_hit_0'], LogicValue.one);
      expect(
          (vectors[7].expectedOutputValues['lookup_index_0'] as LogicValue)
              .isValid,
          isFalse);
      expect(
          vectors.last.expectedOutputValues['lookup_hit_0'], LogicValue.zero);
      SimCompare.checkIverilogVector(device, vectors);
      await checkFourStateModelSystemC(device.memory.description,
          device.memory.generateSystemC(className: 'Dut'), vectors);
    });
  }

  tearDown(Simulator.reset);

  test('invalid clock transitions poison parallel associative state in ROHD',
      timeout: const Timeout(Duration(minutes: 2)), () async {
    final rtl = _Harness(
        behavioral: false,
        entries: 3,
        selection: AssociativeMatchSelection.lowestIndex,
        collision: AssociativeUpdateCollisionPolicy.highestPortWins);
    final software = _Harness(
        behavioral: true,
        entries: 3,
        selection: AssociativeMatchSelection.lowestIndex,
        collision: AssociativeUpdateCollisionPolicy.highestPortWins);
    await rtl.build();
    await software.build();
    final inputs = <Map<String, dynamic>>[
      {
        'clk': 0,
        'reset': 1,
        for (var i = 0; i < 2; i++) ...{
          'we$i': 0,
          'wi$i': 0,
          'wk$i': 0,
          'wv$i': 0,
          'qe$i': 1,
          'qk$i': 0,
          'side$i': 0,
        }
      },
      {'clk': 1},
      {'reset': 0},
      {'clk': LogicValue.x},
      {'clk': 0},
      {'reset': 1},
      {'clk': 1},
    ];
    final trace = List<Vector?>.filled(inputs.length, null);
    for (final (step, values) in inputs.indexed) {
      Simulator.registerAction(1 + step * 10, () {
        for (final input in values.entries) {
          rtl.input(input.key).put(input.value);
          software.input(input.key).put(input.value);
        }
        unawaited(Simulator.postTick.first.then((_) {
          for (final output in rtl.outputs.entries) {
            expect(software.output(output.key).value, output.value.value,
                reason: 'vector $step ${output.key}');
          }
          if (step == 3 || step == 4) {
            expect(rtl.output('sideValid0').value, LogicValue.x);
            expect(rtl.output('sideKey0').value,
                LogicValue.filled(4, LogicValue.x));
          }
          if (step == 6) {
            expect(rtl.output('validMask').value, LogicValue.ofInt(0, 3));
          }
          trace[step] = Vector(values, {
            for (final output in rtl.outputs.entries)
              output.key: output.value.value
          });
        }));
      });
    }
    await Simulator.run();
    final vectors = trace.map((item) => item!).toList();
    SimCompare.checkIverilogVector(rtl, [
      for (final (step, vector) in vectors.indexed)
        if (step >= 3 && step <= 5)
          Vector(vector.inputValues, vectors[1].expectedOutputValues)
        else
          vector,
    ]);
    await _checkBehavioralVerilog(software, vectors);
    await _checkSystemC(software, vectors);
  });

  for (final selection in AssociativeMatchSelection.values) {
    for (final collision in [
      AssociativeUpdateCollisionPolicy.lowestPortWins,
      AssociativeUpdateCollisionPolicy.highestPortWins
    ]) {
      test('wide concurrent associative miter $selection $collision',
          timeout: const Timeout(Duration(minutes: 3)), () async {
        const width = 80;
        final rtl = _Harness(
            behavioral: false,
            entries: 3,
            selection: selection,
            collision: collision,
            keyWidth: width,
            indexWidth: width);
        final software = _Harness(
            behavioral: true,
            entries: 3,
            selection: selection,
            collision: collision,
            keyWidth: width,
            indexWidth: width);
        await rtl.build();
        await software.build();
        LogicValue wide(BigInt value) => LogicValue.ofBigInt(value, width);
        final high = wide((BigInt.one << 79) | (BigInt.one << 64) | BigInt.one);
        final low = wide(BigInt.one);
        final alias = wide((BigInt.one << 75) | BigInt.one);
        final unknownHigh = LogicValue.ofString('x${'0' * 14}1${'0' * 63}1');
        final highMismatch = LogicValue.ofString('1x${'0' * 77}1');
        final unknownIndex = LogicValue.ofString('x${'0' * 78}1');
        final invalidUnknownIndex = LogicValue.ofString('1${'0' * 78}x');
        final stimuli = <Map<String, dynamic>>[
          {
            'clk': 0,
            'reset': 1,
            for (var i = 0; i < 2; i++) ...{
              'we$i': 0,
              'wi$i': 0,
              'wk$i': 0,
              'wv$i': 0,
              'qe$i': 0,
              'qk$i': 0,
              'side$i': 0,
            }
          },
          {'clk': 1},
          {
            'clk': 0,
            'reset': 0,
            'we0': 1,
            'wi0': 1,
            'wk0': high,
            'wv0': 1,
            'we1': 1,
            'wi1': 1,
            'wk1': low,
            'wv1': 1,
            'qe0': 1,
            'qk0': high,
            'qe1': 1,
            'qk1': low,
            'side0': 1,
            'side1': alias,
          },
          {'clk': 1},
          {
            'clk': 0,
            'wi0': 0,
            'wk0': high,
            'wi1': 2,
            'wk1': high,
          },
          {'clk': 1},
          {
            'clk': 0,
            'wi0': alias,
            'wk0': low,
            'we1': 0,
            'side0': alias,
          },
          {'clk': 1},
          {
            'clk': 0,
            'we0': 0,
            'qk0': unknownHigh,
            'qk1': highMismatch,
            'side0': 2,
          },
          {
            'we0': 1,
            'wi0': invalidUnknownIndex,
            'wk0': low,
            'qk0': high,
          },
          {'clk': 1},
          {
            'clk': 0,
            'wi0': unknownIndex,
            'we1': 1,
            'wi1': 1,
            'wk1': low,
            'side0': 1,
          },
          {'clk': 1},
        ];
        final trace = List<Vector?>.filled(stimuli.length, null);
        for (final (step, inputs) in stimuli.indexed) {
          Simulator.registerAction(1 + step * 10, () {
            for (final input in inputs.entries) {
              rtl.input(input.key).put(input.value);
              software.input(input.key).put(input.value);
            }
            unawaited(Simulator.postTick.first.then((_) {
              for (final output in rtl.outputs.entries) {
                expect(software.output(output.key).value, output.value.value,
                    reason: 'vector $step ${output.key}');
              }
              if (step == 3) {
                final lowWins = collision ==
                    AssociativeUpdateCollisionPolicy.lowestPortWins;
                expect(rtl.output('hit0').value, LogicValue.ofBool(lowWins));
                expect(rtl.output('hit1').value, LogicValue.ofBool(!lowWins));
                expect(rtl.output('sideValid1').value, LogicValue.zero);
                expect(rtl.output('sideKey1').value, wide(BigInt.zero));
              }
              if (step == 5 || step == 7 || step == 10) {
                final lowWins = collision ==
                    AssociativeUpdateCollisionPolicy.lowestPortWins;
                expect(rtl.output('matches0').value,
                    LogicValue.ofInt(lowWins ? 7 : 5, 3));
                expect(
                    rtl.output('index0').value,
                    wide(selection == AssociativeMatchSelection.lowestIndex
                        ? BigInt.zero
                        : BigInt.two));
              }
              if (step == 8) {
                expect(rtl.output('hit1').value, LogicValue.zero);
                expect(rtl.output('hit0').value, LogicValue.x);
                expect(rtl.output('sideKey0').value, high);
              }
              if (step == 12) {
                final lowWins = collision ==
                    AssociativeUpdateCollisionPolicy.lowestPortWins;
                expect(rtl.output('sideValid0').value,
                    lowWins ? LogicValue.x : LogicValue.one);
                expect(rtl.output('sideKey0').value,
                    lowWins ? LogicValue.filled(width, LogicValue.x) : low);
                expect(rtl.output('matches0').value,
                    LogicValue.ofString(lowWins ? '1x1' : '101'));
              }
              trace[step] = Vector(inputs, {
                for (final output in rtl.outputs.entries)
                  output.key: output.value.value
              });
            }));
          });
        }
        await Simulator.run();
        final vectors = trace.map((vector) => vector!).toList();
        SimCompare.checkIverilogVector(rtl, vectors);
        await _checkBehavioralVerilog(software, vectors);
        await _checkSystemC(software, vectors);
      });
    }
  }

  for (final entries in [1, 3]) {
    for (final selection in AssociativeMatchSelection.values) {
      for (final collision in [
        AssociativeUpdateCollisionPolicy.lowestPortWins,
        AssociativeUpdateCollisionPolicy.highestPortWins
      ]) {
        test('parallel behavioral miter $entries $selection $collision',
            () async {
          final rtl = _Harness(
              behavioral: false,
              entries: entries,
              selection: selection,
              collision: collision);
          final software = _Harness(
              behavioral: true,
              entries: entries,
              selection: selection,
              collision: collision);
          await rtl.build();
          await software.build();
          final random = Random(219 + entries);
          final bits = [
            LogicValue.zero,
            LogicValue.one,
            LogicValue.x,
            LogicValue.z
          ];
          LogicValue value(int width) => LogicValue.of(
              List.generate(width, (_) => bits[random.nextInt(4)]));
          final stimuli = <Map<String, dynamic>>[
            {
              'clk': 0,
              'reset': 1,
              for (var i = 0; i < 2; i++) ...{
                'we$i': 0,
                'wi$i': 0,
                'wk$i': 0,
                'wv$i': 0,
                'qe$i': 0,
                'qk$i': 0,
                'side$i': 0,
              }
            },
            {'clk': 1},
            {
              'clk': 0,
              'reset': 0,
              'we0': 1,
              'wi0': 0,
              'wk0': 5,
              'wv0': 1,
              'we1': 1,
              'wi1': 0,
              'wk1': 9,
              'wv1': 1,
              'qe0': 1,
              'qk0': 5,
              'qe1': 1,
              'qk1': 9,
              'side0': 0,
              'side1': 3,
            },
            {'clk': 1},
            for (var cycle = 0; cycle < 24; cycle++) ...[
              {
                'clk': 0,
                'reset': cycle == 9 ? LogicValue.x : 0,
                for (var i = 0; i < 2; i++) ...{
                  'we$i': value(1),
                  'wi$i': value(2),
                  'wk$i': value(4),
                  'wv$i': value(1),
                  'qe$i': value(1),
                  'qk$i': value(4),
                  'side$i': value(2),
                }
              },
              {'clk': 1},
            ],
            {'clk': 0, 'reset': 1},
            {'clk': 1},
            {
              'clk': 0,
              'reset': 0,
              'we0': 1,
              'wi0': 0,
              'wk0': 5,
              'wv0': 1,
              'we1': 1,
              'wi1': entries - 1,
              'wk1': 9,
              'wv1': 1,
              'qe0': 1,
              'qk0': 5,
              'qe1': 1,
              'qk1': 9,
              'side0': 0,
              'side1': entries - 1,
            },
            {'clk': 1},
          ];
          final trace = List<Vector?>.filled(stimuli.length, null);
          for (final (step, inputs) in stimuli.indexed) {
            Simulator.registerAction(1 + step * 10, () {
              for (final input in inputs.entries) {
                rtl.input(input.key).put(input.value);
                software.input(input.key).put(input.value);
              }
              unawaited(Simulator.postTick.first.then((_) {
                if (step == 3) {
                  final low = collision ==
                      AssociativeUpdateCollisionPolicy.lowestPortWins;
                  expect(rtl.output('hit0').value, LogicValue.ofBool(low));
                  expect(rtl.output('hit1').value, LogicValue.ofBool(!low));
                  expect(rtl.output('sideValid1').value, LogicValue.zero);
                }
                if (step == stimuli.length - 1) {
                  final lowWins = collision ==
                      AssociativeUpdateCollisionPolicy.lowestPortWins;
                  expect(rtl.output('hit0').value,
                      LogicValue.ofBool(entries > 1 || lowWins));
                  expect(rtl.output('hit1').value,
                      LogicValue.ofBool(entries > 1 || !lowWins));
                  expect(
                      rtl.output('count').value,
                      LogicValue.ofInt(
                          entries > 1 ? 2 : 1, (entries + 1).log2Ceil));
                }
                for (final output in rtl.outputs.entries) {
                  expect(software.output(output.key).value, output.value.value,
                      reason: 'vector $step ${output.key}');
                }
                trace[step] = Vector(inputs, {
                  for (final output in rtl.outputs.entries)
                    output.key: output.value.value
                });
              }));
            });
          }
          await Simulator.run();
          final vectors = trace.map((vector) => vector!).toList();
          SimCompare.checkIverilogVector(rtl, vectors);
          await _checkBehavioralVerilog(software, vectors);
          await _checkSystemC(software, vectors);
        });
      }
    }
  }

  test('snapshot restores entry state and combinational ports atomically',
      () async {
    final dut = _Harness(
        behavioral: true,
        entries: 3,
        selection: AssociativeMatchSelection.lowestIndex,
        collision: AssociativeUpdateCollisionPolicy.highestPortWins);
    await dut.build();
    final memory = dut.memory as ParallelAssociativeMemoryModel;
    late AssociativeModelExecutionImage image;
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        for (var i = 0; i < 2; i++) ...{
          'we$i': 0,
          'wi$i': 0,
          'wk$i': 0,
          'wv$i': 0,
          'qe$i': 1,
          'qk$i': 5,
          'side$i': 1,
        }
      }, {}),
      Vector({'clk': 1}, {}),
      Vector(
          {'clk': 0, 'reset': 0, 'we0': 1, 'wi0': 1, 'wk0': 5, 'wv0': 1}, {}),
      Vector({'clk': 1}, {'hit0': 1, 'index0': 1, 'sideKey0': 5}),
      Vector({'clk': 0, 'wk0': 9}, {}),
      Vector({'clk': 1}, {'hit0': 0, 'sideKey0': 9}),
      Vector({'clk': 0, 'we0': 0}, {'hit0': 1, 'sideKey0': 5}),
    ];
    Simulator.registerAction(35, () {
      image = memory.stateTransactions
          .transact(
              StateTransactionRequest<AssociativeModelExecutionImage>.snapshot(
                  transactionId: 1))
          .image!;
    });
    Simulator.registerAction(55, () {
      memory.stateTransactions.transact(
          StateTransactionRequest<AssociativeModelExecutionImage>.restore(
              transactionId: 2, image: image));
    });
    await SimCompare.checkFunctionalVector(dut, vectors);
  });

  test('behavioral parallel model preserves structured key ports', () async {
    final clk = Logic();
    final reset = Logic();
    final update = TypedAssociativeUpdatePortInterface(_Key(), indexWidth: 1);
    final lookup = TypedAssociativeLookupPortInterface(_Key(),
        indexWidth: 1, matchEntryCount: 2);
    final binding = parallelAssociativeMemoryModelFunctor(
      clk: clk,
      reset: reset,
      updatePorts: [update],
      lookupPorts: [lookup],
      entryCount: 2,
      lookupLatency: 0,
      duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
      matchSelection: AssociativeMatchSelection.lowestIndex,
      resultShape: AssociativeResultShape.matchVectorAndSelectedIndex,
      lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
      updateCollisionPolicy: AssociativeUpdateCollisionPolicy.highestPortWins,
      name: 'typed_model',
    );
    final model = binding.memory!;
    expect(
        sameRohdPayloadShape(model.input('update_key_0'), update.key), isTrue);
    expect(
        sameRohdPayloadShape(model.input('lookup_key_0'), lookup.key), isTrue);
    await model.build();
    Simulator.registerAction(1, () {
      clk.put(0);
      reset.put(1);
      update.en.put(0);
      lookup.en.put(1);
      lookup.key.put(0x5a);
    });
    Simulator.registerAction(2, () => clk.put(1));
    Simulator.registerAction(3, () {
      clk.put(0);
      reset.put(0);
      update.en.put(1);
      update.index.put(1);
      update.key.put(0x5a);
      update.entryValid.put(1);
    });
    Simulator.registerAction(4, () => clk.put(1));
    Simulator.registerAction(5, () {
      expect(lookup.hit.value, LogicValue.one);
      expect(lookup.index.value, LogicValue.one);
      expect(lookup.matchVector!.value, LogicValue.ofInt(2, 2));
    });
    await Simulator.run();
  });

  test('behavioral associative snapshots require matching key codecs', () {
    Logic schema(LogicValueCodec<LogicValue> codec) =>
        TypedLogicArray<Logic, LogicValue>(
            [2], ({name}) => Logic(width: 4, name: name),
            valueCodec: codec);
    ParallelAssociativeMemoryModel memory(Logic key) =>
        parallelAssociativeMemoryModelFunctor(
          clk: Logic(),
          reset: Logic(),
          updatePorts: [
            TypedAssociativeUpdatePortInterface(Logic(width: 8), indexWidth: 1)
          ],
          lookupPorts: [
            TypedAssociativeLookupPortInterface<Logic>(key,
                indexWidth: 1, matchEntryCount: 2)
          ],
          entryCount: 2,
          lookupLatency: 0,
          duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
          matchSelection: AssociativeMatchSelection.lowestIndex,
          resultShape: AssociativeResultShape.matchVectorAndSelectedIndex,
          lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
          updateCollisionPolicy:
              AssociativeUpdateCollisionPolicy.highestPortWins,
          name: 'typed_model',
        ).memory! as ParallelAssociativeMemoryModel;
    final source = memory(schema(LogicValueCodec.logicValue));
    final compatible = memory(schema(LogicValueCodec.logicValue));
    final incompatible = memory(schema(_alternateCodec));
    final image = source.snapshot();
    expect(() => incompatible.restore(image), throwsArgumentError);
    compatible.restore(image);
  });

  test('SystemC snapshots restore combinational output and replay writes',
      timeout: const Timeout(Duration(minutes: 2)), () async {
    final dut = _Harness(
        behavioral: true,
        entries: 3,
        selection: AssociativeMatchSelection.lowestIndex,
        collision: AssociativeUpdateCollisionPolicy.highestPortWins);
    await dut.build();
    final memory = dut.memory as ParallelAssociativeMemoryModel;
    final dir = await Directory.systemTemp.createTemp('assoc_snapshot_');
    try {
      for (final twoState in [false, true]) {
        await File('${dir.path}/model.h').writeAsString(memory.generateSystemC(
          className: 'Cam',
          options: SystemCModelOptions(
            portType: twoState
                ? SystemCModelPortType.twoState
                : SystemCModelPortType.fourState,
            unknownOutputs: SystemCUnknownOutputPolicy.zeroUntilReset,
          ),
        ));
        final bit = twoState ? 'bool' : 'sc_logic';
        final idx = twoState ? 'sc_uint<2>' : 'sc_lv<2>';
        final key = twoState ? 'sc_uint<4>' : 'sc_lv<4>';
        final mask = twoState ? 'sc_uint<3>' : 'sc_lv<3>';
        final one = twoState ? 'true' : 'SC_LOGIC_1';
        final zero = twoState ? 'false' : 'SC_LOGIC_0';
        final source = '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<$bit> clk, reset, we[2], wv[2], qe[2], hit[2], sideValid[2], full, empty;
  sc_signal<$idx> wi[2], index[2], side[2], count;
  sc_signal<$key> wk[2], qk[2], sideKey[2];
  sc_signal<$mask> matches[2], validMask;
  Cam dut("dut"); dut.clk(clk); dut.reset(reset);
''';
        final cpp = StringBuffer(source);
        for (var i = 0; i < 2; i++) {
          final suffix = i == 0 ? '' : '_$i';
          cpp.writeln('''
  dut.update_en_$i(we[$i]); dut.update_index_$i(wi[$i]);
  dut.update_key_$i(wk[$i]); dut.update_entryValid_$i(wv[$i]);
  dut.lookup_en_$i(qe[$i]); dut.lookup_key_$i(qk[$i]);
  dut.lookup_hit_$i(hit[$i]); dut.lookup_index_$i(index[$i]);
  dut.lookup_matchVector_$i(matches[$i]);
  dut.side_read_index$suffix(side[$i]); dut.side_read_key$suffix(sideKey[$i]);
  dut.side_read_valid$suffix(sideValid[$i]);
  we[$i]=$zero; wi[$i]=0; wk[$i]=0; wv[$i]=$zero; qe[$i]=$one;
  qk[$i]=5; side[$i]=1;
''');
        }
        cpp.writeln('''
  dut.valid_count(count); dut.full(full); dut.empty(empty); dut.valid_mask(validMask);
  clk=$zero; reset=$one; sc_start(1,SC_NS);
  auto pulse=[&]() { clk=$one; sc_start(1,SC_NS); clk=$zero; sc_start(1,SC_NS); };
  pulse();
  if(!dut.snapshot().entries.entries.empty()) return 4;
  reset=$zero; we[0]=$one; wi[0]=1; wk[0]=5; wv[0]=$one; pulse();
  auto saved=dut.snapshot();
  if(saved.entries.entries.size()!=1) return 5;
  wk[0]=9; pulse();
  if(hit[0].read()!=$zero) return 1;
  dut.restore(saved); sc_start(1,SC_NS);
  if(hit[0].read()!=$one || sideKey[0].read().to_uint()!=5) return 2;
  pulse();
  if(hit[0].read()!=$zero || sideKey[0].read().to_uint()!=9) return 3;
  return 0;
}
''');
        await File('${dir.path}/test.cpp').writeAsString(cpp.toString());
        if (!canRunSystemC()) {
          return;
        }
        final compile = await Process.run('g++', [
          '-std=c++17',
          ...systemCHeaderArguments,
          '${dir.path}/test.cpp',
          '-lsystemc',
          '-o',
          '${dir.path}/test'
        ]);
        expect(compile.exitCode, 0,
            reason: '$twoState\n${compile.stdout}\n${compile.stderr}');
        final run = await Process.run('${dir.path}/test', []);
        expect(run.exitCode, 0,
            reason: '$twoState\n${run.stdout}\n${run.stderr}');
      }
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('portable associative storage replays across Dart, SystemC and Verilog',
      timeout: const Timeout(Duration(minutes: 2)), () async {
    final dut = _Harness(
        behavioral: true,
        entries: 3,
        selection: AssociativeMatchSelection.lowestIndex,
        collision: AssociativeUpdateCollisionPolicy.highestPortWins);
    for (final entry in dut.inputs.entries) {
      entry.value.put(0);
    }
    await dut.build();
    await Simulator.tick();
    final model = dut.memory as ParallelAssociativeMemoryModel;
    final image = AssociativeModelState(
      keyWidth: 4,
      entryCount: 3,
      entries: {
        0: (valid: LogicValue.one, key: LogicValue.ofInt(5, 4)),
        1: (valid: LogicValue.x, key: LogicValue.ofString('1x01')),
        2: (valid: LogicValue.zero, key: LogicValue.ofInt(0, 4)),
      },
    ).toPortableString();
    model.restorePortableStorageImage(image);
    expect(model.portableStorageImage(), image);
    for (final invalid in [
      '',
      image.replaceFirst('V1', 'V2'),
      image.replaceFirst('V1 4', 'V1 5'),
      image.replaceFirst('1x01', '1z01'),
      '$image extra',
      image.substring(0, image.lastIndexOf('0 0000')),
    ]) {
      expect(() => model.restorePortableStorageImage(invalid),
          throwsFormatException);
      expect(model.portableStorageImage(), image);
    }
    var testedBoundary = false;
    Simulator.registerAction(Simulator.time + 1, () {
      expect(model.portableStorageImage, throwsStateError);
      expect(() => model.restorePortableStorageImage(image), throwsStateError);
      testedBoundary = true;
    });
    while (!testedBoundary) {
      await Simulator.tick();
    }
    final execution = model.portableExecutionImage();
    expect(execution,
        startsWith('${model.description.portableExecutionIdentity} 0 0\n'));
    var futureEventRan = false;
    Simulator.registerAction(Simulator.time + 100, () => futureEventRan = true);
    model.restorePortableExecutionImage(execution);
    expect(futureEventRan, isFalse);

    final dir = await Directory.systemTemp.createTemp('assoc_portable_');
    try {
      await File('${dir.path}/dart.txt').writeAsString(image);
      await File('${dir.path}/dart_execution.txt').writeAsString(execution);
      await File('${dir.path}/model.h')
          .writeAsString(model.generateSystemC(className: 'Cam'));
      final cpp = StringBuffer('''
#include "model.h"
#include <fstream>
#include <iterator>
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
''');
      for (final ports in [
        model.description.inputPorts,
        model.description.outputPorts
      ]) {
        for (final port in ports.entries) {
          final type = port.value == 1 ? 'sc_logic' : 'sc_lv<${port.value}>';
          cpp.writeln('sc_signal<$type> ${port.key};');
        }
      }
      cpp.writeln('Cam dut("dut");');
      for (final name in {
        ...model.description.inputPorts.keys,
        ...model.description.outputPorts.keys
      }) {
        cpp.writeln('dut.$name($name);');
      }
      for (final port in model.description.inputPorts.entries) {
        final value =
            port.value == 1 ? 'SC_LOGIC_0' : 'sc_lv<${port.value}>(0)';
        cpp.writeln('${port.key}=$value;');
      }
      cpp.writeln(r'''
  sc_start(1,SC_NS);
  std::ifstream file("dart.txt");
  std::string text((std::istreambuf_iterator<char>(file)),{});
  dut.restore_portable_storage_image(text);
  reset=SC_LOGIC_1; sc_start(1,SC_NS); clk=SC_LOGIC_1; sc_start(1,SC_NS);
  clk=SC_LOGIC_0; reset=SC_LOGIC_0; sc_start(1,SC_NS);
  if(!dut.reset_seen) return 5;
  std::ifstream exec_file("dart_execution.txt");
  std::string execution((std::istreambuf_iterator<char>(exec_file)),{});
  dut.restore_portable_execution_image(execution);
  if(dut.reset_seen) return 6;
  lookup_en_0=SC_LOGIC_1; lookup_key_0=sc_lv<4>(5);
  side_read_index=sc_lv<2>(1); sc_start(1,SC_NS);
  if(lookup_hit_0.read()!=SC_LOGIC_1 ||
     side_read_valid.read()!=SC_LOGIC_X ||
     side_read_key.read().to_string()!="1X01") return 1;
  const auto before=dut.portable_storage_image();
  for(const auto& invalid : std::vector<std::string>{
      text+" extra", "RHCL_ASSOC_STORAGE_V1 4 3\n1 0101\n",
      "RHCL_ASSOC_STORAGE_V1 4 3\n1 0101\nx 1z01\n0 0000\n",
      "RHCL_ASSOC_STORAGE_V1 5 3\n1 0101\nx 1x01\n0 0000\n"}) {
    try { dut.restore_portable_storage_image(invalid); return 2; }
    catch(const std::invalid_argument&) {}
    if(dut.portable_storage_image()!=before) return 3;
  }
  try { dut.restore_portable_execution_image(execution+" extra"); return 7; }
  catch(const std::invalid_argument&) {}
  if(dut.portable_storage_image()!=before || dut.reset_seen) return 8;
  try { dut.restore_portable_execution_image("incompatible 0 0\n"+text); return 10; }
  catch(const std::invalid_argument&) {}
  if(dut.portable_storage_image()!=before || dut.reset_seen) return 11;
  clk=SC_LOGIC_1; sc_start(1,SC_NS);
  try { dut.restore_portable_execution_image(execution); return 9; }
  catch(const std::logic_error&) {}
  clk=SC_LOGIC_0; sc_start(1,SC_NS);
  update_en_0=SC_LOGIC_1; update_index_0=sc_lv<2>(1);
  update_key_0=sc_lv<4>(10); update_entryValid_0=SC_LOGIC_1;
  sc_start(1,SC_NS); clk=SC_LOGIC_1; sc_start(1,SC_NS);
  clk=SC_LOGIC_0; sc_start(1,SC_NS);
  std::ofstream out("systemc.txt");
  out << dut.portable_storage_image();
  std::ofstream execution_out("systemc_execution.txt");
  execution_out << dut.portable_execution_image();
  clk=SC_LOGIC_1; sc_start(1,SC_NS);
  std::ofstream high_out("systemc_high_execution.txt");
  high_out << dut.portable_execution_image();
  return out.good() ? 0 : 4;
}
''');
      await File('${dir.path}/test.cpp').writeAsString(cpp.toString());
      if (!canRunSystemC()) {
        return;
      }
      final compile = await Process.run(
          'g++',
          [
            '-std=c++17',
            ...systemCHeaderArguments,
            'test.cpp',
            '-lsystemc',
            '-o',
            'systemc_test'
          ],
          workingDirectory: dir.path);
      expect(compile.exitCode, 0,
          reason: '${compile.stdout}\n${compile.stderr}');
      final systemc =
          await Process.run('./systemc_test', [], workingDirectory: dir.path);
      expect(systemc.exitCode, 0,
          reason: '${systemc.stdout}\n${systemc.stderr}');

      await File('${dir.path}/model.sv')
          .writeAsString(generateModelSystemVerilog(model, 'Cam')!);
      final sv = StringBuffer('module test;\n');
      for (final port in model.description.inputPorts.entries) {
        sv.writeln('logic [${port.value - 1}:0] ${port.key};');
      }
      for (final port in model.description.outputPorts.entries) {
        sv.writeln('wire [${port.value - 1}:0] ${port.key};');
      }
      final ports = {
        ...model.description.inputPorts.keys,
        ...model.description.outputPorts.keys
      };
      sv
        ..writeln('Cam dut(${ports.map((name) => '.$name($name)').join(',')});')
        ..writeln('initial begin');
      for (final port in model.description.inputPorts.keys) {
        sv.writeln("$port='0;");
      }
      sv.writeln(r'''
  #1; dut.load_storage("systemc.txt");
  dut.load_execution("systemc_execution.txt");
  lookup_en_0=1; lookup_key_0=4'd10; side_read_index=2'd1; #1;
  if (lookup_hit_0 !== 1'b1 || side_read_valid !== 1'b1 ||
      side_read_key !== 4'd10) $fatal(1,"Imported SystemC image mismatch");
  update_en_0=1; update_index_0=0; update_key_0=3;
  update_entryValid_0=1; #1; clk=1; #1; clk=0; #1;
  dut.save_storage("verilog.txt");
  dut.save_execution("verilog_execution.txt");
  clk=1; #1;
  dut.load_execution("systemc_high_execution.txt"); #1;
  dut.save_execution("verilog_high_execution.txt"); $finish;
end
endmodule
''');
      await File('${dir.path}/test.sv').writeAsString(sv.toString());
      if (!SimCompare.canRunIcarus()) {
        return;
      }
      final verilogCompile = await Process.run(
          'iverilog', ['-g2012', '-o', 'verilog_test', 'model.sv', 'test.sv'],
          workingDirectory: dir.path);
      expect(verilogCompile.exitCode, 0,
          reason: '${verilogCompile.stdout}\n${verilogCompile.stderr}');
      final verilog = await Process.run('vvp', ['verilog_test'],
          workingDirectory: dir.path);
      expect(verilog.exitCode, 0,
          reason: '${verilog.stdout}\n${verilog.stderr}');
      final returned = await File('${dir.path}/verilog.txt').readAsString();
      model.restorePortableStorageImage(returned);
      final returnedExecution =
          await File('${dir.path}/verilog_execution.txt').readAsString();
      model.restorePortableExecutionImage(returnedExecution);
      expect(model.portableExecutionImage().split('\n').first,
          '${model.description.portableExecutionIdentity} 0 0');
      final highExecution =
          await File('${dir.path}/verilog_high_execution.txt').readAsString();
      expect(() => model.restorePortableExecutionImage(highExecution),
          throwsStateError);
      final state = AssociativeModelState.fromPortableString(returned,
          keyWidth: 4, entryCount: 3);
      expect(state.entries[0]!.key, LogicValue.ofInt(3, 4));
      expect(state.entries[1]!.key, LogicValue.ofInt(10, 4));
      dut.input('qe0').put(1);
      dut.input('qk0').put(3);
      expect(dut.output('hit0').value, LogicValue.one);
      expect(dut.output('index0').value, LogicValue.ofInt(0, 2));
      var tickBoundaryChecked = false;
      Simulator.registerAction(Simulator.time + 1, () {
        expect(model.portableExecutionImage, throwsStateError);
        expect(() => model.restorePortableExecutionImage(returnedExecution),
            throwsStateError);
        tickBoundaryChecked = true;
      });
      while (!tickBoundaryChecked) {
        await Simulator.tick();
      }
      var clockRaised = false;
      Simulator.registerAction(Simulator.time + 1, () {
        dut.input('clk').put(1);
        clockRaised = true;
      });
      while (!clockRaised) {
        await Simulator.tick();
      }
      model.restorePortableExecutionImage(highExecution);
      expect(model.portableExecutionImage().toLowerCase(),
          highExecution.toLowerCase());
      while (!futureEventRan) {
        await Simulator.tick();
      }
      final rejected = StringBuffer('module reject;\n');
      for (final port in model.description.inputPorts.entries) {
        rejected.writeln('logic [${port.value - 1}:0] ${port.key};');
      }
      for (final port in model.description.outputPorts.entries) {
        rejected.writeln('wire [${port.value - 1}:0] ${port.key};');
      }
      rejected
        ..writeln('Cam dut(${ports.map((name) => '.$name($name)').join(',')});')
        ..writeln(r'''
initial begin
  clk=0; #1; dut.load_storage("bad.txt");
  $display("unexpectedly accepted"); $finish;
end
endmodule
''');
      await File('${dir.path}/reject.sv').writeAsString(rejected.toString());
      final rejectCompile = await Process.run(
          'iverilog', ['-g2012', '-o', 'reject', 'model.sv', 'reject.sv'],
          workingDirectory: dir.path);
      expect(rejectCompile.exitCode, 0,
          reason: '${rejectCompile.stdout}\n${rejectCompile.stderr}');
      for (final invalid in [
        '$image extra',
        image.replaceFirst('1x01', '1z01'),
        image.replaceFirst('V1 4', 'V1 5'),
        image.substring(0, image.lastIndexOf('0 0000')),
      ]) {
        await File('${dir.path}/bad.txt').writeAsString(invalid);
        final rejectedRun =
            await Process.run('vvp', ['reject'], workingDirectory: dir.path);
        expect(rejectedRun.exitCode, isNot(0),
            reason: '${rejectedRun.stdout}\n${rejectedRun.stderr}');
        expect(rejectedRun.stdout, isNot(contains('unexpectedly accepted')));
      }
      final rejectExecution =
          rejected.toString().replaceFirst('load_storage', 'load_execution');
      await File('${dir.path}/reject.sv').writeAsString(rejectExecution);
      final executionCompile = await Process.run(
          'iverilog', ['-g2012', '-o', 'reject_exec', 'model.sv', 'reject.sv'],
          workingDirectory: dir.path);
      expect(executionCompile.exitCode, 0,
          reason: '${executionCompile.stdout}\n${executionCompile.stderr}');
      for (final invalid in [
        highExecution,
        execution.replaceFirst(model.description.portableExecutionIdentity,
            'RHCL_ASSOC_EXEC_V1_incompatible'),
        '$execution extra',
      ]) {
        await File('${dir.path}/bad.txt').writeAsString(invalid);
        final rejectedRun = await Process.run('vvp', ['reject_exec'],
            workingDirectory: dir.path);
        expect(rejectedRun.exitCode, isNot(0),
            reason: '${rejectedRun.stdout}\n${rejectedRun.stderr}');
      }
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('portable associative storage supports scalar, wide and two-state ports',
      timeout: const Timeout(Duration(minutes: 2)), () async {
    final dir = await Directory.systemTemp.createTemp('assoc_portable_width_');
    try {
      for (final width in [1, 80]) {
        final description = ParallelAssociativeMemoryModelDescription(
          entryCount: 2,
          keyWidth: width,
          indexWidth: 70,
          updateCount: 0,
          matchVectors: [false],
          sideReadCount: 0,
          trackValidity: false,
          selection: AssociativeMatchSelection.lowestIndex,
          collision: AssociativeUpdateCollisionPolicy.highestPortWins,
        );
        final image = AssociativeModelState(
          keyWidth: width,
          entryCount: 2,
          entries: {
            0: (
              valid: LogicValue.x,
              key: LogicValue.filled(width, LogicValue.x)
            ),
            1: (
              valid: LogicValue.one,
              key: LogicValue.filled(width, LogicValue.one)
            ),
          },
        ).toPortableString();
        await File('${dir.path}/input.txt').writeAsString(image);
        for (final twoState in [false, true]) {
          await File('${dir.path}/model.h').writeAsString(
              description.generateSystemC(
                  className: 'Cam',
                  options: SystemCModelOptions(
                      portType: twoState
                          ? SystemCModelPortType.twoState
                          : SystemCModelPortType.fourState,
                      unknownOutputs:
                          SystemCUnknownOutputPolicy.zeroUntilReset)));
          final bit = twoState ? 'bool' : 'sc_logic';
          final key = width == 1
              ? bit
              : twoState
                  ? 'sc_biguint<$width>'
                  : 'sc_lv<$width>';
          final index = twoState ? 'sc_biguint<70>' : 'sc_lv<70>';
          final zero = twoState ? 'false' : 'SC_LOGIC_0';
          final cpp = '''
#include "model.h"
#include <fstream>
#include <iterator>
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<$bit> clk, reset, en, hit;
  sc_signal<$key> query;
  sc_signal<$index> index;
  Cam dut("dut");
  dut.clk(clk); dut.reset(reset); dut.lookup_en_0(en); dut.lookup_key_0(query);
  dut.lookup_hit_0(hit); dut.lookup_index_0(index);
  clk=$zero; reset=$zero; en=$zero; query=${width == 1 ? zero : '$key(0)'};
  sc_start(1,SC_NS);
  std::ifstream in("input.txt");
  std::string text((std::istreambuf_iterator<char>(in)),{});
  dut.restore_portable_storage_image(text); sc_start(1,SC_NS);
  std::ofstream out("systemc.txt"); out << dut.portable_storage_image();
  return out.good() ? 0 : 1;
}
''';
          await File('${dir.path}/test.cpp').writeAsString(cpp);
          if (!canRunSystemC()) {
            return;
          }
          final compile = await Process.run(
              'g++',
              [
                '-std=c++17',
                ...systemCHeaderArguments,
                'test.cpp',
                '-lsystemc',
                '-o',
                'systemc_test'
              ],
              workingDirectory: dir.path);
          expect(compile.exitCode, 0,
              reason: '$width $twoState\n${compile.stdout}\n${compile.stderr}');
          final run = await Process.run('./systemc_test', [],
              workingDirectory: dir.path);
          expect(run.exitCode, 0,
              reason: '$width $twoState\n${run.stdout}\n${run.stderr}');
          final returned = await File('${dir.path}/systemc.txt').readAsString();
          expect(
              AssociativeModelState.fromPortableString(returned,
                      keyWidth: width, entryCount: 2)
                  .toPortableString(),
              image);
        }
        await File('${dir.path}/model.sv').writeAsString(
            generateParallelAssociativeMemoryModelVerilog(description, 'Cam'));
        final sv = '''
module test;
  logic clk=0, reset=0, en=0;
  logic [${width - 1}:0] query='0;
  wire hit; wire [69:0] index;
  Cam dut(.clk(clk), .reset(reset), .lookup_en_0(en), .lookup_key_0(query),
      .lookup_hit_0(hit), .lookup_index_0(index));
  initial begin
    #1; dut.load_storage("systemc.txt"); #1; clk=1; #1; clk=0; #1;
    dut.save_storage("verilog.txt"); \$finish;
  end
endmodule
''';
        await File('${dir.path}/test.sv').writeAsString(sv);
        if (!SimCompare.canRunIcarus()) {
          return;
        }
        final compile = await Process.run(
            'iverilog', ['-g2012', '-o', 'verilog_test', 'model.sv', 'test.sv'],
            workingDirectory: dir.path);
        expect(compile.exitCode, 0,
            reason: '$width\n${compile.stdout}\n${compile.stderr}');
        final run = await Process.run('vvp', ['verilog_test'],
            workingDirectory: dir.path);
        expect(run.exitCode, 0, reason: '$width\n${run.stdout}\n${run.stderr}');
        final returned = await File('${dir.path}/verilog.txt').readAsString();
        expect(
            AssociativeModelState.fromPortableString(returned,
                    keyWidth: width, entryCount: 2)
                .toPortableString(),
            image);
      }
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('portable execution validates phase, policy and reset history',
      () async {
    _Harness build(AssociativeMatchSelection selection) => _Harness(
          behavioral: true,
          entries: 3,
          selection: selection,
          collision: AssociativeUpdateCollisionPolicy.highestPortWins,
        );
    final dut = build(AssociativeMatchSelection.lowestIndex);
    final incompatible = build(AssociativeMatchSelection.highestIndex);
    for (final harness in [dut, incompatible]) {
      for (final input in harness.inputs.values) {
        input.put(0);
      }
      await harness.build();
    }
    await Simulator.tick();
    final model = dut.memory as ParallelAssociativeMemoryModel;
    final other = incompatible.memory as ParallelAssociativeMemoryModel;
    final initial = model.snapshot();
    final initialImage = model.portableExecutionImage();
    expect(initialImage, contains(' 0 0\n'));
    var ran = false;
    Simulator.registerAction(Simulator.time + 1, () {
      dut.input('reset').put(1);
      ran = true;
    });
    while (!ran) {
      await Simulator.tick();
    }
    ran = false;
    Simulator.registerAction(Simulator.time + 1, () {
      dut.input('clk').put(1);
      ran = true;
    });
    while (!ran) {
      await Simulator.tick();
    }
    final highImage = model.portableExecutionImage();
    expect(highImage, contains(' 1 1\n'));
    final before = model.portableStorageImage();
    expect(() => model.restorePortableExecutionImage(initialImage),
        throwsStateError);
    expect(() => other.restorePortableExecutionImage(highImage),
        throwsFormatException);
    expect(
        () => model.restorePortableExecutionImage(
            highImage.replaceFirst(' 1 1\n', ' 1 x\n')),
        throwsFormatException);
    expect(model.portableStorageImage(), before);
    model.restore(initial);
    expect(model.portableExecutionImage(), contains(' 1 0\n'));
    model.restorePortableExecutionImage(highImage);
    expect(model.portableExecutionImage(), highImage);
  });

  test('two-state SystemC reports unknown outputs at the chosen boundary',
      timeout: const Timeout(Duration(minutes: 2)), () async {
    final description = ParallelAssociativeMemoryModelDescription(
      entryCount: 2,
      keyWidth: 4,
      indexWidth: 1,
      updateCount: 0,
      matchVectors: [false],
      sideReadCount: 0,
      trackValidity: true,
      selection: AssociativeMatchSelection.lowestIndex,
      collision: AssociativeUpdateCollisionPolicy.highestPortWins,
    );
    final dir = await Directory.systemTemp.createTemp('assoc_boundary_');
    try {
      for (final allowUntilReset in [false, true]) {
        await File('${dir.path}/model.h')
            .writeAsString(description.generateSystemC(
          className: 'Cam',
          options: SystemCModelOptions(
            portType: SystemCModelPortType.twoState,
            unknownOutputs: allowUntilReset
                ? SystemCUnknownOutputPolicy.zeroUntilReset
                : SystemCUnknownOutputPolicy.error,
          ),
        ));
        final source = '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<bool> clk, reset, en, hit, index, full, empty;
  sc_signal<sc_uint<4>> query;
  sc_signal<sc_uint<2>> count, valid;
  Cam dut("dut");
  dut.clk(clk); dut.reset(reset); dut.lookup_en_0(en); dut.lookup_key_0(query);
  dut.lookup_hit_0(hit); dut.lookup_index_0(index);
  dut.valid_count(count); dut.full(full); dut.empty(empty); dut.valid_mask(valid);
  clk=false; reset=false; en=true; query=0;
  try {
    sc_start(1,SC_NS);
    if(!${allowUntilReset ? 'true' : 'false'}) return 1;
    auto before=dut.portable_execution_image();
    reset=true; sc_start(1,SC_NS); clk=true; sc_start(1,SC_NS);
    clk=false; reset=false; sc_start(1,SC_NS);
    if(!dut.reset_seen) return 4;
    dut.restore_portable_execution_image(before); sc_start(1,SC_NS);
    if(dut.reset_seen) return 5;
    auto header=std::string("${description.portableExecutionIdentity} 0 0");
    auto position=before.find(header);
    if(position==std::string::npos) return 6;
    before.replace(position,header.size(),
        "${description.portableExecutionIdentity} 0 1");
    dut.restore_portable_execution_image(before); sc_start(1,SC_NS);
  } catch(const sc_report& error) {
    return std::string(error.get_msg_type())=="Cam" ? 0 : 2;
  }
  return 3;
}
''';
        await File('${dir.path}/test.cpp').writeAsString(source);
        if (!canRunSystemC()) {
          return;
        }
        final compile = await Process.run('g++', [
          '-std=c++17',
          ...systemCHeaderArguments,
          '${dir.path}/test.cpp',
          '-lsystemc',
          '-o',
          '${dir.path}/test'
        ]);
        expect(compile.exitCode, 0,
            reason: '$allowUntilReset\n${compile.stdout}\n${compile.stderr}');
        final run = await Process.run('${dir.path}/test', []);
        expect(run.exitCode, 0,
            reason: '$allowUntilReset\n${run.stdout}\n${run.stderr}');
      }
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('SystemC parallel ports handle scalar and wide values',
      timeout: const Timeout(Duration(minutes: 2)), () async {
    final dir = await Directory.systemTemp.createTemp('assoc_width_');
    try {
      for (final keyWidth in [1, 80]) {
        for (final twoState in [false, true]) {
          final description = ParallelAssociativeMemoryModelDescription(
            entryCount: 2,
            keyWidth: keyWidth,
            indexWidth: 70,
            updateCount: 1,
            matchVectors: [true],
            sideReadCount: 1,
            trackValidity: false,
            selection: AssociativeMatchSelection.lowestIndex,
            collision: AssociativeUpdateCollisionPolicy.highestPortWins,
          );
          await File('${dir.path}/model.h').writeAsString(
              description.generateSystemC(
                  className: 'Cam',
                  options: SystemCModelOptions(
                      portType: twoState
                          ? SystemCModelPortType.twoState
                          : SystemCModelPortType.fourState,
                      unknownOutputs:
                          SystemCUnknownOutputPolicy.zeroUntilReset)));
          final bit = twoState ? 'bool' : 'sc_logic';
          final idx = twoState ? 'sc_biguint<70>' : 'sc_lv<70>';
          final key = keyWidth == 1
              ? bit
              : twoState
                  ? 'sc_biguint<80>'
                  : 'sc_lv<80>';
          final mask = twoState ? 'sc_uint<2>' : 'sc_lv<2>';
          final one = twoState ? 'true' : 'SC_LOGIC_1';
          final zero = twoState ? 'false' : 'SC_LOGIC_0';
          final keyOne = keyWidth == 1 ? one : '$key(1)';
          final keyZero = keyWidth == 1 ? zero : '$key(0)';
          final sideCheck = keyWidth == 1
              ? 'sideKey.read()!=$one'
              : 'sideKey.read().to_uint64()!=1';
          final source = '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<$bit> clk, reset, we, wv, qe, hit, sideValid;
  sc_signal<$idx> wi, index, side;
  sc_signal<$key> wk, qk, sideKey;
  sc_signal<$mask> matches;
  Cam dut("dut");
  dut.clk(clk); dut.reset(reset); dut.update_en_0(we); dut.update_index_0(wi);
  dut.update_key_0(wk); dut.update_entryValid_0(wv);
  dut.lookup_en_0(qe); dut.lookup_key_0(qk); dut.lookup_hit_0(hit);
  dut.lookup_index_0(index); dut.lookup_matchVector_0(matches);
  dut.side_read_index(side); dut.side_read_key(sideKey); dut.side_read_valid(sideValid);
  clk=$zero; reset=$one; we=$zero; wi=$idx(1); wk=$keyZero; wv=$one;
  qe=$one; qk=$keyOne; side=$idx(1); sc_start(1,SC_NS);
  auto pulse=[&]() { clk=$one; sc_start(1,SC_NS); clk=$zero; sc_start(1,SC_NS); };
  pulse(); reset=$zero; we=$one; wk=$keyOne; pulse();
  if(hit.read()!=$one || index.read().to_uint64()!=1 ||
     matches.read().to_uint()!=2 || sideValid.read()!=$one || $sideCheck) return 1;
  ${keyWidth == 80 ? '''
  $key high(1); high[79]=1; high[64]=1;
  $idx alias(1); alias[69]=1;
  wi=alias; wk=high; qk=high; side=alias; pulse();
  if(hit.read()!=$zero || sideValid.read()!=$zero ||
     sideKey.read()!=$keyZero) return 2;
  wi=$idx(0); side=$idx(0); pulse();
  if(hit.read()!=$one || index.read()!=$idx(0) ||
     sideValid.read()!=$one || sideKey.read()!=high) return 3;
  qk=$keyOne; we=$zero; sc_start(1,SC_NS);
  if(hit.read()!=$one || index.read()!=$idx(1)) return 4;
  auto saved=dut.snapshot();
  reset=$one; pulse(); reset=$zero; sc_start(1,SC_NS);
  if(hit.read()!=$zero) return 5;
  dut.restore(saved); sc_start(1,SC_NS);
  if(hit.read()!=$one || sideKey.read()!=high) return 6;
  ''' : ''}
  return 0;
}
''';
          await File('${dir.path}/test.cpp').writeAsString(source);
          if (!canRunSystemC()) {
            return;
          }
          final compile = await Process.run('g++', [
            '-std=c++17',
            ...systemCHeaderArguments,
            '${dir.path}/test.cpp',
            '-lsystemc',
            '-o',
            '${dir.path}/test'
          ]);
          expect(compile.exitCode, 0,
              reason:
                  '$keyWidth/$twoState\n${compile.stdout}\n${compile.stderr}');
          final run = await Process.run('${dir.path}/test', []);
          expect(run.exitCode, 0,
              reason: '$keyWidth/$twoState\n${run.stdout}\n${run.stderr}');
        }
      }
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
