// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// fifo_model_backing_test.dart
// Model-backed FIFO comparisons with synthesizable storage.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

import '../../environment/systemc_test_utils.dart';

// Compare the FIFO backends with the same four-state storage policy.
final _bitwiseFlopStorage = RegisterFileFunctor(
  'bitwiseFlop',
  RegisterFileCapabilities.flop,
  ({
    required clk,
    required reset,
    required writePorts,
    required readPorts,
    required entryCount,
    required readUnderWrite,
    required resetValue,
    required name,
  }) =>
      RegisterFile(
    clk,
    reset,
    writePorts,
    readPorts,
    entryCount: entryCount,
    readUnderWrite: readUnderWrite,
    resetValue: resetValue,
    fourStatePolicy: RegisterFileFourStatePolicy.bitwise,
    name: name,
  ),
);

void main() {
  tearDown(Simulator.reset);

  test('behavioral Verilog discovery rejects unsupported FIFOs', () {
    Fifo<T> makeFifo<T extends Logic>(T data,
            {MemoryConfiguration? configuration, List<dynamic>? initial}) =>
        Fifo<T>(Logic(), Logic(),
            writeEnable: Logic(),
            readEnable: Logic(),
            writeData: data,
            depth: 2,
            initialValues: initial,
            memoryConfiguration: configuration);

    const model = MemoryConfiguration(backing: MemoryBacking.model);
    expect(
        generateModelSystemVerilog(
            makeFifo(Logic(width: 8), configuration: model), 'FifoModel'),
        isNotNull);
    final supported = makeFifo(Logic(width: 8), configuration: model);
    expect(generateModelSystemC(supported, 'FifoModel'), isNotNull);
    expect(
        generateModelSystemC(supported, 'FifoModel',
            options: const SystemCModelOptions(
                portType: SystemCModelPortType.twoState)),
        contains('SC_MODULE(FifoModel_core)'));
    expect(generateModelSystemVerilog(makeFifo(Logic(width: 8)), 'FifoModel'),
        isNull);
    expect(
        generateModelSystemC(makeFifo(Logic(width: 8)), 'FifoModel'), isNull);
    expect(
        generateModelSystemVerilog(
            makeFifo(_Payload(), configuration: model), 'FifoModel'),
        isNull);
    expect(
        generateModelSystemVerilog(
            makeFifo(Logic(width: 8), configuration: model, initial: [1]),
            'FifoModel'),
        isNull);
    expect(
        () => generateModelSystemVerilog(
            makeFifo(Logic(width: 8), configuration: model), 'module'),
        throwsArgumentError);
    AsyncFifo<T> makeAsyncFifo<T extends Logic>(T data,
            {MemoryConfiguration? configuration}) =>
        AsyncFifo<T>(
            writeClk: Logic(),
            readClk: Logic(),
            writeReset: Logic(),
            readReset: Logic(),
            writeEnable: Logic(),
            readEnable: Logic(),
            writeData: data,
            depth: 2,
            memoryConfiguration: configuration);
    expect(
        generateModelSystemVerilog(
            makeAsyncFifo(Logic(width: 8), configuration: model), 'AsyncFifo'),
        isNotNull);
    expect(
        generateModelSystemVerilog(makeAsyncFifo(Logic(width: 8)), 'AsyncFifo'),
        isNull);
    expect(
        generateModelSystemVerilog(
            makeAsyncFifo(_Payload(), configuration: model), 'AsyncFifo'),
        isNull);
    final asyncModel = makeAsyncFifo(Logic(width: 8), configuration: model);
    expect(generateModelSystemC(asyncModel, 'AsyncFifo'), isNotNull);
    expect(
        () => generateModelSystemC(asyncModel, 'AsyncFifo',
            options: const SystemCModelOptions(
                portType: SystemCModelPortType.twoState)),
        throwsUnsupportedError);
    expect(generateModelSystemC(makeAsyncFifo(Logic(width: 8)), 'AsyncFifo'),
        isNull);
    expect(
        generateModelSystemC(
            makeAsyncFifo(_Payload(), configuration: model), 'AsyncFifo'),
        isNull);
  });

  for (final (depth, stages) in [(2, 2), (4, 3)]) {
    test('async FIFO Verilog execution replay depth $depth stages $stages',
        timeout: const Timeout(Duration(minutes: 2)), () async {
      final writeClk = Logic()..put(0);
      final readClk = Logic()..put(0);
      final writeReset = Logic()..put(1);
      final readReset = Logic()..put(1);
      final write = Logic()..put(0);
      final read = Logic()..put(0);
      final data = Logic(width: 8)..put(0);
      final fifo = AsyncFifo<Logic>(
        writeClk: writeClk,
        readClk: readClk,
        writeReset: writeReset,
        readReset: readReset,
        writeEnable: write,
        readEnable: read,
        writeData: data,
        depth: depth,
        syncStages: stages,
        memoryConfiguration:
            const MemoryConfiguration(backing: MemoryBacking.model),
      );
      await fifo.build();
      final sparseImage = fifo.portableExecutionImage();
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

      Future<void> pulse({required bool wr, required bool rd}) async {
        await action(() {
          if (wr) {
            writeClk.put(1);
          }
          if (rd) {
            readClk.put(1);
          }
        });
        await action(() {
          if (wr) {
            writeClk.put(0);
          }
          if (rd) {
            readClk.put(0);
          }
        });
      }

      await pulse(wr: true, rd: true);
      await action(() {
        writeReset.put(0);
        readReset.put(0);
        write.put(1);
        data.put(LogicValue.ofString('10xz0011'));
      });
      await pulse(wr: true, rd: false);
      await action(() => write.put(0));
      await pulse(wr: false, rd: true);
      final image = fifo.portableExecutionImage();
      final stagedBits = image.trim().split(RegExp(r'\s+'));
      final storedCount = int.parse(stagedBits[3]);
      final stageIndex = 4 + 2 * storedCount + 4;
      stagedBits[stageIndex] = 'z${stagedBits[stageIndex].substring(1)}';
      final stagedImage = stagedBits.join(' ');
      fifo.restorePortableExecutionImage(stagedImage);
      await pulse(wr: false, rd: true);
      final normalizedImage = fifo.portableExecutionImage();
      expect(
          normalizedImage.trim().split(RegExp(r'\s+'))[stageIndex + 1][0], 'x');
      fifo.restorePortableExecutionImage(image);
      final source = generateModelSystemVerilog(fifo, 'AsyncFifoModel');
      expect(source, isNotNull);
      final expected = <String>[];
      final bench = StringBuffer('''
module test;
  reg writeClk=0, readClk=0, writeReset=0, readReset=0;
  reg writeEnable=0, readEnable=0;
  reg [7:0] writeData=0;
  wire [7:0] readData;
  wire full, empty;
  AsyncFifoModel dut(.*);
  initial begin
    #1; dut.load_execution("input.txt"); #1;
''');
      final systemCBench = StringBuffer('''
#include "model.h"
#include <fstream>
#include <iostream>
#include <iterator>
using namespace sc_core;
using namespace sc_dt;
int sc_main(int argc, char** argv) {
  sc_signal<sc_logic> writeClk, readClk, writeReset, readReset,
      writeEnable, readEnable, full, empty;
  sc_signal<sc_lv<8>> writeData, readData;
  AsyncFifoSystemC dut("dut");
  dut.writeClk(writeClk); dut.readClk(readClk);
  dut.writeReset(writeReset); dut.readReset(readReset);
  dut.writeEnable(writeEnable); dut.readEnable(readEnable);
  dut.writeData(writeData); dut.readData(readData);
  dut.full(full); dut.empty(empty);
  auto settle=[] { sc_start(1,SC_NS); };
  writeClk=SC_LOGIC_0; readClk=SC_LOGIC_0;
  writeReset=SC_LOGIC_0; readReset=SC_LOGIC_0;
  writeEnable=SC_LOGIC_0; readEnable=SC_LOGIC_0; writeData=0; settle();
  if(argc>1) {
    std::string phase=argv[1];
    if(phase=="normalize") {
      std::ifstream input("staged.txt");
      std::string image((std::istreambuf_iterator<char>(input)),{});
      dut.restore_portable_execution_image(image); settle();
      readClk=SC_LOGIC_1; settle(); readClk=SC_LOGIC_0; settle();
      std::ofstream output("systemc_normalized.txt");
      output << dut.portable_execution_image(); return 0;
    }
    writeReset=SC_LOGIC_1; readReset=SC_LOGIC_1; settle();
    if(phase[0]=='1') writeClk=SC_LOGIC_1;
    if(phase[1]=='1') readClk=SC_LOGIC_1;
    settle();
    std::ifstream input("phase.txt");
    std::string image((std::istreambuf_iterator<char>(input)),{});
    dut.restore_portable_execution_image(image); settle();
    std::ofstream output("systemc_phase_out.txt");
    output << dut.portable_execution_image(); return 0;
  }
  std::ifstream input("input.txt");
  std::string image((std::istreambuf_iterator<char>(input)),{});
  dut.restore_portable_execution_image(image); settle();
''');
      final steps = [
        for (var i = 0; i < stages + 1; i++) (false, true, 0, 0, 0, 0, 0),
        (true, true, 1, 1, 0x55, 0, 0),
        (true, false, 1, 0, 0x77, 0, 0),
        (true, false, 0, 0, 0, 0, 0),
        for (var i = 0; i < stages + 1; i++) (false, true, 0, 0, 0, 0, 0),
        (false, true, 0, 1, 0, 0, 0),
        (true, true, 0, 0, 0, 1, 0),
        (true, true, 0, 0, 0, 0, 1),
        (true, true, 0, 0, 0, 1, 1),
        (true, true, 0, 0, 0, 0, 0),
      ];
      for (final (index, (wr, rd, wen, ren, value, wrst, rrst))
          in steps.indexed) {
        await action(() {
          writeReset.put(wrst);
          readReset.put(rrst);
          write.put(wen);
          read.put(ren);
          data.put(value);
        });
        await pulse(wr: wr, rd: rd);
        if (depth == 2 && index == stages + 1) {
          expect(fifo.full.value, LogicValue.one);
        }
        expected.add('v $index '
            '${MemoryValueCodec.binary(fifo.full.value)} '
            '${MemoryValueCodec.binary(fifo.empty.value)} '
            '${MemoryValueCodec.binary(fifo.readData.value)}');
        bench
          ..writeln('    writeReset=$wrst; readReset=$rrst; '
              'writeEnable=$wen; readEnable=$ren; '
              'writeData=$value; #1; ${wr ? 'writeClk=1;' : ''} '
              '${rd ? 'readClk=1;' : ''} #1; '
              '${wr ? 'writeClk=0;' : ''} ${rd ? 'readClk=0;' : ''} #1;')
          ..writeln('    \$display("V $index %b %b %b",full,empty,readData);');
        systemCBench
          ..writeln('  writeReset=SC_LOGIC_$wrst; readReset=SC_LOGIC_$rrst; '
              'writeEnable=SC_LOGIC_$wen; readEnable=SC_LOGIC_$ren; '
              'writeData=$value; settle(); '
              '${wr ? 'writeClk=SC_LOGIC_1;' : ''} '
              '${rd ? 'readClk=SC_LOGIC_1;' : ''} settle(); '
              '${wr ? 'writeClk=SC_LOGIC_0;' : ''} '
              '${rd ? 'readClk=SC_LOGIC_0;' : ''} settle();')
          ..writeln('  std::cout << "V $index " << full.read().to_char() '
              '<< " " << empty.read().to_char() '
              r'<< " " << readData.read().to_string() << "\n";');
      }
      final expectedImage = fifo.portableExecutionImage();
      bench.writeln('    dut.save_execution("output.txt"); '
          '\$finish;\n  end\nendmodule');
      systemCBench.writeln('''
  auto before=dut.portable_execution_image();
  std::ofstream output("systemc_out.txt"); output << before; output.close();
  try { dut.restore_portable_execution_image(before+"extra"); return 1; }
  catch(const std::invalid_argument&) {}
  if(dut.portable_execution_image()!=before) return 2;
  auto wrong=before;
  auto phase=wrong.find(' ',wrong.find(' ')+1)+1;
  wrong[phase]=wrong[phase]=='0' ? '1' : '0';
  try { dut.restore_portable_execution_image(wrong); return 3; }
  catch(const std::logic_error&) {}
  if(dut.portable_execution_image()!=before) return 4;
  return 0;
}
''');
      final hasSystemC = canRunSystemC();
      final dir = await Directory.systemTemp.createTemp('async_fifo_verilog_');
      try {
        await File('${dir.path}/fifo.sv').writeAsString(source!);
        await File('${dir.path}/test.sv').writeAsString(bench.toString());
        await File('${dir.path}/input.txt').writeAsString(image);
        if (!SimCompare.canRunIcarus()) {
          return;
        }
        final compile = await Process.run(
            'iverilog', ['-g2012', '-o', 'test', 'fifo.sv', 'test.sv'],
            workingDirectory: dir.path);
        expect(compile.exitCode, 0,
            reason: '${compile.stdout}\n${compile.stderr}');
        final run =
            await Process.run('vvp', ['test'], workingDirectory: dir.path);
        expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
        final actual = (run.stdout as String)
            .split('\n')
            .where((line) => line.startsWith('V '))
            .map((line) => line.toLowerCase())
            .toList();
        expect(actual, expected);
        final returned = await File('${dir.path}/output.txt').readAsString();
        expect(returned.toLowerCase(), expectedImage.toLowerCase());
        await File('${dir.path}/model.h')
            .writeAsString(generateModelSystemC(fifo, 'AsyncFifoSystemC')!);
        await File('${dir.path}/systemc.cpp')
            .writeAsString(systemCBench.toString());
        if (hasSystemC) {
          final systemCCompile = await Process.run(
              'g++',
              [
                '-std=c++17',
                ...systemCHeaderArguments,
                'systemc.cpp',
                '-lsystemc',
                '-o',
                'systemc'
              ],
              workingDirectory: dir.path);
          expect(systemCCompile.exitCode, 0,
              reason: '${systemCCompile.stdout}\n${systemCCompile.stderr}');
          final systemCRun =
              await Process.run('./systemc', [], workingDirectory: dir.path);
          expect(systemCRun.exitCode, 0,
              reason: '${systemCRun.stdout}\n${systemCRun.stderr}');
          expect(
              (systemCRun.stdout as String)
                  .split('\n')
                  .where((line) => line.startsWith('V '))
                  .map((line) => line.toLowerCase())
                  .toList(),
              expected);
          final systemCImage =
              await File('${dir.path}/systemc_out.txt').readAsString();
          expect(systemCImage.toLowerCase(), expectedImage.toLowerCase());
          fifo.restorePortableExecutionImage(systemCImage);
          expect(fifo.portableExecutionImage().toLowerCase(),
              systemCImage.toLowerCase());
        }
        await File('${dir.path}/staged.txt').writeAsString(stagedImage);
        await File('${dir.path}/normalize.sv').writeAsString(r'''
module normalize_test;
  reg writeClk=0, readClk=0, writeReset=0, readReset=0;
  reg writeEnable=0, readEnable=0;
  reg [7:0] writeData=0;
  AsyncFifoModel dut(.writeClk(writeClk), .readClk(readClk),
      .writeReset(writeReset), .readReset(readReset),
      .writeEnable(writeEnable), .readEnable(readEnable), .writeData(writeData));
  initial begin
    #1; dut.load_execution("staged.txt"); #1;
    readClk=1; #1; readClk=0; #1;
    dut.save_execution("normalized.txt"); $finish;
  end
endmodule
''');
        final normalizeCompile = await Process.run('iverilog',
            ['-g2012', '-o', 'normalize', 'fifo.sv', 'normalize.sv'],
            workingDirectory: dir.path);
        expect(normalizeCompile.exitCode, 0,
            reason: '${normalizeCompile.stdout}\n${normalizeCompile.stderr}');
        final normalizeRun =
            await Process.run('vvp', ['normalize'], workingDirectory: dir.path);
        expect(normalizeRun.exitCode, 0,
            reason: '${normalizeRun.stdout}\n${normalizeRun.stderr}');
        if (hasSystemC) {
          final systemCNormalizeRun = await Process.run(
              './systemc', ['normalize'],
              workingDirectory: dir.path);
          expect(systemCNormalizeRun.exitCode, 0,
              reason: '${systemCNormalizeRun.stdout}\n'
                  '${systemCNormalizeRun.stderr}');
        }
        for (final name in [
          'normalized.txt',
          if (hasSystemC) 'systemc_normalized.txt'
        ]) {
          expect((await File('${dir.path}/$name').readAsString()).toLowerCase(),
              normalizedImage.toLowerCase());
        }
        fifo.restorePortableExecutionImage(returned);
        expect(fifo.portableExecutionImage().toLowerCase(),
            expectedImage.toLowerCase());

        final wrongPhase = image.trim().split(RegExp(r'\s+'))..[2] = '10';
        for (final invalid in [
          wrongPhase.join(' '),
          '$image extra',
          image.replaceFirst('RHCL_FIFO_EXEC_V1', 'RHCL_FIFO_EXEC_V2'),
        ]) {
          await File('${dir.path}/input.txt').writeAsString(invalid);
          final rejected =
              await Process.run('vvp', ['test'], workingDirectory: dir.path);
          expect(rejected.exitCode, isNot(0),
              reason: '${rejected.stdout}\n${rejected.stderr}');
        }
        await File('${dir.path}/phase.sv').writeAsString(r'''
module phase_test;
  reg writeClk=0, readClk=0, writeReset=1, readReset=1;
  reg writeEnable=0, readEnable=0;
  reg [7:0] writeData=0;
  string phase;
  AsyncFifoModel dut(.writeClk(writeClk), .readClk(readClk),
      .writeReset(writeReset), .readReset(readReset),
      .writeEnable(writeEnable), .readEnable(readEnable), .writeData(writeData));
  initial begin
    if (!$value$plusargs("phase=%s", phase)) $fatal(1,"Missing phase");
    #1; if (phase[0]=="1") writeClk=1; if (phase[1]=="1") readClk=1;
    #1; dut.load_execution("phase.txt"); #1;
    dut.save_execution("phase_out.txt"); $finish;
  end
endmodule
''');
        final phaseCompile = await Process.run(
            'iverilog', ['-g2012', '-o', 'phase', 'fifo.sv', 'phase.sv'],
            workingDirectory: dir.path);
        expect(phaseCompile.exitCode, 0,
            reason: '${phaseCompile.stdout}\n${phaseCompile.stderr}');
        await File('${dir.path}/phase.txt').writeAsString(sparseImage);
        final sparseRun = await Process.run('vvp', ['phase', '+phase=00'],
            workingDirectory: dir.path);
        expect(sparseRun.exitCode, 0,
            reason: '${sparseRun.stdout}\n${sparseRun.stderr}');
        if (hasSystemC) {
          final systemCSparseRun = await Process.run('./systemc', ['00'],
              workingDirectory: dir.path);
          expect(systemCSparseRun.exitCode, 0,
              reason: '${systemCSparseRun.stdout}\n${systemCSparseRun.stderr}');
        }
        for (final name in [
          'phase_out.txt',
          if (hasSystemC) 'systemc_phase_out.txt'
        ]) {
          expect((await File('${dir.path}/$name').readAsString()).toLowerCase(),
              sparseImage.toLowerCase());
        }
        await action(() {
          write.put(0);
          read.put(0);
        });
        for (final phase in ['10', '11', '01']) {
          await action(() {
            if (phase == '10') {
              writeClk.put(1);
            } else if (phase == '11') {
              readClk.put(1);
            } else {
              writeClk.put(0);
            }
          });
          final phaseImage = fifo.portableExecutionImage();
          await File('${dir.path}/phase.txt').writeAsString(phaseImage);
          final phaseRun = await Process.run('vvp', ['phase', '+phase=$phase'],
              workingDirectory: dir.path);
          expect(phaseRun.exitCode, 0,
              reason: '${phaseRun.stdout}\n${phaseRun.stderr}');
          expect(
              (await File('${dir.path}/phase_out.txt').readAsString())
                  .toLowerCase(),
              phaseImage.toLowerCase());
          if (hasSystemC) {
            final systemCPhaseRun = await Process.run('./systemc', [phase],
                workingDirectory: dir.path);
            expect(systemCPhaseRun.exitCode, 0,
                reason: '${systemCPhaseRun.stdout}\n${systemCPhaseRun.stderr}');
            expect(
                (await File('${dir.path}/systemc_phase_out.txt').readAsString())
                    .toLowerCase(),
                phaseImage.toLowerCase());
          }
        }
        await File('${dir.path}/unknown.sv').writeAsString(r'''
module unknown;
  reg writeClk=0, readClk=0, writeReset=1, readReset=1;
  reg writeEnable=0, readEnable=0;
  reg [7:0] writeData=0;
  AsyncFifoModel dut(.writeClk(writeClk), .readClk(readClk),
      .writeReset(writeReset), .readReset(readReset),
      .writeEnable(writeEnable), .readEnable(readEnable), .writeData(writeData));
  initial begin
    #1; writeClk=1; readClk=1; #1; writeClk=0; readClk=0;
    writeReset=0; readReset=0;
    if ($test$plusargs("write")) writeEnable=1'bx; else readEnable=1'bx;
    #1; if ($test$plusargs("write")) writeClk=1; else readClk=1;
    #1; $finish;
  end
endmodule
''');
        final unknownCompile = await Process.run(
            'iverilog', ['-g2012', '-o', 'unknown', 'fifo.sv', 'unknown.sv'],
            workingDirectory: dir.path);
        expect(unknownCompile.exitCode, 0,
            reason: '${unknownCompile.stdout}\n${unknownCompile.stderr}');
        for (final mode in ['write', 'read']) {
          final unknownRun = await Process.run('vvp', ['unknown', '+$mode'],
              workingDirectory: dir.path);
          expect(unknownRun.exitCode, isNot(0),
              reason: '${unknownRun.stdout}\n${unknownRun.stderr}');
          expect(unknownRun.stdout, contains('requires known $mode clock'));
        }
      } finally {
        await dir.delete(recursive: true);
      }
    });
  }

  test('FIFO execution image replays between Dart and behavioral Verilog',
      timeout: const Timeout(Duration(minutes: 2)), () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(1);
    final write = Logic()..put(0);
    final read = Logic()..put(0);
    final data = Logic(width: 8)..put(0);
    final fifo = Fifo<Logic>(clk, reset,
        writeEnable: write,
        readEnable: read,
        writeData: data,
        depth: 3,
        generateBypass: true,
        generateOccupancy: true,
        generateError: true,
        memoryConfiguration:
            const MemoryConfiguration(backing: MemoryBacking.model));
    await fifo.build();
    final sparse = fifo.portableExecutionImage();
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

    await pulse();
    await action(() {
      reset.put(0);
      write.put(1);
      data.put(LogicValue.ofString('10xz0011'));
    });
    await pulse();
    await action(() => data.put(0x22));
    await pulse();
    await action(() => write.put(0));
    final saved = fifo.portableExecutionImage();
    final verilog = generateModelSystemVerilog(fifo, 'FifoModel');
    expect(verilog, isNotNull);
    final dir = await Directory.systemTemp.createTemp('fifo_verilog_image_');
    try {
      await File('${dir.path}/input.txt').writeAsString(saved);
      await File('${dir.path}/fifo.sv').writeAsString(verilog!);
      await File('${dir.path}/test.sv').writeAsString(r'''
module test;
  reg clk=0, reset=0, we=0, re=0;
  reg [7:0] wd=0;
  wire [7:0] rd;
  wire full, empty, canEnqueue, outputValid, slotReleased, error;
  wire [1:0] occupancy;
  FifoModel dut(.clk(clk), .reset(reset), .writeEnable(we), .readEnable(re),
      .writeData(wd), .readData(rd), .full(full), .empty(empty),
      .canEnqueue(canEnqueue), .outputValid(outputValid),
      .slotReleased(slotReleased), .error(error), .occupancy(occupancy));
  initial begin
    #1; dut.load_execution("input.txt"); #1;
    if (rd !== 8'b10xz0011 || occupancy !== 2 || empty !== 0)
      $fatal(1,"Dart import failed");
    re=1; #1; clk=1; #1; clk=0; #1;
    if (rd !== 8'h22 || occupancy !== 1) $fatal(1,"Read failed");
    we=1; wd=8'h33; #1; clk=1; #1; clk=0; #1;
    if (rd !== 8'h33 || occupancy !== 1) $fatal(1,"Replacement failed");
    dut.save_execution("output.txt"); $finish;
  end
endmodule
''');
      if (!SimCompare.canRunIcarus()) {
        return;
      }
      final compile = await Process.run(
          'iverilog', ['-g2012', '-o', 'test', 'fifo.sv', 'test.sv'],
          workingDirectory: dir.path);
      expect(compile.exitCode, 0,
          reason: '${compile.stdout}\n${compile.stderr}');
      final run =
          await Process.run('vvp', ['test'], workingDirectory: dir.path);
      expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
      final returned = await File('${dir.path}/output.txt').readAsString();
      final systemC = generateModelSystemC(fifo, 'FifoSystemC');
      expect(systemC, isNotNull);
      await File('${dir.path}/model.h').writeAsString(systemC!);
      await File('${dir.path}/systemc.cpp').writeAsString('''
#include "model.h"
#include <fstream>
#include <iterator>
using namespace sc_core;
using namespace sc_dt;
int sc_main(int argc, char** argv) {
  sc_signal<sc_logic> clk, reset, we, re, full, empty, canEnqueue,
      outputValid, slotReleased, error;
  sc_signal<sc_lv<8>> wd, rd;
  sc_signal<sc_lv<2>> occupancy;
  FifoSystemC dut("dut");
  dut.clk(clk); dut.reset(reset); dut.writeEnable(we); dut.readEnable(re);
  dut.writeData(wd); dut.readData(rd); dut.full(full); dut.empty(empty);
  dut.canEnqueue(canEnqueue); dut.outputValid(outputValid);
  dut.slotReleased(slotReleased); dut.error(error); dut.occupancy(occupancy);
  auto settle=[] { sc_start(1,SC_NS); };
  clk=SC_LOGIC_0; reset=SC_LOGIC_0; we=SC_LOGIC_0; re=SC_LOGIC_0; wd=0;
  settle();
  if(argc>1) {
    std::string mode=argv[1];
    if(mode=="high") {
      reset=SC_LOGIC_1; settle(); clk=SC_LOGIC_1; settle();
    }
    std::ifstream saved(mode+".txt");
    std::string image((std::istreambuf_iterator<char>(saved)),{});
    dut.restore_portable_execution_image(image); settle();
    std::ofstream output("systemc_"+mode+"_out.txt");
    output << dut.portable_execution_image(); return 0;
  }
  std::ifstream input("input.txt");
  std::string image((std::istreambuf_iterator<char>(input)),{});
  dut.restore_portable_execution_image(image); settle();
  if(rd.read()!=sc_lv<8>("10XZ0011") || occupancy.read()!=sc_lv<2>(2) ||
      empty.read()!=SC_LOGIC_0) return 1;
  re=SC_LOGIC_1; settle(); clk=SC_LOGIC_1; settle(); clk=SC_LOGIC_0; settle();
  if(rd.read()!=sc_lv<8>(0x22) || occupancy.read()!=sc_lv<2>(1)) return 2;
  we=SC_LOGIC_1; wd=0x33; settle();
  clk=SC_LOGIC_1; settle(); clk=SC_LOGIC_0; settle();
  if(rd.read()!=sc_lv<8>(0x33) || occupancy.read()!=sc_lv<2>(1)) return 3;
  std::ofstream output("systemc_out.txt");
  output << dut.portable_execution_image(); output.close();
  const auto before=dut.portable_execution_image();
  try { dut.restore_portable_execution_image(before+"extra"); return 4; }
  catch(const std::invalid_argument&) {}
  if(dut.portable_execution_image()!=before) return 5;
  auto wrong=before;
  auto phase=wrong.find(' ',wrong.find(' ')+1)+1;
  wrong[phase]=wrong[phase]=='0' ? '1' : '0';
  try { dut.restore_portable_execution_image(wrong); return 6; }
  catch(const std::logic_error&) {}
  if(dut.portable_execution_image()!=before) return 7;
  return 0;
}
''');
      final hasSystemC = canRunSystemC();
      if (hasSystemC) {
        final systemCCompile = await Process.run(
            'g++',
            [
              '-std=c++17',
              ...systemCHeaderArguments,
              'systemc.cpp',
              '-lsystemc',
              '-o',
              'systemc'
            ],
            workingDirectory: dir.path);
        expect(systemCCompile.exitCode, 0,
            reason: '${systemCCompile.stdout}\n${systemCCompile.stderr}');
        final systemCRun =
            await Process.run('./systemc', [], workingDirectory: dir.path);
        expect(systemCRun.exitCode, 0,
            reason: '${systemCRun.stdout}\n${systemCRun.stderr}');
        expect(
            (await File('${dir.path}/systemc_out.txt').readAsString())
                .toLowerCase(),
            returned.toLowerCase());
      }
      await action(() {
        write.put(1);
        read.put(1);
        data.put(0x33);
      });
      fifo.restorePortableExecutionImage(returned);
      expect(fifo.readData.value, LogicValue.ofInt(0x33, 8));
      expect(fifo.occupancy!.value, LogicValue.ofInt(1, 2));
      expect(
          fifo.portableExecutionImage().toLowerCase(), returned.toLowerCase());
      await action(() => write.put(0));
      await pulse();
      expect(fifo.empty.value, LogicValue.one);
      await File('${dir.path}/reject.sv').writeAsString(r'''
module reject;
  reg clk=0, reset=0, we=0, re=0;
  reg [7:0] wd=0;
  wire [7:0] rd;
  wire full, empty, canEnqueue, outputValid, slotReleased, error;
  wire [1:0] occupancy;
  FifoModel dut(.clk(clk), .reset(reset), .writeEnable(we), .readEnable(re),
      .writeData(wd), .readData(rd), .full(full), .empty(empty),
      .canEnqueue(canEnqueue), .outputValid(outputValid),
      .slotReleased(slotReleased), .error(error), .occupancy(occupancy));
  initial begin #1; dut.load_execution("invalid.txt"); $finish; end
endmodule
''');
      final rejectCompile = await Process.run(
          'iverilog', ['-g2012', '-o', 'reject', 'fifo.sv', 'reject.sv'],
          workingDirectory: dir.path);
      expect(rejectCompile.exitCode, 0, reason: '${rejectCompile.stderr}');
      final wrongClock = saved.trim().split(RegExp(r'\s+'))..[2] = '1';
      final duplicate = saved.trim().split(RegExp(r'\s+'));
      duplicate[6] = duplicate[4];
      for (final invalid in [
        '$saved extra',
        saved.replaceFirst('RHCL_FIFO_EXEC_V1', 'RHCL_FIFO_EXEC_V2'),
        wrongClock.join(' '),
        duplicate.join(' '),
      ]) {
        await File('${dir.path}/invalid.txt').writeAsString(invalid);
        final rejected =
            await Process.run('vvp', ['reject'], workingDirectory: dir.path);
        expect(rejected.exitCode, isNot(0),
            reason: '${rejected.stdout}\n${rejected.stderr}');
      }
      await File('${dir.path}/sparse.txt').writeAsString(sparse);
      await File('${dir.path}/sparse.sv').writeAsString(r'''
module sparse;
  reg clk=0, reset=0, we=0, re=0;
  reg [7:0] wd=0;
  wire [7:0] rd;
  wire full, empty, canEnqueue, outputValid, slotReleased, error;
  wire [1:0] occupancy;
  FifoModel dut(.clk(clk), .reset(reset), .writeEnable(we), .readEnable(re),
      .writeData(wd), .readData(rd), .full(full), .empty(empty),
      .canEnqueue(canEnqueue), .outputValid(outputValid),
      .slotReleased(slotReleased), .error(error), .occupancy(occupancy));
  initial begin
    #1; dut.load_execution("sparse.txt"); #1;
    dut.save_execution("sparse_out.txt"); $finish;
  end
endmodule
''');
      final sparseCompile = await Process.run(
          'iverilog', ['-g2012', '-o', 'sparse', 'fifo.sv', 'sparse.sv'],
          workingDirectory: dir.path);
      expect(sparseCompile.exitCode, 0, reason: '${sparseCompile.stderr}');
      final sparseRun =
          await Process.run('vvp', ['sparse'], workingDirectory: dir.path);
      expect(sparseRun.exitCode, 0,
          reason: '${sparseRun.stdout}\n${sparseRun.stderr}');
      expect(
          (await File('${dir.path}/sparse_out.txt').readAsString())
              .toLowerCase(),
          sparse.toLowerCase());
      if (hasSystemC) {
        final systemCSparseRun = await Process.run('./systemc', ['sparse'],
            workingDirectory: dir.path);
        expect(systemCSparseRun.exitCode, 0,
            reason: '${systemCSparseRun.stdout}\n${systemCSparseRun.stderr}');
        expect(
            (await File('${dir.path}/systemc_sparse_out.txt').readAsString())
                .toLowerCase(),
            sparse.toLowerCase());
      }
      await action(() => read.put(0));
      await action(() => clk.put(1));
      final highPhase = fifo.portableExecutionImage();
      await File('${dir.path}/high.txt').writeAsString(highPhase);
      await File('${dir.path}/high.sv').writeAsString(r'''
module high;
  reg clk=0, reset=1, we=0, re=0;
  reg [7:0] wd=0;
  FifoModel dut(.clk(clk), .reset(reset), .writeEnable(we), .readEnable(re),
      .writeData(wd));
  initial begin
    #1; clk=1; #1; dut.load_execution("high.txt"); #1;
    dut.save_execution("high_out.txt"); $finish;
  end
endmodule
''');
      final highCompile = await Process.run(
          'iverilog', ['-g2012', '-o', 'high', 'fifo.sv', 'high.sv'],
          workingDirectory: dir.path);
      expect(highCompile.exitCode, 0, reason: '${highCompile.stderr}');
      final highRun =
          await Process.run('vvp', ['high'], workingDirectory: dir.path);
      expect(highRun.exitCode, 0,
          reason: '${highRun.stdout}\n${highRun.stderr}');
      expect(
          (await File('${dir.path}/high_out.txt').readAsString()).toLowerCase(),
          highPhase.toLowerCase());
      if (hasSystemC) {
        final systemCHighRun = await Process.run('./systemc', ['high'],
            workingDirectory: dir.path);
        expect(systemCHighRun.exitCode, 0,
            reason: '${systemCHighRun.stdout}\n${systemCHighRun.stderr}');
        expect(
            (await File('${dir.path}/systemc_high_out.txt').readAsString())
                .toLowerCase(),
            highPhase.toLowerCase());
      }
      await File('${dir.path}/unknown.sv').writeAsString(r'''
module unknown;
  reg clk=0, reset=1, we=0, re=0;
  reg [7:0] wd=0;
  FifoModel dut(.clk(clk), .reset(reset), .writeEnable(we), .readEnable(re),
      .writeData(wd));
  initial begin #1; clk=1; #1; clk=0; reset=0; we=1'bx; #1; clk=1; #1; $finish; end
endmodule
''');
      final unknownCompile = await Process.run(
          'iverilog', ['-g2012', '-o', 'unknown', 'fifo.sv', 'unknown.sv'],
          workingDirectory: dir.path);
      expect(unknownCompile.exitCode, 0, reason: '${unknownCompile.stderr}');
      final unknownRun =
          await Process.run('vvp', ['unknown'], workingDirectory: dir.path);
      expect(unknownRun.exitCode, isNot(0));
      expect(unknownRun.stdout, contains('requires known clock and controls'));
    } finally {
      await dir.delete(recursive: true);
    }
  });

  for (final depth in [1, 3, 8]) {
    for (final bypass in [false, true]) {
      for (final occupancy in [false, true]) {
        test('behavioral FIFO backends match Dart $depth $bypass $occupancy',
            timeout: const Timeout(Duration(minutes: 2)), () async {
          final clk = Logic()..put(0);
          final reset = Logic()..put(0);
          final write = Logic()..put(0);
          final read = Logic()..put(0);
          final data = Logic(width: 8)..put(0);
          final fifo = Fifo<Logic>(clk, reset,
              writeEnable: write,
              readEnable: read,
              writeData: data,
              depth: depth,
              generateBypass: bypass,
              generateOccupancy: occupancy,
              generateError: true,
              memoryConfiguration:
                  const MemoryConfiguration(backing: MemoryBacking.model),
              behavioralControl: true);
          await fifo.build();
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

          final steps = <(int, int, int, LogicValue)>[
            (1, 0, 0, LogicValue.ofInt(0, 8)),
            (0, 1, 0, LogicValue.ofString('10xz0011')),
            (0, 1, 1, LogicValue.ofInt(0x22, 8)),
            (0, 0, 1, LogicValue.ofInt(0, 8)),
            if (bypass) (0, 1, 1, LogicValue.ofInt(0x33, 8)),
            (0, 1, 0, LogicValue.ofInt(0x44, 8)),
            (0, 0, 1, LogicValue.ofInt(0, 8)),
            for (var i = 0; i < 20; i++)
              (
                0,
                (i * 3 ~/ 2) % 2,
                (i * 5 ~/ 3) % 2,
                LogicValue.ofInt(i * 7, 8)
              ),
          ];
          final expected = <String>[];
          final bench = StringBuffer('''
module test;
  reg clk=0, reset=0, we=0, re=0;
  reg [7:0] wd=0;
  wire [7:0] rd;
  wire full, empty, canEnqueue, outputValid, slotReleased, error;
  ${occupancy ? 'wire [${(depth + 1).log2Ceil - 1}:0] occupancy;' : ''}
  FifoModel dut(.clk(clk), .reset(reset), .writeEnable(we), .readEnable(re),
      .writeData(wd), .readData(rd), .full(full), .empty(empty),
      .canEnqueue(canEnqueue), .outputValid(outputValid),
      .slotReleased(slotReleased), .error(error)
      ${occupancy ? ', .occupancy(occupancy)' : ''});
  initial begin
''');
          final systemCBench = StringBuffer('''
#include "model.h"
#include <iostream>
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<sc_logic> clk, reset, we, re, full, empty, canEnqueue,
      outputValid, slotReleased, error;
  sc_signal<sc_lv<8>> wd, rd;
  ${occupancy ? 'sc_signal<${(depth + 1).log2Ceil == 1 ? 'sc_logic' : 'sc_lv<${(depth + 1).log2Ceil}>'}> occupancy;' : ''}
  FifoSystemC dut("dut");
  dut.clk(clk); dut.reset(reset); dut.writeEnable(we); dut.readEnable(re);
  dut.writeData(wd); dut.readData(rd); dut.full(full); dut.empty(empty);
  dut.canEnqueue(canEnqueue); dut.outputValid(outputValid);
  dut.slotReleased(slotReleased); dut.error(error);
  ${occupancy ? 'dut.occupancy(occupancy);' : ''}
  auto settle=[] { sc_start(1,SC_NS); };
  clk=SC_LOGIC_0; reset=SC_LOGIC_0; we=SC_LOGIC_0; re=SC_LOGIC_0; wd=0;
  settle();
''');
          for (final (index, (rst, wen, ren, value)) in steps.indexed) {
            await action(() {
              reset.put(rst);
              write.put(wen);
              read.put(ren);
              data.put(value);
            });
            await action(() => clk.put(1));
            await action(() => clk.put(0));
            final signals = [
              fifo.readData.value,
              fifo.full.value,
              fifo.empty.value,
              fifo.canEnqueue.value,
              fifo.outputValid.value,
              fifo.slotReleased.value,
              fifo.error!.value,
              if (occupancy) fifo.occupancy!.value,
            ];
            final bits =
                signals.map(MemoryValueCodec.binary).join(' ').toLowerCase();
            expected.add('v $index $bits');
            final occupancyFormat = occupancy ? ' %b' : '';
            final systemCOccupancy = !occupancy
                ? ''
                : (depth + 1).log2Ceil == 1
                    ? ' << " " << occupancy.read().to_char()'
                    : ' << " " << occupancy.read().to_string()';
            bench
              ..writeln('    reset=$rst; we=$wen; re=$ren; '
                  "wd=8'b${MemoryValueCodec.binary(value)}; #1; "
                  'clk=1; #1; clk=0; #1;')
              ..writeln('    \$display("V $index %b %b %b %b '
                  '%b %b %b$occupancyFormat", '
                  'rd,full,empty,canEnqueue,outputValid,slotReleased,'
                  'error${occupancy ? ',occupancy' : ''});');
            systemCBench
              ..writeln('  reset=SC_LOGIC_$rst; we=SC_LOGIC_$wen; '
                  're=SC_LOGIC_$ren; '
                  'wd=sc_lv<8>("${MemoryValueCodec.binary(value)}"); settle();'
                  ' clk=SC_LOGIC_1; settle(); clk=SC_LOGIC_0; settle();')
              ..writeln('  std::cout << "V $index " << rd.read().to_string() '
                  '<< " " << full.read().to_char() '
                  '<< " " << empty.read().to_char() '
                  '<< " " << canEnqueue.read().to_char() '
                  '<< " " << outputValid.read().to_char() '
                  '<< " " << slotReleased.read().to_char() '
                  '<< " " << error.read().to_char()$systemCOccupancy'
                  r' << "\n";');
          }
          bench.writeln('    \$finish;\n  end\nendmodule');
          systemCBench.writeln('  return 0;\n}');
          final dir = await Directory.systemTemp.createTemp('fifo_verilog_');
          try {
            await File('${dir.path}/fifo.sv')
                .writeAsString(generateModelSystemVerilog(fifo, 'FifoModel')!);
            await File('${dir.path}/test.sv').writeAsString(bench.toString());
            if (!SimCompare.canRunIcarus()) {
              return;
            }
            final compile = await Process.run(
                'iverilog', ['-g2012', '-o', 'test', 'fifo.sv', 'test.sv'],
                workingDirectory: dir.path);
            expect(compile.exitCode, 0,
                reason: '${compile.stdout}\n${compile.stderr}');
            final run =
                await Process.run('vvp', ['test'], workingDirectory: dir.path);
            expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
            final actual = (run.stdout as String)
                .split('\n')
                .where((line) => line.startsWith('V '))
                .map((line) => line.toLowerCase())
                .toList();
            expect(actual, expected);
            await File('${dir.path}/fifo.sv')
                .writeAsString(fifo.dumpSystemVerilog());
            await File('${dir.path}/test.sv').writeAsString(bench
                .toString()
                .replaceFirst('FifoModel dut', '${fifo.definitionName} dut'));
            final generatedCompile = await Process.run(
                'iverilog', ['-g2012', '-o', 'generated', 'fifo.sv', 'test.sv'],
                workingDirectory: dir.path);
            expect(generatedCompile.exitCode, 0,
                reason:
                    '${generatedCompile.stdout}\n${generatedCompile.stderr}');
            final generatedRun = await Process.run('vvp', ['generated'],
                workingDirectory: dir.path);
            expect(generatedRun.exitCode, 0,
                reason: '${generatedRun.stdout}\n${generatedRun.stderr}');
            expect(
                (generatedRun.stdout as String)
                    .split('\n')
                    .where((line) => line.startsWith('V '))
                    .map((line) => line.toLowerCase())
                    .toList(),
                expected);
            if (!canRunSystemC()) {
              return;
            }
            await File('${dir.path}/model.h')
                .writeAsString(generateModelSystemC(fifo, 'FifoSystemC')!);
            await File('${dir.path}/systemc.cpp')
                .writeAsString(systemCBench.toString());
            final systemCCompile = await Process.run(
                'g++',
                [
                  '-std=c++17',
                  ...systemCHeaderArguments,
                  'systemc.cpp',
                  '-lsystemc',
                  '-o',
                  'systemc'
                ],
                workingDirectory: dir.path);
            expect(systemCCompile.exitCode, 0,
                reason: '${systemCCompile.stdout}\n${systemCCompile.stderr}');
            final systemCRun =
                await Process.run('./systemc', [], workingDirectory: dir.path);
            expect(systemCRun.exitCode, 0,
                reason: '${systemCRun.stdout}\n${systemCRun.stderr}');
            final systemCActual = (systemCRun.stdout as String)
                .split('\n')
                .where((line) => line.startsWith('V '))
                .map((line) => line.toLowerCase())
                .toList();
            expect(systemCActual, expected);
          } finally {
            await dir.delete(recursive: true);
          }
        });
      }
    }
  }

  test('model-backed FIFO runs in a SystemC behavioral hierarchy',
      timeout: const Timeout(Duration(minutes: 2)), () async {
    final fifo = Fifo<Logic>(
      Logic(),
      Logic(),
      writeEnable: Logic(),
      writeData: Logic(width: 8),
      readEnable: Logic(),
      depth: 3,
      generateBypass: true,
      generateOccupancy: true,
      memoryConfiguration:
          const MemoryConfiguration(backing: MemoryBacking.model),
      // The hierarchy path translates structural control only.
      behavioralControl: false,
    );
    await fifo.build();
    final hierarchy = generateModelSystemCHierarchy(
      fifo,
      select: (module) => module is MemoryModel,
      unknownOutputs: SystemCUnknownOutputPolicy.zeroUntilReset,
    );
    final dir = await Directory.systemTemp.createTemp('fifo_hierarchy_');
    try {
      await File('${dir.path}/model.h').writeAsString(hierarchy.source);
      await File('${dir.path}/test.cpp').writeAsString('''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<bool> clk, reset, we, re, full, empty, canEnqueue, outputValid, slotReleased;
  sc_signal<sc_uint<8>> wd, rd;
  sc_signal<sc_uint<2>> occupancy;
  ${hierarchy.topClassName} dut("dut");
  dut.clk(clk); dut.reset(reset); dut.writeEnable(we); dut.readEnable(re);
  dut.writeData(wd); dut.readData(rd); dut.full(full); dut.empty(empty);
  dut.canEnqueue(canEnqueue); dut.outputValid(outputValid);
  dut.slotReleased(slotReleased); dut.occupancy(occupancy);
  auto settle=[] { sc_start(1,SC_NS); };
  auto pulse=[&] { clk=true; settle(); clk=false; settle(); };
  clk=false; reset=true; we=false; re=false; wd=0; settle(); pulse();
  reset=false; we=true; wd=0x11; settle(); pulse();
  wd=0x22; settle(); pulse();
  if(empty.read() || rd.read()!=0x11 || occupancy.read()!=2) return 1;
  we=false; re=true; settle(); pulse();
  if(empty.read() || rd.read()!=0x22 || occupancy.read()!=1) return 2;
  pulse();
  if(!empty.read() || occupancy.read()!=0) return 3;
  we=true; wd=0x55; settle();
  if(!outputValid.read() || rd.read()!=0x55) return 4;
  pulse();
  if(!empty.read() || occupancy.read()!=0) return 5;
  return 0;
}
''');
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
            'test'
          ],
          workingDirectory: dir.path);
      expect(compile.exitCode, 0,
          reason: '${compile.stdout}\n${compile.stderr}');
      final run = await Process.run('./test', [], workingDirectory: dir.path);
      expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
    } finally {
      await dir.delete(recursive: true);
    }
  });

  for (final bypass in [false, true]) {
    test('FIFO model matches flops with bypass $bypass', () async {
      final clk = Logic()..put(0);
      final reset = Logic()..put(1);
      final writeEnable = Logic()..put(0);
      final readEnable = Logic()..put(0);
      final data = Logic(width: 8)..put(0);
      final initial = Logic(width: 8)..put(0x56);
      Fifo<Logic> build(MemoryConfiguration? configuration,
              {bool behavioralControl = false}) =>
          Fifo<Logic>(
            clk,
            reset,
            writeEnable: writeEnable,
            readEnable: readEnable,
            writeData: data,
            depth: 3,
            generateBypass: bypass,
            generateError: true,
            generateOccupancy: true,
            initialValues: [0x12, initial],
            memoryConfiguration: configuration,
            behavioralControl: behavioralControl,
          );
      final flop = build(null);
      final selectedFlop =
          build(const MemoryConfiguration(backing: MemoryBacking.flop));
      final model =
          build(const MemoryConfiguration(backing: MemoryBacking.model));
      final behavioral = build(
          const MemoryConfiguration(backing: MemoryBacking.model),
          behavioralControl: true);
      await flop.build();
      await selectedFlop.build();
      await model.build();
      await behavioral.build();
      expect(model.subModules.whereType<MemoryModel>(), hasLength(1));
      expect(behavioral.subModules.whereType<Sequential>(), isEmpty);
      expect(behavioral.subModules.whereType<Mux>(), isEmpty);
      expect(selectedFlop.subModules.whereType<RegisterFile>(), hasLength(1));
      expect(model.definitionName, isNot(flop.definitionName));
      expect(behavioral.definitionName, isNot(model.definitionName));

      var bypassTransfers = 0;
      var fullReplacements = 0;
      for (var cycle = 0; cycle < 50; cycle++) {
        final time = cycle * 4 + 1;
        Simulator.registerAction(time, () {
          _compare(flop, model, cycle);
          _compare(flop, behavioral, cycle);
          _compare(flop, selectedFlop, cycle);
          reset.put(cycle == 0 || cycle == 28 ? 1 : 0);
          initial.put(cycle < 28 ? 0x56 : 0x9a);
          final empty = flop.empty.value == LogicValue.one;
          final full = flop.full.value == LogicValue.one;
          final bypassTransfer = bypass && empty && cycle % 3 == 0;
          final draining = cycle >= 14 && cycle < 19;
          final read =
              bypassTransfer || ((draining || cycle % 4 != 0) && !empty);
          final write = bypassTransfer ||
              (!draining && cycle % 5 != 0 && (!full || read));
          if (bypassTransfer) {
            bypassTransfers++;
          }
          if (full && read && write) {
            fullReplacements++;
          }
          readEnable.put(read ? 1 : 0);
          writeEnable.put(write ? 1 : 0);
          data.put(cycle == 10 ? LogicValue.ofString('10xz0011') : cycle);
        });
        Simulator.registerAction(time + 1, () => clk.put(1));
        Simulator.registerAction(time + 2, () {
          _compare(flop, model, cycle);
          _compare(flop, behavioral, cycle);
          _compare(flop, selectedFlop, cycle);
        });
        Simulator.registerAction(time + 3, () => clk.put(0));
      }
      await Simulator.run();
      expect(fullReplacements, greaterThan(0));
      if (bypass) {
        expect(bypassTransfers, greaterThan(0));
      }
    });
  }

  for (final bypass in [false, true]) {
    test('behavioral FIFO preserves uncertain controls with bypass $bypass',
        () async {
      final clk = Logic()..put(0);
      final reset = Logic()..put(1);
      final write = Logic()..put(0);
      final read = Logic()..put(0);
      final data = Logic(width: 8)..put(0);
      Fifo<Logic> build({required bool model}) => Fifo<Logic>(clk, reset,
          writeEnable: write,
          readEnable: read,
          writeData: data,
          depth: 3,
          generateBypass: bypass,
          generateError: true,
          generateOccupancy: true,
          initialValues: [0x12],
          storageImplementation:
              model ? registerFileModelFunctor : _bitwiseFlopStorage,
          behavioralControl: model);
      final rtl = build(model: false);
      final model = build(model: true);
      await rtl.build();
      await model.build();

      final cases = [
        (LogicValue.x, LogicValue.zero, LogicValue.zero),
        (LogicValue.z, LogicValue.zero, LogicValue.zero),
        (LogicValue.zero, LogicValue.x, LogicValue.zero),
        (LogicValue.zero, LogicValue.zero, LogicValue.x),
        (LogicValue.zero, LogicValue.x, LogicValue.one),
        (LogicValue.zero, LogicValue.one, LogicValue.x),
        (LogicValue.zero, LogicValue.z, LogicValue.zero),
      ];
      for (final (index, (rst, we, re)) in cases.indexed) {
        final time = index * 10 + 1;
        Simulator.registerAction(time, () {
          clk.put(0);
          reset.put(1);
          write.put(0);
          read.put(0);
        });
        Simulator.registerAction(time + 1, () => clk.put(1));
        Simulator.registerAction(time + 2, () {
          clk.put(0);
          reset.put(rst);
          write.put(we);
          read.put(re);
          data.put(LogicValue.ofString('10xz0011'));
        });
        Simulator.registerAction(time + 3, () => _compare(rtl, model, index));
        Simulator.registerAction(time + 4, () => clk.put(1));
        Simulator.registerAction(time + 5, () => _compare(rtl, model, index));
      }
      await Simulator.run();
    });
  }

  test('behavioral FIFO samples a derived clock like structural control',
      () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(1);
    final clockReset = Logic()..put(1);
    final derivedClock = Logic();
    final data = Logic(width: 8);
    Sequential(clk, reset: clockReset, resetValues: {
      derivedClock: 0,
      data: 0,
    }, [
      derivedClock < ~derivedClock,
      data < data + Const(1, width: 8),
    ]);
    Fifo<Logic> build({required bool model}) => Fifo<Logic>(derivedClock, reset,
        writeEnable: Const(1),
        readEnable: Const(0),
        writeData: data,
        depth: 2,
        generateOccupancy: true,
        storageImplementation: model ? registerFileModelFunctor : null,
        behavioralControl: model);
    final rtl = build(model: false);
    final model = build(model: true);
    await rtl.build();
    await model.build();

    Simulator.registerAction(1, () => clk.put(1));
    Simulator.registerAction(2, () {
      clk.put(0);
      clockReset.put(0);
    });
    Simulator.registerAction(3, () => clk.put(1));
    Simulator.registerAction(4, () {
      clk.put(0);
      reset.put(0);
    });
    Simulator.registerAction(5, () => clk.put(1));
    Simulator.registerAction(6, () => clk.put(0));
    Simulator.registerAction(7, () => clk.put(1));
    Simulator.registerAction(8, () {
      _compare(rtl, model, 0);
      expect(model.readData.value, LogicValue.ofInt(3, 8));
      expect(model.occupancy!.value, LogicValue.ofInt(1, 2));
    });
    await Simulator.run();
  });

  test('behavioral FIFO propagates invalid clocks like structural control',
      () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(1);
    Fifo<Logic> build({required bool model}) => Fifo<Logic>(clk, reset,
        writeEnable: Const(0),
        readEnable: Const(0),
        writeData: Const(0, width: 8),
        depth: 2,
        generateOccupancy: true,
        storageImplementation: model ? registerFileModelFunctor : null,
        behavioralControl: model);
    final rtl = build(model: false);
    final model = build(model: true);
    await rtl.build();
    await model.build();
    Simulator.registerAction(1, () => clk.put(1));
    Simulator.registerAction(2, () {
      clk.put(0);
      reset.put(0);
    });
    Simulator.registerAction(3, () => clk.put(LogicValue.x));
    Simulator.registerAction(4, () => _compare(rtl, model, 0));
    Simulator.registerAction(5, () => clk.put(0));
    Simulator.registerAction(6, () => _compare(rtl, model, 1));
    await Simulator.run();
  });

  test('behavioral FIFO requires model storage and guards structural exports',
      () async {
    Fifo<Logic> build(
            {RegisterFileFunctor? storage,
            List<dynamic>? initialValues,
            bool behavioral = true}) =>
        Fifo<Logic>(Logic(), Logic(),
            writeEnable: Logic(),
            readEnable: Logic(),
            writeData: Logic(width: 8),
            depth: 2,
            storageImplementation: storage,
            initialValues: initialValues,
            behavioralControl: behavioral);
    expect(build, throwsArgumentError);
    final supported = build(storage: registerFileModelFunctor);
    final unsupported =
        build(storage: registerFileModelFunctor, initialValues: [1]);
    await supported.build();
    await unsupported.build();
    expect(supported.dumpSystemVerilog(), contains('module Fifo_'));
    expect(unsupported.dumpSystemVerilog, throwsUnsupportedError);
    expect(
        () => generateModelSystemCHierarchy(supported,
            select: (module) => module is MemoryModel),
        throwsA(isA<UnsupportedSystemCModuleException>()));
  });

  for (final bypass in [false, true]) {
    for (final occupancy in [false, true]) {
      test('FIFO execution replay, bypass $bypass occupancy $occupancy',
          () async {
        final clk = Logic()..put(0);
        final reset = Logic()..put(1);
        final writeEnable = Logic()..put(0);
        final readEnable = Logic()..put(0);
        final data = Logic(width: 8)..put(0);
        final initial = Logic(width: 8)..put(0x56);
        Fifo<Logic> build({bool behavioralControl = false}) => Fifo<Logic>(
              clk,
              reset,
              writeEnable: writeEnable,
              readEnable: readEnable,
              writeData: data,
              depth: 3,
              generateBypass: bypass,
              generateError: true,
              generateOccupancy: occupancy,
              initialValues: [initial],
              memoryConfiguration:
                  const MemoryConfiguration(backing: MemoryBacking.model),
              behavioralControl: behavioralControl,
            );
        final fifo = build(behavioralControl: true);
        final copy = build();
        await fifo.build();
        await copy.build();

        Future<void> action(void Function() fn) async {
          var ran = false;
          Simulator.registerAction(Simulator.time + 1, () {
            fn();
            ran = true;
          });
          while (!ran) {
            await Simulator.tick();
          }
        }

        Future<void> cycle(int write, int read, Object value,
            {int resetValue = 0}) async {
          await action(() {
            reset.put(resetValue);
            writeEnable.put(write);
            readEnable.put(read);
            data.put(value);
          });
          await action(() => clk.put(1));
          await action(() => clk.put(0));
        }

        Map<String, LogicValue> outputs() =>
            fifo.outputs.map((key, value) => MapEntry(key, value.value));

        Future<void> replay(List<(int, int, Object)> steps) async {
          final image = fifo.snapshotExecution();
          final portable = fifo.portableExecutionImage();
          final initialOutputs = outputs();
          final savedReset = reset.value;
          final savedWrite = writeEnable.value;
          final savedRead = readEnable.value;
          final savedData = data.value;
          final expected = <Map<String, LogicValue>>[];
          for (final (write, read, value) in steps) {
            await cycle(write, read, value);
            expected.add(outputs());
          }
          await cycle(0, 0, 0, resetValue: 1);
          await action(() {
            reset.put(savedReset);
            writeEnable.put(savedWrite);
            readEnable.put(savedRead);
            data.put(savedData);
          });
          fifo.restoreExecution(image);
          copy.restorePortableExecutionImage(portable);
          expect(outputs(), initialOutputs);
          _compare(fifo, copy, -1);
          for (final (index, (write, read, value)) in steps.indexed) {
            await cycle(write, read, value);
            expect(outputs(), expected[index], reason: 'replay step $index');
            _compare(fifo, copy, index);
          }
        }

        await cycle(0, 0, 0, resetValue: 1);
        expect(fifo.readData.value, LogicValue.ofInt(0x56, 8));
        await cycle(0, 1, 0);
        expect(fifo.empty.value, LogicValue.one);
        await replay([
          if (bypass) (1, 1, 0x78),
          (1, 0, LogicValue.ofString('10xz0011')),
          (1, 0, 0x22),
          (0, 1, 0),
        ]);
        await cycle(0, 1, 0);
        await cycle(1, 0, LogicValue.ofString('10xz0011'));
        await cycle(1, 0, 0x22);
        expect(fifo.readData.value, LogicValue.ofString('10xz0011'));
        await replay([
          (1, 0, 0x33),
          (0, 1, 0),
          (0, 1, 0),
          (0, 1, 0),
        ]);
        await cycle(1, 0, 0x22);
        await cycle(1, 0, 0x33);
        await cycle(1, 0, 0x44);
        expect(fifo.full.value, LogicValue.one);
        await replay([
          (1, 1, 0x55),
          (0, 1, 0),
          (0, 1, 0),
          (0, 1, 0),
        ]);
        expect(fifo.empty.value, LogicValue.one);
        initial.put(0x9a);
        await cycle(0, 0, 0, resetValue: 1);
        expect(fifo.readData.value, LogicValue.ofInt(0x9a, 8));
      });
    }
  }

  test('FIFO execution transactions reject unsupported and unsafe requests',
      () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(0);
    Fifo<Logic> build(MemoryConfiguration? config, {int depth = 2}) =>
        Fifo<Logic>(
          clk,
          reset,
          writeEnable: Const(0),
          readEnable: Const(0),
          writeData: Const(0, width: 8),
          depth: depth,
          memoryConfiguration: config,
        );
    final fifo = build(const MemoryConfiguration(backing: MemoryBacking.model));
    final other = build(const MemoryConfiguration(backing: MemoryBacking.model),
        depth: 3);
    final flop = build(null);
    await fifo.build();
    await other.build();
    await flop.build();
    final endpoint = fifo.stateTransactions;
    expect(endpoint.capabilities.atomicRestore, isFalse);
    expect(endpoint.capabilities.snapshotQuiescence,
        StateTransactionQuiescence.required);
    expect(flop.stateTransactions.capabilities.supportsSnapshot, isFalse);
    expect(flop.snapshotExecution, throwsUnsupportedError);
    expect(flop.portableExecutionImage, throwsUnsupportedError);
    final portable = fifo.portableExecutionImage();
    final dir = await Directory.systemTemp.createTemp('fifo_execution_');
    try {
      final file = File('${dir.path}/image.txt');
      await file.writeAsString(portable);
      fifo.restorePortableExecutionImage(await file.readAsString());
      expect(fifo.portableExecutionImage(), portable);
    } finally {
      await dir.delete(recursive: true);
    }
    final duplicate = portable.trim().split(RegExp(r'\s+'));
    duplicate[3] = '2';
    final addressWidth =
        fifo.subModules.whereType<MemoryModel>().single.addrWidth;
    final address = '0' * addressWidth;
    duplicate.insertAll(4, [address, '00000000', address, '11111111']);
    expect(() => other.restorePortableExecutionImage(portable),
        throwsFormatException);
    for (final invalid in [
      '',
      '$portable extra',
      portable.replaceFirst('RHCL_FIFO_EXEC_V1', 'RHCL_FIFO_EXEC_V2'),
      portable.replaceFirst(RegExp(r'\n[01xz]+\n$'), '\ninvalid\n'),
      duplicate.join(' '),
    ]) {
      expect(() => fifo.restorePortableExecutionImage(invalid),
          throwsFormatException);
      expect(fifo.portableExecutionImage(), portable);
    }
    final request =
        StateTransactionRequest<FifoExecutionImage>.snapshot(transactionId: 7);
    expect(() => endpoint.transact(request), throwsStateError);
    final image = endpoint.transact(request, quiescent: true).image!;
    final otherBefore =
        other.outputs.map((key, value) => MapEntry(key, value.value));
    expect(() => other.restoreExecution(image), throwsArgumentError);
    expect(other.outputs.map((key, value) => MapEntry(key, value.value)),
        otherBefore);
    var checkedBoundary = false;
    Simulator.registerAction(1, () {
      expect(fifo.snapshotExecution, throwsStateError);
      expect(() => fifo.restoreExecution(image), throwsStateError);
      expect(fifo.portableExecutionImage, throwsStateError);
      expect(
          () => fifo.restorePortableExecutionImage(portable), throwsStateError);
      checkedBoundary = true;
    });
    while (!checkedBoundary) {
      await Simulator.tick();
    }
    expect(
        () => endpoint.transact(
            StateTransactionRequest<FifoExecutionImage>.restore(
                transactionId: 8, image: image)),
        throwsStateError);
    expect(
        endpoint
            .transact(
                StateTransactionRequest<FifoExecutionImage>.restore(
                    transactionId: 8, image: image),
                quiescent: true)
            .transactionId,
        8);
    var raised = false;
    Simulator.registerAction(Simulator.time + 1, () {
      clk.put(1);
      raised = true;
    });
    while (!raised) {
      await Simulator.tick();
    }
    final beforeMismatch = fifo.portableExecutionImage();
    expect(
        () => fifo.restorePortableExecutionImage(portable), throwsStateError);
    expect(fifo.portableExecutionImage(), beforeMismatch);
  });

  test('FIFO execution snapshot restores structured payloads', () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(1);
    final write = Logic()..put(0);
    final data = _Payload()..put(0x1234);
    final fifo = Fifo<_Payload>(clk, reset,
        writeEnable: write,
        readEnable: Const(0),
        writeData: data,
        depth: 2,
        storageImplementation: registerFileModelFunctor,
        behavioralControl: true);
    await fifo.build();
    Future<void> action(void Function() fn) async {
      var ran = false;
      Simulator.registerAction(Simulator.time + 1, () {
        fn();
        ran = true;
      });
      while (!ran) {
        await Simulator.tick();
      }
    }

    await action(() => clk.put(1));
    await action(() => clk.put(0));
    await action(() {
      reset.put(0);
      write.put(1);
    });
    await action(() => clk.put(1));
    await action(() => clk.put(0));
    await action(() => write.put(0));
    expect(fifo.empty.value, LogicValue.zero, reason: 'before snapshot');
    final image = fifo.snapshotExecution();
    await action(() => reset.put(1));
    await action(() => clk.put(1));
    await action(() => clk.put(0));
    await action(() {
      reset.put(0);
    });
    expect(fifo.empty.value, LogicValue.one);
    fifo.restoreExecution(image);
    expect(fifo.empty.value, LogicValue.zero);
    expect(fifo.readData.value, LogicValue.ofInt(0x1234, 16));
  });

  test('FIFO images reject incompatible reset values and payload layouts',
      () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(0);
    Fifo<Logic> build(int initial) => Fifo<Logic>(
          clk,
          reset,
          writeEnable: Const(0),
          readEnable: Const(0),
          writeData: Logic(width: 16),
          depth: 2,
          initialValues: [initial],
          storageImplementation: registerFileModelFunctor,
        );
    final source = build(1);
    final differentReset = build(2);
    final structured = Fifo<_Payload>(
      clk,
      reset,
      writeEnable: Const(0),
      readEnable: Const(0),
      writeData: _Payload(),
      depth: 2,
      initialValues: [1],
      storageImplementation: registerFileModelFunctor,
    );
    await source.build();
    await differentReset.build();
    await structured.build();
    final image = source.snapshotExecution();
    final portable = source.portableExecutionImage();
    expect(() => differentReset.restorePortableExecutionImage(portable),
        throwsFormatException);
    expect(structured.portableExecutionImage, throwsUnsupportedError);
    final resetOutputs =
        differentReset.outputs.map((key, value) => MapEntry(key, value.value));
    final structuredOutputs =
        structured.outputs.map((key, value) => MapEntry(key, value.value));
    expect(() => differentReset.restoreExecution(image), throwsArgumentError);
    expect(() => structured.restoreExecution(image), throwsArgumentError);
    expect(differentReset.outputs.map((k, v) => MapEntry(k, v.value)),
        resetOutputs);
    expect(structured.outputs.map((k, v) => MapEntry(k, v.value)),
        structuredOutputs);
  });

  for (final stages in [2, 3]) {
    test('async FIFO execution replay with $stages synchronizer stages',
        () async {
      final writeClk = Logic()..put(0);
      final readClk = Logic()..put(0);
      final writeReset = Logic()..put(1);
      final readReset = Logic()..put(1);
      final write = Logic()..put(0);
      final read = Logic()..put(0);
      final data = Logic(width: 8)..put(0);
      AsyncFifo<Logic> build({int syncStages = 2, bool model = true}) =>
          AsyncFifo<Logic>(
            writeClk: writeClk,
            readClk: readClk,
            writeReset: writeReset,
            readReset: readReset,
            writeEnable: write,
            readEnable: read,
            writeData: data,
            depth: 4,
            syncStages: syncStages,
            memoryConfiguration: model
                ? const MemoryConfiguration(backing: MemoryBacking.model)
                : null,
          );
      final fifo = build(syncStages: stages);
      final copy = build(syncStages: stages);
      final incompatible = build(syncStages: stages + 1);
      final flop = build(syncStages: stages, model: false);
      for (final module in [fifo, copy, incompatible, flop]) {
        await module.build();
      }

      Future<void> action(void Function() fn) async {
        var ran = false;
        Simulator.registerAction(Simulator.time + 1, () {
          fn();
          ran = true;
        });
        while (!ran) {
          await Simulator.tick();
        }
      }

      Future<void> pulse({bool wr = false, bool rd = false}) async {
        await action(() {
          if (wr) {
            writeClk.put(1);
          }
          if (rd) {
            readClk.put(1);
          }
        });
        await action(() {
          if (wr) {
            writeClk.put(0);
          }
          if (rd) {
            readClk.put(0);
          }
        });
      }

      Future<void> step((bool, bool, int, int, Object) next) async {
        final (wr, rd, wen, ren, value) = next;
        await action(() {
          write.put(wen);
          read.put(ren);
          data.put(value);
        });
        await pulse(wr: wr, rd: rd);
      }

      Map<String, LogicValue> outputs(AsyncFifo<Logic> target) =>
          target.outputs.map((key, value) => MapEntry(key, value.value));

      Future<void> replay(List<(bool, bool, int, int, Object)> steps) async {
        final image = fifo.snapshotExecution();
        final portable = fifo.portableExecutionImage();
        final initialOutputs = outputs(fifo);
        final savedWrite = write.value;
        final savedRead = read.value;
        final savedData = data.value;
        final expected = <Map<String, LogicValue>>[];
        for (final operation in steps) {
          await step(operation);
          expected.add(outputs(fifo));
        }
        await action(() {
          writeReset.put(1);
          readReset.put(1);
          write.put(0);
          read.put(0);
        });
        await pulse(wr: true, rd: true);
        await action(() {
          writeReset.put(0);
          readReset.put(0);
          write.put(savedWrite);
          read.put(savedRead);
          data.put(savedData);
        });
        fifo.restoreExecution(image);
        copy.restorePortableExecutionImage(portable);
        expect(outputs(fifo), initialOutputs);
        expect(outputs(copy), initialOutputs);
        for (final (index, operation) in steps.indexed) {
          await step(operation);
          expect(outputs(fifo), expected[index], reason: 'step $index');
          expect(outputs(copy), expected[index], reason: 'copy step $index');
        }
      }

      await pulse(wr: true, rd: true);
      await action(() {
        writeReset.put(0);
        readReset.put(0);
      });
      final value = LogicValue.ofString('10xz0011');
      await step((true, false, 1, 0, value));
      await action(() => write.put(0));
      expect(fifo.empty.value, LogicValue.one);
      expect(fifo.readData.value, value);
      final image = fifo.snapshotExecution();
      final portable = fifo.portableExecutionImage();
      final before = outputs(incompatible);
      expect(() => incompatible.restoreExecution(image), throwsArgumentError);
      expect(() => incompatible.restorePortableExecutionImage(portable),
          throwsFormatException);
      expect(outputs(incompatible), before);
      expect(flop.stateTransactions.capabilities.supportsSnapshot, isFalse);
      expect(flop.snapshotExecution, throwsUnsupportedError);
      expect(
          () => fifo.stateTransactions.transact(
              StateTransactionRequest<FifoExecutionImage>.snapshot(
                  transactionId: 1)),
          throwsStateError);
      var boundaryChecked = false;
      await action(() {
        expect(fifo.snapshotExecution, throwsStateError);
        expect(() => fifo.restoreExecution(image), throwsStateError);
        boundaryChecked = true;
      });
      expect(boundaryChecked, isTrue);

      await step((false, true, 0, 0, 0));
      expect(fifo.empty.value, LogicValue.one);
      await replay([
        for (var i = 1; i < stages; i++) (false, true, 0, 0, 0),
        (false, true, 0, 1, 0),
      ]);
      expect(fifo.empty.value, LogicValue.one);
      await step((true, false, 0, 0, 0));
      await replay([
        for (var i = 1; i < stages; i++) (true, false, 0, 0, 0),
        (true, true, 1, 0, 0x7a),
        for (var i = 0; i < stages; i++) (false, true, 0, 0, 0),
        (false, true, 0, 1, 0),
      ]);
      for (var i = 0; i < stages; i++) {
        await step((true, false, 0, 0, 0));
      }
      for (var i = 0; i < 4; i++) {
        await step((true, false, 1, 0, 0x30 + i));
      }
      expect(fifo.full.value, LogicValue.one);
      await replay([
        for (var i = 0; i < stages; i++) (false, true, 0, 0, 0),
        for (var i = 0; i < 4; i++) (false, true, 0, 1, 0),
        for (var i = 0; i < stages; i++) (true, false, 0, 0, 0),
      ]);
      expect(fifo.empty.value, LogicValue.one);
      expect(fifo.full.value, LogicValue.zero);
      await action(() => readReset.put(1));
      await pulse(rd: true);
      await action(() => readReset.put(0));
      await replay([
        for (var i = 0; i < stages; i++) (false, true, 0, 0, 0),
        for (var i = 0; i < stages; i++) (true, false, 0, 0, 0),
      ]);
    });
  }

  test('async FIFO model matches flops across independent clocks', () async {
    final writeClk = Logic()..put(0);
    final readClk = Logic()..put(0);
    final writeReset = Logic()..put(1);
    final readReset = Logic()..put(1);
    final writeEnable = Logic()..put(0);
    final readEnable = Logic()..put(0);
    final data = Logic(width: 8)..put(0);
    AsyncFifo<Logic> build(MemoryConfiguration? configuration) =>
        AsyncFifo<Logic>(
          writeClk: writeClk,
          readClk: readClk,
          writeReset: writeReset,
          readReset: readReset,
          writeEnable: writeEnable,
          writeData: data,
          readEnable: readEnable,
          depth: 4,
          storageImplementation:
              configuration == null ? _bitwiseFlopStorage : null,
          memoryConfiguration: configuration,
        );
    final flop = build(null);
    final model =
        build(const MemoryConfiguration(backing: MemoryBacking.model));
    await flop.build();
    await model.build();
    expect(model.subModules.whereType<MemoryModel>(), hasLength(1));
    expect(model.definitionName, isNot(flop.definitionName));

    var writes = 0;
    var reads = 0;
    var simultaneousEdges = 0;
    var fullCycles = 0;
    for (var time = 1; time <= 260; time++) {
      Simulator.registerAction(time, () {
        _compare(flop, model, time);
        if (flop.full.value == LogicValue.one) {
          fullCycles++;
        }
        writeReset.put(time < 20 || (time >= 120 && time < 135) ? 1 : 0);
        readReset.put(time < 20 || (time >= 120 && time < 140) ? 1 : 0);
        if (time % 10 == 0) {
          writeEnable.put(flop.full.value == LogicValue.zero ? 1 : 0);
          data.put(time == 80 ? LogicValue.ofString('10xz0011') : time ~/ 10);
        }
        if (time % 14 == 0) {
          readEnable.put(flop.empty.value == LogicValue.zero ? 1 : 0);
        }
        if (time % 10 == 2) {
          if (writeReset.value == LogicValue.zero &&
              writeEnable.value == LogicValue.one &&
              flop.full.value == LogicValue.zero) {
            writes++;
          }
          writeClk.put(1);
        } else if (time % 10 == 7) {
          writeClk.put(0);
        }
        if (time % 14 == 2) {
          if (readReset.value == LogicValue.zero &&
              readEnable.value == LogicValue.one &&
              flop.empty.value == LogicValue.zero) {
            reads++;
          }
          readClk.put(1);
        } else if (time % 14 == 9) {
          readClk.put(0);
        }
        if (time % 10 == 2 && time % 14 == 2) {
          simultaneousEdges++;
        }
      });
    }
    await Simulator.run();
    expect(writes, greaterThan(0));
    expect(reads, greaterThan(0));
    expect(fullCycles, greaterThan(0));
    expect(simultaneousEdges, greaterThan(1));
  });

  for (final (label, storage, storedBits) in [
    ('model', registerFileModelFunctor, '10xz001101001000'),
    ('flop', null, '10xx001101001000'),
  ]) {
    test('$label-backed FIFOs retain structured payloads', () async {
      final clk = Logic()..put(0);
      final reset = Logic()..put(1);
      final enable = Logic()..put(0);
      final data = _Payload();
      final fifo = Fifo<_Payload>(
        clk,
        reset,
        writeEnable: enable,
        readEnable: Const(0),
        writeData: data,
        depth: 4,
        storageImplementation: storage,
      );
      final asyncFifo = AsyncFifo<_Payload>(
        writeClk: clk,
        readClk: clk,
        writeReset: reset,
        readReset: reset,
        writeEnable: enable,
        writeData: data,
        readEnable: Const(0),
        depth: 4,
        storageImplementation: storage,
      );
      await fifo.build();
      await asyncFifo.build();
      expect(fifo.readData, isA<_Payload>());
      expect(asyncFifo.readData, isA<_Payload>());
      Simulator.registerAction(1, () => clk.put(1));
      Simulator.registerAction(2, () {
        clk.put(0);
        reset.put(0);
        data.put(LogicValue.ofString('10xz001101001000'));
        enable.put(1);
      });
      Simulator.registerAction(3, () => clk.put(1));
      Simulator.registerAction(4, () {
        final expected = LogicValue.ofString(storedBits);
        expect(fifo.readData.value, expected);
        expect(asyncFifo.readData.value, expected);
      });
      await Simulator.run();
    });
  }

  test('FIFO core functor selects model-backed storage', () async {
    final request = FifoCoreRequest<Logic>(
      clk: Logic(),
      reset: Logic(),
      enqueue: Logic(),
      dequeue: Logic(),
      payload: Logic(width: 8),
    );
    final flop =
        FifoCoreFunctor<Logic>(depth: 4).construct(request, name: 'flop_core');
    final model = FifoCoreFunctor<Logic>(
            depth: 4,
            memoryConfiguration:
                const MemoryConfiguration(backing: MemoryBacking.model))
        .construct(request, name: 'model_core');
    await flop.module.build();
    await model.module.build();
    expect(model.module.definitionName, isNot(flop.module.definitionName));
    expect(model.module.subModules.whereType<MemoryModel>(), hasLength(1));
  });

  test('FIFO backing selection rejects conflicting and synchronous policies',
      () {
    const model = MemoryConfiguration(backing: MemoryBacking.model);
    const sram = MemoryConfiguration(
        backing: MemoryBacking.sram,
        sramFunctor: synchronousRegisterFileFunctor);
    const automaticSram =
        MemoryConfiguration(sramFunctor: synchronousRegisterFileFunctor);
    expect(model.selectRegisterFileFunctor(), same(registerFileModelFunctor));
    expect(
        const MemoryConfiguration(backing: MemoryBacking.flop)
            .selectRegisterFileFunctor(),
        same(flopRegisterFileFunctor));
    expect(sram.selectRegisterFileFunctor, throwsUnsupportedError);
    expect(automaticSram.selectRegisterFileFunctor, throwsUnsupportedError);
    expect(() => sram.selectRegisterFileArray<Logic>(), throwsUnsupportedError);
    expect(
        () => FifoCoreFunctor<Logic>(
              depth: 4,
              memoryConfiguration: model,
              storageImplementation: registerFileModelFunctor,
            ),
        throwsArgumentError);
    expect(
        () => Fifo<Logic>(
              Logic(),
              Logic(),
              writeEnable: Logic(),
              writeData: Logic(width: 8),
              readEnable: Logic(),
              depth: 4,
              memoryConfiguration: sram,
            ),
        throwsUnsupportedError);
  });
}

void _compare(Module flop, Module model, int cycle) {
  expect(model.outputs.keys, unorderedEquals(flop.outputs.keys));
  for (final name in flop.outputs.keys) {
    expect(model.output(name).value, flop.output(name).value,
        reason: '$cycle $name');
  }
}

class _Payload extends LogicStructure {
  _Payload({super.name})
      : super([Logic(name: 'low', width: 8), Logic(name: 'high', width: 8)]);

  @override
  _Payload clone({String? name}) => _Payload(name: name);
}
