// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_benchmark.dart
// Reproducible, isolated-process memory implementation benchmarks.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:convert';
import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/test/native_test_tools.dart';

import '../systemc_paths.dart';
import 'memory_benchmark_basic_cases.dart';
import 'memory_benchmark_case.dart';
import 'memory_benchmark_extra_cases.dart';

/// Explains why native process measurements cannot run on this platform.
String? get memoryBenchmarkPlatformIssue => Platform.isWindows
    ? 'Native benchmark measurements require POSIX wait4 and GNU timeout.'
    : null;

String _option(List<String> args, String name, String fallback) => args
    .firstWhere((arg) => arg.startsWith('--$name='),
        orElse: () => '--$name=$fallback')
    .substring(name.length + 3);

MemoryBenchmarkCase _make(String family, int size, bool software) => [
      'register_file',
      'synchronous_memory',
      'sram',
      'fifo',
      'async_fifo'
    ].contains(family)
        ? makeBasicBenchmarkCase(family, size, software: software)
        : makeExtraBenchmarkCase(family, size, software: software);

/// Runs a size sweep, or one isolated worker when invoked with `--worker`.
Future<void> main(List<String> args) async {
  final status = await runMemoryBenchmark(args);
  if (status != 0) {
    exitCode = status;
  }
}

/// Runs the benchmark command and returns its status without setting the
/// process exit code.
Future<int> runMemoryBenchmark(List<String> args) async {
  final summary =
      args.where((arg) => arg.startsWith('--summarize=')).firstOrNull;
  if (summary != null) {
    final directory = summary.substring('--summarize='.length);
    _summarize(directory,
        outputPath: _option(args, 'summary-output', '$directory/summary.csv'));
    return 0;
  }
  if (args.contains('--worker')) {
    await _worker(args);
    return 0;
  }
  if (memoryBenchmarkPlatformIssue case final issue?) {
    throw UnsupportedError(issue);
  }
  final timeoutVersion = NativeTestTool.timeout.version;
  if (timeoutVersion == null || !timeoutVersion.contains('GNU coreutils')) {
    throw StateError('GNU timeout (timeout or gtimeout) is required.');
  }
  final timeoutExecutable = NativeTestTool.timeout.executable;
  final sizes =
      _option(args, 'sizes', '16,64,256').split(',').map(int.parse).toList();
  final families = _option(
          args,
          'families',
          'register_file,synchronous_memory,sram,fifo,async_fifo,'
              'associative,cache,csr')
      .split(',');
  final cycles = int.parse(_option(args, 'cycles', '2000'));
  final repeats = int.parse(_option(args, 'repeats', '3'));
  final seconds = int.parse(_option(args, 'timeout', '180'));
  final memoryMiB = int.parse(_option(args, 'memory-mib', '3072'));
  if (sizes.any((size) => size < 4 || (size & (size - 1)) != 0) ||
      cycles < 1 ||
      repeats < 1 ||
      seconds < 1 ||
      memoryMiB < 256) {
    throw ArgumentError('Use power-of-two sizes >=4, positive cycles/trials/ '
        'timeout and a memory limit >=256 MiB.');
  }
  final directory = Directory(_option(
      args, 'output', '${Directory.systemTemp.path}/hcl_memory_benchmark'));
  if (directory.existsSync() && directory.listSync().isNotEmpty) {
    throw ArgumentError('Output directory must be new or empty.');
  }
  directory.createSync(recursive: true);
  final root = directory.absolute.path;
  final measurementTool = '$root/measure';
  final measureCompile = await Process.run('g++', [
    '-std=c++17',
    '-O2',
    '${Directory.current.path}/tool/benchmarks/memory_benchmark_measure.cpp',
    '-o',
    measurementTool,
  ]);
  if (measureCompile.exitCode != 0) {
    throw StateError('Measurement helper compilation failed: '
        '${measureCompile.stdout}\n${measureCompile.stderr}');
  }
  final results = File('$root/results.jsonl').openWrite();
  var failures = 0;
  Future<Map<String, Object?>> execute(
      List<String> command, String name, String cwd) async {
    final metric = '$cwd/$name.time.json';
    final watch = Stopwatch()..start();
    final process = await Process.run(
        timeoutExecutable,
        [
          '--signal=TERM',
          '--kill-after=5',
          '$seconds',
          measurementTool,
          metric,
          if (Platform.isMacOS) ...[
            '--rss-limit-mib',
            '$memoryMiB',
          ] else ...[
            'bash',
            '-c',
            r'ulimit -v "$1" || exit 1; shift; exec "$@"',
            'benchmark',
            '${memoryMiB * 1024}',
          ],
          ...command,
        ],
        workingDirectory: cwd);
    final stdout = process.stdout as String;
    final stderr = process.stderr as String;
    File('$cwd/$name.stdout').writeAsStringSync(stdout);
    File('$cwd/$name.stderr').writeAsStringSync(stderr);
    final measured = <String, Object?>{};
    if (File(metric).existsSync()) {
      for (final line in File(metric).readAsLinesSync()) {
        if (line.startsWith('{')) {
          measured.addAll(Map<String, Object?>.from(jsonDecode(line) as Map));
        }
      }
    }
    return {
      'status': process.exitCode == 0
          ? 'ok'
          : process.exitCode == 124
              ? 'timeout'
              : 'failed',
      'exit_code': process.exitCode,
      'elapsed_s': watch.elapsedMicroseconds / 1e6,
      ...measured,
      if (process.exitCode != 0) 'error': '$stdout\n$stderr',
      'stdout': stdout,
    };
  }

  void record(Map<String, Object?> row) {
    if (row['status'] == 'failed' || row['status'] == 'timeout') {
      failures++;
    }
    results.writeln(jsonEncode(row));
    // Machine-readable progress is also useful for long bounded sweeps.
    // ignore: avoid_print
    print(jsonEncode(row));
  }

  final executable = '$root/worker';
  final compilation = await execute([
    Platform.resolvedExecutable,
    'compile',
    'exe',
    '${Directory.current.path}/tool/benchmarks/memory_benchmark.dart',
    '-o',
    executable,
  ], 'dart_aot_compile', root);
  record({'stage': 'common_dart_aot_compile', ...compilation});
  if (compilation['status'] != 'ok') {
    await results.close();
    throw StateError(
        'Dart benchmark worker compilation failed: ${compilation['error']}');
  }
  final versions = <String, Object?>{};
  for (final command in [
    ['dart', '--version'],
    ['g++', '--version'],
    ['iverilog', '-V'],
    ['uname', '-a'],
    ['git', 'rev-parse', 'HEAD'],
    ['git', 'status', '--porcelain'],
    if (Platform.isMacOS)
      ['sysctl', '-n', 'machdep.cpu.brand_string']
    else
      ['lscpu'],
  ]) {
    final version = await Process.run(command.first, command.skip(1).toList());
    versions[command.join(' ')] = {
      'exit_code': version.exitCode,
      'stdout': version.stdout as String,
      'stderr': version.stderr as String,
    };
  }
  File('$root/environment.json')
      .writeAsStringSync(const JsonEncoder.withIndent('  ').convert({
    'started_at': DateTime.now().toUtc().toIso8601String(),
    'sizes': sizes,
    'families': families,
    'cycles': cycles,
    'repeats': repeats,
    'timeout_seconds': seconds,
    'memory_limit_mib': memoryMiB,
    'memory_limit_policy': Platform.isMacOS
        ? 'sampled_process_group_rss'
        : 'virtual_address_space',
    'versions': versions,
    'native_compiler': 'g++ -std=c++17 -O2 -lsystemc',
    'dart_execution': 'AOT executable (common compilation reported separately)',
  }));
  for (final family in families) {
    for (final size in sizes) {
      final cwd = '$root/${family}_$size';
      Directory(cwd).createSync();
      final base = <String, Object?>{
        'family': family,
        'size': size,
        'data_width': 32,
        'cycles': cycles + size + 2,
        'repeats': repeats,
      };
      List<String> worker(String kind, String mode, {bool create = false}) => [
            executable,
            '--worker',
            '--family=$family',
            '--size=$size',
            '--cycles=${cycles + size + 2}',
            '--kind=$kind',
            '--mode=$mode',
            '--directory=$cwd',
            if (create) '--create-reference',
          ];
      // The software reference is constructed from the existing component, not
      // a replacement handwritten solely for the benchmark.
      final reference = await execute(
          worker('model', 'simulate', create: true), 'reference', cwd);
      reference.remove('stdout');
      record({...base, 'stage': 'reference', ...reference});
      if (reference['status'] != 'ok') {
        continue;
      }
      for (var trial = 0; trial < repeats; trial++) {
        final run = await execute(
            worker('model', 'simulate'), 'rohd_model_$trial', cwd);
        final text = run.remove('stdout')! as String;
        final detail = run['status'] == 'ok'
            ? Map<String, Object?>.from(jsonDecode(text) as Map)
            : <String, Object?>{};
        record({
          ...base,
          'stage': 'simulate',
          'backend': 'rohd_model',
          'trial': trial,
          ...run,
          ...detail
        });
        if (run['status'] != 'ok') {
          break;
        }
      }
      for (final kind in ['baseline', 'model', 'rtl']) {
        final emission = await execute(worker(kind, 'emit'), 'emit_$kind', cwd);
        final text = emission.remove('stdout')! as String;
        final metadata = emission['status'] == 'ok'
            ? Map<String, Object?>.from(jsonDecode(text) as Map)
            : <String, Object?>{};
        record({
          ...base,
          'stage': 'export',
          'backend': 'rohd_$kind',
          ...emission,
          ...metadata
        });
        if (emission['status'] != 'ok') {
          continue;
        }
        if (metadata['has_rtl'] == false && kind == 'rtl') {
          record({
            ...base,
            'stage': 'simulate',
            'backend': 'rohd_rtl',
            'status': 'unsupported',
            'reason': 'No cycle-equivalent RTL for this concurrent protocol.'
          });
          continue;
        }
        if (kind == 'rtl' || kind == 'baseline') {
          for (var trial = 0; trial < repeats; trial++) {
            final run = await execute(
                worker(kind, 'simulate'), 'rohd_${kind}_$trial', cwd);
            final text = run.remove('stdout')! as String;
            record({
              ...base,
              'stage': kind == 'baseline' ? 'baseline' : 'simulate',
              'backend': 'rohd_$kind',
              'trial': trial,
              ...run,
              if (run['status'] == 'ok')
                ...Map<String, Object?>.from(jsonDecode(text) as Map)
            });
            if (run['status'] != 'ok') {
              break;
            }
          }
        }
        for (final backend in ['verilog', 'systemc']) {
          final label = '${backend}_$kind';
          if (metadata[backend] != true) {
            record({
              ...base,
              'stage': 'simulate',
              'backend': label,
              'status': 'unsupported',
              'reason': metadata['${backend}_reason'] ??
                  'No advertised matching backend.'
            });
            continue;
          }
          final command = backend == 'verilog'
              ? [
                  'iverilog',
                  '-g2012',
                  '-s',
                  'bench',
                  '-o',
                  '$label.bin',
                  '$label.sv'
                ]
              : [
                  'g++',
                  '-std=c++17',
                  ...homebrewSystemCArguments(),
                  '-O2',
                  '$label.cpp',
                  '-lsystemc',
                  '-o',
                  '$label.bin'
                ];
          final compile = await execute(command, 'compile_$label', cwd);
          compile.remove('stdout');
          record({
            ...base,
            'stage': kind == 'baseline' ? 'baseline_compile' : 'compile',
            'backend': label,
            ...compile
          });
          if (compile['status'] != 'ok') {
            continue;
          }
          for (var trial = 0; trial < repeats; trial++) {
            final run = await execute(
                backend == 'verilog' ? ['vvp', '$label.bin'] : ['./$label.bin'],
                '${label}_$trial',
                cwd);
            final text = run.remove('stdout')! as String;
            final json = text
                .split('\n')
                .where((line) => line.startsWith('{"simulation_us"'))
                .toList();
            if (run['status'] == 'ok' && json.length != 1) {
              throw StateError('Missing benchmark result from $label: $text');
            }
            record({
              ...base,
              'stage': kind == 'baseline' ? 'baseline' : 'simulate',
              'backend': label,
              'trial': trial,
              ...run,
              if (run['status'] == 'ok')
                ...Map<String, Object?>.from(jsonDecode(json.single) as Map)
            });
            if (run['status'] != 'ok') {
              break;
            }
          }
        }
      }
    }
  }
  await results.close();
  _summarize(root);
  if (failures != 0) {
    stderr.writeln('$failures benchmark stages failed; inspect results.jsonl.');
    return 1;
  }
  return 0;
}

void _summarize(String directory, {String? outputPath}) {
  final rows = File('$directory/results.jsonl')
      .readAsLinesSync()
      .map((line) => Map<String, Object?>.from(jsonDecode(line) as Map))
      .toList();
  final groups = <String, List<Map<String, Object?>>>{};
  for (final row in rows) {
    if (row['stage'] != 'simulate' || row['status'] != 'ok') {
      continue;
    }
    final key = '${row['family']},${row['size']},${row['backend']}';
    groups.putIfAbsent(key, () => []).add(row);
  }
  num? median(List<Map<String, Object?>> samples, String field) {
    final values = samples.map((row) => row[field]).whereType<num>().toList()
      ..sort();
    if (values.isEmpty) {
      return null;
    }
    final middle = values.length ~/ 2;
    return values.length.isOdd
        ? values[middle]
        : (values[middle - 1] + values[middle]) / 2;
  }

  num? scaled(List<Map<String, Object?>> samples, String field, num factor) {
    final value = median(samples, field);
    return value == null ? null : value * factor;
  }

  final csv = StringBuffer(
      'family,size,backend,trials,cycles,wall_ms,wall_min_ms,wall_max_ms,'
      'peak_rss_mib,construction_ms,build_ms,simulation_ms,'
      'compile_wall_ms,compile_peak_rss_mib,baseline_trials,baseline_status,'
      'baseline_wall_ms,wall_delta_ms,baseline_peak_rss_mib,'
      'peak_rss_delta_mib\n');
  for (final entry in groups.entries) {
    final sample = entry.value.first;
    final compile = rows
        .where((row) =>
            row['stage'] == 'compile' &&
            row['family'] == sample['family'] &&
            row['size'] == sample['size'] &&
            row['backend'] == sample['backend'] &&
            row['status'] == 'ok')
        .toList();
    final walls = entry.value.map((row) => row['wall_s']! as num).toList()
      ..sort();
    final runtime = (sample['backend']! as String).split('_').first;
    final baseline = rows
        .where((row) =>
            row['stage'] == 'baseline' &&
            row['family'] == sample['family'] &&
            row['size'] == sample['size'] &&
            row['cycles'] == sample['cycles'] &&
            row['backend'] == '${runtime}_baseline')
        .toList();
    final successful = baseline.where((row) => row['status'] == 'ok').toList();
    final baselineStatus = baseline.isEmpty
        ? 'unavailable'
        : successful.length == baseline.length &&
                successful.length == (sample['repeats'] ?? entry.value.length)
            ? 'ok'
            : 'incomplete';
    final baselineWall =
        baselineStatus == 'ok' ? scaled(successful, 'wall_s', 1000) : null;
    final baselineRss = baselineStatus == 'ok'
        ? scaled(successful, 'peak_rss_kib', 1 / 1024)
        : null;
    String number(num? value) => value?.toStringAsFixed(4) ?? '';
    csv.writeln([
      entry.key,
      entry.value.length,
      sample['cycles'],
      number(median(entry.value, 'wall_s')! * 1000),
      number(walls.first * 1000),
      number(walls.last * 1000),
      number(median(entry.value, 'peak_rss_kib')! / 1024),
      number(scaled(entry.value, 'construction_us', 0.001)),
      number(scaled(entry.value, 'build_us', 0.001)),
      number(scaled(entry.value, 'simulation_us', 0.001)),
      number(scaled(compile, 'wall_s', 1000)),
      number(scaled(compile, 'peak_rss_kib', 1 / 1024)),
      successful.length,
      baselineStatus,
      number(baselineWall),
      number(baselineWall == null
          ? null
          : median(entry.value, 'wall_s')! * 1000 - baselineWall),
      number(baselineRss),
      number(baselineRss == null
          ? null
          : median(entry.value, 'peak_rss_kib')! / 1024 - baselineRss),
    ].join(','));
  }
  final file = File(outputPath ?? '$directory/summary.csv');
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(csv.toString());
}

Future<void> _worker(List<String> args) async {
  final family = _option(args, 'family', 'fifo');
  final size = int.parse(_option(args, 'size', '16'));
  final cycles = int.parse(_option(args, 'cycles', '1000'));
  final kind = _option(args, 'kind', 'model');
  final directory = _option(args, 'directory', '.');
  final initialRss = ProcessInfo.currentRss;
  final watch = Stopwatch()..start();
  final device = kind == 'baseline'
      ? EmptyMemoryBenchmarkCase(Map<String, Object?>.from(
          jsonDecode(File('$directory/boundary.json').readAsStringSync())
              as Map))
      : _make(family, size, kind == 'model');
  final construction = watch.elapsedMicroseconds;
  final constructedRss = ProcessInfo.currentRss;
  watch.reset();
  await device.build();
  final build = watch.elapsedMicroseconds;
  final builtRss = ProcessInfo.currentRss;
  if (_option(args, 'mode', 'simulate') == 'emit') {
    watch.reset();
    final details = _emit(device, kind, directory, cycles * 3);
    // The worker's public result is machine-readable benchmark data.
    // ignore: avoid_print
    print(jsonEncode({
      'construction_us': construction,
      'build_us': build,
      'export_us': watch.elapsedMicroseconds,
      ...details
    }));
    return;
  }
  if (!device.hasRtl && kind == 'rtl') {
    throw UnsupportedError('No matching RTL protocol.');
  }
  final reference =
      File('$directory/${kind == 'baseline' ? 'baseline' : 'reference'}.mem');
  final creating = args.contains('--create-reference');
  final expected = creating ? <String>[] : reference.readAsLinesSync();
  final frames = <Map<String, int>>[];
  if (creating) {
    for (var cycle = 0; cycle < cycles; cycle++) {
      final controls = device.stimulus(cycle, size);
      for (var phase = 0; phase < 3; phase++) {
        frames.add({...controls, ...device.clockValues(cycle, phase)});
      }
    }
  } else {
    final width = device.inputs.values.fold(0, (a, v) => a + v.width);
    for (final row in File('$directory/inputs.mem').readAsLinesSync()) {
      if (row.length != width || !RegExp(r'^[01]+$').hasMatch(row)) {
        throw FormatException('Invalid recorded benchmark input.', row);
      }
      var offset = 0;
      frames.add({
        for (final entry in device.inputs.entries)
          entry.key: int.parse(
              row.substring(offset, offset += entry.value.width),
              radix: 2)
      });
    }
    if (frames.length != cycles * 3 || expected.length != frames.length) {
      throw StateError('Recorded benchmark vector count mismatch.');
    }
  }
  final inputRows = <String>[];
  final outputRows = <String>[];
  var checksum = 0;
  watch.reset();
  for (final (index, frame) in frames.indexed) {
    var done = false;
    Simulator.registerAction(Simulator.time + 1, () {
      device.validateFrame(frame);
      for (final entry in device.inputs.entries) {
        final value = frame[entry.key];
        if (value == null) {
          throw StateError('Missing stimulus for ${entry.key}');
        }
        entry.value.put(value);
      }
      done = true;
    });
    while (!done) {
      await Simulator.tick();
    }
    final sample = device.sample().join();
    if (!creating && index >= 6 && expected[index] != sample) {
      throw StateError('$family $kind mismatch frame $index: '
          'expected ${expected[index]}, got $sample');
    }
    if (index >= 6) {
      for (final char in sample.codeUnits) {
        checksum = ((checksum * 33) ^ char) & 0x7fffffff;
      }
    }
    if (creating) {
      inputRows.add(device.inputs.entries
          .map((entry) => frame[entry.key]!
              .toRadixString(2)
              .padLeft(entry.value.width, '0'))
          .join());
      outputRows.add(sample);
    }
  }
  final simulation = watch.elapsedMicroseconds;
  final rss = ProcessInfo.maxRss;
  if (creating) {
    reference.writeAsStringSync('${outputRows.join('\n')}\n');
    File('$directory/inputs.mem')
        .writeAsStringSync('${inputRows.join('\n')}\n');
    File('$directory/boundary.json').writeAsStringSync(jsonEncode({
      'inputs': {
        for (final entry in device.inputs.entries) entry.key: entry.value.width
      },
      'outputs': {
        for (final entry in device.outputs.entries) entry.key: entry.value.width
      },
      'output_validity': device.outputValidity,
    }));
    final width = device.outputs.values.fold(0, (a, v) => a + v.width);
    File('$directory/baseline.mem')
        .writeAsStringSync('${'0' * width}\n' * frames.length);
  }
  await Simulator.reset();
  // The worker's public result is machine-readable benchmark data.
  // ignore: avoid_print
  print(jsonEncode({
    'construction_us': construction,
    'build_us': build,
    'simulation_us': simulation,
    'process_peak_rss_bytes': rss,
    'initial_rss_bytes': initialRss,
    'constructed_rss_bytes': constructedRss,
    'built_rss_bytes': builtRss,
    'checksum': checksum,
    'frames_checked': frames.length - 6
  }));
}

Map<String, Object?> _emit(
    MemoryBenchmarkCase device, String kind, String directory, int frames) {
  if (!device.hasRtl && kind == 'rtl') {
    return {'has_rtl': false};
  }
  String? verilog;
  String? systemc;
  String? systemcReason;
  var nativeName = 'MemoryModel';
  if (kind == 'rtl' || kind == 'baseline') {
    verilog = device.dumpSystemVerilog();
    nativeName = device.definitionName;
    // Structural SystemC uses a different two-state boundary. Keep this sweep
    // four-state throughout instead of silently changing unknown semantics.
    if (kind == 'baseline') {
      systemc = _emptySystemC(device, nativeName);
    } else {
      systemcReason = 'Structural exporter has a two-state boundary; this '
          'four-state sweep measures the standalone behavioral SystemC model.';
    }
  } else {
    final candidate = device.modelCandidate;
    if (candidate == null) {
      throw StateError('Missing model candidate.');
    }
    verilog = generateModelSystemVerilog(candidate, nativeName);
    systemc = candidate is ComponentModel
        ? candidate.generateSystemC(className: nativeName)
        : generateModelSystemC(candidate, nativeName);
  }
  if (verilog != null) {
    File('$directory/verilog_$kind.sv').writeAsStringSync(
        '$verilog\n${_verilogBench(device, kind, nativeName, frames)}');
  }
  if (systemc != null) {
    File('$directory/systemc_$kind.h').writeAsStringSync(systemc);
    File('$directory/systemc_$kind.cpp')
        .writeAsStringSync(_systemCBench(device, kind, nativeName, frames));
  }
  return {
    'has_rtl': device.hasRtl,
    'verilog': verilog != null,
    'systemc': systemc != null,
    if (systemcReason != null) 'systemc_reason': systemcReason,
    'source_bytes': (verilog?.length ?? 0) + (systemc?.length ?? 0)
  };
}

String _emptySystemC(MemoryBenchmarkCase device, String name) {
  String type(int width) => width == 1 ? 'sc_logic' : 'sc_lv<$width>';
  return '''
#include <systemc>
using namespace sc_core; using namespace sc_dt;
SC_MODULE($name) {
  ${device.inputs.entries.map((e) => 'sc_in<${type(e.value.width)}> ${e.key}{"${e.key}"};').join('\n  ')}
  ${device.outputs.entries.map((e) => 'sc_out<${type(e.value.width)}> ${e.key}{"${e.key}"};').join('\n  ')}
  void initialize_outputs() {
    ${device.outputs.entries.map((e) => '${e.key}.write(${e.value.width == 1 ? 'SC_LOGIC_0' : '"0"'});').join('\n    ')}
  }
  SC_CTOR($name) { SC_METHOD(initialize_outputs); }
};
''';
}

String _svSample(MemoryBenchmarkCase device, String name) {
  final valid = device.outputValidity[name];
  if (valid == null) {
    return name;
  }
  final negative = valid.startsWith('!');
  return '(${negative ? valid.substring(1) : valid} === '
      "1'b${negative ? 0 : 1} ? $name : ${device.output(name).width}'b0)";
}

String _verilogBench(
    MemoryBenchmarkCase d, String kind, String nativeName, int frames) {
  final inputWidth = d.inputs.values.fold(0, (a, v) => a + v.width);
  final outputWidth = d.outputs.values.fold(0, (a, v) => a + v.width);
  final inputs = kind == 'rtl'
      ? {for (final name in d.inputs.keys) name: name}
      : d.modelInputs;
  final outputs = kind == 'rtl'
      ? {for (final name in d.outputs.keys) name: name}
      : d.modelOutputs;
  return '''
module bench;
  ${d.inputs.entries.map((e) => 'reg [${e.value.width - 1}:0] ${e.key};').join('\n  ')}
  ${d.outputs.entries.map((e) => 'wire [${e.value.width - 1}:0] ${e.key};').join('\n  ')}
  $nativeName dut(${[
    ...inputs.entries,
    ...outputs.entries
  ].map((e) => '.${e.key}(${e.value})').join(',')});
  reg [${inputWidth - 1}:0] vectors[0:${frames - 1}];
  reg [${outputWidth - 1}:0] expected[0:${frames - 1}];
  wire [${outputWidth - 1}:0] observed={${d.outputs.keys.map((n) => _svSample(d, n)).join(',')}};
  integer i;
  initial begin
    \$readmemb("inputs.mem",vectors);
    \$readmemb("${kind == 'baseline' ? 'baseline' : 'reference'}.mem",expected);
    for(i=0;i<$frames;i=i+1) begin
      {${d.inputs.keys.join(',')}}=vectors[i];
      #1;
      if(i>=6 && observed !== expected[i])
        \$fatal(1,"Mismatch frame %0d expected %b observed %b",i,expected[i],observed);
    end
    \$display("{\\"simulation_us\\":null,\\"frames_checked\\":${frames - 6}}");
    \$finish;
  end
endmodule
''';
}

String _systemCBench(
    MemoryBenchmarkCase d, String kind, String nativeName, int frames) {
  String type(int width) => width == 1 ? 'sc_logic' : 'sc_lv<$width>';
  var inputOffset = 0;
  final load = StringBuffer();
  final check = StringBuffer();
  for (final e in d.inputs.entries) {
    final value = e.value.width == 1
        ? 'sc_logic(row[$inputOffset])'
        : '${type(e.value.width)}'
            '(row.substr($inputOffset,${e.value.width}).c_str())';
    load.writeln('v_${e.key}.push_back($value);');
    inputOffset += e.value.width;
  }
  for (final e in d.outputs.entries) {
    final value = e.value.width == 1
        ? 'std::string(1,${e.key}.read().to_char())'
        : '${e.key}.read().to_string()';
    final valid = d.outputValidity[e.key];
    final negative = valid?.startsWith('!') ?? false;
    final validity = negative ? valid!.substring(1) : valid;
    final gated = valid == null
        ? value
        : '($validity.read()==SC_LOGIC_${negative ? 0 : 1} ? '
            "$value : std::string(${e.value.width},'0'))";
    check.writeln('observed+=$gated;');
  }
  return '''
#include "systemc_$kind.h"
#include <chrono>
#include <fstream>
#include <iostream>
#include <vector>
#include <algorithm>
using namespace sc_core; using namespace sc_dt;
int sc_main(int,char**) {
  ${[
    ...d.inputs.entries,
    ...d.outputs.entries
  ].map((e) => 'sc_signal<${type(e.value.width)}> ${e.key};').join('\n  ')}
  ${d.inputs.entries.map((e) => 'std::vector<${type(e.value.width)}> v_${e.key};').join('\n  ')}
  $nativeName dut("dut");
  ${[
    ...d.modelInputs.entries,
    ...d.modelOutputs.entries
  ].map((e) => 'dut.${e.key}(${e.value});').join('\n  ')}
  std::ifstream input("inputs.mem"), reference("${kind == 'baseline' ? 'baseline' : 'reference'}.mem");
  if(!input || !reference) return 2;
  std::vector<std::string> expected;
  std::string row;
  while(input>>row) {
    if(row.size()!=$inputOffset) return 3;
    $load
  }
  while(reference>>row) {
    std::transform(row.begin(),row.end(),row.begin(),::toupper);
    expected.push_back(row);
  }
  if(expected.size()!=$frames || v_${d.inputs.keys.first}.size()!=$frames) return 4;
  const auto start=std::chrono::steady_clock::now();
  for(int i=0;i<$frames;++i) {
    ${d.inputs.keys.map((n) => '$n.write(v_$n[i]);').join('\n    ')}
    sc_start(1,SC_NS);
    std::string observed;
    $check
    if(i>=6 && observed!=expected[i]) {
      std::cerr << "Mismatch frame " << i << " expected " << expected[i]
                << " observed " << observed << "\\n"; return 5;
    }
  }
  const auto us=std::chrono::duration_cast<std::chrono::microseconds>(
      std::chrono::steady_clock::now()-start).count();
  std::cout << "{\\"simulation_us\\":" << us
            << ",\\"frames_checked\\":${frames - 6}}\\n";
  return 0;
}
''';
}
