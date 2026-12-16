// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// cache_model_verilog_test.dart
// Tests behavioral cache Verilog replay.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:rohd_hcl/src/memory/cache/cache_model_description.dart';
import 'package:rohd_hcl/src/memory/cache/cache_model_verilog.dart';
import 'package:test/test.dart';

CacheModelDescription _description(
        {int operationLatency = 0,
        Map<BigInt, CacheModelBlock> initialBacking = const {}}) =>
    CacheModelDescription(
      initialBacking: initialBacking,
      identity: 'cache_verilog_test',
      setCount: 2,
      waysPerSet: 2,
      portCount: 2,
      maxOutstanding: 4,
      operationsPerCycle: 2,
      operationLatency: operationLatency,
      requestFields: {
        'operation': 3,
        'address': 80,
        'token': 3,
        'data': 80,
        'writeMask': 2,
        'lineMetadata': 2,
        'requestContext': 2,
      },
      responseFields: {
        'token': 3,
        'status': 2,
        'data': 80,
        'lineMetadata': 2,
        'requestContext': 2,
        'result': 2,
      },
      evictionFields: {
        'token': 3,
        'cause': 1,
        'address': 80,
        'data': 80,
        'lineMetadata': 2,
        'requestContext': 2,
      },
    );

String _testbench(CacheModelDescription d, String body) => '''
module tb;
${[
      ...d.inputPorts.entries
          .map((p) => "logic [${p.value - 1}:0] ${p.key}='0;"),
      ...d.outputPorts.entries.map((p) => 'wire [${p.value - 1}:0] ${p.key};'),
    ].join('\n')}
cache dut(.*);
task automatic tick;
  begin #2; clk=1; #2; clk=0; #2; end
endtask
task automatic request(input integer p, op, input logic [79:0] a, value,
    input logic [1:0] enables, input logic [2:0] tok);
  begin
    if (p==0) begin
      port_0_request_cache_request={2'bz1,2'bz1,enables,value,tok,a,3'(op)};
      port_0_request_valid=1;
    end else begin
      port_1_request_cache_request={2'bz1,2'bz1,enables,value,tok,a,3'(op)};
      port_1_request_valid=1;
    end
  end
endtask
initial begin
  #2; reset=1; tick(); reset=0; #2;
  $body
  \$display("PASS");
  \$finish;
end
endmodule
''';

void main() {
  late Directory work;
  late CacheModelDescription d;
  setUp(() {
    work = Directory('build/cache_verilog_backend_test')
      ..createSync(recursive: true);
    d = _description();
  });
  tearDown(() {
    if (work.existsSync()) {
      work.deleteSync(recursive: true);
    }
  });
  tearDown(Simulator.reset);

  Future<ProcessResult> run(String body) async {
    final source = File('${work.path}/model.sv')
      ..writeAsStringSync(CacheModelVerilog(d).generateModelSystemVerilog(
            moduleName: 'cache',
          ) +
          _testbench(d, body));
    final compile = await Process.run('iverilog',
        ['-g2012', '-s', 'tb', '-o', '${work.path}/sim', source.path]);
    expect(compile.exitCode, 0, reason: '${compile.stdout}\n${compile.stderr}');
    final result = await Process.run('vvp', ['${work.path}/sim']);
    return result;
  }

  test('wide four-state transactions, eviction, growth and V2 round trip',
      () async {
    final image = '${work.path}/execution.txt';
    if (!SimCompare.canRunIcarus()) {
      return;
    }
    final result = await run('''
    port_0_response_ready=1; port_1_response_ready=1;
    port_0_eviction_ready=1; port_1_eviction_ready=1;
    request(0,1,80'h10000000000000000000,80'h12345678901234567890,2'b11,1);
    request(1,1,80'h10000000000000000001,80'habcdef,2'b11,1);
    tick(); port_0_request_valid=0; port_1_request_valid=0; #1;
    if (port_0_response_valid!==1 || port_1_response_valid!==1)
      \$fatal(1,"Concurrent fill did not complete");
    if (port_0_response_cache_response[88:87]!==2'bz1)
      \$fatal(1,"Raw context was normalized");
    tick();
    request(0,2,80'h10000000000000000000,80'hzzzzzzzzzzzzzzzzzzzz,2'b0x,2);
    tick(); port_0_request_valid=0; tick();
    request(0,0,80'h10000000000000000000,0,0,3);
    tick(); port_0_request_valid=0; #1;
    if (port_0_response_cache_response[84:5] !==
        80'b0001001000110100010101100111100010010000xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx)
      \$fatal(1,"Four-state masked merge mismatch");
    if (port_0_response_cache_response[86:85]!==2'bx1)
      \$fatal(1,"Stored Z metadata not normalized");
    tick();
    // Repeated evictions force dynamically growing sparse backing storage.
    for (integer a=2;a<24;a=a+2) begin
      request(0,1,80'h10000000000000000000+a,a,2'b11,0);
      tick(); port_0_request_valid=0; tick(); tick();
    end
    if (dut.backing.size()<10) \$fatal(1,"Sparse backing did not grow");
    // Leave an eviction pending, and preserve the offer independently.
    port_0_eviction_ready=0; port_0_response_ready=0;
    request(0,4,80'h10000000000000000000,0,0,4);
    tick(); port_0_request_valid=0; #1;
    if (port_0_eviction_valid!==1) \$fatal(1,"Missing pending eviction");
    dut.save_execution("$image");
    reset=1; tick(); reset=0; #1;
    dut.load_execution("$image"); #1;
    if (port_0_eviction_valid!==1) \$fatal(1,"Eviction not restored");
    port_0_eviction_ready=1; tick();
    if (port_0_response_valid!==1 ||
        port_0_response_cache_response[4:3]!==2'b01)
      \$fatal(1,"Restored read-through did not complete");
    dut.save_execution("${work.path}/completed.txt");
    dut.load_execution("${work.path}/completed.txt"); #1;
    if (port_0_response_valid!==1) \$fatal(1,"Response not restored");
    ''');
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    expect(result.stdout, contains('PASS'));
    expect(File(image).readAsStringSync(),
        startsWith('RHCL_CACHE_EXEC_V2 cache_verilog_test 0 '));
  });

  test('starts with the backing contents present at construction', () async {
    d = _description(initialBacking: {
      BigInt.from(5): (
        data: LogicValue.ofString('${'0' * 70}10x1011z01'),
        metadata: LogicValue.ofInt(2, 2),
      ),
    });
    if (!SimCompare.canRunIcarus()) {
      return;
    }
    final result = await run('''
      request(0, 4, 80'd5, 80'd0, 2'b00, 3'd1); tick();
      port_0_request_valid=0;
      port_0_response_ready=1;
      while (port_0_response_valid!==1'b1) tick();
      if (port_0_response_cache_response[4:3]!==2'd1 ||
          port_0_response_cache_response[84:5]!==80'b${'0' * 70}10x1011x01 ||
          port_0_response_cache_response[86:85]!==2'd2)
        \$fatal(1, "read-through ignored the initial backing: %b",
            port_0_response_cache_response);
''');
    expect(result.stdout, contains('PASS'), reason: '${result.stderr}');
  });

  test('rejects noncanonical and invalid V2 decimal integers', () async {
    final zeros = '0' * 80;
    for (final value in ['1oops', '01', '00', '-0', '-01', '+1', '-1']) {
      final invalid = File('${work.path}/invalid.txt')
        ..writeAsStringSync('RHCL_CACHE_EXEC_V2 cache_verilog_test 0 $value '
            '0 0 0 0 0 0 0 0 0 0');
      if (!SimCompare.canRunIcarus()) {
        return;
      }
      final result = await run('dut.load_execution("${invalid.path}");');
      expect(result.exitCode, isNot(0), reason: 'Accepted cycle $value');
      expect(result.stdout, contains('Invalid cache integer'));
    }
    for (final value in ['-0', '-01', '01', '+1']) {
      final invalid = File('${work.path}/invalid.txt')
        ..writeAsStringSync('RHCL_CACHE_EXEC_V2 cache_verilog_test 0 0 '
            '0 0 0 0 0 0 '
            '1 0 $value 0 000 $zeros 00 00 00 0 0 -1 0 -1 - - '
            '0 0 0');
      final result = await run('dut.load_execution("${invalid.path}");');
      expect(result.exitCode, isNot(0), reason: 'Accepted operation $value');
      expect(result.stdout, contains('Invalid cache integer'));
    }
  });

  test('guards signed64 cycle and request eligibility overflow', () async {
    d = _description(operationLatency: 2);
    final image = File('${work.path}/counter.txt');
    void writeCounter(int cycle) {
      image.writeAsStringSync('RHCL_CACHE_EXEC_V2 cache_verilog_test 0 $cycle '
          '0 0 0 0 0 0 0 0 0 0');
    }

    const max = 0x7fffffffffffffff;
    writeCounter(max);
    if (!SimCompare.canRunIcarus()) {
      return;
    }
    final cycleOverflow = await run('''
    dut.load_execution("${image.path}"); #1; tick();
    ''');
    expect(cycleOverflow.exitCode, isNot(0));
    expect(cycleOverflow.stdout, contains('Cache cycle overflow'));

    writeCounter(max - 2);
    final eligibilityOverflow = await run('''
    dut.load_execution("${image.path}"); #1;
    request(0,0,0,0,0,0); tick();
    ''');
    expect(eligibilityOverflow.exitCode, isNot(0));
    expect(eligibilityOverflow.stdout, contains('Cache eligibility overflow'));

    writeCounter(max - 3);
    final boundary = await run('''
    dut.load_execution("${image.path}"); #1;
    request(0,0,0,0,0,0); tick();
    if (dut.eligible[0]!==64'h7fffffffffffffff ||
        dut.cycle!==64'h7ffffffffffffffd)
      \$fatal(1,"Valid signed64 boundary was not preserved");
    reset=1; tick();
    if (dut.cycle!==0) \$fatal(1,"Counter reset did not succeed");
    ''');
    expect(boundary.exitCode, 0,
        reason: '${boundary.stdout}\n${boundary.stderr}');
  });

  test('keeps acceptance, per-set and eviction-offer orders independent',
      () async {
    final zeros = '0' * 80;
    String transaction(int token, String address, int eligible) =>
        '0 1 $address 00$token $zeros 11 01 z1 $eligible '
        '0 -1 0 -1 - -';
    final image = File('${work.path}/ordering.txt')
      ..writeAsStringSync('RHCL_CACHE_EXEC_V2 cache_verilog_test 0 0 '
          '0 0 '
          '1 0 $zeros 01 1 2 $zeros 01 '
          '1 1 $zeros 01 1 3 $zeros 01 '
          '2 ${transaction(0, '4', 2)} ${transaction(1, '5', 0)} '
          '0 0 0');
    if (!SimCompare.canRunIcarus()) {
      return;
    }
    final result = await run('''
    dut.load_execution("${image.path}"); #1;
    tick();
    if (port_0_eviction_valid!==1 ||
        port_0_eviction_cache_eviction[2:0]!==3'b001)
      \$fatal(1,"Younger independent set did not begin first");
    tick();
    if (dut.offer_count[0]!=2 || port_0_eviction_valid!==1 ||
        port_0_eviction_cache_eviction[2:0]!==3'b001)
      \$fatal(1,"Eviction offers were reordered by acceptance");
    dut.save_execution("${work.path}/ordered.txt");
    dut.load_execution("${work.path}/ordered.txt"); #1;
    port_0_eviction_ready=1;
    tick();
    if (port_0_response_valid!==0 ||
        port_0_eviction_cache_eviction[2:0]!==3'b000)
      \$fatal(1,"Response bypassed older pending transaction");
    tick();
    if (port_0_response_valid!==1 ||
        port_0_response_cache_response[2:0]!==3'b000)
      \$fatal(1,"Oldest response not offered");
    port_0_response_ready=1;
    tick();
    if (port_0_response_valid!==1 ||
        port_0_response_cache_response[2:0]!==3'b001)
      \$fatal(1,"Younger response was consumed on previous edge");
    ''');
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });

  test('propagates unknown grants but rejects unknown sampled controls',
      () async {
    if (!SimCompare.canRunIcarus()) {
      return;
    }
    final result = await run(r'''
    port_0_request_valid=1'bx; #1;
    if (port_0_request_ready!==1'bx || port_0_tokenConflict!==1'bx ||
        port_1_request_ready!==1'bx || port_1_tokenConflict!==1'b0)
      $fatal(1,"Unknown grant did not propagate");
    port_0_request_valid=0; reset=1'bx; #1;
    if (port_0_response_valid!==1'bx || port_1_eviction_valid!==1'bx)
      $fatal(1,"Unknown reset did not propagate");
    reset=0; port_0_request_valid=1'bx; tick();
    ''');
    expect(result.exitCode, isNot(0));
    expect(result.stdout, contains('Unknown cache request control'));
  });

  test('validates complete V2 geometry and relational invariants', () async {
    final zeros = '0' * 80;
    const empty = 'RHCL_CACHE_EXEC_V2 cache_verilog_test 0 0 '
        '0 0 0 0 0 0 ';
    final transaction = '0 1 4 000 $zeros 11 01 z1 0 0 -1 0 -1 - -';
    final bad = <String>[
      '${empty}0 0 0 0 extra',
      '${empty}0 0 0 2 0 $zeros 00 0 $zeros 00',
      '${empty}2 $transaction $transaction 0 0 0',
      '${empty}1 0 1 4 00z $zeros 11 01 z1 0 0 -1 0 -1 - - 0 0 0',
      '${empty}1 0 1 4 000 $zeros 11 01 z1 0 0 -1 0 2 - - 0 0 0',
      '${empty}1 $transaction 1 0 0 0',
      '${empty}0 0 0 1 00 $zeros 00',
      '${empty}0 0 0 1 100000000000000000000 $zeros 00',
      '${empty}0 0 0 1 0 ${'z' * 80} 00',
    ];
    for (var i = 0; i < bad.length; i++) {
      final path = '${work.path}/invalid$i.txt';
      File(path).writeAsStringSync(bad[i]);
      if (!SimCompare.canRunIcarus()) {
        return;
      }
      final result = await run('dut.load_execution("$path");');
      expect(result.exitCode, isNot(0),
          reason: 'Invalid image $i was accepted');
    }
  });

  test('matches Dart execution images across randomized wide transactions',
      () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(1);
    final ports = [
      for (var p = 0; p < 2; p++)
        CacheTransactionPort<Logic, Logic, Logic, Logic>(
          addrWidth: 80,
          tokenWidth: 3,
          operationWidth: 3,
          dataSchema: Logic(width: 80),
          writeMaskWidth: 2,
          lineMetadataSchema: Logic(width: 2),
          contextSchema: Logic(width: 2),
          resultSchema: Logic(width: 2),
        ),
    ];
    final backing =
        CacheModelBackingStore(addrWidth: 80, dataWidth: 80, metadataWidth: 2);
    final cache = CacheModel<Logic, Logic, Logic, Logic>(
      clk: clk,
      reset: reset,
      ports: ports,
      setCount: 2,
      waysPerSet: 2,
      maxOutstanding: 4,
      operationsPerCycle: 2,
      backingStore: backing,
    );
    await cache.build();
    for (final p in ports) {
      p.requests.valid.put(0);
      p.requests.data.put(0);
      p.responses.ready.put(0);
      p.evictions.ready.put(0);
    }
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
    await action(() => reset.put(0));
    for (var i = 0; i < 4; i++) {
      cache.poke(BigInt.from(i),
          data: LogicValue.ofInt(i + 10, 80), metadata: LogicValue.ofInt(i, 2));
    }
    final high = BigInt.one << 72;
    for (var i = 0; i < 10; i++) {
      backing.write(high + BigInt.from(i),
          data: LogicValue.ofInt(i * 19, 80),
          metadata: LogicValue.ofInt(i % 4, 2));
    }
    d = cache.componentModel!.description as CacheModelDescription;
    String image() =>
        cache.portableExecutionImage(format: CacheExecutionImageFormat.stream);
    File('${work.path}/initial.txt').writeAsStringSync(image());
    final body =
        StringBuffer('dut.load_execution("${work.path}/initial.txt"); #1;\n');
    final expected = <String>[];
    final random = Random(839);
    for (var step = 0; step < 60; step++) {
      await action(() {
        for (final p in ports) {
          p.requests.valid.put(random.nextInt(2));
          p.requests.data.operation.put(random.nextInt(8));
          p.requests.data.address.put(high + BigInt.from(random.nextInt(12)));
          p.requests.data.token.put(random.nextInt(8));
          p.requests.data.data.put(step % 7 == 0
              ? LogicValue.ofString('10xz' * 20)
              : LogicValue.ofInt(random.nextInt(65536), 80));
          p.requests.data.writeMask.put(step % 5 == 0
              ? LogicValue.ofString('xz')
              : LogicValue.ofInt(random.nextInt(4), 2));
          p.requests.data.lineMetadata.put(LogicValue.ofString('z1'));
          p.requests.data.context.put(LogicValue.ofString('z0'));
          p.responses.ready.put(random.nextInt(2));
          p.evictions.ready.put(random.nextInt(2));
        }
        if (step == 40) {
          reset.put(1);
        }
        if (step == 41) {
          reset.put(0);
        }
      });
      for (final input in cache.inputs.entries) {
        if (input.key == 'clk') {
          continue;
        }
        final value = input.value.value;
        body.writeln("${input.key}=${value.width}'b"
            '${value.toString(includeWidth: false)};');
      }
      body.writeln('tick(); dut.save_execution("${work.path}/step$step.txt");');
      await pulse();
      expected.add(image());
    }
    if (!SimCompare.canRunIcarus()) {
      return;
    }
    final result = await run(body.toString());
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    List<String> tokens(String text) =>
        text.trim().toLowerCase().split(RegExp(r'\s+'));
    for (var step = 0; step < expected.length; step++) {
      expect(tokens(File('${work.path}/step$step.txt').readAsStringSync()),
          tokens(expected[step]),
          reason: 'Execution image differs after cycle $step');
    }
  });
}
