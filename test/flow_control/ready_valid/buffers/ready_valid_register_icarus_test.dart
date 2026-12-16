// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_register_icarus_test.dart
// Compiles the ready/valid register with Icarus Verilog.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

void main() {
  test('registered stage samples cleanly in generated RTL', () async {
    final upstream = ReadyValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final downstream =
        ReadyValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final register = ReadyValidRegister<Logic>(
        clk: Logic(),
        reset: Logic(),
        upstream: upstream,
        downstream: downstream);
    await register.build();

    final directory = Directory.systemTemp.createTempSync('rohd_hcl_rv_');
    final sourcePath = '${directory.path}/ready_valid_register_tb.sv';
    final executablePath = '${directory.path}/ready_valid_register_tb';
    final testbench = '''
  ${register.dumpSystemVerilog()}

module tb;
  logic clk = 0;
  logic reset = 1;
  logic upstream_valid = 0;
  logic [7:0] upstream_data = 0;
  logic downstream_ready = 0;
  wire upstream_ready;
  wire downstream_valid;
  wire [7:0] downstream_data;

  ${register.definitionName} dut (
    .clk(clk),
    .reset(reset),
    .upstream_valid(upstream_valid),
    .upstream_data(upstream_data),
    .downstream_ready(downstream_ready),
    .upstream_ready(upstream_ready),
    .downstream_valid(downstream_valid),
    .downstream_data(downstream_data)
  );

  always #5 clk = ~clk;

  task automatic check_controls(
    input logic expected_ready,
    input logic expected_valid
  );
    begin
      if (upstream_ready !== expected_ready)
        \$error("upstream_ready expected %b, got %b", expected_ready, upstream_ready);
      if (downstream_valid !== expected_valid)
        \$error("downstream_valid expected %b, got %b", expected_valid, downstream_valid);
    end
  endtask

  initial begin
    // Set up before each rising edge and check one delta after it. Case
    // inequality makes an unexpected X or Z value a test failure.
    @(posedge clk); #1;
    check_controls(1'b1, 1'b0);

    @(negedge clk);
    reset = 0;
    upstream_valid = 1;
    upstream_data = 8'h11;
    downstream_ready = 0;
    @(posedge clk); #1;
    check_controls(1'b0, 1'b1);
    if (downstream_data !== 8'h11)
      \$error("first stored payload expected 11, got %h", downstream_data);

    @(negedge clk);
    upstream_data = 8'h22;
    downstream_ready = 1;
    @(posedge clk); #1;
    check_controls(1'b1, 1'b1);
    if (downstream_data !== 8'h22)
      \$error("replacement payload expected 22, got %h", downstream_data);

    @(negedge clk);
    upstream_valid = 0;
    @(posedge clk); #1;
    check_controls(1'b1, 1'b0);
    \$finish;
  end
endmodule
''';

    try {
      File(sourcePath).writeAsStringSync(testbench);
      if (!SimCompare.canRunIcarus()) {
        return;
      }
      final compile = Process.runSync(
          'iverilog', ['-g2012', '-o', executablePath, sourcePath]);
      expect(compile.exitCode, 0,
          reason: '${compile.stdout}\n${compile.stderr}');
      final simulation = Process.runSync('vvp', [executablePath]);
      expect(simulation.exitCode, 0,
          reason: '${simulation.stdout}\n${simulation.stderr}');
      expect(simulation.stdout, isNot(contains('ERROR:')));
      expect(simulation.stderr, isEmpty);
    } finally {
      directory.deleteSync(recursive: true);
    }
  });
}
