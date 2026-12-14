// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// replacement_miter_test.dart
// Cross-simulator replacement policy equivalence.
//
// 2026 November 7
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../environment/icarus_test_utils.dart';
import '../../environment/systemc_test_utils.dart';
import '../backend_miter_utils.dart';

class _Harness extends Module {
  _Harness(int count, ReplacementPolicyModelKind kind,
      {required bool software}) {
    final width = max(1, (count - 1).bitLength);
    final hits = List.generate(2, (_) => ReplacementAccessInterface(count));
    final commits = List.generate(2, (_) => ReplacementCommitInterface(count));
    final allocations =
        List.generate(2, (_) => ReplacementAllocationInterface(count));
    for (var i = 0; i < 2; i++) {
      hits[i].en <= addInput('access_${i}_en', Logic());
      hits[i].index <=
          addInput('access_${i}_index', Logic(width: width), width: width);
      commits[i].en <= addInput('commit_${i}_en', Logic());
      commits[i].index <=
          addInput('commit_${i}_index', Logic(width: width), width: width);
      allocations[i].en <= addInput('allocation_${i}_en', Logic());
      allocations[i].commit <= addInput('allocation_${i}_commit', Logic());
    }
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final valid = addInput('validMask', Logic(width: count), width: count);
    final eligible =
        addInput('eligibleMask', Logic(width: count), width: count);
    final ReplacementPolicy policy;
    if (software) {
      policy = ReplacementPolicyModel(
          clk: clk,
          reset: reset,
          validMask: valid,
          eligibleMask: eligible,
          accesses: hits,
          commits: commits,
          allocations: allocations,
          entryCount: count,
          kind: kind);
    } else if (kind == ReplacementPolicyModelKind.roundRobin) {
      policy = RoundRobinReplacement(
          clk: clk,
          reset: reset,
          validMask: valid,
          eligibleMask: eligible,
          accesses: hits,
          commits: commits,
          allocations: allocations,
          entryCount: count);
    } else {
      policy = TreePseudoLruReplacement(
          clk: clk,
          reset: reset,
          validMask: valid,
          eligibleMask: eligible,
          accesses: hits,
          commits: commits,
          allocations: allocations,
          entryCount: count);
    }
    addOutput('invalidAccess') <= policy.invalidAccess;
    addOutput('invalidCommit') <= policy.invalidCommit;
    for (var i = 0; i < 2; i++) {
      addOutput('allocation_${i}_valid') <= allocations[i].valid;
      addOutput('allocation_${i}_index', width: width) <= allocations[i].index;
      addOutput('allocation_${i}_evict') <= allocations[i].evict;
    }
  }
}

/// A replacement policy, RTL or model, with every port exposed.
class _MiterPolicy extends MiterDevice {
  _MiterPolicy(int count, ReplacementPolicyModelKind kind,
      {required bool model,
      required int accessCount,
      required int commitCount,
      required int allocationCount})
      : super('replacement_miter_${kind.name}_$count') {
    final width = max(1, (count - 1).bitLength);
    final accesses = [
      for (var i = 0; i < accessCount; i++) ReplacementAccessInterface(count)
    ];
    final commits = [
      for (var i = 0; i < commitCount; i++) ReplacementCommitInterface(count)
    ];
    final allocations = [
      for (var i = 0; i < allocationCount; i++)
        ReplacementAllocationInterface(count)
    ];
    for (final (i, port) in accesses.indexed) {
      port.en <= stimulate('access_${i}_en', 1);
      port.index <= stimulate('access_${i}_index', width);
    }
    for (final (i, port) in commits.indexed) {
      port.en <= stimulate('commit_${i}_en', 1);
      port.index <= stimulate('commit_${i}_index', width);
    }
    for (final (i, port) in allocations.indexed) {
      port.en <= stimulate('allocation_${i}_en', 1);
      port.commit <= stimulate('allocation_${i}_commit', 1);
    }
    final valid = stimulate('validMask', count);
    final eligible = stimulate('eligibleMask', count);
    final ReplacementPolicy policy;
    if (model) {
      policy = ReplacementPolicyModel(
          clk: clk,
          reset: reset,
          validMask: valid,
          eligibleMask: eligible,
          accesses: accesses,
          commits: commits,
          allocations: allocations,
          entryCount: count,
          kind: kind);
    } else if (kind == ReplacementPolicyModelKind.roundRobin) {
      policy = RoundRobinReplacement(
          clk: clk,
          reset: reset,
          validMask: valid,
          eligibleMask: eligible,
          accesses: accesses,
          commits: commits,
          allocations: allocations,
          entryCount: count);
    } else {
      policy = TreePseudoLruReplacement(
          clk: clk,
          reset: reset,
          validMask: valid,
          eligibleMask: eligible,
          accesses: accesses,
          commits: commits,
          allocations: allocations,
          entryCount: count);
    }
    observe('invalidAccess', policy.invalidAccess);
    observe('invalidCommit', policy.invalidCommit);
    for (final (i, port) in allocations.indexed) {
      observe('allocation_${i}_valid', port.valid);
      observe('allocation_${i}_index', port.index);
      observe('allocation_${i}_evict', port.evict);
    }
  }
}

String _bit(LogicValue bit) {
  if (bit == LogicValue.zero) {
    return '0';
  }
  if (bit == LogicValue.one) {
    return '1';
  }
  if (bit == LogicValue.z) {
    return 'Z';
  }
  return 'X';
}

String _binary(LogicValue value) =>
    [for (var bit = value.width - 1; bit >= 0; bit--) _bit(value[bit])].join();

Future<void> _checkSystemC(
  ReplacementPolicyModelDescription description,
  List<Vector> vectors, {
  required SystemCModelPortType portType,
}) async {
  final twoState = portType == SystemCModelPortType.twoState;
  final directory = await Directory.systemTemp.createTemp('replacement_miter_');
  try {
    final model = description.generateSystemC(
        className: 'Replacement',
        options: SystemCModelOptions(
            portType: portType,
            unknownOutputs: SystemCUnknownOutputPolicy.zeroUntilReset));
    await File('${directory.path}/model.h').writeAsString(model);
    String type(int width) => twoState
        ? width == 1
            ? 'bool'
            : width <= 64
                ? 'sc_uint<$width>'
                : 'sc_biguint<$width>'
        : width == 1
            ? 'sc_logic'
            : 'sc_lv<$width>';
    // The vectors are a table that one loop applies. Written out as a
    // statement for every bit of every vector, they took the compiler
    // several times longer than the model does.
    final inputs = vectors.first.inputValues.keys.toList();
    String row(Vector vector) {
      expect(vector.inputValues.keys, inputs);
      return '  {${[
        for (final name in inputs)
          '"${_binary(vector.inputValues[name] as LogicValue)}"'
      ].join(',')}},';
    }

    final cpp = StringBuffer('''
#include "model.h"
#include <iostream>
#include <string>
using namespace sc_core;
using namespace sc_dt;
// The bits of a table entry, most significant first. A string that begins
// "0X" would be read as hexadecimal if given to sc_lv itself.
template <int W> static sc_lv<W> bits(const char* text) {
  sc_lv<W> value;
  for (int bit = 0; bit < W; bit++) value[bit] = sc_logic(text[W - 1 - bit]);
  return value;
}
static const char* const vectors[][${inputs.length}] = {
${vectors.map(row).join('\n')}
};
int sc_main(int, char**) {
  Replacement dut("dut");
  Replacement::image saved, beforeReset;
''');
    for (final port in [
      ...description.inputPorts.entries,
      ...description.outputPorts.entries
    ]) {
      cpp
        ..writeln('  sc_signal<${type(port.value)}> s_${port.key};')
        ..writeln('  dut.${port.key}(s_${port.key});');
    }

    cpp.writeln('  auto apply = [&](unsigned index) {');
    for (final (column, name) in inputs.indexed) {
      final width = description.inputPorts[name]!;
      for (final vector in vectors) {
        final value = vector.inputValues[name] as LogicValue;
        expect(value.width, width);
        if (twoState) {
          expect(value.isValid, isTrue, reason: 'two-state input $name');
        }
      }
      final text = 'vectors[index][$column]';
      final value = twoState
          ? width == 1
              ? "$text[0] == '1'"
              : '${type(width)}(bits<$width>($text))'
          : width == 1
              ? 'sc_logic($text[0])'
              : 'bits<$width>($text)';
      cpp.writeln('    s_$name = $value;');
    }
    cpp.writeln('  };');

    final fields = <String>[];
    for (final output in description.outputPorts.entries) {
      final signal = 's_${output.key}.read()';
      fields.add(twoState
          ? output.value == 1
              ? signal
              : 'sc_lv<${output.value}>($signal).to_string()'
          : output.value == 1
              ? '$signal.to_char()'
              : '$signal.to_string()');
    }
    cpp
      ..writeln('  auto capture = [&](const std::string& label) {')
      ..writeln('    std::cout << "M " << label << " " << '
          '${fields.join(' << " " << ')} << "\\n";')
      ..writeln('  };');

    final expected = <String>[];
    void expectCapture(String label, Vector vector) {
      final values = description.outputPorts.keys
          .map((name) =>
              _binary(vector.expectedOutputValues[name] as LogicValue))
          .join(' ');
      expected.add('M $label $values');
    }

    // The first vector of a two-state trace is applied but not compared.
    final firstCaptured = twoState ? 1 : 0;
    cpp.writeln('''
  for (unsigned index = 0; index < ${vectors.length}; index++) {
    apply(index);
    sc_start(1,SC_NS);
    if (index == 0) beforeReset=dut.snapshot();
    if (index == 10) saved=dut.snapshot();
    if (index >= $firstCaptured) capture(std::to_string(index));
  }
  apply(10); dut.restore(saved); sc_start(1,SC_NS); capture("restore");''');
    for (var step = firstCaptured; step < vectors.length; step++) {
      expectCapture('$step', vectors[step]);
    }
    expectCapture('restore', vectors[10]);
    if (!twoState) {
      cpp.writeln('  apply(0); dut.restore(beforeReset); sc_start(1,SC_NS); '
          'capture("restore_unknown");');
      expectCapture('restore_unknown', vectors[0]);
    }
    cpp.writeln('  return 0;\n}');
    await File('${directory.path}/test.cpp').writeAsString(cpp.toString());
    if (!canRunSystemC()) {
      return;
    }
    final compile = await Process.run('g++', [
      '-std=c++17',
      ...systemCHeaderArguments,
      '${directory.path}/test.cpp',
      '-lsystemc',
      '-o',
      '${directory.path}/test'
    ]);
    expect(compile.exitCode, 0,
        reason: '$portType\n${compile.stdout}\n${compile.stderr}');
    final run = await Process.run('${directory.path}/test', []);
    expect(run.exitCode, 0, reason: '$portType\n${run.stdout}\n${run.stderr}');
    final actual = (run.stdout as String)
        .split('\n')
        .where((line) => line.startsWith('M '))
        .toList();
    expect(actual, expected, reason: 'SystemC trace differs for $portType');
  } finally {
    await directory.delete(recursive: true);
  }
}

void main() {
  tearDown(Simulator.reset);

  test('two-state SystemC reports unknown outputs at the configured boundary',
      timeout: const Timeout(Duration(minutes: 2)), () async {
    final directory = await Directory.systemTemp.createTemp('replacement_x_');
    try {
      final description = ReplacementPolicyModelDescription(
          replacementKind: ReplacementPolicyModelKind.roundRobin,
          entryCount: 3,
          accessCount: 0,
          commitCount: 0,
          allocationCount: 1);
      for (final policy in SystemCUnknownOutputPolicy.values) {
        await File('${directory.path}/model.h').writeAsString(
            description.generateSystemC(
                className: 'Replacement',
                options: SystemCModelOptions(
                    portType: SystemCModelPortType.twoState,
                    unknownOutputs: policy)));
        final cpp = '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_report_handler::set_actions(SC_ERROR, SC_THROW);
  sc_signal<bool> clk, reset, invalidAccess, invalidCommit, en, commit, valid, evict;
  sc_signal<sc_uint<3>> validMask, eligibleMask;
  sc_signal<sc_uint<2>> index;
  Replacement dut("dut");
  dut.clk(clk); dut.reset(reset); dut.validMask(validMask);
  dut.eligibleMask(eligibleMask); dut.invalidAccess(invalidAccess);
  dut.invalidCommit(invalidCommit); dut.allocation_0_en(en);
  dut.allocation_0_commit(commit); dut.allocation_0_valid(valid);
  dut.allocation_0_index(index); dut.allocation_0_evict(evict);
  clk=false; reset=true; validMask=7; eligibleMask=7; en=true; commit=false;
  int stage=0;
  try {
    sc_start(1,SC_NS);
    ${policy == SystemCUnknownOutputPolicy.error ? 'return 1;' : ''}
    stage=1;
    clk=true; sc_start(1,SC_NS);
    clk=false; sc_start(1,SC_NS);
    auto image=dut.snapshot();
    image.state=sc_lv<2>(SC_LOGIC_X);
    image.resetSeen=true;
    dut.restore(image); stage=2; sc_start(1,SC_NS);
    return 2;
  } catch(const sc_report&) {
    return stage==${policy == SystemCUnknownOutputPolicy.error ? 0 : 2} ? 0 : 3;
  }
}
''';
        await File('${directory.path}/test.cpp').writeAsString(cpp);
        if (!canRunSystemC()) {
          return;
        }
        final compile = await Process.run('g++', [
          '-std=c++17',
          ...systemCHeaderArguments,
          '${directory.path}/test.cpp',
          '-lsystemc',
          '-o',
          '${directory.path}/test'
        ]);
        expect(compile.exitCode, 0,
            reason: '$policy\n${compile.stdout}\n${compile.stderr}');
        final run = await Process.run('${directory.path}/test', []);
        expect(run.exitCode, 0,
            reason: '$policy\n${run.stdout}\n${run.stderr}');
      }
    } finally {
      await directory.delete(recursive: true);
    }
  });

  test('SystemC replacement supports masks wider than 64 bits',
      timeout: const Timeout(Duration(minutes: 2)), () async {
    final directory =
        await Directory.systemTemp.createTemp('replacement_wide_');
    try {
      final description = ReplacementPolicyModelDescription(
          replacementKind: ReplacementPolicyModelKind.roundRobin,
          entryCount: 70,
          accessCount: 0,
          commitCount: 0,
          allocationCount: 1);
      for (final portType in SystemCModelPortType.values) {
        final twoState = portType == SystemCModelPortType.twoState;
        await File('${directory.path}/model.h').writeAsString(
            description.generateSystemC(
                className: 'Replacement',
                options: SystemCModelOptions(
                    portType: portType,
                    unknownOutputs:
                        SystemCUnknownOutputPolicy.zeroUntilReset)));
        final bit = twoState ? 'bool' : 'sc_logic';
        final mask = twoState ? 'sc_biguint<70>' : 'sc_lv<70>';
        final index = twoState ? 'sc_uint<7>' : 'sc_lv<7>';
        final zero = twoState ? 'false' : 'SC_LOGIC_0';
        final one = twoState ? 'true' : 'SC_LOGIC_1';
        final cpp = '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<$bit> clk, reset, invalidAccess, invalidCommit, en, commit, valid, evict;
  sc_signal<$mask> validMask, eligibleMask;
  sc_signal<$index> index;
  Replacement dut("dut");
  dut.clk(clk); dut.reset(reset); dut.validMask(validMask);
  dut.eligibleMask(eligibleMask); dut.invalidAccess(invalidAccess);
  dut.invalidCommit(invalidCommit); dut.allocation_0_en(en);
  dut.allocation_0_commit(commit); dut.allocation_0_valid(valid);
  dut.allocation_0_index(index); dut.allocation_0_evict(evict);
  $mask eligible=0; eligible[68]=1;
  clk=$zero; reset=$one; validMask=0; eligibleMask=eligible; en=$one; commit=$zero;
  sc_start(1,SC_NS);
  clk=$one; sc_start(1,SC_NS);
  return valid.read()==$one && index.read().to_uint()==68 && evict.read()==$zero
    ? 0 : 1;
}
''';
        await File('${directory.path}/test.cpp').writeAsString(cpp);
        if (!canRunSystemC()) {
          return;
        }
        final compile = await Process.run('g++', [
          '-std=c++17',
          ...systemCHeaderArguments,
          '${directory.path}/test.cpp',
          '-lsystemc',
          '-o',
          '${directory.path}/test'
        ]);
        expect(compile.exitCode, 0,
            reason: '$portType\n${compile.stdout}\n${compile.stderr}');
        final run = await Process.run('${directory.path}/test', []);
        expect(run.exitCode, 0,
            reason: '$portType\n${run.stdout}\n${run.stderr}');
      }
    } finally {
      await directory.delete(recursive: true);
    }
  });

  // Mostly known random traffic exercises the integer evaluation at sizes up
  // to the native mask limit and the four-state fallback above it. Brief
  // unknown inputs force fallback, then reset restores known state.
  const recoveryPeriod = 97;
  for (final (kind, count) in [
    (ReplacementPolicyModelKind.treePseudoLru, 2),
    (ReplacementPolicyModelKind.treePseudoLru, 8),
    (ReplacementPolicyModelKind.treePseudoLru, 32),
    (ReplacementPolicyModelKind.treePseudoLru, 64),
    (ReplacementPolicyModelKind.roundRobin, 5),
    (ReplacementPolicyModelKind.roundRobin, 32),
    (ReplacementPolicyModelKind.roundRobin, 64),
  ]) {
    test('$kind $count known-value software matches RTL', () async {
      final rtl = _Harness(count, kind, software: false);
      final software = _Harness(count, kind, software: true);
      await rtl.build();
      await software.build();
      final random = Random(77 + count);
      final widths = {
        for (final port in rtl.inputs.values) port.name: port.width
      };
      final outputNames = rtl.outputs.keys.toList();
      // One full period covers unknown controls, reset, and recovery on the
      // expensive wide RTL. Keep the longer random sweep for smaller tables.
      final cycles =
          count > TreePseudoLru.nativeMaskBits ? recoveryPeriod : 400;
      LogicValue mask() => switch (random.nextInt(4)) {
            0 => LogicValue.filled(count, LogicValue.one),
            1 => LogicValue.filled(count, LogicValue.zero),
            _ => LogicValue.of([
                for (var b = 0; b < count; b++)
                  LogicValue.ofBool(random.nextInt(4) == 0)
              ]),
          };
      var checks = 0;
      for (var cycle = 0; cycle < cycles; cycle++) {
        final phaseInPeriod = cycle % recoveryPeriod;
        final inputs = <String, LogicValue>{
          for (final port in widths.entries)
            if (port.key != 'clk' && port.key != 'reset')
              port.key: port.key.endsWith('Mask')
                  ? mask()
                  : LogicValue.ofInt(
                      random.nextInt(1 << port.value), port.value),
          'reset': LogicValue.ofBool(phaseInPeriod == 0 || phaseInPeriod == 60),
        };
        if (phaseInPeriod >= 50 && phaseInPeriod < 55) {
          final names = inputs.keys.where((name) => name != 'reset').toList();
          final name = names[random.nextInt(names.length)];
          inputs[name] = LogicValue.filled(inputs[name]!.width, LogicValue.x);
        }
        for (var phase = 0; phase < 2; phase++) {
          final step = {...inputs, 'clk': LogicValue.ofInt(phase, 1)};
          final time = cycle * 8 + phase * 4 + 1;
          Simulator.registerAction(time, () {
            for (final input in step.entries) {
              rtl.input(input.key).put(input.value);
              software.input(input.key).put(input.value);
            }
          });
          Simulator.registerAction(time + 1, () {
            for (final name in outputNames) {
              expect(software.output(name).value, rtl.output(name).value,
                  reason: '$kind/$count cycle=$cycle phase=$phase '
                      'output=$name');
            }
            checks++;
          });
        }
      }
      await Simulator.run();
      expect(checks, cycles * 2);
    });
  }

  for (final (kind, count) in [
    (ReplacementPolicyModelKind.roundRobin, 1),
    (ReplacementPolicyModelKind.roundRobin, 3),
    (ReplacementPolicyModelKind.roundRobin, 8),
    (ReplacementPolicyModelKind.treePseudoLru, 1),
    (ReplacementPolicyModelKind.treePseudoLru, 4),
    (ReplacementPolicyModelKind.treePseudoLru, 8),
  ]) {
    test('$kind $count four-state Dart, Verilog and SystemC miter',
        timeout: const Timeout(Duration(minutes: 3)), () async {
      final rtl = _Harness(count, kind, software: false);
      final software = _Harness(count, kind, software: true);
      await rtl.build();
      await software.build();
      final random = Random(426 + count);
      final widths = {
        for (final port in rtl.inputs.values) port.name: port.width
      };
      final outputNames = rtl.outputs.keys.toList();
      final vectors = <Vector>[];
      for (var cycle = 0; cycle < 120; cycle++) {
        final inputs = <String, LogicValue>{};
        for (final port in widths.entries) {
          final bits = [
            for (var b = 0; b < port.value; b++)
              if (random.nextBool()) LogicValue.one else LogicValue.zero
          ];
          inputs[port.key] = LogicValue.of(bits);
        }
        inputs['reset'] = cycle % 20 == 0 ? LogicValue.one : LogicValue.zero;
        if (cycle >= 30 && cycle % 3 != 0 && cycle % 20 != 0) {
          final names = widths.keys
              .where((name) => name != 'clk' && name != 'reset')
              .toList();
          final name = names[random.nextInt(names.length)];
          final value = inputs[name]!;
          final bits = [for (var bit = 0; bit < value.width; bit++) value[bit]];
          bits[random.nextInt(bits.length)] =
              random.nextBool() ? LogicValue.x : LogicValue.z;
          inputs[name] = LogicValue.of(bits);
        }
        if (cycle >= 30 && cycle % 29 == 5) {
          inputs['reset'] = LogicValue.x;
        }
        for (var phase = 0; phase < 2; phase++) {
          final step = {...inputs, 'clk': LogicValue.ofInt(phase, 1)};
          final time = cycle * 8 + phase * 4 + 1;
          Simulator.registerAction(time, () {
            for (final input in step.entries) {
              rtl.input(input.key).put(input.value);
              software.input(input.key).put(input.value);
            }
          });
          Simulator.registerAction(time + 1, () {
            final outputs = {
              for (final name in outputNames) name: rtl.output(name).value
            };
            for (final output in outputs.entries) {
              expect(software.output(output.key).value, output.value,
                  reason: '$kind/$count cycle=$cycle phase=$phase '
                      'inputs=$step output=${output.key}');
            }
            vectors.add(Vector(step, outputs));
          });
        }
      }
      await Simulator.run();
      expect(vectors.length, 240);
      checkIverilogVector(rtl, vectors);
      // The software harness emits the model's behavioral Verilog.
      checkIverilogVector(software, vectors);
      final description = ReplacementPolicyModelDescription(
          replacementKind: kind,
          entryCount: count,
          accessCount: 2,
          commitCount: 2,
          allocationCount: 2);
      await _checkSystemC(description, vectors,
          portType: SystemCModelPortType.fourState);
      await _checkSystemC(description, vectors.take(60).toList(),
          portType: SystemCModelPortType.twoState);
    });
  }

  for (final kind in ReplacementPolicyModelKind.values) {
    for (final count in [1, 3, 4, 8]) {
      if (kind == ReplacementPolicyModelKind.treePseudoLru && count == 3) {
        continue;
      }
      for (final (accesses, commits, allocations) in [(1, 0, 1), (2, 1, 3)]) {
        test(
            '$kind $count A$accesses C$commits L$allocations two-state '
            'hierarchy miter',
            timeout: const Timeout(Duration(minutes: 3)), () async {
          MiterDevice device({required bool model}) => _MiterPolicy(count, kind,
              model: model,
              accessCount: accesses,
              commitCount: commits,
              allocationCount: allocations);
          await checkBackendMiter(
              rtl: device(model: false),
              model: () => device(model: true),
              select: (module) => module is ReplacementPolicyModel,
              verify: (built) => expect(
                  built.subModules.whereType<ReplacementPolicyModel>(),
                  hasLength(1)));
        });
      }
    }
  }

  // Only a known rising clock edge updates the model, so unknown and
  // high-impedance clock transitions hold state in Dart and in Verilog.
  for (final kind in ReplacementPolicyModelKind.values) {
    test('$kind unknown clock edges match in Dart and Verilog',
        timeout: const Timeout(Duration(minutes: 3)), () async {
      final software = _Harness(4, kind, software: true);
      await software.build();
      final widths = {
        for (final port in software.inputs.values) port.name: port.width
      };
      final clocks = [
        LogicValue.zero,
        LogicValue.one,
        LogicValue.x,
        LogicValue.one,
        LogicValue.z,
        LogicValue.one,
        LogicValue.zero,
        LogicValue.x,
        LogicValue.zero,
      ];
      final steps = <Map<String, LogicValue>>[];
      for (var cycle = 0; cycle < 12; cycle++) {
        // Every committed allocation advances the state, so a spurious
        // update changes the next allocation.
        final inputs = {
          for (final port in widths.entries)
            port.key: LogicValue.filled(
                port.value,
                port.key.endsWith('Mask') || port.key.startsWith('allocation_0')
                    ? LogicValue.one
                    : LogicValue.zero),
          'reset': LogicValue.ofBool(cycle < 2),
        };
        for (final clock in clocks) {
          steps.add({...inputs, 'clk': clock});
        }
      }
      final vectors = <Vector>[];
      for (final (index, step) in steps.indexed) {
        Simulator.registerAction(1 + 10 * index, () {
          for (final input in step.entries) {
            software.input(input.key).put(input.value);
          }
        });
        Simulator.registerAction(2 + 10 * index, () {
          vectors.add(Vector(step, {
            for (final output in software.outputs.entries)
              output.key: output.value.value
          }));
        });
      }
      await Simulator.run();
      checkIverilogVector(software, vectors);
    });
  }
}
