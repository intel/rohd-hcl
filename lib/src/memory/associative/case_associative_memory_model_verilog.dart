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
import 'package:rohd_hcl/src/memory/associative/associative_model_native_storage.dart';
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
  final iw = e == 1 ? 1 : (e - 1).bitLength;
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
  ${associativeModelVerilogStorage(entryCount: e, wordWidth: k + 1)}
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
      clear_entries('x);
    end else if (old_clock == 1'b0 && clk == 1'b1) begin
      if (reset === 1'b1) begin
        clear_entries('0);
      end else if (reset !== 1'b0) begin
        clear_entries('x);
      end else begin
''');
  for (var u = 0; u < d.updateIndexWidths.length; u++) {
    final w = d.updateIndexWidths[u];
    source.writeln('''
        if (update_en_$u !== 1'b0) begin
          if (!\$isunknown(update_index_$u)) begin
            if (update_index_$u < ${w + 1}'($e))
              write_entry(longint'(update_index_$u),
                  update_en_$u === 1'b1
                    ? {normalize_bit(update_entryValid_$u),normalize_key(update_key_$u)}
                    : 'x);
          end else begin
            selected=1'b1;
            for (integer b=$iw;b<$w;b=b+1)
              if (update_index_$u[b]===1'b1) selected=1'b0;
            if (selected) write_region($iw'(update_index_$u),'x);
          end
        end''');
  }
  source.writeln('''
      end
    end
    old_clock=clk;
  end
''');
  for (var j = 0; j < d.lookupIndexWidths.length; j++) {
    final w = d.lookupIndexWidths[j];
    source.writeln('''
  always @(storage_revision or lookup_key_$j) begin : lookup_$j
    logic done;
    logic [$k:0] entry;
    longint unsigned i;
    done=1'b0; lookup_index_$j='0; lookup_hit_$j=1'b0;
    for (integer position=0;position<stored_count;position=position+1) begin
      i=stored_indices[position]; entry=read_entry(i);
      if (!done && entry[$k] === 1'b1 && entry[${k - 1}:0] === lookup_key_$j) begin
        lookup_index_$j=$w'(i); lookup_hit_$j=1'b1; done=1'b1;
      end
    end
  end
''');
  }
  if (d.trackValidity) {
    final c = d.countWidth;
    source.writeln('''
  always @(storage_revision) begin
    logic [$k:0] entry;
    collect_implicit_regions();
    valid_count='0;
    for (integer position=0;position<stored_count;position=position+1) begin
      entry=read_entry(stored_indices[position]);
      valid_count=valid_count + $c'(entry[$k]);
    end
    for (integer position=0;position<implicit_count;position=position+1) begin
      entry=implicit_values[position];
      valid_count=valid_count + $c'(implicit_sizes[position]) * $c'(entry[$k]);
    end
    full=valid_count == $c'($e);
    empty=valid_count == $c'(0);
  end
''');
  }
  source.writeln('endmodule');
  return source.toString();
}
