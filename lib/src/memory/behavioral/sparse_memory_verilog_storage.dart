// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// sparse_memory_verilog_storage.dart
// Growable hash-backed four-state storage for behavioral Verilog models.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

// ROHD's sanitizer also checks SystemVerilog reserved words.
// ignore: implementation_imports
import 'package:rohd/src/utilities/sanitizer.dart';

/// Emits Icarus-compatible sparse storage without a depth-sized allocation.
///
/// Known addresses use a growable chained hash table. Allocated words can be
/// traversed by ordinal using `stored_address` and `stored_value`; ordinals
/// retain insertion order until `clear_words`. Reset releases all allocations
/// and installs `default_word`. `storage_revision` changes after mutations.
///
/// [initialValue] is a generated SystemVerilog word literal. [prefix] qualifies
/// storage names so a module can contain independent stores.
String sparseMemoryVerilogStorage({
  required int addrWidth,
  required int dataWidth,
  String prefix = '',
  String initialValue = "'x",
}) {
  if (addrWidth < 1 ||
      dataWidth < 1 ||
      !Sanitizer.isSanitary('${prefix}stored_word')) {
    throw ArgumentError('Invalid sparse Verilog storage geometry or prefix.');
  }
  final source = '''
  logic [${addrWidth - 1}:0] stored_addresses[];
  logic [${dataWidth - 1}:0] stored_words[];
  integer stored_next[], stored_buckets[];
  integer stored_count=0, stored_capacity=0;
  logic [${dataWidth - 1}:0] default_word=$initialValue;
  logic [63:0] storage_revision=0;

  function automatic integer hash_address(
      input logic [${addrWidth - 1}:0] address, input integer bucket_count);
    logic [31:0] hash;
    begin
      hash=32'h811c9dc5;
      for(integer bit_index=0;bit_index<$addrWidth;bit_index=bit_index+8)
        hash=(hash ^ ((address >> bit_index) & 8'hff))*32'h01000193;
      hash=hash ^ (hash >> 16);
      hash=hash*32'h7feb352d;
      hash=hash ^ (hash >> 15);
      hash=hash*32'h846ca68b;
      hash=hash ^ (hash >> 16);
      hash_address=hash & (bucket_count-1);
    end
  endfunction

  function automatic integer find_stored_word(
      input logic [${addrWidth - 1}:0] address);
    integer cursor;
    begin
      if(\$isunknown(address))
        \$fatal(1,"Sparse storage requires a known address");
      cursor=stored_capacity==0 ? 0
          : stored_buckets[hash_address(address,stored_capacity*2)];
      find_stored_word=-1;
      while(cursor!=0 && find_stored_word<0) begin
        if(stored_addresses[cursor-1] === address)
          find_stored_word=cursor-1;
        else cursor=stored_next[cursor-1];
      end
    end
  endfunction

  function automatic [${dataWidth - 1}:0] stored_word(
      input logic [${addrWidth - 1}:0] address);
    integer slot;
    begin
      slot=find_stored_word(address);
      stored_word=slot<0 ? default_word : stored_words[slot];
    end
  endfunction

  function automatic [${addrWidth - 1}:0] stored_address(
      input integer position);
    if(position<0 || position>=stored_count)
      \$fatal(1,"Sparse storage ordinal out of range");
    else stored_address=stored_addresses[position];
  endfunction

  function automatic [${dataWidth - 1}:0] stored_value(
      input integer position);
    if(position<0 || position>=stored_count)
      \$fatal(1,"Sparse storage ordinal out of range");
    else stored_value=stored_words[position];
  endfunction

  task automatic stored_snapshot_order(output integer positions[]);
    integer start, limit, root, child, held;
    logic sifting;
    begin
      positions=new[stored_count];
      for(integer i=0;i<stored_count;i=i+1) positions[i]=i;
      start=stored_count/2;
      limit=stored_count;
      while(limit>1) begin
        if(start>0) begin
          start=start-1;
          root=start;
          held=positions[root];
        end else begin
          limit=limit-1;
          held=positions[limit];
          positions[limit]=positions[0];
          root=0;
        end
        sifting=1;
        while(sifting && root*2+1<limit) begin
          child=root*2+1;
          if(child+1<limit &&
              stored_addresses[positions[child]] <
                  stored_addresses[positions[child+1]]) child=child+1;
          if(stored_addresses[held] < stored_addresses[positions[child]]) begin
            positions[root]=positions[child];
            root=child;
          end else sifting=0;
        end
        positions[root]=held;
      end
    end
  endtask

  task automatic grow_storage;
    integer capacity, bucket;
    begin
      if(stored_capacity>=536870912)
        \$fatal(1,"Sparse storage allocation capacity exhausted");
      capacity=stored_capacity==0 ? 8 : stored_capacity*2;
      stored_addresses=new[capacity](stored_addresses);
      stored_words=new[capacity](stored_words);
      stored_next=new[capacity](stored_next);
      stored_buckets=new[capacity*2];
      for(integer i=0;i<capacity*2;i=i+1) stored_buckets[i]=0;
      for(integer i=0;i<stored_count;i=i+1) begin
        bucket=hash_address(stored_addresses[i],capacity*2);
        stored_next[i]=stored_buckets[bucket];
        stored_buckets[bucket]=i+1;
      end
      stored_capacity=capacity;
    end
  endtask

  task automatic store_word(
      input logic [${addrWidth - 1}:0] address,
      input logic [${dataWidth - 1}:0] value);
    integer slot, bucket;
    begin
      slot=find_stored_word(address);
      if(slot<0) begin
        if(stored_count==stored_capacity) grow_storage();
        slot=stored_count;
        bucket=hash_address(address,stored_capacity*2);
        stored_addresses[slot]=address;
        stored_next[slot]=stored_buckets[bucket];
        stored_buckets[bucket]=slot+1;
        stored_count=stored_count+1;
      end
      stored_words[slot]=value;
      storage_revision=storage_revision+1;
    end
  endtask

  task automatic clear_words(input logic [${dataWidth - 1}:0] value);
    begin
      stored_addresses.delete();
      stored_words.delete();
      stored_next.delete();
      stored_buckets.delete();
      stored_count=0;
      stored_capacity=0;
      default_word=value;
      storage_revision=storage_revision+1;
    end
  endtask
''';
  return source.replaceAllMapped(
      RegExp(r'\b(stored_addresses|stored_words|stored_next|stored_buckets|'
          'stored_count|stored_capacity|default_word|storage_revision|'
          'hash_address|find_stored_word|stored_word|stored_address|'
          r'stored_value|stored_snapshot_order|grow_storage|store_word|clear_words)\b'),
      (match) => '$prefix${match[0]}');
}
