// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// associative_model_verilog.dart
// Behavioral Verilog for the clock-stepped associative software model.
//
// 2026 November 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/src/memory/associative/associative_memory_contract.dart';
import 'package:rohd_hcl/src/memory/associative/associative_model_native_storage.dart';
import 'package:rohd_hcl/src/memory/associative/associative_model_systemc.dart';

/// Generates simulation-only Verilog matching
/// [AssociativeModelDescription.generateSystemC].
///
/// Requests are sampled at rising clock edges, including zero-latency
/// lookups. Fixed update and lookup latencies are modeled as pipelines. Each
/// lookup port holds its last result, and its valid output is high only on the
/// cycle a result completes. Unknown clocks, resets, enables, and update
/// indices, update collisions under the disallow policy, and possible
/// duplicate keys under the disallow policy are fatal, as they are errors in
/// SystemC.
///
/// [portName] maps each description port name to the module's port name, and
/// [omittedOutputs] lists description outputs the module does not expose.
String generateAssociativeModelVerilog(
  AssociativeModelDescription description,
  String moduleName, {
  String Function(String port)? portName,
  Set<String> omittedOutputs = const {},
}) {
  if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_$]*$').hasMatch(moduleName)) {
    throw ArgumentError.value(
        moduleName, 'moduleName', 'Invalid Verilog identifier.');
  }
  final c = description.configuration;
  if (c.matchMode == AssociativeMatchMode.contextQualified ||
      c.lookupUpdatePolicy == AssociativeLookupUpdatePolicy.undefined) {
    throw UnsupportedError('This associative configuration is not '
        'implemented by the clock-stepped exporter.');
  }
  final name = portName ?? (port) => port;
  final k = c.keyWidth;
  final iw = c.indexWidth;
  final e = c.entryCount;
  final u = c.updatePortCount;
  final l = c.lookupPortCount;
  final ul = c.updateLatency;
  final ll = c.lookupLatency;
  final masked = c.matchMode == AssociativeMatchMode.masked;
  final lowest = c.matchSelection == AssociativeMatchSelection.lowestIndex;
  final resultWidth = 1 + iw + e;
  String range(int width) => width == 1 ? '' : '[${width - 1}:0] ';

  final source = StringBuffer('module $moduleName (\n');
  final declarations = <String>[
    for (final port in description.inputPorts.entries)
      '  input logic ${range(port.value)}${name(port.key)}',
    for (final port in description.outputPorts.entries)
      if (!omittedOutputs.contains(port.key))
        '  output logic ${range(port.value)}${name(port.key)}',
  ];
  source
    ..writeln(declarations.join(',\n'))
    ..writeln(');');
  for (final port in description.inputPorts.entries) {
    source.writeln('  wire ${range(port.value)}${port.key}_i = '
        '${name(port.key)};');
  }

  source.writeln('''
  ${associativeModelVerilogStorage(entryCount: e, wordWidth: k + 1)}
  ${associativeModelVerilogStorage(entryCount: e, wordWidth: k + 1, prefix: 'next_')}
  ${associativeModelVerilogStorage(entryCount: e, wordWidth: k + 1, prefix: 'projected_')}
  logic old_clk;
  logic [${resultWidth - 1}:0] visible [0:${l - 1}];
  // Packed validity avoids stale continuous-assignment updates in Icarus 11.
  logic [${l - 1}:0] visible_valid;
  logic [${resultWidth - 1}:0] accepted [0:${l - 1}];
  logic accepted_valid [0:${l - 1}];
  logic incoming_en [0:${u - 1}];
  logic [${iw - 1}:0] incoming_index [0:${u - 1}];
  logic [${k - 1}:0] incoming_key [0:${u - 1}];
  logic incoming_valid [0:${u - 1}];''');
  if (ul > 0) {
    source.writeln('''
  logic pending_en [0:${ul * u - 1}];
  logic [${iw - 1}:0] pending_index [0:${ul * u - 1}];
  logic [${k - 1}:0] pending_key [0:${ul * u - 1}];
  logic pending_valid [0:${ul * u - 1}];''');
  }
  if (ll > 0) {
    source.writeln('''
  logic [${resultWidth - 1}:0] lookup_pipe [0:${ll * l - 1}];
  logic lookup_pipe_valid [0:${ll * l - 1}];''');
  }
  for (var p = 0; p < l; p++) {
    final outputs = {
      'lookup_${p}_valid': 'visible_valid[$p]',
      'lookup_${p}_hit': 'visible[$p][0]',
      'lookup_${p}_index': 'visible[$p][$iw:1]',
      'lookup_${p}_matches': 'visible[$p][${iw + e}:${iw + 1}]',
    };
    for (final output in outputs.entries) {
      if (!omittedOutputs.contains(output.key)) {
        source.writeln('  assign ${name(output.key)} = ${output.value};');
      }
    }
  }

  source
    ..writeln('''
  function automatic logic known(input logic x);
    known = x === 1'b0 || x === 1'b1;
  endfunction
  function automatic logic normalize(input logic x);
    normalize = x === 1'bz ? 1'bx : x;
  endfunction
  function automatic logic [${k - 1}:0] normalize_key(input logic [${k - 1}:0] value);
    for (integer i = 0; i < $k; i = i + 1) normalize_key[i] = normalize(value[i]);
  endfunction
  function automatic logic equal_key(input logic [${k - 1}:0] a,
      input logic [${k - 1}:0] b);
    logic result;
    result = 1'b1;
    for (integer i = 0; i < $k; i = i + 1)
      result = result & ((known(a[i]) && known(b[i])) ? a[i] === b[i] : 1'bx);
    equal_key = result;
  endfunction
  function automatic logic [${iw - 1}:0] select_index(input logic control,
      input logic [${iw - 1}:0] yes, input logic [${iw - 1}:0] no);
    if (control === 1'b1) select_index = yes;
    else if (control === 1'b0) select_index = no;
    else
      for (integer i = 0; i < $iw; i = i + 1)
        select_index[i] = yes[i] === no[i] ? yes[i] : 1'bx;
  endfunction
  function automatic logic [${resultWidth - 1}:0] find(
      input logic [${k - 1}:0] query, input logic [${k - 1}:0] mask,
      input logic use_next);
    logic found, match, preferred, choose;
    logic [${iw - 1}:0] selected;
    logic [${e - 1}:0] vector;
    logic [${k - 1}:0] stored;
    logic stored_valid;
    logic [$k:0] entry;
    longint unsigned i;
    integer limit;
    found = 1'b0; selected = '0; vector = '0;
    limit=use_next ? next_stored_count : stored_count;
    for (integer position = 0; position < limit; position = position + 1) begin
      i=use_next ? next_stored_indices[position] : stored_indices[position];
      entry=use_next ? next_read_entry(i) : read_entry(i);
      stored = entry[${k - 1}:0]; stored_valid=entry[$k];
      match = stored_valid & ${masked ? 'equal_key(query & mask, stored & mask)' : 'equal_key(query, stored)'};
      vector[i] = match;
      preferred = \$isunknown(selected) ? 1'bx
          : ($iw'(i) ${lowest ? '<' : '>'} selected);
      choose = match & (~found | preferred);
      selected = select_index(choose, $iw'(i), selected);
      found = found | match;
    end
    find = {vector, select_index(found, selected, '0), found};
  endfunction''')
    ..writeln('''
  task automatic clear_state;
    clear_entries('0); next_clear_entries('0); projected_clear_entries('0);''');
  if (ul > 0) {
    source.writeln('    for (integer i = 0; i < ${ul * u}; i = i + 1) '
        "pending_en[i] = 1'b0;");
  }
  if (ll > 0) {
    source.writeln('    for (integer i = 0; i < ${ll * l}; i = i + 1) '
        "lookup_pipe_valid[i] = 1'b0;");
  }
  source.writeln('''
    for (integer p = 0; p < $l; p = p + 1) visible_valid[p] = 1'b0;
  endtask''');

  final resetAction =
      c.requiredResetBehavior == AssociativeMemoryResetBehavior.none
          ? r'$fatal(1, "Reset behavior is not configured");'
          : 'clear_state();';

  // Applies one group of same-cycle updates to the projected arrays.
  String applyToProjected(String en, String index, String key, String valid,
      String Function(int port) slot) {
    final order = c.updateCollisionPolicy ==
            AssociativeUpdateCollisionPolicy.lowestPortWins
        ? [for (var p = u - 1; p >= 0; p--) p]
        : [for (var p = 0; p < u; p++) p];
    String apply(int p) {
      final s = slot(p);
      return "      if ($en[$s] === 1'b1) begin "
          "projected_write_entry(longint'($index[$s]), "
          '{$valid[$s],$key[$s]}); end';
    }

    return order.map(apply).join('\n');
  }

  final validate =
      c.duplicateKeyPolicy == AssociativeDuplicateKeyPolicy.disallow
          ? '''
      begin
        logic [$k:0] first, second;
        for (integer i = 0; i < projected_stored_count; i = i + 1) begin
          first=projected_read_entry(projected_stored_indices[i]);
          for (integer j = i + 1; j < projected_stored_count; j = j + 1) begin
            second=projected_read_entry(projected_stored_indices[j]);
            if ((first[$k] & second[$k] &
                equal_key(first[${k - 1}:0],second[${k - 1}:0])) !== 1'b0)
              \$fatal(1, "Entries may contain duplicate keys");
          end
        end
      end'''
          : '';

  source.writeln('''
  initial begin
    old_clk = 1'b0;
    clear_state();
    for (integer p = 0; p < $l; p = p + 1) visible[p] = '0;
  end
  always @(clk_i) begin
    if (!known(clk_i) || !known(old_clk)) begin
      \$fatal(1, "Unknown clock transition");
    end else if (old_clk === 1'b0 && clk_i === 1'b1) begin
      old_clk = clk_i;
      if (!known(reset_i)) \$fatal(1, "Unknown reset");
      if (reset_i === 1'b1) begin
        $resetAction
      end else begin''');
  for (var p = 0; p < u; p++) {
    source.writeln('''
      if (!known(update_${p}_en_i)) \$fatal(1, "Unknown update enable");
      incoming_en[$p] = update_${p}_en_i;
      incoming_index[$p] = update_${p}_index_i;
      incoming_key[$p] = normalize_key(update_${p}_key_i);
      incoming_valid[$p] = normalize(update_${p}_valid_i);
      if (incoming_en[$p] === 1'b1 && (\$isunknown(incoming_index[$p]) ||
          incoming_index[$p] >= $e))
        \$fatal(1, "Invalid update index");''');
  }
  for (var p = 0; p < l; p++) {
    source.writeln('      if (!known(lookup_${p}_en_i)) '
        r'$fatal(1, "Unknown lookup enable");');
  }
  if (c.updateCollisionPolicy == AssociativeUpdateCollisionPolicy.disallow) {
    source.writeln('''
      for (integer i = 0; i < $u; i = i + 1)
        for (integer j = i + 1; j < $u; j = j + 1)
          if (incoming_en[i] === 1'b1 && incoming_en[j] === 1'b1 &&
              incoming_index[i] == incoming_index[j])
            \$fatal(1, "Update collision");''');
  }
  // The next state applies the updates that are due on this edge.
  source
    ..writeln('''
      projected_clear_entries('0);
      for (integer position = 0; position < stored_count; position = position + 1)
        projected_write_entry(stored_indices[position],read_entry(stored_indices[position]));''')
    ..writeln(ul == 0
        ? applyToProjected('incoming_en', 'incoming_index', 'incoming_key',
            'incoming_valid', (p) => '$p')
        : applyToProjected('pending_en', 'pending_index', 'pending_key',
            'pending_valid', (p) => '${(ul - 1) * u + p}'))
    ..writeln('''
      next_clear_entries('0);
      for (integer position = 0; position < projected_stored_count; position = position + 1)
        next_write_entry(projected_stored_indices[position],
            projected_read_entry(projected_stored_indices[position]));
$validate''');
  if (validate.isNotEmpty && ul > 0) {
    // Later updates must not create duplicates either, in due order.
    for (var stage = ul - 2; stage >= 0; stage--) {
      source
        ..writeln(applyToProjected('pending_en', 'pending_index', 'pending_key',
            'pending_valid', (p) => '${stage * u + p}'))
        ..writeln(validate);
    }
    source
      ..writeln(applyToProjected('incoming_en', 'incoming_index',
          'incoming_key', 'incoming_valid', (p) => '$p'))
      ..writeln(validate);
  }
  final useNext =
      c.lookupUpdatePolicy == AssociativeLookupUpdatePolicy.lookupBeforeUpdate
          ? "1'b0"
          : "1'b1";
  for (var p = 0; p < l; p++) {
    final mask = masked ? 'lookup_${p}_mask_i' : "'0";
    source.writeln('''
      accepted_valid[$p] = lookup_${p}_en_i;
      accepted[$p] = find(lookup_${p}_key_i, $mask, $useNext);''');
  }
  source.writeln('''
      clear_entries('0);
      for (integer position = 0; position < next_stored_count; position = position + 1)
        write_entry(next_stored_indices[position],next_read_entry(next_stored_indices[position]));''');
  if (ul > 0) {
    source.writeln('''
      for (integer s = ${ul - 1}; s > 0; s = s - 1)
        for (integer p = 0; p < $u; p = p + 1) begin
          pending_en[s * $u + p] = pending_en[(s - 1) * $u + p];
          pending_index[s * $u + p] = pending_index[(s - 1) * $u + p];
          pending_key[s * $u + p] = pending_key[(s - 1) * $u + p];
          pending_valid[s * $u + p] = pending_valid[(s - 1) * $u + p];
        end
      for (integer p = 0; p < $u; p = p + 1) begin
        pending_en[p] = incoming_en[p]; pending_index[p] = incoming_index[p];
        pending_key[p] = incoming_key[p]; pending_valid[p] = incoming_valid[p];
      end''');
  }
  source.writeln('''
      for (integer p = 0; p < $l; p = p + 1) visible_valid[p] = 1'b0;''');
  if (ll == 0) {
    source.writeln('''
      for (integer p = 0; p < $l; p = p + 1)
        if (accepted_valid[p] === 1'b1) begin
          visible[p] = accepted[p]; visible_valid[p] = 1'b1;
        end''');
  } else {
    source.writeln('''
      for (integer p = 0; p < $l; p = p + 1)
        if (lookup_pipe_valid[${(ll - 1) * l} + p] === 1'b1) begin
          visible[p] = lookup_pipe[${(ll - 1) * l} + p];
          visible_valid[p] = 1'b1;
        end
      for (integer s = ${ll - 1}; s > 0; s = s - 1)
        for (integer p = 0; p < $l; p = p + 1) begin
          lookup_pipe[s * $l + p] = lookup_pipe[(s - 1) * $l + p];
          lookup_pipe_valid[s * $l + p] = lookup_pipe_valid[(s - 1) * $l + p];
        end
      for (integer p = 0; p < $l; p = p + 1) begin
        lookup_pipe[p] = accepted[p];
        lookup_pipe_valid[p] = accepted_valid[p] === 1'b1;
      end''');
  }
  source.writeln('''
      end
    end else begin
      old_clk = clk_i;
    end
  end''');
  if (c.requiredResetTiming == AssociativeMemoryResetTiming.asynchronous) {
    source.writeln('''
  always @(reset_i) begin
    if (!known(reset_i)) \$fatal(1, "Unknown reset");
    if (reset_i === 1'b1) begin
      $resetAction
    end
  end''');
  }
  source.writeln('endmodule');
  return source.toString();
}
