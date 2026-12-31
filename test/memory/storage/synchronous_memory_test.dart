// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synchronous_memory_test.dart
// Tests synchronous request/response memory behavior.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:rohd_hcl/src/test/icarus_test_utils.dart';
import 'package:test/test.dart';

class _ExternalWord extends LogicStructure {
  _ExternalWord({super.name})
      : super([Logic(name: 'low', width: 8), Logic(name: 'high', width: 8)]);

  @override
  _ExternalWord clone({String? name}) => _ExternalWord(name: name ?? this.name);
}

class _ExternalMaskedSramHarness extends Module {
  _ExternalMaskedSramHarness(
      {required bool masked,
      bool supportsMask = true,
      bool typed = false,
      Sram1R1WPins? portPins}) {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final schema = typed ? _ExternalWord() : Logic(width: 16);
    final write = masked
        ? MaskedDataPortInterface<Logic>.typed(schema, 2)
        : DataPortInterface<Logic>.typed(schema, 2);
    write.en <= addInput('we', Logic());
    write.addr <= addInput('wa', Logic(width: 2), width: 2);
    write.data <= addInput('wd', Logic(width: 16), width: 16);
    if (write is MaskedDataPortInterface<Logic>) {
      write.mask <= addInput('wm', Logic(width: 2), width: 2);
    }
    final read = SynchronousReadDataPortInterface<Logic>.typed(schema, 2);
    read.en <= addInput('re', Logic());
    read.addr <= addInput('ra', Logic(width: 2), width: 2);
    final functor = externalSynchronousRamFunctor(
      definitionName: 'target_masked_sram',
      maskSegmentWidth: supportsMask ? 8 : null,
      supportedReadUnderWrite: const {SynchronousRamReadUnderWrite.readFirst},
      portPins: portPins,
    );
    final request = SynchronousMemoryRequest.fromPorts(
      writePorts: [write],
      readPorts: [read],
      entryCount: 4,
      readLatency: 1,
      readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
    );
    MemoryConfiguration(backing: MemoryBacking.sram, sramFunctor: functor)
        .resolve(request)
        .instantiate(
            clk: clk,
            reset: reset,
            writePorts: [write],
            readPorts: [read],
            name: 'memory');
    addOutput('out', width: 16) <= read.data;
    addOutput('valid') <= read.valid;
  }
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('native 1R1W pins generate validity and suppress accesses on reset',
      () async {
    const pins = Sram1R1WPins(
      readClock: 'CK',
      writeClock: 'CK',
      readAddress: 'RA',
      writeAddress: 'WA',
      readData: 'Q',
      writeData: 'D',
      readEnable: SramControlPin('REN', activeLow: true),
      writeEnable: SramControlPin('WEN', activeLow: true),
      writeMask: SramControlPin('BEN'),
    );
    final dut =
        _ExternalMaskedSramHarness(masked: true, typed: true, portPins: pins);
    await dut.build();
    expect(dut.dumpSystemVerilog(), contains('.REN('));
    await checkPackedIcarusVectors(dut, [
      Vector({'clk': 0, 'reset': 1, 're': 1, 'we': 0}, {}),
      Vector({'clk': 1}, {'valid': 0}),
      Vector({
        'clk': 0,
        'reset': 0,
        're': 0,
        'we': 1,
        'wa': 1,
        'wm': 3,
        'wd': 0xabcd,
      }, {}),
      Vector({'clk': 1}, {'valid': 0}),
      Vector({'clk': 0, 're': 1, 'ra': 1, 'wm': 1, 'wd': 0x1234}, {}),
      Vector({'clk': 1}, {'valid': 1, 'out': 0xabcd}),
      Vector({'clk': 0, 'reset': 1, 'wm': 3, 'wd': 0xffff}, {}),
      Vector({'clk': 1}, {'valid': 0}),
      Vector({'clk': 0, 'reset': 0, 'we': 0}, {}),
      Vector({'clk': 1}, {'valid': 1, 'out': 0xab34}),
    ], externalDefinitions: '''
module target_masked_sram(input logic CK, REN, WEN,
  input logic [1:0] RA, WA, BEN, input logic [15:0] D,
  output logic [15:0] Q);
  logic [15:0] words [0:3];
  always @(posedge CK) begin
    if (!REN) Q <= words[RA];
    if (!WEN) begin
      if (BEN[0]) words[WA][7:0] <= D[7:0];
      if (BEN[1]) words[WA][15:8] <= D[15:8];
    end
  end
endmodule
''');
  });

  test('built-in implementation exposes an immutable resolved contract', () {
    final binding = synchronousRegisterFileFunctor.resolve(
        SynchronousMemoryRequest(
            dataWidth: 16,
            addrWidth: 2,
            entryCount: 4,
            writePortCount: 2,
            readPortCount: 3,
            maskedWritePorts: const [true, false],
            readLatency: 2,
            readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
            requiredResetBehavior: SynchronousMemoryResetBehavior.clearToZero));

    expect(binding.identity, 'registers');
    expect(binding.contract.readLatency, 2);
    expect(binding.contract.writeLatency, 0);
    expect(binding.contract.readUnderWrite,
        SynchronousRamReadUnderWrite.readFirst);
    expect(binding.contract.resetBehavior,
        SynchronousMemoryResetBehavior.clearToZero);
    expect(binding.contract.implementationKind,
        SynchronousMemoryImplementationKind.synthesizable);
    expect(synchronousRegisterFileFunctor.capabilities.supportsMaskedWrites,
        isTrue);
  });

  test('runtime capability declarations copy collision policies', () {
    final policies = <SynchronousRamReadUnderWrite>{
      SynchronousRamReadUnderWrite.readFirst
    };
    final capabilities = SynchronousMemoryCapabilities(
        supportsMaskedWrites: false,
        supportedReadUnderWrite: policies,
        resetBehavior: SynchronousMemoryResetBehavior.none,
        implementationKind: SynchronousMemoryImplementationKind.external);
    policies.clear();

    expect(capabilities.supportedReadUnderWrite,
        {SynchronousRamReadUnderWrite.readFirst});
    expect(
        () => capabilities.supportedReadUnderWrite
            .add(SynchronousRamReadUnderWrite.writeFirst),
        throwsUnsupportedError);
  });

  test('external implementation rejects unsupported contracts before build',
      () {
    final implementation = externalSynchronousRamFunctor(
        definitionName: 'target_sram_1r1w',
        minimumEntryCount: 4,
        maximumEntryCount: 64,
        maximumReadLatency: 2,
        supportedReadUnderWrite: const {
          SynchronousRamReadUnderWrite.readFirst
        });
    SynchronousMemoryRequest request(
            {int readPortCount = 1,
            SynchronousRamReadUnderWrite readUnderWrite =
                SynchronousRamReadUnderWrite.readFirst,
            SynchronousMemoryResetBehavior requiredResetBehavior =
                SynchronousMemoryResetBehavior.none}) =>
        SynchronousMemoryRequest(
            dataWidth: 32,
            addrWidth: 4,
            entryCount: 16,
            writePortCount: 1,
            readPortCount: readPortCount,
            maskedWritePorts: const [false],
            readLatency: 1,
            readUnderWrite: readUnderWrite,
            requiredResetBehavior: requiredResetBehavior);

    expect(implementation.resolve(request()).contract.implementationKind,
        SynchronousMemoryImplementationKind.external);
    expect(() => implementation.resolve(request(readPortCount: 2)),
        throwsArgumentError);
    expect(
        () => implementation.resolve(
            request(readUnderWrite: SynchronousRamReadUnderWrite.writeFirst)),
        throwsArgumentError);
    expect(
        () => implementation.resolve(request(
            requiredResetBehavior: SynchronousMemoryResetBehavior.clearToZero)),
        throwsArgumentError);
  });

  test('external masked binding validates geometry and mask shape', () {
    final unmasked = externalSynchronousRamFunctor(
      definitionName: 'unmasked_sram',
      supportedReadUnderWrite: const {SynchronousRamReadUnderWrite.readFirst},
    );
    final masked = externalSynchronousRamFunctor(
      definitionName: 'masked_sram',
      maskSegmentWidth: 8,
      supportedReadUnderWrite: const {SynchronousRamReadUnderWrite.readFirst},
    );
    SynchronousMemoryRequest request(int width) => SynchronousMemoryRequest(
          dataWidth: width,
          addrWidth: 2,
          entryCount: 4,
          writePortCount: 1,
          readPortCount: 1,
          maskedWritePorts: const [true],
          readLatency: 1,
          readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
        );
    expect(() => unmasked.resolve(request(16)), throwsArgumentError);
    expect(masked.resolve(request(16)).contract.implementationKind,
        SynchronousMemoryImplementationKind.external);
    expect(() => masked.resolve(request(12)), throwsArgumentError);
    expect(
        () => externalSynchronousRamFunctor(
              definitionName: 'invalid_sram',
              maskSegmentWidth: 0,
              supportedReadUnderWrite: const {
                SynchronousRamReadUnderWrite.readFirst
              },
            ),
        throwsArgumentError);
    expect(
        () => masked.resolve(request(16)).instantiate(
              clk: Logic(),
              reset: Logic(),
              writePorts: [
                MaskedDataPortInterface<Logic>(16, 2, segmentWidth: 4)
              ],
              readPorts: [SynchronousReadDataPortInterface<Logic>(16, 2)],
              name: 'wrong_mask',
            ),
        throwsArgumentError);
  });

  test('external unmasked macro retains its original interface', () async {
    final dut = _ExternalMaskedSramHarness(masked: false, supportsMask: false);
    await dut.build();
    final source = dut.dumpSystemVerilog();
    expect(source, isNot(contains('MASK_WIDTH')));
    expect(source, isNot(contains('write_mask')));
  });

  for (final (masked, typed) in [
    (true, false),
    (false, false),
    (true, true),
    (false, true),
  ]) {
    test(
        'external masked macro '
        '${masked ? 'preserves lanes' : 'enables all lanes'} '
        'with ${typed ? 'typed' : 'scalar'} payload', () async {
      final dut = _ExternalMaskedSramHarness(masked: masked, typed: typed);
      await dut.build();
      final source = dut.dumpSystemVerilog();
      expect(source, contains('MASK_WIDTH'));
      expect(source, contains('write_mask'));
      if (!SimCompare.canRunIcarus()) {
        return;
      }
      final directory =
          await Directory.systemTemp.createTemp('hcl_masked_macro_');
      try {
        final file = File('${directory.path}/test.sv')..writeAsStringSync('''
$source
module target_masked_sram #(
        parameter DEPTH=4, WIDTH=16, READ_LATENCY=1,
        parameter READ_UNDER_WRITE="readFirst", MASK_WIDTH=2
) (
        input clk, input write_en, input [1:0] write_addr,
        input [WIDTH-1:0] write_data, input [MASK_WIDTH-1:0] write_mask,
        input read_en, input [1:0] read_addr,
        output reg [WIDTH-1:0] read_data, output reg read_valid
);
        reg [WIDTH-1:0] memory [0:DEPTH-1];
        always @(posedge clk) begin
          if (write_en)
            for (integer lane=0; lane<MASK_WIDTH; lane=lane+1)
              if (write_mask[lane])
                memory[write_addr][lane*(WIDTH/MASK_WIDTH) +: WIDTH/MASK_WIDTH] <=
                    write_data[lane*(WIDTH/MASK_WIDTH) +: WIDTH/MASK_WIDTH];
          read_valid <= read_en;
          if (read_en) read_data <= memory[read_addr];
        end
endmodule
module test;
        reg clk=0, reset=0, we=0, re=0;
        reg [1:0] wa=1, ra=1;
        reg [15:0] wd=0;
        ${masked ? 'reg [1:0] wm=0;' : ''}
        wire [15:0] out;
        wire valid;
        ${dut.definitionName} dut(.clk(clk), .reset(reset), .we(we), .wa(wa),
            .wd(wd), ${masked ? '.wm(wm),' : ''} .re(re), .ra(ra), .out(out), .valid(valid));
        task tick; begin #1 clk=1; #1 clk=0; #1; end endtask
        initial begin
          we=1; wd=16'habcd; ${masked ? "wm=2'b11;" : ''} tick();
          wd=16'h1234; ${masked ? "wm=2'b01;" : ''} tick();
          we=0; re=1; tick();
          if (!valid || out !== 16'h${masked ? 'ab34' : '1234'})
            \$fatal(1,"masked macro result %h valid %b",out,valid);
          \$finish;
        end
endmodule
''');
        final compile = await Process.run(
            'iverilog', ['-g2012', '-s', 'test', '-o', 'sim', file.path],
            workingDirectory: directory.path);
        expect(compile.exitCode, 0,
            reason: '${compile.stdout}\n${compile.stderr}');
        final run =
            await Process.run('vvp', ['sim'], workingDirectory: directory.path);
        expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
      } finally {
        await directory.delete(recursive: true);
      }
    });
  }
  test('resolved effective latency is available before instantiation', () {
    var observedReadLatency = -1;
    final implementation = SynchronousMemoryFunctor(
        identity: 'fixedTwoCycle',
        capabilities: SynchronousMemoryCapabilities(
            supportsMaskedWrites: false,
            maximumReadLatency: 2,
            supportedReadUnderWrite: const {
              SynchronousRamReadUnderWrite.readFirst
            },
            resetBehavior: SynchronousMemoryResetBehavior.none,
            implementationKind:
                SynchronousMemoryImplementationKind.synthesizable),
        resolve: (request) => SynchronousMemoryContract(
            readLatency: 2,
            writeLatency: 0,
            readUnderWrite: request.readUnderWrite,
            resetBehavior: SynchronousMemoryResetBehavior.none,
            implementationKind:
                SynchronousMemoryImplementationKind.synthesizable),
        build: (
            {required clk,
            required reset,
            required writePorts,
            required readPorts,
            required entryCount,
            required readLatency,
            required writeLatency,
            required readUnderWrite,
            required name}) {
          observedReadLatency = readLatency;
        });
    final request = SynchronousMemoryRequest(
        dataWidth: 8,
        addrWidth: 2,
        entryCount: 4,
        writePortCount: 1,
        readPortCount: 1,
        maskedWritePorts: const [false],
        readLatency: 1,
        readUnderWrite: SynchronousRamReadUnderWrite.readFirst);
    final binding = implementation.resolve(request);

    expect(binding.contract.readLatency, 2);
    binding.instantiate(
        clk: Logic(),
        reset: Logic(),
        writePorts: [DataPortInterface(8, 2)],
        readPorts: [SynchronousReadDataPortInterface(8, 2)],
        name: 'resolved_memory');
    expect(observedReadLatency, 2);
    expect(
        () => implementation(
            clk: Logic(),
            reset: Logic(),
            writePorts: [DataPortInterface(8, 2)],
            readPorts: [SynchronousReadDataPortInterface(8, 2)],
            entryCount: 4,
            readLatency: 1,
            readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
            name: 'unresolved_memory'),
        throwsStateError);
  });

  test('flop-backed synchronous memory returns a valid response', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final write = DataPortInterface(16, 2)..en.put(0);
    final read = SynchronousReadDataPortInterface(16, 2)..en.put(0);
    final memory = SynchronousRegisterFile(
      clk,
      reset,
      [write],
      [read],
      entryCount: 4,
    );
    await memory.build();
    unawaited(Simulator.run());

    reset.put(1);
    await clk.nextPosedge;
    reset.put(0);

    write
      ..en.put(1)
      ..addr.put(2)
      ..data.put(0xbeef);
    await clk.nextPosedge;
    write.en.put(0);

    read
      ..en.put(1)
      ..addr.put(2);
    expect(read.valid.value.toInt(), 0);
    await clk.nextPosedge;
    expect(read.valid.value.toInt(), 1);
    expect(read.data.value.toInt(), 0xbeef);

    read.en.put(0);
    await clk.nextPosedge;
    expect(read.valid.value.toInt(), 0);

    await Simulator.endSimulation();
  });

  test('sparse behavioral model returns a valid response', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic()..put(0);
    final write = DataPortInterface(16, 2)..en.put(0);
    final read = SynchronousReadDataPortInterface(16, 2)..en.put(0);
    final memory = MemoryModel(
      clk,
      reset,
      [write],
      [read],
      synchronousEntryCount: 4,
      asyncReset: false,
      synchronousReadValidity: true,
    );
    await memory.build();
    unawaited(Simulator.run());

    await clk.nextNegedge;
    write
      ..en.put(1)
      ..addr.put(1)
      ..data.put(0xcafe);
    await clk.nextPosedge;
    write.en.put(0);

    await clk.nextNegedge;
    read
      ..en.put(1)
      ..addr.put(1);
    await clk.nextPosedge;
    await clk.nextPosedge;
    expect(read.valid.value.toInt(), 1);
    expect(read.data.value.toInt(), 0xcafe);

    await Simulator.endSimulation();
  });

  test('sparse behavioral model returns pre-write data for read-first RAMs',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic()..put(0);
    final write = DataPortInterface(16, 2)..en.put(0);
    final read = SynchronousReadDataPortInterface(16, 2)..en.put(0);
    final memory = MemoryModel(
      clk,
      reset,
      [write],
      [read],
      synchronousEntryCount: 4,
      asyncReset: false,
      synchronousReadValidity: true,
      readBeforeWrites: true,
    );
    memory.storage.setData(
      LogicValue.ofInt(1, 2),
      LogicValue.ofInt(0xcafe, 16),
    );

    await memory.build();
    unawaited(Simulator.run());

    await clk.nextNegedge;
    write
      ..en.put(1)
      ..addr.put(1)
      ..data.put(0xbeef);
    read
      ..en.put(1)
      ..addr.put(1);
    await clk.nextPosedge;
    write.en.put(0);
    read.en.put(0);
    await clk.nextNegedge;

    expect(read.valid.value.toInt(), 1);
    expect(read.data.value.toInt(), 0xcafe);
    expect(memory.storage.getData(LogicValue.ofInt(1, 2))!.toInt(), 0xbeef);

    await Simulator.endSimulation();
  });
}
