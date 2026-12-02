// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// case_associative_memory_model_verilog.dart
// Behavioral SystemVerilog for the exact-case associative memory model.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

// ROHD's sanitizer also rejects SystemVerilog keywords.
// ignore: implementation_imports
import 'package:rohd/src/utilities/sanitizer.dart';
import 'package:rohd_hcl/src/memory/associative/case_associative_memory_model_systemc.dart';

/// Generates a simulation-only implementation of `CaseAssociativeMemory`.
///
/// The module matches the Dart model, including four-state behavior.
String generateCaseAssociativeMemoryModelVerilog(
    CaseAssociativeMemoryModelDescription description, String moduleName) {
  if (!Sanitizer.isSanitary(moduleName)) {
    throw ArgumentError.value(moduleName, 'moduleName', 'Invalid identifier.');
  }
  final d = description;
  final k = d.keyWidth;
  final e = d.entryCount;
  String declaration(String direction, MapEntry<String, int> port) =>
      '$direction logic [${port.value - 1}:0] ${port.key}';
  final ports = [
    for (final port in d.inputPorts.entries) declaration('input', port),
    for (final port in d.outputPorts.entries) declaration('output', port),
  ];
  final source = StringBuffer('''
module $moduleName (
  ${ports.join(',\n  ')}
);
  logic [${k - 1}:0] keys [0:${e - 1}];
  logic valid [0:${e - 1}];
  logic old_clock;
  initial old_clock=clk;
  function automatic [${k - 1}:0] normalize_key(input [${k - 1}:0] value);
    for (integer b=0;b<$k;b=b+1)
      normalize_key[b] = value[b] === 1'bz ? 1'bx : value[b];
  endfunction
  function automatic normalize_bit(input logic value);
    normalize_bit = value === 1'bz ? 1'bx : value;
  endfunction

  always @(clk) begin : update_state
    logic selected;
    if (\$isunknown(old_clock) || \$isunknown(clk)) begin
      for (integer i=0;i<$e;i=i+1) begin
        keys[i]='x; valid[i]=1'bx;
      end
    end else if (old_clock == 1'b0 && clk == 1'b1) begin
      if (reset === 1'b1) begin
        for (integer i=0;i<$e;i=i+1) begin
          keys[i]='0; valid[i]=1'b0;
        end
      end else if (reset !== 1'b0) begin
        for (integer i=0;i<$e;i=i+1) begin
          keys[i]='x; valid[i]=1'bx;
        end
      end else begin
        for (integer i=0;i<$e;i=i+1) begin
''');
  for (var u = 0; u < d.updateIndexWidths.length; u++) {
    final w = d.updateIndexWidths[u];
    source.writeln('''
          selected=update_en_$u & (&(~(update_index_$u ^ $w'(i))));
          if (selected === 1'b1) begin
            keys[i]=normalize_key(update_key_$u);
            valid[i]=normalize_bit(update_entryValid_$u);
          end else if (selected !== 1'b0) begin
            keys[i]='x; valid[i]=1'bx;
          end''');
  }
  source.writeln('''
        end
      end
    end
    old_clock=clk;
  end
''');
  for (var j = 0; j < d.lookupIndexWidths.length; j++) {
    final w = d.lookupIndexWidths[j];
    source.writeln('''
  always @* begin : lookup_$j
    logic done;
    done=1'b0; lookup_index_$j='0; lookup_hit_$j=1'b0;
    for (integer i=0;i<$e;i=i+1)
      if (!done && valid[i] === 1'b1 && keys[i] === lookup_key_$j) begin
        lookup_index_$j=$w'(i); lookup_hit_$j=1'b1; done=1'b1;
      end
  end
''');
  }
  if (d.trackValidity) {
    final c = d.countWidth;
    source.writeln('''
  always @* begin
    valid_count='0;
    for (integer i=0;i<$e;i=i+1)
      valid_count=valid_count + $c'(valid[i]);
    full=valid_count == $c'($e);
    empty=valid_count == $c'(0);
  end
''');
  }
  source.writeln('endmodule');
  return source.toString();
}
