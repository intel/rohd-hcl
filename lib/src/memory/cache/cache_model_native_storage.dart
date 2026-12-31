// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// cache_model_native_storage.dart
// Sparse cache lines and resident-way traversal for behavioral Verilog.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd_hcl/src/memory/behavioral/sparse_memory_verilog_storage.dart';

/// Sparse resident words, per-set lists, and replacement state.
String cacheModelVerilogSparseLines({
  required int sets,
  required int ways,
  required int addressWidth,
  required int dataWidth,
  required int metadataWidth,
  String prefix = '',
}) {
  final rowWidth = max(1, (sets * ways - 1).bitLength);
  final setWidth = max(1, (sets - 1).bitLength);
  final pointerWidth = max(1, (sets * ways).bitLength);
  final wayWidth = max(1, (ways - 1).bitLength);
  final wordWidth = addressWidth + dataWidth + metadataWidth + 1;
  return '''
  ${sparseMemoryVerilogStorage(addrWidth: rowWidth, dataWidth: wordWidth, prefix: '${prefix}line_', initialValue: "'0")}
  ${sparseMemoryVerilogStorage(addrWidth: rowWidth, dataWidth: pointerWidth * 2, prefix: '${prefix}link_', initialValue: "'0")}
  ${sparseMemoryVerilogStorage(addrWidth: setWidth, dataWidth: pointerWidth, prefix: '${prefix}head_', initialValue: "'0")}
  ${sparseMemoryVerilogStorage(addrWidth: setWidth, dataWidth: wayWidth, prefix: '${prefix}replacement_', initialValue: "'0")}
  function automatic logic is_resident(input longint unsigned row);
    logic [${wordWidth - 1}:0] value;
    value=line_stored_word($rowWidth'(row));
    is_resident=value[${wordWidth - 1}];
  endfunction
  function automatic [${addressWidth - 1}:0] read_line_address(input longint unsigned row);
    read_line_address=$addressWidth'(line_stored_word($rowWidth'(row)));
  endfunction
  function automatic [${dataWidth - 1}:0] read_line_data(input longint unsigned row);
    read_line_data=$dataWidth'(line_stored_word($rowWidth'(row)) >> $addressWidth);
  endfunction
  function automatic [${metadataWidth - 1}:0] read_line_metadata(input longint unsigned row);
    read_line_metadata=$metadataWidth'(line_stored_word($rowWidth'(row)) >> ${addressWidth + dataWidth});
  endfunction
  function automatic longint resident_head(input longint unsigned set);
    resident_head=longint'(head_stored_word($setWidth'(set)))-1;
  endfunction
  function automatic longint resident_next(input longint unsigned row);
    resident_next=longint'($pointerWidth'(link_stored_word($rowWidth'(row))))-1;
  endfunction
  function automatic longint unsigned read_next_way(input longint unsigned set);
    read_next_way=longint'(replacement_stored_word($setWidth'(set)));
  endfunction
  task automatic write_next_way(input longint unsigned set, way);
    replacement_store_word($setWidth'(set),$wayWidth'(way));
  endtask
  task automatic mark_resident(input longint unsigned row);
    longint unsigned set;
    longint head;
    logic [${pointerWidth * 2 - 1}:0] link;
    logic [${wordWidth - 1}:0] value;
    begin
      if (!is_resident(row)) begin
        set=row/$ways; head=resident_head(set);
        link_store_word($rowWidth'(row),{$pointerWidth'b0,$pointerWidth'(head+1)});
        if (head>=0) begin
          link=link_stored_word($rowWidth'(head));
          link[${pointerWidth * 2 - 1}:$pointerWidth]=$pointerWidth'(row+1);
          link_store_word($rowWidth'(head),link);
        end
        head_store_word($setWidth'(set),$pointerWidth'(row+1));
        value=line_stored_word($rowWidth'(row));
        value[${wordWidth - 1}]=1'b1; line_store_word($rowWidth'(row),value);
      end
    end
  endtask
  task automatic store_line(input longint unsigned row,
      input logic [${addressWidth - 1}:0] address,
      input logic [${dataWidth - 1}:0] data,
      input logic [${metadataWidth - 1}:0] metadata);
    mark_resident(row);
    line_store_word($rowWidth'(row),{1'b1,metadata,data,address});
  endtask
  task automatic drop_resident(input longint unsigned row);
    longint unsigned set;
    longint previous, following;
    logic [${pointerWidth * 2 - 1}:0] link, adjacent;
    begin
      if (is_resident(row)) begin
        set=row/$ways; link=link_stored_word($rowWidth'(row));
        previous=longint'(link[${pointerWidth * 2 - 1}:$pointerWidth])-1;
        following=longint'(link[${pointerWidth - 1}:0])-1;
        if (previous<0) head_store_word($setWidth'(set),$pointerWidth'(following+1));
        else begin
          adjacent=link_stored_word($rowWidth'(previous));
          adjacent[${pointerWidth - 1}:0]=$pointerWidth'(following+1);
          link_store_word($rowWidth'(previous),adjacent);
        end
        if (following>=0) begin
          adjacent=link_stored_word($rowWidth'(following));
          adjacent[${pointerWidth * 2 - 1}:$pointerWidth]=$pointerWidth'(previous+1);
          link_store_word($rowWidth'(following),adjacent);
        end
        line_store_word($rowWidth'(row),'0);
      end
    end
  endtask
  task automatic clear_lines;
    line_clear_words('0); link_clear_words('0);
    head_clear_words('0); replacement_clear_words('0);
  endtask
'''
      .replaceAllMapped(
          RegExp(r'\b(is_resident|read_line_address|read_line_data|'
              'read_line_metadata|resident_head|resident_next|read_next_way|'
              'write_next_way|mark_resident|store_line|drop_resident|'
              'clear_lines|line_stored_word|line_store_word|line_clear_words|'
              'link_stored_word|link_store_word|link_clear_words|'
              'head_stored_word|head_store_word|head_clear_words|'
              'replacement_stored_word|replacement_store_word|'
              r'replacement_clear_words)\b'),
          (match) => '$prefix${match[0]}');
}
