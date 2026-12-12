// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// shared_storage_queue_model_systemc.dart
// Port description and SystemC backend of the SharedStorageQueue model.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

// ROHD's sanitizer also rejects SystemVerilog keywords.
// ignore: implementation_imports
import 'package:rohd/src/utilities/sanitizer.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';
import 'package:rohd_hcl/src/memory/behavioral/systemc_two_state_adapter.dart';

/// Frozen configuration and ports of a base `SharedStorageQueue` model.
///
/// Payloads are packed: a structured payload crosses the boundary as its
/// packed bits.
class SharedStorageQueueModelDescription implements ComponentModelDescription {
  /// Number of independent channels.
  final int numChannels;

  /// Number of shared entries.
  final int entryCount;

  /// Width of entry indices.
  final int indexWidth;

  /// Width of `pushChannel` and `popChannel`.
  final int channelWidth;

  /// Width of the packed payload.
  final int dataWidth;

  /// Whether the queue exposes its `full` output.
  final bool generateFull;

  /// Whether the queue exposes its `empty` output.
  final bool generateEmpty;

  /// Creates validated queue geometry.
  SharedStorageQueueModelDescription({
    required this.numChannels,
    required this.entryCount,
    required this.indexWidth,
    required this.channelWidth,
    required this.dataWidth,
    required this.generateFull,
    required this.generateEmpty,
  }) {
    if (numChannels < 1 ||
        entryCount < 2 ||
        indexWidth < 1 ||
        indexWidth > 32 ||
        entryCount > (1 << indexWidth) ||
        channelWidth < 1 ||
        channelWidth > 64 ||
        BigInt.from(numChannels) > (BigInt.one << channelWidth) ||
        dataWidth < 1) {
      throw ArgumentError('Invalid shared storage queue model geometry.');
    }
  }

  @override
  String get kind => 'sharedStorageQueue';

  /// Width of each channel's occupancy count, which reaches `1 << indexWidth`.
  int get occupancyWidth => indexWidth + 1;

  @override
  Map<String, int> get inputPorts => Map.unmodifiable({
        'clk': 1,
        'reset': 1,
        'push': 1,
        'pushChannel': channelWidth,
        'pushData': dataWidth,
        'pop': 1,
        'channelEnable': numChannels,
      });

  @override
  Map<String, int> get outputPorts => Map.unmodifiable({
        'pushIndex': indexWidth,
        'popChannel': channelWidth,
        'popData': dataWidth,
        'popIndex': indexWidth,
        'popValid': 1,
        'occupiedChannels': numChannels,
        if (generateFull) 'full': 1,
        if (generateEmpty) 'empty': 1,
      });
}

/// SystemC backend of the base `SharedStorageQueueModel`.
///
/// The four-state core mirrors the Dart model: state is unknown until a
/// clock edge samples reset high, and an unknown clock, reset or control, a
/// pop without a grant, or a push to a channel at or above the channel
/// count makes every output unknown until the next reset. Pushing with no
/// free entry or releasing an entry while all are free is reported with
/// `SC_REPORT_ERROR`, where the Dart model reports through `onError`.
/// Two-state ports wrap the core with [generateTwoStateSystemCAdapter];
/// `popIndex` and `popData` are don't-cares while `popValid` is low.
class SharedStorageQueueModelSystemC implements ComponentModel {
  @override
  final SharedStorageQueueModelDescription description;

  /// Creates a backend for [description].
  const SharedStorageQueueModelSystemC(this.description);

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
      final core = '${className}__RohdHclSharedStorageQueueCore';
      return generateTwoStateSystemCAdapter(
        className: className,
        coreClassName: core,
        coreSource: generateSystemC(className: core),
        inputPorts: d.inputPorts,
        outputPorts: d.outputPorts,
        options: options,
        qualifiedBy: const {'popIndex': 'popValid', 'popData': 'popValid'},
      );
    }
    final n = d.numChannels;
    final e = d.entryCount;
    String type(int width) =>
        width == 1 ? 'sc_dt::sc_logic' : 'sc_dt::sc_lv<$width>';
    String make(int width, String value) => width == 1
        ? 'sc_dt::sc_logic(bool(($value)&1))'
        : 'sc_dt::sc_lv<$width>(std::uint64_t($value))';
    String unknown(int width) => '${type(width)}(sc_dt::SC_LOGIC_X)';
    String value(int width, String signal) =>
        width == 1 ? '($signal==sc_dt::SC_LOGIC_1)' : '$signal.to_uint64()';
    final enableBit = n == 1 ? 'enables' : 'enables[i]';
    final occupiedBit = n == 1 ? 'occupied' : 'occupied[i]';
    final maxOccupancy = 1 << d.indexWidth;
    return '''
#pragma once
#include <systemc>
#include <array>
#include <cstdint>

SC_MODULE($className) {
  using bit=sc_dt::sc_logic;
  using word=${type(d.dataWidth)};
  sc_core::sc_in<bit> clk{"clk"}, reset{"reset"}, push{"push"}, pop{"pop"};
  sc_core::sc_in<${type(d.channelWidth)}> pushChannel{"pushChannel"};
  sc_core::sc_in<word> pushData{"pushData"};
  sc_core::sc_in<${type(n)}> channelEnable{"channelEnable"};
  sc_core::sc_out<${type(d.indexWidth)}> pushIndex{"pushIndex"}, popIndex{"popIndex"};
  sc_core::sc_out<${type(d.channelWidth)}> popChannel{"popChannel"};
  sc_core::sc_out<word> popData{"popData"};
  sc_core::sc_out<bit> popValid{"popValid"};
  sc_core::sc_out<${type(n)}> occupiedChannels{"occupiedChannels"};
  ${d.generateFull ? 'sc_core::sc_out<bit> full{"full"};' : ''}
  ${d.generateEmpty ? 'sc_core::sc_out<bit> empty{"empty"};' : ''}
  bool known_state=false;
  std::array<std::uint64_t,$e> free_words{};
  std::uint64_t free_write=0, free_read=0;
  bool free_full=false;
  std::array<std::uint64_t,$e> next_pointers{};
  std::array<word,$e> payloads;
  std::uint64_t mask_start=0;
  std::array<std::uint64_t,$n> occupancy{}, first_index{}, last_index{};
  bit old_clock{sc_dt::SC_LOGIC_X};
  sc_core::sc_event changed;

  static std::uint64_t increment(std::uint64_t pointer) {
    return pointer==$e-1 ? 0 : pointer+1;
  }
  bool free_empty() const { return free_write==free_read && !free_full; }
  // Whether the enables are known; grant is -1 when nothing is arbitable.
  bool arbitrate(int& grant) const {
    grant=-1;
    auto enables=channelEnable.read();
    if(!enables.is_01()) return false;
    for(int k=0;k<$n;++k) {
      int i=int((mask_start+k)%$n);
      if(occupancy[i]!=0 && $enableBit==sc_dt::SC_LOGIC_1) { grant=i; break; }
    }
    return true;
  }
  void reset_state() {
    for(int i=0;i<$e;++i) {
      free_words[i]=i; next_pointers[i]=0; payloads[i]=word(0);
    }
    free_write=0; free_read=0; free_full=true; mask_start=0;
    occupancy.fill(0); first_index.fill(0); last_index.fill(0);
    known_state=true;
  }
  bool commit() {
    bit push_bit=push.read(), pop_bit=pop.read();
    if(!push_bit.is_01() || !pop_bit.is_01()) return false;
    int grant;
    if(!arbitrate(grant)) return false;
    bool pushing=push_bit==sc_dt::SC_LOGIC_1, popping=pop_bit==sc_dt::SC_LOGIC_1;
    if(popping && grant<0) return false;
    int channel=-1;
    if(pushing) {
      auto requested=pushChannel.read();
      if(!requested.is_01()) return false;
      std::uint64_t index=${value(d.channelWidth, 'requested')};
      if(index>=$n) return false;
      channel=int(index);
    }
    std::uint64_t push_entry=free_words[free_read];
    std::uint64_t pop_entry=popping ? first_index[grant] : 0;
    std::uint64_t replacement=
        popping && pop_entry<$e ? next_pointers[pop_entry] : 0;
    std::array<std::uint64_t,$n> next_first;
    for(int i=0;i<$n;++i) {
      bool p=i==channel, q=popping && i==grant;
      if(occupancy[i]==0 && p) next_first[i]=push_entry;
      else if(p && q && occupancy[i]==1) next_first[i]=push_entry;
      else if(q && occupancy[i]>=2) next_first[i]=replacement;
      else next_first[i]=first_index[i];
    }
    if(pushing && free_empty())
      SC_REPORT_ERROR("$className", "pushed while no entries were free");
    if(popping && free_full && !pushing)
      SC_REPORT_ERROR("$className",
          "released an entry while every entry was free");
    if(channel>=0) {
      if(occupancy[channel]!=0 && last_index[channel]<$e)
        next_pointers[last_index[channel]]=push_entry;
      if(push_entry<$e) payloads[push_entry]=pushData.read();
    }
    bool next_full=(free_full && popping==pushing) ||
        (free_read==increment(free_write) && popping && !pushing);
    if(popping) {
      free_words[free_write]=pop_entry; free_write=increment(free_write);
    }
    if(pushing) free_read=increment(free_read);
    free_full=next_full;
    if(grant>=0) mask_start=grant+1;
    for(int i=0;i<$n;++i) {
      bool p=i==channel, q=popping && i==grant;
      std::uint64_t count=occupancy[i];
      if(p && !q) count=count==$maxOccupancy ? 0 : count+1;
      if(q && !p) count=count==0 ? $maxOccupancy : count-1;
      occupancy[i]=count;
      first_index[i]=next_first[i];
      if(p) last_index[i]=push_entry;
    }
    return true;
  }
  void tick() {
    bit clock=clk.read(), previous=old_clock; old_clock=clock;
    if(!clock.is_01() || !previous.is_01()) known_state=false;
    else if(previous==sc_dt::SC_LOGIC_0 && clock==sc_dt::SC_LOGIC_1) {
      bit rst=reset.read();
      if(!rst.is_01()) known_state=false;
      else if(rst==sc_dt::SC_LOGIC_1) reset_state();
      else if(known_state && !commit()) known_state=false;
    } else return;
    changed.notify(sc_core::SC_ZERO_TIME);
  }
  void drive() {
    if(!known_state) {
      pushIndex.write(${unknown(d.indexWidth)});
      popIndex.write(${unknown(d.indexWidth)});
      popChannel.write(${unknown(d.channelWidth)});
      popData.write(${unknown(d.dataWidth)});
      popValid.write(bit(sc_dt::SC_LOGIC_X));
      occupiedChannels.write(${unknown(n)});
      ${d.generateFull ? 'full.write(bit(sc_dt::SC_LOGIC_X));' : ''}
      ${d.generateEmpty ? 'empty.write(bit(sc_dt::SC_LOGIC_X));' : ''}
      return;
    }
    int grant;
    bool grant_known=arbitrate(grant);
    bool granted=grant_known && grant>=0;
    popValid.write(grant_known ? bit(grant>=0) : bit(sc_dt::SC_LOGIC_X));
    popChannel.write(grant_known ? ${make(d.channelWidth, 'grant<0 ? 0 : grant')}
        : ${unknown(d.channelWidth)});
    popIndex.write(granted ? ${make(d.indexWidth, 'first_index[grant]')}
        : ${unknown(d.indexWidth)});
    bit pop_bit=pop.read();
    if(pop_bit==sc_dt::SC_LOGIC_0) popData.write(word(0));
    else if(pop_bit==sc_dt::SC_LOGIC_1 && granted)
      popData.write(first_index[grant]<$e ? payloads[first_index[grant]] : word(0));
    else popData.write(${unknown(d.dataWidth)});
    pushIndex.write(${make(d.indexWidth, 'free_words[free_read]')});
    ${type(n)} occupied(0);
    bool any=false;
    for(int i=0;i<$n;++i) {
      $occupiedBit=bit(occupancy[i]!=0); any=any || occupancy[i]!=0;
    }
    occupiedChannels.write(occupied);
    ${d.generateFull ? 'full.write(bit(free_empty()));' : ''}
    ${d.generateEmpty ? 'empty.write(bit(!any));' : ''}
  }
  SC_CTOR($className) {
    for(auto& payload : payloads) payload=word(0);
    SC_METHOD(tick); sensitive << clk; dont_initialize();
    SC_METHOD(drive); sensitive << changed << pop << channelEnable;
  }
};
''';
  }
}
