// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// backend_miter_utils.dart
// Shared helpers comparing behavioral models with RTL across backends.
//
// 2026 November 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/test/icarus_test_utils.dart'
    show checkPackedIcarusVectors;
import 'package:test/test.dart';

import '../environment/systemc_test_utils.dart';

/// A design under test exposed through scalar `clk`, `reset`, and stimulus
/// ports.
abstract class MiterDevice extends Module {
  /// Stimulus inputs other than `clk` and `reset`, with their widths.
  final Map<String, int> stimulus = {};

  /// Creates a device whose name is also its definition name.
  MiterDevice(String name) : super(name: name, definitionName: name) {
    addInput('clk', Logic());
    addInput('reset', Logic());
  }

  /// The registered clock.
  Logic get clk => input('clk');

  /// The registered reset.
  Logic get reset => input('reset');

  /// Registers a randomized stimulus input.
  Logic stimulate(String name, int width) {
    stimulus[name] = width;
    return addInput(name, Logic(width: width), width: width);
  }

  /// Exposes [signal] as an observed output.
  void observe(String name, Logic signal) =>
      addOutput(name, width: signal.width) <= signal;

  /// Adds a second clock `rd_clk` and its reset `rd_reset`, which
  /// [twoClockMiterSteps] drives.
  ({Logic clk, Logic reset}) addReadDomain() => (
        clk: addInput('rd_clk', Logic()),
        reset: addInput('rd_reset', Logic()),
      );
}

/// The period of each clock of a two-clock device in steps, and the step of
/// the first read-clock edge.
///
/// `clk` rises at steps that are multiples of `write`, and `rd_clk` at
/// `offset` steps after multiples of `read`. Each clock is high for one
/// step, and the inputs of its domain change as it falls.
typedef TwoClockSchedule = ({int write, int read, int offset});

/// Stimulus for a [device] with a read domain: both resets are held for
/// [resetSteps], and then every stimulus input is random.
///
/// The inputs named in [readInputs] change with `rd_clk` and the others
/// with `clk`. [drive] can give the value of an input at a step in place of
/// a random one. No clock rises in a step that changes an input, so a
/// simulator that applies a step at once sees what Dart simulation does.
List<Map<String, int>> twoClockMiterSteps(
    MiterDevice device, TwoClockSchedule clocks,
    {required Set<String> readInputs,
    int length = 900,
    int resetSteps = 20,
    int seed = 29,
    int? Function(String name, int step)? drive}) {
  for (var step = 0; step < clocks.write * clocks.read; step++) {
    final readPhase = (step - clocks.offset) % clocks.read;
    final writePhase = step % clocks.write;
    if (writePhase == 1 && readPhase == 0 ||
        readPhase == 1 && writePhase == 0) {
      throw ArgumentError.value(
          clocks, 'clocks', 'A clock rises as an input of the other changes.');
    }
  }
  final random = Random(seed);
  Map<String, int> inputs(int step, {required bool read}) => {
        for (final MapEntry(key: name, value: width) in device.stimulus.entries)
          if (readInputs.contains(name) == read)
            name: drive?.call(name, step) ?? random.nextInt(1 << width),
      };
  return [
    {
      'clk': 0,
      'rd_clk': 0,
      'reset': 1,
      'rd_reset': 1,
      for (final name in device.stimulus.keys) name: 0,
    },
    for (var step = 0; step < length; step++)
      {
        ...switch (step % clocks.write) {
          0 => {'clk': 1},
          1 => {
              'clk': 0,
              'reset': step < resetSteps ? 1 : 0,
              ...inputs(step, read: false),
            },
          _ => const <String, int>{},
        },
        if (step >= clocks.offset)
          ...switch ((step - clocks.offset) % clocks.read) {
            0 => {'rd_clk': 1},
            1 => {
                'rd_clk': 0,
                'rd_reset': step < resetSteps ? 1 : 0,
                ...inputs(step, read: true),
              },
            _ => const <String, int>{},
          },
      },
  ];
}

/// The schedules that two-clock comparisons run: the read clock slower and
/// faster than the write clock, with edges that coincide, and equal clocks
/// whose edges never do.
const twoClockMiterSchedules = <(String, TwoClockSchedule)>[
  ('a slower read clock', (write: 4, read: 6, offset: 0)),
  ('a faster read clock', (write: 6, read: 4, offset: 0)),
  ('clocks in opposite phase', (write: 4, read: 4, offset: 2)),
];

/// [vectors] without the outputs that are unknown, which an implementation
/// may return as any value.
List<Vector> knownMiterVectors(List<Vector> vectors) => [
      for (final vector in vectors)
        Vector(vector.inputValues, {
          for (final MapEntry(:key, :value)
              in vector.expectedOutputValues.entries)
            if (value is int) key: value,
        }),
    ];

/// Seeded steps: [resetCycles] of reset, then random inputs on each cycle.
List<Map<String, int>> randomMiterSteps(MiterDevice device,
    {int cycles = 40, int resetCycles = 2, int seed = 17}) {
  final random = Random(seed);
  final steps = <Map<String, int>>[];
  for (var cycle = 0; cycle < cycles + resetCycles; cycle++) {
    final inputs = {
      'reset': cycle < resetCycles ? 1 : 0,
      for (final entry in device.stimulus.entries)
        entry.key: random.nextInt(1 << entry.value),
    };
    steps
      ..add({'clk': 0, ...inputs})
      ..add({'clk': 1});
  }
  return steps;
}

/// Records [device]'s outputs after each step, with [SimCompare] timing.
///
/// [select] chooses which observed outputs a step's vector checks; by default
/// every output is checked, with unknown values compared as unknown.
Future<List<Vector>> goldenMiterVectors(
  MiterDevice device,
  List<Map<String, Object>> steps, {
  Map<String, Object> Function(int step, Map<String, LogicValue> outputs)?
      select,
}) async {
  final vectors = <Vector>[];
  for (final (index, step) in steps.indexed) {
    Simulator.registerAction(1 + 10 * index, () {
      for (final input in step.entries) {
        device.input(input.key).put(input.value);
      }
      unawaited(Simulator.postTick.first.then((_) {
        final outputs = {
          for (final output in device.outputs.entries)
            output.key: output.value.value,
        };
        vectors.add(Vector(
            step,
            select?.call(index, outputs) ??
                {
                  for (final output in outputs.entries)
                    output.key: output.value.isValid
                        ? output.value.toInt()
                        : output.value,
                }));
      }));
    });
  }
  await Simulator.run();
  await Simulator.reset();
  return vectors;
}

/// Runs [vectors] against a two-state SystemC hierarchy of [device] whose
/// [select]ed leaves use their behavioral models. Omitted inputs retain their
/// value, and only integer expectations are checked. A supplied [hierarchy]
/// is used in place of one generated from [select].
Future<void> checkMiterSystemC(MiterDevice device, List<Vector> vectors,
    {ModelSystemCSelector? select, ModelSystemCHierarchy? hierarchy}) async {
  hierarchy ??= generateModelSystemCHierarchy(
    device,
    select: select!,
    unknownOutputs: SystemCUnknownOutputPolicy.zeroUntilReset,
  );
  await _checkNativeSystemCVectors(
    source: hierarchy.source,
    className: hierarchy.topClassName,
    inputWidths: {
      for (final port in device.inputs.entries) port.key: port.value.width,
    },
    outputWidths: {
      for (final port in device.outputs.entries) port.key: port.value.width,
    },
    vectors: vectors,
    fourState: false,
  );
}

/// Replays [vectors] against the four-state SystemC model [source] of class
/// `Dut`. The [description] supplies its port names and widths. Vectors may
/// supply exact X/Z patterns and omit inputs or expectations on any step.
Future<void> checkFourStateModelSystemC(ComponentModelDescription description,
        String source, List<Vector> vectors) =>
    _checkNativeSystemCVectors(
      source: source,
      className: 'Dut',
      inputWidths: description.inputPorts,
      outputWidths: description.outputPorts,
      vectors: vectors,
      fourState: true,
    );

Future<void> _checkNativeSystemCVectors({
  required String source,
  required String className,
  required Map<String, int> inputWidths,
  required Map<String, int> outputWidths,
  required List<Vector> vectors,
  required bool fourState,
}) async {
  final inputColumns = {
    for (final (column, name) in inputWidths.keys.indexed) name: column,
  };
  final outputColumns = {
    for (final (column, name) in outputWidths.keys.indexed)
      name: inputColumns.length + column,
  };
  final widths = {...inputWidths, ...outputWidths};
  final columnCount = inputColumns.length + outputColumns.length;
  String sample(String port, Object? value) {
    if (fourState && (value is int || value is LogicValue)) {
      final bits = LogicValue.of(value, width: widths[port]);
      return '"${MemoryValueCodec.binary(bits).toUpperCase()}"';
    }
    if (!fourState && value is int) {
      final hex = BigInt.from(value).toUnsigned(64).toRadixString(16);
      return '{true, 0x${hex}ULL}';
    }
    throw ArgumentError('Invalid SystemC sample for $port: $value.');
  }

  // Keep the stimulus in data so the compiler sees one assignment and check
  // per port instead of repeating SystemC expressions for every vector.
  final cpp = StringBuffer('''
#include "model.h"
#include <cstdint>
#include <iostream>
using namespace sc_core;
using namespace sc_dt;
''');
  if (fourState) {
    cpp.writeln('''
// Avoid interpreting a leading "0X" as a numeric prefix.
template<int W> static sc_lv<W> bits(const char* text) {
  sc_lv<W> result;
  for (int bit = 0; bit < W; ++bit) result[W - 1 - bit] = sc_logic(text[bit]);
  return result;
}
''');
  } else {
    cpp.writeln('''
struct Sample {
  bool present;
  std::uint64_t bits;
};
''');
  }
  cpp.writeln('static constexpr ${fourState ? 'const char*' : 'Sample'} '
      'samples[${max(1, vectors.length)}][$columnCount] = {');
  for (final vector in vectors) {
    final cells = List.filled(columnCount, fourState ? 'nullptr' : '{}');
    for (final input in vector.inputValues.entries) {
      final column = inputColumns[input.key];
      if (column == null) {
        throw ArgumentError('Unknown input ${input.key}.');
      }
      cells[column] = sample(input.key, input.value);
    }
    for (final output in vector.expectedOutputValues.entries) {
      final Object? value = output.value;
      if (fourState || value is int) {
        final column = outputColumns[output.key];
        if (column == null) {
          throw ArgumentError('Unknown output ${output.key}.');
        }
        cells[column] = sample(output.key, value);
      }
    }
    cpp.writeln('  {${cells.join(', ')}},');
  }
  cpp.writeln('''
};
int sc_main(int, char**) {
''');
  for (final port in widths.entries) {
    final width = port.value;
    final type = fourState
        ? (width == 1 ? 'sc_logic' : 'sc_lv<$width>')
        : (width == 1 ? 'bool' : 'sc_uint<$width>');
    cpp.writeln('  sc_signal<$type> s_${port.key};');
  }
  cpp.writeln('  $className dut("dut");');
  for (final port in [...inputColumns.keys, ...outputColumns.keys]) {
    cpp.writeln('  dut.$port(s_$port);');
  }
  cpp.writeln('''
  for (unsigned step = 0; step < ${vectors.length}; ++step) {
    const auto& row = samples[step];
''');
  for (final input in inputColumns.entries) {
    final cell = 'row[${input.value}]';
    final present = fourState ? cell : '$cell.present';
    final width = inputWidths[input.key]!;
    final value = fourState
        ? (width == 1 ? 'sc_logic($cell[0])' : 'bits<$width>($cell)')
        : '$cell.bits';
    cpp.writeln('    if ($present) s_${input.key} = $value;');
  }
  cpp.writeln('    sc_start(1, SC_NS);');
  for (final output in outputColumns.entries) {
    final cell = 'row[${output.value}]';
    final read = 's_${output.key}.read()';
    final scalar = outputWidths[output.key] == 1;
    final present = fourState ? cell : '$cell.present';
    final actual = fourState
        ? (scalar ? '$read.to_char()' : '$read.to_string()')
        : 'static_cast<std::uint64_t>($read)';
    final expected = fourState ? (scalar ? '$cell[0]' : cell) : '$cell.bits';
    cpp.writeln('''
    if ($present && $actual != $expected) {
      std::cerr << "vector " << step << " ${output.key}: "
          << $read << ", expected " << $expected << "\\n";
      return 1;
    }
''');
  }
  cpp.writeln('  }\n  return 0;\n}');
  if (!canRunSystemC()) {
    return;
  }
  final dir = await Directory.systemTemp.createTemp('backend_miter_');
  try {
    await File('${dir.path}/model.h').writeAsString(source);
    await File('${dir.path}/test.cpp').writeAsString(cpp.toString());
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
  } finally {
    await dir.delete(recursive: true);
  }
}

/// Checks [model] against vectors recorded from [rtl] in Dart, Icarus, and a
/// SystemC hierarchy with [select]ed behavioral leaves.
Future<void> checkBackendMiter({
  required MiterDevice rtl,
  required MiterDevice Function() model,
  required ModelSystemCSelector select,
  Map<String, Object> Function(int step, Map<String, LogicValue> outputs)?
      expectations,
  void Function(MiterDevice built)? verify,
  int cycles = 40,
}) async {
  await rtl.build();
  final vectors = await goldenMiterVectors(
      rtl, randomMiterSteps(rtl, cycles: cycles),
      select: expectations);
  expect(
      vectors.skip(4).any((vector) => vector.expectedOutputValues.values
          .any((value) => value is int && value != 0)),
      isTrue,
      reason: 'The stimulus must produce nonzero responses.');
  await checkPackedIcarusVectors(rtl, vectors);
  await Simulator.reset();

  final behavioral = model();
  await behavioral.build();
  verify?.call(behavioral);
  await SimCompare.checkFunctionalVector(behavioral, vectors);
  await checkPackedIcarusVectors(behavioral, vectors);
  await checkMiterSystemC(behavioral, vectors, select: select);
}
