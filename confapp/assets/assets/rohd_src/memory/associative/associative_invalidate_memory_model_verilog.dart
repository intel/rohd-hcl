// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// associative_invalidate_memory_model_verilog.dart
// Behavioral SystemVerilog for the invalidate-by-key associative memory model.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

// ROHD's sanitizer also rejects SystemVerilog keywords.
// ignore: implementation_imports
import 'package:rohd/src/utilities/sanitizer.dart';
import 'package:rohd_hcl/src/memory/associative/associative_invalidate_memory_model_systemc.dart';

/// Generates a simulation-only implementation of `AssociativeInvalidateMemory`.
///
/// The module matches the Dart model, including four-state behavior.
String generateAssociativeInvalidateMemoryModelVerilog(
    AssociativeInvalidateMemoryModelDescription description,
    String moduleName) {
  if (!Sanitizer.isSanitary(moduleName)) {
    throw ArgumentError.value(moduleName, 'moduleName', 'Invalid identifier.');
  }
  final d = description;
  final k = d.keyWidth;
  final e = d.entryCount;
  final w = d.indexWidth;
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
  logic [$k:0] entries [0:${e - 1}];
  logic [$k:0] next_entries [0:${e - 1}];
  logic old_clock;
  initial old_clock=clk;
  function automatic [$k:0] choose(input logic control,
      input [$k:0] yes, input [$k:0] no);
    if (control === 1'b1) choose=yes;
    else if (control === 1'b0) choose=no;
    else
      for (integer b=0;b<=$k;b=b+1)
        choose[b] = yes[b] === no[b] ? yes[b] : 1'bx;
  endfunction
  function automatic logic same_tag(input [$k:0] a, input [$k:0] b);
    same_tag = (\$isunknown(a) || \$isunknown(b)) ? 1'bx : a == b;
  endfunction

  always @(clk) begin : update_state
    logic wr, inv;
    if (\$isunknown(old_clock) || \$isunknown(clk)) begin
      for (integer i=0;i<$e;i=i+1) entries[i]='x;
    end else if (old_clock == 1'b0 && clk == 1'b1) begin
      if (reset === 1'b1) begin
        for (integer i=0;i<$e;i=i+1) entries[i]='0;
      end else if (reset !== 1'b0) begin
        for (integer i=0;i<$e;i=i+1) entries[i]='x;
      end else begin
        for (integer i=0;i<$e;i=i+1) begin
          wr=1'b0; inv=1'b0;
''');
  for (var p = 0; p < d.writeCount; p++) {
    source.writeln('          wr=wr | (write_en_$p & '
        "(\$isunknown(write_addr_$p) ? 1'bx : write_addr_$p == $w'(i)));");
  }
  for (var p = 0; p < d.lookupCount; p++) {
    source.writeln('          inv=inv | (lookup_invalidate_$p & '
        "same_tag(entries[i], {1'b1, lookup_key_$p}));");
  }
  final writeData = d.writeCount == 0 ? "${k + 1}'(0)" : "{1'b1, write_data_0}";
  source.writeln('''
          next_entries[i]=choose(inv, {1'b0, entries[i][${k - 1}:0]},
              choose(wr, $writeData, entries[i]));
        end
        for (integer i=0;i<$e;i=i+1) entries[i]=next_entries[i];
      end
    end
    old_clock=clk;
  end
''');
  for (var j = 0; j < d.lookupCount; j++) {
    source.writeln('''
  always @* begin : lookup_$j
    logic [$k:0] query;
    logic done;
    query={1'b1, lookup_key_$j}; done=1'b0;
    lookup_index_$j='0; lookup_hit_$j=1'b0;
    if (\$isunknown(query)) begin
      lookup_index_$j='x; lookup_hit_$j=1'bx;
    end else begin
      for (integer i=0;i<$e;i=i+1)
        if (!done) begin
          if (\$isunknown(entries[i])) begin
            lookup_index_$j='x; lookup_hit_$j=1'bx; done=1'b1;
          end else if (query == entries[i]) begin
            lookup_index_$j=$w'(i); lookup_hit_$j=1'b1; done=1'b1;
          end
        end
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
      valid_count=valid_count + $c'(entries[i][$k]);
    full=valid_count == $c'($e);
    empty=valid_count == $c'(0);
  end
''');
  }
  source.writeln('endmodule');
  return source.toString();
}
