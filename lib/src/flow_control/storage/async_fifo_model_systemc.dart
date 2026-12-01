// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// async_fifo_model_systemc.dart
// Standalone dual-clock FIFO SystemC model.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

// ROHD's sanitizer also rejects SystemVerilog keywords.
// ignore: implementation_imports
import 'package:rohd/src/utilities/sanitizer.dart';
import 'package:rohd_hcl/src/flow_control/storage/fifo_systemc_image.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';

/// Legacy name for [AsyncFifoModelSystemC].
@Deprecated('Use AsyncFifoModelSystemC instead.')
typedef BehavioralAsyncFifoSystemC = AsyncFifoModelSystemC;

/// Four-state SystemC model for a model-backed asynchronous FIFO.
class AsyncFifoModelSystemC
    implements BehavioralModel, BehavioralModelDescription {
  /// Portable FIFO configuration identity.
  final String identity;

  /// FIFO capacity.
  final int depth;

  /// Payload width.
  final int dataWidth;

  /// Number of synchronization stages in each direction.
  final int syncStages;

  /// Creates a model from the FIFO's existing configuration.
  const AsyncFifoModelSystemC({
    required this.identity,
    required this.depth,
    required this.dataWidth,
    required this.syncStages,
  });

  @override
  BehavioralModelDescription get description => this;

  @override
  String get kind => 'asyncFifo';

  @override
  Map<String, int> get inputPorts => {
        'writeClk': 1,
        'readClk': 1,
        'writeReset': 1,
        'readReset': 1,
        'writeEnable': 1,
        'readEnable': 1,
        'writeData': dataWidth,
      };

  @override
  Map<String, int> get outputPorts =>
      {'readData': dataWidth, 'full': 1, 'empty': 1};

  @override
  String generateSystemC({
    required String className,
    SystemCModelOptions options = const SystemCModelOptions(),
  }) {
    if (!Sanitizer.isSanitary(className)) {
      throw ArgumentError.value(className, 'className', 'Invalid identifier.');
    }
    if (depth < 2 ||
        depth & (depth - 1) != 0 ||
        dataWidth < 1 ||
        syncStages < 2 ||
        !RegExp(r'^[A-Za-z0-9_=-]+$').hasMatch(identity)) {
      throw ArgumentError(
          'Invalid behavioral asynchronous FIFO configuration.');
    }
    if (options.portType != SystemCModelPortType.fourState) {
      throw UnsupportedError('Standalone FIFO SystemC uses four-state ports.');
    }
    final addressWidth = (depth - 1).bitLength;
    final pointerWidth = addressWidth + 1;
    final registers = [
      for (final name in ['wr_gray', 'wr_binary', 'rd_gray', 'rd_binary'])
        (name: name, type: 'pointer', width: pointerWidth, scalar: false),
      for (var i = 0; i < syncStages; i++)
        (
          name: 'wr_sync_$i',
          type: 'pointer',
          width: pointerWidth,
          scalar: false
        ),
      for (var i = 0; i < syncStages; i++)
        (
          name: 'rd_sync_$i',
          type: 'pointer',
          width: pointerWidth,
          scalar: false
        ),
    ];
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
  using address_type=sc_dt::sc_lv<$addressWidth>;
  using pointer=sc_dt::sc_lv<$pointerWidth>;
  sc_core::sc_in<bit> writeClk{"writeClk"}, readClk{"readClk"},
      writeReset{"writeReset"}, readReset{"readReset"},
      writeEnable{"writeEnable"}, readEnable{"readEnable"};
  sc_core::sc_in<word> writeData{"writeData"};
  sc_core::sc_out<word> readData{"readData"};
  sc_core::sc_out<bit> full{"full"}, empty{"empty"};
  std::array<word,$depth> words;
  std::array<bool,$depth> present{};
  ${registers.map((r) => 'pointer ${r.name}{sc_dt::SC_LOGIC_X};').join('\n  ')}
  bit old_write_clock{sc_dt::SC_LOGIC_X}, old_read_clock{sc_dt::SC_LOGIC_X};
  sc_core::sc_event changed;
${fifoSystemCImageHelpers(
      identity: identity,
      depth: depth,
      dataWidth: dataWidth,
      addressWidth: addressWidth,
      clocks: [
        (name: 'writeClk', previous: 'old_write_clock'),
        (name: 'readClk', previous: 'old_read_clock'),
      ],
      registers: registers,
    )}
  bit full_value() const {
    pointer inverted=rd_sync_${syncStages - 1};
    inverted[$addressWidth]=~bit(inverted[$addressWidth]);
    inverted[${addressWidth - 1}]=~bit(inverted[${addressWidth - 1}]);
    return equal(wr_gray,inverted);
  }
  bit empty_value() const { return equal(rd_gray,wr_sync_${syncStages - 1}); }
  static pointer normalize_pointer(pointer value) {
    for(int i=0;i<$pointerWidth;++i)
      if(bit(value[i])==sc_dt::SC_LOGIC_Z) value[i]=sc_dt::SC_LOGIC_X;
    return value;
  }
  void tick() {
    bit wc=writeClk.read(), rc=readClk.read();
    bit old_wc=old_write_clock, old_rc=old_read_clock;
    old_write_clock=wc; old_read_clock=rc;
    if(!known(wc) || !known(rc) ||
       (wc==sc_dt::SC_LOGIC_1 && !known(old_wc)) ||
       (rc==sc_dt::SC_LOGIC_1 && !known(old_rc)))
      SC_REPORT_FATAL("$className","Async FIFO requires known clock transitions");
    bool write_edge=old_wc==sc_dt::SC_LOGIC_0 && wc==sc_dt::SC_LOGIC_1;
    bool read_edge=old_rc==sc_dt::SC_LOGIC_0 && rc==sc_dt::SC_LOGIC_1;
    if(!write_edge && !read_edge) return;
    pointer previous_wr=wr_gray, previous_rd=rd_gray;
    bit was_full=full_value(), was_empty=empty_value();
    if(write_edge) {
      bit rst=writeReset.read(), en=writeEnable.read();
      if(!known(rst) || !known(en))
        SC_REPORT_FATAL("$className","Async FIFO requires known write controls");
      if(rst==sc_dt::SC_LOGIC_1) {
        wr_gray=pointer(0); wr_binary=pointer(0);
        ${List.generate(syncStages, (i) => 'rd_sync_$i=pointer(0);').join('\n        ')}
        for(int i=0;i<$depth;++i) { words[i]=word(0); present[i]=true; }
      } else {
        if(!wr_binary.is_01() || !wr_gray.is_01() || !known(was_full))
          SC_REPORT_FATAL("$className","Async FIFO write state must be known");
        bool transfer=en==sc_dt::SC_LOGIC_1 && was_full==sc_dt::SC_LOGIC_0;
        if(transfer) {
          address_type address=wr_binary.range(${addressWidth - 1},0);
          auto index=address.to_uint64();
          words[index]=writeData.read(); present[index]=true;
        }
        sc_dt::sc_biguint<$pointerWidth> next(wr_binary);
        if(transfer) ++next;
        wr_binary=pointer(next);
        wr_gray=pointer(next ^ (next >> 1));
        ${List.generate(syncStages - 1, (i) {
      final index = syncStages - i - 1;
      return 'rd_sync_$index=normalize_pointer(rd_sync_${index - 1});';
    }).join('\n        ')}
        rd_sync_0=normalize_pointer(previous_rd);
      }
    }
    if(read_edge) {
      bit rst=readReset.read(), en=readEnable.read();
      if(!known(rst) || !known(en))
        SC_REPORT_FATAL("$className","Async FIFO requires known read controls");
      if(rst==sc_dt::SC_LOGIC_1) {
        rd_gray=pointer(0); rd_binary=pointer(0);
        ${List.generate(syncStages, (i) => 'wr_sync_$i=pointer(0);').join('\n        ')}
      } else {
        if(!rd_binary.is_01() || !rd_gray.is_01() || !known(was_empty))
          SC_REPORT_FATAL("$className","Async FIFO read state must be known");
        bool transfer=en==sc_dt::SC_LOGIC_1 && was_empty==sc_dt::SC_LOGIC_0;
        sc_dt::sc_biguint<$pointerWidth> next(rd_binary);
        if(transfer) ++next;
        rd_binary=pointer(next);
        rd_gray=pointer(next ^ (next >> 1));
        ${List.generate(syncStages - 1, (i) {
      final index = syncStages - i - 1;
      return 'wr_sync_$index=normalize_pointer(wr_sync_${index - 1});';
    }).join('\n        ')}
        wr_sync_0=normalize_pointer(previous_wr);
      }
    }
    changed.notify(sc_core::SC_ZERO_TIME);
  }
  void drive() {
    full.write(full_value()); empty.write(empty_value());
    address_type address=rd_binary.range(${addressWidth - 1},0);
    word value(0), absent(sc_dt::SC_LOGIC_Z);
    for(int i=$depth-1;i>=0;--i)
      value=choose(equal(address,address_type(i)),present[i] ? words[i] : absent,value);
    readData.write(value);
  }
  SC_CTOR($className) {
    SC_METHOD(tick); sensitive << writeClk << readClk; dont_initialize();
    SC_METHOD(drive); sensitive << changed;
  }
};
''';
  }
}
