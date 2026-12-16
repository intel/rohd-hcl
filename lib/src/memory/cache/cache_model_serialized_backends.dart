// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// cache_model_serialized_backends.dart
// SystemC and Verilog backends of the serialized-timing behavioral cache.
//
// 2026 November 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';
import 'package:rohd_hcl/src/memory/behavioral/systemc_two_state_adapter.dart';
import 'package:rohd_hcl/src/memory/cache/cache_model_description.dart';
import 'package:rohd_hcl/src/memory/cache/cache_model_native_storage.dart';

String _bits(LogicValue value) => value.toString(includeWidth: false);

/// Field widths and offsets shared by both backends.
class _Layout {
  final CacheModelDescription d;
  _Layout(this.d);

  int get a => d.requestFields['address']!;
  int get dw => d.requestFields['data']!;
  int get mw => d.requestFields['lineMetadata']!;
  int get tw => d.requestFields['token']!;
  int get ow => d.requestFields['operation']!;
  int get kw => d.requestFields['writeMask']!;
  int get cw => d.requestFields['requestContext']!;
  int get rw => d.responseFields['result']!;
  int get causeWidth => d.evictionFields['cause']!;
  int get rq => d.packedWidth(d.requestFields);
  int get rs => d.packedWidth(d.responseFields);
  int get ev => d.packedWidth(d.evictionFields);

  /// `[high:low]` of a field.
  (int, int) range(Map<String, int> fields, String name) {
    final low = d.offset(fields, name);
    return (low + fields[name]! - 1, low);
  }
}

/// Generates the serialized-timing cache as a SystemC module.
String generateSerializedCacheModelSystemC(
    CacheModelDescription d, String className, SystemCModelOptions options) {
  if (options.portType == SystemCModelPortType.twoState) {
    final core = '${className}__RohdHclSerializedCacheCore';
    return generateTwoStateSystemCAdapter(
      className: className,
      coreClassName: core,
      coreSource: generateSerializedCacheModelSystemC(
          d, core, const SystemCModelOptions()),
      inputPorts: d.inputPorts,
      outputPorts: d.outputPorts,
      options: options,
      qualifiedBy: {
        for (var p = 0; p < d.portCount; p++) ...{
          'port_${p}_response_cache_response': 'port_${p}_response_valid',
          'port_${p}_eviction_cache_eviction': 'port_${p}_eviction_valid',
        },
      },
    );
  }
  final l = _Layout(d);
  String type(int w) => w == 1 ? 'sc_dt::sc_logic' : 'sc_dt::sc_lv<$w>';
  String field(String variable, Map<String, int> fields, String name) {
    final (high, low) = l.range(fields, name);
    return '$variable.range($high,$low)';
  }

  String request(String name) => field('saved', d.requestFields, name);
  final ports = List.generate(d.portCount, (p) => p);
  const imageFields = [
    'operation',
    'address',
    'token',
    'data',
    'writeMask',
    'lineMetadata',
    'requestContext',
  ];
  const newline = r'\n';
  String saveField(String name) {
    final width = d.requestFields[name];
    return '    out << sc_dt::sc_lv<$width>(${request(name)}).to_string() '
        '<< "$newline";';
  }

  String loadField(String name) {
    final target = field('loaded_saved', d.requestFields, name);
    return '    $target=bits<${d.requestFields[name]}>(take(input));';
  }

  final imgFieldsSc = imageFields.map(saveField).join('\n');
  final imgFieldsScLoad = imageFields.map(loadField).join('\n');
  return '''
#pragma once
#include <systemc>
#include <algorithm>
#include <array>
#include <cctype>
#include <cstdint>
#include <map>
#include <sstream>
#include <stdexcept>
#include <string>
#include <unordered_map>

SC_MODULE($className) {
  using bit=sc_dt::sc_logic;
  using Address=sc_dt::sc_lv<${l.a}>;
  using Data=sc_dt::sc_lv<${l.dw}>;
  using Metadata=sc_dt::sc_lv<${l.mw}>;
  using Request=sc_dt::sc_lv<${l.rq}>;
  ${d.inputPorts.entries.map((p) => 'sc_core::sc_in<${type(p.value)}> ${p.key}{"${p.key}"};').join('\n  ')}
  ${d.outputPorts.entries.map((p) => 'sc_core::sc_out<${type(p.value)}> ${p.key}{"${p.key}"};').join('\n  ')}
  enum { IDLE, PROBE, WAIT, EVICT, FETCH, WRITE, RESPOND };
  struct Line { bool valid=false; Address address; Data data; Metadata metadata; };
  std::unordered_map<long long,std::map<long long,Line>> lines;
  std::unordered_map<long long,long long> next;
  const std::map<long long,Line>& read_set(long long set) const {
    static const std::map<long long,Line> empty;
    auto found=lines.find(set);
    return found==lines.end() ? empty : found->second;
  }
  long long next_way(long long set) const {
    auto found=next.find(set);
    return found==next.end() ? 0 : found->second;
  }
  struct AddressLess {
    bool operator()(const std::string& a,const std::string& b) const {
      return a.size()!=b.size() ? a.size()<b.size() : a<b;
    }
  };
  std::map<std::string,std::pair<Data,Metadata>,AddressLess> backing;
  int state=IDLE, owner=0, status=0, count=0, fetch_count=0;
  long long saved_way=0;
  bool fill_miss=false;
  Request saved;
  Address victim;
  Data old_data, pending_read;
  Metadata old_metadata;
  bit old_clock{sc_dt::SC_LOGIC_X};
  sc_core::sc_event changed;

  template<int W> static sc_dt::sc_lv<W> bits_of(const char* text) {
    sc_dt::sc_lv<W> value;
    for(int i=0;i<W;i++) value[W-1-i]=sc_dt::sc_logic(text[i]);
    return value;
  }
  template<int W> static sc_dt::sc_lv<W> normalize(sc_dt::sc_lv<W> value) {
    for(int i=0;i<W;i++) if(value[i]==sc_dt::SC_LOGIC_Z) value[i]=sc_dt::SC_LOGIC_X;
    return value;
  }
  int op() const {
    auto value=${request('operation')};
    return value.is_01() ? int(value.to_uint()) : -1;
  }
  bool is_fill() const { return op()==1; }
  bool is_update() const { return op()==2; }
  bool is_invalidate() const { return op()==3; }
  bool is_read_through() const { return op()==4; }
  bool is_write_allocate() const { return op()==5; }
  bool allocates() const { return is_fill() || is_read_through() || is_write_allocate(); }
  bool reads_hit() const { return op()==0 || is_read_through(); }
  bool merges() const { return is_update() || is_write_allocate(); }
  bool supported() const { return op()>=0 && op()<=5; }
  Address address() const { return ${request('address')}; }
  long long set_of() const {
    sc_dt::sc_biguint<${l.a}> value(address());
    return (value % ${d.setCount}).to_uint64();
  }
  Data merged() const {
    Data value, old=old_data, next_data=${request('data')};
    sc_dt::sc_lv<${l.kw}> mask=${request('writeMask')};
    for(int b=0;b<${l.dw};++b) {
      bit enable=mask[b/${l.dw ~/ l.kw}], o=old[b], n=next_data[b];
      value[b]=enable==sc_dt::SC_LOGIC_0 ? o : enable==sc_dt::SC_LOGIC_1 ? n :
          (o==n && (o==sc_dt::SC_LOGIC_0 || o==sc_dt::SC_LOGIC_1)) ? o :
          bit(sc_dt::SC_LOGIC_X);
    }
    return value;
  }
  long long select_way(long long set) const {
    const auto& ways=read_set(set);
    auto way=next_way(set);
    if(ways.size()<${d.waysPerSet}u)
      while(ways.count(way)) way=(way+1)%${d.waysPerSet};
    return way;
  }
  void clear() {
    state=IDLE; owner=0; saved_way=0; status=0; count=0; fetch_count=0;
    fill_miss=false; saved=Request(0); victim=Address(0);
    old_data=Data(0); old_metadata=Metadata(0);
    lines.clear(); next.clear();
  }
  bool handshake(const sc_core::sc_out<bit>& valid,
      const sc_core::sc_in<bit>& ready) {
    if(valid.read()==sc_dt::SC_LOGIC_1 && ready.read()!=sc_dt::SC_LOGIC_0 &&
        ready.read()!=sc_dt::SC_LOGIC_1)
      SC_REPORT_FATAL("$className","Cache sampled unknown ready");
    return valid.read()==sc_dt::SC_LOGIC_1 && ready.read()==sc_dt::SC_LOGIC_1;
  }
  void complete_read() {
    old_data=pending_read;
    status=is_fill() ? 2 : fill_miss ? 1 : 0;
    state=reads_hit() && !fill_miss ? RESPOND :
        merges() && !fill_miss ? WRITE : EVICT;
  }
  void probe() {
    auto set=set_of();
    const auto& ways=read_set(set);
    long long hit_way=-1;
    if(supported())
      for(const auto& item:ways)
        if(item.second.address==address()) { hit_way=item.first; break; }
    bool hit=hit_way>=0;
    auto allocation=select_way(set);
    bool evicts=ways.count(allocation)!=0;
    auto way=hit ? hit_way : allocation;
    bool needs_read=((reads_hit() || merges() || is_invalidate()) && hit) ||
        (allocates() && !hit && evicts);
    saved_way=way;
    if(evicts) victim=ways.at(allocation).address;
    fill_miss=allocates() && !hit;
    if(needs_read) {
      old_metadata=ways.at(way).metadata;
      pending_read=ways.at(way).data;
      ${d.dataReadLatency == 0 ? 'complete_read();' : 'count=${d.dataReadLatency - 1}; state=WAIT;'}
      return;
    }
    status=is_fill() ? 2 : supported() ? 1 : 3;
    state=is_fill() ? WRITE :
        (is_read_through() || is_write_allocate()) ? FETCH : RESPOND;
  }
  void write() {
    auto set=set_of();
    if(is_invalidate()) {
      auto found=lines.find(set);
      if(found!=lines.end()) {
        found->second.erase(saved_way);
        if(found->second.empty()) lines.erase(found);
      }
      return;
    }
    if(!allocates() && !merges()) return;
    auto& line=lines[set][saved_way];
    Data data=merges() ? merged() : is_read_through() ? old_data : Data(${request('data')});
    Metadata metadata=is_read_through() ? old_metadata : Metadata(${request('lineMetadata')});
    line.valid=true; line.address=address();
    line.data=normalize(data); line.metadata=normalize(metadata);
    if(fill_miss) next[set]=(saved_way+1)%${d.waysPerSet};
  }
  void tick() {
    bit clock=clk.read(), previous=old_clock; old_clock=clock;
    if(previous!=sc_dt::SC_LOGIC_0 || clock!=sc_dt::SC_LOGIC_1) return;
    bit rst=reset.read();
    if(rst!=sc_dt::SC_LOGIC_0 && rst!=sc_dt::SC_LOGIC_1)
      SC_REPORT_FATAL("$className","Cache sampled unknown reset");
    if(rst==sc_dt::SC_LOGIC_1) { clear(); changed.notify(sc_core::SC_ZERO_TIME); return; }
    switch(state) {
      case IDLE:
        ${ports.map((p) => '''
        if(state==IDLE && port_${p}_request_valid.read()==sc_dt::SC_LOGIC_1) {
          saved=port_${p}_request_cache_request.read(); owner=$p; state=PROBE;
        }''').join()}
        break;
      case PROBE: probe(); break;
      case WAIT:
        if(count==0) complete_read(); else count--;
        break;
      case EVICT: {
        bool done=false;
        ${ports.map((p) => 'if(owner==$p) done=handshake(port_${p}_eviction_valid,port_${p}_eviction_ready);').join('\n        ')}
        if(done) {
          Address target=is_invalidate() ? address() : victim;
          backing[hex(target)]={old_data,old_metadata};
          state=fill_miss && !is_fill() ? FETCH : WRITE;
        }
        break;
      }
      case FETCH:
        if(fetch_count==${d.backingReadLatency}) {
          auto it=backing.find(hex(address()));
          if(it==backing.end()) {
            old_data=Data(sc_dt::SC_LOGIC_X); old_metadata=Metadata(sc_dt::SC_LOGIC_X);
          } else { old_data=it->second.first; old_metadata=it->second.second; }
          fetch_count=0; state=WRITE;
        } else fetch_count++;
        break;
      case WRITE: write(); state=RESPOND; break;
      case RESPOND: {
        bool done=false;
        ${ports.map((p) => 'if(owner==$p) done=handshake(port_${p}_response_valid,port_${p}_response_ready);').join('\n        ')}
        if(done) state=IDLE;
        break;
      }
    }
    changed.notify(sc_core::SC_ZERO_TIME);
  }
  void drive() {
    bit not_reset=~reset.read();
    bit idle(state==IDLE), earlier(sc_dt::SC_LOGIC_0);
    bool responds=status==0 || (status==1 && (is_read_through() || is_write_allocate()));
    sc_dt::sc_lv<${l.tw}> token=${request('token')};
    ${ports.map((p) => '''
    {
      bit valid=port_${p}_request_valid.read();
      sc_dt::sc_lv<${l.tw}> offered=${field('port_${p}_request_cache_request.read()', d.requestFields, 'token')};
      port_${p}_request_ready.write(not_reset & idle & ~earlier);
      earlier=earlier | valid;
      bit same=offered.is_01() ? bit(offered==token) : bit(sc_dt::SC_LOGIC_X);
      port_${p}_tokenConflict.write(not_reset & ~idle & bit(owner==$p) & valid & same);
      port_${p}_response_valid.write(not_reset & bit(state==RESPOND) & bit(owner==$p));
      port_${p}_eviction_valid.write(not_reset & bit(state==EVICT) & bit(owner==$p));
      sc_dt::sc_lv<${l.rs}> response(0);
      ${field('response', d.responseFields, 'token')}=token;
      ${field('response', d.responseFields, 'status')}=sc_dt::sc_lv<2>(status);
      ${field('response', d.responseFields, 'data')}=responds ? old_data : Data(0);
      ${field('response', d.responseFields, 'lineMetadata')}=responds ? old_metadata : Metadata(0);
      ${field('response', d.responseFields, 'requestContext')}=${request('requestContext')};
      port_${p}_response_cache_response.write(response);
      sc_dt::sc_lv<${l.ev}> eviction(0);
      ${field('eviction', d.evictionFields, 'token')}=token;
      ${field('eviction', d.evictionFields, 'cause')}=sc_dt::sc_lv<${l.causeWidth}>(is_invalidate() ? 1 : 0);
      ${field('eviction', d.evictionFields, 'address')}=is_invalidate() ? address() : victim;
      ${field('eviction', d.evictionFields, 'data')}=old_data;
      ${field('eviction', d.evictionFields, 'lineMetadata')}=old_metadata;
      ${field('eviction', d.evictionFields, 'requestContext')}=${request('requestContext')};
      port_${p}_eviction_cache_eviction.write(eviction);
    }''').join()}
  }
  static std::string hex(const Address& address) {
    static const char digits[]="0123456789abcdef";
    std::string result;
    for(int start=${((l.a + 3) ~/ 4 - 1) * 4};start>=0;start-=4) {
      int value=0;
      for(int b=0;b<4 && start+b<${l.a};++b)
        if(address[start+b]==sc_dt::SC_LOGIC_1) value|=1<<b;
      if(value || !result.empty()) result+=digits[value];
    }
    return result.empty() ? "0" : result;
  }
  static Address address_bits(const std::string& text) {
    if(text.empty() || text.size()>${(l.a + 3) ~/ 4} ||
       (text.size()>1 && text[0]=='0') ||
       text.find_first_not_of("0123456789abcdef")!=std::string::npos)
      throw std::invalid_argument("Invalid cache address");
    Address result(0);
    int offset=0;
    for(auto it=text.rbegin();it!=text.rend();++it) {
      int value=*it<='9' ? *it-'0' : *it-'a'+10;
      for(int b=0;b<4;++b,++offset) {
        if(offset<${l.a}) result[offset]=bit(bool(value & (1<<b)));
        else if(value & (1<<b))
          throw std::invalid_argument("Cache address out of range");
      }
    }
    return result;
  }
  static std::string take(std::istream& input) {
    std::string value;
    if(!(input >> value)) throw std::invalid_argument("Truncated cache image");
    return value;
  }
  static std::int64_t number(std::istream& input,std::int64_t min,std::int64_t max) {
    auto text=take(input);
    if(text.empty() || (text.size()>1 && text[0]=='0') ||
       text.find_first_not_of("0123456789")!=std::string::npos)
      throw std::invalid_argument("Invalid cache integer");
    std::int64_t value=std::stoll(text);
    if(value<min || value>max) throw std::invalid_argument("Cache integer out of range");
    return value;
  }
  template<int W> static sc_dt::sc_lv<W> bits(std::string text,bool stored=false) {
    if(text.size()!=W) throw std::invalid_argument("Invalid cache bit width");
    for(char& c:text) {
      c=static_cast<char>(std::toupper(static_cast<unsigned char>(c)));
      if(c!='0' && c!='1' && c!='X' && (stored || c!='Z'))
        throw std::invalid_argument("Invalid cache bit");
    }
    return bits_of<W>(text.c_str());
  }
  void require_boundary() const {
    if(sc_core::sc_get_status()==sc_core::SC_RUNNING ||
       sc_core::sc_pending_activity_at_current_time() ||
       (clk.read()!=sc_dt::SC_LOGIC_0 && clk.read()!=sc_dt::SC_LOGIC_1) ||
       old_clock!=clk.read())
      throw std::logic_error("Cache image requires settled paused known clock");
  }
  /// The shared RHCL_CACHE_EXEC_V2 stream, with serialized registers.
  std::string portable_execution_image() const {
    require_boundary();
    std::ostringstream out;
    out << "RHCL_CACHE_EXEC_V2\\n${d.identity}\\n" << clk.read().to_char() << "\\n0\\n";
    for(int set=0;set<${d.setCount};++set) out << next_way(set) << "\\n";
    for(int set=0;set<${d.setCount};++set)
      for(int way=0;way<${d.waysPerSet};++way) {
        const auto& ways=read_set(set);
        auto found=ways.find(way);
        out << (found!=ways.end() ? 1 : 0) << "\\n";
        if(found!=ways.end()) {
          const auto& line=found->second;
          out << hex(line.address) << "\\n" << line.data.to_string()
              << "\\n" << line.metadata.to_string() << "\\n";
        }
    }
    out << "0\\n";
    for(int p=0;p<${d.portCount};++p) out << "0\\n";
    out << backing.size() << "\\n";
    for(const auto& entry:backing)
      out << entry.first << "\\n" << entry.second.first.to_string() << "\\n"
          << entry.second.second.to_string() << "\\n";
    out << state << "\\n" << owner << "\\n";
$imgFieldsSc
    out << saved_way << "\\n" << hex(victim) << "\\n" << old_data.to_string()
        << "\\n" << old_metadata.to_string() << "\\n"
        << (state==WAIT ? pending_read.to_string() : std::string("-")) << "\\n"
        << status << "\\n" << (fill_miss ? 1 : 0) << "\\n" << count << "\\n"
        << fetch_count << "\\n";
    return out.str();
  }
  /// Restores a validated image; nothing changes if validation fails.
  void restore_portable_execution_image(const std::string& text) {
    require_boundary();
    std::istringstream input(text);
    if(take(input)!="RHCL_CACHE_EXEC_V2" || take(input)!="${d.identity}")
      throw std::invalid_argument("Cache image configuration mismatch");
    if(take(input)!=std::string(1,clk.read().to_char()))
      throw std::logic_error("Cache image phase mismatch");
    number(input,0,0);
    decltype(next) loaded_next;
    for(int set=0;set<${d.setCount};++set) {
      int value=int(number(input,0,${d.waysPerSet - 1}));
      if(value) loaded_next[set]=value;
    }
    decltype(lines) loaded_lines;
    for(int s=0;s<${d.setCount};++s) for(int w=0;w<${d.waysPerSet};++w) {
      if(number(input,0,1)==1) {
        Line line; line.valid=true;
        line.address=address_bits(take(input));
        line.data=bits<${l.dw}>(take(input),true);
        line.metadata=bits<${l.mw}>(take(input),true);
        sc_dt::sc_biguint<${l.a}> value(line.address);
        if(int((value % ${d.setCount}).to_uint())!=s)
          throw std::invalid_argument("Invalid resident cache set");
        for(const auto& earlier:loaded_lines[s])
          if(earlier.second.address==line.address)
            throw std::invalid_argument("Duplicate resident cache address");
        loaded_lines[s][w]=line;
      }
    }
    number(input,0,0);
    for(int p=0;p<${d.portCount};++p) number(input,0,0);
    decltype(backing) loaded_backing;
    for(auto entries=number(input,0,INT64_MAX);entries>0;--entries) {
      auto key=take(input);
      address_bits(key);
      Data data=bits<${l.dw}>(take(input),true);
      Metadata metadata=bits<${l.mw}>(take(input),true);
      if(!loaded_backing.emplace(key,std::make_pair(data,metadata)).second)
        throw std::invalid_argument("Duplicate cache backing address");
    }
    int loaded_state=int(number(input,0,6));
    int loaded_owner=int(number(input,0,${d.portCount - 1}));
    Request loaded_saved(0);
$imgFieldsScLoad
    if(loaded_state!=IDLE &&
       (!loaded_saved.range(${l.range(d.requestFields, 'operation').$1},${l.range(d.requestFields, 'operation').$2}).is_01() ||
        !loaded_saved.range(${l.range(d.requestFields, 'address').$1},${l.range(d.requestFields, 'address').$2}).is_01()))
      throw std::invalid_argument("Unknown serialized cache request");
    int loaded_way=int(number(input,0,${d.waysPerSet - 1}));
    Address loaded_victim=address_bits(take(input));
    Data loaded_old_data=bits<${l.dw}>(take(input));
    Metadata loaded_old_metadata=bits<${l.mw}>(take(input));
    auto pending_text=take(input);
    if((pending_text=="-")!=(loaded_state!=WAIT) || (${d.dataReadLatency}==0 && loaded_state==WAIT))
      throw std::invalid_argument("Inconsistent serialized cache read");
    Data loaded_pending=pending_text=="-" ? Data(0) : bits<${l.dw}>(pending_text);
    int loaded_status=int(number(input,0,3));
    bool loaded_fill_miss=number(input,0,1)==1;
    int loaded_count=int(number(input,0,${max(0, d.dataReadLatency - 1)}));
    int loaded_fetch=int(number(input,0,${d.backingReadLatency}));
    std::string extra;
    if(input >> extra) throw std::invalid_argument("Trailing cache image data");
    next=loaded_next; lines=loaded_lines; backing=std::move(loaded_backing);
    state=loaded_state; owner=loaded_owner; saved=loaded_saved;
    saved_way=loaded_way; victim=loaded_victim; old_data=loaded_old_data;
    old_metadata=loaded_old_metadata; pending_read=loaded_pending;
    status=loaded_status; fill_miss=loaded_fill_miss; count=loaded_count;
    fetch_count=loaded_fetch;
    changed.notify(sc_core::SC_ZERO_TIME);
  }
  SC_CTOR($className) {
    clear();
${d.initialBacking.entries.map((e) => '    backing[hex(bits_of<${l.a}>("${_bits(LogicValue.ofBigInt(e.key, l.a)).toUpperCase()}"))]={bits_of<${l.dw}>("${_bits(e.value.data).toUpperCase()}"),bits_of<${l.mw}>("${_bits(e.value.metadata).toUpperCase()}")};').join('\n')}
    SC_METHOD(tick); sensitive << clk; dont_initialize();
    SC_METHOD(drive); sensitive << changed << reset
      ${ports.map((p) => '<< port_${p}_request_valid << port_${p}_request_cache_request').join('\n      ')}
      ;
  }
};
''';
}

/// Generates the serialized-timing cache as behavioral SystemVerilog.
String generateSerializedCacheVerilog(
    CacheModelDescription d, String moduleName) {
  final l = _Layout(d);
  String range(Map<String, int> fields, String name) {
    final (high, low) = l.range(fields, name);
    return '[$high:$low]';
  }

  String request(String name) => 'saved${range(d.requestFields, name)}';
  final ports = List.generate(d.portCount, (p) => p);
  final sets = d.setCount;
  final ways = d.waysPerSet;
  final setBits = (sets - 1).bitLength;
  final identity = d.identity.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
  final maxw = [l.a, l.dw, l.mw, l.rq].reduce((x, y) => x > y ? x : y);
  const imageFields = [
    'operation',
    'address',
    'token',
    'data',
    'writeMask',
    'lineMetadata',
    'requestContext',
  ];
  final imageFormat = imageFields.map((_) => '%b').join(' ');
  final imageArgs = imageFields.map(request).join(',');
  String loadField(String name) {
    final target = 'loaded_saved${range(d.requestFields, name)}';
    final width = d.requestFields[name];
    return '      $target=parse_bits(read_token(fd),$width,0);';
  }

  final imageLoad = imageFields.map(loadField).join('\n');
  return '''
module $moduleName(
${[
    for (final p in d.inputPorts.entries)
      '  input logic${p.value == 1 ? '' : ' [${p.value - 1}:0]'} ${p.key}',
    for (final p in d.outputPorts.entries)
      '  output logic${p.value == 1 ? '' : ' [${p.value - 1}:0]'} ${p.key}',
  ].join(',\n')}
);
  localparam IDLE=0, PROBE=1, WAIT=2, EVICT=3, FETCH=4, WRITE=5, RESPOND=6;
  ${cacheModelVerilogSparseLines(sets: sets, ways: ways, addressWidth: l.a, dataWidth: l.dw, metadataWidth: l.mw)}
  logic [${l.mw + l.dw + l.a - 1}:0] backing[];
  integer state, owner, status, count, fetch_count;
  longint saved_way;
  logic fill_miss;
  logic [${l.rq - 1}:0] saved;
  logic [${l.a - 1}:0] victim;
  logic [${l.dw - 1}:0] old_data, pending_read;
  logic [${l.mw - 1}:0] old_metadata;

  function automatic integer op();
    op=(^${request('operation')}===1'bx) ? -1 : integer'(${request('operation')});
  endfunction
  function automatic logic allocates(); allocates=op()==1 || op()==4 || op()==5; endfunction
  function automatic logic reads_hit(); reads_hit=op()==0 || op()==4; endfunction
  function automatic logic merges(); merges=op()==2 || op()==5; endfunction
  function automatic logic supported(); supported=op()>=0 && op()<=5; endfunction
  function automatic longint set_of();
    set_of=${setBits == 0 ? '0' : "integer'(saved[${d.offset(d.requestFields, 'address') + setBits - 1}:${d.offset(d.requestFields, 'address')}])"};
  endfunction
  function automatic logic [${l.dw - 1}:0] normalize_data(input logic [${l.dw - 1}:0] v);
    for (integer b=0;b<${l.dw};b=b+1) normalize_data[b]=v[b]===1'bz ? 1'bx : v[b];
  endfunction
  function automatic logic [${l.mw - 1}:0] normalize_metadata(input logic [${l.mw - 1}:0] v);
    for (integer b=0;b<${l.mw};b=b+1) normalize_metadata[b]=v[b]===1'bz ? 1'bx : v[b];
  endfunction
  function automatic logic [${l.dw - 1}:0] merged();
    logic [${l.dw - 1}:0] n;
    logic [${l.kw - 1}:0] mask;
    logic e;
    n=${request('data')}; mask=${request('writeMask')};
    for (integer b=0;b<${l.dw};b=b+1) begin
      e=mask[b/${l.dw ~/ l.kw}];
      merged[b]=e===1'b0 ? old_data[b] : e===1'b1 ? n[b] :
          (old_data[b]===n[b] && (old_data[b]===1'b0 || old_data[b]===1'b1))
              ? old_data[b] : 1'bx;
    end
  endfunction
  function automatic integer backing_index(input logic [${l.a - 1}:0] a);
    backing_index=-1;
    for (integer i=0;i<backing.size();i=i+1)
      if (${l.a}'(backing[i])===a) backing_index=i;
  endfunction
  task automatic write_backing(input logic [${l.a - 1}:0] a,
      input logic [${l.dw - 1}:0] v, input logic [${l.mw - 1}:0] m);
    integer i;
    begin
      i=backing_index(a);
      if (i<0) begin i=backing.size(); backing=new[i+1](backing); end
      backing[i]={m,v,a};
    end
  endtask
  task automatic clear;
    state=IDLE; owner=0; saved_way=0; status=0; count=0; fetch_count=0;
    fill_miss=0; saved='0; victim='0; old_data='0; old_metadata='0;
    clear_lines();
  endtask
  initial begin
    backing=new[0];
${d.initialBacking.entries.map((e) => "    write_backing(${l.a}'b${_bits(LogicValue.ofBigInt(e.key, l.a))},${l.dw}'b${_bits(e.value.data)},${l.mw}'b${_bits(e.value.metadata)});").join('\n')}
    clear();
  end
  task automatic complete_read;
    old_data=pending_read;
    status=op()==1 ? 2 : fill_miss ? 1 : 0;
    state=reads_hit() && !fill_miss ? RESPOND :
        merges() && !fill_miss ? WRITE : EVICT;
  endtask
  task automatic probe;
    longint set, hit_way, allocation, way, base, tried;
    logic evicts, needs_read;
    begin
      set=set_of(); base=set*$ways; hit_way=-1;
      if (supported())
        for (longint row=resident_head(set);row>=0;row=resident_next(row))
          if (read_line_address(row)===${request('address')}) hit_way=row%$ways;
      allocation=read_next_way(set); tried=0;
      while (tried<$ways && is_resident(base+allocation)) begin
        allocation=(allocation+1)%$ways; tried=tried+1;
      end
      evicts=is_resident(base+allocation);
      way=hit_way>=0 ? hit_way : allocation;
      needs_read=((reads_hit() || merges() || op()==3) && hit_way>=0) ||
          (allocates() && hit_way<0 && evicts);
      saved_way=way;
      if (evicts) victim=read_line_address(base+allocation);
      fill_miss=allocates() && hit_way<0;
      if (needs_read) begin
        old_metadata=read_line_metadata(base+way);
        pending_read=read_line_data(base+way);
        ${d.dataReadLatency == 0 ? 'complete_read();' : 'count=${d.dataReadLatency - 1}; state=WAIT;'}
      end else begin
        status=op()==1 ? 2 : supported() ? 1 : 3;
        state=op()==1 ? WRITE : (op()==4 || op()==5) && hit_way<0 ? FETCH : RESPOND;
      end
    end
  endtask
  task automatic write_line;
    integer index;
    begin
      index=set_of()*$ways+saved_way;
      if (op()==3) drop_resident(index);
      else if (allocates() || merges()) begin
        store_line(index,${request('address')},
            normalize_data(merges() ? merged() :
                op()==4 ? old_data : ${request('data')}),
            normalize_metadata(op()==4 ? old_metadata : ${request('lineMetadata')}));
        if (fill_miss) write_next_way(set_of(),(saved_way+1)%$ways);
      end
    end
  endtask
  // Portable RHCL_CACHE_EXEC_V2 images, with serialized registers.
  function automatic string canonical_address(input logic [${l.a - 1}:0] a);
    string text;
    integer start;
    begin
      text=\$sformatf("%h",a); start=0;
      while (start<text.len()-1 && text[start]==48) start=start+1;
      canonical_address=text.substr(start,text.len()-1);
    end
  endfunction
  task automatic save_execution(input string path);
    integer fd, index, t, sorted[];
    logic [${l.a - 1}:0] a;
    begin
      if (\$isunknown(clk)) \$fatal(1,"Unknown cache save phase");
      fd=\$fopen(path,"w");
      if (!fd) \$fatal(1,"Cannot open cache execution output");
      \$fwrite(fd,"RHCL_CACHE_EXEC_V2 $identity %b 0\\n",clk);
      for (integer i=0;i<$sets;i=i+1) \$fwrite(fd,"%0d\\n",read_next_way(i));
      for (integer i=0;i<${sets * ways};i=i+1) begin
        \$fwrite(fd,"%0d",is_resident(i));
        if (is_resident(i)) \$fwrite(fd," %s %b %b",
          canonical_address(read_line_address(i)),read_line_data(i),read_line_metadata(i));
        \$fwrite(fd,"\\n");
      end
      \$fwrite(fd,"0\\n");
      for (integer p=0;p<${d.portCount};p=p+1) \$fwrite(fd,"0\\n");
      sorted=new[backing.size()];
      for (integer i=0;i<backing.size();i=i+1) sorted[i]=i;
      for (integer i=1;i<backing.size();i=i+1) begin
        index=sorted[i]; a=${l.a}'(backing[index]); t=i;
        while (t>0 && ${l.a}'(backing[sorted[t-1]])>a) begin
          sorted[t]=sorted[t-1]; t=t-1;
        end
        sorted[t]=index;
      end
      \$fwrite(fd,"%0d\\n",backing.size());
      for (integer i=0;i<backing.size();i=i+1) begin
        index=sorted[i];
        \$fwrite(fd,"%s %b %b\\n",canonical_address(${l.a}'(backing[index])),
          ${l.dw}'(backing[index] >> ${l.a}),${l.mw}'(backing[index] >> ${l.dw + l.a}));
      end
      \$fwrite(fd,"%0d %0d $imageFormat\\n",state,owner,$imageArgs);
      \$fwrite(fd,"%0d %s %b %b ",saved_way,canonical_address(victim),old_data,old_metadata);
      if (state==WAIT) \$fwrite(fd,"%b ",pending_read); else \$fwrite(fd,"- ");
      \$fwrite(fd,"%0d %0d %0d %0d\\n",status,fill_miss,count,fetch_count);
      \$fclose(fd);
    end
  endtask
  function automatic string read_token(input integer fd);
    string text;
    begin
      if (\$fscanf(fd,"%s",text)!=1) \$fatal(1,"Truncated cache execution image");
      read_token=text;
    end
  endfunction
  function automatic longint parse_integer(input string text, input longint high);
    longint value, digit;
    begin
      value=0;
      if (text.len()==0 || (text[0]==48 && text.len()>1))
        \$fatal(1,"Invalid cache integer");
      for (integer i=0;i<text.len();i=i+1) begin
        digit=text[i]-48;
        if (digit<0 || digit>9 || value>(64'h7fffffffffffffff-digit)/10)
          \$fatal(1,"Invalid cache integer");
        value=value*10+digit;
      end
      if (value>high) \$fatal(1,"Cache integer out of range");
      parse_integer=value;
    end
  endfunction
  function automatic logic [$maxw-1:0] parse_bits(input string text,
      input integer width, input logic stored);
    logic [$maxw-1:0] value;
    integer c;
    begin
      if (text.len()!=width) \$fatal(1,"Invalid cache binary width");
      value='0;
      for (integer i=0;i<width;i=i+1) begin
        c=text[width-i-1];
        case (c)
          48: value[i]=0;
          49: value[i]=1;
          88,120: value[i]=1'bx;
          90,122: begin
            if (stored) \$fatal(1,"Z in stored cache value");
            value[i]=1'bz;
          end
          default: \$fatal(1,"Invalid cache binary digit");
        endcase
      end
      parse_bits=value;
    end
  endfunction
  function automatic logic [${l.a - 1}:0] parse_address(input string text);
    logic [${l.a + 3}:0] value;
    integer digit, c;
    begin
      if (text.len()<1 || text.len()>${(l.a + 3) ~/ 4} ||
          (text.len()>1 && text[0]==48)) \$fatal(1,"Invalid cache address");
      value='0;
      for (integer i=0;i<text.len();i=i+1) begin
        c=text[i];
        if (c>=48 && c<=57) digit=c-48;
        else if (c>=97 && c<=102) digit=c-87;
        else \$fatal(1,"Invalid cache address digit");
        value=(value<<4)|digit;
      end
      if (|value[${l.a + 3}:${l.a}]) \$fatal(1,"Cache address overflow");
      parse_address=value[${l.a - 1}:0];
    end
  endfunction
  // Staged so that a late parse error cannot partially replace the state.
  integer loaded_next[];
  logic loaded_valid[];
  logic [${l.a - 1}:0] loaded_address[];
  logic [${l.dw - 1}:0] loaded_data[];
  logic [${l.mw - 1}:0] loaded_metadata[];
  logic [${l.mw + l.dw + l.a - 1}:0] loaded_backing[];
  task automatic load_execution(input string path);
    integer fd, entries, loaded_state, loaded_owner, loaded_way, loaded_status,
      loaded_count, loaded_fetch, ignored;
    logic loaded_fill_miss;
    logic [${l.rq - 1}:0] loaded_saved;
    logic [${l.a - 1}:0] loaded_victim, a;
    logic [${l.dw - 1}:0] v;
    logic [${l.mw - 1}:0] m;
    logic [${l.dw - 1}:0] loaded_old_data, loaded_pending;
    logic [${l.mw - 1}:0] loaded_old_metadata;
    string text;
    begin
      loaded_next=new[$sets]; loaded_valid=new[${sets * ways}];
      loaded_address=new[${sets * ways}]; loaded_data=new[${sets * ways}];
      loaded_metadata=new[${sets * ways}];
      if (\$isunknown(clk)) \$fatal(1,"Unknown cache load phase");
      fd=\$fopen(path,"r");
      if (!fd) \$fatal(1,"Cannot open cache execution input");
      if (read_token(fd)!="RHCL_CACHE_EXEC_V2") \$fatal(1,"Invalid cache image version");
      if (read_token(fd)!="$identity") \$fatal(1,"Incompatible cache image identity");
      if (parse_integer(read_token(fd),1)!=clk) \$fatal(1,"Mismatched cache clock phase");
      ignored=parse_integer(read_token(fd),0);
      for (integer i=0;i<$sets;i=i+1) loaded_next[i]=parse_integer(read_token(fd),${ways - 1});
      for (integer i=0;i<${sets * ways};i=i+1) begin
        loaded_valid[i]=parse_integer(read_token(fd),1);
        if (loaded_valid[i]) begin
          loaded_address[i]=parse_address(read_token(fd));
          loaded_data[i]=parse_bits(read_token(fd),${l.dw},1);
          loaded_metadata[i]=parse_bits(read_token(fd),${l.mw},1);
          if (loaded_address[i]%$sets!=i/$ways) \$fatal(1,"Invalid resident cache set");
          for (integer j=(i/$ways)*$ways;j<i;j=j+1)
            if (loaded_valid[j] && loaded_address[j]==loaded_address[i])
              \$fatal(1,"Duplicate resident cache address");
        end
      end
      ignored=parse_integer(read_token(fd),0);
      for (integer p=0;p<${d.portCount};p=p+1) ignored=parse_integer(read_token(fd),0);
      entries=parse_integer(read_token(fd),64'h7fffffff);
      loaded_backing=new[entries];
      for (integer i=0;i<entries;i=i+1) begin
        a=parse_address(read_token(fd));
        for (integer j=0;j<i;j=j+1)
          if (${l.a}'(loaded_backing[j])==a) \$fatal(1,"Duplicate cache backing address");
        v=parse_bits(read_token(fd),${l.dw},1);
        m=parse_bits(read_token(fd),${l.mw},1);
        loaded_backing[i]={m,v,a};
      end
      loaded_state=parse_integer(read_token(fd),6);
      loaded_owner=parse_integer(read_token(fd),${d.portCount - 1});
$imageLoad
      if (loaded_state!=IDLE && (\$isunknown(loaded_saved${range(d.requestFields, 'operation')}) ||
          \$isunknown(loaded_saved${range(d.requestFields, 'address')})))
        \$fatal(1,"Unknown serialized cache request");
      loaded_way=parse_integer(read_token(fd),${ways - 1});
      loaded_victim=parse_address(read_token(fd));
      loaded_old_data=parse_bits(read_token(fd),${l.dw},0);
      loaded_old_metadata=parse_bits(read_token(fd),${l.mw},0);
      text=read_token(fd);
      if ((text=="-")!=(loaded_state!=WAIT) || (${d.dataReadLatency}==0 && loaded_state==WAIT))
        \$fatal(1,"Inconsistent serialized cache read");
      loaded_pending=text=="-" ? '0 : parse_bits(text,${l.dw},0);
      loaded_status=parse_integer(read_token(fd),3);
      loaded_fill_miss=parse_integer(read_token(fd),1);
      loaded_count=parse_integer(read_token(fd),${max(0, d.dataReadLatency - 1)});
      loaded_fetch=parse_integer(read_token(fd),${d.backingReadLatency});
      if (\$fscanf(fd,"%s",text)==1) \$fatal(1,"Trailing cache image data");
      \$fclose(fd);
      clear_lines();
      for (integer i=0;i<$sets;i=i+1)
        if (loaded_next[i]!=0) write_next_way(i,loaded_next[i]);
      for (integer i=0;i<${sets * ways};i=i+1) begin
        if (loaded_valid[i])
          store_line(i,loaded_address[i],loaded_data[i],loaded_metadata[i]);
      end
      backing=loaded_backing;
      state=loaded_state; owner=loaded_owner; saved=loaded_saved;
      saved_way=loaded_way; victim=loaded_victim; old_data=loaded_old_data;
      old_metadata=loaded_old_metadata; pending_read=loaded_pending;
      status=loaded_status; fill_miss=loaded_fill_miss; count=loaded_count;
      fetch_count=loaded_fetch;
    end
  endtask
  always @(posedge clk) begin
    integer i;
    if (reset===1'bx || reset===1'bz) \$fatal(1, "Cache sampled unknown reset");
    if (reset) clear();
    else case (state)
      IDLE: begin
        ${ports.reversed.map((p) => "if (port_${p}_request_valid===1'b1) begin "
          'saved=port_${p}_request_cache_request; owner=$p; state=PROBE; end').join('\n        ')}
      end
      PROBE: probe();
      WAIT:
        if (count==0) complete_read(); else count=count-1;
      EVICT:
        if (${ports.map((p) => "(owner==$p && port_${p}_eviction_ready===1'b1)").join(' || ')}) begin
          write_backing(op()==3 ? ${request('address')} : victim, old_data, old_metadata);
          state=fill_miss && op()!=1 ? FETCH : WRITE;
        end
      FETCH:
        if (fetch_count==${d.backingReadLatency}) begin
          i=backing_index(${request('address')});
          old_data=i<0 ? 'x : ${l.dw}'(backing[i] >> ${l.a});
          old_metadata=i<0 ? 'x : ${l.mw}'(backing[i] >> ${l.dw + l.a});
          fetch_count=0; state=WRITE;
        end else fetch_count=fetch_count+1;
      WRITE: begin write_line(); state=RESPOND; end
      RESPOND:
        if (${ports.map((p) => "(owner==$p && port_${p}_response_ready===1'b1)").join(' || ')})
          state=IDLE;
    endcase
  end
  // Continuous assignments read state directly so that they re-evaluate.
  wire [${l.ow - 1}:0] saved_op=${request('operation')};
  wire invalidating=saved_op==${l.ow}'d3;
  wire responds=status==0 || (status==1 && (saved_op==${l.ow}'d4 || saved_op==${l.ow}'d5));
${ports.map((p) => '''
  assign port_${p}_request_ready=~reset & (state==IDLE)${ports.where((q) => q < p).map((q) => ' & ~port_${q}_request_valid').join()};
  assign port_${p}_tokenConflict=~reset & (state!=IDLE) & (owner==$p) &
      port_${p}_request_valid &
      (port_${p}_request_cache_request${range(d.requestFields, 'token')}==${request('token')});
  assign port_${p}_response_valid=~reset & (state==RESPOND) & (owner==$p);
  assign port_${p}_eviction_valid=~reset & (state==EVICT) & (owner==$p);
  assign port_${p}_response_cache_response=${_concat(d.responseFields, {
                'token': request('token'),
                'status': "${d.responseFields['status']}'(status)",
                'data': "responds ? old_data : ${l.dw}'d0",
                'lineMetadata': "responds ? old_metadata : ${l.mw}'d0",
                'requestContext': request('requestContext'),
                'result': "${l.rw}'d0",
              })};
  assign port_${p}_eviction_cache_eviction=${_concat(d.evictionFields, {
                'token': request('token'),
                'cause': "${l.causeWidth}'(invalidating)",
                'address': "invalidating ? ${request('address')} : victim",
                'data': 'old_data',
                'lineMetadata': 'old_metadata',
                'requestContext': request('requestContext'),
              })};''').join()}
endmodule
''';
}

/// Packs [values] most-significant field first, in the order of [fields].
String _concat(Map<String, int> fields, Map<String, String> values) {
  final parts = [
    for (final name in fields.keys.toList().reversed)
      "${fields[name]}'(${values[name]!})",
  ];
  return '{${parts.join(', ')}}';
}
