// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// fixed_priority_cache_scheduler_test.dart
// Tests resource scheduling against an independent reference model.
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

class _Harness extends Module {
  FixedPriorityCacheSchedulerModel? scheduler;

  _Harness({bool behavioral = false}) {
    final ports = CacheSchedulerPorts(requestCount: 3, capacities: [2, 3]);
    for (var resource = 0; resource < 2; resource++) {
      ports.available[resource] <=
          addInput('a$resource', Logic(width: 2), width: 2);
    }
    for (var index = 0; index < 3; index++) {
      ports.requests[index].valid <= addInput('v$index', Logic());
      ports.conflicts[index] <= addInput('c$index', Logic(width: 3), width: 3);
      for (var resource = 0; resource < 2; resource++) {
        ports.requests[index].demand[resource] <=
            addInput('d${index}_$resource', Logic(width: 2), width: 2);
      }
    }
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    if (behavioral) {
      scheduler = FixedPriorityCacheSchedulerModel(
          clk: clk, reset: reset, ports: ports);
    } else {
      FixedPriorityCacheScheduler(clk: clk, reset: reset, ports: ports);
    }
    addOutput('invalid') <= ports.invalidInputs;
    for (var index = 0; index < 3; index++) {
      addOutput('g$index') <= ports.requests[index].grant;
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

Future<void> _checkBehavioralVerilog(
    FixedPriorityCacheSchedulerModel model, List<Vector> vectors) async {
  final dir = await Directory.systemTemp.createTemp('scheduler_verilog_');
  try {
    final source = generateModelSystemVerilog(model, 'Scheduler');
    expect(source, isNotNull);
    await File('${dir.path}/model.sv').writeAsString(source!);
    final bench = StringBuffer('''
module test;
  reg clk, reset;
  reg [1:0] a[0:1], d[0:2][0:1];
  reg [2:0] c[0:2];
  reg v[0:2];
  wire invalid;
  wire [2:0] g;
  Scheduler dut(.clk(clk), .reset(reset), .invalidInputs(invalid),
      .available_0(a[0]), .available_1(a[1]),
''');
    final bindings = <String>[];
    for (var i = 0; i < 3; i++) {
      bindings.addAll([
        '.request_${i}_valid(v[$i])',
        '.request_${i}_conflicts(c[$i])',
        '.request_${i}_grant(g[$i])',
        for (var r = 0; r < 2; r++) '.request_${i}_demand_$r(d[$i][$r])'
      ]);
    }
    bench.writeln('      ${bindings.join(', ')});\n  initial begin');
    String literal(LogicValue value) => "${value.width}'b"
        '${[
          for (var bit = value.width - 1; bit >= 0; bit--) _bit(value[bit])
        ].join()}';
    for (final (index, vector) in vectors.indexed) {
      final values = vector.inputValues;
      bench
        ..writeln('    clk=${literal(values['clk'] as LogicValue)};')
        ..writeln('    reset=${literal(values['reset'] as LogicValue)};');
      for (var r = 0; r < 2; r++) {
        bench.writeln('    a[$r]=${literal(values['a$r'] as LogicValue)};');
      }
      for (var i = 0; i < 3; i++) {
        bench
          ..writeln('    v[$i]=${literal(values['v$i'] as LogicValue)};')
          ..writeln('    c[$i]=${literal(values['c$i'] as LogicValue)};');
        for (var r = 0; r < 2; r++) {
          bench.writeln(
              '    d[$i][$r]=${literal(values['d${i}_$r'] as LogicValue)};');
        }
      }
      bench.writeln('    #1; \$display("M $index %b%b%b%b", '
          'invalid,g[0],g[1],g[2]);');
    }
    bench.writeln('    \$finish;\n  end\nendmodule');
    await File('${dir.path}/test.sv').writeAsString(bench.toString());
    if (!canRunIcarus()) {
      return;
    }
    final compile = await Process.run(
        'iverilog', ['-g2012', '-o', 'test', 'model.sv', 'test.sv'],
        workingDirectory: dir.path);
    expect(compile.exitCode, 0, reason: '${compile.stdout}\n${compile.stderr}');
    final run = await Process.run('vvp', ['test'], workingDirectory: dir.path);
    expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
    final actual = (run.stdout as String)
        .split('\n')
        .where((line) => line.startsWith('M '))
        .map((line) => line.toUpperCase())
        .toList();
    expect(actual, [
      for (final (index, vector) in vectors.indexed)
        'M $index ${[
          vector.expectedOutputValues['invalid'] as LogicValue,
          for (var i = 0; i < 3; i++)
            vector.expectedOutputValues['g$i'] as LogicValue
        ].map(_bit).join()}'
    ]);
  } finally {
    await dir.delete(recursive: true);
  }
}

Future<void> _checkBehavioralSystemC(
    List<Vector> vectors, SystemCModelPortType portType) async {
  final twoState = portType == SystemCModelPortType.twoState;
  final dir = await Directory.systemTemp.createTemp('scheduler_miter_');
  try {
    final model =
        CacheSchedulerModelDescription(requestCount: 3, capacities: [2, 3])
            .generateSystemC(
                className: 'Scheduler',
                options: SystemCModelOptions(portType: portType));
    await File('${dir.path}/model.h').writeAsString(model);
    // The signals driven for each vector, with the name of the input that
    // drives each and its width.
    final fields = <(String signal, String input, int width)>[
      ('clk', 'clk', 1),
      ('reset', 'reset', 1),
      for (var r = 0; r < 2; r++) ('a[$r]', 'a$r', 2),
      for (var i = 0; i < 3; i++) ...[
        ('v[$i]', 'v$i', 1),
        ('c[$i]', 'c$i', 3),
        for (var r = 0; r < 2; r++) ('d[$i][$r]', 'd${i}_$r', 2),
      ],
    ];

    // The vectors are a table that one loop applies. Written out as a
    // statement for every bit of every vector, they took the compiler far
    // longer than the model does.
    String cell(LogicValue value) => twoState
        ? '${value.toInt()}'
        : '"${[
            for (var bit = value.width - 1; bit >= 0; bit--) _bit(value[bit])
          ].join()}"';
    final cpp = StringBuffer('''
#include "model.h"
#include <iostream>
using namespace sc_core;
using namespace sc_dt;
// The bits of a table entry, most significant first. A string that begins
// "0X" would be read as hexadecimal if given to sc_lv itself.
template <int W> static sc_lv<W> bits(const char* text) {
  sc_lv<W> value;
  for (int bit = 0; bit < W; bit++) value[bit] = sc_logic(text[W - 1 - bit]);
  return value;
}
static const ${twoState ? 'unsigned' : 'char* const'} vectors[][${fields.length}] = {
''');
    for (final vector in vectors) {
      cpp.writeln('  {${[
        for (final (_, input, _) in fields)
          cell(vector.inputValues[input] as LogicValue)
      ].join(',')}},');
    }
    cpp.write('''
};
int sc_main(int, char**) {
  sc_signal<${twoState ? 'bool' : 'sc_logic'}> clk, reset, invalid, v[3], g[3];
  sc_signal<${twoState ? 'sc_uint<2>' : 'sc_lv<2>'}> a[2], d[3][2];
  sc_signal<${twoState ? 'sc_uint<3>' : 'sc_lv<3>'}> c[3];
  Scheduler dut("dut");
  dut.clk(clk); dut.reset(reset); dut.invalidInputs(invalid);
  dut.available_0(a[0]); dut.available_1(a[1]);
''');
    for (var i = 0; i < 3; i++) {
      cpp.writeln('  dut.request_${i}_valid(v[$i]); '
          'dut.request_${i}_conflicts(c[$i]); dut.request_${i}_grant(g[$i]);');
      for (var r = 0; r < 2; r++) {
        cpp.writeln('  dut.request_${i}_demand_$r(d[$i][$r]);');
      }
    }
    cpp.writeln('  for (unsigned index = 0; '
        'index < sizeof(vectors) / sizeof(vectors[0]); index++) {');
    for (final (column, (signal, _, width)) in fields.indexed) {
      final value = 'vectors[index][$column]';
      final driven = twoState
          ? value
          : width == 1
              ? 'sc_logic($value[0])'
              : 'bits<$width>($value)';
      cpp.writeln('    $signal = $driven;');
    }
    final outputs = twoState
        ? 'invalid.read() << g[0].read() << g[1].read() << g[2].read()'
        : 'invalid.read().to_char() << g[0].read().to_char()'
            ' << g[1].read().to_char() << g[2].read().to_char()';
    cpp
      ..writeln('    sc_start(1,SC_NS);')
      ..writeln('    std::cout << "M " << index << " " << $outputs << "\\n";')
      ..writeln('  }')
      ..writeln('  return 0;\n}');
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
    expect(compile.exitCode, 0, reason: '${compile.stdout}\n${compile.stderr}');
    final run = await Process.run('${dir.path}/test', []);
    expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
    final actual = (run.stdout as String)
        .split('\n')
        .where((line) => line.startsWith('M '))
        .toList();
    expect(actual, [
      for (final (index, vector) in vectors.indexed)
        'M $index ${[
          vector.expectedOutputValues['invalid'] as LogicValue,
          for (var i = 0; i < 3; i++)
            vector.expectedOutputValues['g$i'] as LogicValue
        ].map(_bit).join()}'
    ]);
  } finally {
    await dir.delete(recursive: true);
  }
}

void main() {
  tearDown(Simulator.reset);

  test('matches greedy arbitration for resources and asymmetric conflicts',
      () async {
    final dut = _Harness();
    final random = Random(629);
    final vectors = <Vector>[];
    for (var iteration = 0; iteration < 300; iteration++) {
      final valid = List.generate(3, (_) => random.nextInt(2));
      final available = [random.nextInt(4), random.nextInt(4)];
      final demand =
          List.generate(3, (_) => [random.nextInt(4), random.nextInt(4)]);
      final conflicts = List.generate(3, (_) => random.nextInt(8));
      final reset = random.nextInt(9) == 0 ? 1 : 0;
      final invalid = available[0] > 2 ||
          List.generate(3, (i) => i)
              .any((i) => valid[i] == 1 && demand[i][0] > 2);
      final remaining = List<int>.of(available);
      final grants = [0, 0, 0];
      for (var i = 0; i < 3; i++) {
        final conflict = List.generate(i, (j) => j).any((j) =>
            grants[j] == 1 &&
            (((conflicts[i] >> j) & 1) == 1 || ((conflicts[j] >> i) & 1) == 1));
        if (reset == 0 &&
            !invalid &&
            valid[i] == 1 &&
            !conflict &&
            demand[i][0] <= remaining[0] &&
            demand[i][1] <= remaining[1]) {
          grants[i] = 1;
          remaining[0] -= demand[i][0];
          remaining[1] -= demand[i][1];
        }
      }
      vectors.add(Vector({
        'clk': iteration % 2,
        'reset': reset,
        for (var r = 0; r < 2; r++) 'a$r': available[r],
        for (var i = 0; i < 3; i++) 'v$i': valid[i],
        for (var i = 0; i < 3; i++) 'c$i': conflicts[i],
        for (var i = 0; i < 3; i++)
          for (var r = 0; r < 2; r++) 'd${i}_$r': demand[i][r],
      }, {
        'invalid': invalid ? 1 : 0,
        for (var i = 0; i < 3; i++) 'g$i': grants[i],
      }));
    }
    await dut.build();
    await SimCompare.checkFunctionalVector(dut, vectors);
    checkIverilogVector(dut, vectors);
    checkSystemCVector(dut, vectors);
  });

  test('unknown demand propagates instead of producing a definite grant',
      () async {
    final dut = _Harness();
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 0,
        'a0': 2,
        'a1': 3,
        'v0': 1,
        'v1': 0,
        'v2': 0,
        'd0_0': LogicValue.ofString('x1'),
        'd0_1': 0,
        'd1_0': 0,
        'd1_1': 0,
        'd2_0': 0,
        'd2_1': 0,
        'c0': 0,
        'c1': 0,
        'c2': 0,
      }, {
        'invalid': LogicValue.x,
        'g0': LogicValue.x,
        'g1': 0,
        'g2': 0
      }),
      Vector({'reset': 1}, {'g0': 0, 'g1': 0, 'g2': 0}),
    ];
    await dut.build();
    await SimCompare.checkFunctionalVector(dut, vectors);
    checkIverilogVector(dut, vectors);
  });

  test('behavioral Dart and SystemC match Verilog for four-state arbitration',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final rtl = _Harness();
    final behavioral = _Harness(behavioral: true);
    await rtl.build();
    await behavioral.build();
    final random = Random(83952);
    LogicValue randomValue(int width, {required bool fourState}) =>
        LogicValue.of([
          for (var i = 0; i < width; i++)
            [
              LogicValue.zero,
              LogicValue.one,
              if (fourState) ...[LogicValue.x, LogicValue.z]
            ][random.nextInt(fourState ? 4 : 2)]
        ]);
    final vectors = <Vector>[];
    for (var iteration = 0; iteration < 600; iteration++) {
      final fourState = iteration >= 400;
      final inputs = <String, LogicValue>{
        'clk': randomValue(1, fourState: false),
        'reset': randomValue(1, fourState: fourState),
        for (var r = 0; r < 2; r++) 'a$r': randomValue(2, fourState: fourState),
        for (var i = 0; i < 3; i++) 'v$i': randomValue(1, fourState: fourState),
        for (var i = 0; i < 3; i++) 'c$i': randomValue(3, fourState: fourState),
        for (var i = 0; i < 3; i++)
          for (var r = 0; r < 2; r++)
            'd${i}_$r': randomValue(2, fourState: fourState),
      };
      if (iteration >= 200 && iteration < 400) {
        final names = inputs.keys.where((name) => name != 'clk').toList();
        final name = names[random.nextInt(names.length)];
        final value = inputs[name]!;
        final bits = [for (var bit = 0; bit < value.width; bit++) value[bit]];
        bits[random.nextInt(bits.length)] =
            random.nextBool() ? LogicValue.x : LogicValue.z;
        inputs[name] = LogicValue.of(bits);
      }
      final time = 2 + iteration * 4;
      Simulator.registerAction(time, () {
        for (final input in inputs.entries) {
          rtl.input(input.key).put(input.value);
          behavioral.input(input.key).put(input.value);
        }
      });
      Simulator.registerAction(time + 1, () {
        final outputs = <String, LogicValue>{
          for (final name in ['invalid', 'g0', 'g1', 'g2'])
            name: rtl.output(name).value
        };
        for (final output in outputs.entries) {
          expect(behavioral.output(output.key).value, output.value,
              reason: 'vector $iteration: $inputs, output ${output.key}');
        }
        vectors.add(Vector(inputs, outputs));
      });
    }
    await Simulator.run();
    expect(vectors.length, 600);
    checkIverilogVector(rtl, vectors);
    await _checkBehavioralVerilog(behavioral.scheduler!, vectors);
    await _checkBehavioralSystemC(vectors, SystemCModelPortType.fourState);
    await _checkBehavioralSystemC(
        vectors.take(200).toList(), SystemCModelPortType.twoState);
  });

  test('behavioral schedulers support scalar and wide conflict ports',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final dir = await Directory.systemTemp.createTemp('scheduler_geometry_');
    try {
      for (final requestCount in [1, 65]) {
        final description = CacheSchedulerModelDescription(
            requestCount: requestCount, capacities: [1]);
        for (final portType in SystemCModelPortType.values) {
          final twoState = portType == SystemCModelPortType.twoState;
          final header = description.generateSystemC(
              className: 'Scheduler',
              options: SystemCModelOptions(portType: portType));
          await File('${dir.path}/model.h').writeAsString(header);
          final one = twoState ? 'true' : 'SC_LOGIC_1';
          final zero = twoState ? 'false' : 'SC_LOGIC_0';
          String type(int width) => twoState
              ? width == 1
                  ? 'bool'
                  : width <= 64
                      ? 'sc_uint<$width>'
                      : 'sc_biguint<$width>'
              : width == 1
                  ? 'sc_logic'
                  : 'sc_lv<$width>';
          final cpp = StringBuffer('''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  Scheduler dut("dut");
''');
          for (final port in [
            ...description.inputPorts.entries,
            ...description.outputPorts.entries
          ]) {
            cpp
              ..writeln('  sc_signal<${type(port.value)}> s_${port.key};')
              ..writeln('  dut.${port.key}(s_${port.key});');
          }
          for (final port in description.inputPorts.entries) {
            final initial = port.value == 1 ? zero : '0';
            cpp.writeln('  s_${port.key}=$initial;');
          }
          cpp
            ..writeln('  s_request_0_valid=$one;')
            ..writeln('  sc_start(1,SC_NS);')
            ..writeln('  if (s_request_0_grant.read()!=$one) return 1;');
          if (requestCount > 1) {
            final last = requestCount - 1;
            cpp
              ..writeln('  s_request_${last}_valid=$one;')
              ..writeln('  sc_start(1,SC_NS);')
              ..writeln('  if (s_request_${last}_grant.read()!=$one) return 2;')
              ..writeln('  auto conflicts=s_request_0_conflicts.read();')
              ..writeln('  conflicts[$last]=$one;')
              ..writeln('  s_request_0_conflicts=conflicts;')
              ..writeln('  sc_start(1,SC_NS);')
              ..writeln('  if (s_request_0_grant.read()!=$one || '
                  's_request_${last}_grant.read()!=$zero) return 3;');
          }
          cpp
            ..writeln('  return 0;')
            ..writeln('}');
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
              reason: '$requestCount $portType:\n${compile.stderr}');
          final run = await Process.run('${dir.path}/test', []);
          expect(run.exitCode, 0,
              reason: '$requestCount $portType (check ${run.exitCode}):'
                  '\n${run.stdout}\n${run.stderr}');
        }
        await File('${dir.path}/model.sv').writeAsString(
            description.generateModelSystemVerilog(moduleName: 'Scheduler'));
        final sv = StringBuffer('module test;\n');
        for (final port in description.inputPorts.entries) {
          sv.writeln('reg [${port.value - 1}:0] ${port.key};');
        }
        for (final port in description.outputPorts.entries) {
          sv.writeln('wire [${port.value - 1}:0] ${port.key};');
        }
        sv
          ..writeln('Scheduler dut(')
          ..writeln([
            ...description.inputPorts.keys,
            ...description.outputPorts.keys
          ].map((name) => '.$name($name)').join(','))
          ..writeln('); initial begin');
        for (final name in description.inputPorts.keys) {
          sv.writeln("$name='0;");
        }
        sv.writeln(r'''
          request_0_valid=1; #1;
          if(request_0_grant !== 1'b1) $fatal(1,"Invalid grant");
          $finish;
        end endmodule
''');
        await File('${dir.path}/test.sv').writeAsString(sv.toString());
        if (!canRunIcarus()) {
          return;
        }
        final compile = await Process.run(
            'iverilog', ['-g2012', '-o', 'verilog', 'model.sv', 'test.sv'],
            workingDirectory: dir.path);
        expect(compile.exitCode, 0, reason: '$requestCount: ${compile.stderr}');
        final run =
            await Process.run('vvp', ['verilog'], workingDirectory: dir.path);
        expect(run.exitCode, 0,
            reason: '$requestCount: ${run.stdout}\n${run.stderr}');
      }
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
