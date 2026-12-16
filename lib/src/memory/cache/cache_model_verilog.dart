// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// cache_model_verilog.dart
// Whole-cache four-state behavioral Verilog execution backend.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
// ROHD's sanitizer also rejects SystemVerilog keywords.
// ignore: implementation_imports
import 'package:rohd/src/utilities/sanitizer.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';
import 'package:rohd_hcl/src/memory/behavioral/sparse_memory_verilog_storage.dart';
import 'package:rohd_hcl/src/memory/cache/cache_model_description.dart';
import 'package:rohd_hcl/src/memory/cache/cache_model_native_storage.dart';
import 'package:rohd_hcl/src/memory/cache/cache_model_serialized_backends.dart';

/// Simulation-only transactional cache with portable execution state.
class CacheModelVerilog implements ComponentModelVerilog {
  /// Frozen elaboration geometry.
  final CacheModelDescription description;

  /// Creates the built-in round-robin implementation.
  CacheModelVerilog(this.description);

  @override
  String generateModelSystemVerilog({required String moduleName}) {
    if (!Sanitizer.isSanitary(moduleName)) {
      throw ArgumentError.value(
          moduleName, 'moduleName', 'Invalid identifier.');
    }
    final d = description;
    if (d.serialized) {
      return generateSerializedCacheVerilog(d, moduleName);
    }
    final req = d.requestFields;
    final rsp = d.responseFields;
    final ev = d.evictionFields;
    final aw = req['address']!;
    final dw = req['data']!;
    final mw = req['lineMetadata']!;
    final tw = req['token']!;
    final cw = req['requestContext']!;
    final maskw = req['writeMask']!;
    final maxw = [...req.values, ...rsp.values, ...ev.values, 64]
        .reduce((a, b) => a > b ? a : b);
    const transactionArrays = [
      'queue',
      'owner',
      'operation',
      'status',
      'cause',
      'pending_way',
      'victim',
      'pending',
      'hit',
      'before_present',
      'before_meta_present',
      'address',
      'victim_address',
      'token',
      'data',
      'before_data',
      'response_data',
      'victim_data',
      'metadata',
      'before_metadata',
      'response_metadata',
      'victim_metadata',
      'mask',
      'context_bits',
      'eligible',
    ];
    final offerWidth = max(1, (d.portCount * d.maxOutstanding - 1).bitLength);
    String field(String packed, Map<String, int> fields, String name) =>
        '$packed[${d.offset(fields, name)} +: ${fields[name]}]';
    final ports = [
      for (final p in d.inputPorts.entries)
        'input logic [${p.value - 1}:0] ${p.key}',
      for (final p in d.outputPorts.entries)
        'output logic [${p.value - 1}:0] ${p.key}',
    ];
    final b = StringBuffer('''
module $moduleName (
  ${ports.join(',\n  ')}
);
  localparam longint S=${d.setCount}, W=${d.waysPerSet};
  localparam integer P=${d.portCount}, N=${d.maxOutstanding},
    AW=$aw, DW=$dw, MW=$mw, TW=$tw, CW=$cw, KW=$maskw,
    BW=${aw + dw + mw}, MAXW=$maxw;
  longint cycle=0;
  ${cacheModelVerilogSparseLines(sets: d.setCount, ways: d.waysPerSet, addressWidth: aw, dataWidth: dw, metadataWidth: mw)}
  ${sparseMemoryVerilogStorage(addrWidth: max(1, (d.setCount - 1).bitLength), dataWidth: 64, prefix: 'blocked_', initialValue: "'0")}
  ${sparseMemoryVerilogStorage(addrWidth: max(1, (d.maxOutstanding - 1).bitLength), dataWidth: 1, prefix: 'slot_', initialValue: "'0")}
  ${sparseMemoryVerilogStorage(addrWidth: offerWidth, dataWidth: 32, prefix: 'offer_', initialValue: "'0")}
  // Dynamic packed entries avoid simulator-specific associative arrays.
  logic [BW-1:0] backing[];
  integer count=0, transaction_capacity=0, queue[], offer_count[0:P-1];
  integer owner[], operation[], status[], cause[];
  longint pending_way[];
  logic victim[], pending[], hit[], before_present[], before_meta_present[];
  logic [AW-1:0] address[], victim_address[];
  logic [TW-1:0] token[];
  logic [DW-1:0] data[], before_data[], response_data[], victim_data[];
  logic [MW-1:0] metadata[], before_metadata[], response_metadata[], victim_metadata[];
  logic [KW-1:0] mask[];
  logic [CW-1:0] context_bits[];
  longint eligible[];
  function automatic integer offer_at(input integer port_number, position);
    offer_at=integer'(offer_stored_word($offerWidth'(port_number)*$offerWidth'(N)+$offerWidth'(position)));
  endfunction
  task automatic store_offer(input integer port_number, position, value);
    offer_store_word($offerWidth'(port_number)*$offerWidth'(N)+$offerWidth'(position),32'(value));
  endtask
  task automatic grow_transactions(input integer required_size);
    integer capacity;
    begin
      if (required_size>transaction_capacity) begin
        capacity=transaction_capacity==0 ? (N<8 ? N : 8) : transaction_capacity;
        while (capacity<required_size) capacity=capacity>N/2 ? N : capacity*2;
${transactionArrays.map((name) => '        $name=new[capacity]($name);').join('\n')}
        transaction_capacity=capacity;
      end
    end
  endtask
  task automatic clear_transactions;
    begin
${transactionArrays.map((name) => '      $name.delete();').join('\n')}
      transaction_capacity=0;
      slot_clear_words('0); offer_clear_words('0);
    end
  endtask
  logic [${d.packedWidth(req) - 1}:0] request_bits[0:P-1], sampled_request[0:P-1];
  logic request_valid[0:P-1], request_ready[0:P-1], response_ready[0:P-1],
    eviction_ready[0:P-1];
  logic sample_valid[0:P-1], sample_ready[0:P-1];
  integer response_slot[0:P-1], eviction_slot[0:P-1];
  integer sampled_response[0:P-1], sampled_eviction[0:P-1];
  logic sampled_response_ready[0:P-1], sampled_eviction_ready[0:P-1];
  logic [${d.packedWidth(rsp) - 1}:0] response_bits[0:P-1];
  logic [${d.packedWidth(ev) - 1}:0] eviction_bits[0:P-1];
  logic output_response_valid[0:P-1], output_eviction_valid[0:P-1],
    token_conflict[0:P-1];
  logic old_clock;
  function automatic logic used_slot(input integer index);
    used_slot=slot_stored_word(${max(1, (d.maxOutstanding - 1).bitLength)}'(index));
  endfunction
  function automatic [MAXW-1:0] normalize(input [MAXW-1:0] value);
    for (integer i=0;i<MAXW;i=i+1)
      normalize[i]=value[i] === 1'bz ? 1'bx : value[i];
  endfunction
  function automatic [DW-1:0] merge_data(
      input [DW-1:0] old_data, new_data, input [KW-1:0] enables);
    for (integer i=0;i<DW;i=i+1)
      if (enables[i/(DW/KW)] === 1'b0) merge_data[i]=old_data[i];
      else if (enables[i/(DW/KW)] === 1'b1) merge_data[i]=new_data[i];
      else if ((old_data[i] === new_data[i]) &&
          (old_data[i] === 1'b0 || old_data[i] === 1'b1))
        merge_data[i]=old_data[i];
      else merge_data[i]=1'bx;
  endfunction
  function automatic integer backing_index(input [AW-1:0] a);
    backing_index=-1;
    for (integer i=0;i<backing.size();i=i+1)
      if (AW'(backing[i]) == a) backing_index=i;
  endfunction
  task automatic write_backing(input [AW-1:0] a,
      input [DW-1:0] v, input [MW-1:0] m);
    integer i;
    begin
      i=backing_index(a);
      if (i<0) begin
        i=backing.size();
        backing=new[i+1](backing);
      end
      backing[i]={MW'(normalize(m)),DW'(normalize(v)),a};
    end
  endtask
  task automatic finish(input integer t, result);
    begin
      status[t]=result;
      response_data[t]='0; response_metadata[t]='0;
    end
  endtask
  task automatic commit_operation(input integer t);
    longint s, row;
    logic [DW-1:0] value;
    begin
      s=address[t]%S; row=s*W+pending_way[t];
      if (operation[t]==3) drop_resident(row);
      else begin
        if (operation[t]==2 || operation[t]==5)
          value=merge_data(before_data[t],data[t],mask[t]);
        else if (operation[t]==4) value=before_data[t];
        else value=data[t];
        store_line(row,address[t],DW'(normalize(value)),
            MW'(normalize(operation[t]==4 ? before_metadata[t] : metadata[t])));
        if (!hit[t]) write_next_way(s,(pending_way[t]+1)%W);
      end
      finish(t,operation[t]==1 ? 2 : (hit[t] ? 0 : 1));
      if (operation[t]!=1) begin
        if (before_present[t]) response_data[t]=before_data[t];
        if (before_meta_present[t]) response_metadata[t]=before_metadata[t];
      end
      pending[t]=0;
    end
  endtask
  task automatic begin_operation(input integer t);
    longint s, way, row, candidate;
    integer bi;
    begin
      s=address[t]%S; way=-1;
      for (longint i=resident_head(s);i>=0;i=resident_next(i))
        if (read_line_address(i)==address[t]) way=i%W;
      hit[t]=way>=0;
      if (operation[t]<0 || operation[t]>5) finish(t,3);
      else if (!hit[t] && operation[t]!=1 && operation[t]!=4 && operation[t]!=5)
        finish(t,1);
      else if (hit[t] && (operation[t]==0 || operation[t]==4)) begin
        finish(t,0); response_data[t]=read_line_data(s*W+way);
        response_metadata[t]=read_line_metadata(s*W+way);
      end else begin
        before_present[t]=hit[t] || operation[t]==4 || operation[t]==5;
        before_meta_present[t]=before_present[t];
        if (hit[t]) begin
          before_data[t]=read_line_data(s*W+way);
          before_metadata[t]=read_line_metadata(s*W+way);
        end else begin
          before_data[t]='x; before_metadata[t]='x;
          if (operation[t]==4 || operation[t]==5) begin
            bi=backing_index(address[t]);
            if (bi>=0) begin
              before_data[t]=DW'(backing[bi] >> AW);
              before_metadata[t]=MW'(backing[bi] >> (AW+DW));
            end
          end
          way=read_next_way(s); candidate=0;
          while (candidate<W && is_resident(s*W+way)) begin
            way=(way+1)%W; candidate=candidate+1;
          end
        end
        pending[t]=1; pending_way[t]=way; row=s*W+way;
        if (operation[t]==3 || (!hit[t] && is_resident(row))) begin
          victim[t]=1; victim_address[t]=read_line_address(row);
          victim_data[t]=read_line_data(row); victim_metadata[t]=read_line_metadata(row);
          cause[t]=operation[t]==3 ? 1 : 0;
          store_offer(owner[t],offer_count[owner[t]],t);
          offer_count[owner[t]]=offer_count[owner[t]]+1;
        end else commit_operation(t);
      end
    end
  endtask
  task automatic refresh_outputs;
    integer available, t;
    logic uncertain, conflict, token_unknown, unknown_grant;
    begin
      available=N-count; uncertain=0;
      for (integer p=0;p<P;p=p+1) begin
        conflict=0;
        token_unknown=request_valid[p] === 1'b1 &&
          (^${field('request_bits[p]', req, 'token')} === 1'bx);
        for (integer i=0;i<count;i=i+1)
          if (owner[queue[i]]==p && request_valid[p] === 1'b1 &&
              !token_unknown && token[queue[i]]==${field('request_bits[p]', req, 'token')})
            conflict=1;
        unknown_grant=\$isunknown(reset) || (reset === 1'b0 &&
          (uncertain || \$isunknown(request_valid[p]) || token_unknown));
        token_conflict[p]=reset === 1'b1 ? 1'b0 :
          token_unknown || \$isunknown(request_valid[p]) || \$isunknown(reset) ?
            1'bx : conflict;
        request_ready[p]=reset === 1'b1 ? 1'b0 : unknown_grant ? 1'bx :
          available>0 && !conflict;
        if (request_ready[p] === 1'b1 && request_valid[p] === 1'b1)
          available=available-1;
        else if (request_ready[p] === 1'bx && available>0) uncertain=1;
        response_slot[p]=-1;
        for (integer i=count-1;i>=0;i=i-1)
          if (owner[queue[i]]==p) response_slot[p]=queue[i];
        t=response_slot[p];
        if (t>=0) if (status[t]<0) response_slot[p]=-1;
        eviction_slot[p]=offer_count[p]>0 ? offer_at(p,0) : -1;
        output_response_valid[p]=reset === 1'b1 ? 1'b0 :
          \$isunknown(reset) ? 1'bx : response_slot[p]>=0;
        output_eviction_valid[p]=reset === 1'b1 ? 1'b0 :
          \$isunknown(reset) ? 1'bx : eviction_slot[p]>=0;
        if (response_slot[p]>=0) begin
          t=response_slot[p]; response_bits[p]='0;
''');
    for (final entry in {
      'token': 'token[t]',
      'status': 'status[t]',
      'data': 'response_data[t]',
      'lineMetadata': 'response_metadata[t]',
      'requestContext': 'context_bits[t]',
    }.entries) {
      b.writeln('          ${field('response_bits[p]', rsp, entry.key)}'
          '=${entry.value};');
    }
    b.writeln('''
        end
        if (eviction_slot[p]>=0) begin
          t=eviction_slot[p]; eviction_bits[p]='0;
''');
    for (final entry in {
      'token': 'token[t]',
      'cause': 'cause[t]',
      'address': 'victim_address[t]',
      'data': 'victim_data[t]',
      'lineMetadata': 'victim_metadata[t]',
      'requestContext': 'context_bits[t]',
    }.entries) {
      b.writeln('          ${field('eviction_bits[p]', ev, entry.key)}'
          '=${entry.value};');
    }
    b.writeln('''
        end
      end
    end
  endtask
''');
    for (var p = 0; p < d.portCount; p++) {
      b.writeln('''
  always @* begin
    request_bits[$p]=port_${p}_request_cache_request;
    request_valid[$p]=port_${p}_request_valid;
    response_ready[$p]=port_${p}_response_ready;
    eviction_ready[$p]=port_${p}_eviction_ready;
    port_${p}_request_ready=request_ready[$p];
    port_${p}_tokenConflict=token_conflict[$p];
    port_${p}_response_valid=output_response_valid[$p];
    port_${p}_eviction_valid=output_eviction_valid[$p];
    port_${p}_response_cache_response=response_bits[$p];
    port_${p}_eviction_cache_eviction=eviction_bits[$p];
  end
''');
    }
    b.writeln('''
  always @(reset${List.generate(d.portCount, (p) => ' or port_${p}_request_cache_request or port_${p}_request_valid').join()})
    begin
''');
    // Sample the external ports directly: their continuously mirrored arrays
    // may not yet have updated in this event region.
    for (var p = 0; p < d.portCount; p++) {
      b.writeln('''
      request_bits[$p]=port_${p}_request_cache_request;
      request_valid[$p]=port_${p}_request_valid;
''');
    }
    b.writeln('''
      refresh_outputs();
    end
  initial begin
    old_clock=clk;
    backing=new[0];
${d.initialBacking.entries.map((e) => "    write_backing(AW'('b${_bits(LogicValue.ofBigInt(e.key, aw))}),DW'('b${_bits(e.value.data)}),MW'('b${_bits(e.value.metadata)}));").join('\n')}
    for (integer i=0;i<P;i=i+1) offer_count[i]=0;
    refresh_outputs();
  end
  task automatic clock_edge;
    integer t, slot, begun, pos;
    longint s;
    begin
      if (\$isunknown(reset)) \$fatal(1,"Unknown cache reset");
      if (reset) begin
        count=0; cycle=0;
        clear_lines();
        clear_transactions(); blocked_clear_words('0);
        for (integer i=0;i<P;i=i+1) offer_count[i]=0;
      end else begin
        // Freeze every handshake before removing or committing anything.
        for (integer p=0;p<P;p=p+1) begin
          sample_valid[p]=request_valid[p]; sample_ready[p]=request_ready[p];
          sampled_request[p]=request_bits[p];
          sampled_response[p]=response_slot[p];
          sampled_eviction[p]=eviction_slot[p];
          sampled_response_ready[p]=response_ready[p];
          sampled_eviction_ready[p]=eviction_ready[p];
        end
        if (cycle==64'h7fffffffffffffff) \$fatal(1,"Cache cycle overflow");
        cycle=cycle+1;
        for (integer p=0;p<P;p=p+1) begin
          t=sampled_response[p];
          if (t>=0) begin
            if (\$isunknown(sampled_response_ready[p]))
              \$fatal(1,"Unknown cache response ready");
            if (sampled_response_ready[p]) begin
              pos=-1;
              for (integer i=0;i<count;i=i+1) if (queue[i]==t) pos=i;
              for (integer i=pos;i<count-1;i=i+1) queue[i]=queue[i+1];
              count=count-1; slot_store_word(${max(1, (d.maxOutstanding - 1).bitLength)}'(t),1'b0);
            end
          end
          t=sampled_eviction[p];
          if (t>=0) begin
            if (\$isunknown(sampled_eviction_ready[p]))
              \$fatal(1,"Unknown cache eviction ready");
            if (sampled_eviction_ready[p]) begin
              for (integer i=0;i<offer_count[p]-1;i=i+1)
                store_offer(p,i,offer_at(p,i+1));
              offer_count[p]=offer_count[p]-1;
              write_backing(victim_address[t],victim_data[t],victim_metadata[t]);
              victim[t]=0; commit_operation(t);
            end
          end
        end
        for (integer p=0;p<P;p=p+1) begin
          if (\$isunknown(sample_valid[p]) ||
              (sample_valid[p] === 1'b1 && \$isunknown(sample_ready[p])))
            \$fatal(1,"Unknown cache request control");
          if (sample_valid[p] === 1'b1 && sample_ready[p] === 1'b1) begin
            if ((^${field('sampled_request[p]', req, 'operation')} === 1'bx) ||
                (^${field('sampled_request[p]', req, 'address')} === 1'bx) ||
                (^${field('sampled_request[p]', req, 'token')} === 1'bx))
              \$fatal(1,"Unknown accepted cache request port %0d: %b",p,
                {${field('sampled_request[p]', req, 'operation')},
                 ${field('sampled_request[p]', req, 'address')},
                 ${field('sampled_request[p]', req, 'token')}});
            slot=0;
            while (slot<N && used_slot(slot)) slot=slot+1;
            if (slot>=N) \$fatal(1,"Cache capacity invariant");
            t=slot; grow_transactions(t+1);
            slot_store_word(${max(1, (d.maxOutstanding - 1).bitLength)}'(t),1'b1); owner[t]=p;
            operation[t]=${field('sampled_request[p]', req, 'operation')}<=5 ?
              integer'(${field('sampled_request[p]', req, 'operation')}) : -1;
''');
    for (final entry in {
      'address': 'address',
      'token': 'token',
      'data': 'data',
      'mask': 'writeMask',
      'metadata': 'lineMetadata',
      'context_bits': 'requestContext',
    }.entries) {
      b.writeln('            ${entry.key}[t]='
          '${field('sampled_request[p]', req, entry.value)};');
    }
    b.writeln('''
            if (cycle>64'h7fffffffffffffff-${d.operationLatency})
              \$fatal(1,"Cache eligibility overflow");
            eligible[t]=cycle+${d.operationLatency};
            status[t]=-1; cause[t]=-1; pending[t]=0; victim[t]=0;
            before_present[t]=0; before_meta_present[t]=0;
            queue[count]=t; count=count+1;
          end
        end
        begun=0;
        for (integer i=0;i<count;i=i+1) begin
          t=queue[i]; s=address[t]%S;
          if (status[t]<0 && blocked_stored_word(${max(1, (d.setCount - 1).bitLength)}'(s))!=cycle) begin
            if (victim[t] || eligible[t]>cycle || begun==${d.operationsPerCycle})
              blocked_store_word(${max(1, (d.setCount - 1).bitLength)}'(s),cycle);
            else begin
              begin_operation(t); begun=begun+1;
              if (status[t]<0) begin
                blocked_store_word(${max(1, (d.setCount - 1).bitLength)}'(s),cycle);
              end
            end
          end
        end
      end
      refresh_outputs();
    end
  endtask
  always @(clk) begin
    if (old_clock === 1'b0 && clk === 1'b1) clock_edge();
    else if ((old_clock === 1'b0 || old_clock === 1'b1) &&
        \$isunknown(clk)) \$fatal(1,"Unknown cache clock");
    else if (\$isunknown(old_clock) && clk === 1'b1)
      \$fatal(1,"Unknown previous cache clock");
    old_clock=clk;
  end
''');
    _execution(b);
    b.writeln('endmodule');
    return b.toString();
  }

  void _execution(StringBuffer b) {
    final identity =
        description.identity.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
    b.writeln('''
  function automatic string canonical_address(input [AW-1:0] a);
    string text;
    integer start;
    begin
      text=\$sformatf("%h",a); start=0;
      while (start<text.len()-1 && text[start]==48) start=start+1;
      canonical_address=text.substr(start,text.len()-1);
    end
  endfunction
  task automatic save_execution(input string path);
    integer fd, t, index, sorted[];
    logic [AW-1:0] a;
    begin
      if (\$isunknown(clk)) \$fatal(1,"Unknown cache save phase");
      fd=\$fopen(path,"w");
      if (!fd) \$fatal(1,"Cannot open cache execution output");
      \$fwrite(fd,"RHCL_CACHE_EXEC_V2 $identity %b %0d\\n",clk,cycle);
      for (integer i=0;i<S;i=i+1) \$fwrite(fd,"%0d ",read_next_way(i));
      \$fwrite(fd,"\\n");
      for (integer i=0;i<S*W;i=i+1) begin
        \$fwrite(fd,"%0d",is_resident(i));
        if (is_resident(i)) \$fwrite(fd," %s %b %b",
          canonical_address(read_line_address(i)),read_line_data(i),read_line_metadata(i));
        \$fwrite(fd,"\\n");
      end
      \$fwrite(fd,"%0d\\n",count);
      for (integer i=0;i<count;i=i+1) begin
        t=queue[i];
        \$fwrite(fd,"%0d %0d %s %b %b %b %b %b %0d\\n",
          owner[t],operation[t],canonical_address(address[t]),token[t],
          data[t],mask[t],metadata[t],context_bits[t],eligible[t]);
        \$fwrite(fd,"%0d",victim[t]);
        if (victim[t]) \$fwrite(fd," %s %b %b",
          canonical_address(victim_address[t]),victim_data[t],victim_metadata[t]);
        \$fwrite(fd," %0d %0d",cause[t],pending[t]);
        if (pending[t]) begin
          \$fwrite(fd," %0d %0d ",pending_way[t],hit[t]);
          if (before_present[t]) \$fwrite(fd,"%b ",before_data[t]);
          else \$fwrite(fd,"- ");
          if (before_meta_present[t]) \$fwrite(fd,"%b",before_metadata[t]);
          else \$fwrite(fd,"-");
        end
        \$fwrite(fd," %0d ",status[t]);
        if (status[t]>=0) \$fwrite(fd,"%b %b\\n",response_data[t],response_metadata[t]);
        else \$fwrite(fd,"- -\\n");
      end
      for (integer p=0;p<P;p=p+1) begin
        \$fwrite(fd,"%0d",offer_count[p]);
        for (integer i=0;i<offer_count[p];i=i+1) begin
          index=-1;
          for (integer j=0;j<count;j=j+1)
            if (queue[j]==offer_at(p,i)) index=j;
          \$fwrite(fd," %0d",index);
        end
        \$fwrite(fd,"\\n");
      end
      sorted=new[backing.size()];
      for (integer i=0;i<backing.size();i=i+1) sorted[i]=i;
      for (integer i=1;i<backing.size();i=i+1) begin
        index=sorted[i]; a=AW'(backing[index]); t=i;
        while (t>0 && AW'(backing[sorted[t-1]])>a) begin
          sorted[t]=sorted[t-1]; t=t-1;
        end
        sorted[t]=index;
      end
      \$fwrite(fd,"%0d\\n",backing.size());
      for (integer i=0;i<backing.size();i=i+1) begin
        index=sorted[i];
        \$fwrite(fd,"%s %b %b\\n",canonical_address(AW'(backing[index])),
          DW'(backing[index] >> AW),MW'(backing[index] >> (AW+DW)));
      end
      \$fclose(fd);
    end
  endtask

  function automatic string read_token(input integer fd);
    string text;
    integer result;
    begin
      result=\$fscanf(fd,"%s",text);
      if (result!=1) \$fatal(1,"Truncated cache execution image");
      read_token=text;
    end
  endfunction
  function automatic longint parse_integer(input string text,
      input longint low, high);
    longint value, digit;
    integer start;
    logic negative;
    begin
      negative=text.len()>0 && text[0]==45;
      start=negative ? 1 : 0; value=0;
      if (text.len()==start) \$fatal(1,"Invalid cache integer");
      if ((negative && low>=0) ||
          (text[start]==48 && (negative || text.len()>start+1)))
        \$fatal(1,"Invalid cache integer");
      for (integer i=start;i<text.len();i=i+1) begin
        digit=text[i]-48;
        if (digit<0 || digit>9 || value>(64'h7fffffffffffffff-digit)/10)
          \$fatal(1,"Invalid cache integer");
        value=value*10+digit;
      end
      if (negative) value=-value;
      if (value<low || value>high) \$fatal(1,"Cache integer out of range");
      parse_integer=value;
    end
  endfunction
  function automatic [MAXW-1:0] parse_bits(input string text,
      input integer width, input logic stored);
    logic [MAXW-1:0] value;
    integer c;
    begin
      if (text.len()!=width) \$fatal(1,"Invalid cache binary width");
      value='0;
      for (integer i=0;i<width;i=i+1) begin
        c=text[width-i-1];
        case (c)
          48: value[i]=0;
          49: value[i]=1;
          88,120: value[i]=1'bx;
          90,122: begin
            if (stored) \$fatal(1,"Z in stored cache value");
            value[i]=1'bz;
          end
          default: \$fatal(1,"Invalid cache binary digit");
        endcase
      end
      parse_bits=value;
    end
  endfunction
  function automatic [AW-1:0] parse_address(input string text);
    logic [AW+3:0] value;
    integer digit, c;
    begin
      if (text.len()<1 || text.len()>(AW+3)/4 ||
          (text.len()>1 && text[0]==48)) \$fatal(1,"Invalid cache address");
      value='0;
      for (integer i=0;i<text.len();i=i+1) begin
        c=text[i];
        if (c>=48 && c<=57) digit=c-48;
        else if (c>=97 && c<=102) digit=c-87;
        else \$fatal(1,"Invalid cache address digit");
        value=(value<<4)|digit;
      end
      if (|value[AW+3:AW]) \$fatal(1,"Cache address overflow");
      parse_address=value[AW-1:0];
    end
  endfunction

  // Detached staging arrays ensure that even late parse errors cannot partially
  // replace a running execution.
  longint loaded_cycle, loaded_eligible[];
  longint loaded_next[], loaded_way[];
  integer loaded_count, loaded_owner[],
    loaded_operation[], loaded_status[], loaded_cause[],
    loaded_offer_count[0:P-1], loaded_offers[];
  logic loaded_resident[], loaded_victim[],
    loaded_pending[], loaded_hit[], loaded_before[],
    loaded_before_meta[], loaded_response[], loaded_response_meta[],
    loaded_offered[];
  logic [AW-1:0] loaded_line_address[], loaded_address[], loaded_victim_address[];
  logic [DW-1:0] loaded_line_data[], loaded_data[],
    loaded_before_data[], loaded_response_data[], loaded_victim_data[];
  logic [MW-1:0] loaded_line_metadata[], loaded_metadata[],
    loaded_before_metadata[], loaded_response_metadata[], loaded_victim_metadata[];
  logic [TW-1:0] loaded_token[];
  logic [KW-1:0] loaded_mask[];
  logic [CW-1:0] loaded_context[];
  logic [BW-1:0] loaded_backing[];
  task automatic load_execution(input string path);
    integer fd, result, phase, row, s, index, backing_count;
    string text, extra;
    logic [AW-1:0] a;
    logic [DW-1:0] v;
    logic [MW-1:0] m;
    begin
      loaded_next=new[S]; loaded_resident=new[S*W];
      loaded_line_address=new[S*W]; loaded_line_data=new[S*W];
      loaded_line_metadata=new[S*W];
      if (\$isunknown(clk)) \$fatal(1,"Unknown cache load phase");
      fd=\$fopen(path,"r");
      if (!fd) \$fatal(1,"Cannot open cache execution input");
      text=read_token(fd);
      if (text!="RHCL_CACHE_EXEC_V2") \$fatal(1,"Invalid cache image version");
      text=read_token(fd);
      if (text!="$identity") \$fatal(1,"Incompatible cache image identity");
      text=read_token(fd);
      if (text!="0" && text!="1") \$fatal(1,"Invalid cache clock phase");
      phase=parse_integer(text,0,1);
      if (phase!=clk) \$fatal(1,"Mismatched cache clock phase");
      loaded_cycle=parse_integer(read_token(fd),0,64'h7fffffffffffffff);
      for (integer i=0;i<S;i=i+1)
        loaded_next[i]=parse_integer(read_token(fd),0,W-1);
      for (integer i=0;i<S*W;i=i+1) begin
        loaded_resident[i]=parse_integer(read_token(fd),0,1);
        if (loaded_resident[i]) begin
          loaded_line_address[i]=parse_address(read_token(fd));
          loaded_line_data[i]=parse_bits(read_token(fd),DW,1);
          loaded_line_metadata[i]=parse_bits(read_token(fd),MW,1);
          if (loaded_line_address[i]%S!=i/W)
            \$fatal(1,"Invalid resident cache set");
          for (integer j=(i/W)*W;j<i;j=j+1)
            if (loaded_resident[j] && loaded_line_address[j]==loaded_line_address[i])
              \$fatal(1,"Duplicate resident cache address");
        end
      end
      loaded_count=parse_integer(read_token(fd),0,N);
${[
      'eligible',
      'owner',
      'operation',
      'status',
      'cause',
      'way',
      'victim',
      'pending',
      'hit',
      'before',
      'before_meta',
      'response',
      'response_meta',
      'offered',
      'address',
      'victim_address',
      'data',
      'before_data',
      'response_data',
      'victim_data',
      'metadata',
      'before_metadata',
      'response_metadata',
      'victim_metadata',
      'token',
      'mask',
      'context',
    ].map((name) => '      loaded_$name=new[loaded_count];').join('\n')}
      loaded_offers=new[P*loaded_count];
      for (integer t=0;t<loaded_count;t=t+1) begin
        loaded_owner[t]=parse_integer(read_token(fd),0,P-1);
        loaded_operation[t]=parse_integer(read_token(fd),-1,5);
        loaded_address[t]=parse_address(read_token(fd));
        loaded_token[t]=parse_bits(read_token(fd),TW,0);
        if (\$isunknown(loaded_token[t])) \$fatal(1,"Unknown cache image token");
        for (integer j=0;j<t;j=j+1)
          if (loaded_owner[j]==loaded_owner[t] && loaded_token[j]==loaded_token[t])
            \$fatal(1,"Duplicate cache image token");
        loaded_data[t]=parse_bits(read_token(fd),DW,0);
        loaded_mask[t]=parse_bits(read_token(fd),KW,0);
        loaded_metadata[t]=parse_bits(read_token(fd),MW,0);
        loaded_context[t]=parse_bits(read_token(fd),CW,0);
        loaded_eligible[t]=parse_integer(read_token(fd),0,64'h7fffffffffffffff);
        loaded_victim[t]=parse_integer(read_token(fd),0,1);
        if (loaded_victim[t]) begin
          loaded_victim_address[t]=parse_address(read_token(fd));
          loaded_victim_data[t]=parse_bits(read_token(fd),DW,1);
          loaded_victim_metadata[t]=parse_bits(read_token(fd),MW,1);
        end
        loaded_cause[t]=parse_integer(read_token(fd),-1,1);
        loaded_pending[t]=parse_integer(read_token(fd),0,1);
        loaded_before[t]=0; loaded_before_meta[t]=0;
        if (loaded_pending[t]) begin
          loaded_way[t]=parse_integer(read_token(fd),0,W-1);
          loaded_hit[t]=parse_integer(read_token(fd),0,1);
          text=read_token(fd); loaded_before[t]=text!="-";
          if (loaded_before[t]) loaded_before_data[t]=parse_bits(text,DW,0);
          text=read_token(fd); loaded_before_meta[t]=text!="-";
          if (loaded_before_meta[t]) loaded_before_metadata[t]=parse_bits(text,MW,0);
        end
        loaded_status[t]=parse_integer(read_token(fd),-1,3);
        text=read_token(fd); loaded_response[t]=text!="-";
        if (loaded_response[t]) loaded_response_data[t]=parse_bits(text,DW,0);
        text=read_token(fd); loaded_response_meta[t]=text!="-";
        if (loaded_response_meta[t]) loaded_response_metadata[t]=parse_bits(text,MW,0);
        if ((loaded_victim[t] && loaded_cause[t]<0) ||
            (!loaded_victim[t] && loaded_cause[t]>=0 && loaded_status[t]<0) ||
            (loaded_victim[t]!=loaded_pending[t]) ||
            ((loaded_status[t]>=0)!=loaded_response[t]) ||
            ((loaded_status[t]>=0)!=loaded_response_meta[t]) ||
            (loaded_status[t]>=0 && loaded_pending[t]))
          \$fatal(1,"Inconsistent cache transaction");
        if (loaded_pending[t]) begin
          if (loaded_operation[t]==-1 || loaded_operation[t]==0 ||
              ((loaded_operation[t]==2 || loaded_operation[t]==4 ||
                loaded_operation[t]==5 || loaded_hit[t]) &&
               (!loaded_before[t] || !loaded_before_meta[t])))
            \$fatal(1,"Invalid pending cache state");
        end
        if (loaded_victim[t]) begin
          s=loaded_address[t]%S; row=s*W+loaded_way[t];
          if (loaded_eligible[t]>loaded_cycle)
            \$fatal(1,"Premature cache eviction");
          for (integer j=0;j<t;j=j+1)
            if (loaded_status[j]<0 && loaded_address[j]%S==s)
              \$fatal(1,"Invalid cache set ordering");
          if (!loaded_resident[row] ||
              loaded_line_address[row]!=loaded_victim_address[t] ||
              loaded_line_data[row] !== loaded_victim_data[t] ||
              loaded_line_metadata[row] !== loaded_victim_metadata[t])
            \$fatal(1,"Invalid cache victim");
          if (loaded_cause[t]==1 &&
              (loaded_operation[t]!=3 || !loaded_hit[t] ||
               loaded_victim_address[t]!=loaded_address[t]))
            \$fatal(1,"Invalid invalidation victim");
          if (loaded_cause[t]==0 &&
              (loaded_hit[t] || loaded_victim_address[t]==loaded_address[t] ||
               (loaded_operation[t]!=1 && loaded_operation[t]!=4 &&
                loaded_operation[t]!=5)))
            \$fatal(1,"Invalid replacement victim");
        end
        loaded_offered[t]=0;
      end
      for (integer p=0;p<P;p=p+1) begin
        loaded_offer_count[p]=parse_integer(read_token(fd),0,loaded_count);
        for (integer i=0;i<loaded_offer_count[p];i=i+1) begin
          index=parse_integer(read_token(fd),0,loaded_count-1);
          if (loaded_offered[index] || loaded_owner[index]!=p ||
              !loaded_victim[index]) \$fatal(1,"Invalid cache eviction offer");
          loaded_offered[index]=1; loaded_offers[p*loaded_count+i]=index;
        end
      end
      for (integer t=0;t<loaded_count;t=t+1)
        if (loaded_victim[t]!=loaded_offered[t])
          \$fatal(1,"Missing cache eviction offer");
      backing_count=parse_integer(read_token(fd),0,32'h7fffffff);
      loaded_backing=new[backing_count];
      for (integer i=0;i<backing_count;i=i+1) begin
        a=parse_address(read_token(fd));
        v=parse_bits(read_token(fd),DW,1);
        m=parse_bits(read_token(fd),MW,1);
        for (integer j=0;j<i;j=j+1)
          if (AW'(loaded_backing[j])==a)
            \$fatal(1,"Duplicate cache backing address");
        loaded_backing[i]={m,v,a};
      end
      result=\$fscanf(fd,"%s",extra);
      if (result==1) \$fatal(1,"Trailing cache execution tokens");
      \$fclose(fd);
      cycle=loaded_cycle; count=loaded_count;
      clear_lines();
      clear_transactions(); blocked_clear_words('0);
      grow_transactions(count);
      for (integer i=0;i<S;i=i+1)
        if (loaded_next[i]!=0) write_next_way(i,loaded_next[i]);
      for (integer i=0;i<S*W;i=i+1) begin
        if (loaded_resident[i])
          store_line(i,loaded_line_address[i],loaded_line_data[i],loaded_line_metadata[i]);
      end
      for (integer t=0;t<count;t=t+1) begin
        slot_store_word(${max(1, (description.maxOutstanding - 1).bitLength)}'(t),1'b1);
        queue[t]=t;
        if (t<count) begin
          owner[t]=loaded_owner[t]; operation[t]=loaded_operation[t];
          address[t]=loaded_address[t]; token[t]=loaded_token[t];
          data[t]=loaded_data[t]; mask[t]=loaded_mask[t];
          metadata[t]=loaded_metadata[t]; context_bits[t]=loaded_context[t];
          eligible[t]=loaded_eligible[t]; victim[t]=loaded_victim[t];
          victim_address[t]=loaded_victim_address[t];
          victim_data[t]=loaded_victim_data[t]; victim_metadata[t]=loaded_victim_metadata[t];
          cause[t]=loaded_cause[t]; pending[t]=loaded_pending[t];
          pending_way[t]=loaded_way[t]; hit[t]=loaded_hit[t];
          before_present[t]=loaded_before[t]; before_meta_present[t]=loaded_before_meta[t];
          before_data[t]=loaded_before_data[t]; before_metadata[t]=loaded_before_metadata[t];
          status[t]=loaded_status[t]; response_data[t]=loaded_response_data[t];
          response_metadata[t]=loaded_response_metadata[t];
        end
      end
      for (integer p=0;p<P;p=p+1) begin
        offer_count[p]=loaded_offer_count[p];
        for (integer i=0;i<offer_count[p];i=i+1)
          store_offer(p,i,loaded_offers[p*loaded_count+i]);
      end
      backing=loaded_backing;
      old_clock=clk;
      refresh_outputs();
    end
  endtask
''');
  }
}

String _bits(LogicValue value) => value.toString(includeWidth: false);
