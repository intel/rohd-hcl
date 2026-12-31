// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// sparse_memory_verilog_storage_test.dart
// Checks growable Verilog hash storage and sparse allocation boundaries.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:rohd_hcl/src/memory/behavioral/sparse_memory_verilog_storage.dart';
import 'package:test/test.dart';

Future<void> _run(String body, {bool invalidAddress = false}) async {
  if (!SimCompare.canRunIcarus()) {
    return;
  }
  final directory = await Directory.systemTemp.createTemp('hcl_sparse_store_');
  try {
    await File('${directory.path}/test.sv').writeAsString('''
module test;
${sparseMemoryVerilogStorage(addrWidth: 80, dataWidth: 16)}
${sparseMemoryVerilogStorage(addrWidth: 5, dataWidth: 12, prefix: 'other_', initialValue: "12'habc")}
$body
endmodule
''');
    final compile = await Process.run(
        'iverilog', ['-g2012', '-s', 'test', '-o', 'test.bin', 'test.sv'],
        workingDirectory: directory.path);
    final diagnostics = '${compile.stdout}\n${compile.stderr}';
    expect(compile.exitCode, 0, reason: diagnostics);
    expect(diagnostics,
        isNot(matches(RegExp('warning|error', caseSensitive: false))),
        reason: diagnostics);
    final run = await Process.run('vvp', ['test.bin'],
        workingDirectory: directory.path);
    final output = '${run.stdout}\n${run.stderr}';
    if (invalidAddress) {
      expect(run.exitCode, isNot(0), reason: output);
      expect(output, contains('requires a known address'));
    } else {
      expect(run.exitCode, 0, reason: output);
      expect(output, contains('PASS'), reason: output);
    }
  } finally {
    await directory.delete(recursive: true);
  }
}

void main() {
  test('wide four-state hash collisions survive growth, updates and reset',
      () async {
    await _run(r'''
  logic [79:0] keys[0:127], candidate;
  logic [15:0] expected[0:127], value;
  integer capacity, positions[];
  initial begin
    clear_words(16'h1357);
    if(stored_word(80'hffffffffffffffffffff) !== 16'h1357 ||
        stored_count!=0 || stored_capacity!=0)
      $fatal(1,"Empty lookup allocated storage");
    candidate=80'habcdef12345600000000;
    for(integer i=0;i<128;i=i+1) begin
      while(hash_address(candidate,16)!=3) candidate=candidate+1;
      keys[i]=candidate;
      value=i;
      value[0]=1'bz;
      value[3]=1'bx;
      expected[i]=value;
      candidate=candidate+1;
    end
    for(integer i=0;i<128;i=i+1)
      store_word(keys[(i*37)%128],expected[(i*37)%128]);
    if(stored_count!=128 || stored_capacity!=128 ||
        stored_buckets.size()!=256)
      $fatal(1,"Allocation does not track stored count");
    for(integer i=0;i<128;i=i+1) begin
      if(stored_word(keys[i]) !== expected[i] ||
          stored_address(i) !== keys[(i*37)%128] ||
          stored_value(i) !== expected[(i*37)%128])
        $fatal(1,"Growth or collision lost word %0d",i);
    end
    stored_snapshot_order(positions);
    for(integer i=0;i<128;i=i+1)
      if(stored_address(positions[i]) !== keys[i])
        $fatal(1,"Snapshot ordering changed word %0d",i);
    capacity=stored_capacity;
    for(integer i=0;i<128;i=i+3) begin
      expected[i]=16'bz1010x01010z1010;
      store_word(keys[i],expected[i]);
    end
    if(stored_count!=128 || stored_capacity!=capacity)
      $fatal(1,"Updates allocated additional words");
    for(integer i=0;i<128;i=i+1)
      if(stored_word(keys[i]) !== expected[i])
        $fatal(1,"Update or collision changed word %0d",i);
    if(stored_word(80'hffffffffffffffffffff) !== 16'h1357 ||
        stored_count!=128 || stored_capacity!=capacity)
      $fatal(1,"Missing lookup allocated storage");
    if(other_stored_word(5'd1) !== 12'habc ||
        other_stored_count!=0 || other_stored_capacity!=0)
      $fatal(1,"Prefixed store did not retain its default");
    other_store_word(5'd1,12'b01xz101001xz);
    clear_words(16'bz1x00101z1x00101);
    if(stored_count!=0 || stored_capacity!=0 ||
        stored_addresses.size()!=0 || stored_words.size()!=0 ||
        stored_next.size()!=0 || stored_buckets.size()!=0)
      $fatal(1,"Reset retained allocated storage");
    stored_snapshot_order(positions);
    if(positions.size()!=0) $fatal(1,"Empty snapshot allocated positions");
    if(other_stored_word(5'd1) !== 12'b01xz101001xz ||
        other_stored_count!=1)
      $fatal(1,"Reset changed independent prefixed storage");
    for(integer i=0;i<128;i=i+1)
      if(stored_word(keys[i]) !== 16'bz1x00101z1x00101)
        $fatal(1,"Reset exposed a stale word");
    store_word(keys[127],16'h9876);
    if(stored_word(keys[127]) !== 16'h9876 ||
        stored_word(keys[0]) !== 16'bz1x00101z1x00101 ||
        stored_count!=1 || stored_capacity!=8)
      $fatal(1,"Storage did not restart sparsely after reset");
    $display("PASS");
    $finish;
  end
''');
  });

  test('unknown concrete addresses report an error', () async {
    await _run(r'''
  initial begin
    store_word(80'bx,16'h0);
    $fatal(1,"Unknown concrete address was accepted");
  end
''', invalidAddress: true);
  });
}
