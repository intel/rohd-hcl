// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// cache_model_backend_test.dart
// Whole-cache execution and image equivalence across simulation backends.
//
// 2026 November 13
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

class _Rig {
  final clk = Logic()..put(0);
  final reset = Logic()..put(1);
  final int addressWidth;
  final int dataWidth;
  final int ways;
  final int latency;
  final int operations;
  final int maxOutstanding;
  final bool serialized;
  late final backing = CacheModelBackingStore(
      addrWidth: addressWidth, dataWidth: dataWidth, metadataWidth: 3);
  late final ports = [
    for (var i = 0; i < 2; i++)
      CacheTransactionPort<Logic, Logic, Logic, Logic>(
        addrWidth: addressWidth,
        tokenWidth: 4,
        operationWidth: 4,
        dataSchema: Logic(width: dataWidth),
        writeMaskWidth: dataWidth ~/ 8,
        lineMetadataSchema: Logic(width: 3),
        contextSchema: Logic(width: 3),
        resultSchema: Logic(width: 2),
      )
  ];
  late final cache = serialized
      ? CacheModel<Logic, Logic, Logic, Logic>.serialized(
          clk: clk,
          reset: reset,
          ports: ports,
          setCount: 2,
          waysPerSet: ways,
          backingStore: backing,
          dataReadLatency: latency,
          backingReadLatency: operations,
        )
      : CacheModel<Logic, Logic, Logic, Logic>(
          clk: clk,
          reset: reset,
          ports: ports,
          setCount: 2,
          waysPerSet: ways,
          maxOutstanding: maxOutstanding,
          operationsPerCycle: operations,
          operationLatency: latency,
          backingStore: backing,
        );
  _Rig(
      {this.addressWidth = 8,
      this.dataWidth = 16,
      this.ways = 1,
      this.latency = 1,
      this.operations = 2,
      this.maxOutstanding = 6,
      this.serialized = false});

  Future<void> action(void Function() fn) async {
    var done = false;
    Simulator.registerAction(Simulator.time + 1, () {
      fn();
      done = true;
    });
    while (!done) {
      await Simulator.tick();
    }
  }

  Future<void> pulse() async {
    await action(() => clk.put(1));
    await action(() => clk.put(0));
  }

  Future<void> initialize() async {
    await cache.build();
    for (final port in ports) {
      port.requests.valid.put(0);
      port.requests.data.put(0);
      port.responses.ready.put(0);
      port.evictions.ready.put(0);
    }
    await pulse();
    await action(() => reset.put(0));
    for (var s = 0; s < 2; s++) {
      for (var w = 0; w < ways; w++) {
        cache.poke(BigInt.from(w * 2 + s),
            data: LogicValue.ofInt(0x1234 + w, dataWidth),
            metadata: LogicValue.ofInt(s + w, 3));
      }
    }
    for (var i = 0; i < 16; i++) {
      backing.write(BigInt.from(i),
          data: LogicValue.ofInt(i * 193, dataWidth),
          metadata: LogicValue.ofInt(i % 8, 3));
    }
    if (addressWidth > 64) {
      backing.write((BigInt.one << 75) + BigInt.one,
          data: LogicValue.ofString('10xz${'01' * ((dataWidth - 4) ~/ 2)}'),
          metadata: LogicValue.ofInt(5, 3));
    }
  }

  Map<String, LogicValue> inputs() => {
        for (final entry in cache.inputs.entries)
          if (entry.key != 'clk') entry.key: entry.value.value,
      };

  String trace(int index) {
    final values = <String>[];
    for (final output in cache.outputs.entries) {
      var value = output.value.value;
      final response = output.key.endsWith('cache_response');
      final eviction = output.key.endsWith('cache_eviction');
      if (response || eviction) {
        final prefix = output.key.split('_').take(2).join('_');
        final valid = cache
            .output('${prefix}_${response ? 'response' : 'eviction'}_valid')
            .value;
        if (valid != LogicValue.one) {
          value = LogicValue.ofInt(0, value.width);
        }
      }
      values.add(MemoryValueCodec.binary(value).toLowerCase());
    }
    return 'v $index ${values.join(' ')}';
  }

  void request(int p, int op, BigInt address, int token,
      {int value = 0, LogicValue? data, LogicValue? mask}) {
    final port = ports[p];
    port.requests.valid.put(1);
    port.requests.data.operation.put(op);
    port.requests.data.address.put(address);
    port.requests.data.token.put(token);
    port.requests.data.data.put(data ?? LogicValue.ofInt(value, dataWidth));
    port.requests.data.writeMask
        .put(mask ?? LogicValue.filled(dataWidth ~/ 8, LogicValue.one));
    port.requests.data.lineMetadata.put((token + 1) % 8);
    port.requests.data.context.put(token % 8);
  }
}

void main() {
  tearDown(Simulator.reset);

  test('serialized Verilog validates and restores execution images', () async {
    if (!SimCompare.canRunIcarus()) {
      return;
    }
    final rig = _Rig(serialized: true);
    await rig.initialize();
    final image = rig.cache
        .portableExecutionImage(format: CacheExecutionImageFormat.stream);
    final tokens = image.trim().split(RegExp(r'\s+'));
    tokens[3] = '1';
    final verilog = generateModelSystemVerilog(rig.cache, 'CacheModel')!;
    final dir =
        await Directory.systemTemp.createTemp('cache_serialized_image_');
    try {
      await File('${dir.path}/input.txt').writeAsString(image);
      await File('${dir.path}/bad.txt').writeAsString(tokens.join('\n'));
      await File('${dir.path}/test.sv').writeAsString('''
$verilog
module tb;
  reg clk=0;
  CacheModel dut(.clk(clk));
  initial begin
    #1;
    if (\$test\$plusargs("bad")) dut.load_execution("bad.txt");
    else dut.load_execution("input.txt");
    dut.save_execution("output.txt");
    \$finish;
  end
endmodule
''');
      final compile = await Process.run(
          'iverilog', ['-g2012', '-s', 'tb', '-o', 'test.vvp', 'test.sv'],
          workingDirectory: dir.path);
      expect(compile.exitCode, 0,
          reason: '${compile.stdout}\n${compile.stderr}');
      final run =
          await Process.run('vvp', ['test.vvp'], workingDirectory: dir.path);
      expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
      final output = await File('${dir.path}/output.txt').readAsString();
      expect(output.toLowerCase().trim().split(RegExp(r'\s+')),
          image.toLowerCase().trim().split(RegExp(r'\s+')));
      final bad = await Process.run('vvp', ['test.vvp', '+bad'],
          workingDirectory: dir.path);
      expect(bad.exitCode, isNot(0), reason: '${bad.stdout}\n${bad.stderr}');
      expect(bad.stdout, contains('Cache integer out of range'));
    } finally {
      await dir.delete(recursive: true);
    }
  });

  for (final eligibility in [false, true]) {
    test('rejects imported cache cycle overflow eligibility=$eligibility',
        () async {
      final errors = <Object>[];
      await runZonedGuarded(() async {
        final rig = _Rig(latency: 2);
        await rig.initialize();
        final tokens = rig.cache
            .portableExecutionImage(format: CacheExecutionImageFormat.stream)
            .trim()
            .split(RegExp(r'\s+'));
        tokens[3] = eligibility ? '9223372036854775806' : '9223372036854775807';
        rig.cache.restorePortableExecutionImage(tokens.join('\n'));
        if (eligibility) {
          await rig.action(() => rig.request(0, 0, BigInt.zero, 0));
        }
        await rig.action(() => rig.clk.put(1));
      }, (error, stack) => errors.add(error));
      expect(errors, hasLength(1));
      expect(
          errors.single,
          isA<StateError>().having(
              (error) => error.message, 'message', contains('overflow')));
    });
  }

  test('preserves signed64 cache cycles in JSON execution images', () async {
    final rig = _Rig(latency: 2);
    await rig.initialize();
    final stream = rig.cache
        .portableExecutionImage(format: CacheExecutionImageFormat.stream)
        .trim()
        .split(RegExp(r'\s+'));
    stream[3] = '9223372036854775807';
    rig.cache.restorePortableExecutionImage(stream.join('\n'));

    final json = rig.cache.portableExecutionImage();
    expect(json, contains('"RHCL_CACHE_EXEC_V2"'));
    expect(json, contains('"9223372036854775807"'));
    rig.cache.restorePortableExecutionImage(json);
    expect(rig.cache.portableExecutionImage(), json);
  });

  for (final (wide, serialized, latency) in [
    (false, false, 1),
    (true, false, 2),
    (false, true, 0),
    (false, true, 1),
    (true, true, 2),
  ]) {
    test('cache backend replay wide=$wide serialized=$serialized L$latency',
        timeout: const Timeout(Duration(minutes: 3)), () async {
      // For serialized timing, latency and operations are the data-array
      // and backing read latencies.
      final rig = _Rig(
          addressWidth: wide ? 80 : 8,
          dataWidth: wide ? 72 : 16,
          ways: wide ? 3 : 1,
          latency: latency,
          operations: wide ? 1 : 2,
          maxOutstanding: wide && !serialized ? 1 << 30 : 6,
          serialized: serialized);
      await rig.initialize();
      final stream = rig.cache
          .portableExecutionImage(format: CacheExecutionImageFormat.stream);
      await rig.action(() => rig.clk.put(1));
      final highStream = rig.cache
          .portableExecutionImage(format: CacheExecutionImageFormat.stream);
      await rig.action(() => rig.clk.put(0));
      rig.cache.restorePortableExecutionImage(stream);
      expect(
          rig.cache
              .portableExecutionImage(format: CacheExecutionImageFormat.stream),
          stream);
      final json = rig.cache.portableExecutionImage();
      final invalidImages = _invalidStreams(rig, stream);
      for (final invalid in invalidImages) {
        expect(() => rig.cache.restorePortableExecutionImage(invalid),
            throwsA(anyOf(isA<FormatException>(), isA<StateError>())));
        expect(rig.cache.portableExecutionImage(), json);
      }
      final steps = <Map<String, LogicValue>>[];
      final expected = <String>[];
      final images = <String>[];
      Future<void> step(void Function() fn) async {
        await rig.action(fn);
        steps.add(rig.inputs());
        await rig.pulse();
        expected.add(rig.trace(expected.length));
        images.add(rig.cache
            .portableExecutionImage(format: CacheExecutionImageFormat.stream));
      }

      // An eviction blocks one set while an independent read completes.
      await step(() {
        rig
          ..request(0, 1, BigInt.from(12), 1, value: 0x9988)
          ..request(1, 4, BigInt.one, 2);
      });
      await step(() {
        for (final port in rig.ports) {
          port.requests.valid.put(0);
        }
      });
      for (var i = 0; i < rig.latency + 2; i++) {
        await step(() {});
      }
      final checkpoint = images.length - 1;
      if (!serialized) {
        expect(rig.ports[0].evictions.valid.value, LogicValue.one);
        expect(rig.ports[1].responses.valid.value, LogicValue.one);
      }
      if (serialized) {
        final tokens = images[checkpoint].trim().split(RegExp(r'\s+'));
        expect(tokens[tokens.length - 18], isNot('0'),
            reason: 'the checkpoint must capture a transaction in progress');
      }
      await step(() {
        // Token reuse must remain blocked through the response transfer edge.
        rig.request(1, 0, BigInt.one, 2);
        rig.ports[1].responses.ready.put(1);
      });
      await step(() {
        rig.ports[1].requests.valid.put(0);
        rig.ports[0].evictions.ready.put(1);
      });
      await step(() => rig.ports[0].responses.ready.put(1));
      final random = Random(82);
      for (var i = 0; i < 65; i++) {
        await step(() {
          for (var p = 0; p < 2; p++) {
            rig.ports[p].requests.valid.put(random.nextInt(2));
            if (rig.ports[p].requests.valid.value == LogicValue.one) {
              final addr = wide && i % 9 == 0
                  ? (BigInt.one << 75) + BigInt.one
                  : BigInt.from(random.nextInt(16));
              rig.request(p, i % 7, addr, random.nextInt(8),
                  value: random.nextInt(65536),
                  data: i % 11 == 0
                      ? LogicValue.ofString(
                          '10xz${'01' * ((rig.dataWidth - 4) ~/ 2)}')
                      : null,
                  mask: i % 7 == 0
                      ? LogicValue.filled(rig.dataWidth ~/ 8, LogicValue.x)
                      : null);
            }
            rig.ports[p].responses.ready.put(random.nextInt(2));
            rig.ports[p].evictions.ready.put(random.nextInt(2));
          }
          if (i == 40) {
            rig.reset.put(1);
          }
          if (i == 41) {
            rig.reset.put(0);
          }
        });
      }
      if (!canRunSystemC()) {
        return;
      }
      final dir = await Directory.systemTemp.createTemp('cache_backends_');
      try {
        await File('${dir.path}/input.txt').writeAsString(stream);
        await File('${dir.path}/high.txt').writeAsString(highStream);
        await File('${dir.path}/checkpoint.txt')
            .writeAsString(images[checkpoint]);
        final systemc = generateModelSystemC(rig.cache, 'CacheModel');
        expect(systemc, isNotNull);
        await File('${dir.path}/model.h').writeAsString(systemc!);
        await File('${dir.path}/test.cpp')
            .writeAsString(_systemCBench(rig, steps, checkpoint));
        final compile = await Process.run(
            'g++',
            [
              '-std=c++17',
              ...systemCHeaderArguments,
              'test.cpp',
              '-lsystemc',
              '-o',
              'test'
            ],
            workingDirectory: dir.path);
        expect(compile.exitCode, 0,
            reason: '${compile.stdout}\n${compile.stderr}');
        final run = await Process.run('./test', [], workingDirectory: dir.path);
        expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
        expect(_trace(run.stdout as String), expected);
        final returned = await File('${dir.path}/output.txt').readAsString();
        rig.cache.restorePortableExecutionImage(returned);
        expect(
            rig.cache
                .portableExecutionImage(
                    format: CacheExecutionImageFormat.stream)
                .toLowerCase(),
            images.last.toLowerCase());
        final replay =
            await Process.run('./test', ['replay'], workingDirectory: dir.path);
        expect(replay.exitCode, 0,
            reason: '${replay.stdout}\n${replay.stderr}');
        expect(_trace(replay.stdout as String),
            expected.skip(checkpoint + 1).toList());
        final verilog = generateModelSystemVerilog(rig.cache, 'CacheModel');
        expect(verilog, isNotNull);
        await File('${dir.path}/model.sv').writeAsString(verilog!);
        await File('${dir.path}/test.sv')
            .writeAsString(_verilogBench(rig, steps, checkpoint));
        if (!SimCompare.canRunIcarus()) {
          return;
        }
        final svCompile = await Process.run(
            'iverilog', ['-g2012', '-s', 'tb', '-o', 'test.vvp', 'test.sv'],
            workingDirectory: dir.path);
        expect(svCompile.exitCode, 0,
            reason: '${svCompile.stdout}\n${svCompile.stderr}');
        final svRun =
            await Process.run('vvp', ['test.vvp'], workingDirectory: dir.path);
        expect(svRun.exitCode, 0, reason: '${svRun.stdout}\n${svRun.stderr}');
        expect(_trace(svRun.stdout as String), expected);
        final svImage =
            await File('${dir.path}/verilog_output.txt').readAsString();
        rig.cache.restorePortableExecutionImage(svImage);
        expect(
            rig.cache
                .portableExecutionImage(
                    format: CacheExecutionImageFormat.stream)
                .toLowerCase(),
            images.last.toLowerCase());
        // Continue a stalled SystemC image in Verilog and a Verilog image in
        // SystemC, rather than only testing independent imports from Dart.
        final svReplay = await Process.run('vvp', ['test.vvp', '+replay'],
            workingDirectory: dir.path);
        expect(svReplay.exitCode, 0,
            reason: '${svReplay.stdout}\n${svReplay.stderr}');
        expect(_trace(svReplay.stdout as String),
            expected.skip(checkpoint + 1).toList());
        final svCheckpoint =
            await File('${dir.path}/verilog_checkpoint.txt').readAsString();
        await File('${dir.path}/checkpoint.txt').writeAsString(svCheckpoint);
        final chained =
            await Process.run('./test', ['replay'], workingDirectory: dir.path);
        expect(chained.exitCode, 0,
            reason: '${chained.stdout}\n${chained.stderr}');
        expect(_trace(chained.stdout as String),
            expected.skip(checkpoint + 1).toList());
        for (final (caseIndex, invalid) in invalidImages.indexed) {
          await File('${dir.path}/bad.txt').writeAsString(invalid);
          final cpp = await Process.run('./test', ['badimage'],
              workingDirectory: dir.path);
          expect(cpp.exitCode, 0, reason: '${cpp.stdout}\n${cpp.stderr}');
          final sv = await Process.run('vvp', ['test.vvp', '+badimage'],
              workingDirectory: dir.path);
          expect(sv.exitCode, isNot(0),
              reason: 'Invalid image case $caseIndex\n'
                  '${sv.stdout}\n${sv.stderr}');
        }
        for (final command in [
          ('./test', ['high'], 'output.txt'),
          ('vvp', ['test.vvp', '+high'], 'verilog_output.txt'),
        ]) {
          final high = await Process.run(command.$1, command.$2,
              workingDirectory: dir.path);
          expect(high.exitCode, 0, reason: '${high.stdout}\n${high.stderr}');
          final returnedHigh =
              await File('${dir.path}/${command.$3}').readAsString();
          expect(() => rig.cache.restorePortableExecutionImage(returnedHigh),
              throwsStateError);
          await rig.action(() => rig.clk.put(1));
          rig.cache.restorePortableExecutionImage(returnedHigh);
          expect(
              rig.cache
                  .portableExecutionImage(
                      format: CacheExecutionImageFormat.stream)
                  .toLowerCase(),
              highStream.toLowerCase());
          await rig.action(() => rig.clk.put(0));
        }
        for (final command in [
          ('./test', ['badinput']),
          ('vvp', ['test.vvp', '+badinput']),
          ('vvp', ['test.vvp', '+badphase']),
        ]) {
          final rejected = await Process.run(command.$1, command.$2,
              workingDirectory: dir.path);
          expect(rejected.exitCode, isNot(0),
              reason: '${rejected.stdout}\n${rejected.stderr}');
        }
      } finally {
        await dir.delete(recursive: true);
      }
    });
  }
}

List<String> _trace(Object output) => output
    .toString()
    .split('\n')
    .where((line) => line.startsWith('V '))
    .map((line) => line.toLowerCase())
    .toList();

List<String> _invalidStreams(_Rig rig, String stream) {
  final tokens = stream.trim().split(RegExp(r'\s+'));
  String replace(int index, String value) =>
      ([...tokens]..[index] = value).join('\n');
  final resident = 4 + rig.cache.setCount;
  if (rig.serialized) {
    // The serialized registers end the stream.
    final registers = tokens.length - 18;
    return [
      '$stream extra',
      tokens.take(tokens.length ~/ 2).join('\n'),
      replace(0, 'BAD'),
      replace(1, 'incompatible'),
      replace(2, '2'),
      replace(4, '${rig.ways}'),
      replace(resident, '2'),
      replace(resident + 1, '00'),
      replace(registers, '7'),
      replace(registers + 1, '2'),
      replace(registers + 3, '0${'0' * tokens[registers + 3].length}'),
      replace(registers + 9, '${rig.ways}'),
      replace(registers + 13, '0' * rig.dataWidth),
      replace(registers + 14, '4'),
      replace(registers + 16, '${max(1, rig.latency)}'),
      replace(registers + 17, '${rig.operations + 1}'),
    ];
  }
  return [
    '$stream extra',
    tokens.take(tokens.length ~/ 2).join('\n'),
    replace(0, 'BAD'),
    replace(1, 'incompatible'),
    replace(2, '2'),
    replace(3, '9223372036854775808'),
    replace(3, '01'),
    replace(4, '${rig.ways}'),
    replace(resident, '2'),
    replace(resident + 1, '00'),
    replace(resident + 1, '1'),
    replace(resident + 2, '0'),
    replace(resident + 3, 'zzz'),
    replace(tokens.length - 3, tokens[tokens.length - 6]),
  ];
}

String _systemCBench(
    _Rig rig, List<Map<String, LogicValue>> steps, int checkpoint) {
  final cache = rig.cache;
  String type(int w) => w == 1 ? 'sc_logic' : 'sc_lv<$w>';
  String put(String name, LogicValue value) => value.width == 1
      ? '$name=SC_LOGIC_${MemoryValueCodec.binary(value).toUpperCase()};'
      : '$name=${type(value.width)}("${MemoryValueCodec.binary(value)}");';
  final out = StringBuffer('''
#include "model.h"
#include <fstream>
#include <iostream>
#include <iterator>
using namespace sc_core;
using namespace sc_dt;
int sc_main(int argc,char** argv) {
  const bool high=argc>1 && std::string(argv[1])=="high";
  const bool badinput=argc>1 && std::string(argv[1])=="badinput";
  const bool badimage=argc>1 && std::string(argv[1])=="badimage";
  const bool replay=argc>1 && !high && !badinput && !badimage;
  ${[
    ...cache.inputs.entries,
    ...cache.outputs.entries
  ].map((e) => 'sc_signal<${type(e.value.width)}> ${e.key};').join('\n  ')}
  CacheModel dut("dut");
  ${[
    ...cache.inputs.keys,
    ...cache.outputs.keys
  ].map((n) => 'dut.$n($n);').join('\n  ')}
  auto settle=[] { sc_start(1,SC_NS); };
  clk=SC_LOGIC_0;
  ${rig.inputs().entries.map((e) => put(e.key, LogicValue.ofInt(0, e.value.width))).join('\n  ')}
  settle();
  if(high) { clk=SC_LOGIC_1; settle(); }
  std::ifstream input(high ? "high.txt" :
      (replay ? "checkpoint.txt" : "input.txt"));
  std::string image((std::istreambuf_iterator<char>(input)),{});
  dut.restore_portable_execution_image(image); settle();
  const auto saved=dut.portable_execution_image();
  try { dut.restore_portable_execution_image(saved+" extra"); return 71; }
  catch(const std::invalid_argument&) {}
  if(dut.portable_execution_image()!=saved) return 72;
  if(badimage) {
    std::ifstream bad("bad.txt");
    const std::string invalid((std::istreambuf_iterator<char>(bad)),{});
    try { dut.restore_portable_execution_image(invalid); return 75; }
    catch(const std::logic_error&) {}
    return dut.portable_execution_image()==saved ? 0 : 76;
  }
  std::istringstream tokens(saved); std::string token, wrong_phase;
  for(int index=0;tokens>>token;++index) {
    if(index==2) token=high ? "0" : "1";
    wrong_phase+=token+"\\n";
  }
  try { dut.restore_portable_execution_image(wrong_phase); return 73; }
  catch(const std::logic_error&) {}
  if(dut.portable_execution_image()!=saved) return 74;
  if(badinput) {
    reset=SC_LOGIC_X; settle(); clk=SC_LOGIC_1; settle();
    return 0;
  }
''');
  for (final (i, step) in steps.indexed) {
    out.writeln('  if(!high && (!replay || $i>$checkpoint)) {');
    for (final e in step.entries) {
      out.writeln('    ${put(e.key, e.value)}');
    }
    out
      ..writeln(
          '    settle(); clk=SC_LOGIC_1; settle(); clk=SC_LOGIC_0; settle();')
      ..write('    std::cout << "V $i"');
    for (final e in cache.outputs.entries) {
      final isResponse = e.key.endsWith('cache_response');
      final isEviction = e.key.endsWith('cache_eviction');
      final prefix = e.key.split('_').take(2).join('_');
      final expr = e.value.width == 1
          ? '${e.key}.read().to_char()'
          : '${e.key}.read().to_string()';
      final valid = '${prefix}_${isResponse ? 'response' : 'eviction'}_valid';
      final value = isResponse || isEviction
          ? '($valid.read()==SC_LOGIC_1 ? $expr : '
              "std::string(${e.value.width},'0'))"
          : expr;
      out.write(' << " " << $value');
    }
    out.writeln(r' << "\n";');
    if (i == checkpoint) {
      out.writeln('    std::ofstream checkpoint("systemc_checkpoint.txt");'
          ' checkpoint << dut.portable_execution_image();');
    }
    out.writeln('  }');
  }
  out.writeln('''
  std::ofstream output("output.txt"); output << dut.portable_execution_image();
  return 0;
}
''');
  return out.toString();
}

String _verilogBench(
    _Rig rig, List<Map<String, LogicValue>> steps, int checkpoint) {
  final cache = rig.cache;
  final out = StringBuffer('''
`include "model.sv"
module tb;
  ${cache.inputs.entries.map((e) => 'reg [${e.value.width - 1}:0] ${e.key};').join('\n  ')}
  ${cache.outputs.entries.map((e) => 'wire [${e.value.width - 1}:0] ${e.key};').join('\n  ')}
  CacheModel dut(${[
    ...cache.inputs.keys,
    ...cache.outputs.keys
  ].map((n) => '.$n($n)').join(',')});
  integer replay, high, badphase;
  initial begin
    replay=\$test\$plusargs("replay");
    high=\$test\$plusargs("high");
    badphase=\$test\$plusargs("badphase");
    clk=0;
    ${rig.inputs().entries.map((e) => '${e.key}=0;').join('\n    ')}
    #2;
    if(high || badphase) begin clk=1; #2; end
    if(high) dut.load_execution("high.txt");
    else if(replay) dut.load_execution("systemc_checkpoint.txt");
    else dut.load_execution("input.txt");
    #2;
    if(\$test\$plusargs("badimage")) begin
      dut.load_execution("bad.txt"); #2; \$finish;
    end
    if(\$test\$plusargs("badinput")) begin
      reset=1'bx; #2; clk=1; #2; \$finish;
    end
''');
  for (final (i, step) in steps.indexed) {
    out.writeln('    if(!high && (!replay || $i>$checkpoint)) begin');
    for (final e in step.entries) {
      final bits = MemoryValueCodec.binary(e.value);
      out.writeln("      ${e.key}=${e.value.width}'b$bits;");
    }
    out.writeln('      #2; clk=1; #2; clk=0; #2;');
    final expressions = <String>[];
    for (final e in cache.outputs.entries) {
      final response = e.key.endsWith('cache_response');
      final eviction = e.key.endsWith('cache_eviction');
      final prefix = e.key.split('_').take(2).join('_');
      final valid = '${prefix}_${response ? 'response' : 'eviction'}_valid';
      expressions.add(response || eviction
          ? "($valid===1'b1 ? ${e.key} : ${e.value.width}'b0)"
          : e.key);
    }
    out.writeln('      \$display("V $i${' %b' * expressions.length}",'
        '${expressions.join(',')});');
    if (i == checkpoint) {
      out.writeln('      dut.save_execution("verilog_checkpoint.txt");');
    }
    out.writeln('    end');
  }
  out.writeln(r'''
    dut.save_execution("verilog_output.txt");
    $finish;
  end
endmodule
''');
  return out.toString();
}
