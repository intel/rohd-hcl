// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// fifo_model_systemc.dart
// Standalone synchronous FIFO SystemC model.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
// ROHD's sanitizer also rejects SystemVerilog keywords.
// ignore: implementation_imports
import 'package:rohd/src/utilities/sanitizer.dart';
import 'package:rohd_hcl/src/flow_control/storage/fifo_systemc_image.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';
import 'package:rohd_hcl/src/memory/behavioral/systemc_two_state_adapter.dart';

/// Four-state SystemC model for a model-backed synchronous FIFO.
class FifoModelSystemC implements ComponentModel, ComponentModelDescription {
  /// Portable FIFO configuration identity.
  final String identity;

  /// FIFO capacity.
  final int depth;

  /// Payload width.
  final int dataWidth;

  /// Pointer width.
  final int addrWidth;

  /// Whether bypass is enabled.
  final bool generateBypass;

  /// Whether occupancy is exposed.
  final bool generateOccupancy;

  /// Whether the error output is exposed.
  final bool generateError;

  /// Creates a model from the FIFO's existing configuration.
  const FifoModelSystemC({
    required this.identity,
    required this.depth,
    required this.dataWidth,
    required this.addrWidth,
    required this.generateBypass,
    required this.generateOccupancy,
    required this.generateError,
  });

  @override
  ComponentModelDescription get description => this;

  @override
  String get kind => 'fifo';

  @override
  Map<String, int> get inputPorts => {
        'clk': 1,
        'reset': 1,
        'writeEnable': 1,
        'readEnable': 1,
        'writeData': dataWidth,
      };

  @override
  Map<String, int> get outputPorts => {
        'readData': dataWidth,
        for (final name in [
          'full',
          'empty',
          'canEnqueue',
          'outputValid',
          'slotReleased',
          if (generateError) 'error'
        ])
          name: 1,
        if (generateOccupancy) 'occupancy': (depth + 1).log2Ceil,
      };

  @override
  String generateSystemC({
    required String className,
    SystemCModelOptions options = const SystemCModelOptions(),
  }) {
    if (!Sanitizer.isSanitary(className)) {
      throw ArgumentError.value(className, 'className', 'Invalid identifier.');
    }
    if (depth < 1 ||
        dataWidth < 1 ||
        addrWidth < 1 ||
        BigInt.from(depth) > (BigInt.one << addrWidth) ||
        !RegExp(r'^[A-Za-z0-9_=-]+$').hasMatch(identity)) {
      throw ArgumentError('Invalid behavioral FIFO geometry or identity.');
    }
    if (options.portType == SystemCModelPortType.twoState) {
      // Unknown bits of data that is not being presented are don't-cares.
      final core = '${className}_core';
      return generateTwoStateSystemCAdapter(
        className: className,
        coreClassName: core,
        coreSource: generateSystemC(className: core),
        inputPorts: inputPorts,
        outputPorts: outputPorts,
        options: options,
        qualifiedBy: const {'readData': 'outputValid'},
      );
    }
    final occupancyWidth = (depth + 1).log2Ceil;
    return '''
#pragma once
#include <systemc>
#include <array>
#include <cctype>
#include <cstdint>
#include <sstream>
#include <stdexcept>
#include <string>

SC_MODULE($className) {
  using bit=sc_dt::sc_logic;
  using word=sc_dt::sc_lv<$dataWidth>;
  using pointer=sc_dt::sc_lv<$addrWidth>;
  using address_type=pointer;
  using count_type=sc_dt::sc_lv<$occupancyWidth>;
  sc_core::sc_in<bit> clk{"clk"}, reset{"reset"}, writeEnable{"writeEnable"},
      readEnable{"readEnable"};
  sc_core::sc_in<word> writeData{"writeData"};
  sc_core::sc_out<word> readData{"readData"};
  sc_core::sc_out<bit> full{"full"}, empty{"empty"}, canEnqueue{"canEnqueue"},
      outputValid{"outputValid"}, slotReleased{"slotReleased"};
  ${generateError ? 'sc_core::sc_out<bit> error{"error"};' : ''}
  ${generateOccupancy ? 'sc_core::sc_out<${occupancyWidth == 1 ? 'bit' : 'count_type'}> occupancy{"occupancy"};' : ''}
  std::array<word,$depth> words;
  std::array<bool,$depth> present{};
  pointer wr_pointer{sc_dt::SC_LOGIC_X}, rd_pointer{sc_dt::SC_LOGIC_X};
  bit full_state{sc_dt::SC_LOGIC_X}, old_clock{sc_dt::SC_LOGIC_X};
  ${generateOccupancy ? 'count_type occupancy_state{sc_dt::SC_LOGIC_X};' : ''}
  sc_core::sc_event changed;

${fifoSystemCImageHelpers(
      identity: identity,
      depth: depth,
      dataWidth: dataWidth,
      addrWidth: addrWidth,
      clocks: [(name: 'clk', previous: 'old_clock')],
      registers: [
        (name: 'wr_pointer', type: 'pointer', width: addrWidth, scalar: false),
        (name: 'rd_pointer', type: 'pointer', width: addrWidth, scalar: false),
        (name: 'full_state', type: 'bit', width: 1, scalar: true),
        if (generateOccupancy)
          (
            name: 'occupancy_state',
            type: 'count_type',
            width: occupancyWidth,
            scalar: false
          ),
      ],
    )}
  void tick() {
    bit clock=clk.read(), previous=old_clock; old_clock=clock;
    if(clock==sc_dt::SC_LOGIC_0) return;
    if(!known(clock) || !known(previous))
      SC_REPORT_FATAL("$className","FIFO requires known clock transitions");
    if(previous!=sc_dt::SC_LOGIC_0) return;
    bit rst=reset.read(), we=writeEnable.read(), re=readEnable.read();
    if(!known(rst) || !known(we) || !known(re))
      SC_REPORT_FATAL("$className","FIFO requires known controls");
    if(rst==sc_dt::SC_LOGIC_1) {
      wr_pointer=pointer(0); rd_pointer=pointer(0); full_state=bit(false);
      ${generateOccupancy ? 'occupancy_state=count_type(0);' : ''}
      for(int i=0;i<$depth;++i) { words[i]=word(0); present[i]=true; }
    } else {
      if(!wr_pointer.is_01() || !rd_pointer.is_01() || !known(full_state))
        SC_REPORT_FATAL("$className","FIFO control state must be known");
      std::uint64_t wr=wr_pointer.to_uint64(), rd=rd_pointer.to_uint64();
      if(wr >= $depth || rd >= $depth)
        SC_REPORT_FATAL("$className","FIFO pointer is out of range");
      bool w=we==sc_dt::SC_LOGIC_1, r=re==sc_dt::SC_LOGIC_1;
      bool was_full=full_state==sc_dt::SC_LOGIC_1;
      bool was_empty=wr==rd && !was_full;
      bool bypass=${generateBypass ? 'was_empty && w && r' : 'false'};
      if(w && !bypass) { words[wr]=writeData.read(); present[wr]=true; }
      if(!bypass) {
        if(w) wr_pointer=pointer(wr==$depth-1 ? 0 : wr+1);
        if(r) rd_pointer=pointer(rd==$depth-1 ? 0 : rd+1);
      }
      full_state=bit((was_full && w==r) ||
          (rd==(wr==$depth-1 ? 0 : wr+1) && w && !r));
      ${generateOccupancy ? '''
      if(!occupancy_state.is_01())
        SC_REPORT_FATAL("$className","FIFO occupancy must be known");
      std::uint64_t occ=occupancy_state.to_uint64();
      if(w && !r) occupancy_state=count_type(occ+1);
      if(!w && r) occupancy_state=count_type(occ-1);
      ''' : ''}
    }
    changed.notify(sc_core::SC_ZERO_TIME);
  }
  void drive() {
    bit we=writeEnable.read(), re=readEnable.read();
    bit is_empty=equal(wr_pointer,rd_pointer) & ~full_state;
    full.write(full_state); empty.write(is_empty);
    canEnqueue.write(~full_state | (re & ~is_empty));
    outputValid.write(~is_empty | ${generateBypass ? 'we' : 'bit(false)'});
    slotReleased.write(re & ~is_empty);
    ${generateError ? 'error.write((full_state & we & ~re) | (is_empty & re${generateBypass ? ' & ~we' : ''}));' : ''}
    ${generateOccupancy ? 'occupancy.write(${occupancyWidth == 1 ? 'bit(occupancy_state.get_bit(0))' : 'occupancy_state'});' : ''}
    word value(0), absent(sc_dt::SC_LOGIC_Z);
    for(int i=$depth-1;i>=0;--i)
      value=choose(equal(rd_pointer,pointer(i)),present[i] ? words[i] : absent,value);
    readData.write(${generateBypass ? 'choose(is_empty & we,writeData.read(),value)' : 'value'});
  }
  SC_CTOR($className) {
    SC_METHOD(tick); sensitive << clk; dont_initialize();
    SC_METHOD(drive); sensitive << changed << writeEnable << readEnable << writeData;
  }
};
''';
  }
}
