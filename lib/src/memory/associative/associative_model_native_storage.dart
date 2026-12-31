// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// associative_model_native_storage.dart
// Sparse indexed state and symbolic address regions for behavioral Verilog.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd_hcl/src/memory/behavioral/sparse_memory_verilog_storage.dart';

/// Sparse indexed overrides with ordered traversal and implicit defaults.
String associativeModelVerilogStorage(
        {required int entryCount,
        required int wordWidth,
        String prefix = ''}) =>
    '''
  ${sparseMemoryVerilogStorage(addrWidth: max(1, (entryCount - 1).bitLength), dataWidth: wordWidth, prefix: '${prefix}words_')}
  logic [${wordWidth - 1}:0] default_entry='x;
  // Explicit sensitivity avoids simulator-specific function dependency tracking.
  longint unsigned storage_revision=0;
  longint unsigned stored_indices[];
  integer stored_count=0;
  logic [${max(1, (entryCount - 1).bitLength) - 1}:0] effect_patterns[];
  logic [${wordWidth - 1}:0] effect_values[];
  integer effect_count=0;
  logic [${max(1, (entryCount - 1).bitLength) - 1}:0] implicit_patterns[];
  logic [${wordWidth - 1}:0] implicit_values[];
  longint unsigned implicit_sizes[];
  integer implicit_count=0;
  initial stored_indices=new[0];
  function automatic logic index_matches(
      input logic [${max(1, (entryCount - 1).bitLength) - 1}:0] pattern,
      input logic [${max(1, (entryCount - 1).bitLength) - 1}:0] address);
    begin
      index_matches=1'b1;
      for (integer b=0;b<${max(1, (entryCount - 1).bitLength)};b=b+1)
        if ((pattern[b]===1'b0 || pattern[b]===1'b1) &&
            pattern[b]!==address[b]) index_matches=1'b0;
    end
  endfunction
  function automatic [${max(1, (entryCount - 1).bitLength) - 1}:0] region_minimum(
      input logic [${max(1, (entryCount - 1).bitLength) - 1}:0] pattern);
    for (integer b=0;b<${max(1, (entryCount - 1).bitLength)};b=b+1)
      region_minimum[b]=pattern[b]===1'b1;
  endfunction
  function automatic [${max(1, (entryCount - 1).bitLength) - 1}:0] region_maximum(
      input logic [${max(1, (entryCount - 1).bitLength) - 1}:0] pattern);
    for (integer b=0;b<${max(1, (entryCount - 1).bitLength)};b=b+1)
      region_maximum[b]=pattern[b]!==1'b0;
  endfunction
  function automatic integer entry_position(input longint unsigned index);
    integer low, high, middle;
    begin
      low=0; high=stored_count;
      while (low<high) begin
        middle=low+(high-low)/2;
        if (stored_indices[middle]<index) low=middle+1;
        else high=middle;
      end
      entry_position=low;
    end
  endfunction
  function automatic logic entry_present(input longint unsigned index);
    integer position;
    begin
      position=entry_position(index);
      entry_present=position<stored_count && stored_indices[position]==index;
    end
  endfunction
  function automatic [${wordWidth - 1}:0] read_entry(input longint unsigned index);
    begin
      if (${prefix}words_find_stored_word(${max(1, (entryCount - 1).bitLength)}'(index))>=0)
        read_entry=${prefix}words_stored_word(${max(1, (entryCount - 1).bitLength)}'(index));
      else begin
        read_entry=default_entry;
        for (integer effect=0;effect<effect_count;effect=effect+1)
          if (index_matches(effect_patterns[effect],${max(1, (entryCount - 1).bitLength)}'(index)))
            read_entry=effect_values[effect];
      end
    end
  endfunction
  task automatic write_entry(input longint unsigned index,
      input logic [${wordWidth - 1}:0] value);
    integer position;
    begin
      position=entry_position(index);
      if (position==stored_count || stored_indices[position]!=index) begin
        stored_indices=new[stored_count+1](stored_indices);
        for (integer move=stored_count;move>position;move=move-1)
          stored_indices[move]=stored_indices[move-1];
        stored_indices[position]=index; stored_count=stored_count+1;
      end
      ${prefix}words_store_word(${max(1, (entryCount - 1).bitLength)}'(index),value);
      storage_revision=storage_revision+1;
    end
  endtask
  task automatic write_region(
      input logic [${max(1, (entryCount - 1).bitLength) - 1}:0] pattern,
      input logic [${wordWidth - 1}:0] value);
    begin
      for (integer position=0;position<stored_count;position=position+1)
        if (index_matches(pattern,${max(1, (entryCount - 1).bitLength)}'(stored_indices[position])))
          ${prefix}words_store_word(${max(1, (entryCount - 1).bitLength)}'(stored_indices[position]),value);
      effect_patterns=new[effect_count+1](effect_patterns);
      effect_values=new[effect_count+1](effect_values);
      effect_patterns[effect_count]=pattern;
      effect_values[effect_count]=value; effect_count=effect_count+1;
      storage_revision=storage_revision+1;
    end
  endtask
  task automatic collect_implicit_regions_with_boundaries(
      input logic [${max(1, (entryCount - 1).bitLength) - 1}:0] boundaries[]);
    logic [${max(1, (entryCount - 1).bitLength) - 1}:0] stack[], pattern, boundary_pattern;
    integer stack_count, split, candidate;
    logic overlaps;
    longint unsigned size;
    begin
      implicit_count=0; implicit_patterns=new[0];
      implicit_values=new[0]; implicit_sizes=new[0];
      stack=new[1]; stack[0]='x; stack_count=1;
      while (stack_count>0) begin
        stack_count=stack_count-1; pattern=stack[stack_count];
        if ({1'b0,region_minimum(pattern)}<${max(1, (entryCount - 1).bitLength) + 1}'($entryCount)) begin
          split=-1;
          if ({1'b0,region_maximum(pattern)}>=${max(1, (entryCount - 1).bitLength) + 1}'($entryCount))
            for (integer b=0;b<${max(1, (entryCount - 1).bitLength)};b=b+1)
              if (pattern[b]!==1'b0 && pattern[b]!==1'b1) split=b;
          for (integer c=0;c<effect_count+stored_count+\$size(boundaries) && split<0;c=c+1) begin
            if (c<effect_count) boundary_pattern=effect_patterns[c];
            else if (c<effect_count+stored_count)
              boundary_pattern=${max(1, (entryCount - 1).bitLength)}'(stored_indices[c-effect_count]);
            else boundary_pattern=boundaries[c-effect_count-stored_count];
            overlaps=1'b1; candidate=-1;
            for (integer b=0;b<${max(1, (entryCount - 1).bitLength)};b=b+1)
              if (boundary_pattern[b]===1'b0 || boundary_pattern[b]===1'b1) begin
                if (pattern[b]===1'b0 || pattern[b]===1'b1) begin
                  if (pattern[b]!==boundary_pattern[b]) overlaps=1'b0;
                end else candidate=b;
              end
            if (overlaps && candidate>=0) split=candidate;
          end
          if (split>=0) begin
            stack=new[stack_count+2](stack);
            boundary_pattern=pattern; boundary_pattern[split]=1'b1;
            stack[stack_count]=boundary_pattern;
            boundary_pattern[split]=1'b0; stack[stack_count+1]=boundary_pattern;
            stack_count=stack_count+2;
          end else if (!entry_present(longint'(region_minimum(pattern)))) begin
            size=1;
            for (integer b=0;b<${max(1, (entryCount - 1).bitLength)};b=b+1)
              if (pattern[b]!==1'b0 && pattern[b]!==1'b1) size=size*2;
            implicit_patterns=new[implicit_count+1](implicit_patterns);
            implicit_values=new[implicit_count+1](implicit_values);
            implicit_sizes=new[implicit_count+1](implicit_sizes);
            implicit_patterns[implicit_count]=pattern;
            implicit_values[implicit_count]=read_entry(longint'(region_minimum(pattern)));
            implicit_sizes[implicit_count]=size; implicit_count=implicit_count+1;
          end
        end
      end
    end
  endtask
  task automatic collect_implicit_regions;
    logic [${max(1, (entryCount - 1).bitLength) - 1}:0] boundaries[];
    begin
      boundaries=new[0];
      collect_implicit_regions_with_boundaries(boundaries);
    end
  endtask
  function automatic [${max(1, (entryCount - 1).bitLength)}:0] region_before(
      input logic [${max(1, (entryCount - 1).bitLength) - 1}:0] pattern,
      input logic [${max(1, (entryCount - 1).bitLength)}:0] bound);
    logic [${max(1, (entryCount - 1).bitLength) - 1}:0] candidate, trial;
    begin
      candidate=pattern; region_before='0;
      if ({1'b0,region_minimum(pattern)}<bound) begin
        for (integer b=${max(1, (entryCount - 1).bitLength) - 1};b>=0;b=b-1)
          if (candidate[b]!==1'b0 && candidate[b]!==1'b1) begin
            trial=candidate; trial[b]=1'b1;
            candidate[b]={1'b0,region_minimum(trial)}<bound;
          end
        region_before={1'b1,candidate};
      end
    end
  endfunction
  task automatic select_regions(input logic [${wordWidth - 2}:0] key,
      input logic highest, output logic found,
      output logic [${max(1, (entryCount - 1).bitLength) - 1}:0] chosen);
    logic [${max(1, (entryCount - 1).bitLength) - 1}:0] pattern, minimum, maximum, positive;
    logic [${max(1, (entryCount - 1).bitLength)}:0] first, threshold, prior_member;
    logic [${max(1, (entryCount - 1).bitLength) - 1}:0] any_index, all_index, baseline, required_bits;
    logic [${wordWidth - 1}:0] entry;
    logic matched, leading_match;
    begin
      collect_implicit_regions();
      first=${max(1, (entryCount - 1).bitLength) + 1}'($entryCount);
      threshold=first; found=1'b0; leading_match=1'b0;
      any_index='0; chosen='0;
      for (integer position=0;position<stored_count+implicit_count;position=position+1) begin
        if (position<stored_count) begin
          pattern=${max(1, (entryCount - 1).bitLength)}'(stored_indices[position]);
          entry=read_entry(stored_indices[position]);
        end else begin
          pattern=implicit_patterns[position-stored_count];
          entry=implicit_values[position-stored_count];
        end
        matched=entry[${wordWidth - 1}] & (key==entry[${wordWidth - 2}:0]);
        found=found | matched;
        if (matched!==1'b0) begin
          minimum=region_minimum(pattern); maximum=region_maximum(pattern);
          any_index=any_index | maximum;
          if ({1'b0,minimum}<first) begin first={1'b0,minimum}; leading_match=matched; end
          if (matched===1'b1 && maximum>chosen) chosen=maximum;
          if (matched!==1'b1) begin
            positive=minimum;
            if (minimum=='0)
              for (integer b=${max(1, (entryCount - 1).bitLength) - 1};b>=0;b=b-1)
                if (pattern[b]!==1'b0 && pattern[b]!==1'b1) positive=${max(1, (entryCount - 1).bitLength)}'(1)<<b;
            if (positive!='0 && {1'b0,positive}<threshold) threshold={1'b0,positive};
          end
        end
      end
      if (!highest) begin
        chosen=${max(1, (entryCount - 1).bitLength)}'(first);
        if (leading_match!==1'b1) begin
          chosen='0;
          for (integer b=0;b<${max(1, (entryCount - 1).bitLength)};b=b+1)
            if (any_index[b]) chosen[b]=1'bx;
        end
      end else if (threshold<${max(1, (entryCount - 1).bitLength) + 1}'($entryCount)) begin
        baseline='0;
        for (integer position=0;position<stored_count+implicit_count;position=position+1) begin
          if (position<stored_count) begin
            pattern=${max(1, (entryCount - 1).bitLength)}'(stored_indices[position]);
            entry=read_entry(stored_indices[position]);
          end else begin
            pattern=implicit_patterns[position-stored_count];
            entry=implicit_values[position-stored_count];
          end
          matched=entry[${wordWidth - 1}] & (key==entry[${wordWidth - 2}:0]);
          prior_member=region_before(pattern,threshold);
          if (matched===1'b1 && prior_member[${max(1, (entryCount - 1).bitLength)}] &&
              prior_member[${max(1, (entryCount - 1).bitLength) - 1}:0]>baseline)
            baseline=prior_member[${max(1, (entryCount - 1).bitLength) - 1}:0];
        end
        any_index=baseline; all_index=baseline;
        for (integer position=0;position<stored_count+implicit_count;position=position+1) begin
          if (position<stored_count) begin
            pattern=${max(1, (entryCount - 1).bitLength)}'(stored_indices[position]);
            entry=read_entry(stored_indices[position]);
          end else begin
            pattern=implicit_patterns[position-stored_count];
            entry=implicit_values[position-stored_count];
          end
          matched=entry[${wordWidth - 1}] & (key==entry[${wordWidth - 2}:0]);
          maximum=region_maximum(pattern);
          if (matched!==1'b0 && {1'b0,maximum}>=threshold) begin
            any_index=any_index | maximum;
            required_bits=maximum;
            for (integer b=0;b<${max(1, (entryCount - 1).bitLength)};b=b+1)
              if (pattern[b]!==1'b0 && pattern[b]!==1'b1 &&
                  {1'b0,(maximum & ~(${max(1, (entryCount - 1).bitLength)}'(1)<<b))}>=threshold)
                required_bits[b]=1'b0;
            all_index=all_index & required_bits;
          end
        end
        for (integer b=0;b<${max(1, (entryCount - 1).bitLength)};b=b+1)
          chosen[b]=all_index[b]===any_index[b] ? all_index[b] : 1'bx;
      end
    end
  endtask
  task automatic clear_entries(input logic [${wordWidth - 1}:0] value);
    ${prefix}words_clear_words(value);
    stored_indices=new[0]; stored_count=0; default_entry=value;
    effect_patterns.delete(); effect_values.delete(); effect_count=0;
    implicit_patterns.delete(); implicit_values.delete(); implicit_sizes.delete();
    implicit_count=0;
    storage_revision=storage_revision+1;
  endtask
'''
        .replaceAllMapped(
            RegExp(r'\b(default_entry|entry_position|entry_present|'
                'storage_revision|stored_indices|stored_count|read_entry|'
                'effect_patterns|effect_values|effect_count|'
                'implicit_patterns|implicit_values|implicit_sizes|'
                'implicit_count|'
                'index_matches|region_minimum|region_maximum|'
                'region_before|select_regions|'
                r'collect_implicit_regions(?:_with_boundaries)?|write_region|write_entry|clear_entries)\b'),
            (match) => '$prefix${match[0]}');
