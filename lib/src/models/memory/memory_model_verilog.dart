// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_model_verilog.dart
// Behavioral Verilog for finite addressed memory models.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
// ROHD's sanitizer also rejects SystemVerilog keywords.
// ignore: implementation_imports
import 'package:rohd/src/utilities/sanitizer.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';
import 'package:rohd_hcl/src/memory/behavioral/memory_value_codec.dart';
import 'package:rohd_hcl/src/memory/behavioral/sparse_memory_verilog_storage.dart';
import 'package:rohd_hcl/src/memory/storage/register_file.dart';
import 'package:rohd_hcl/src/models/memory/memory_model.dart';
import 'package:rohd_hcl/src/models/memory/memory_model_systemc.dart';
import 'package:rohd_hcl/src/models/sparse_memory_storage.dart';

/// Standalone simulation-only Verilog for finite addressed memory models.
///
/// Inputs must settle before a clock edge. ROHD-specific same-timestamp races
/// and derived-clock scheduling are not reproduced by this native backend.
///
/// Hash-backed words and simultaneous symbolic batches avoid configured-depth
/// allocation or traversal, including uncertain-address writes.
class MemoryModelVerilog implements ComponentModelVerilog {
  /// Frozen port geometry and memory behavior.
  final MemoryModelDescription description;

  /// Wraps a finite register-file or synchronous-memory description.
  const MemoryModelVerilog(this.description);

  String _symbolicStorage(MemoryModelDescription d, int count,
      {required bool sparseReads}) {
    final a = d.addrWidth;
    final w = d.dataWidth;
    final rf = d.registerFile;
    String merge(int port, String incoming, String old,
        {bool uncertain = false}) {
      if (!d.writeMasked[port] || (rf == null && uncertain)) {
        return incoming;
      }
      return 'apply_mask($incoming,$old,wr_mask_$port,'
          '${d.writeMaskWidths[port]})';
    }

    final source = StringBuffer('''
  logic [${a - 1}:0] symbolic_address[];
  logic [${w - 1}:0] symbolic_zero[],symbolic_one[],symbolic_x[],symbolic_z[];
  integer symbolic_batch[];
  integer symbolic_count=0,symbolic_capacity=0,next_batch=0;
  function automatic [${w - 1}:0] transform_word(
      input logic [${w - 1}:0] old, input integer index);
    logic [${w - 1}:0] z,o,x,h;
    begin
      z=symbolic_zero[index]; o=symbolic_one[index];
      x=symbolic_x[index]; h=symbolic_z[index];
      for(integer b=0;b<$w;b=b+1)
        transform_word[b]=old[b] === 1'b0 ? z[b] :
            old[b] === 1'b1 ? o[b] : old[b] === 1'bz ? h[b] : x[b];
    end
  endfunction
  function automatic [${w - 1}:0] implicit_word(
      input logic [${a - 1}:0] address);
    logic [${w - 1}:0] previous_word;
    begin
      implicit_word=raw_default_word;
      previous_word=implicit_word;
      for(integer i=0;i<symbolic_count;i=i+1) begin
        if(i==0 || symbolic_batch[i]!=symbolic_batch[i-1])
          previous_word=implicit_word;
        if((address == symbolic_address[i]) !== 1'b0)
          implicit_word=transform_word(previous_word,i);
      end
    end
  endfunction
  function automatic [${w - 1}:0] stored_word(
      input logic [${a - 1}:0] address);
    integer position;
    begin
      position=raw_find_stored_word(address);
      stored_word=position>=0 ? raw_stored_value(position) : implicit_word(address);
    end
  endfunction
  task automatic store_word(input logic [${a - 1}:0] address,
      input logic [${w - 1}:0] value);
    raw_store_word(address,value);
  endtask
  task automatic clear_words(input logic [${w - 1}:0] value);
    begin
      raw_clear_words(value);
      symbolic_address.delete(); symbolic_zero.delete(); symbolic_one.delete();
      symbolic_x.delete(); symbolic_z.delete(); symbolic_batch.delete();
      symbolic_count=0; symbolic_capacity=0; next_batch=0;
    end
  endtask
  task automatic append_transform(input logic [${a - 1}:0] address,
      input logic [${w - 1}:0] z,o,x,h);
    integer capacity;
    begin
      if(symbolic_count==symbolic_capacity) begin
        capacity=symbolic_capacity==0 ? 8 : symbolic_capacity*2;
        symbolic_address=new[capacity](symbolic_address);
        symbolic_zero=new[capacity](symbolic_zero);
        symbolic_one=new[capacity](symbolic_one);
        symbolic_x=new[capacity](symbolic_x);
        symbolic_z=new[capacity](symbolic_z);
        symbolic_batch=new[capacity](symbolic_batch);
        symbolic_capacity=capacity;
      end
      symbolic_address[symbolic_count]=address;
      symbolic_zero[symbolic_count]=z; symbolic_one[symbolic_count]=o;
      symbolic_x[symbolic_count]=x; symbolic_z[symbolic_count]=h;
      symbolic_batch[symbolic_count]=next_batch;
      symbolic_count=symbolic_count+1;
    end
  endtask
''');
    if (sparseReads) {
      source.writeln('''
  function automatic [63:0] compatible_count(
      input logic [${a - 1}:0] pattern);
    logic [$a:0] bound;
    logic selected,zero_allowed,one_allowed;
    logic [63:0] equal_prefix;
    begin
      bound=${a + 1}'d$count; compatible_count=0; equal_prefix=1;
      for(integer b=$a;b>=0;b=b-1) begin
        selected=b==$a ? 1'b0 : pattern[b];
        zero_allowed=selected !== 1'b1; one_allowed=selected !== 1'b0;
        if(zero_allowed && one_allowed) compatible_count=compatible_count*2;
        if(bound[b] && zero_allowed)
          compatible_count=compatible_count+equal_prefix;
        if(bound[b] ? !one_allowed : !zero_allowed) equal_prefix=0;
      end
    end
  endfunction
  function automatic [${w - 1}:0] read_unknown(
      input logic [${a - 1}:0] address);
    logic [${a - 1}:0] stack[],cube,rule_pattern,candidate;
    integer size,capacity,split,selected_bit,allocated;
    logic overlaps;
    logic [63:0] compatible;
    begin
      read_unknown='0;
      for(integer p=0;p<raw_stored_count;p=p+1)
        if((address == raw_stored_address(p)) !== 1'b0)
          read_unknown=1'bx ? raw_stored_value(p) : read_unknown;
      capacity=8; stack=new[capacity]; stack[0]=address; size=1;
      while(size>0) begin
        size=size-1; cube=stack[size];
        compatible=compatible_count(cube);
        allocated=0;
        for(integer p=0;p<raw_stored_count;p=p+1)
          if((cube == raw_stored_address(p)) !== 1'b0) allocated=allocated+1;
        if(compatible>allocated) begin
          split=-1;
          for(integer i=0;i<symbolic_count && split<0;i=i+1) begin
            rule_pattern=symbolic_address[i]; overlaps=1; selected_bit=-1;
            for(integer b=0;b<$a;b=b+1) begin
              if(!\$isunknown(cube[b]) && !\$isunknown(rule_pattern[b]) &&
                  cube[b] !== rule_pattern[b]) overlaps=0;
              if(\$isunknown(cube[b]) && !\$isunknown(rule_pattern[b]))
                selected_bit=b;
            end
            if(overlaps && selected_bit>=0) split=selected_bit;
          end
          if(split>=0) begin
            if(size+2>capacity) begin
              capacity=capacity*2; stack=new[capacity](stack);
            end
            cube[split]=1'b0; stack[size]=cube;
            cube[split]=1'b1; stack[size+1]=cube; size=size+2;
          end else begin
            for(integer b=0;b<$a;b=b+1) candidate[b]=cube[b] === 1'b1;
            read_unknown=1'bx ? implicit_word(candidate) : read_unknown;
          end
        end
      end
    end
  endfunction
''');
    }
    source.writeln('''
  task automatic apply_symbolic_writes;
    logic [${a - 1}:0] address;
    logic [${w - 1}:0] old,result,incoming;
    logic selected,touched;
    begin
''');
    for (var port = 0; port < d.writeMasked.length; port++) {
      source.writeln('''
      if(wr_en_$port !== 1'b0 && !\$isunknown(wr_addr_$port) &&
          {1'b0,wr_addr_$port}<${a + 1}'d$count &&
          raw_find_stored_word(wr_addr_$port)<0)
        raw_store_word(wr_addr_$port,stored_word(wr_addr_$port));
''');
    }
    source.writeln('''
      for(integer p=0;p<raw_stored_count;p=p+1) begin
        address=raw_stored_address(p); old=raw_stored_value(p);
        result=old; touched=0;
''');
    for (var port = 0; port < d.writeMasked.length; port++) {
      final selection = rf == null
          ? "(\$isunknown(wr_addr_$port) ? 1'bx : (wr_addr_$port == address))"
          : '(wr_addr_$port == address)';
      source.writeln('''
        selected=wr_en_$port & $selection;
        if(selected !== 1'b0) begin
          incoming=selected === 1'b1 ? write_data_$port : 'x;
          result=${merge(port, 'incoming', 'old')};
          ${rf == null ? "if(selected !== 1'b1) result='x;" : ''}
          touched=1;
        end
''');
    }
    source.writeln('''
        if(touched) raw_store_word(address,result);
      end
''');
    for (var port = 0; port < d.writeMasked.length; port++) {
      final pattern = rf == null
          ? "\$isunknown(wr_addr_$port) ? 'x : wr_addr_$port"
          : 'wr_addr_$port';
      source.writeln('''
      if(wr_en_$port !== 1'b0) begin
        if(wr_en_$port === 1'b1 && !\$isunknown(wr_addr_$port)) begin
          append_transform($pattern,
              ${merge(port, 'write_data_$port', "'0")},
              ${merge(port, 'write_data_$port', "'1")},
              ${merge(port, 'write_data_$port', "'x")},
              ${merge(port, 'write_data_$port', "'z")});
        end else begin
          append_transform($pattern,
              ${merge(port, "'x", "'0", uncertain: true)},
              ${merge(port, "'x", "'1", uncertain: true)},
              ${merge(port, "'x", "'x", uncertain: true)},
              ${merge(port, "'x", "'z", uncertain: true)});
        end
      end
''');
    }
    source.writeln('      next_batch=next_batch+1;\n    end\n  endtask');
    return source.toString();
  }

  @override
  String generateModelSystemVerilog({required String moduleName}) {
    if (!Sanitizer.isSanitary(moduleName)) {
      throw ArgumentError.value(
          moduleName, 'moduleName', 'Invalid identifier.');
    }
    final d = description;
    final rf = d.registerFile;
    final pessimistic =
        rf?.fourStatePolicy == RegisterFileFourStatePolicy.pessimistic;
    final sparseReads = rf != null && !pessimistic && !rf.caseRead;
    final entryCount = rf?.entryCount ?? d.synchronousEntryCount;
    if (entryCount == null) {
      throw UnsupportedError(
          'Behavioral Verilog requires a finite memory configuration.');
    }
    final count = BigInt.from(entryCount) < (BigInt.one << d.addrWidth)
        ? entryCount
        : (BigInt.one << d.addrWidth).toInt();
    final masked = d.writeMasked.contains(true);
    final maskWidth = d.writeMaskWidths.fold<int>(1, (a, b) => a > b ? a : b);
    String literal(LogicValue value) =>
        "${value.width}'b${MemoryValueCodec.binary(value)}";
    String storedBits(String expression) =>
        pessimistic ? "($expression ^ '0)" : expression;
    String inRange(String address) =>
        "({1'b0,$address} < ${d.addrWidth + 1}'d$count)";
    String mask(int index) => d.writeMasked[index] ? 'wr_mask_$index' : "'1";
    String writeValue(int index, String old) => d.writeMasked[index]
        ? 'apply_mask(write_data_$index,$old,wr_mask_$index,'
            '${d.writeMaskWidths[index]})'
        : 'write_data_$index';

    final source = StringBuffer('module $moduleName (\n')
      ..writeln([
        for (final (ports, direction) in [
          (d.inputPorts, 'input'),
          (d.outputPorts, 'output')
        ])
          for (final port in ports.entries)
            '  $direction logic [${port.value - 1}:0] ${port.key}'
      ].join(',\n'))
      ..writeln(');')
      ..writeln(sparseMemoryVerilogStorage(
          addrWidth: d.addrWidth,
          dataWidth: d.dataWidth,
          prefix: 'raw_',
          initialValue: "'${pessimistic ? 'x' : 'z'}"))
      ..writeln("  logic old_clk=1'bx;")
      ..writeln("  logic storage_changed=1'b0;");
    if (masked) {
      final selectedByte = rf?.bitwiseWriteMask ?? false
          ? '(value[b] & bytes[b/(${d.dataWidth}/segments)]) | '
              '(previous[b] & ~bytes[b/(${d.dataWidth}/segments)])'
          : pessimistic
              ? "bytes[b/(${d.dataWidth}/segments)] === 1'b1 ? value[b] : "
                  "bytes[b/(${d.dataWidth}/segments)] === 1'b0 ? previous[b] : 1'bx"
              : 'bytes[b/(${d.dataWidth}/segments)] ? value[b] : previous[b]';
      source
        ..writeln('  logic [${d.dataWidth - 1}:0] old_words '
            '[0:${d.writeMasked.length - 1}];')
        ..writeln('''
  function automatic [${d.dataWidth - 1}:0] apply_mask(
      input logic [${d.dataWidth - 1}:0] value, previous,
      input logic [${maskWidth - 1}:0] bytes, input integer segments);
    for(integer b=0;b<${d.dataWidth};b=b+1)
      apply_mask[b]=$selectedByte;
  endfunction
''');
    }
    for (final (name, constraints) in [
      ('write', d.writeEnums),
      ('read', d.readEnums)
    ]) {
      for (final (index, fields) in constraints.indexed) {
        source.writeln('''
  function automatic [${d.dataWidth - 1}:0] normalize_${name}_$index(
      input logic [${d.dataWidth - 1}:0] value);
    normalize_${name}_$index=value;
''');
        for (final field in fields) {
          final slice = 'value[${field.offset} +: ${field.width}]';
          final legal = field.encodings
              .map((value) => "$slice === ${field.width}'d$value")
              .join(' || ');
          source.writeln("    if($slice !== ${field.width}'bz && !($legal))\n"
              '      normalize_${name}_$index '
              "[${field.offset} +: ${field.width}]='x;");
        }
        source.writeln('  endfunction');
      }
    }
    for (var index = 0; index < d.writeMasked.length; index++) {
      source.writeln('  wire [${d.dataWidth - 1}:0] write_data_$index= '
          "${storedBits('normalize_write_$index(wr_data_$index)')};");
    }
    source.writeln(_symbolicStorage(d, count, sparseReads: sparseReads));
    if (rf == null) {
      for (var index = 0; index < d.readMasked.length; index++) {
        source.writeln('''
  logic [${d.dataWidth - 1}:0] data_pipe_$index [0:${d.readLatency - 1}];
  // Packed validity avoids stale continuous-assignment updates in Icarus 11.
  logic [${d.readLatency - 1}:0] valid_pipe_$index;
  logic [${d.dataWidth - 1}:0] requested_$index;
  assign rd_data_$index=normalize_read_$index(data_pipe_$index[${d.readLatency - 1}]);
  assign rd_valid_$index=valid_pipe_$index[${d.readLatency - 1}];
''');
      }
      source.writeln('''
  function automatic [${d.dataWidth - 1}:0] read_word(
      input logic en, input logic [${d.addrWidth - 1}:0] address);
    if(en === 1'b0) read_word='0;
    else if(en !== 1'b1 || \$isunknown(address)) read_word='x;
    else if(!${inRange('address')}) read_word='0;
    else read_word=stored_word(address);
  endfunction
''');
    }
    source.writeln('''
  task automatic apply_write(input logic [${d.addrWidth - 1}:0] index,
      input logic selected,
      input logic [${d.dataWidth - 1}:0] incoming,
      input logic [${maskWidth - 1}:0] bytes, input bit masked,
      input integer segments,
      input logic [${d.dataWidth - 1}:0] previous);
    logic [${d.dataWidth - 1}:0] value;
    begin
      if(selected !== 1'b0) begin
        value=selected === 1'b1 ? incoming : 'x;
        ${masked ? '''
        if(masked${rf == null ? " && selected === 1'b1" : ''})
          value=apply_mask(value,previous,bytes,segments);
''' : ''}
        store_word(index,value);
      end
    end
  endtask
  initial begin
    old_clk=clk;
''');
    final initialValues = rf?.initialValues;
    if (initialValues != null) {
      final common = initialValues.first;
      source.writeln('    clear_words(${storedBits(literal(common))});');
      if (rf!.uniformInitialValue == null) {
        for (var index = 0; index < count; index++) {
          if (initialValues[index] != common) {
            final value = storedBits(literal(initialValues[index]));
            source.writeln("    store_word(${d.addrWidth}'d$index,$value);");
          }
        }
      }
    }
    if (rf == null) {
      for (var index = 0; index < d.readMasked.length; index++) {
        source.writeln('''
    for(integer stage=0;stage<${d.readLatency};stage=stage+1) begin
      data_pipe_$index[stage]='z; valid_pipe_$index[stage]=1'bz;
    end
''');
      }
    }
    source.writeln('  end\n  always @(clk) begin');
    if (rf == null) {
      source.writeln(r'''
    if($isunknown(old_clk) || $isunknown(clk)) begin
      clear_words('x);
''');
      for (var index = 0; index < d.readMasked.length; index++) {
        source.writeln('''
      for(integer stage=0;stage<${d.readLatency};stage=stage+1) begin
        data_pipe_$index[stage]='x; valid_pipe_$index[stage]=1'bx;
      end
''');
      }
      source.writeln('    end else');
    }
    source.writeln("    if(old_clk === 1'b0 && clk === 1'b1) begin\n"
        "      if(reset !== 1'b0) begin");
    if (rf == null) {
      if (d.resetPolicy == MemoryModelResetPolicy.clear) {
        source.writeln("        clear_words(reset === 1'b1 ? '0 : 'x);");
      } else {
        source.writeln("        if(reset !== 1'b1)\n"
            "          clear_words('x);");
      }
      for (var index = 0; index < d.readMasked.length; index++) {
        source.writeln('''
        for(integer stage=0;stage<${d.readLatency};stage=stage+1) begin
          data_pipe_$index[stage]=reset === 1'b1 ? '0 : 'x;
          valid_pipe_$index[stage]=reset === 1'b1 ? 1'b0 : 1'bx;
        end
''');
      }
    } else {
      if (d.resetPolicy == MemoryModelResetPolicy.clear) {
        final common = rf.resetValues.first;
        final resetWord =
            d.uniformDynamicReset ? 'resetValue' : literal(common);
        source.writeln("        clear_words(reset === 1'b1 ? "
            "${storedBits(resetWord)} : 'x);");
        for (var index = 0;
            index <
                (d.uniformDynamicReset ||
                        rf.uniformResetValue != null &&
                            !d.dynamicResetValues.contains(true)
                    ? 0
                    : count);
            index++) {
          final dynamic =
              d.dynamicResetValues.isNotEmpty && d.dynamicResetValues[index];
          if (dynamic || rf.resetValues[index] != common) {
            final value =
                dynamic ? 'resetValue_$index' : literal(rf.resetValues[index]);
            source.writeln("        store_word(${d.addrWidth}'d$index, "
                "reset === 1'b1 ? ${storedBits(value)} : 'x);");
          }
        }
      } else {
        source.writeln("        if(reset !== 1'b1)\n"
            "          clear_words('x);");
      }
    }
    source.writeln('      end else begin');
    if (masked) {
      for (var index = 0; index < d.writeMasked.length; index++) {
        source.writeln('        old_words[$index]= '
            "\$isunknown(wr_addr_$index) ? 'x : "
            'stored_word(wr_addr_$index);');
      }
    }
    void sampleReads() {
      for (var index = 0; index < d.readMasked.length; index++) {
        source.writeln('        requested_$index= '
            'read_word(rd_en_$index,rd_addr_$index);');
      }
    }

    if (rf == null && d.readBeforeWrites) {
      sampleReads();
    }
    final symbolic = d.invalidWritePolicy ==
            MemoryStorageInvalidWritePolicy.setAffectedBitsToX &&
        d.writeMasked.isNotEmpty;
    if (symbolic) {
      final uncertain = [
        for (var index = 0; index < d.writeMasked.length; index++)
          "(wr_en_$index !== 1'b0 && \$isunknown(wr_addr_$index))"
      ].join(' || ');
      source.writeln('        if($uncertain) apply_symbolic_writes();\n'
          '        else begin');
    }
    for (var index = 0; index < d.writeMasked.length; index++) {
      final write = '''
        if(wr_en_$index !== 1'b0) begin
          if(!\$isunknown(wr_addr_$index) && ${inRange('wr_addr_$index')})
            apply_write(wr_addr_$index,wr_en_$index,
                write_data_$index,${mask(index)},${d.writeMasked[index] ? 1 : 0},${d.writeMaskWidths[index]},
                ${masked ? 'old_words[$index]' : "'x"});
        end
''';
      if (d.invalidWritePolicy ==
          MemoryStorageInvalidWritePolicy.setAffectedBitsToX) {
        source.write(write);
      } else {
        final maskActive =
            d.writeMasked[index] ? "wr_mask_$index !== '0" : "1'b1";
        final unknownMask =
            d.writeMasked[index] ? '\$isunknown(wr_mask_$index)' : "1'b0";
        final invalid = '\$isunknown(wr_en_$index) || '
            '\$isunknown(wr_addr_$index) || $unknownMask';
        source.writeln('''
        if(wr_en_$index !== 1'b0 && $maskActive) begin
          if($invalid) begin
            ${d.invalidWritePolicy == MemoryStorageInvalidWritePolicy.clearAll ? "clear_words('x);" : ''}
            ${d.invalidWritePolicy == MemoryStorageInvalidWritePolicy.clearAll && rf != null && masked ? "for(integer port=0;port<${d.writeMasked.length};port=port+1) old_words[port]='x;" : ''}
          end else begin
            if(${inRange('wr_addr_$index')})
              apply_write(wr_addr_$index,wr_en_$index,
                  write_data_$index,${mask(index)},${d.writeMasked[index] ? 1 : 0},${d.writeMaskWidths[index]},
                  ${masked ? 'old_words[$index]' : "'x"});
          end
        end
''');
      }
    }
    if (symbolic) {
      source.writeln('        end');
    }
    if (rf == null) {
      if (!d.readBeforeWrites) {
        sampleReads();
      }
      for (var index = 0; index < d.readMasked.length; index++) {
        source.writeln('''
        for(integer stage=${d.readLatency - 1};stage>0;stage=stage-1) begin
          data_pipe_$index[stage]=data_pipe_$index[stage-1];
          valid_pipe_$index[stage]=valid_pipe_$index[stage-1];
        end
        data_pipe_$index[0]=requested_$index;
        valid_pipe_$index[0]=rd_en_$index;
''');
      }
    }
    source.writeln('      end\n    end\n    old_clk=clk;\n'
        '    storage_changed=~storage_changed;\n  end');
    if (rf != null) {
      for (var index = 0; index < d.readMasked.length; index++) {
        // Explicit notification avoids Icarus omitting function-owned memory
        // changes from @* sensitivity, without watching every dense array word.
        source.writeln('''
  logic [${d.dataWidth - 1}:0] stored_$index, result_$index;
  always @(storage_changed or ${[
          ...d.inputPorts.keys.where((name) => name != 'clk'),
          for (var write = 0; write < d.writeMasked.length; write++)
            'write_data_$write'
        ].join(' or ')}) begin
    stored_$index='0;
    if(!\$isunknown(rd_addr_$index)) begin
      if(${inRange('rd_addr_$index')}) stored_$index=stored_word(rd_addr_$index);
    end else begin
      ${rf.caseRead || pessimistic ? "stored_$index='${rf.caseRead ? '0' : 'x'};" : 'stored_$index=read_unknown(rd_addr_$index);'}
    end
    result_$index=stored_$index;
''');
        if (rf.readUnderWrite == RegisterFileReadUnderWrite.writeFirst) {
          for (var write = 0; write < d.writeMasked.length; write++) {
            final maskGuard = '& !\$isunknown(wr_mask_$write) ';
            final invalidWriteGuard = d.invalidWritePolicy ==
                    MemoryStorageInvalidWritePolicy.setAffectedBitsToX
                ? ''
                : ' & !\$isunknown(wr_en_$write) '
                    '& !\$isunknown(wr_addr_$write) '
                    '${d.writeMasked[write] ? maskGuard : ''}';
            source.writeln('    result_$index=(~reset$invalidWriteGuard & '
                'wr_en_$write & '
                '(wr_addr_$write == rd_addr_$index) & '
                "${inRange('rd_addr_$index')}) ? "
                '${writeValue(write, 'stored_$index')} : result_$index;');
          }
        }
        if (rf.caseRead) {
          source.writeln('    if(\$isunknown(rd_addr_$index)) '
              "result_$index='0;");
        }
        final invalidAddress =
            rf.caseRead ? '' : '|| \$isunknown(rd_addr_$index)';
        final readData = pessimistic
            ? "rd_en_$index === 1'b0 ? '0 : "
                "(rd_en_$index !== 1'b1 $invalidAddress) "
                "? 'x : result_$index"
            : "rd_en_$index ? result_$index : '0";
        source.writeln(
            '    rd_data_$index=normalize_read_$index($readData);\n  end');
      }
    }
    source.writeln('endmodule');
    return source.toString();
  }
}
