// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// csr_model_verilog.dart
// Standalone behavioral SystemVerilog for CSR software models.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
// The same identifier validation is used by ROHD and other HCL exporters.
// ignore: implementation_imports
import 'package:rohd/src/utilities/sanitizer.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Behavioral SystemVerilog export for CSR model descriptions.
extension CsrModelVerilog on CsrModelDescription {
  /// Emits a standalone simulation model, not synthesizable CSR RTL.
  String generateBehavioralSystemVerilog({required String moduleName}) {
    for (final name in [moduleName, ...inputPorts.keys, ...outputPorts.keys]) {
      if (!Sanitizer.isSanitary(name)) {
        throw ArgumentError.value(name, 'name', 'Invalid Verilog identifier.');
      }
    }

    final addresses = registers.keys.toList()..sort();
    final indices = {
      for (var i = 0; i < addresses.length; i++) addresses[i]: i,
    };
    String state(int index) => '__rhcl_csr_$index';
    String literal(BigInt value, int width) => "$width'd$value";
    String binary(LogicValue value) =>
        "${value.width}'b${MemoryValueCodec.binary(value)}";
    String port(String direction, MapEntry<String, int> entry) =>
        '$direction logic [${entry.value - 1}:0] ${entry.key}';
    final ports = [
      for (final entry in inputPorts.entries) port('input', entry),
      for (final entry in outputPorts.entries) port('output', entry),
    ];
    final out = StringBuffer()
      ..writeln('module $moduleName (\n  ${ports.join(',\n  ')}\n);')
      ..writeln("  logic __rhcl_old_clk = 1'bx;")
      ..writeln("  logic __rhcl_old_reset = 1'bx;")
      ..writeln("  logic __rhcl_reset_seen = 1'b0;");
    for (var i = 0; i < addresses.length; i++) {
      final config = registers[addresses[i]]!.config;
      out
        ..writeln('  logic [${config.width - 1}:0] ${state(i)};')
        ..writeln('  logic [${config.width - 1}:0] __rhcl_loaded_$i;');
    }

    for (var i = 0; i < addresses.length; i++) {
      final entry = registers[addresses[i]]!;
      final config = entry.config;
      final width = config.width;
      out
        ..writeln('  function automatic [$width-1:0] __rhcl_write_$i( '
            'input [$width-1:0] current, input [$width-1:0] data,'
            ' input integer offset, input integer count,'
            ' input logic backdoor);')
        ..writeln('    logic [$width-1:0] proposed, candidate, result;')
        ..writeln('    begin')
        ..writeln('      proposed=current; candidate=current; result=current;')
        ..writeln('      for(integer bit_index=0;bit_index<count; '
            'bit_index=bit_index+1)')
        ..writeln('        proposed[offset+bit_index]=data[bit_index];');
      if (config.access == CsrAccess.readOnly) {
        out.writeln('      if(!backdoor) proposed=current;');
      }
      if (config.fields.isEmpty) {
        out.writeln('      candidate=proposed;');
      } else {
        for (final field in config.fields) {
          final slice = '[${field.start} +: ${field.width}]';
          switch (field.access) {
            case CsrFieldAccess.readOnly:
            case CsrFieldAccess.writeOnly:
              break;
            case CsrFieldAccess.readWrite:
              out.writeln('      candidate$slice=proposed$slice;');
            case CsrFieldAccess.writeOnesClear:
              out.writeln('      candidate$slice=backdoor ?'
                  ' (current$slice | proposed$slice) :'
                  ' (current$slice & ~proposed$slice);');
            case CsrFieldAccess.readWriteLegal:
              final legal = field.legalValues
                  .map((value) => '(proposed$slice === '
                      '${binary(LogicValue.ofInt(value, field.width))})')
                  .join(' || ');
              final fallback = binary(entry.illegalValues[field]!);
              out.writeln('      candidate$slice=($legal) ?'
                  ' proposed$slice : $fallback;');
          }
        }
      }
      if (config.access == CsrAccess.readOnly) {
        out.writeln('      if(!backdoor) candidate=current;');
      }
      out
        ..writeln('      for(integer bit_index=0;bit_index<count; '
            'bit_index=bit_index+1)')
        ..writeln(
            '        result[offset+bit_index]=candidate[offset+bit_index];')
        ..writeln('      __rhcl_write_$i=result & result;')
        ..writeln('    end')
        ..writeln('  endfunction');
    }

    final resetChanged = asyncReset ? '(reset !== __rhcl_old_reset)' : "1'b0";
    out
      ..writeln('  always @(clk${asyncReset ? ' or reset' : ''}) begin'
          ' : __rhcl_tick')
      ..writeln('    logic clock_changed, reset_changed, invalid, edge_seen;')
      ..writeln('    logic [${addresses.length - 1}:0] touched;')
      ..writeln('    clock_changed=(clk !== __rhcl_old_clk);')
      ..writeln('    reset_changed=$resetChanged;')
      ..writeln('    invalid=(clock_changed &&'
          " ((^clk === 1'bx) || (^__rhcl_old_clk === 1'bx))) ||"
          ' (reset_changed &&'
          " ((^reset === 1'bx) || (^__rhcl_old_reset === 1'bx)));")
      ..writeln("    edge_seen=(clock_changed && __rhcl_old_clk === 1'b0"
          " && clk === 1'b1) ||"
          " (reset_changed && __rhcl_old_reset === 1'b0"
          " && reset === 1'b1);")
      ..writeln('    __rhcl_old_clk=clk; __rhcl_old_reset=reset;')
      ..writeln("    if(invalid || (edge_seen && (^reset === 1'bx))) begin");
    for (var i = 0; i < addresses.length; i++) {
      out.writeln("      ${state(i)}='x;");
    }
    out
      ..writeln("    end else if(edge_seen && reset === 1'b1) begin")
      ..writeln("      __rhcl_reset_seen=1'b1;");
    for (var i = 0; i < addresses.length; i++) {
      final config = registers[addresses[i]]!.config;
      out.writeln('      ${state(i)}='
          '${binary(LogicValue.ofInt(config.resetValue, config.width))};');
    }
    out
      ..writeln('    end else if(edge_seen) begin')
      ..writeln("      touched='0;");
    final writePort = frontWrite;
    if (writePort != null && writes.isNotEmpty) {
      out
        ..writeln("      if(frontWrite_en !== 1'b0) begin")
        ..writeln("        if(^frontWrite_addr === 1'bx) begin");
      for (final index in {
        for (final target in writes.values) indices[target.$1.address]!,
      }) {
        out.writeln("          ${state(index)}='x; touched[$index]=1'b1;");
      }
      out
        ..writeln('        end else begin')
        ..writeln('          case(frontWrite_addr)');
      for (final mapping in writes.entries) {
        final (entry, offset) = mapping.value;
        final index = indices[entry.address]!;
        final count = min(writePort.dataWidth, entry.config.width - offset);
        out
          ..writeln('            '
              '${literal(mapping.key, writePort.addressWidth)}: begin')
          ..writeln("              touched[$index]=1'b1;")
          ..writeln("              if(frontWrite_en === 1'b1)")
          ..writeln('                ${state(index)}=__rhcl_write_$index('
              "${state(index)}, frontWrite_data, $offset, $count, 1'b0);")
          ..writeln("              else ${state(index)}='x;")
          ..writeln('            end');
      }
      out
        ..writeln('          endcase')
        ..writeln('        end')
        ..writeln('      end');
    }
    for (final exposed in hardware.entries) {
      final port = exposed.value;
      if (!port.hasWrite) {
        continue;
      }
      final index = indices[exposed.key]!;
      final width = registers[exposed.key]!.config.width;
      out
        ..writeln("      if(!touched[$index] && ${port.writeEnable} !== 1'b0)")
        ..writeln("        if(${port.writeEnable} === 1'b1)")
        ..writeln('          ${state(index)}=__rhcl_write_$index('
            "${state(index)}, ${port.writeData}, 0, $width, 1'b1);")
        ..writeln("        else ${state(index)}='x;");
    }
    out
      ..writeln('    end')
      ..writeln('  end');

    final readPort = frontRead;
    if (readPort != null) {
      out
        ..writeln('  always @* begin')
        ..writeln("    frontRead_data='0;")
        ..writeln("    if(^frontRead_addr === 1'bx) frontRead_data='x;")
        ..writeln('    else case(frontRead_addr)');
      for (final mapping in reads.entries) {
        final (entry, offset) = mapping.value;
        final index = indices[entry.address]!;
        final count = min(readPort.dataWidth, entry.config.width - offset);
        out.writeln('      ${literal(mapping.key, readPort.addressWidth)}:'
            ' frontRead_data=${state(index)}[$offset +: $count] &'
            ' ${state(index)}[$offset +: $count];');
      }
      out
        ..writeln('    endcase')
        ..writeln('  end');
    }

    for (final exposed in hardware.entries) {
      final port = exposed.value;
      if (!port.hasRead) {
        continue;
      }
      final entry = registers[exposed.key]!;
      final index = indices[exposed.key]!;
      final commands = entry.config.fields
          .where((field) => field.access == CsrFieldAccess.writeOnly);
      out
        ..writeln('  always @* begin : __rhcl_output_$index')
        ..writeln('    ${port.read}=${state(index)};');
      if (writePort != null && entry.config.isFrontdoorWritable) {
        for (final field in commands) {
          final mappings = writes.entries.where((mapping) {
            final (target, offset) = mapping.value;
            final count = min(writePort.dataWidth, entry.config.width - offset);
            return target.address == entry.address &&
                field.start < offset + count &&
                field.start + field.width > offset;
          }).toList();
          final compareWidth = max(writePort.addressWidth + 1,
              (entry.blockBase + entry.blockSize).bitLength + 1);
          final selected = mappings.isEmpty
              ? "1'b0"
              : mappings
                  .map((m) => '(frontWrite_addr == '
                      '${literal(m.key, writePort.addressWidth)})')
                  .join(' || ');
          out
            ..writeln('    begin : command_${field.start}')
            ..writeln('      logic select_command;')
            ..writeln('      logic [${field.width - 1}:0] command_data;')
            ..writeln('      select_command=frontWrite_en &'
                " ((^frontWrite_addr === 1'bx) ? 1'bx :"
                ' ((frontWrite_addr >= '
                '${literal(entry.blockBase, compareWidth)})'
                ' && (frontWrite_addr < '
                '${literal(entry.blockBase + entry.blockSize, compareWidth)})'
                ')) &'
                " ((^frontWrite_addr === 1'bx) ? 1'bx : ($selected));")
            ..writeln("      command_data='0;")
            ..writeln("      if(^frontWrite_addr === 1'bx) begin");
          if (entry.config.width > writePort.dataWidth) {
            out.writeln("        command_data='x;");
          } else {
            final end = min(field.start + field.width, writePort.dataWidth);
            for (var bit = field.start; bit < end; bit++) {
              out.writeln('        command_data[${bit - field.start}]= '
                  'frontWrite_data[$bit] & frontWrite_data[$bit];');
            }
          }
          out.writeln('      end else case(frontWrite_addr)');
          for (final mapping in mappings) {
            final offset = mapping.value.$2;
            final count = min(writePort.dataWidth, entry.config.width - offset);
            final start = max(field.start, offset);
            final end = min(field.start + field.width, offset + count);
            out.writeln('        '
                '${literal(mapping.key, writePort.addressWidth)}: begin');
            for (var bit = start; bit < end; bit++) {
              out.writeln('          command_data[${bit - field.start}]= '
                  'frontWrite_data[${bit - offset}] & '
                  'frontWrite_data[${bit - offset}];');
            }
            out.writeln('        end');
          }
          out
            ..writeln('      endcase')
            ..writeln('      ${port.read}[${field.start} +: ${field.width}]= '
                'select_command ? command_data :'
                ' ${state(index)}[${field.start} +: ${field.width}];')
            ..writeln('    end');
        }
      }
      out.writeln('  end');
    }

    _writePortableTasks(out, addresses, registers, portableExecutionIdentity,
        asyncReset: asyncReset);
    out.writeln('endmodule');
    return out.toString();
  }
}

void _writePortableTasks(
  StringBuffer out,
  List<BigInt> addresses,
  Map<BigInt, CsrModelRegisterDescription> registers,
  String identity, {
  required bool asyncReset,
}) {
  // Keep individual literals below native simulator scanner limits.
  final identityLiteral = '{${[
    for (var start = 0; start < identity.length; start += 1024)
      '"${identity.substring(start, min(start + 1024, identity.length))}"'
  ].join(',\n        ')}}';
  out.writeln('''
  task automatic __rhcl_write_storage(input integer fd);
    begin
      \$fwrite(fd,"RHCL_CSR_STORAGE_V1 ${addresses.length}\\n");
''');
  for (var i = 0; i < addresses.length; i++) {
    final width = registers[addresses[i]]!.config.width;
    out
      ..writeln('      for(integer bit_index=0;bit_index<$width; '
          'bit_index=bit_index+1)\n'
          "        if(__rhcl_csr_$i[bit_index] === 1'bz)"
          r' $fatal(1,"CSR storage contains Z");')
      ..writeln('      \$fwrite(fd,"${addresses[i]} $width %b\\n", '
          '__rhcl_csr_$i);');
  }
  out.writeln('''
    end
  endtask
  task automatic __rhcl_read_storage(input integer fd);
    integer status;
    string magic, count, address, width, bits, extra;
    begin
      status=\$fscanf(fd,"%s %s",magic,count);
      if(status!=2 || magic!="RHCL_CSR_STORAGE_V1" ||
         count!="${addresses.length}")
        \$fatal(1,"Invalid CSR storage header");
''');
  for (var i = 0; i < addresses.length; i++) {
    final width = registers[addresses[i]]!.config.width;
    out.writeln('''
      status=\$fscanf(fd,"%s %s %s",address,width,bits);
      if(status!=3 || address!="${addresses[i]}" || width!="$width" ||
         bits.len()!=$width)
        \$fatal(1,"Invalid CSR storage entry");
      for(integer b=0;b<bits.len();b=b+1)
        if(bits[b]!="0" && bits[b]!="1" && bits[b]!="x" && bits[b]!="X")
          \$fatal(1,"Invalid CSR storage bit");
      status=\$sscanf(bits,"%b",__rhcl_loaded_$i);
      if(status!=1) \$fatal(1,"Invalid CSR storage value");
''');
  }
  out.writeln(r'''
      status=$fscanf(fd,"%s",extra);
      if(status==1) $fatal(1,"Trailing CSR storage data");
    end
  endtask
  task automatic __rhcl_commit_storage;
    begin
''');
  for (var i = 0; i < addresses.length; i++) {
    out.writeln('      __rhcl_csr_$i=__rhcl_loaded_$i;');
  }
  out.writeln('''
    end
  endtask
  task automatic save_storage(input string path);
    integer fd;
    begin
      fd=\$fopen(path,"w");
      if(fd==0) \$fatal(1,"Cannot open CSR storage file");
      __rhcl_write_storage(fd);
      \$fclose(fd);
    end
  endtask
  task automatic load_storage(input string path);
    integer fd;
    begin
      fd=\$fopen(path,"r");
      if(fd==0) \$fatal(1,"Cannot open CSR storage file");
      __rhcl_read_storage(fd);
      \$fclose(fd);
      __rhcl_commit_storage();
    end
  endtask
  task automatic __rhcl_require_boundary;
    begin
      if((^clk === 1'bx) || __rhcl_old_clk !== clk${asyncReset ? ' || __rhcl_old_reset !== reset' : ''})
        \$fatal(1,"CSR execution requires a settled known clock");
    end
  endtask
  task automatic save_execution(input string path);
    integer fd;
    begin
      __rhcl_require_boundary();
      fd=\$fopen(path,"w");
      if(fd==0) \$fatal(1,"Cannot open CSR execution file");
      \$fwrite(fd,"RHCL_CSR_EXEC_V1 %s %b %b\\n",
        $identityLiteral,clk,__rhcl_reset_seen);
      __rhcl_write_storage(fd);
      \$fclose(fd);
    end
  endtask
  task automatic __rhcl_expect_token(
      input integer fd, input string token, inout integer character);
    begin
      while(character==32 || character==9 || character==13)
        character=\$fgetc(fd);
      for(integer i=0;i<token.len();i=i+1) begin
        if(character!=token[i]) \$fatal(1,"Invalid CSR execution header");
        character=\$fgetc(fd);
      end
      if(character!=32 && character!=9 && character!=13)
        \$fatal(1,"Invalid CSR execution header");
    end
  endtask
  task automatic load_execution(input string path);
    integer fd,character,phase,seen;
    begin
      __rhcl_require_boundary();
      fd=\$fopen(path,"r");
      if(fd==0) \$fatal(1,"Cannot open CSR execution file");
      character=\$fgetc(fd);
      __rhcl_expect_token(fd,"RHCL_CSR_EXEC_V1",character);
      __rhcl_expect_token(fd,$identityLiteral,character);
      while(character==32 || character==9 || character==13)
        character=\$fgetc(fd);
      phase=character;
      character=\$fgetc(fd);
      if(character!=32 && character!=9 && character!=13)
        \$fatal(1,"Invalid CSR execution header");
      while(character==32 || character==9 || character==13)
        character=\$fgetc(fd);
      seen=character;
      character=\$fgetc(fd);
      while(character==32 || character==9 || character==13)
        character=\$fgetc(fd);
      if(character!=10 || (phase!=48 && phase!=49) ||
         (seen!=48 && seen!=49))
        \$fatal(1,"Invalid CSR execution header");
      if((phase==48 && clk !== 1'b0) || (phase==49 && clk !== 1'b1))
        \$fatal(1,"CSR execution clock phase mismatch");
      __rhcl_read_storage(fd);
      \$fclose(fd);
      __rhcl_commit_storage();
      __rhcl_reset_seen=(seen==49);
    end
  endtask
''');
}
