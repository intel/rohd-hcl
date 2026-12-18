// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// parallel_associative_memory_model_verilog.dart
// Behavioral SystemVerilog for parallel associative memory.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

// ROHD's sanitizer also rejects SystemVerilog keywords.
// ignore: implementation_imports
import 'package:rohd/src/utilities/sanitizer.dart';
import 'package:rohd_hcl/src/memory/associative/associative_memory_contract.dart';
import 'package:rohd_hcl/src/memory/associative/associative_model_native_storage.dart';
import 'package:rohd_hcl/src/memory/associative/parallel_associative_memory_model_systemc.dart';
import 'package:rohd_hcl/src/memory/behavioral/sparse_memory_verilog_storage.dart';

/// Generates a simulation-only implementation of the parallel CAM contract.
String generateParallelAssociativeMemoryModelVerilog(
    ParallelAssociativeMemoryModelDescription description, String moduleName) {
  if (!Sanitizer.isSanitary(moduleName)) {
    throw ArgumentError.value(moduleName, 'moduleName', 'Invalid identifier.');
  }
  final d = description;
  final selectWidth = max(1, (d.entryCount - 1).bitLength);
  final countWidth = d.entryCount.bitLength;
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
  ${associativeModelVerilogStorage(entryCount: d.entryCount, wordWidth: d.keyWidth + 1)}
  logic old_clock;
  logic reset_seen = 1'b0;
  initial old_clock=clk;
  function automatic [${d.keyWidth - 1}:0] normalize_key(input [${d.keyWidth - 1}:0] value);
    for (integer b=0;b<${d.keyWidth};b=b+1)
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
        reset_seen=1'b1;
        clear_entries('0);
      end else if (reset !== 1'b0) begin
        clear_entries('x);
      end else begin
''');
  final order = d.collision == AssociativeUpdateCollisionPolicy.lowestPortWins
      ? List.generate(d.updateCount, (i) => d.updateCount - i - 1)
      : List.generate(d.updateCount, (i) => i);
  for (final port in order) {
    source.writeln('''
        if (update_en_$port !== 1'b0) begin
          if (!\$isunknown(update_index_$port)) begin
            if (update_index_$port < ${d.indexWidth + 1}'(${d.entryCount}))
              write_entry(longint'(update_index_$port),
                  update_en_$port === 1'b1
                    ? {normalize_bit(update_entryValid_$port),normalize_key(update_key_$port)}
                    : 'x);
          end else begin
            selected=1'b1;
            for (integer b=$selectWidth;b<${d.indexWidth};b=b+1)
              if (update_index_$port[b]===1'b1) selected=1'b0;
            if (selected) write_region($selectWidth'(update_index_$port),'x);
          end
        end
''');
  }
  source.writeln('''
      end
    end
    old_clock=clk;
  end
''');
  if (d.trackValidity) {
    source.writeln('''
  always @(storage_revision) begin
    logic [${d.keyWidth}:0] entry;
    valid_count='0;
    valid_mask='0;
    for (integer i=0;i<${d.entryCount};i=i+1) begin
      entry=read_entry(i);
      valid_mask[i]=entry[${d.keyWidth}];
    end
    for (integer i=0;i<${d.entryCount};i=i+1)
      valid_count=valid_count + {{${countWidth - 1}{1'b0}},valid_mask[i]};
    full=&valid_mask;
    empty=~|valid_mask;
  end
''');
  }
  for (var port = 0; port < d.matchVectors.length; port++) {
    if (!d.matchVectors[port]) {
      source.writeln('''
  always @(storage_revision or lookup_en_$port or lookup_key_$port) begin
    logic found;
    logic [${selectWidth - 1}:0] chosen;
    select_regions(lookup_key_$port,
        1'b${d.selection == AssociativeMatchSelection.highestIndex ? 1 : 0},
        found, chosen);
    lookup_hit_$port=lookup_en_$port & found;
    lookup_index_$port=lookup_hit_$port ? ${d.indexWidth}'(chosen) : '0;
  end
''');
      continue;
    }
    final comparison =
        d.selection == AssociativeMatchSelection.lowestIndex ? '<' : '>';
    source.writeln('''
  always @(storage_revision or lookup_en_$port or lookup_key_$port) begin : lookup_$port
    logic [${d.entryCount - 1}:0] match_bits;
    logic [${selectWidth - 1}:0] chosen, candidate;
    logic found, matched;
    logic [${d.keyWidth}:0] entry;
    integer i, limit;
    match_bits='0; chosen='0; found=1'b0;
    limit=${d.entryCount};
    for (integer position=0;position<limit;position=position+1) begin
      i=position;
      entry=read_entry(i);
      candidate=$selectWidth'(i);
      matched=entry[${d.keyWidth}] & (lookup_key_$port == entry[${d.keyWidth - 1}:0]);
      match_bits[i]=matched;
      chosen=(matched & (~found | (candidate $comparison chosen))) ? candidate : chosen;
      found=found | matched;
    end
    lookup_hit_$port=lookup_en_$port & found;
    lookup_index_$port=lookup_hit_$port ? ${d.indexWidth}'(chosen) : '0;
    ${d.matchVectors[port] ? "lookup_matchVector_$port=lookup_en_$port ? match_bits : '0;" : ''}
  end
''');
  }
  for (var port = 0; port < d.sideReadCount; port++) {
    final suffix = port == 0 ? '' : '_$port';
    source.writeln('''
  always @(storage_revision or side_read_index$suffix) begin
    logic [${d.keyWidth}:0] entry;
    if (\$isunknown(side_read_index$suffix)) begin
      side_read_key$suffix='x; side_read_valid$suffix=1'bx;
    end else if (side_read_index$suffix >= ${d.indexWidth + 1}'(${d.entryCount})) begin
      side_read_key$suffix='0; side_read_valid$suffix=1'b0;
    end else begin
      entry=read_entry(longint'(side_read_index$suffix));
      side_read_key$suffix=entry[${d.keyWidth - 1}:0];
      side_read_valid$suffix=entry[${d.keyWidth}];
    end
  end
''');
  }
  source.writeln('''
  ${sparseMemoryVerilogStorage(addrWidth: selectWidth, dataWidth: d.keyWidth + 1, prefix: 'image_', initialValue: "'0")}
  task automatic write_storage(input integer fd);
    logic [${d.keyWidth}:0] entry;
    begin
      \$fwrite(fd,"RHCL_ASSOC_STORAGE_V1 ${d.keyWidth} ${d.entryCount}\\n");
      for (longint unsigned i=0;i<${d.entryCount};i=i+1) begin
        entry=read_entry(i);
        \$fwrite(fd,"%b %b\\n",entry[${d.keyWidth}],entry[${d.keyWidth - 1}:0]);
      end
    end
  endtask

  task automatic read_storage(input integer fd);
    integer status;
    logic parsed_valid;
    logic [${d.keyWidth - 1}:0] parsed_key;
    string magic, width_text, count_text, valid_text, key_text, extra;
    begin
      image_clear_words('0);
      status=\$fscanf(fd,"%s %s %s",magic,width_text,count_text);
      if (status!=3 || magic!="RHCL_ASSOC_STORAGE_V1" ||
          width_text!="${d.keyWidth}" || count_text!="${d.entryCount}")
        \$fatal(1,"Invalid associative storage header");
      for (longint unsigned i=0;i<${d.entryCount};i=i+1) begin
        status=\$fscanf(fd,"%s %s",valid_text,key_text);
        if (status!=2 || valid_text.len()!=1 || key_text.len()!=${d.keyWidth})
          \$fatal(1,"Invalid associative storage entry");
        for (integer b=0;b<valid_text.len();b=b+1)
          if (valid_text[b]!="0" && valid_text[b]!="1" &&
              valid_text[b]!="x" && valid_text[b]!="X")
            \$fatal(1,"Invalid associative validity");
        for (integer b=0;b<key_text.len();b=b+1)
          if (key_text[b]!="0" && key_text[b]!="1" &&
              key_text[b]!="x" && key_text[b]!="X")
            \$fatal(1,"Invalid associative key");
        status=\$sscanf(valid_text,"%b",parsed_valid);
        if (status!=1) \$fatal(1,"Invalid associative validity");
        status=\$sscanf(key_text,"%b",parsed_key);
        if (status!=1) \$fatal(1,"Invalid associative key");
        if ({parsed_valid,parsed_key} !== ${d.keyWidth + 1}'(0))
          image_store_word($selectWidth'(i),{parsed_valid,parsed_key});
      end
      status=\$fscanf(fd,"%s",extra);
      if (status==1) \$fatal(1,"Trailing associative storage data");
    end
  endtask

  task automatic commit_storage;
    begin
      clear_entries('0);
      for (integer position=0;position<image_stored_count;position=position+1)
        write_entry(longint'(image_stored_address(position)),image_stored_value(position));
      image_clear_words('0);
    end
  endtask

  task automatic save_storage(input string path);
    integer fd;
    begin
      fd=\$fopen(path,"w");
      if (fd==0) \$fatal(1,"Cannot open associative storage file");
      write_storage(fd);
      \$fclose(fd);
    end
  endtask
  task automatic load_storage(input string path);
    integer fd;
    begin
      fd=\$fopen(path,"r");
      if (fd==0) \$fatal(1,"Cannot open associative storage file");
      read_storage(fd);
      \$fclose(fd);
      commit_storage();
    end
  endtask
  task automatic save_execution(input string path);
    integer fd;
    begin
      if (\$isunknown(clk) || old_clock !== clk)
        \$fatal(1,"Execution image requires a settled known clock");
      fd=\$fopen(path,"w");
      if (fd==0) \$fatal(1,"Cannot open associative execution file");
      \$fwrite(fd,"${d.portableExecutionIdentity} %b %b\\n",clk,reset_seen);
      write_storage(fd);
      \$fclose(fd);
    end
  endtask
  task automatic load_execution(input string path);
    integer fd, status;
    string identity, phase, reset_history;
    begin
      fd=\$fopen(path,"r");
      if (fd==0) \$fatal(1,"Cannot open associative execution file");
      status=\$fscanf(fd,"%s %s %s",identity,phase,reset_history);
      if (status!=3 || identity!="${d.portableExecutionIdentity}" ||
          (phase!="0" && phase!="1") ||
          (reset_history!="0" && reset_history!="1"))
        \$fatal(1,"Invalid associative execution header");
      if (\$isunknown(clk) || old_clock !== clk ||
          (phase=="0" && clk !== 1'b0) ||
          (phase=="1" && clk !== 1'b1))
        \$fatal(1,"Execution image clock does not match");
      read_storage(fd);
      \$fclose(fd);
      commit_storage();
      reset_seen=(reset_history=="1");
    end
  endtask
endmodule
''');
  return source.toString();
}
