// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// external_true_dual_port_ram_test.dart
// Native dual-port SRAM mapping and generated wrapper tests.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:rohd_hcl/src/test/icarus_test_utils.dart';
import 'package:test/test.dart';

import '../backend_miter_utils.dart';

const _readFirst = SynchronousRamReadUnderWrite.readFirst;
const _atMostTwo = SynchronousMemoryAccess.atMost(accesses: 2);

SynchronousMemoryFunctor _native({void Function(String)? onViolation}) =>
    externalTrueDualPortRamFunctor(
      definitionName: 'native_2rw',
      maximumEntryCount: 4,
      maximumDataWidth: 16,
      minimumReadLatency: 2,
      maximumReadLatency: 2,
      supportedReadUnderWrite: {_readFirst},
      maskSegmentWidth: 8,
      onViolation: onViolation,
    );

SynchronousMemoryRequest _request({
  SynchronousMemoryAccess access = _atMostTwo,
  SynchronousRamReadUnderWrite readUnderWrite = _readFirst,
  int maskSegmentWidth = 8,
  int entryCount = 4,
}) =>
    SynchronousMemoryRequest(
      dataWidth: 16,
      addrWidth: 3,
      entryCount: entryCount,
      writePortCount: 2,
      readPortCount: 2,
      maskedWritePorts: [true, false],
      maskSegmentWidths: [maskSegmentWidth, null],
      readLatency: 2,
      readUnderWrite: readUnderWrite,
      access: access,
    );

class _Device extends MiterDevice {
  _Device(SynchronousMemoryFunctor functor, {int entryCount = 4})
      : super('native_ram_wrapper') {
    final addrWidth = entryCount > 4 ? 3 : 2;
    final a = MaskedDataPortInterface<Logic>(16, addrWidth)
      ..en.gets(stimulate('we0', 1))
      ..addr.gets(stimulate('wa0', addrWidth))
      ..data.gets(stimulate('wd0', 16))
      ..mask.gets(stimulate('wm0', 2));
    final b = DataPortInterface<Logic>(16, addrWidth)
      ..en.gets(stimulate('we1', 1))
      ..addr.gets(stimulate('wa1', addrWidth))
      ..data.gets(stimulate('wd1', 16));
    final reads = [
      for (var index = 0; index < 2; index++)
        SynchronousReadDataPortInterface<Logic>(16, addrWidth)
          ..en.gets(stimulate('re$index', 1))
          ..addr.gets(stimulate('ra$index', addrWidth)),
    ];
    functor(
        clk: clk,
        reset: reset,
        writePorts: [a, b],
        readPorts: reads,
        entryCount: entryCount,
        readLatency: 2,
        readUnderWrite: _readFirst,
        access: _atMostTwo,
        name: 'memory');
    for (final (index, read) in reads.indexed) {
      observe('rv$index', read.valid);
      observe('rd$index', read.data);
    }
  }
}

void main() {
  tearDown(Simulator.reset);

  test('generates the gasket for native pins without a valid output', () async {
    final functor = externalTrueDualPortRamFunctor(
      definitionName: 'vendor_2rw',
      supportedReadUnderWrite: {_readFirst},
      minimumEntryCount: 4,
      maximumEntryCount: 4,
      minimumDataWidth: 16,
      maximumDataWidth: 16,
      minimumReadLatency: 2,
      maximumReadLatency: 2,
      maskSegmentWidth: 8,
      clockPin: null,
      resetPin: null,
      tieOffs: {'SLEEP': LogicValue.zero},
      portPins: [
        for (final suffix in ['A', 'B'])
          SramReadWritePins(
              address: 'ADDR$suffix',
              writeData: 'DIN$suffix',
              readData: 'DOUT$suffix',
              writeEnable: SramControlPin('WEN${suffix}N', activeLow: true),
              enable: SramControlPin('CEN${suffix}N', activeLow: true),
              writeMask: SramControlPin('MASK${suffix}N', activeLow: true),
              clock: 'CLK$suffix'),
      ],
    );
    final dut = _Device(functor);
    await dut.build();
    final trace = <Vector>[];
    void cycle(Map<String, int> inputs, [Map<String, int> outputs = const {}]) {
      trace.addAll([
        Vector({
          'clk': 0,
          'reset': 0,
          for (final key in dut.stimulus.keys) key: 0,
          ...inputs,
        }, {}),
        Vector({'clk': 1}, outputs),
      ]);
    }

    cycle({'reset': 1}, {'rv0': 0, 'rv1': 0});
    cycle(
        {'we0': 1, 'wd0': 0xa5bc, 'wm0': 3, 'we1': 1, 'wa1': 1, 'wd1': 0x2718});
    cycle({'we0': 1, 'wd0': 0x1234, 'wm0': 1, 're1': 1});
    cycle({'re0': 1, 're1': 1, 'ra1': 1}, {'rv0': 0, 'rv1': 1, 'rd1': 0xa5bc});
    cycle({}, {'rv0': 1, 'rd0': 0xa534, 'rv1': 1, 'rd1': 0x2718});
    cycle({}, {'rv0': 0, 'rv1': 0});
    cycle({'re0': 1}, {'rv0': 0, 'rv1': 0});
    cycle(
        {'reset': 1, 're0': 1, 'we1': 1, 'wd1': 0xffff}, {'rv0': 0, 'rv1': 0});
    cycle({'re0': 1}, {'rv0': 0, 'rv1': 0});
    cycle({}, {'rv0': 1, 'rd0': 0xa534, 'rv1': 0});

    final macro = StringBuffer('module vendor_2rw(input logic SLEEP,\n')
      ..writeln([
        for (final port in ['A', 'B'])
          '''
input logic CLK$port, CEN${port}N, WEN${port}N,
input logic [1:0] ADDR$port, MASK${port}N,
input logic [15:0] DIN$port, output logic [15:0] DOUT$port'''
      ].join(',\n'))
      ..writeln('); logic [15:0] words [0:3];');
    for (final port in ['A', 'B']) {
      macro.writeln('''
logic [15:0] q$port;
always @(posedge CLK$port) begin
  if (!SLEEP && !CEN${port}N) begin
    if (!WEN${port}N) begin
      for (int lane=0; lane<2; lane++)
        if (!MASK${port}N[lane])
          words[ADDR$port][lane*8+:8] <= DIN$port[lane*8+:8];
    end else q$port <= words[ADDR$port];
  end
  DOUT$port <= q$port;
end
''');
    }
    macro.writeln('endmodule');
    final rtl = dut.dumpSystemVerilog();
    expect(rtl, contains('.CENAN('));
    expect(rtl, isNot(contains('.readValid')));
    await checkPackedIcarusVectors(dut, trace,
        externalDefinitions: macro.toString());
  });

  test('native and model reject unrealizable sharing, masks and collisions',
      () {
    final native = _native();
    for (final functor in [native, native.simulationModel]) {
      expect(functor.resolve(_request()).contract.readLatency, 2);
      expect(
          () => functor.resolve(
              _request(access: const SynchronousMemoryAccess.unrestricted())),
          throwsArgumentError);
      expect(() => functor.resolve(_request(maskSegmentWidth: 4)),
          throwsArgumentError);
      expect(
          () => functor.resolve(_request(
              readUnderWrite: SynchronousRamReadUnderWrite.writeFirst)),
          throwsArgumentError);
    }
    expect(
        () => externalTrueDualPortRamFunctor(
            definitionName: 'no_change_ram',
            supportedReadUnderWrite: {SynchronousRamReadUnderWrite.noChange}),
        throwsArgumentError);
  });

  test('assigns either write and either read to separate physical ports',
      () async {
    final dut = _Device(_native());
    await dut.build();
    final macro =
        dut.subModules.whereType<ExternalSystemVerilogModule>().single;
    final expectedByCycle = <(Map<String, int>, Map<String, int>)>[];
    for (final write in [0, 1]) {
      for (final read in [0, 1]) {
        final inputs = {
          'clk': 0,
          'reset': 0,
          'we0': write == 0 ? 1 : 0,
          'we1': write == 1 ? 1 : 0,
          're0': read == 0 ? 1 : 0,
          're1': read == 1 ? 1 : 0,
          'wa0': 0,
          'wa1': 1,
          'ra0': 2,
          'ra1': 3,
          'wm0': 1,
          'wd0': 0x1234,
          'wd1': 0xabcd,
        };
        final expected = {
          'writeEn_0': 1,
          'readEn_0': 0,
          'addr_0': write,
          'writeData_0': write == 0 ? 0x1234 : 0xabcd,
          'writeMask_0': write == 0 ? 1 : 3,
          'writeEn_1': 0,
          'readEn_1': 1,
          'addr_1': read + 2,
        };
        expectedByCycle.add((inputs, expected));
      }
    }
    for (final (cycle, (inputs, expected)) in expectedByCycle.indexed) {
      Simulator.registerAction(10 * (cycle + 1), () {
        for (final MapEntry(key: name, :value) in inputs.entries) {
          dut.input(name).put(value);
        }
      });
      Simulator.registerAction(10 * (cycle + 1) + 1, () {
        for (final MapEntry(key: name, :value) in expected.entries) {
          expect(macro.input(name).value.toInt(), value, reason: name);
        }
      });
    }
    await Simulator.run();
  });

  test('model routes pipelined responses and blocks illegal writes', () async {
    final reports = <String>[];
    final dut = _Device(_native(onViolation: reports.add).simulationModel);
    await dut.build();
    final vectors = <Vector>[];
    void cycle(Map<String, Object> inputs,
        [Map<String, Object> outputs = const {}]) {
      vectors.addAll([
        Vector({
          'clk': 0,
          for (final key in dut.stimulus.keys) key: 0,
          'reset': 0,
          ...inputs,
        }, {}),
        Vector({'clk': 1}, outputs),
      ]);
    }

    cycle({'reset': 1}, {'rv0': 0, 'rv1': 0});
    cycle(
        {'we0': 1, 'wd0': 0x1234, 'wm0': 3, 'we1': 1, 'wa1': 1, 'wd1': 0xabcd});
    cycle({'re0': 1, 're1': 1, 'ra1': 1}, {'rv0': 0, 'rv1': 0});
    cycle({'we0': 1, 'wd0': 0x5678, 'wm0': 1, 're0': 1},
        {'rv0': 1, 'rd0': 0x1234, 'rv1': 1, 'rd1': 0xabcd});
    cycle({'re0': 1}, {'rv0': 1, 'rd0': 0x1234, 'rv1': 0});
    cycle({'we0': 1, 'wd0': 0xffff, 'wm0': 3, 'we1': 1, 'wa1': 1, 're1': 1},
        {'rv0': 1, 'rd0': 0x1278, 'rv1': 0});
    cycle({'we0': 1, 'wd0': 0xffff, 'wm0': 3, 'we1': 1, 're0': 1},
        {'rv0': 0, 'rv1': 1, 'rd1': LogicValue.filled(16, LogicValue.x)});
    cycle({'re0': 1, 're1': 1, 'ra1': 1}, {'rv0': 1, 'rd0': 0x1278, 'rv1': 0});
    cycle({}, {'rv0': 1, 'rd0': 0x1278, 'rv1': 1, 'rd1': 0xabcd});
    cycle({'reset': 1, 'we1': 1}, {'rv0': 0, 'rv1': 0});
    cycle({'re0': 1});
    cycle({}, {'rv0': 1, 'rd0': 0x1278, 'rv1': 0});
    await SimCompare.checkFunctionalVector(dut, vectors);
    expect(reports, [
      contains('more than two operations'),
      contains('address the same word'),
    ]);
  });

  test('automatic mapping instantiates native 2RW tiles', () async {
    final mapper = AutomaticMemoryMapper([MemoryMacroOption(_native())]);
    final plan = mapper.plan(_request(entryCount: 8));
    expect(plan.instanceCount, 2);
    final dut = _Device(mapper.functor, entryCount: 8);
    await dut.build();
    final verilog = dut.dumpSystemVerilog();
    expect(RegExp(r'native_2rw\s*#\(').allMatches(verilog), hasLength(2));
    expect(verilog, isNot(contains('module native_2rw')));
    expect(verilog, contains(r'$error'));
  });
}
