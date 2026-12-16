// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// cache_model_systemc.dart
// Whole-cache four-state SystemC execution backend.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
// ROHD's sanitizer rejects reserved identifiers as well as invalid characters.
// ignore: implementation_imports
import 'package:rohd/src/utilities/sanitizer.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';
import 'package:rohd_hcl/src/memory/behavioral/systemc_two_state_adapter.dart';
import 'package:rohd_hcl/src/memory/cache/cache_model_description.dart';
import 'package:rohd_hcl/src/memory/cache/cache_model_serialized_backends.dart';

/// Generates the concurrent round-robin cache, not the serialized RTL cache.
String generateCacheModelSystemC(
    CacheModelDescription d, String className, SystemCModelOptions options) {
  if (!Sanitizer.isSanitary(className)) {
    throw ArgumentError.value(className, 'className', 'Invalid identifier.');
  }
  if (d.serialized) {
    return generateSerializedCacheModelSystemC(d, className, options);
  }
  if (options.portType == SystemCModelPortType.twoState) {
    final core = '${className}__RohdHclCacheCore';
    return generateTwoStateSystemCAdapter(
      className: className,
      coreClassName: core,
      coreSource:
          generateCacheModelSystemC(d, core, const SystemCModelOptions()),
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
  final a = d.requestFields['address']!;
  final data = d.requestFields['data']!;
  final meta = d.requestFields['lineMetadata']!;
  final token = d.requestFields['token']!;
  final mask = d.requestFields['writeMask']!;
  final context = d.requestFields['requestContext']!;
  final rq = d.packedWidth(d.requestFields);
  final rs = d.packedWidth(d.responseFields);
  final ev = d.packedWidth(d.evictionFields);
  String type(int w) => w == 1 ? 'bit' : 'sc_dt::sc_lv<$w>';
  String field(String variable, Map<String, int> fields, String name) {
    final low = d.offset(fields, name);
    return '$variable.range(${low + fields[name]! - 1},$low)';
  }

  String setField(String variable, Map<String, int> fields, String name,
          String expression) =>
      '${field(variable, fields, name)}=$expression;';
  return '''
#pragma once
#include <systemc>
#include <array>
#include <algorithm>
#include <cctype>
#include <cstdint>
#include <deque>
#include <limits>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <sstream>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>

SC_MODULE($className) {
  using bit=sc_dt::sc_logic;
  using Address=sc_dt::sc_lv<$a>;
  using Data=sc_dt::sc_lv<$data>;
  using Metadata=sc_dt::sc_lv<$meta>;
  using Token=sc_dt::sc_lv<$token>;
  using Mask=sc_dt::sc_lv<$mask>;
  using Context=sc_dt::sc_lv<$context>;
  using Request=sc_dt::sc_lv<$rq>;
  using Response=sc_dt::sc_lv<$rs>;
  using Eviction=sc_dt::sc_lv<$ev>;
  ${d.inputPorts.entries.map((p) => 'sc_core::sc_in<${type(p.value)}> ${p.key}{"${p.key}"};').join('\n  ')}
  ${d.outputPorts.entries.map((p) => 'sc_core::sc_out<${type(p.value)}> ${p.key}{"${p.key}"};').join('\n  ')}
  struct Line { Address address; Data data; Metadata metadata; };
  struct Pending {
    long long way; bool hit;
    std::optional<Data> before_data;
    std::optional<Metadata> before_metadata;
  };
  struct Transaction {
    int port=0, operation=0;
    Address address;
    Token token;
    Data data;
    Mask mask;
    Metadata metadata;
    Context context;
    std::int64_t eligible=0;
    std::optional<Line> eviction;
    int cause=-1;
    std::optional<Pending> pending;
    int status=-1;
    std::optional<Data> response_data;
    std::optional<Metadata> response_metadata;
  };
  using Tx=std::shared_ptr<Transaction>;
  struct AddressLess {
    bool operator()(const std::string& a,const std::string& b) const {
      return a.size()!=b.size() ? a.size()<b.size() : a<b;
    }
  };
  struct State {
    std::unordered_map<long long,std::map<long long,Line>> lines;
    std::unordered_map<long long,long long> next;
    std::vector<Tx> transactions;
    std::array<std::deque<Tx>,${d.portCount}> offers;
    std::map<std::string,Line,AddressLess> backing;
    std::int64_t cycle=0;
  } state;
  static const std::map<long long,Line>& read_set(const State& image,long long set) {
    static const std::map<long long,Line> empty;
    auto found=image.lines.find(set);
    return found==image.lines.end() ? empty : found->second;
  }
  static std::optional<Line> resident(const State& image,long long set,long long way) {
    const auto& ways=read_set(image,set);
    auto found=ways.find(way);
    return found==ways.end() ? std::optional<Line>{} : found->second;
  }
  static long long next_way(const State& image,long long set) {
    auto found=image.next.find(set);
    return found==image.next.end() ? 0 : found->second;
  }
  bit old_clock{sc_dt::SC_LOGIC_X};
  sc_core::sc_event changed;
  static bool known(bit x) {
    return x==sc_dt::SC_LOGIC_0 || x==sc_dt::SC_LOGIC_1;
  }
  static bool one(bit x) { return x==sc_dt::SC_LOGIC_1; }
  template<int W> static sc_dt::sc_lv<W> normalize(sc_dt::sc_lv<W> value) {
    for(int i=0;i<W;++i) if(bit(value[i])==sc_dt::SC_LOGIC_Z)
      value[i]=sc_dt::SC_LOGIC_X;
    return value;
  }
  static std::string hex(const Address& address) {
    if(!address.is_01()) throw std::invalid_argument("Unknown cache address");
    const char* digits="0123456789abcdef";
    std::string result;
    for(int start=${((a + 3) ~/ 4 - 1) * 4};start>=0;start-=4) {
      int value=0;
      for(int b=0;b<4 && start+b<$a;++b)
        if(bit(address[start+b])==sc_dt::SC_LOGIC_1) value|=1<<b;
      if(value || !result.empty()) result+=digits[value];
    }
    return result.empty() ? "0" : result;
  }
  static Address address_bits(const std::string& text) {
    if(text.empty() || text.size()>${(a + 3) ~/ 4} ||
       (text.size()>1 && text[0]=='0') ||
       text.find_first_not_of("0123456789abcdef")!=std::string::npos)
      throw std::invalid_argument("Invalid cache address");
    Address result(0);
    int offset=0;
    for(auto it=text.rbegin();it!=text.rend();++it) {
      int value=*it<='9' ? *it-'0' : *it-'a'+10;
      for(int b=0;b<4;++b,++offset) {
        if(offset<$a) result[offset]=bit(bool(value & (1<<b)));
        else if(value & (1<<b))
          throw std::invalid_argument("Cache address out of range");
      }
    }
    return result;
  }
  static long long set_of(const Address& address) {
    sc_dt::sc_biguint<$a> value(address);
    return (value % ${d.setCount}).to_uint64();
  }
  static Data merge(const Data& old_data,const Data& new_data,const Mask& mask) {
    Data value;
    for(int b=0;b<$data;++b) {
      bit enable=mask[b/${data ~/ mask}], old=old_data[b], next=new_data[b];
      value[b]=enable==sc_dt::SC_LOGIC_0 ? old :
          enable==sc_dt::SC_LOGIC_1 ? next :
          known(old) && old==next ? old : bit(sc_dt::SC_LOGIC_X);
    }
    return value;
  }
  Line backing_read(const Address& address) const {
    auto it=state.backing.find(hex(address));
    return it==state.backing.end()
      ? Line{address,Data(sc_dt::SC_LOGIC_X),Metadata(sc_dt::SC_LOGIC_X)}
      : it->second;
  }
  static void finish(Transaction& txn,int status,
      std::optional<Data> data={},std::optional<Metadata> metadata={}) {
    txn.status=status;
    txn.response_data=data.value_or(Data(0));
    txn.response_metadata=metadata.value_or(Metadata(0));
  }
  void commit(Transaction& txn) {
    auto pending=txn.pending.value();
    auto set=set_of(txn.address);
    if(txn.operation==3) {
      auto found=state.lines.find(set);
      if(found!=state.lines.end()) {
        found->second.erase(pending.way);
        if(found->second.empty()) state.lines.erase(found);
      }
    }
    else {
      Data data=(txn.operation==2 || txn.operation==5)
        ? merge(pending.before_data.value(),txn.data,txn.mask)
        : txn.operation==4 ? pending.before_data.value() : txn.data;
      Metadata metadata=txn.operation==4 ? pending.before_metadata.value() : txn.metadata;
      state.lines[set][pending.way]=Line{txn.address,normalize(data),normalize(metadata)};
      if(!pending.hit) state.next[set]=(pending.way+1)%${d.waysPerSet};
    }
    if(txn.operation==1) finish(txn,2);
    else finish(txn,pending.hit ? 0 : 1,pending.before_data,pending.before_metadata);
    txn.pending.reset();
  }
  void begin(Transaction& txn,const Tx& owner) {
    long long set=set_of(txn.address), way=-1;
    const auto& ways=read_set(state,set);
    for(const auto& item:ways)
      if(item.second.address==txn.address) { way=item.first; break; }
    bool hit=way>=0;
    if(txn.operation<0 || txn.operation>5) { finish(txn,3); return; }
    if(!hit && txn.operation!=1 && txn.operation!=4 && txn.operation!=5) {
      finish(txn,1); return;
    }
    if(hit && (txn.operation==0 || txn.operation==4)) {
      finish(txn,0,ways.at(way).data,ways.at(way).metadata); return;
    }
    std::optional<Data> before_data;
    std::optional<Metadata> before_metadata;
    if(hit) { before_data=ways.at(way).data; before_metadata=ways.at(way).metadata; }
    else if(txn.operation==4 || txn.operation==5) {
      auto fetched=backing_read(txn.address);
      before_data=fetched.data; before_metadata=fetched.metadata;
    }
    if(!hit) {
      way=next_way(state,set);
      if(ways.size()<${d.waysPerSet}u)
        while(ways.count(way)) way=(way+1)%${d.waysPerSet};
    }
    txn.pending=Pending{way,hit,before_data,before_metadata};
    auto victim=txn.operation==3 || !hit
        ? resident(state,set,way) : std::optional<Line>{};
    if(!victim) commit(txn);
    else {
      txn.eviction=victim; txn.cause=txn.operation==3 ? 1 : 0;
      state.offers[txn.port].push_back(owner);
    }
  }
  void drive() {
    int available=${d.maxOutstanding}-int(state.transactions.size());
    bool uncertain=false;
    bit rst=reset.read();
    ${List.generate(d.portCount, (p) => '''
    {
      bit valid=port_${p}_request_valid.read();
      Request request=port_${p}_request_cache_request.read();
      Token token=${field('request', d.requestFields, 'token')};
      bool conflict=false;
      for(const auto& t:state.transactions)
        if(t->port==$p && t->token==token) conflict=true;
      conflict=one(valid) && token.is_01() && conflict;
      bool token_unknown=one(valid) && !token.is_01();
      bool unknown=!known(rst) || (rst==sc_dt::SC_LOGIC_0 &&
          (uncertain || !known(valid) || token_unknown));
      port_${p}_tokenConflict.write(one(rst) ? bit(false) :
          token_unknown || !known(valid) || !known(rst) ? bit(sc_dt::SC_LOGIC_X) :
          bit(conflict));
      bit ready=one(rst) ? bit(false) : unknown ? bit(sc_dt::SC_LOGIC_X) :
          bit(available>0 && !conflict);
      port_${p}_request_ready.write(ready);
      if(one(ready) && one(valid)) --available;
      else if(!known(ready) && available>0) uncertain=true;
      Tx response;
      for(const auto& t:state.transactions) if(t->port==$p) {
        if(t->status>=0) response=t; break;
      }
      Tx eviction=state.offers[$p].empty() ? Tx{} : state.offers[$p].front();
      port_${p}_response_valid.write(one(rst) ? bit(false) :
          !known(rst) ? bit(sc_dt::SC_LOGIC_X) : bit(bool(response)));
      port_${p}_eviction_valid.write(one(rst) ? bit(false) :
          !known(rst) ? bit(sc_dt::SC_LOGIC_X) : bit(bool(eviction)));
      if(response) {
        Response value(0);
        ${setField('value', d.responseFields, 'token', 'response->token')}
        ${setField('value', d.responseFields, 'status', 'sc_dt::sc_lv<2>(response->status)')}
        ${setField('value', d.responseFields, 'data', 'response->response_data.value()')}
        ${setField('value', d.responseFields, 'lineMetadata', 'response->response_metadata.value()')}
        ${setField('value', d.responseFields, 'requestContext', 'response->context')}
        port_${p}_response_cache_response.write(value);
      }
      if(eviction) {
        Eviction value(0);
        ${setField('value', d.evictionFields, 'token', 'eviction->token')}
        ${setField('value', d.evictionFields, 'cause', 'sc_dt::sc_lv<${d.evictionFields['cause']}>(eviction->cause)')}
        ${setField('value', d.evictionFields, 'address', 'eviction->eviction->address')}
        ${setField('value', d.evictionFields, 'data', 'eviction->eviction->data')}
        ${setField('value', d.evictionFields, 'lineMetadata', 'eviction->eviction->metadata')}
        ${setField('value', d.evictionFields, 'requestContext', 'eviction->context')}
        port_${p}_eviction_cache_eviction.write(value);
      }
    }''').join()}
  }
  void tick() {
    bit clock=clk.read(), previous=old_clock; old_clock=clock;
    if(!known(clock) || (one(clock) && !known(previous)))
      SC_REPORT_FATAL("$className","Cache requires known clock transitions");
    if(previous!=sc_dt::SC_LOGIC_0 || !one(clock)) return;
    if(!known(reset.read()))
      SC_REPORT_FATAL("$className","Cache sampled unknown reset");
    if(one(reset.read())) {
      auto backing=std::move(state.backing); state=State{};
      state.backing=std::move(backing);
      changed.notify(sc_core::SC_ZERO_TIME); return;
    }
    std::array<bool,${d.portCount}> accept{}, respond{}, evict{};
    std::array<Request,${d.portCount}> requests;
    ${List.generate(d.portCount, (p) => '''
    {
      bit valid=port_${p}_request_valid.read(), ready=port_${p}_request_ready.read();
      bit rv=port_${p}_response_valid.read(), rr=port_${p}_response_ready.read();
      bit ev=port_${p}_eviction_valid.read(), er=port_${p}_eviction_ready.read();
      if(!known(valid) || (one(valid) && !known(ready)) ||
         (one(rv) && !known(rr)) || (one(ev) && !known(er)))
        SC_REPORT_FATAL("$className","Cache sampled unknown handshake");
      accept[$p]=one(valid) && one(ready);
      respond[$p]=one(rv) && one(rr); evict[$p]=one(ev) && one(er);
      requests[$p]=port_${p}_request_cache_request.read();
    }''').join()}
    if(state.cycle==std::numeric_limits<std::int64_t>::max())
      SC_REPORT_FATAL("$className","Cache cycle overflow");
    ++state.cycle;
    for(int p=0;p<${d.portCount};++p) {
      if(respond[p]) {
        auto it=std::find_if(state.transactions.begin(),state.transactions.end(),
            [p](const Tx& t){ return t->port==p; });
        state.transactions.erase(it);
      }
      if(evict[p]) {
        auto txn=state.offers[p].front(); state.offers[p].pop_front();
        auto victim=txn->eviction.value();
        state.backing[hex(victim.address)]=victim;
        txn->eviction.reset(); commit(*txn);
      }
    }
    for(int p=0;p<${d.portCount};++p) if(accept[p]) {
      const auto& request=requests[p];
      sc_dt::sc_lv<${d.requestFields['operation']}> operation=${field('request', d.requestFields, 'operation')};
      Address address=${field('request', d.requestFields, 'address')};
      Token token=${field('request', d.requestFields, 'token')};
      if(!operation.is_01() || !address.is_01() || !token.is_01())
        SC_REPORT_FATAL("$className","Cache requires known accepted operation, address and token");
      auto txn=std::make_shared<Transaction>();
      sc_dt::sc_biguint<${d.requestFields['operation']}> op(operation);
      txn->port=p; txn->operation=op<=5 ? op.to_int() : -1;
      txn->address=address; txn->token=token;
      txn->data=${field('request', d.requestFields, 'data')};
      txn->mask=${field('request', d.requestFields, 'writeMask')};
      txn->metadata=${field('request', d.requestFields, 'lineMetadata')};
      txn->context=${field('request', d.requestFields, 'requestContext')};
      if(state.cycle>std::numeric_limits<std::int64_t>::max()-${d.operationLatency})
        SC_REPORT_FATAL("$className","Cache eligible cycle overflow");
      txn->eligible=state.cycle+${d.operationLatency};
      state.transactions.push_back(txn);
    }
    int begun=0;
    std::set<long long> blocked;
    for(auto& txn:state.transactions) {
      if(txn->status>=0) continue;
      auto set=set_of(txn->address);
      if(blocked.count(set)) continue;
      if(txn->eviction || txn->eligible>state.cycle || begun==${d.operationsPerCycle}) {
        blocked.insert(set); continue;
      }
      begin(*txn,txn); ++begun;
      if(txn->status<0) blocked.insert(set);
    }
    changed.notify(sc_core::SC_ZERO_TIME);
  }
  void require_boundary() const {
    if(sc_core::sc_get_status()==sc_core::SC_RUNNING ||
       sc_core::sc_pending_activity_at_current_time() ||
       !known(clk.read()) || old_clock!=clk.read())
      throw std::logic_error("Cache image requires settled paused known clock");
  }
  static void write_line(std::ostream& out,const std::optional<Line>& line) {
    out << (line ? 1 : 0) << "\\n";
    if(line) out << hex(line->address) << "\\n" << line->data.to_string()
        << "\\n" << line->metadata.to_string() << "\\n";
  }
  std::string portable_execution_image() const {
    require_boundary();
    std::ostringstream out;
    out << "RHCL_CACHE_EXEC_V2\\n${d.identity}\\n" << clk.read().to_char()
        << "\\n" << state.cycle << "\\n";
    for(int set=0;set<${d.setCount};++set) out << next_way(state,set) << "\\n";
    for(int set=0;set<${d.setCount};++set)
      for(int way=0;way<${d.waysPerSet};++way)
        write_line(out,resident(state,set,way));
    out << state.transactions.size() << "\\n";
    for(const auto& t:state.transactions) {
      out << t->port << "\\n" << t->operation << "\\n" << hex(t->address)
          << "\\n" << t->token.to_string() << "\\n" << t->data.to_string()
          << "\\n" << t->mask.to_string() << "\\n" << t->metadata.to_string()
          << "\\n" << t->context.to_string() << "\\n" << t->eligible << "\\n";
      write_line(out,t->eviction);
      out << t->cause << "\\n" << (t->pending ? 1 : 0) << "\\n";
      if(t->pending) {
        auto& pending=t->pending.value();
        out << pending.way << "\\n" << pending.hit << "\\n"
            << (pending.before_data ? pending.before_data->to_string() : "-") << "\\n"
            << (pending.before_metadata ? pending.before_metadata->to_string() : "-") << "\\n";
      }
      out << t->status << "\\n"
          << (t->response_data ? t->response_data->to_string() : "-") << "\\n"
          << (t->response_metadata ? t->response_metadata->to_string() : "-") << "\\n";
    }
    for(const auto& offers:state.offers) {
      out << offers.size() << "\\n";
      for(const auto& t:offers)
        out << std::distance(state.transactions.begin(),
            std::find(state.transactions.begin(),state.transactions.end(),t)) << "\\n";
    }
    out << state.backing.size() << "\\n";
    for(const auto& entry:state.backing)
      out << entry.first << "\\n" << entry.second.data.to_string()
          << "\\n" << entry.second.metadata.to_string() << "\\n";
    return out.str();
  }
  static std::string take(std::istream& input) {
    std::string value;
    if(!(input >> value)) throw std::invalid_argument("Truncated cache image");
    return value;
  }
  static std::int64_t number(std::istream& input,std::int64_t min,std::int64_t max) {
    auto text=take(input);
    if(text.empty() || text=="-" || text=="-0" ||
       (text.size()>1 && text[0]=='0') ||
       (text[0]=='-' && text.size()>2 && text[1]=='0') ||
       text.find_first_not_of("0123456789",text[0]=='-' ? 1 : 0)!=std::string::npos)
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
    return sc_dt::sc_lv<W>(text.c_str());
  }
  template<int W> static std::optional<sc_dt::sc_lv<W>> optional_bits(std::istream& input) {
    auto text=take(input);
    return text=="-" ? std::optional<sc_dt::sc_lv<W>>{} : bits<W>(text);
  }
  static Line read_line(std::istream& input) {
    Address address=address_bits(take(input));
    Data data=bits<$data>(take(input),true);
    Metadata metadata=bits<$meta>(take(input),true);
    return {address,data,metadata};
  }
  static bool same_line(const Line& a,const Line& b) {
    return a.address==b.address && a.data==b.data && a.metadata==b.metadata;
  }
  void restore_portable_execution_image(const std::string& text) {
    require_boundary();
    std::istringstream input(text);
    if(take(input)!="RHCL_CACHE_EXEC_V2" || take(input)!="${d.identity}")
      throw std::invalid_argument("Cache image configuration mismatch");
    auto phase=take(input);
    if(phase!="0" && phase!="1") throw std::invalid_argument("Invalid cache phase");
    if(phase[0]!=clk.read().to_char()) throw std::logic_error("Cache image phase mismatch");
    State saved;
    saved.cycle=number(input,0,std::numeric_limits<std::int64_t>::max());
    for(int set=0;set<${d.setCount};++set) {
      int value=int(number(input,0,${d.waysPerSet - 1}));
      if(value) saved.next[set]=value;
    }
    for(int s=0;s<${d.setCount};++s) {
      std::set<std::string> seen;
      for(int way=0;way<${d.waysPerSet};++way) if(number(input,0,1)) {
        auto line=read_line(input);
        if(set_of(line.address)!=s || !seen.insert(hex(line.address)).second)
          throw std::invalid_argument("Invalid resident cache address");
        saved.lines[s][way]=line;
      }
    }
    auto count=number(input,0,${d.maxOutstanding});
    std::set<std::string> tokens;
    for(int i=0;i<count;++i) {
      auto t=std::make_shared<Transaction>();
      t->port=int(number(input,0,${d.portCount - 1}));
      t->operation=int(number(input,-1,5)); t->address=address_bits(take(input));
      t->token=bits<$token>(take(input));
      if(!t->token.is_01() ||
         !tokens.insert(std::to_string(t->port)+":"+t->token.to_string()).second)
        throw std::invalid_argument("Invalid cache token");
      t->data=bits<$data>(take(input)); t->mask=bits<$mask>(take(input));
      t->metadata=bits<$meta>(take(input)); t->context=bits<$context>(take(input));
      t->eligible=number(input,0,std::numeric_limits<std::int64_t>::max());
      if(number(input,0,1)) t->eviction=read_line(input);
      t->cause=int(number(input,-1,1));
      if(number(input,0,1)) {
        Pending pending;
        pending.way=int(number(input,0,${d.waysPerSet - 1}));
        pending.hit=number(input,0,1);
        pending.before_data=optional_bits<$data>(input);
        pending.before_metadata=optional_bits<$meta>(input);
        t->pending=pending;
      }
      t->status=int(number(input,-1,3));
      t->response_data=optional_bits<$data>(input);
      t->response_metadata=optional_bits<$meta>(input);
      if((bool(t->eviction) && t->cause<0) ||
         (!t->eviction && t->cause>=0 && t->status<0) ||
         bool(t->eviction)!=bool(t->pending) ||
         (t->status>=0)!=bool(t->response_data) ||
         (t->status>=0)!=bool(t->response_metadata) ||
         (t->status>=0 && t->pending))
        throw std::invalid_argument("Inconsistent cache transaction");
      if(t->pending) {
        auto& p=t->pending.value();
        if(t->operation<1 || ((t->operation==2 || t->operation==4 ||
           t->operation==5 || p.hit) && (!p.before_data || !p.before_metadata)))
          throw std::invalid_argument("Invalid cache pending state");
        auto set=set_of(t->address);
        const auto line=resident(saved,set,p.way);
        if(!line || !same_line(*line,*t->eviction) ||
           t->eligible>saved.cycle)
          throw std::invalid_argument("Invalid cache victim");
        for(const auto& earlier:saved.transactions)
          if(earlier->status<0 && set_of(earlier->address)==set)
            throw std::invalid_argument("Invalid cache set ordering");
        if(t->cause==1) {
          if(t->operation!=3 || !p.hit || t->eviction->address!=t->address)
            throw std::invalid_argument("Invalid invalidation victim");
        } else if(p.hit || t->eviction->address==t->address ||
            (t->operation!=1 && t->operation!=4 && t->operation!=5))
          throw std::invalid_argument("Invalid replacement victim");
      }
      saved.transactions.push_back(t);
    }
    std::set<int> offered;
    for(int p=0;p<${d.portCount};++p) {
      auto n=number(input,0,count);
      for(int j=0;j<n;++j) {
        int i=int(number(input,0,count-1)); auto t=saved.transactions[i];
        if(!offered.insert(i).second || t->port!=p || !t->eviction)
          throw std::invalid_argument("Invalid cache eviction offer");
        saved.offers[p].push_back(t);
      }
    }
    for(int i=0;i<count;++i)
      if(bool(saved.transactions[i]->eviction)!=bool(offered.count(i)))
        throw std::invalid_argument("Missing cache eviction offer");
    auto n=number(input,0,std::int64_t(text.size()/3));
    for(std::int64_t i=0;i<n;++i) {
      auto line=read_line(input);
      if(!saved.backing.emplace(hex(line.address),line).second)
        throw std::invalid_argument("Duplicate cache backing address");
    }
    std::string extra;
    if(input >> extra || !input.eof())
      throw std::invalid_argument("Trailing cache image data");
    state=std::move(saved);
    changed.notify(sc_core::SC_ZERO_TIME);
  }
  template<int W> static sc_dt::sc_lv<W> bits_of(const char* text) {
    sc_dt::sc_lv<W> value;
    for(int i=0;i<W;i++) value[W-1-i]=sc_dt::sc_logic(text[i]);
    return value;
  }
  SC_CTOR($className) {
${d.initialBacking.entries.map((e) => '    { Line line{bits_of<$a>("${_upper(LogicValue.ofBigInt(e.key, a))}"),bits_of<$data>("${_upper(e.value.data)}"),bits_of<$meta>("${_upper(e.value.metadata)}")}; state.backing[hex(line.address)]=line; }').join('\n')}
    SC_METHOD(tick); sensitive << clk; dont_initialize();
    SC_METHOD(drive); sensitive << changed << reset
      ${List.generate(d.portCount, (p) => '<< port_${p}_request_valid << port_${p}_request_cache_request').join('\n      ')}
      ;
  }
};
''';
}

String _upper(LogicValue value) =>
    value.toString(includeWidth: false).toUpperCase();
