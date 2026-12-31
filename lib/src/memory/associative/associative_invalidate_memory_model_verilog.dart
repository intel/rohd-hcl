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
import 'package:rohd_hcl/src/memory/associative/associative_model_native_storage.dart';

/// Generates a simulation-only implementation of `AssociativeInvalidateMemory`.
///
/// The module matches the Dart model, including four-state behavior.
String generateAssociativeInvalidateMemoryModelVerilog(
  AssociativeInvalidateMemoryModelDescription description,
  String moduleName,
) {
  if (!Sanitizer.isSanitary(moduleName)) {
    throw ArgumentError.value(moduleName, 'moduleName', 'Invalid identifier.');
  }
  final d = description;
  final k = d.keyWidth;
  final e = d.entryCount;
  final w = d.indexWidth;
  final storageWidth = e > 1 ? (e - 1).bitLength : 1;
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
  function automatic [$k:0] choose(input logic control,
      input [$k:0] yes, input [$k:0] no);
    if (control === 1'b1) choose=yes;
    else if (control === 1'b0) choose=no;
    else
      for (integer b=0;b<=$k;b=b+1)
        choose[b] = yes[b] === no[b] ? yes[b] : 1'bx;
  endfunction
  always @(clk) begin : update_state
    logic wr, inv;
    logic [$k:0] stored, value;
    logic [$k:0] old_values[];
    logic [${storageWidth - 1}:0] boundaries[];
    integer boundary_count;
    longint unsigned i;
    if (\$isunknown(old_clock) || \$isunknown(clk)) begin
      clear_entries('x);
    end else if (old_clock == 1'b0 && clk == 1'b1) begin
      if (reset === 1'b1) begin
        clear_entries('0);
      end else if (reset !== 1'b0) begin
        clear_entries('x);
      end else begin
        boundaries=new[${d.writeCount}]; boundary_count=0;
''');
  for (var p = 0; p < d.writeCount; p++) {
    // Discard addresses with a known set bit above the sparse storage width.
    source.writeln('''
        if (write_en_$p !== 1'b0 && !\$isunknown(write_addr_$p) &&
            write_addr_$p < ${w + 1}'($e) &&
            !entry_present(longint'(write_addr_$p)))
          write_entry(longint'(write_addr_$p),read_entry(longint'(write_addr_$p)));
        else if (write_en_$p !== 1'b0 && \$isunknown(write_addr_$p) &&
            ((write_addr_$p >> $storageWidth) == '0) !== 1'b0) begin
          boundaries[boundary_count]=$storageWidth'(write_addr_$p);
          boundary_count=boundary_count+1;
        end
''');
  }
  source.writeln('''
        boundaries=new[boundary_count](boundaries);
        collect_implicit_regions_with_boundaries(boundaries);
        old_values=new[stored_count];
        for (integer position=0;position<stored_count;position=position+1)
          old_values[position]=read_entry(stored_indices[position]);
        for (integer position=0;position<stored_count+implicit_count;position=position+1) begin
          if (position<stored_count) begin
            i=stored_indices[position]; stored=old_values[position];
          end else begin
            i=longint'(region_minimum(implicit_patterns[position-stored_count]));
            stored=implicit_values[position-stored_count];
          end
          wr=1'b0; inv=1'b0;
''');
  for (var p = 0; p < d.writeCount; p++) {
    source.writeln(
      '          wr=wr | (write_en_$p & '
      "(write_addr_$p == $w'(i)));",
    );
  }
  for (var p = 0; p < d.lookupCount; p++) {
    source.writeln(
      '          inv=inv | (lookup_invalidate_$p & '
      "(stored == {1'b1, lookup_key_$p}));",
    );
  }
  final writeData = d.writeCount == 0 ? "${k + 1}'(0)" : "{1'b1, write_data_0}";
  source.writeln('''
          value=choose(inv, {1'b0, stored[${k - 1}:0]},
              choose(wr, $writeData, stored));
          if (position<stored_count) write_entry(i,value);
          else if (value !== stored)
            write_region(implicit_patterns[position-stored_count],value);
        end
      end
    end
    old_clock=clk;
  end
''');
  for (var j = 0; j < d.lookupCount; j++) {
    source.writeln('''
  always @(storage_revision or lookup_key_$j) begin : lookup_$j
    logic [$k:0] query;
    logic [$k:0] stored;
    longint unsigned best;
    longint unsigned i;
    query={1'b1, lookup_key_$j}; best=$e;
    lookup_index_$j='0; lookup_hit_$j=1'b0;
    if (\$isunknown(query)) begin
      lookup_index_$j='x; lookup_hit_$j=1'bx;
    end else begin
      collect_implicit_regions();
      for (integer position=0;position<stored_count+implicit_count;position=position+1) begin
        if (position<stored_count) begin
          i=stored_indices[position]; stored=read_entry(i);
        end else begin
          i=longint'(region_minimum(implicit_patterns[position-stored_count]));
          stored=implicit_values[position-stored_count];
        end
        if (i<best && (\$isunknown(stored) || query==stored)) begin
          best=i;
          lookup_index_$j=\$isunknown(stored) ? 'x : $w'(i);
          lookup_hit_$j=\$isunknown(stored) ? 1'bx : 1'b1;
        end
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
