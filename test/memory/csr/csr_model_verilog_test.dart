// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// csr_model_verilog_test.dart
// Behavioral Verilog replay and portable image interchange.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

import '../../environment/systemc_test_utils.dart';

import 'csr_model_test.dart' show csrSoftwareTestConfig;

Future<void> _run(
    String directory, String executable, List<String> args) async {
  final result =
      await Process.run(executable, args, workingDirectory: directory);
  expect(result.exitCode, 0,
      reason: '$executable: ${result.stdout}\n${result.stderr}');
}

void main() {
  tearDown(Simulator.reset);

  test('large CSR identities compile and preserve execution images', () async {
    final top = CsrTop(
      config: CsrTopConfig(
        name: 'large',
        blockSize: 512,
        blocks: [
          CsrBlockConfig(name: 'block', baseAddr: 0, registers: [
            for (var index = 0; index < 256; index++)
              CsrInstanceConfig(
                arch: CsrConfig(
                    name: 'r$index',
                    access: CsrAccess.readWrite,
                    fields: const [],
                    isBackdoorReadable: false,
                    isBackdoorWritable: false),
                addr: index,
                width: 32,
              ),
          ]),
        ],
      ),
      clk: Logic()..put(0),
      reset: Logic()..put(0),
      frontRead: null,
      frontWrite: null,
      implementationConfiguration: CsrImplementationConfiguration.model,
    );
    await top.build();
    final model = top.model!
      ..load({}, replace: true)
      ..poke(255, LogicValue.ofInt(0xdeadbeef, 32));
    final image = model.portableExecutionImage();
    final directory = await Directory.systemTemp.createTemp('hcl_csr_large_');
    try {
      await File('${directory.path}/image.txt').writeAsString(image);
      await File('${directory.path}/csr.sv')
          .writeAsString(generateModelSystemVerilog(top, 'LargeCsr')!);
      await File('${directory.path}/test.sv').writeAsString(r'''
module tb;
  logic clk, reset;
  LargeCsr dut(.clk(clk), .reset(reset));
  initial begin
    clk=0; reset=0; #1;
    dut.load_execution("image.txt");
    dut.save_execution("saved.txt"); $finish;
  end
endmodule
''');
      if (!SimCompare.canRunIcarus()) {
        return;
      }
      await _run(directory.path, 'iverilog',
          ['-g2012', '-o', 'sim', 'csr.sv', 'test.sv']);
      await _run(directory.path, 'vvp', ['sim']);
      expect(await File('${directory.path}/saved.txt').readAsString(), image);
    } finally {
      await directory.delete(recursive: true);
    }
  });

  test('behavioral Verilog exchanges wide-address and wide-value storage',
      () async {
    final address = (BigInt.one << 72) + BigInt.from(5);
    final top = CsrTop(
      config: CsrTopConfig.wide(
        name: 'wide',
        blockSize: BigInt.one,
        blocks: [
          CsrBlockConfig.wide(
            name: 'b',
            baseAddr: address,
            registers: [
              CsrInstanceConfig.wide(
                arch: CsrConfig(
                    name: 'r', access: CsrAccess.readWrite, fields: const []),
                addr: BigInt.zero,
                width: 80,
              ),
            ],
          ),
        ],
      ),
      clk: Logic()..put(0),
      reset: Logic()..put(0),
      frontRead: null,
      frontWrite: null,
      implementationConfiguration: CsrImplementationConfiguration.model,
    );
    final value = LogicValue.ofString('10x0' * 20);
    final model = top.model!..pokeBigInt(address, value);
    final image = model.portableSnapshot();
    final directory = await Directory.systemTemp.createTemp('hcl_csr_wide_');
    try {
      final path = directory.path;
      await File('$path/image.txt').writeAsString(image);
      await File('$path/csr.sv')
          .writeAsString(generateModelSystemVerilog(top, 'WideCsr')!);
      await File('$path/test.sv').writeAsString(r'''
module tb;
  logic clk, reset;
  WideCsr dut(.clk(clk), .reset(reset));
  initial begin
    clk=0; reset=0; #1;
    dut.load_storage("image.txt");
    dut.save_storage("saved.txt"); $finish;
  end
endmodule
''');
      if (!SimCompare.canRunIcarus()) {
        return;
      }
      await _run(path, 'iverilog', [
        '-g2012',
        '-o',
        'sim',
        'csr.sv',
        'test.sv',
      ]);
      await _run(path, 'vvp', ['sim']);
      expect(await File('$path/saved.txt').readAsString(), image);
    } finally {
      await directory.delete(recursive: true);
    }
  });

  for (final asyncReset in [false, true]) {
    test(
        'behavioral Verilog matches split and backdoor CSR signals '
        'async=$asyncReset', () async {
      final clk = Logic()..put(0);
      final reset = Logic()..put(0);
      final read = DataPortInterface(8, 8)
        ..en.put(1)
        ..addr.put(0);
      final write = DataPortInterface(8, 8)
        ..en.put(0)
        ..addr.put(0)
        ..data.put(0);
      final top = CsrTop(
        config: csrSoftwareTestConfig(asyncReset: asyncReset),
        clk: clk,
        reset: reset,
        frontRead: read,
        frontWrite: write,
        allowLargerRegisters: true,
        implementationConfiguration: const CsrImplementationConfiguration(
            implementation: CsrImplementation.model),
      );
      for (final port in top.backdoorInterfaces.expand((ports) => ports)) {
        port.wrEn?.put(0);
        port.wrData?.put(0);
      }
      await top.build();
      final model = top.model!;
      final bench = StringBuffer('module tb;\n');
      for (final port in model.description.inputPorts.entries) {
        bench.writeln('  logic [${port.value - 1}:0] ${port.key};');
      }
      for (final port in model.description.outputPorts.entries) {
        bench.writeln('  wire [${port.value - 1}:0] ${port.key};');
      }
      final names = [
        ...model.description.inputPorts.keys,
        ...model.description.outputPorts.keys,
      ];
      bench
        ..writeln('  CsrModel dut('
            '${names.map((name) => '.$name($name)').join(',')});')
        ..writeln('  initial begin');
      for (final input in top.inputs.entries) {
        final value = input.value.value;
        bench.writeln("    ${input.key}=${value.width}'b"
            '${value.toString(includeWidth: false)};');
      }
      bench.writeln('    #1;');
      var phase = 0;
      void record() {
        for (final input in top.inputs.entries) {
          final value = input.value.value;
          bench.writeln("    ${input.key}=${value.width}'b"
              '${value.toString(includeWidth: false)};');
        }
        bench.writeln('    #1;');
        for (final output in top.outputs.entries) {
          final value = output.value.value;
          final bits = value.toString(includeWidth: false);
          bench.writeln("    if(${output.key} !== ${value.width}'b$bits)"
              ' \$fatal(1,"phase $phase ${output.key}: got %b expected $bits",'
              ' ${output.key});');
        }
        phase++;
      }

      Future<void> cycle(Object addr, Object data,
          {Object enable = 1, Object hwEnable = 0, Object hwData = 0}) async {
        write
          ..addr.inject(addr)
          ..data.inject(data)
          ..en.inject(enable);
        read.addr.inject(addr);
        final hardware = top.getBackdoorPortsByName('control', 'plain');
        hardware.wrEn!.inject(hwEnable);
        hardware.wrData!.inject(hwData);
        await Simulator.tick();
        record();
        clk.inject(1);
        await Simulator.tick();
        record();
        clk.inject(0);
        await Simulator.tick();
        record();
      }

      reset.inject(1);
      await Simulator.tick();
      clk.inject(1);
      await Simulator.tick();
      record();
      clk.inject(0);
      reset.inject(0);
      await Simulator.tick();
      record();
      await cycle(25, 0xa5);
      await cycle(26, 0x5a);
      await cycle(24, 0xff);
      await cycle(1, 0xff);
      await cycle(4, 0x34, hwEnable: 1, hwData: 0xbeef);
      await cycle(80, 0, enable: 0, hwEnable: 1, hwData: 0xabcd);
      await cycle(4, LogicValue.ofString('10xz0101'));
      await cycle(25, LogicValue.ofString('1010z101'), enable: LogicValue.x);
      await cycle(LogicValue.ofString('000xx001'), 0xff,
          hwEnable: 1, hwData: 0x1234);
      reset.inject(1);
      await Simulator.tick();
      clk.inject(1);
      await Simulator.tick();
      record();
      clk.inject(0);
      reset.inject(0);
      await Simulator.tick();
      record();
      clk.inject(LogicValue.x);
      await Simulator.tick();
      record();
      bench.writeln(r'    $finish; end endmodule');

      final directory = await Directory.systemTemp.createTemp('hcl_csr_sv_');
      try {
        final path = directory.path;
        await File('$path/csr.sv')
            .writeAsString(generateModelSystemVerilog(top, 'CsrModel')!);
        await File('$path/test.sv').writeAsString(bench.toString());
        if (!SimCompare.canRunIcarus()) {
          return;
        }
        await _run(
            path, 'iverilog', ['-g2012', '-o', 'sim', 'csr.sv', 'test.sv']);
        await _run(path, 'vvp', ['sim']);
      } finally {
        await directory.delete(recursive: true);
      }
    });
  }

  test('Dart, SystemC and Verilog exchange and replay CSR images',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    if (!canRunSystemC()) {
      return;
    }
    final clk = Logic()..put(0);
    final reset = Logic()..put(0);
    final read = DataPortInterface(8, 8)
      ..en.put(1)
      ..addr.put(4);
    final write = DataPortInterface(8, 8)
      ..en.put(0)
      ..addr.put(4)
      ..data.put(0);
    final top = CsrTop(
      config: csrSoftwareTestConfig(),
      clk: clk,
      reset: reset,
      frontRead: read,
      frontWrite: write,
      allowLargerRegisters: true,
      implementationConfiguration: CsrImplementationConfiguration.model,
    );
    await top.build();
    final model = top.model!
      ..load({}, replace: true)
      ..poke(4, LogicValue.ofString('000100100011x101'));
    final initial = model.portableExecutionImage();
    final directory = await Directory.systemTemp.createTemp('hcl_csr_verilog_');
    try {
      final path = directory.path;
      await File('$path/dart.txt').writeAsString(initial);
      await File('$path/csr.h')
          .writeAsString(model.generateSystemC(className: 'CsrModel'));
      await File('$path/csr.sv')
          .writeAsString(generateModelSystemVerilog(top, 'CsrModel')!);

      final cpp = StringBuffer('''
#include "csr.h"
#include <fstream>
#include <iterator>
int sc_main(int argc,char**) {
  CsrModel dut("dut");
''');
      for (final (ports, direction) in [
        (model.description.inputPorts, 'input'),
        (model.description.outputPorts, 'output'),
      ]) {
        for (final port in ports.entries) {
          final type = port.value == 1
              ? 'sc_dt::sc_logic'
              : 'sc_dt::sc_lv<${port.value}>';
          cpp
            ..writeln('  sc_core::sc_signal<$type> ${port.key};')
            ..writeln('  dut.${port.key}(${port.key});');
          if (direction == 'input') {
            cpp.writeln(port.value == 1
                ? '  ${port.key}=sc_dt::SC_LOGIC_0;'
                : '  ${port.key}=$type(0);');
          }
        }
      }
      cpp.writeln('''
  sc_core::sc_start(1,sc_core::SC_NS);
  if(argc>1) {
    std::ifstream input("verilog.txt");
    std::string image((std::istreambuf_iterator<char>(input)),{});
    dut.restore_portable_execution_image(image);
    if(dut.peek(4)!=CsrModel::word(0x123c)) return 3;
    std::ofstream output("systemc_roundtrip.txt");
    output << dut.portable_execution_image();
    return output.good() ? 0 : 4;
  }
  std::ifstream input("dart.txt");
  std::string image((std::istreambuf_iterator<char>(input)),{});
  dut.restore_portable_execution_image(image);
  if(dut.portable_execution_image()!=image) return 1;
  dut.poke(4,CsrModel::word(0x1234));
  sc_core::sc_start(1,sc_core::SC_NS);
  std::ofstream output("systemc.txt");
  output << dut.portable_execution_image();
  return output.good() ? 0 : 2;
}
''');
      await File('$path/test.cpp').writeAsString(cpp.toString());
      await _run(path, 'g++', [
        '-std=c++17',
        ...systemCHeaderArguments,
        'test.cpp',
        '-lsystemc',
        '-o',
        'systemc_test',
      ]);
      await _run(path, './systemc_test', []);

      final verilog = StringBuffer('module tb;\n');
      for (final port in model.description.inputPorts.entries) {
        verilog.writeln('  logic [${port.value - 1}:0] ${port.key};');
      }
      for (final port in model.description.outputPorts.entries) {
        verilog.writeln('  wire [${port.value - 1}:0] ${port.key};');
      }
      final ports = [
        ...model.description.inputPorts.keys,
        ...model.description.outputPorts.keys,
      ];
      verilog
        ..writeln('  CsrModel dut('
            '${ports.map((name) => '.$name($name)').join(',')});')
        ..writeln('  initial begin');
      for (final name in model.description.inputPorts.keys) {
        verilog.writeln("    $name='0;");
      }
      verilog.writeln(r'''
    #1; dut.load_execution("systemc.txt");
    frontRead_addr=4; frontRead_en=1; #1;
    if(frontRead_data !== 8'h34) $fatal(1,"SystemC image not restored");
    dut.save_storage("verilog_storage.txt");
    frontWrite_addr=4; frontWrite_data=8'h3c; frontWrite_en=1; #1;
    clk=1; #1;
    if(frontRead_data !== 8'h3c) $fatal(1,"Replay write mismatch");
    dut.save_execution("verilog_high.txt");
    clk=0; #1; dut.save_execution("verilog.txt");
    reset=1; #1; clk=1; #1; clk=0; reset=0; #1;
    dut.save_execution("verilog_reset.txt");
    $finish;
  end
endmodule
''');
      await File('$path/test.sv').writeAsString(verilog.toString());
      if (!SimCompare.canRunIcarus()) {
        return;
      }
      await _run(path, 'iverilog', [
        '-g2012',
        '-o',
        'verilog_test',
        'csr.sv',
        'test.sv',
      ]);
      await _run(path, 'vvp', ['verilog_test']);
      final storage = await File('$path/verilog_storage.txt').readAsString();
      model.restorePortableSnapshot(storage);
      expect(model.peek(4).toInt(), 0x1234);
      final returned = await File('$path/verilog.txt').readAsString();
      await _run(path, './systemc_test', ['roundtrip']);
      expect(
          await File('$path/systemc_roundtrip.txt').readAsString(), returned);
      model.restorePortableExecutionImage(returned);
      expect(model.peek(4).toInt(), 0x123c);
      expect(model.portableExecutionImage(), returned);
      final afterReset = await File('$path/verilog_reset.txt').readAsString();
      model.restorePortableExecutionImage(afterReset);
      expect(model.peek(4).toInt(), 0x1234);
      expect(model.portableExecutionImage().split('\n').first.endsWith(' 0 1'),
          isTrue);
      final high = await File('$path/verilog_high.txt').readAsString();
      expect(() => model.restorePortableExecutionImage(high), throwsStateError);

      final reject = verilog
          .toString()
          .substring(0, verilog.toString().indexOf('  initial begin'));
      await File('$path/reject.sv').writeAsString('''
$reject
  initial begin
    clk=0; reset=0; #1; dut.load_execution("bad.txt");
    \$finish;
  end
endmodule
''');
      await _run(path, 'iverilog', [
        '-g2012',
        '-o',
        'reject',
        'csr.sv',
        'reject.sv',
      ]);
      for (final bad in [
        high,
        '$returned extra',
        returned.replaceFirst('RHCL_CSR_EXEC_V1', 'RHCL_CSR_EXEC_V2'),
        returned.replaceFirst(
            model.description.portableExecutionIdentity, 'incompatible'),
        returned.replaceFirst(
            ' 0 0\nRHCL_CSR_STORAGE', ' 0 0 extra\nRHCL_CSR_STORAGE'),
        returned.replaceFirst('RHCL_CSR_EXEC_V1 ', 'RHCL_CSR_EXEC_V1\n'),
        returned.replaceFirst('4 16 ', '5 16 '),
        returned.replaceFirst('0001001000111100', '000100100011110z'),
      ]) {
        await File('$path/bad.txt').writeAsString(bad);
        final result =
            await Process.run('vvp', ['reject'], workingDirectory: path);
        expect(result.exitCode, isNot(0),
            reason: '${result.stdout}\n${result.stderr}');
      }
      await File('$path/reject.sv').writeAsString(
          (await File('$path/reject.sv').readAsString())
              .replaceFirst('load_execution', 'load_storage'));
      await _run(path, 'iverilog', [
        '-g2012',
        '-o',
        'reject_storage',
        'csr.sv',
        'reject.sv',
      ]);
      for (final bad in [
        '$storage extra',
        storage.replaceFirst('4 16 ', '5 16 '),
        storage.replaceFirst('0001001000110100', '000100100011010z'),
        storage.substring(0, storage.lastIndexOf('\n', storage.length - 2)),
      ]) {
        await File('$path/bad.txt').writeAsString(bad);
        final result = await Process.run('vvp', ['reject_storage'],
            workingDirectory: path);
        expect(result.exitCode, isNot(0),
            reason: '${result.stdout}\n${result.stderr}');
      }
    } finally {
      await directory.delete(recursive: true);
    }
  });
}
