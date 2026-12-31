// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// systemc_storage.dart
// Shared sparse four-state storage emitted by behavioral SystemC exporters.
//
// 2026 November 7
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

/// C++ storage shared by generated behavioral models in one translation unit.
///
/// Families own address interpretation, missing-word values, and timing. The
/// storage normally normalizes Z to X on writes and copies state for snapshots.
/// Register-file models opt out to match direct-flop simulation.
/// Live entries are hashed; snapshot entries retain canonical address ordering.
const systemCSparseStorageDefinition = '''
#ifndef ROHD_HCL_SYSTEMC_SPARSE_STORAGE_DEFINED
#define ROHD_HCL_SYSTEMC_SPARSE_STORAGE_DEFINED
#include <systemc>
#include <map>
#include <functional>
#include <unordered_map>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>
template<int Width, bool PreserveHighImpedance=false>
class RohdHclSystemCSparseStorage {
public:
  using word = sc_dt::sc_lv<Width>;
  struct transform {
    std::string pattern;
    word zero, one, unknown, high_impedance;
  };
  struct uncertain_write {
    std::string pattern; word affected;
    std::vector<transform> writes;
    std::string limit;
    bool simultaneous=false;
  };
  struct region { std::string pattern; word value; unsigned long long count; };
  struct image {
    std::map<std::string, word> entries;
    std::vector<uncertain_write> uncertain;
  };

  bool contains(const std::string& address) const {
    return state_.entries.find(address)!=state_.entries.end();
  }
  const auto& explicit_entries() const { return state_.entries; }
  word read(const std::string& address, const word& absent) const {
    auto it=state_.entries.find(address);
    if(it!=state_.entries.end()) return it->second;
    word result=absent;
    for(const auto& write:state_.uncertain)
      apply_symbolic(result,address,write);
    return result;
  }
  void write(const std::string& address, word value) {
    normalize(value);
    state_.entries.insert_or_assign(address,value);
  }
  void write_uncertain(const std::string& pattern, const word& affected) {
    validate(pattern,affected);
    auto next=state_;
    for(auto& entry:next.entries)
      if(matches(pattern,entry.first)) apply(entry.second,affected);
    next.uncertain.push_back({pattern,affected});
    state_=std::move(next);
  }
  void write_batch(const std::vector<transform>& writes,
                   const std::string& limit) {
    uncertain_write effect{"",word(0),writes,limit,true};
    validate_effect(effect);
    auto next=state_;
    for(auto& entry:next.entries)
      apply_symbolic(entry.second,entry.first,effect);
    next.uncertain.push_back(effect);
    state_=std::move(next);
  }
  std::vector<region> implicit_regions(const std::string& pattern,
      const std::string& limit, const word& absent,
      bool split_overrides=true,
      std::vector<std::string> constraints={}) const {
    for(const auto& effect:state_.uncertain) {
      if(effect.simultaneous) {
        for(const auto& write:effect.writes) constraints.push_back(write.pattern);
      } else constraints.push_back(effect.pattern);
    }
    if(split_overrides)
      for(const auto& entry:state_.entries) constraints.push_back(entry.first);
    std::vector<region> result;
    std::function<void(std::string)> visit=[&](std::string cube) {
      auto total=compatible_count(cube,limit);
      if(!total) return;
      unsigned long long allocated=0;
      for(const auto& entry:state_.entries)
        if("0"+entry.first<limit && matches(cube,entry.first)) ++allocated;
      if(allocated==total) return;
      int split=-1;
      for(const auto& constraint:constraints) {
        if(constraint.size()!=cube.size()) continue;
        bool overlaps=true;
        int candidate=-1;
        for(std::size_t bit=0;bit<cube.size();++bit) {
          bool a=cube[bit]=='0' || cube[bit]=='1';
          bool b=constraint[bit]=='0' || constraint[bit]=='1';
          if(a && b && cube[bit]!=constraint[bit]) { overlaps=false; break; }
          if(!a && b) candidate=static_cast<int>(bit);
        }
        if(overlaps && candidate>=0) { split=candidate; break; }
      }
      if(split<0)
        for(const auto& effect:state_.uncertain) {
          if(!effect.simultaneous || effect.limit>=limit) continue;
          auto inside=compatible_count(cube,effect.limit);
          if(inside && inside<total) {
            for(std::size_t bit=0;bit<cube.size();++bit)
              if(cube[bit]!='0' && cube[bit]!='1') {
                split=static_cast<int>(bit); break;
              }
            break;
          }
        }
      if(split>=0) {
        cube[split]='0'; visit(cube);
        cube[split]='1'; visit(cube);
        return;
      }
      std::string address=cube;
      for(auto& bit:address) if(bit!='1') bit='0';
      word value=absent;
      for(const auto& effect:state_.uncertain)
        apply_symbolic(value,address,effect);
      result.push_back({cube,value,total-allocated});
    };
    visit(pattern);
    return result;
  }
  void erase(const std::string& address) { state_.entries.erase(address); }
  void clear() { state_.entries.clear(); state_.uncertain.clear(); }
  image snapshot() const {
    image saved;
    saved.entries.insert(state_.entries.begin(),state_.entries.end());
    saved.uncertain=state_.uncertain;
    return saved;
  }
  void restore(const image& saved) {
    live_state next;
    next.entries.insert(saved.entries.begin(),saved.entries.end());
    next.uncertain=saved.uncertain;
    for(auto& entry:next.entries) normalize(entry.second);
    for(const auto& write:next.uncertain) validate_effect(write);
    state_=std::move(next);
  }
private:
  struct live_state {
    std::unordered_map<std::string, word> entries;
    std::vector<uncertain_write> uncertain;
  };
  live_state state_;
  static void normalize(word& value) {
    if(PreserveHighImpedance) return;
    for(int bit=0;bit<Width;++bit)
      if(value[bit]==sc_dt::SC_LOGIC_Z) value[bit]=sc_dt::SC_LOGIC_X;
  }
  static void validate(const std::string& pattern, const word& affected) {
    bool unknown=false;
    for(char c:pattern) {
      if(c=='X' || c=='Z') unknown=true;
      else if(c!='0' && c!='1')
        throw std::invalid_argument("Invalid symbolic address");
    }
    if(!unknown || !affected.is_01())
      throw std::invalid_argument("Invalid symbolic write");
  }
  static void validate_effect(const uncertain_write& effect) {
      if(!effect.simultaneous) { validate(effect.pattern,effect.affected); return; }
      if(effect.limit.empty() ||
          effect.limit.find_first_not_of("01")!=std::string::npos)
        throw std::invalid_argument("Invalid symbolic bound");
      for(const auto& write:effect.writes)
        if(write.pattern.size()+1!=effect.limit.size() ||
            write.pattern.find_first_not_of("01XZ")!=std::string::npos)
          throw std::invalid_argument("Invalid symbolic transform");
    }
    static unsigned long long compatible_count(
        const std::string& pattern,const std::string& limit) {
      unsigned long long less=0,equal=1;
      for(std::size_t bit=0;bit<limit.size();++bit) {
        char p=bit==0 ? '0' : pattern[bit-1];
        bool zero=p!='1',one=p!='0',bound=limit[bit]=='1';
        if(zero && one) less*=2;
        if(bound && zero) less+=equal;
        if(bound ? !one : !zero) equal=0;
      }
      return less;
    }
    static word transformed(const word& old,const transform& write) {
      word result;
      for(int bit=0;bit<Width;++bit)
        result[bit]=old[bit]==sc_dt::SC_LOGIC_0 ? write.zero[bit]
            : old[bit]==sc_dt::SC_LOGIC_1 ? write.one[bit]
            : old[bit]==sc_dt::SC_LOGIC_Z ? write.high_impedance[bit]
            : write.unknown[bit];
      return result;
    }
    static void apply_symbolic(word& value,const std::string& address,
                               const uncertain_write& effect) {
      if(!effect.simultaneous) {
        if(matches(effect.pattern,address)) apply(value,effect.affected);
        return;
      }
      if("0"+address>=effect.limit) return;
      const word before=value;
      for(const auto& write:effect.writes)
        if(matches(write.pattern,address)) value=transformed(before,write);
      normalize(value);
    }
  static bool matches(const std::string& pattern, const std::string& address) {
    if(pattern.size()!=address.size()) return false;
    for(std::size_t i=0;i<pattern.size();++i)
      if(pattern[i]!='X' && pattern[i]!='Z' && pattern[i]!=address[i])
        return false;
    return true;
  }
  static void apply(word& value, const word& affected) {
    for(int bit=0;bit<Width;++bit)
      if(affected[bit]==sc_dt::SC_LOGIC_1) value[bit]=sc_dt::SC_LOGIC_X;
  }
};
#endif
''';
