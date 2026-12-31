// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_benchmark_test.dart
// Tests checked cross-backend memory benchmarks and matched baselines.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:rohd_hcl/src/test/native_test_tools.dart';
import 'package:rohd_hcl/src/test/optional_tool_test_utils.dart';
import 'package:test/test.dart';

import '../../../tool/benchmarks/memory_benchmark.dart' as benchmark;
import '../../../tool/benchmarks/memory_benchmark_basic_cases.dart';
import '../../../tool/benchmarks/memory_benchmark_case.dart';
import '../../../tool/benchmarks/memory_benchmark_extra_cases.dart';
import '../systemc_test_utils.dart';

bool _canMeasureNativeProcesses() {
  if (benchmark.memoryBenchmarkPlatformIssue case final issue?) {
    markOptionalToolTestSkipped(issue);
    return false;
  }
  final version = NativeTestTool.timeout.version;
  if (version == null) {
    const reason = 'GNU timeout is unavailable.';
    if (Platform.environment['CI'] == 'true') {
      fail(reason);
    }
    markOptionalToolTestSkipped(reason);
    return false;
  }
  expect(version, contains('GNU coreutils'), reason: 'Expected GNU timeout.');
  return true;
}

/// Whether a C++ compiler is available to build the measurement helper,
/// skipping the test otherwise, or failing it in CI.
bool _canCompileNative() {
  if (NativeTestTool.cxx.isAvailable) {
    return true;
  }
  final reason = '${NativeTestTool.cxx.executable} is unavailable.';
  if (Platform.environment['CI'] == 'true') {
    fail(reason);
  }
  markOptionalToolTestSkipped(reason);
  return false;
}

void main() {
  tearDown(Simulator.reset);

  for (final family in [
    'register_file',
    'synchronous_memory',
    'sram',
    'fifo',
    'async_fifo',
    'associative',
    'cache',
    'csr',
  ]) {
    test('$family benchmark compares the same checked protocol', () async {
      MemoryBenchmarkCase make({required bool software}) => [
            'register_file',
            'synchronous_memory',
            'sram',
            'fifo',
            'async_fifo'
          ].contains(family)
              ? makeBasicBenchmarkCase(family, 8, software: software)
              : makeExtraBenchmarkCase(family, 8, software: software);
      final software = make(software: true);
      final hardware = make(software: !software.hasRtl);
      await software.build();
      await hardware.build();
      expect(hardware.inputs.keys, software.inputs.keys);
      expect(hardware.outputs.keys, software.outputs.keys);
      final candidate = software.modelCandidate!;
      final model = candidate is ComponentModel
          ? candidate
          : (candidate as ComponentModelProvider).componentModel!;
      expect(software.modelInputs.keys,
          unorderedEquals(model.description.inputPorts.keys));
      expect(
          software.modelInputs.values, unorderedEquals(software.inputs.keys));
      expect(software.modelOutputs.keys,
          unorderedEquals(model.description.outputPorts.keys));
      expect(
          software.modelOutputs.values, unorderedEquals(software.outputs.keys));
      for (var cycle = 0; cycle < 66; cycle++) {
        expect(hardware.stimulus(cycle, 8), software.stimulus(cycle, 8));
        for (var phase = 0; phase < 3; phase++) {
          if (cycle >= 2 &&
              phase == 1 &&
              (family == 'fifo' || family == 'async_fifo')) {
            final controls = software.stimulus(cycle, 8);
            final clocks = software.clockValues(cycle, phase);
            final reads = controls['re'] == 1 &&
                clocks[family == 'fifo' ? 'clk' : 'readClk'] == 1;
            final writes = controls['we'] == 1 &&
                clocks[family == 'fifo' ? 'clk' : 'writeClk'] == 1;
            if (reads) {
              expect(software.output('empty').value, LogicValue.zero,
                  reason: 'No FIFO underflow at cycle $cycle');
            }
            if (writes && !(family == 'fifo' && reads)) {
              expect(software.output('full').value, LogicValue.zero,
                  reason: 'No FIFO overflow at cycle $cycle');
            }
          }
          var done = false;
          Simulator.registerAction(Simulator.time + 1, () {
            for (final device in [software, hardware]) {
              final values = {
                ...device.stimulus(cycle, 8),
                ...device.clockValues(cycle, phase),
              };
              device.validateFrame(values);
              for (final input in device.inputs.entries) {
                input.value.put(values[input.key]);
              }
            }
            done = true;
          });
          while (!done) {
            await Simulator.tick();
          }
          if (cycle >= 2) {
            expect(hardware.sample(), software.sample(),
                reason: 'cycle=$cycle phase=$phase');
          }
        }
      }
    });
  }

  // The runner AOT-compiles a worker and builds native harnesses.
  test('runner measures native processes and detects corrupted references',
      timeout: const Timeout(Duration(minutes: 6)), () async {
    if (!_canMeasureNativeProcesses() ||
        !SimCompare.canRunIcarus() ||
        !canRunSystemC()) {
      return;
    }
    final temporary = await Directory.systemTemp.createTemp('hcl_bench_test_');
    final output = '${temporary.path}/results';
    try {
      final progress = <String>[];
      final status = await runZoned(
          () => benchmark.runMemoryBenchmark([
                '--families=fifo,register_file,synchronous_memory,csr',
                '--sizes=4',
                '--cycles=16',
                '--repeats=1',
                '--output=$output',
              ]),
          zoneSpecification: ZoneSpecification(
              print: (self, parent, zone, line) => progress.add(line)));
      expect(status, 0, reason: progress.join('\n'));
      final environment =
          jsonDecode(File('$output/environment.json').readAsStringSync())
              as Map<String, dynamic>;
      expect(
          environment['memory_limit_policy'],
          Platform.isMacOS
              ? 'sampled_process_group_rss'
              : 'virtual_address_space');
      final rows = File('$output/results.jsonl')
          .readAsLinesSync()
          .map((line) => jsonDecode(line) as Map<String, dynamic>)
          .toList();
      expect(rows.where((row) => row['status'] == 'failed'), isEmpty);
      final simulations = rows
          .where((row) => row['stage'] == 'simulate' && row['status'] == 'ok')
          .toList();
      expect(
          simulations.map((row) => row['backend']),
          containsAll([
            'rohd_rtl',
            'rohd_model',
            'verilog_rtl',
            'verilog_model',
            'systemc_model'
          ]));
      for (final row in simulations) {
        expect(row['wall_s'], greaterThan(0));
        expect(row['peak_rss_kib'], greaterThan(0));
        expect(row['frames_checked'], 60);
      }
      for (final family in [
        'fifo',
        'register_file',
        'synchronous_memory',
        'csr'
      ]) {
        expect(
            simulations
                .where((row) => row['family'] == family)
                .map((row) => row['backend']),
            contains('verilog_model'));
        final baselines = rows
            .where(
                (row) => row['family'] == family && row['stage'] == 'baseline')
            .toList();
        expect(
            baselines.map((row) => row['backend']),
            unorderedEquals(
                ['rohd_baseline', 'verilog_baseline', 'systemc_baseline']));
        for (final row in baselines) {
          expect(row['status'], 'ok');
          expect(row['frames_checked'], 60);
          expect(row['peak_rss_kib'], greaterThan(0));
        }
      }
      final csv = File('$output/summary.csv')
          .readAsLinesSync()
          .map((line) => line.split(','))
          .toList();
      final headers = csv.first;
      for (final values in csv.skip(1)) {
        final row = Map.fromIterables(headers, values);
        expect(row['baseline_status'], 'ok');
        expect(row['baseline_trials'], '1');
        expect(
            double.parse(row['wall_delta_ms']!),
            closeTo(
                double.parse(row['wall_ms']!) -
                    double.parse(row['baseline_wall_ms']!),
                0.0002));
        expect(
            double.parse(row['peak_rss_delta_mib']!),
            closeTo(
                double.parse(row['peak_rss_mib']!) -
                    double.parse(row['baseline_peak_rss_mib']!),
                0.0002));
      }
      for (final kind in ['model', 'baseline']) {
        final reference =
            File('$output/fifo_4/${kind == 'model' ? 'reference' : kind}.mem');
        final lines = reference.readAsLinesSync();
        lines[6] = '1' * lines[6].length;
        reference.writeAsStringSync('${lines.join('\n')}\n');
        for (final command in [
          [
            '$output/worker',
            '--worker',
            '--family=fifo',
            '--size=4',
            '--cycles=22',
            '--kind=$kind',
            '--directory=$output/fifo_4'
          ],
          ['vvp', 'verilog_$kind.bin'],
          ['./systemc_$kind.bin'],
        ]) {
          final mismatch = await Process.run(
              command.first, command.skip(1).toList(),
              workingDirectory: '$output/fifo_4');
          expect(mismatch.exitCode, isNot(0),
              reason: '${mismatch.stdout}\n${mismatch.stderr}');
        }
      }
    } finally {
      await temporary.delete(recursive: true);
    }
  });

  test('summary keeps signed deltas and rejects incomplete baselines',
      timeout: const Timeout(Duration(minutes: 2)), () async {
    final temporary = await Directory.systemTemp.createTemp('hcl_summary_');
    try {
      Map<String, Object?> row(String family, String stage,
              {String status = 'ok'}) =>
          {
            'family': family,
            'size': 4,
            'cycles': 20,
            'repeats': 2,
            'stage': stage,
            'backend': stage == 'baseline' ? 'rohd_baseline' : 'rohd_model',
            'status': status,
            'wall_s': stage == 'baseline' ? 0.006 : 0.003,
            'peak_rss_kib': stage == 'baseline' ? 4096 : 2048,
          };
      final rows = [
        for (final family in ['complete', 'incomplete', 'historical']) ...[
          row(family, 'simulate'),
          row(family, 'simulate'),
          if (family != 'historical') ...[
            row(family, 'baseline'),
            row(family, 'baseline',
                status: family == 'incomplete' ? 'failed' : 'ok'),
          ],
        ],
      ];
      File('${temporary.path}/results.jsonl')
          .writeAsStringSync('${rows.map(jsonEncode).join('\n')}\n');
      await benchmark.main(['--summarize=${temporary.path}']);
      final csv = File('${temporary.path}/summary.csv')
          .readAsLinesSync()
          .map((line) => line.split(','))
          .toList();
      final summaries = {
        for (final values in csv.skip(1))
          values.first: Map.fromIterables(csv.first, values)
      };
      expect(summaries['complete']!['wall_delta_ms'], '-3.0000');
      expect(summaries['complete']!['peak_rss_delta_mib'], '-2.0000');
      expect(summaries['incomplete']!['baseline_status'], 'incomplete');
      expect(summaries['historical']!['baseline_status'], 'unavailable');
      for (final family in ['incomplete', 'historical']) {
        for (final metric in [
          'wall_delta_ms',
          'peak_rss_delta_mib',
          'baseline_wall_ms',
          'baseline_peak_rss_mib'
        ]) {
          expect(summaries[family]![metric], isEmpty);
        }
      }
    } finally {
      await temporary.delete(recursive: true);
    }
  });

  if (Platform.isWindows) {
    test('sweep reports unsupported native measurements before creating output',
        () async {
      final fixture =
          await Directory.systemTemp.createTemp('hcl_native_benchmark_test_');
      addTearDown(() => fixture.delete(recursive: true));
      final output = Directory.fromUri(fixture.uri.resolve('results'));
      await expectLater(
        benchmark.runMemoryBenchmark(['--output=${output.path}']),
        throwsA(isA<UnsupportedError>().having(
          (error) => error.message,
          'message',
          contains('POSIX wait4'),
        )),
      );
      expect(output.existsSync(), isFalse);
    });
  }

  test('timeout preserves censored process measurements', () async {
    if (!_canMeasureNativeProcesses() || !_canCompileNative()) {
      return;
    }
    final temporary = await Directory.systemTemp.createTemp('hcl_time_test_');
    try {
      final compile = await Process.run(NativeTestTool.cxx.executable, [
        '-std=c++17',
        '-O2',
        'tool/benchmarks/memory_benchmark_measure.cpp',
        '-o',
        '${temporary.path}/measure',
      ]);
      expect(compile.exitCode, 0,
          reason: '${compile.stdout}\n${compile.stderr}');
      final timed = await Process.run(NativeTestTool.timeout.executable, [
        '--kill-after=5',
        '1',
        '${temporary.path}/measure',
        '${temporary.path}/metrics.json',
        if (Platform.isMacOS) ...['--rss-limit-mib', '256'],
        'sleep',
        '10',
      ]);
      expect(timed.exitCode, 124);
      final metrics =
          jsonDecode(File('${temporary.path}/metrics.json').readAsStringSync())
              as Map<String, dynamic>;
      expect(metrics['wall_s'], greaterThanOrEqualTo(0.5));
      expect(metrics['peak_rss_kib'], greaterThan(0));
    } finally {
      await temporary.delete(recursive: true);
    }
  });

  if (Platform.isMacOS) {
    test('macOS watchdog bounds process-group RSS and reports RSS in KiB',
        () async {
      if (!_canMeasureNativeProcesses() || !_canCompileNative()) {
        return;
      }
      final temporary = await Directory.systemTemp.createTemp('hcl_rss_test_');
      try {
        final source = File('${temporary.path}/allocate.cpp')
          ..writeAsStringSync('''
#include <unistd.h>
#include <vector>
int main() {
  std::vector<char> memory(48 * 1024 * 1024, 1);
  volatile char* bytes = memory.data();
  for (size_t i = 0; i < memory.size(); i += 4096) bytes[i] = 2;
  sleep(3);
  return bytes[0] != 2;
}
''');
        for (final (input, output) in [
          (
            'tool/benchmarks/memory_benchmark_measure.cpp',
            '${temporary.path}/measure'
          ),
          (source.path, '${temporary.path}/allocate'),
        ]) {
          final compile = await Process.run(NativeTestTool.cxx.executable,
              ['-std=c++17', '-O2', input, '-o', output]);
          expect(compile.exitCode, 0,
              reason: '${compile.stdout}\n${compile.stderr}');
        }
        Future<ProcessResult> run(String metrics, List<String> command) =>
            Process.run(NativeTestTool.timeout.executable, [
              '--kill-after=2',
              '10',
              '${temporary.path}/measure',
              '${temporary.path}/$metrics.json',
              ...command,
            ]);
        final measured = await run('normal', ['${temporary.path}/allocate']);
        expect(measured.exitCode, 0, reason: '${measured.stderr}');
        final metrics =
            jsonDecode(File('${temporary.path}/normal.json').readAsStringSync())
                as Map;
        expect(metrics['peak_rss_kib'], greaterThan(40 * 1024));
        expect(metrics['peak_rss_kib'], lessThan(128 * 1024));

        final limited = await run('limited', [
          '--rss-limit-mib',
          '80',
          '/bin/sh',
          '-c',
          r'"$1" & "$1" & wait',
          'benchmark',
          '${temporary.path}/allocate',
        ]);
        expect(limited.exitCode, 125,
            reason: '${limited.stdout}\n${limited.stderr}');
        expect(limited.stderr, contains('RSS exceeded'));
        final limitedMetrics = jsonDecode(
            File('${temporary.path}/limited.json').readAsStringSync()) as Map;
        expect(limitedMetrics['memory_limit_exceeded'], isTrue);
      } finally {
        await temporary.delete(recursive: true);
      }
    });
  }
}
