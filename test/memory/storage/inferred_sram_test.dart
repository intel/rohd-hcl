// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// inferred_sram_test.dart
// Inferred SRAM behavioral and Verilog tests.
//
// 2026 November 7
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

import '../../environment/systemc_test_utils.dart';
import '../../environment/verilator_test_utils.dart';

LogicValue _alternateCodecValue(LogicValue value) => value;
const _alternateCodec = LogicValueCodec<LogicValue>(
    decode: _alternateCodecValue, encode: _alternateCodecValue);

class _Harness extends Module {
  late final InferredSram<Logic> sram;

  _Harness() {
    final write = DataPortInterface<Logic>(8, 2);
    final read = DataPortInterface<Logic>(8, 2);
    write.en <= addInput('we', Logic());
    write.addr <= addInput('wa', Logic(width: 2), width: 2);
    write.data <= addInput('wd', Logic(width: 8), width: 8);
    read.en <= addInput('re', Logic());
    read.addr <= addInput('ra', Logic(width: 2), width: 2);
    sram = InferredSram<Logic>(
        addInput('clk', Logic()), addInput('reset', Logic()), [write], [read],
        entryCount: 3);
    addOutput('out', width: 8) <= read.data;
  }
}

class _NestedPayload extends LogicStructure {
  _NestedPayload({super.name})
      : super([
          Logic(name: 'tag', width: 2),
          TypedLogicArray<Logic, LogicValue>(
              [2], ({name}) => Logic(width: 3, name: name),
              name: 'items', numUnpackedDimensions: 1),
        ]);

  @override
  _NestedPayload clone({String? name}) =>
      _NestedPayload(name: name ?? this.name);
}

class _UnpackedHarness<T extends Logic> extends Module {
  late final InferredSram<T> sram;

  _UnpackedHarness(T schema) {
    final write = DataPortInterface.typed(schema, 2);
    final read = DataPortInterface.typed(schema, 2);
    write.en <= addInput('we', Logic());
    write.addr <= addInput('wa', Logic(width: 2), width: 2);
    write.data <= addInput('wd', Logic(width: 8), width: 8);
    read.en <= addInput('re', Logic());
    read.addr <= addInput('ra', Logic(width: 2), width: 2);
    sram = InferredSram<T>(
        addInput('clk', Logic()), addInput('reset', Logic()), [write], [read],
        entryCount: 3);
    addOutput('out', width: 8) <= read.data;
  }
}

class _MaskedHarness<T extends Logic> extends Module {
  late final InferredSram<T> sram;

  _MaskedHarness(T schema, int segmentWidth) {
    final write =
        MaskedDataPortInterface<T>.typed(schema, 2, segmentWidth: segmentWidth);
    final read = DataPortInterface<T>.typed(schema, 2);
    write.en <= addInput('we', Logic());
    write.addr <= addInput('wa', Logic(width: 2), width: 2);
    write.data <=
        addInput('wd', Logic(width: schema.width), width: schema.width);
    write.mask <=
        addInput('wm', Logic(width: write.mask.width), width: write.mask.width);
    read.en <= addInput('re', Logic());
    read.addr <= addInput('ra', Logic(width: 2), width: 2);
    final factory = inferredSramArray<T>();
    sram = factory(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      writePorts: [write],
      readPorts: [read],
      entryCount: 3,
      readLatency: 1,
      maxConcurrentReads: 1,
      maxConcurrentWrites: 1,
      maxConcurrentAccesses: 1,
      name: 'memory',
    ) as InferredSram<T>;
    addOutput('out', width: schema.width) <= read.data;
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

String _bits(LogicValue value) =>
    [for (var bit = value.width - 1; bit >= 0; bit--) _bit(value[bit])].join();

Future<void> _checkBehavioralVerilog(
    InferredSram<Logic> sram, List<Vector> vectors,
    {int width = 8, int? maskWidth}) async {
  final dir = await Directory.systemTemp.createTemp('inferred_sram_verilog_');
  try {
    await File('${dir.path}/sram.sv')
        .writeAsString(generateModelSystemVerilog(sram, 'Sram')!);
    final bench = StringBuffer('''
module test;
  reg clk, reset, we, re;
  reg [1:0] wa, ra;
  reg [${width - 1}:0] wd;
  ${maskWidth == null ? '' : 'reg [${maskWidth - 1}:0] wm;'}
  wire [${width - 1}:0] out;
  Sram dut(.clk(clk), .reset(reset), .wr_en_0(we), .wr_addr_0(wa),
      .wr_data_0(wd), ${maskWidth == null ? '' : '.wr_mask_0(wm),'}
      .rd_en_0(re), .rd_addr_0(ra), .rd_data_0(out));
  initial begin
''');
    final expected = <String>[];
    final widths = {
      'clk': 1,
      'reset': 1,
      'we': 1,
      're': 1,
      'wa': 2,
      'ra': 2,
      'wd': width,
      if (maskWidth != null) 'wm': maskWidth
    };
    for (final (step, vector) in vectors.indexed) {
      for (final entry in vector.inputValues.entries) {
        final value = LogicValue.of(entry.value,
            width: widths[entry.key] ??
                (throw StateError('Unknown SRAM input ${entry.key}')));
        bench.writeln("    ${entry.key}=${value.width}'b${_bits(value)};");
      }
      bench.writeln('    #1;');
      if (vector.expectedOutputValues.containsKey('out')) {
        bench.writeln('    \$display("V $step %b", out);');
        final value =
            LogicValue.of(vector.expectedOutputValues['out'], width: width);
        expected.add('V $step ${_bits(value)}');
      }
    }
    bench.writeln('    \$finish;\n  end\nendmodule');
    await File('${dir.path}/test.sv').writeAsString(bench.toString());
    if (!SimCompare.canRunIcarus()) {
      return;
    }
    final compile = await Process.run(
        'iverilog', ['-g2012', '-o', 'test', 'sram.sv', 'test.sv'],
        workingDirectory: dir.path);
    expect(compile.exitCode, 0, reason: '${compile.stdout}\n${compile.stderr}');
    final run = await Process.run('vvp', ['test'], workingDirectory: dir.path);
    expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
    final actual = (run.stdout as String)
        .split('\n')
        .where((line) => line.startsWith('V '))
        .map((line) => line.toUpperCase())
        .toList();
    expect(actual, expected);
  } finally {
    await dir.delete(recursive: true);
  }
}

Future<void> _checkSystemC(List<Vector> vectors,
    {required SystemCModelPortType portType,
    int width = 8,
    int? maskSegmentWidth}) async {
  final twoState = portType == SystemCModelPortType.twoState;
  final dir = await Directory.systemTemp.createTemp('inferred_sram_miter_');
  try {
    final model = InferredSramDescription(
            addrWidth: 2,
            dataWidth: width,
            entryCount: 3,
            maskSegmentWidth: maskSegmentWidth)
        .generateSystemC(
            className: 'Sram',
            options: SystemCModelOptions(
                portType: portType,
                unknownOutputs: SystemCUnknownOutputPolicy.zeroUntilReset));
    await File('${dir.path}/model.h').writeAsString(model);
    final maskWidth =
        maskSegmentWidth == null ? null : width ~/ maskSegmentWidth;
    final maskType = maskWidth == 1
        ? (twoState ? 'bool' : 'sc_logic')
        : (twoState ? 'sc_uint<$maskWidth>' : 'sc_lv<$maskWidth>');
    final dataType = width == 1
        ? (twoState ? 'bool' : 'sc_logic')
        : (twoState ? 'sc_uint<$width>' : 'sc_lv<$width>');
    final cpp = StringBuffer('''
#include "model.h"
#include <iostream>
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<${twoState ? 'bool' : 'sc_logic'}> clk, reset, we, re;
  sc_signal<${twoState ? 'sc_uint<2>' : 'sc_lv<2>'}> wa, ra;
  sc_signal<$dataType> wd, out;
  ${maskWidth == null ? '' : 'sc_signal<$maskType> wm;'}
  Sram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.wr_en_0(we); dut.wr_addr_0(wa);
  dut.wr_data_0(wd); dut.rd_en_0(re); dut.rd_addr_0(ra); dut.rd_data_0(out);
  ${maskSegmentWidth == null ? '' : 'dut.wr_mask_0(wm);'}
  Sram::image saved;
''');
    final expected = <String>[];
    final widths = {
      'clk': 1,
      'reset': 1,
      'we': 1,
      're': 1,
      'wa': 2,
      'ra': 2,
      'wd': width,
      if (maskSegmentWidth != null) 'wm': width ~/ maskSegmentWidth
    };
    void drive(Vector vector) {
      for (final input in vector.inputValues.entries) {
        final value = LogicValue.of(input.value,
            width: widths[input.key] ??
                (throw StateError('Unknown SRAM input ${input.key}')));
        if (twoState) {
          cpp.writeln('  ${input.key}=${value.toInt()};');
        } else if (value.width == 1) {
          cpp.writeln('  ${input.key}=SC_LOGIC_${_bit(value)};');
        } else {
          cpp.writeln('  { sc_lv<${value.width}> v;');
          for (var bit = 0; bit < value.width; bit++) {
            cpp.writeln('    v[$bit]=SC_LOGIC_${_bit(value[bit])};');
          }
          cpp.writeln('    ${input.key}=v; }');
        }
      }
      cpp.writeln('  sc_start(1,SC_NS);');
    }

    void capture(String label, Vector vector) {
      final output = twoState
          ? 'sc_lv<$width>(out.read()).to_string()'
          : width == 1
              ? 'std::string(1,out.read().to_char())'
              : 'out.read().to_string()';
      cpp.writeln('  std::cout << "M $label " << $output << ' r'"\n";');
      final value = _bits(
          LogicValue.of(vector.expectedOutputValues['out'], width: width));
      expected.add('M $label $value');
    }

    for (final (step, vector) in vectors.indexed) {
      drive(vector);
      if (step == 20) {
        cpp.writeln('  saved=dut.snapshot();');
      }
      if (!(twoState && step == 0) &&
          vector.expectedOutputValues.containsKey('out')) {
        capture('$step', vector);
      }
    }
    if (vectors.length > 20) {
      cpp.writeln('  dut.restore(saved);');
      drive(vectors[20]);
      capture('restore', vectors[20]);
      for (var step = 21; step <= 40 && step < vectors.length; step++) {
        drive(vectors[step]);
        capture('replay$step', vectors[step]);
      }
    }
    cpp.writeln('  return 0;\n}');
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
        reason: '$portType\n${compile.stdout}\n${compile.stderr}');
    final run = await Process.run('${dir.path}/test', []);
    expect(run.exitCode, 0, reason: '$portType\n${run.stdout}\n${run.stderr}');
    final actual = (run.stdout as String)
        .split('\n')
        .where((line) => line.startsWith('M '))
        .toList();
    expect(actual, expected, reason: '$portType SRAM trace mismatch');
  } finally {
    await dir.delete(recursive: true);
  }
}

void main() {
  tearDown(Simulator.reset);

  test('masked SRAM preserves byte lanes across simulation backends', () async {
    final dut = _MaskedHarness(Logic(width: 16), 8);
    await dut.build();
    expect(dut.sram.description.inputPorts['wr_mask_0'], 2);
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'we': 0,
        'wa': 1,
        'wd': 0,
        'wm': 0,
        're': 0,
        'ra': 1
      }, {}),
      Vector({'clk': 1}, {'out': 0}),
      Vector({'clk': 0, 'reset': 0, 'we': 1, 'wd': 0xabcd, 'wm': 3}, {}),
      Vector({'clk': 1}, {'out': 0}),
      Vector({'clk': 0, 'wd': 0x1234, 'wm': 1, 're': 1}, {}),
      Vector({'clk': 1}, {'out': 0}),
      Vector({'clk': 0, 'we': 0, 're': 1}, {}),
      Vector({'clk': 1}, {'out': 0xab34}),
      Vector({'clk': 0, 'we': 1, 're': 0, 'wd': 0xffff, 'wm': 0}, {}),
      Vector({'clk': 1}, {'out': 0xab34}),
      Vector({'clk': 0, 'we': 0, 're': 1}, {}),
      Vector({'clk': 1}, {'out': 0xab34}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
    await _checkBehavioralVerilog(dut.sram, vectors, width: 16, maskWidth: 2);
    for (final type in SystemCModelPortType.values) {
      await _checkSystemC(vectors,
          portType: type, width: 16, maskSegmentWidth: 8);
    }
  });

  test('masked unpacked SRAM retains disabled and unknown segments', () async {
    final dut = _MaskedHarness(_NestedPayload(), 4);
    await dut.build();
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'we': 0,
        'wa': 1,
        'wd': 0,
        'wm': 0,
        're': 0,
        'ra': 1
      }, {}),
      Vector({'clk': 1}, {'out': 0}),
      Vector({'clk': 0, 'reset': 0, 'we': 1, 'wd': 0xab, 'wm': 3}, {}),
      Vector({'clk': 1}, {'out': 0}),
      Vector({'clk': 0, 'wd': 0x3c, 'wm': LogicValue.ofString('x1')}, {}),
      Vector({'clk': 1}, {'out': 0}),
      Vector({'clk': 0, 'we': 0, 're': 1}, {}),
      Vector({'clk': 1}, {'out': 0xac}),
      Vector({
        'clk': 0,
        'we': 1,
        're': 0,
        'wd': LogicValue.ofString('10zz0011'),
        'wm': LogicValue.ofString('1z'),
      }, {}),
      Vector({'clk': 1}, {'out': 0xac}),
      Vector({'clk': 0, 'we': 0, 're': 1}, {}),
      Vector({'clk': 1}, {'out': LogicValue.ofString('10xx1100')}),
      Vector({'clk': 0, 'we': 1, 're': 0, 'wa': 0, 'wd': 0xff, 'wm': 0}, {}),
      Vector({'clk': 1}, {'out': LogicValue.ofString('10xx1100')}),
      Vector({'clk': 0, 'wa': 2, 'wd': 0x5a, 'wm': 2}, {}),
      Vector({'clk': 1}, {'out': LogicValue.ofString('10xx1100')}),
      Vector({'clk': 0, 'we': 0, 're': 1, 'ra': 2}, {}),
      Vector({'clk': 1}, {'out': LogicValue.ofString('0101xxxx')}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    expect(dut.sram.peek(0), isNull);
    SimCompare.checkIverilogVector(dut, vectors);
    await _checkBehavioralVerilog(dut.sram, vectors, maskWidth: 2);
    await _checkSystemC(vectors,
        portType: SystemCModelPortType.fourState, maskSegmentWidth: 4);
  });

  test('single-bit byte mask works on both SystemC boundaries', () async {
    final dut = _MaskedHarness(Logic(width: 8), 8);
    await dut.build();
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'we': 0,
        'wa': 1,
        'wd': 0,
        'wm': 0,
        're': 0,
        'ra': 1
      }, {}),
      Vector({'clk': 1}, {'out': 0}),
      Vector({'clk': 0, 'reset': 0, 'we': 1, 'wd': 0xa5, 'wm': 1}, {}),
      Vector({'clk': 1}, {'out': 0}),
      Vector({'clk': 0, 'we': 0, 're': 1}, {}),
      Vector({'clk': 1}, {'out': 0xa5}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
    await _checkBehavioralVerilog(dut.sram, vectors, maskWidth: 1);
    for (final type in SystemCModelPortType.values) {
      await _checkSystemC(vectors, portType: type, maskSegmentWidth: 8);
    }
  });

  test('scalar masked SRAM works on both SystemC boundaries', () async {
    final dut = _MaskedHarness(Logic(), 1);
    await dut.build();
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'we': 0,
        'wa': 1,
        'wd': 0,
        'wm': 0,
        're': 0,
        'ra': 1
      }, {}),
      Vector({'clk': 1}, {'out': 0}),
      Vector({'clk': 0, 'reset': 0, 'we': 1, 'wd': 1, 'wm': 1}, {}),
      Vector({'clk': 1}, {'out': 0}),
      Vector({'clk': 0, 'we': 0, 're': 1}, {}),
      Vector({'clk': 1}, {'out': 1}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
    await _checkBehavioralVerilog(dut.sram, vectors, width: 1, maskWidth: 1);
    for (final type in SystemCModelPortType.values) {
      await _checkSystemC(vectors,
          portType: type, width: 1, maskSegmentWidth: 1);
    }
  });

  test('masked unpacked SRAM works in a SystemC hierarchy', () async {
    final dut = _MaskedHarness(_NestedPayload(), 4);
    await dut.build();
    final hierarchy = generateModelSystemCHierarchy(
      dut,
      select: (module) => module is InferredSram,
      unknownOutputs: SystemCUnknownOutputPolicy.zeroUntilReset,
    );
    if (!canRunSystemC()) {
      return;
    }
    final directory = await Directory.systemTemp.createTemp('masked_sram_sc_');
    try {
      final source = File('${directory.path}/test.cpp')..writeAsStringSync('''
${hierarchy.source}
int sc_main(int, char**) {
  sc_signal<bool> clk, reset, we, re;
  sc_signal<sc_uint<2>> wa, ra, wm;
  sc_signal<sc_uint<8>> wd, out;
  ${hierarchy.topClassName} dut("dut");
  dut.clk(clk); dut.reset(reset); dut.we(we); dut.re(re);
  dut.wa(wa); dut.ra(ra); dut.wd(wd); dut.wm(wm); dut.out(out);
  clk=0; reset=1; we=0; re=0; wa=1; ra=1; wm=3; wd=0xab;
  sc_start(1, SC_NS);
  clk=1; sc_start(1, SC_NS);
  clk=0; reset=0; we=1; sc_start(1, SC_NS);
  clk=1; sc_start(1, SC_NS);
  clk=0; wd=0x34; wm=1; sc_start(1, SC_NS);
  clk=1; sc_start(1, SC_NS);
  clk=0; we=0; re=1; sc_start(1, SC_NS);
  clk=1; sc_start(1, SC_NS);
  return out.read() == 0xa4 ? 0 : 1;
}
''');
      final compile = await Process.run('g++', [
        '-std=c++17',
        ...systemCHeaderArguments,
        source.path,
        '-lsystemc',
        '-o',
        '${directory.path}/test',
      ]);
      expect(compile.exitCode, 0,
          reason: '${compile.stdout}\n${compile.stderr}');
      final run = await Process.run('${directory.path}/test', []);
      expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
    } finally {
      await directory.delete(recursive: true);
    }
  });

  for (final (label, schema) in <(String, Logic)>[
    (
      'array',
      TypedLogicArray<Logic, LogicValue>(
          [2], ({name}) => Logic(width: 4, name: name),
          numUnpackedDimensions: 1)
    ),
    ('nested array', _NestedPayload()),
  ]) {
    test('$label SRAM payload matches generated Verilog', () async {
      final dut = _UnpackedHarness(schema);
      expect(dut.sram.input('wr_data_0').runtimeType, schema.runtimeType);
      final vectors = [
        Vector({
          'clk': 0,
          'reset': 1,
          'we': 0,
          'wa': 1,
          'wd': 0xab,
          're': 0,
          'ra': 1
        }, {}),
        Vector({'clk': 1}, {'out': 0}),
        Vector({'clk': 0, 'reset': 0, 'we': 1}, {}),
        Vector({'clk': 1}, {'out': 0}),
        Vector({'clk': 0, 'we': 0, 're': 1}, {}),
        Vector({'clk': 1}, {'out': 0xab}),
        Vector({
          'clk': 0,
          're': 0,
          'we': 1,
          'wa': 2,
          'wd': LogicValue.ofString('10zz0011')
        }, {}),
        Vector({'clk': 1}, {}),
        Vector({'clk': 0, 're': 1, 'we': 0, 'ra': 2}, {}),
        Vector({'clk': 1}, {'out': LogicValue.ofString('10xx0011')}),
      ];
      await dut.build();
      await SimCompare.checkFunctionalVector(dut, vectors);
      SimCompare.checkIverilogVector(dut, vectors);
      checkVerilatorVector(dut, vectors.take(6).toList());
    });
  }

  test('unpacked SRAM restores stored data and the registered output',
      () async {
    final dut = _UnpackedHarness(TypedLogicArray<Logic, LogicValue>(
        [2], ({name}) => Logic(width: 4, name: name),
        numUnpackedDimensions: 1));
    await dut.build();
    late InferredSramImage image;
    Simulator.registerAction(1, () {
      dut.sram.poke(1, LogicValue.ofInt(0xa5, 8));
      dut.input('clk').put(0);
      dut.input('reset').put(0);
      dut.input('we').put(0);
      dut.input('re').put(1);
      dut.input('ra').put(1);
      dut.input('wa').put(0);
      dut.input('wd').put(0);
    });
    Simulator.registerAction(2, () => dut.input('clk').put(1));
    Simulator.registerAction(3, () {
      expect(dut.output('out').value.toInt(), 0xa5);
      image = dut.sram.snapshot();
      dut.sram.poke(1, LogicValue.ofInt(0x33, 8));
      dut.input('clk').put(0);
    });
    Simulator.registerAction(4, () => dut.input('clk').put(1));
    Simulator.registerAction(5, () {
      expect(dut.output('out').value.toInt(), 0x33);
      dut.sram.restore(image);
      expect(dut.sram.peek(1)!.toInt(), 0xa5);
      expect(dut.output('out').value.toInt(), 0xa5);
    });
    await Simulator.run();
  });

  test('unpacked SRAM supports behavioral SystemC hierarchy', () async {
    final dut = _UnpackedHarness(TypedLogicArray<Logic, LogicValue>(
        [2], ({name}) => Logic(width: 4, name: name),
        numUnpackedDimensions: 1));
    await dut.build();
    final hierarchy = generateModelSystemCHierarchy(
      dut,
      select: (module) => module is InferredSram,
      unknownOutputs: SystemCUnknownOutputPolicy.zeroUntilReset,
    );
    final dir = await Directory.systemTemp.createTemp('typed_sram_systemc_');
    try {
      await File('${dir.path}/test.cpp').writeAsString('''
${hierarchy.source}
int sc_main(int, char**) {
  sc_signal<bool> clk, reset, we, re;
  sc_signal<sc_uint<2>> wa, ra;
  sc_signal<sc_uint<8>> wd, out;
  ${hierarchy.topClassName} dut("dut");
  dut.clk(clk); dut.reset(reset); dut.we(we); dut.re(re);
  dut.wa(wa); dut.ra(ra); dut.wd(wd); dut.out(out);
  clk=0; reset=1; we=0; re=0; wa=1; ra=1; wd=0xab;
  sc_start(1, SC_NS);
  clk=1; sc_start(1, SC_NS);
  if (out.read() != 0) return 1;
  clk=0; reset=0; we=1; sc_start(1, SC_NS);
  clk=1; sc_start(1, SC_NS);
  clk=0; we=0; re=1; sc_start(1, SC_NS);
  clk=1; sc_start(1, SC_NS);
  return out.read() == 0xab ? 0 : 2;
}
''');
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
          reason: '${compile.stdout}\n${compile.stderr}');
      final run = await Process.run('${dir.path}/test', []);
      expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('behavioral Verilog snapshots and restores SRAM execution state',
      () async {
    final dut = _Harness();
    final source = generateModelSystemVerilog(dut.sram, 'Sram')!;
    expect(generateModelSystemVerilog(Object(), 'Other'), isNull);
    expect(() => generateModelSystemVerilog(dut.sram, 'bad-name'),
        throwsArgumentError);
    expect(() => generateModelSystemVerilog(dut.sram, 'module'),
        throwsArgumentError);
    final dir = await Directory.systemTemp.createTemp('sram_verilog_state_');
    try {
      await File('${dir.path}/sram.sv').writeAsString(source);
      await File('${dir.path}/test.sv').writeAsString(r'''
module test;
  reg clk=0, reset=0, we=0, re=0;
  reg [1:0] wa=0, ra=0;
  reg [7:0] wd=0;
  wire [7:0] out;
  Sram dut(.clk(clk), .reset(reset), .wr_en_0(we), .wr_addr_0(wa),
      .wr_data_0(wd), .rd_en_0(re), .rd_addr_0(ra), .rd_data_0(out));
  task tick; begin #1 clk=1; #1 clk=0; #1; end endtask
  initial begin
    reset=1; tick(); reset=0;
    we=1; wa=1; wd=8'b10zz0011; tick();
    we=0; re=1; ra=1; tick();
    if (out !== 8'b10xx0011) $fatal(1, "bad original output");
    dut.save_state("state.txt");
    re=0; we=1; wd=8'h55; tick();
    we=0; re=1; tick();
    if (out !== 8'h55) $fatal(1, "write failed");
    re=0; dut.load_state("state.txt"); #1;
    if (out !== 8'b10xx0011) $fatal(1, "bad restored output");
    re=1; tick();
    if (out !== 8'b10xx0011) $fatal(1, "bad restored memory");
    if (dut.stored_count!=1 || dut.find_stored_word(2'd0)>=0 ||
        dut.find_stored_word(2'd1)<0 || dut.find_stored_word(2'd2)>=0)
      $fatal(1, "bad sparse state");
    $finish;
  end
endmodule
''');
      if (!SimCompare.canRunIcarus()) {
        return;
      }
      final compile = await Process.run(
          'iverilog', ['-g2012', '-o', 'test', 'sram.sv', 'test.sv'],
          workingDirectory: dir.path);
      expect(compile.exitCode, 0,
          reason: '${compile.stdout}\n${compile.stderr}');
      final run =
          await Process.run('vvp', ['test'], workingDirectory: dir.path);
      expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
      expect(await File('${dir.path}/state.txt').readAsString(),
          'RHCL_SRAM_V1 2 8 3 1\n10xx0011\n01 10xx0011\n');
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('deep behavioral SRAM allocates and restores only stored wide addresses',
      () async {
    final memory = InferredSram<Logic>(
      Logic(),
      Logic(),
      [DataPortInterface<Logic>(16, 80)],
      [DataPortInterface<Logic>(16, 80)],
      entryCount: 1 << 40,
    );
    final high = (BigInt.one << 39) + BigInt.from(17);
    memory
      ..pokeBigInt(high, LogicValue.ofInt(0x9abc, 16))
      ..poke(0, LogicValue.ofInt(0x1234, 16));
    final image = memory.portableSnapshot();
    final directory = await Directory.systemTemp.createTemp('sram_deep_');
    try {
      await File('${directory.path}/input.txt').writeAsString(image);
      await File('${directory.path}/sram.sv')
          .writeAsString(generateModelSystemVerilog(memory, 'Sram')!);
      await File('${directory.path}/test.sv').writeAsString('''
module test;
  reg clk=0, reset=0, we=0, re=0;
  reg [79:0] wa=0, ra=0;
  reg [15:0] wd=0;
  wire [15:0] out;
  Sram dut(.clk(clk), .reset(reset), .wr_en_0(we), .wr_addr_0(wa),
      .wr_data_0(wd), .rd_en_0(re), .rd_addr_0(ra), .rd_data_0(out));
  task tick; begin #1 clk=1; #1 clk=0; #1; end endtask
  initial begin
    #1;
    if(dut.stored_count!=0 || dut.stored_capacity!=0)
      \$fatal(1,"Unwritten SRAM allocated storage");
    dut.load_state("input.txt");
    if(dut.stored_count!=2 || dut.stored_capacity!=8 ||
        dut.loaded_stored_count!=0 || dut.loaded_stored_capacity!=0)
      \$fatal(1,"Restore allocation depends on memory depth");
    dut.save_state("output.txt");
    re=1; ra=80'd$high; tick();
    if(out !== 16'h9abc) \$fatal(1,"Wide address was truncated");
    reset=1; tick();
    if(out !== 16'h0 || dut.stored_count!=2 ||
        dut.stored_word(80'd$high) !== 16'h9abc)
      \$fatal(1,"Reset changed SRAM contents");
    reset=0; re=0; we=1; wa=80'd${high + BigInt.one}; wd=16'h5678; tick();
    if(dut.stored_count!=3 || dut.stored_capacity!=8)
      \$fatal(1,"Write allocation depends on memory depth");
    \$finish;
  end
endmodule
''');
      if (!SimCompare.canRunIcarus()) {
        return;
      }
      final compile = await Process.run('iverilog',
          ['-g2012', '-s', 'test', '-o', 'test', 'sram.sv', 'test.sv'],
          workingDirectory: directory.path);
      expect(compile.exitCode, 0,
          reason: '${compile.stdout}\n${compile.stderr}');
      final run =
          await Process.run('vvp', ['test'], workingDirectory: directory.path);
      expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
      expect(await File('${directory.path}/output.txt').readAsString(), image);
    } finally {
      await directory.delete(recursive: true);
    }
  });

  test('portable SRAM state moves between Dart, Verilog, and SystemC',
      timeout: const Timeout(Duration(minutes: 2)), () async {
    final dut = _Harness();
    await dut.build();
    dut.sram.poke(0, LogicValue.filled(8, LogicValue.x));
    dut.sram.poke(1, LogicValue.ofString('10xz0011'));
    Simulator.registerAction(1, () {
      dut.input('clk').put(0);
      dut.input('reset').put(0);
      dut.input('we').put(0);
      dut.input('re').put(1);
      dut.input('ra').put(1);
    });
    Simulator.registerAction(2, () => dut.input('clk').put(1));
    await Simulator.run();
    final saved = dut.sram.portableSnapshot();
    expect(saved, 'RHCL_SRAM_V1 2 8 3 2\n10xx0011\n00 xxxxxxxx\n01 10xx0011\n');
    final invalidImages = [
      'RHCL_SRAM_V1 2 8 3 1\n10xx0011\n01 10zz0011\n',
      'RHCL_SRAM_V1 2 8 3 2\n10xx0011\n01 00000000\n01 11111111\n',
      'RHCL_SRAM_V1 2 8 3 1\n10xx0011\n11 00000000\n',
      'RHCL_SRAM_V1 2 8 3 4294967296\n10xx0011\n',
      'RHCL_SRAM_V1 02 8 3 0\n10xx0011\n',
      'RHCL_SRAM_V1 2 8 3 1\n10xx0011\n01 0000000\n',
      '$saved extra',
    ];
    for (final invalid in invalidImages) {
      expect(() => dut.sram.restorePortableSnapshot(invalid),
          throwsFormatException);
      expect(dut.sram.portableSnapshot(), saved);
    }

    final dir = await Directory.systemTemp.createTemp('sram_portable_state_');
    try {
      await File('${dir.path}/dart.txt').writeAsString(saved);
      await File('${dir.path}/sram.sv')
          .writeAsString(generateModelSystemVerilog(dut.sram, 'Sram')!);
      await File('${dir.path}/test.sv').writeAsString(r'''
module test;
  reg clk=0, reset=0, we=0, re=0;
  reg [1:0] wa=0, ra=0;
  reg [7:0] wd=0;
  wire [7:0] out;
  Sram dut(.clk(clk), .reset(reset), .wr_en_0(we), .wr_addr_0(wa),
      .wr_data_0(wd), .rd_en_0(re), .rd_addr_0(ra), .rd_data_0(out));
  initial begin
    #1; dut.load_state("dart.txt"); #1;
    if(out !== 8'b10xx0011 || dut.find_stored_word(0) < 0 ||
       dut.stored_word(0) !== 8'bxxxxxxxx ||
       dut.find_stored_word(1) < 0 || dut.find_stored_word(2) >= 0)
      $fatal(1, "Dart to Verilog restore failed");
    we=1; wa=0; wd=8'h5a; #1 clk=1; #1 clk=0; #1;
    dut.save_state("verilog.txt");
    $finish;
  end
endmodule
''');
      if (!SimCompare.canRunIcarus()) {
        return;
      }
      final compileVerilog = await Process.run(
          'iverilog', ['-g2012', '-o', 'test', 'sram.sv', 'test.sv'],
          workingDirectory: dir.path);
      expect(compileVerilog.exitCode, 0,
          reason: '${compileVerilog.stdout}\n${compileVerilog.stderr}');
      final runVerilog =
          await Process.run('vvp', ['test'], workingDirectory: dir.path);
      expect(runVerilog.exitCode, 0,
          reason: '${runVerilog.stdout}\n${runVerilog.stderr}');
      await File('${dir.path}/reject.sv').writeAsString(r'''
module reject;
  reg clk=0, reset=0, we=0, re=0;
  reg [1:0] wa=0, ra=0;
  reg [7:0] wd=0;
  wire [7:0] out;
  Sram dut(.clk(clk), .reset(reset), .wr_en_0(we), .wr_addr_0(wa),
      .wr_data_0(wd), .rd_en_0(re), .rd_addr_0(ra), .rd_data_0(out));
  initial begin #1; dut.load_state("invalid.txt"); $finish; end
endmodule
''');
      final compileReject = await Process.run(
          'iverilog', ['-g2012', '-o', 'reject', 'sram.sv', 'reject.sv'],
          workingDirectory: dir.path);
      expect(compileReject.exitCode, 0, reason: '${compileReject.stderr}');
      for (final (index, invalid) in invalidImages.indexed) {
        await File('${dir.path}/invalid.txt').writeAsString(invalid);
        await File('${dir.path}/invalid_$index.txt').writeAsString(invalid);
        final reject =
            await Process.run('vvp', ['reject'], workingDirectory: dir.path);
        expect(reject.exitCode, isNot(0), reason: 'Accepted $invalid');
        expect(reject.stdout, contains('FATAL'), reason: invalid);
      }
      final verilogImage = await File('${dir.path}/verilog.txt').readAsString();
      dut.sram.restorePortableSnapshot(verilogImage);
      expect(dut.sram.peek(0), LogicValue.ofInt(0x5a, 8));
      expect(dut.sram.peek(1), LogicValue.ofString('10xx0011'));
      expect(dut.sram.peek(2), isNull);

      if (!canRunSystemC()) {
        return;
      }
      await File('${dir.path}/model.h')
          .writeAsString(dut.sram.generateSystemC(className: 'Sram'));
      await File('${dir.path}/test.cpp').writeAsString('''
#include "model.h"
#include <fstream>
#include <sstream>
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<sc_logic> clk, reset, we, re;
  sc_signal<sc_lv<2>> wa, ra;
  sc_signal<sc_lv<8>> wd, out;
  Sram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.wr_en_0(we); dut.wr_addr_0(wa);
  dut.wr_data_0(wd); dut.rd_en_0(re); dut.rd_addr_0(ra); dut.rd_data_0(out);
  clk=SC_LOGIC_0; reset=SC_LOGIC_0; we=SC_LOGIC_0; re=SC_LOGIC_0;
  wa=0; ra=0; wd=0; sc_start(1,SC_NS);
  std::ifstream file("verilog.txt");
  std::ostringstream input; input << file.rdbuf();
  if(!file && !file.eof()) return 1;
  dut.restore_portable_snapshot(input.str()); sc_start(1,SC_NS);
  if(out.read()!=sc_lv<8>("10XX0011") ||
     dut.peek(sc_lv<2>("00"))!=sc_lv<8>("01011010") ||
     dut.contains(sc_lv<2>("10"))) return 2;
  const std::string before=dut.portable_snapshot();
  for(int i=0;i<7;++i) {
    std::ifstream invalid("invalid_"+std::to_string(i)+".txt");
    std::ostringstream contents; contents << invalid.rdbuf();
    if(!invalid && !invalid.eof()) return 3;
    try { dut.restore_portable_snapshot(contents.str()); return 4; }
    catch(const std::invalid_argument&) {}
    if(dut.portable_snapshot()!=before) return 5;
  }
  dut.poke(sc_lv<2>("10"),sc_lv<8>("1100XZ01"));
  std::ofstream result("systemc.txt"); result << dut.portable_snapshot();
  return result ? 0 : 6;
}
''');
      final compileSystemC = await Process.run(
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
      expect(compileSystemC.exitCode, 0,
          reason: '${compileSystemC.stdout}\n${compileSystemC.stderr}');
      final runSystemC =
          await Process.run('./systemc_test', [], workingDirectory: dir.path);
      expect(runSystemC.exitCode, 0,
          reason: '${runSystemC.stdout}\n${runSystemC.stderr}');
      dut.sram.restorePortableSnapshot(
          await File('${dir.path}/systemc.txt').readAsString());
      expect(dut.sram.peek(0), LogicValue.ofInt(0x5a, 8));
      expect(dut.sram.peek(1), LogicValue.ofString('10xx0011'));
      expect(dut.sram.peek(2), LogicValue.ofString('1100xx01'));

      final knownOutputImage =
          verilogImage.replaceFirst('\n10xx0011\n', '\n01011010\n');
      await File('${dir.path}/two_state_input.txt')
          .writeAsString(knownOutputImage);
      final zeroUntilReset = dut.sram.generateSystemC(
          className: 'Sram',
          options: const SystemCModelOptions(
              portType: SystemCModelPortType.twoState,
              unknownOutputs: SystemCUnknownOutputPolicy.zeroUntilReset));
      expect(zeroUntilReset, isNot(contains('portable_snapshot()')));
      await File('${dir.path}/model.h').writeAsString(dut.sram.generateSystemC(
          className: 'Sram',
          options: const SystemCModelOptions(
              portType: SystemCModelPortType.twoState)));
      await File('${dir.path}/test.cpp').writeAsString('''
#include "model.h"
#include <fstream>
#include <sstream>
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<bool> clk, reset, we, re;
  sc_signal<sc_uint<2>> wa, ra;
  sc_signal<sc_uint<8>> wd, out;
  Sram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.wr_en_0(we); dut.wr_addr_0(wa);
  dut.wr_data_0(wd); dut.rd_en_0(re); dut.rd_addr_0(ra); dut.rd_data_0(out);
  std::ifstream file("two_state_input.txt");
  std::ostringstream input; input << file.rdbuf();
  if(!file && !file.eof()) return 1;
  dut.restore_portable_snapshot(input.str());
  sc_start(1,SC_NS);
  if(out.read()!=0x5a || dut.peek(sc_lv<2>("01"))!=sc_lv<8>("10XX0011"))
    return 2;
  auto before=dut.portable_snapshot();
  try { dut.restore_portable_snapshot(input.str()+" extra"); return 3; }
  catch(const std::invalid_argument&) {}
  if(dut.portable_snapshot()!=before) return 4;
  dut.poke(sc_lv<2>("10"),sc_lv<8>("10100101"));
  std::ofstream result("two_state_output.txt"); result << dut.portable_snapshot();
  if(!result) return 5;
  result.close();
  re=true; ra=1; sc_start(1,SC_NS);
  clk=true;
  try { sc_start(1,SC_NS); return 6; }
  catch(const sc_report&) {}
  return 0;
}
''');
      final compileTwoState = await Process.run(
          'g++',
          [
            '-std=c++17',
            ...systemCHeaderArguments,
            'test.cpp',
            '-lsystemc',
            '-o',
            'two_state'
          ],
          workingDirectory: dir.path);
      expect(compileTwoState.exitCode, 0,
          reason: '${compileTwoState.stdout}\n${compileTwoState.stderr}');
      final runTwoState =
          await Process.run('./two_state', [], workingDirectory: dir.path);
      expect(runTwoState.exitCode, 0,
          reason: '${runTwoState.stdout}\n${runTwoState.stderr}');
      dut.sram.restorePortableSnapshot(
          await File('${dir.path}/two_state_output.txt').readAsString());
      expect(dut.sram.peek(2), LogicValue.ofInt(0xa5, 8));
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('portable SRAM execution preserves reset policy across backends',
      timeout: const Timeout(Duration(minutes: 2)), () async {
    final dut = _Harness();
    for (final input in dut.inputs.values) {
      input.put(0);
    }
    await dut.build();
    await Simulator.tick();
    dut.sram.poke(1, LogicValue.ofString('10xx0011'));
    final initial = dut.sram.snapshot();
    final beforeReset = dut.sram.portableExecutionImage();
    expect(beforeReset, startsWith('RHCL_SRAM_EXEC_V1 0 0\n'));
    var futureEventRan = false;
    Simulator.registerAction(Simulator.time + 100, () => futureEventRan = true);
    final dir = await Directory.systemTemp.createTemp('sram_execution_');
    try {
      await File('${dir.path}/dart.txt').writeAsString(beforeReset);
      await File('${dir.path}/sram.sv')
          .writeAsString(generateModelSystemVerilog(dut.sram, 'Sram')!);
      await File('${dir.path}/test.sv').writeAsString(r'''
module test;
  reg clk=0, reset=0, we=0, re=0;
  reg [1:0] wa=0, ra=0;
  reg [7:0] wd=0;
  wire [7:0] out;
  Sram dut(.clk(clk), .reset(reset), .wr_en_0(we), .wr_addr_0(wa),
      .wr_data_0(wd), .rd_en_0(re), .rd_addr_0(ra), .rd_data_0(out));
  initial begin
    #1; dut.load_execution("dart.txt");
    if(dut.reset_seen !== 0 || dut.stored_word(1) !== 8'b10xx0011)
      $fatal(1,"Dart execution import failed");
    reset=1; #1; clk=1; #1;
    dut.save_execution("verilog_high.txt");
    clk=0; reset=0; #1; dut.load_execution("dart.txt");
    if(dut.reset_seen !== 0) $fatal(1,"Reset history not restored");
    dut.save_execution("verilog.txt");
    $finish;
  end
endmodule
''');
      if (!SimCompare.canRunIcarus()) {
        return;
      }
      final compile = await Process.run(
          'iverilog', ['-g2012', '-o', 'test', 'sram.sv', 'test.sv'],
          workingDirectory: dir.path);
      expect(compile.exitCode, 0,
          reason: '${compile.stdout}\n${compile.stderr}');
      final verilog =
          await Process.run('vvp', ['test'], workingDirectory: dir.path);
      expect(verilog.exitCode, 0,
          reason: '${verilog.stdout}\n${verilog.stderr}');
      await File('${dir.path}/reject.sv').writeAsString(r'''
module reject;
  reg clk=0, reset=0, we=0, re=0;
  reg [1:0] wa=0, ra=0;
  reg [7:0] wd=0;
  wire [7:0] out;
  Sram dut(.clk(clk), .reset(reset), .wr_en_0(we), .wr_addr_0(wa),
      .wr_data_0(wd), .rd_en_0(re), .rd_addr_0(ra), .rd_data_0(out));
  initial begin #1; dut.load_execution("invalid.txt"); $finish; end
endmodule
''');
      final rejectCompile = await Process.run(
          'iverilog', ['-g2012', '-o', 'reject', 'sram.sv', 'reject.sv'],
          workingDirectory: dir.path);
      expect(rejectCompile.exitCode, 0, reason: '${rejectCompile.stderr}');
      final high = await File('${dir.path}/verilog_high.txt').readAsString();
      expect(high, startsWith('RHCL_SRAM_EXEC_V1 1 1\n'));
      for (final invalid in [
        high,
        beforeReset.replaceFirst(' 0 0\n', ' 0 x\n'),
        '$beforeReset extra',
      ]) {
        await File('${dir.path}/invalid.txt').writeAsString(invalid);
        final rejected =
            await Process.run('vvp', ['reject'], workingDirectory: dir.path);
        expect(rejected.exitCode, isNot(0),
            reason: '${rejected.stdout}\n${rejected.stderr}');
      }
      expect(
          () => dut.sram.restorePortableExecutionImage(high), throwsStateError);
      for (final invalid in [
        beforeReset.replaceFirst(' 0 0\n', ' 0 x\n'),
        '$beforeReset extra',
      ]) {
        expect(() => dut.sram.restorePortableExecutionImage(invalid),
            throwsFormatException);
        expect(dut.sram.portableExecutionImage(), beforeReset);
      }
      var tickChecked = false;
      Simulator.registerAction(Simulator.time + 1, () {
        expect(dut.sram.portableExecutionImage, throwsStateError);
        expect(() => dut.sram.restorePortableExecutionImage(beforeReset),
            throwsStateError);
        tickChecked = true;
      });
      while (!tickChecked) {
        await Simulator.tick();
      }
      var resetSet = false;
      Simulator.registerAction(Simulator.time + 1, () {
        dut.input('reset').put(1);
        resetSet = true;
      });
      while (!resetSet) {
        await Simulator.tick();
      }
      var raised = false;
      Simulator.registerAction(Simulator.time + 1, () {
        dut.input('clk').put(1);
        raised = true;
      });
      while (!raised) {
        await Simulator.tick();
      }
      expect(dut.sram.portableExecutionImage(),
          startsWith('RHCL_SRAM_EXEC_V1 1 1\n'));
      dut.sram.restore(initial);
      expect(dut.sram.portableExecutionImage(),
          startsWith('RHCL_SRAM_EXEC_V1 1 0\n'));
      dut.sram.restorePortableExecutionImage(high);
      expect(dut.sram.portableExecutionImage(),
          startsWith('RHCL_SRAM_EXEC_V1 1 1\n'));
      final afterReset = dut.sram.snapshot();
      dut.sram.restore(initial);
      expect(dut.sram.portableExecutionImage(),
          startsWith('RHCL_SRAM_EXEC_V1 1 0\n'));
      dut.sram.restore(afterReset);
      expect(dut.sram.portableExecutionImage(),
          startsWith('RHCL_SRAM_EXEC_V1 1 1\n'));

      if (canRunSystemC()) {
        await File('${dir.path}/model.h').writeAsString(dut.sram
            .generateSystemC(
                className: 'Sram',
                options: const SystemCModelOptions(
                    portType: SystemCModelPortType.twoState,
                    unknownOutputs:
                        SystemCUnknownOutputPolicy.zeroUntilReset)));
        await File('${dir.path}/test.cpp').writeAsString(r'''
#include "model.h"
#include <fstream>
#include <sstream>
using namespace sc_core;
using namespace sc_dt;
std::string read(const char* path) {
  std::ifstream file(path);
  if(!file) throw std::runtime_error("Missing input");
  std::ostringstream result; result << file.rdbuf(); return result.str();
}
int sc_main(int, char**) {
  sc_signal<bool> clk, reset, we, re;
  sc_signal<sc_uint<2>> wa, ra;
  sc_signal<sc_uint<8>> wd, out;
  Sram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.wr_en_0(we); dut.wr_addr_0(wa);
  dut.wr_data_0(wd); dut.rd_en_0(re); dut.rd_addr_0(ra); dut.rd_data_0(out);
  const auto pre=read("verilog.txt");
  dut.restore_portable_execution_image(pre); sc_start(1,SC_NS);
  if(out.read()!=0 || dut.resetSeen.read()) return 1;
  reset=true; sc_start(1,SC_NS); clk=true; sc_start(1,SC_NS);
  if(!dut.resetSeen.read()) return 2;
  dut.restore_portable_execution_image(read("verilog_high.txt")); sc_start(1,SC_NS);
  if(!dut.resetSeen.read() || out.read()!=0) return 10;
  const auto post=dut.portable_execution_image();
  try { dut.restore_portable_execution_image(pre); return 3; }
  catch(const std::logic_error&) {}
  try { dut.restore_portable_execution_image(post+" extra"); return 4; }
  catch(const std::invalid_argument&) {}
  if(dut.portable_execution_image()!=post) return 5;
  clk=false; reset=false; sc_start(1,SC_NS);
  dut.restore_portable_execution_image(pre); sc_start(1,SC_NS);
  if(dut.resetSeen.read() || out.read()!=0) return 6;
  std::ofstream result("systemc.txt"); result << dut.portable_execution_image();
  if(!result) return 7;
  result.close();
  auto bad=pre;
  auto pos=bad.find(" 0 0\n");
  if(pos==std::string::npos) return 8;
  bad.replace(pos,5," 0 1\n");
  dut.restore_portable_execution_image(bad);
  try { sc_start(1,SC_NS); return 9; }
  catch(const sc_report&) {}
  return 0;
}
''');
        final compileCpp = await Process.run(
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
        expect(compileCpp.exitCode, 0,
            reason: '${compileCpp.stdout}\n${compileCpp.stderr}');
        final systemc =
            await Process.run('./systemc_test', [], workingDirectory: dir.path);
        expect(systemc.exitCode, 0,
            reason: '${systemc.stdout}\n${systemc.stderr}');
        final returned = await File('${dir.path}/systemc.txt').readAsString();
        var lowered = false;
        Simulator.registerAction(Simulator.time + 1, () {
          dut.input('clk').put(0);
          lowered = true;
        });
        while (!lowered) {
          await Simulator.tick();
        }
        dut.sram.restorePortableExecutionImage(returned);
        expect(dut.sram.portableExecutionImage().toLowerCase(),
            returned.toLowerCase());
      }
      expect(futureEventRan, isFalse);
      while (!futureEventRan) {
        await Simulator.tick();
      }
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('portable Verilog state preserves scalar and wide values', () async {
    final dir = await Directory.systemTemp.createTemp('sram_wide_state_');
    try {
      for (final (addressWidth, dataWidth) in [(1, 1), (72, 72)]) {
        final sram = InferredSram<Logic>(
            Logic(),
            Logic(),
            [DataPortInterface<Logic>(dataWidth, addressWidth)],
            [DataPortInterface<Logic>(dataWidth, addressWidth)],
            entryCount: 1);
        final value = LogicValue.ofString(
            dataWidth == 1 ? 'x' : '10${'x' * (dataWidth - 2)}');
        sram.poke(0, value);
        final expected = sram.portableSnapshot();
        await File('${dir.path}/sram.sv')
            .writeAsString(generateModelSystemVerilog(sram, 'Sram')!);
        await File('${dir.path}/input.txt').writeAsString(expected);
        await File('${dir.path}/test.sv').writeAsString('''
module test;
  reg clk=0, reset=0, we=0, re=0;
  reg [${addressWidth - 1}:0] wa=0, ra=0;
  reg [${dataWidth - 1}:0] wd=0;
  wire [${dataWidth - 1}:0] out;
  Sram dut(.clk(clk), .reset(reset), .wr_en_0(we), .wr_addr_0(wa),
      .wr_data_0(wd), .rd_en_0(re), .rd_addr_0(ra), .rd_data_0(out));
  initial begin
    #1; dut.load_state("input.txt"); dut.save_state("output.txt"); \$finish;
  end
endmodule
''');
        if (!SimCompare.canRunIcarus()) {
          return;
        }
        final compile = await Process.run(
            'iverilog', ['-g2012', '-o', 'test', 'sram.sv', 'test.sv'],
            workingDirectory: dir.path);
        expect(compile.exitCode, 0,
            reason: '$addressWidth/$dataWidth ${compile.stderr}');
        final run =
            await Process.run('vvp', ['test'], workingDirectory: dir.path);
        expect(run.exitCode, 0,
            reason: '$addressWidth/$dataWidth ${run.stdout} ${run.stderr}');
        expect(await File('${dir.path}/output.txt').readAsString(), expected);
      }
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('matches inferred Verilog timing, reset and four-state values',
      () async {
    final dut = _Harness();
    final x = LogicValue.filled(8, LogicValue.x);
    final vectors = [
      Vector(
          {'clk': 0, 'reset': 1, 'we': 0, 'wa': 0, 'wd': 0, 're': 0, 'ra': 0},
          {}),
      Vector({'clk': 1}, {'out': 0}),
      Vector({'clk': 0, 'reset': 0, 'we': 1, 'wa': 1, 'wd': 0x5a}, {}),
      Vector({'clk': 1}, {'out': 0}),
      Vector({'clk': 0, 'we': 0, 're': 1, 'ra': 1}, {'out': 0}),
      Vector({'clk': 1}, {'out': 0x5a}),
      Vector({'clk': 0, 're': 0, 'ra': 2}, {'out': 0x5a}),
      Vector({'clk': 1}, {'out': 0x5a}),
      Vector({'clk': 0, 'reset': 1, 'we': 1, 'wa': 1, 'wd': 0xff}, {}),
      Vector({'clk': 1}, {'out': 0}),
      Vector({'clk': 0, 'reset': 0, 'we': 0, 're': 1, 'ra': 1}, {}),
      Vector({'clk': 1}, {'out': 0x5a}),
      Vector({'clk': 0, 'ra': 3}, {}),
      Vector({'clk': 1}, {'out': x}),
      Vector({'clk': 0, 'ra': LogicValue.ofString('x1')}, {}),
      Vector({'clk': 1}, {'out': x}),
      Vector({
        'clk': 0,
        're': 0,
        'we': 1,
        'wa': 2,
        'wd': LogicValue.ofString('10zz0011')
      }, {}),
      Vector({'clk': 1}, {}),
      Vector({'clk': 0, 'we': 0, 're': 1, 'ra': 2}, {}),
      Vector({'clk': 1}, {'out': LogicValue.ofString('10xx0011')}),
      Vector({'clk': 0, 'we': LogicValue.x, 're': 1, 'ra': 1}, {}),
      Vector({'clk': 1}, {'out': 0x5a}),
    ];
    await dut.build();
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('snapshots restore storage and registered output', () async {
    final dut = _Harness();
    final incompatible = InferredSram<Logic>(Logic(), Logic(),
        [DataPortInterface<Logic>(8, 2)], [DataPortInterface<Logic>(8, 2)],
        entryCount: 4)
      ..poke(1, LogicValue.ofInt(0x77, 8));
    await dut.build();
    late InferredSramImage image;
    Simulator.registerAction(1, () {
      dut.sram.poke(1, LogicValue.ofInt(0xa5, 8));
      dut.input('clk').put(0);
      dut.input('reset').put(0);
      dut.input('we').put(0);
      dut.input('re').put(1);
      dut.input('ra').put(1);
      dut.input('wa').put(0);
      dut.input('wd').put(0);
    });
    Simulator.registerAction(2, () => dut.input('clk').put(1));
    Simulator.registerAction(3, () {
      expect(dut.output('out').value.toInt(), 0xa5);
      image = dut.sram.stateTransactions
          .transact(StateTransactionRequest<InferredSramImage>.snapshot(
              transactionId: 1))
          .image!;
      expect(() => incompatible.restore(image), throwsArgumentError);
      expect(incompatible.peek(1)!.toInt(), 0x77);
      dut.sram.poke(1, LogicValue.ofInt(0x33, 8));
      dut.input('clk').put(0);
    });
    Simulator.registerAction(4, () => dut.input('clk').put(1));
    Simulator.registerAction(5, () {
      expect(dut.output('out').value.toInt(), 0x33);
      dut.sram.stateTransactions.transact(
          StateTransactionRequest<InferredSramImage>.restore(
              transactionId: 2, image: image));
      expect(dut.sram.peek(1)!.toInt(), 0xa5);
      expect(dut.output('out').value.toInt(), 0xa5);
      expect(() => dut.sram.peek(3), throwsRangeError);
    });
    await Simulator.run();
  });

  test('snapshots require matching read and write payload codecs', () {
    Logic schema(LogicValueCodec<LogicValue> codec) =>
        TypedLogicArray<Logic, LogicValue>(
            [2], ({name}) => Logic(width: 4, name: name),
            valueCodec: codec);
    InferredSram<Logic> sram(Logic write, Logic read) => InferredSram<Logic>(
        Logic(),
        Logic(),
        [DataPortInterface<Logic>.typed(write, 2)],
        [DataPortInterface<Logic>.typed(read, 2)],
        entryCount: 4);
    final packed = Logic(width: 8);
    final standard = schema(LogicValueCodec.logicValue);
    final alternate = schema(_alternateCodec);
    final source = sram(packed, standard)..poke(1, LogicValue.ofInt(0xa5, 8));
    final target = sram(packed, alternate)..poke(1, LogicValue.ofInt(0x33, 8));
    final image = source.snapshot();
    expect(() => target.restore(image), throwsArgumentError);
    expect(target.peek(1)!.toInt(), 0x33);
    expect(
        () =>
            sram(standard, packed).restore(sram(alternate, packed).snapshot()),
        throwsArgumentError);
    final compatible = sram(packed, standard)..restore(image);
    expect(compatible.peek(1)!.toInt(), 0xa5);
  });

  test('two-state SystemC reports unknown read outputs',
      timeout: const Timeout(Duration(minutes: 2)), () async {
    final dir =
        await Directory.systemTemp.createTemp('inferred_sram_boundary_');
    try {
      final description =
          InferredSramDescription(addrWidth: 2, dataWidth: 8, entryCount: 3);
      for (final policy in SystemCUnknownOutputPolicy.values) {
        await File('${dir.path}/model.h').writeAsString(
            description.generateSystemC(
                className: 'Sram',
                options: SystemCModelOptions(
                    portType: SystemCModelPortType.twoState,
                    unknownOutputs: policy)));
        final cpp = '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_report_handler::set_actions(SC_ERROR, SC_THROW);
  sc_signal<bool> clk, reset, we, re;
  sc_signal<sc_uint<2>> wa, ra;
  sc_signal<sc_uint<8>> wd, out;
  Sram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.wr_en_0(we); dut.wr_addr_0(wa);
  dut.wr_data_0(wd); dut.rd_en_0(re); dut.rd_addr_0(ra); dut.rd_data_0(out);
  clk=false; reset=true; we=false; re=false; wa=0; ra=0; wd=0;
  int stage=0;
  try {
    sc_start(1,SC_NS);
    ${policy == SystemCUnknownOutputPolicy.error ? 'return 1;' : ''}
    stage=1; clk=true; sc_start(1,SC_NS);
    clk=false; reset=false; re=true; sc_start(1,SC_NS);
    stage=2; clk=true; sc_start(1,SC_NS);
    return 2;
  } catch(const sc_report&) {
    return stage==${policy == SystemCUnknownOutputPolicy.error ? 0 : 2} ? 0 : 3;
  }
}
''';
        await File('${dir.path}/test.cpp').writeAsString(cpp);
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
            reason: '$policy\n${compile.stdout}\n${compile.stderr}');
        final run = await Process.run('${dir.path}/test', []);
        expect(run.exitCode, 0,
            reason: '$policy\n${run.stdout}\n${run.stderr}');
      }
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('factory enforces a single shared read/write port', () {
    final factory = inferredSramArray<Logic>();
    Memory<Logic> build(int accesses) => factory(
          clk: Logic(),
          reset: Logic(),
          readPorts: [DataPortInterface<Logic>(8, 2)],
          writePorts: [DataPortInterface<Logic>(8, 2)],
          entryCount: 3,
          readLatency: 1,
          maxConcurrentReads: 1,
          maxConcurrentWrites: 1,
          maxConcurrentAccesses: accesses,
          name: 'sram',
        );
    expect(build(1), isA<InferredSram<Logic>>());
    expect(() => build(2), throwsArgumentError);
  });

  test('SystemC supports scalar and wide SRAM ports',
      timeout: const Timeout(Duration(minutes: 2)), () async {
    final dir = await Directory.systemTemp.createTemp('inferred_sram_width_');
    try {
      for (final (addressWidth, dataWidth, entryCount) in [
        (2, 1, 4),
        (70, 80, 3)
      ]) {
        final description = InferredSramDescription(
            addrWidth: addressWidth,
            dataWidth: dataWidth,
            entryCount: entryCount);
        for (final portType in SystemCModelPortType.values) {
          final twoState = portType == SystemCModelPortType.twoState;
          String type(int width) => twoState
              ? width == 1
                  ? 'bool'
                  : width <= 64
                      ? 'sc_uint<$width>'
                      : 'sc_biguint<$width>'
              : width == 1
                  ? 'sc_logic'
                  : 'sc_lv<$width>';
          final one = twoState ? 'true' : 'SC_LOGIC_1';
          final zero = twoState ? 'false' : 'SC_LOGIC_0';
          await File('${dir.path}/model.h').writeAsString(
              description.generateSystemC(
                  className: 'Sram',
                  options: SystemCModelOptions(
                      portType: portType,
                      unknownOutputs:
                          SystemCUnknownOutputPolicy.zeroUntilReset)));
          final dataValue = dataWidth == 1 ? one : '0xf5';
          final result = dataWidth == 1
              ? 'out.read()==$one'
              : 'out.read().to_uint64()==0xf5';
          final cpp = '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<${type(1)}> clk, reset, we, re;
  sc_signal<${type(addressWidth)}> wa, ra;
  sc_signal<${type(dataWidth)}> wd, out;
  Sram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.wr_en_0(we); dut.wr_addr_0(wa);
  dut.wr_data_0(wd); dut.rd_en_0(re); dut.rd_addr_0(ra); dut.rd_data_0(out);
  clk=$zero; reset=$one; we=$zero; re=$zero; wa=0; ra=0; wd=$dataValue;
  sc_start(1,SC_NS); clk=$one; sc_start(1,SC_NS);
  clk=$zero; reset=$zero; we=$one; wa=${entryCount - 1}; sc_start(1,SC_NS);
  clk=$one; sc_start(1,SC_NS);
  clk=$zero; we=$zero; re=$one; ra=${entryCount - 1}; sc_start(1,SC_NS);
  clk=$one; sc_start(1,SC_NS);
  return $result ? 0 : 1;
}
''';
          await File('${dir.path}/test.cpp').writeAsString(cpp);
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
              reason: '$addressWidth/$dataWidth $portType\n${compile.stderr}');
          final run = await Process.run('${dir.path}/test', []);
          expect(run.exitCode, 0,
              reason:
                  '$addressWidth/$dataWidth $portType\n${run.stdout}\n${run.stderr}');
        }
      }
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('Dart, Verilog and SystemC SRAM miter with snapshot replay',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final dut = _Harness();
    await dut.build();
    final random = Random(4968);
    LogicValue randomValue(int width) => LogicValue.of([
          for (var bit = 0; bit < width; bit++)
            if (random.nextBool()) LogicValue.one else LogicValue.zero
        ]);
    final vectors = <Vector>[];
    for (var cycle = 0; cycle < 120; cycle++) {
      final write = random.nextBool();
      final inputs = <String, LogicValue>{
        'reset': cycle % 20 == 0 ? LogicValue.one : LogicValue.zero,
        'we': LogicValue.ofInt(write ? 1 : 0, 1),
        're': LogicValue.ofInt(!write && random.nextBool() ? 1 : 0, 1),
        'wa': randomValue(2),
        'ra': randomValue(2),
        'wd': randomValue(8),
      };
      if (cycle < 30) {
        inputs['wa'] = LogicValue.ofInt(random.nextInt(3), 2);
        inputs['ra'] = LogicValue.ofInt(random.nextInt(3), 2);
        if (cycle == 0) {
          inputs['we'] = LogicValue.zero;
          inputs['re'] = LogicValue.zero;
        } else if (cycle <= 3) {
          inputs['we'] = LogicValue.one;
          inputs['re'] = LogicValue.zero;
          inputs['wa'] = LogicValue.ofInt(cycle - 1, 2);
        }
      }
      if (cycle >= 30 && cycle % 3 != 0 && cycle % 20 != 0) {
        final names = inputs.keys.where((name) => name != 'reset').toList();
        final name = names[random.nextInt(names.length)];
        final value = inputs[name]!;
        final bits = [for (var i = 0; i < value.width; i++) value[i]];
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
            dut.input(input.key).put(input.value);
          }
        });
        Simulator.registerAction(time + 1, () {
          vectors.add(Vector(step, {'out': dut.output('out').value}));
        });
      }
    }
    await Simulator.run();
    expect(vectors.length, 240);
    SimCompare.checkIverilogVector(dut, vectors);
    await _checkBehavioralVerilog(dut.sram, vectors);
    await _checkSystemC(vectors, portType: SystemCModelPortType.fourState);
    await _checkSystemC(vectors.take(60).toList(),
        portType: SystemCModelPortType.twoState);
  });
}
