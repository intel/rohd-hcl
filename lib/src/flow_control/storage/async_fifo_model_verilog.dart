// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// async_fifo_model_verilog.dart
// Simulation-only dual-clock FIFO with portable execution images.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

// ROHD's sanitizer also rejects SystemVerilog keywords.
// ignore: implementation_imports
import 'package:rohd/src/utilities/sanitizer.dart';
import 'package:rohd_hcl/src/flow_control/storage/fifo_verilog_image.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';

/// Legacy name for [AsyncFifoModelVerilog].
@Deprecated('Use AsyncFifoModelVerilog instead.')
typedef BehavioralAsyncFifoVerilog = AsyncFifoModelVerilog;

/// Verilog adapter for a model-backed asynchronous FIFO.
class AsyncFifoModelVerilog implements BehavioralSystemVerilogModel {
  /// Portable FIFO configuration identity.
  final String identity;

  /// FIFO capacity.
  final int depth;

  /// Payload width.
  final int dataWidth;

  /// Number of synchronization stages in each direction.
  final int syncStages;

  /// Creates an adapter from the FIFO's existing configuration.
  const AsyncFifoModelVerilog({
    required this.identity,
    required this.depth,
    required this.dataWidth,
    required this.syncStages,
  });

  @override
  String generateBehavioralSystemVerilog({required String moduleName}) {
    if (!Sanitizer.isSanitary(moduleName)) {
      throw ArgumentError.value(
          moduleName, 'moduleName', 'Invalid identifier.');
    }
    if (depth < 2 ||
        depth & (depth - 1) != 0 ||
        dataWidth < 1 ||
        syncStages < 2 ||
        !RegExp(r'^[A-Za-z0-9_=-]+$').hasMatch(identity)) {
      throw ArgumentError(
          'Invalid behavioral asynchronous FIFO configuration.');
    }
    final addressWidth = (depth - 1).bitLength;
    final pointerWidth = addressWidth + 1;
    final registers = [
      (name: 'wr_gray', width: pointerWidth),
      (name: 'wr_binary', width: pointerWidth),
      (name: 'rd_gray', width: pointerWidth),
      (name: 'rd_binary', width: pointerWidth),
      for (var i = 0; i < syncStages; i++)
        (name: 'wr_sync_$i', width: pointerWidth),
      for (var i = 0; i < syncStages; i++)
        (name: 'rd_sync_$i', width: pointerWidth),
    ];
    final mask = (BigInt.from(3) << (pointerWidth - 2)).toRadixString(2);
    return '''
module $moduleName (
  input logic writeClk, readClk, writeReset, readReset,
  input logic writeEnable, readEnable,
  input logic [${dataWidth - 1}:0] writeData,
  output logic [${dataWidth - 1}:0] readData,
  output logic full, empty
);
  ${registers.map((r) => 'logic [${r.width - 1}:0] ${r.name};').join('\n  ')}
  logic [${dataWidth - 1}:0] words [0:${depth - 1}];
  logic present [0:${depth - 1}];
  wire [${pointerWidth - 1}:0] next_wr = wr_binary + (writeEnable & ~full);
  wire [${pointerWidth - 1}:0] next_rd = rd_binary + (readEnable & ~empty);
  function automatic [${pointerWidth - 1}:0] normalize_pointer(
      input logic [${pointerWidth - 1}:0] value);
    for (integer i=0; i<$pointerWidth; i=i+1)
      normalize_pointer[i] = value[i] === 1'bz ? 1'bx : value[i];
  endfunction
  initial begin
    for (integer i=0; i<$depth; i=i+1) present[i]=0;
  end
  always @* begin
    full = wr_gray == (rd_sync_${syncStages - 1} ^ $pointerWidth'b$mask);
    empty = rd_gray == wr_sync_${syncStages - 1};
    readData='0;
    for (integer i=$depth-1; i>=0; i=i-1)
      readData=(rd_binary[${addressWidth - 1}:0] == $addressWidth'(i))
          ? (present[i] ? words[i] : 'z) : readData;
  end
  always @(posedge writeClk) begin
    if (\$isunknown(writeClk) || \$isunknown(writeReset) ||
        \$isunknown(writeEnable))
      \$fatal(1,"Async FIFO requires known write clock and controls");
    if (writeReset) begin
      wr_gray <= '0; wr_binary <= '0;
      ${List.generate(syncStages, (i) => "rd_sync_$i <= '0;").join('\n      ')}
      for (integer i=0; i<$depth; i=i+1) begin
        words[i] <= '0; present[i] <= 1;
      end
    end else begin
      if (\$isunknown(wr_binary) || \$isunknown(wr_gray) || \$isunknown(full))
        \$fatal(1,"Async FIFO write control state must be known");
      wr_binary <= next_wr; wr_gray <= next_wr ^ (next_wr >> 1);
      rd_sync_0 <= normalize_pointer(rd_gray);
      ${List.generate(syncStages - 1, (i) => 'rd_sync_${i + 1} <= normalize_pointer(rd_sync_$i);').join('\n      ')}
      if (writeEnable && !full) begin
        words[wr_binary[${addressWidth - 1}:0]] <= writeData;
        present[wr_binary[${addressWidth - 1}:0]] <= 1;
      end
    end
  end
  always @(posedge readClk) begin
    if (\$isunknown(readClk) || \$isunknown(readReset) ||
        \$isunknown(readEnable))
      \$fatal(1,"Async FIFO requires known read clock and controls");
    if (readReset) begin
      rd_gray <= '0; rd_binary <= '0;
      ${List.generate(syncStages, (i) => "wr_sync_$i <= '0;").join('\n      ')}
    end else begin
      if (\$isunknown(rd_binary) || \$isunknown(rd_gray) || \$isunknown(empty))
        \$fatal(1,"Async FIFO read control state must be known");
      rd_binary <= next_rd; rd_gray <= next_rd ^ (next_rd >> 1);
      wr_sync_0 <= normalize_pointer(wr_gray);
      ${List.generate(syncStages - 1, (i) => 'wr_sync_${i + 1} <= normalize_pointer(wr_sync_$i);').join('\n      ')}
    end
  end
${fifoVerilogImageTasks(
      identity: identity,
      depth: depth,
      dataWidth: dataWidth,
      addressWidth: addressWidth,
      clocks: ['writeClk', 'readClk'],
      registers: registers,
    )}
endmodule
''';
  }
}
