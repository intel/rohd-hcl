// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// write_back_cache_model_backends.dart
// Port description, SystemVerilog and SystemC backends of the WriteBackCache
// model.
//
// 2026 December 30
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

// ROHD's sanitizer also rejects SystemVerilog keywords.
// ignore: implementation_imports
import 'package:rohd/src/utilities/sanitizer.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';
import 'package:rohd_hcl/src/memory/behavioral/systemc_two_state_adapter.dart';
import 'package:rohd_hcl/src/memory/cache/write_back_cache.dart';

/// Frozen configuration and ports of a `WriteBackCache` model.
///
/// Payloads are packed: the request, response, and store request cross the
/// boundary as the packed bits of their structures, with the first field in
/// the low bits.
class WriteBackCacheModelDescription implements ComponentModelDescription {
  /// Number of sets; a power of two.
  final int setCount;

  /// Number of words in each set.
  final int waysPerSet;

  /// Width of word addresses.
  final int addrWidth;

  /// Width of each packed word.
  final int dataWidth;

  /// Width of the packed request context.
  final int contextWidth;

  /// Whether requests for other words are accepted during a read miss.
  final bool hitUnderMiss;

  /// When changed words are written back in the background.
  final CacheWriteBackSchedule writeBack;

  /// Creates validated cache geometry.
  WriteBackCacheModelDescription({
    required this.setCount,
    required this.waysPerSet,
    required this.addrWidth,
    required this.dataWidth,
    required this.contextWidth,
    required this.hitUnderMiss,
    required this.writeBack,
  }) {
    if (setCount < 1 ||
        (setCount & (setCount - 1)) != 0 ||
        waysPerSet < 1 ||
        addrWidth <= (setCount - 1).bitLength ||
        addrWidth > 64 ||
        dataWidth < 1 ||
        contextWidth < 1) {
      throw ArgumentError('Invalid write-back cache model geometry.');
    }
  }

  @override
  String get kind => 'writeBackCache';

  /// Width of the packed request: write, address, word, and context.
  int get requestWidth => 1 + addrWidth + dataWidth + contextWidth;

  /// Width of the packed response: word and context.
  int get responseWidth => dataWidth + contextWidth;

  /// Width of the packed store request: write, address, and word.
  int get storeRequestWidth => 1 + addrWidth + dataWidth;

  @override
  Map<String, int> get inputPorts => Map.unmodifiable({
        'clk': 1,
        'reset': 1,
        'requestOffer': 1,
        'requestPayload': requestWidth,
        'responseService': 1,
        'storeRequestService': 1,
        'storeResponseOffer': 1,
        'storeResponsePayload': dataWidth,
      });

  @override
  Map<String, int> get outputPorts => Map.unmodifiable({
        'requestAccepted': 1,
        'responseAvailable': 1,
        'storeRequestAvailable': 1,
        'storeResponseCanAccept': 1,
        'idle': 1,
        'unexpectedStoreResponse': 1,
        'responseData': responseWidth,
        'storeRequestData': storeRequestWidth,
      });

  /// What the cache does on the next edge, as assignments that read the same
  /// in SystemVerilog and C++.
  ///
  /// Each backend declares these names as two-state flags and integers and
  /// first sets the sampled controls, `set`, `miss_set`, `hit`, and
  /// `hit_way`. The assignments mirror `WriteBackCacheModel`.
  String get _decisions {
    final w = waysPerSet;
    final sameWord = hitUnderMiss ? 'address == miss_address' : '1';
    final quiet = switch (writeBack) {
      CacheWriteBackSchedule.whenStoreFree => '1',
      CacheWriteBackSchedule.whenQuiet => '(!offer && !miss_pending)',
    };
    return '''
response_free = !rsp_valid || response_taken;
can_accept = store_busy && (!store_reading || response_free);
store_accepted = store_offer && can_accept;
read_done = store_accepted && store_reading;
store_free = (!store_valid && !store_busy) || store_accepted;
allocates = offer && is_write && !hit;
scanning = !read_done && !allocates;
slot_set = read_done ? miss_set : allocates ? set : scan_set;
slot_way = scanning ? scan_way : next_way[slot_set];
slot = slot_set * $w + slot_way;
hit_slot = set * $w + hit_way;
slot_dirty = dirty[slot];
replaces_dirty = valid_slots[slot] && slot_dirty;
blocked = read_done || (miss_pending && ($sameWord));
accepted = offer && !blocked && (hit ? response_free
    : is_write ? response_free && (!replaces_dirty || store_free)
    : store_free && !miss_pending);
read_miss = accepted && !is_write && !hit;
writes = accepted && is_write;
write_miss = writes && !hit;
cleans = scanning && slot_dirty && store_free && !read_miss && $quiet;
advance = scanning && (!slot_dirty || cleans);
store_load = read_miss || cleans ||
    ((write_miss || read_done) && replaces_dirty);
response_load = read_done || (accepted && (hit || is_write));
update_slot = hit ? hit_slot : slot;''';
  }

  static const _flags = [
    'controls_known',
    'offer',
    'is_write',
    'response_taken',
    'store_taken',
    'store_offer',
    'hit',
    'response_free',
    'can_accept',
    'store_accepted',
    'read_done',
    'store_free',
    'allocates',
    'scanning',
    'slot_dirty',
    'replaces_dirty',
    'blocked',
    'accepted',
    'read_miss',
    'writes',
    'write_miss',
    'cleans',
    'advance',
    'store_load',
    'response_load',
  ];

  static const _integers = [
    'set',
    'miss_set',
    'hit_way',
    'slot_set',
    'slot_way',
    'slot',
    'hit_slot',
    'update_slot',
  ];
}

String _indent(String text, int spaces) =>
    text.split('\n').map((line) => '${' ' * spaces}$line').join('\n');

/// Simulation-only SystemVerilog backend of `WriteBackCacheModel`.
///
/// State and outputs follow the Dart model, including unknown state before
/// the first reset and after an unknown clock, reset, or control that
/// matters.
class WriteBackCacheModelVerilog implements ComponentModelVerilog {
  /// Cache geometry and ports.
  final WriteBackCacheModelDescription description;

  /// Creates a backend for [description].
  const WriteBackCacheModelVerilog(this.description);

  @override
  String generateModelSystemVerilog({required String moduleName}) {
    if (!Sanitizer.isSanitary(moduleName)) {
      throw ArgumentError.value(
          moduleName, 'moduleName', 'Invalid identifier.');
    }
    final d = description;
    final sets = d.setCount;
    final ways = d.waysPerSet;
    final slots = sets * ways;
    final aw = d.addrWidth;
    final dw = d.dataWidth;
    final cw = d.contextWidth;
    String range(int width) => '[${width - 1}:0]';
    final zeroWord = "{$dw{1'b0}}";
    return '''
module $moduleName (
  input logic clk, reset, requestOffer, responseService,
  input logic storeRequestService, storeResponseOffer,
  input logic ${range(d.requestWidth)} requestPayload,
  input logic ${range(dw)} storeResponsePayload,
  output logic requestAccepted, responseAvailable, storeRequestAvailable,
  output logic storeResponseCanAccept, idle, unexpectedStoreResponse,
  output logic ${range(d.responseWidth)} responseData,
  output logic ${range(d.storeRequestWidth)} storeRequestData
);
  logic known_state = 1'b0;
  logic ${range(aw)} tags [0:${slots - 1}];
  logic ${range(dw)} words [0:${slots - 1}];
  logic ${range(slots)} valid_slots, dirty;
  integer next_way [0:${sets - 1}];
  integer scan_set, scan_way;
  logic rsp_valid;
  logic ${range(dw)} rsp_data;
  logic ${range(cw)} rsp_context;
  logic store_valid, store_busy, store_reading, store_write;
  logic ${range(aw)} store_address;
  logic ${range(dw)} store_data;
  logic miss_pending;
  logic ${range(aw)} miss_address;
  logic ${range(cw)} miss_context;

  logic ${WriteBackCacheModelDescription._flags.join(', ')};
  integer ${WriteBackCacheModelDescription._integers.join(', ')};
  logic ${range(aw)} address;
  wire ${range(dw)} request_data = requestPayload[${aw + dw}:${aw + 1}];
  wire ${range(cw)} request_context =
      requestPayload[${d.requestWidth - 1}:${aw + dw + 1}];

  always @* begin
    offer = requestOffer === 1'b1;
    is_write = offer && requestPayload[0] === 1'b1;
    address = offer ? requestPayload[$aw:1] : {$aw{1'b0}};
    response_taken = rsp_valid && responseService === 1'b1;
    store_taken = store_valid && storeRequestService === 1'b1;
    store_offer = storeResponseOffer === 1'b1;
    controls_known = known_state && !\$isunknown(requestOffer) &&
        !\$isunknown(storeResponseOffer) &&
        !(offer && \$isunknown(requestPayload[$aw:0])) &&
        !(rsp_valid && \$isunknown(responseService)) &&
        !(store_valid && \$isunknown(storeRequestService));
    if (!controls_known)
      address = {$aw{1'b0}};
    set = address % $sets;
    miss_set = miss_address % $sets;
    hit = 1'b0;
    hit_way = 0;
    if (offer && controls_known)
      for (integer w = 0; w < $ways; w = w + 1)
        if (!hit && valid_slots[set * $ways + w] &&
            tags[set * $ways + w] == address / $sets) begin
          hit = 1'b1;
          hit_way = w;
        end
${_indent(d._decisions, 4)}

    if (!known_state) begin
      responseAvailable = 1'bx;
      responseData = 'x;
      storeRequestAvailable = 1'bx;
      storeRequestData = 'x;
      idle = 1'bx;
    end else begin
      responseAvailable = rsp_valid;
      responseData = {rsp_context, rsp_data};
      storeRequestAvailable = store_valid;
      storeRequestData = {store_data, store_address, store_write};
      idle = !rsp_valid && !store_valid && !store_busy && !miss_pending &&
          dirty == 0;
    end
    if (!controls_known) begin
      requestAccepted = 1'bx;
      storeResponseCanAccept = 1'bx;
      unexpectedStoreResponse = 1'bx;
    end else begin
      requestAccepted = accepted;
      storeResponseCanAccept = can_accept;
      unexpectedStoreResponse = store_offer && !store_busy;
    end
  end

  logic clk_previous = 1'bx;
  always @(clk) begin
    if (\$isunknown(clk) || \$isunknown(clk_previous))
      known_state <= 1'b0;
    else if (clk_previous === 1'b0 && clk === 1'b1) begin
      if (\$isunknown(reset))
        known_state <= 1'b0;
      else if (reset) begin
        for (integer i = 0; i < $slots; i = i + 1) begin
          tags[i] <= '0;
          words[i] <= '0;
        end
        valid_slots <= '0;
        dirty <= '0;
        for (integer i = 0; i < $sets; i = i + 1)
          next_way[i] <= 0;
        scan_set <= 0;
        scan_way <= 0;
        rsp_valid <= 1'b0;
        rsp_data <= '0;
        rsp_context <= '0;
        store_valid <= 1'b0;
        store_busy <= 1'b0;
        store_reading <= 1'b0;
        store_write <= 1'b0;
        store_address <= '0;
        store_data <= '0;
        miss_pending <= 1'b0;
        miss_address <= '0;
        miss_context <= '0;
        known_state <= 1'b1;
      end else if (known_state) begin
        if (!controls_known)
          known_state <= 1'b0;
        else begin
          // A written word stays changed even when the same edge sends its
          // previous value to the store: the later assignment wins.
          if (cleans)
            dirty[slot] <= 1'b0;
          if (read_done) begin
            tags[slot] <= miss_address / $sets;
            words[slot] <= storeResponsePayload;
            valid_slots[slot] <= 1'b1;
            dirty[slot] <= 1'b0;
          end else if (writes) begin
            tags[update_slot] <= address / $sets;
            words[update_slot] <= request_data;
            valid_slots[update_slot] <= 1'b1;
            dirty[update_slot] <= 1'b1;
          end
          if (read_done || write_miss)
            next_way[slot_set] <= slot_way == ${ways - 1} ? 0 : slot_way + 1;
          if (advance) begin
            if (scan_way == ${ways - 1}) begin
              scan_way <= 0;
              scan_set <= scan_set == ${sets - 1} ? 0 : scan_set + 1;
            end else
              scan_way <= scan_way + 1;
          end
          if (response_load) begin
            rsp_data <= read_done ? storeResponsePayload
                : is_write ? $zeroWord : words[hit_slot];
            rsp_context <= read_done ? miss_context : request_context;
          end
          rsp_valid <= response_load || (rsp_valid && !response_taken);
          store_busy <= (store_valid && store_taken) ||
              (store_busy && !store_accepted);
          store_valid <= store_load || (store_valid && !store_taken);
          if (store_load) begin
            store_reading <= read_miss;
            store_write <= !read_miss;
            store_address <= read_miss ? address
                : tags[slot] * $sets + slot_set;
            store_data <= read_miss ? $zeroWord : words[slot];
          end
          miss_pending <= read_miss || (miss_pending && !read_done);
          if (read_miss) begin
            miss_address <= address;
            miss_context <= request_context;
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

/// SystemC backend of `WriteBackCacheModel`.
///
/// The four-state core mirrors the Dart model: state is unknown until a
/// clock edge samples reset high, and an unknown clock, reset, or control
/// that matters makes every output unknown until the next reset. Two-state
/// ports wrap the core with [generateTwoStateSystemCAdapter]; `responseData`
/// and `storeRequestData` are don't-cares while nothing is offered.
class WriteBackCacheModelSystemC implements ComponentModel {
  @override
  final WriteBackCacheModelDescription description;

  /// Creates a backend for [description].
  const WriteBackCacheModelSystemC(this.description);

  @override
  String generateSystemC({
    required String className,
    SystemCModelOptions options = const SystemCModelOptions(),
  }) {
    if (!Sanitizer.isSanitary(className)) {
      throw ArgumentError.value(className, 'className', 'Invalid identifier.');
    }
    final d = description;
    if (options.portType == SystemCModelPortType.twoState) {
      final core = '${className}__RohdHclWriteBackCacheCore';
      return generateTwoStateSystemCAdapter(
        className: className,
        coreClassName: core,
        coreSource: generateSystemC(className: core),
        inputPorts: d.inputPorts,
        outputPorts: d.outputPorts,
        options: options,
        qualifiedBy: const {
          'responseData': 'responseAvailable',
          'storeRequestData': 'storeRequestAvailable',
        },
      );
    }
    final sets = d.setCount;
    final ways = d.waysPerSet;
    final slots = sets * ways;
    final aw = d.addrWidth;
    final dw = d.dataWidth;
    final cw = d.contextWidth;
    String vector(int width) => 'sc_dt::sc_lv<$width>';
    String port(int width) => width == 1 ? 'sc_dt::sc_logic' : vector(width);
    String unknown(int width) => '${port(width)}(sc_dt::SC_LOGIC_X)';
    final storeWord = dw == 1
        ? 'word store_word; store_word[0]=storeResponsePayload.read();'
        : 'word store_word=storeResponsePayload.read();';
    return '''
#pragma once
#include <systemc>
#include <array>
#include <cstdint>

SC_MODULE($className) {
  using bit=sc_dt::sc_logic;
  using word=${vector(dw)};
  using context=${vector(cw)};
  sc_core::sc_in<bit> clk{"clk"}, reset{"reset"}, requestOffer{"requestOffer"},
      responseService{"responseService"},
      storeRequestService{"storeRequestService"},
      storeResponseOffer{"storeResponseOffer"};
  sc_core::sc_in<${vector(d.requestWidth)}> requestPayload{"requestPayload"};
  sc_core::sc_in<${port(dw)}> storeResponsePayload{"storeResponsePayload"};
  sc_core::sc_out<bit> requestAccepted{"requestAccepted"},
      responseAvailable{"responseAvailable"},
      storeRequestAvailable{"storeRequestAvailable"},
      storeResponseCanAccept{"storeResponseCanAccept"}, idle{"idle"},
      unexpectedStoreResponse{"unexpectedStoreResponse"};
  sc_core::sc_out<${vector(d.responseWidth)}> responseData{"responseData"};
  sc_core::sc_out<${vector(d.storeRequestWidth)}> storeRequestData{"storeRequestData"};

  bool known_state=false;
  std::array<std::uint64_t,$slots> tags{};
  std::array<word,$slots> words;
  std::array<bool,$slots> valid_slots{}, dirty{};
  std::array<int,$sets> next_way{};
  int scan_set=0, scan_way=0, dirty_count=0;
  bool rsp_valid=false;
  word rsp_data;
  context rsp_context;
  bool store_valid=false, store_busy=false, store_reading=false,
      store_write=false;
  std::uint64_t store_address=0;
  word store_data;
  bool miss_pending=false;
  std::uint64_t miss_address=0;
  context miss_context;
  bit old_clock{sc_dt::SC_LOGIC_X};
  sc_core::sc_event changed;

  bool ${WriteBackCacheModelDescription._flags.join(', ')};
  int ${WriteBackCacheModelDescription._integers.join(', ')};
  std::uint64_t address;

  void decide() {
    bit offer_bit=requestOffer.read(), store_bit=storeResponseOffer.read();
    auto request=requestPayload.read();
    offer=offer_bit==sc_dt::SC_LOGIC_1;
    store_offer=store_bit==sc_dt::SC_LOGIC_1;
    controls_known=known_state && offer_bit.is_01() && store_bit.is_01();
    is_write=false; address=0;
    if(offer) {
      if(!request.range($aw,0).is_01()) controls_known=false;
      else {
        is_write=request[0]==sc_dt::SC_LOGIC_1;
        address=request.range($aw,1).to_uint64();
      }
    }
    response_taken=false;
    if(rsp_valid) {
      bit taken=responseService.read();
      if(!taken.is_01()) controls_known=false;
      else response_taken=taken==sc_dt::SC_LOGIC_1;
    }
    store_taken=false;
    if(store_valid) {
      bit taken=storeRequestService.read();
      if(!taken.is_01()) controls_known=false;
      else store_taken=taken==sc_dt::SC_LOGIC_1;
    }
    set=int(address % $sets);
    miss_set=int(miss_address % $sets);
    hit=false; hit_way=0;
    if(offer && controls_known)
      for(int w=0;w<$ways;++w)
        if(valid_slots[set*$ways+w] && tags[set*$ways+w]==address/$sets) {
          hit=true; hit_way=w; break;
        }
${_indent(d._decisions, 4)}
  }
  void set_dirty(int index, bool value) {
    if(dirty[index]!=value) { dirty[index]=value; dirty_count+=value ? 1 : -1; }
  }
  void reset_state() {
    tags.fill(0); valid_slots.fill(false); dirty.fill(false);
    for(auto& stored : words) stored=word(0);
    next_way.fill(0);
    scan_set=0; scan_way=0; dirty_count=0;
    rsp_valid=false; rsp_data=word(0); rsp_context=context(0);
    store_valid=false; store_busy=false; store_reading=false;
    store_write=false; store_address=0; store_data=word(0);
    miss_pending=false; miss_address=0; miss_context=context(0);
    known_state=true;
  }
  // Commits the decisions, which were made from the state before this edge.
  void commit() {
    auto request=requestPayload.read();
    word request_data=request.range(${aw + dw},${aw + 1});
    context request_context=request.range(${d.requestWidth - 1},${aw + dw + 1});
    $storeWord
    word slot_word=words[slot], hit_word=words[hit_slot];
    std::uint64_t slot_tag=tags[slot];
    if(cleans) set_dirty(slot, false);
    if(read_done) {
      tags[slot]=miss_address/$sets; words[slot]=store_word;
      valid_slots[slot]=true; set_dirty(slot, false);
    } else if(writes) {
      tags[update_slot]=address/$sets; words[update_slot]=request_data;
      valid_slots[update_slot]=true; set_dirty(update_slot, true);
    }
    if(read_done || write_miss)
      next_way[slot_set]=slot_way==${ways - 1} ? 0 : slot_way+1;
    if(advance) {
      if(scan_way==${ways - 1}) {
        scan_way=0; scan_set=scan_set==${sets - 1} ? 0 : scan_set+1;
      } else ++scan_way;
    }
    if(response_load) {
      rsp_data=read_done ? store_word : is_write ? word(0) : hit_word;
      rsp_context=read_done ? miss_context : request_context;
    }
    rsp_valid=response_load || (rsp_valid && !response_taken);
    store_busy=(store_valid && store_taken) || (store_busy && !store_accepted);
    store_valid=store_load || (store_valid && !store_taken);
    if(store_load) {
      store_reading=read_miss; store_write=!read_miss;
      store_address=read_miss ? address : slot_tag*$sets+slot_set;
      store_data=read_miss ? word(0) : slot_word;
    }
    miss_pending=read_miss || (miss_pending && !read_done);
    if(read_miss) { miss_address=address; miss_context=request_context; }
  }
  void tick() {
    bit clock=clk.read(), previous=old_clock; old_clock=clock;
    if(!clock.is_01() || !previous.is_01()) known_state=false;
    else if(previous==sc_dt::SC_LOGIC_0 && clock==sc_dt::SC_LOGIC_1) {
      bit rst=reset.read();
      if(!rst.is_01()) known_state=false;
      else if(rst==sc_dt::SC_LOGIC_1) reset_state();
      else if(known_state) {
        decide();
        if(controls_known) commit(); else known_state=false;
      }
    } else return;
    changed.notify(sc_core::SC_ZERO_TIME);
  }
  void drive() {
    decide();
    if(!known_state) {
      responseAvailable.write(bit(sc_dt::SC_LOGIC_X));
      responseData.write(${unknown(d.responseWidth)});
      storeRequestAvailable.write(bit(sc_dt::SC_LOGIC_X));
      storeRequestData.write(${unknown(d.storeRequestWidth)});
      idle.write(bit(sc_dt::SC_LOGIC_X));
    } else {
      ${vector(d.responseWidth)} response;
      response.range(${dw - 1},0)=rsp_data;
      response.range(${d.responseWidth - 1},$dw)=rsp_context;
      ${vector(d.storeRequestWidth)} store;
      store[0]=bit(store_write);
      store.range($aw,1)=${vector(aw)}(store_address);
      store.range(${d.storeRequestWidth - 1},${aw + 1})=store_data;
      responseAvailable.write(bit(rsp_valid));
      responseData.write(response);
      storeRequestAvailable.write(bit(store_valid));
      storeRequestData.write(store);
      idle.write(bit(!rsp_valid && !store_valid && !store_busy &&
          !miss_pending && dirty_count==0));
    }
    if(!controls_known) {
      requestAccepted.write(bit(sc_dt::SC_LOGIC_X));
      storeResponseCanAccept.write(bit(sc_dt::SC_LOGIC_X));
      unexpectedStoreResponse.write(bit(sc_dt::SC_LOGIC_X));
    } else {
      requestAccepted.write(bit(accepted));
      storeResponseCanAccept.write(bit(can_accept));
      unexpectedStoreResponse.write(bit(store_offer && !store_busy));
    }
  }
  SC_CTOR($className) {
    for(auto& stored : words) stored=word(0);
    rsp_data=word(0); rsp_context=context(0); store_data=word(0);
    miss_context=context(0);
    SC_METHOD(tick); sensitive << clk; dont_initialize();
    SC_METHOD(drive);
    sensitive << changed << requestOffer << requestPayload << responseService
        << storeRequestService << storeResponseOffer;
  }
};
''';
  }
}
