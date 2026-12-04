// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// shared_storage_queue_model_verilog.dart
// Behavioral SystemVerilog backend of the SharedStorageQueue model.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

// ROHD's sanitizer also rejects SystemVerilog keywords.
// ignore: implementation_imports
import 'package:rohd/src/utilities/sanitizer.dart';
import 'package:rohd_hcl/src/flow_control/storage/shared_storage_queue_model_systemc.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';

/// Simulation-only SystemVerilog backend of the base
/// `SharedStorageQueueModel`.
///
/// State and outputs follow the Dart model, including unknown state before
/// the first reset and after an unknown clock, reset or control, a pop
/// without a grant, or a push to a channel at or above the channel count.
/// Pushing with no free entry or releasing an entry while all are free is
/// reported with `$error`, where the Dart model reports through `onError`.
class SharedStorageQueueModelVerilog implements ComponentModelVerilog {
  /// Queue geometry and ports.
  final SharedStorageQueueModelDescription description;

  /// Creates a backend for [description].
  const SharedStorageQueueModelVerilog(this.description);

  @override
  String generateModelSystemVerilog({required String moduleName}) {
    if (!Sanitizer.isSanitary(moduleName)) {
      throw ArgumentError.value(
          moduleName, 'moduleName', 'Invalid identifier.');
    }
    final d = description;
    final n = d.numChannels;
    final e = d.entryCount;
    final iw = d.indexWidth;
    final cw = d.channelWidth;
    final maxOccupancy = 1 << iw;
    String range(int width) => '[${width - 1}:0]';
    return '''
module $moduleName (
  input logic clk, reset, push, pop,
  input logic ${range(cw)} pushChannel,
  input logic ${range(d.dataWidth)} pushData,
  input logic ${range(n)} channelEnable,
  output logic ${range(iw)} pushIndex,
  output logic ${range(cw)} popChannel,
  output logic ${range(d.dataWidth)} popData,
  output logic ${range(iw)} popIndex,
  output logic popValid,
  output logic ${range(n)} occupiedChannels${d.generateFull ? ',\n  output logic full' : ''}${d.generateEmpty ? ',\n  output logic empty' : ''}
);
  logic known_state = 1'b0;
  logic ${range(iw)} free_words [0:${e - 1}];
  integer free_write, free_read, mask_start;
  logic free_full;
  logic ${range(iw)} next_pointers [0:${e - 1}];
  logic ${range(d.dataWidth)} payloads [0:${e - 1}];
  logic ${range(d.occupancyWidth)} occupancy [0:${n - 1}];
  logic ${range(iw)} first_index [0:${n - 1}];
  logic ${range(iw)} last_index [0:${n - 1}];

  logic grant_known, granted;
  integer grant;
  always @* begin
    grant_known = known_state && !\$isunknown(channelEnable);
    granted = 1'b0;
    grant = 0;
    if (grant_known)
      for (integer k = 0; k < $n; k = k + 1)
        if (!granted && occupancy[(mask_start + k) % $n] != 0 &&
            channelEnable[(mask_start + k) % $n]) begin
          granted = 1'b1;
          grant = (mask_start + k) % $n;
        end
  end

  always @* begin
    if (!known_state) begin
      pushIndex = 'x;
      popChannel = 'x;
      popData = 'x;
      popIndex = 'x;
      popValid = 1'bx;
      occupiedChannels = 'x;
      ${d.generateFull ? "full = 1'bx;" : ''}
      ${d.generateEmpty ? "empty = 1'bx;" : ''}
    end else begin
      pushIndex = free_words[free_read];
      popValid = grant_known ? granted : 1'bx;
      popChannel = grant_known ? (granted ? $cw'(grant) : '0) : 'x;
      popIndex = granted ? first_index[grant] : 'x;
      if (pop === 1'b0)
        popData = '0;
      else if (pop === 1'b1 && granted)
        popData = first_index[grant] < $e ? payloads[first_index[grant]] : '0;
      else
        popData = 'x;
      for (integer i = 0; i < $n; i = i + 1)
        occupiedChannels[i] = occupancy[i] != 0;
      ${d.generateFull ? 'full = free_write == free_read && !free_full;' : ''}
      ${d.generateEmpty ? "empty = 1'b1;" : ''}
      ${d.generateEmpty ? '''
      for (integer i = 0; i < $n; i = i + 1)
        if (occupancy[i] != 0) empty = 1'b0;''' : ''}
    end
  end

  logic clk_previous = 1'bx;
  logic pushing, popping, legal;
  integer channel, push_entry, pop_entry, replacement;
  integer next_first [0:${n - 1}];
  always @(clk) begin
    if (\$isunknown(clk) || \$isunknown(clk_previous))
      known_state <= 1'b0;
    else if (clk_previous === 1'b0 && clk === 1'b1) begin
      if (\$isunknown(reset))
        known_state <= 1'b0;
      else if (reset) begin
        for (integer i = 0; i < $e; i = i + 1) begin
          free_words[i] <= $iw'(i);
          next_pointers[i] <= '0;
          payloads[i] <= '0;
        end
        free_write <= 0;
        free_read <= 0;
        free_full <= 1'b1;
        mask_start <= 0;
        for (integer i = 0; i < $n; i = i + 1) begin
          occupancy[i] <= '0;
          first_index[i] <= '0;
          last_index[i] <= '0;
        end
        known_state <= 1'b1;
      end else if (known_state) begin
        legal = !\$isunknown(push) && !\$isunknown(pop) && grant_known &&
            !(pop && !granted);
        pushing = legal && push;
        popping = legal && pop;
        channel = -1;
        if (pushing) begin
          if (\$isunknown(pushChannel) || pushChannel >= $n)
            legal = 1'b0;
          else
            channel = pushChannel;
        end
        if (!legal)
          known_state <= 1'b0;
        else begin
          push_entry = free_words[free_read];
          pop_entry = popping ? first_index[grant] : 0;
          replacement = popping && pop_entry < $e
              ? next_pointers[pop_entry] : 0;
          for (integer i = 0; i < $n; i = i + 1)
            if (occupancy[i] == 0 && i == channel)
              next_first[i] = push_entry;
            else if (i == channel && popping && i == grant &&
                occupancy[i] == 1)
              next_first[i] = push_entry;
            else if (popping && i == grant && occupancy[i] >= 2)
              next_first[i] = replacement;
            else
              next_first[i] = first_index[i];
          if (pushing && free_write == free_read && !free_full)
            \$error("pushed while no entries were free");
          if (popping && free_full && !pushing)
            \$error("released an entry while every entry was free");
          if (channel >= 0) begin
            if (occupancy[channel] != 0 && last_index[channel] < $e)
              next_pointers[last_index[channel]] <= $iw'(push_entry);
            if (push_entry < $e)
              payloads[push_entry] <= pushData;
          end
          free_full <= (free_full && popping == pushing) ||
              (free_read == (free_write == ${e - 1} ? 0 : free_write + 1) &&
               popping && !pushing);
          if (popping) begin
            free_words[free_write] <= $iw'(pop_entry);
            free_write <= free_write == ${e - 1} ? 0 : free_write + 1;
          end
          if (pushing)
            free_read <= free_read == ${e - 1} ? 0 : free_read + 1;
          if (granted)
            mask_start <= grant + 1;
          for (integer i = 0; i < $n; i = i + 1) begin
            if (i == channel && !(popping && i == grant))
              occupancy[i] <= occupancy[i] == $maxOccupancy
                  ? '0 : occupancy[i] + 1'b1;
            else if (popping && i == grant && i != channel)
              occupancy[i] <= occupancy[i] == 0
                  ? ${d.occupancyWidth}'($maxOccupancy) : occupancy[i] - 1'b1;
            first_index[i] <= $iw'(next_first[i]);
            if (i == channel)
              last_index[i] <= $iw'(push_entry);
          end
        end
      end
    end
    clk_previous = clk;
  end
endmodule
''';
  }
}
