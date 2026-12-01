// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// fifo_model_verilog.dart
// Simulation-only FIFO with portable execution images.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
// ROHD's sanitizer also rejects SystemVerilog keywords.
// ignore: implementation_imports
import 'package:rohd/src/utilities/sanitizer.dart';
import 'package:rohd_hcl/src/flow_control/storage/fifo_verilog_image.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';

/// Legacy name for [FifoModelVerilog].
@Deprecated('Use FifoModelVerilog instead.')
typedef BehavioralFifoVerilog = FifoModelVerilog;

/// Verilog adapter for a model-backed synchronous FIFO with no initial entries.
class FifoModelVerilog implements BehavioralSystemVerilogModel {
  /// Portable FIFO configuration identity.
  final String identity;

  /// FIFO capacity.
  final int depth;

  /// Payload width.
  final int dataWidth;

  /// Pointer width.
  final int addressWidth;

  /// Whether bypass is enabled.
  final bool generateBypass;

  /// Whether occupancy is exposed.
  final bool generateOccupancy;

  /// Whether the error output is exposed.
  final bool generateError;

  /// Creates an adapter from the FIFO's existing configuration.
  const FifoModelVerilog({
    required this.identity,
    required this.depth,
    required this.dataWidth,
    required this.addressWidth,
    required this.generateBypass,
    required this.generateOccupancy,
    required this.generateError,
  });

  @override
  String generateBehavioralSystemVerilog({required String moduleName}) {
    if (!Sanitizer.isSanitary(moduleName)) {
      throw ArgumentError.value(
          moduleName, 'moduleName', 'Invalid identifier.');
    }
    if (depth < 1 ||
        dataWidth < 1 ||
        addressWidth < 1 ||
        BigInt.from(depth) > (BigInt.one << addressWidth) ||
        !RegExp(r'^[A-Za-z0-9_=-]+$').hasMatch(identity)) {
      throw ArgumentError('Invalid behavioral FIFO geometry or identity.');
    }
    final occupancyWidth = (depth + 1).log2Ceil;
    return '''
module $moduleName (
  input logic clk, reset, writeEnable, readEnable,
  input logic [${dataWidth - 1}:0] writeData,
  output logic [${dataWidth - 1}:0] readData,
  output logic full, empty, canEnqueue, outputValid, slotReleased
  ${generateError ? ', output logic error' : ''}
  ${generateOccupancy ? ', output logic [${occupancyWidth - 1}:0] occupancy' : ''}
);
  logic [${addressWidth - 1}:0] wr_pointer, rd_pointer;
  logic [${dataWidth - 1}:0] words [0:${depth - 1}];
  logic present [0:${depth - 1}];
  logic [${dataWidth - 1}:0] read_word;
  logic bypass;
  initial begin
    for (integer i=0; i<$depth; i=i+1) present[i]=0;
  end
  always @* begin
    empty=(wr_pointer == rd_pointer) & ~full;
    canEnqueue=~full | (readEnable & ~empty);
    outputValid=~empty | ${generateBypass ? 'writeEnable' : "1'b0"};
    slotReleased=readEnable & ~empty;
    bypass=${generateBypass ? 'empty & readEnable & writeEnable' : "1'b0"};
    ${generateError ? "error=(full & writeEnable & ~readEnable) | (empty & readEnable${generateBypass ? ' & ~writeEnable' : ''});" : ''}
    read_word='0;
    for (integer i=$depth-1; i>=0; i=i-1)
      read_word=(rd_pointer == $addressWidth'(i))
        ? (present[i] ? words[i] : 'z) : read_word;
    readData=${generateBypass ? '(empty & writeEnable) ? writeData : read_word' : 'read_word'};
  end
  always @(posedge clk) begin
    if (\$isunknown(clk) || \$isunknown(reset) ||
        \$isunknown(writeEnable) || \$isunknown(readEnable))
      \$fatal(1,"FIFO behavioral model requires known clock and controls");
    if (reset) begin
      wr_pointer <= '0; rd_pointer <= '0; full <= 0;
      ${generateOccupancy ? "occupancy <= '0;" : ''}
      for (integer i=0; i<$depth; i=i+1) begin
        words[i] <= '0; present[i] <= 1;
      end
    end else begin
      if (\$isunknown(wr_pointer) || \$isunknown(rd_pointer) ||
          \$isunknown(full))
        \$fatal(1,"FIFO control state must be known before an active edge");
      if (!bypass) begin
        if (writeEnable) wr_pointer <= wr_pointer == $addressWidth'(${depth - 1})
            ? '0 : wr_pointer + 1'b1;
        if (readEnable) rd_pointer <= rd_pointer == $addressWidth'(${depth - 1})
            ? '0 : rd_pointer + 1'b1;
      end
      full <= (full & (writeEnable == readEnable)) |
          ((rd_pointer == (wr_pointer == $addressWidth'(${depth - 1})
              ? $addressWidth'(0) : wr_pointer + 1'b1)) &
           writeEnable & ~readEnable);
      if (writeEnable && !bypass) begin
        for (integer i=0; i<$depth; i=i+1)
          if (wr_pointer == $addressWidth'(i)) begin
            words[i] <= writeData; present[i] <= 1;
          end
      end
      ${generateOccupancy ? '''
      case ({writeEnable,readEnable})
        2'b10: occupancy <= occupancy + 1'b1;
        2'b01: occupancy <= occupancy - 1'b1;
        default: occupancy <= occupancy;
      endcase
      ''' : ''}
    end
  end

${fifoVerilogImageTasks(
      identity: identity,
      depth: depth,
      dataWidth: dataWidth,
      addressWidth: addressWidth,
      clocks: ['clk'],
      registers: [
        (name: 'wr_pointer', width: addressWidth),
        (name: 'rd_pointer', width: addressWidth),
        (name: 'full', width: 1),
        if (generateOccupancy) (name: 'occupancy', width: occupancyWidth),
      ],
    )}
endmodule
''';
  }
}
