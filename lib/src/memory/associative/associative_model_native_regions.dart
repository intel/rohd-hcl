// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// associative_model_native_regions.dart
// Symbolic address-region aggregation for native associative models.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

/// Address-cube aggregation for native associative behavioral models.
const systemCAssociativeRegionDefinition = '''
#ifndef ROHD_HCL_ASSOCIATIVE_REGIONS
#define ROHD_HCL_ASSOCIATIVE_REGIONS
#include <algorithm>
#include <limits>
template<int K, int I, bool PreserveHighImpedance=false> struct RohdHclAssociativeRegions {
  using bit=sc_dt::sc_logic;
  using storage=RohdHclSystemCSparseStorage<K+1,PreserveHighImpedance>;
  using region=typename storage::region;
  using word=typename storage::word;
  static std::string address(unsigned long long index) {
    return sc_dt::sc_lv<I>(index).to_string();
  }
  static std::string limit(unsigned long long count) {
    return sc_dt::sc_lv<I+1>(count).to_string();
  }
  static unsigned long long minimum(const std::string& pattern) {
    unsigned long long result=0;
    for(std::size_t p=0;p<pattern.size();++p) if(pattern[p]=='1') {
      auto bit=pattern.size()-p-1;
      if(bit>=64) return std::numeric_limits<unsigned long long>::max();
      result|=1ULL<<bit;
    }
    return result;
  }
  static bool maximum_before(std::string pattern,
      unsigned long long bound, unsigned long long& result) {
    if(minimum(pattern)>=bound) return false;
    for(auto& c:pattern) if(c!='0' && c!='1') {
      c='1'; if(minimum(pattern)>=bound) c='0';
    }
    result=minimum(pattern); return true;
  }
  static std::vector<region> implicit(const storage& entries,
      unsigned long long count,const word& absent) {
    return entries.implicit_regions(std::string(I,'X'),limit(count),absent);
  }
  static std::vector<region> all(const storage& entries,
      unsigned long long count,const word& absent,
      const std::vector<std::string>& split_patterns={}) {
    auto result=entries.implicit_regions(
        std::string(I,'X'),limit(count),absent,true,split_patterns);
    for(const auto& item:entries.explicit_entries())
      result.push_back({item.first,item.second,1});
    return result;
  }
  static void assign(storage& entries,const std::string& pattern,
      const word& value,unsigned long long count) {
    entries.write_batch({typename storage::transform{
        pattern,value,value,value,value}},limit(count));
  }
  static bit match(const word& entry,const sc_dt::sc_lv<K>& key) {
    bit result=entry[K];
    for(int b=0;b<K;++b) {
      bit a=entry[b], v=key[b];
      bool known_a=a==sc_dt::SC_LOGIC_0 || a==sc_dt::SC_LOGIC_1;
      bool known_v=v==sc_dt::SC_LOGIC_0 || v==sc_dt::SC_LOGIC_1;
      result=result & (known_a && known_v ? bit(a==v) : bit(sc_dt::SC_LOGIC_X));
    }
    return result;
  }
  template<int S> static std::pair<bit,sc_dt::sc_lv<S>> select(
      const std::vector<region>& regions,const sc_dt::sc_lv<K>& key,
      bool highest,unsigned long long count) {
    unsigned long long first=count, threshold=count, any=0, baseline=0;
    bit found=sc_dt::SC_LOGIC_0, first_match=sc_dt::SC_LOGIC_0;
    for(const auto& item:regions) {
      bit matched=match(item.value,key);
      found=found | matched;
      if(matched==sc_dt::SC_LOGIC_0) continue;
      auto low=minimum(item.pattern);
      unsigned long long high=0;
      maximum_before(item.pattern,count,high);
      any|=high;
      if(low<first) { first=low; first_match=matched; }
      if(matched==sc_dt::SC_LOGIC_1) {
        baseline=std::max(baseline,high);
      } else {
        auto positive=low;
        if(!positive) for(int b=0;b<I && b<64;++b) {
          auto p=I-b-1;
          if(item.pattern[p]=='0' || item.pattern[p]=='1') continue;
          auto candidate=item.pattern; candidate[p]='1';
          auto minimum_candidate=minimum(candidate);
          if(minimum_candidate<count) {
            positive=minimum_candidate; break;
          }
        }
        if(positive) threshold=std::min(threshold,positive);
      }
    }
    sc_dt::sc_lv<S> selected(0);
    if(first==count) return {found,selected};
    if(!highest && first_match==sc_dt::SC_LOGIC_1)
      selected=sc_dt::sc_lv<S>(first);
    else if(highest && threshold==count)
      selected=sc_dt::sc_lv<S>(baseline);
    else {
      if(!highest) { threshold=0; baseline=0; }
      else {
        baseline=0;
        for(const auto& item:regions) {
          unsigned long long candidate=0;
          if(match(item.value,key)==sc_dt::SC_LOGIC_1 &&
              maximum_before(item.pattern,threshold,candidate))
            baseline=std::max(baseline,candidate);
        }
      }
      unsigned long long all=baseline;
      any=baseline;
      for(const auto& item:regions) {
        if(match(item.value,key)==sc_dt::SC_LOGIC_0) continue;
        unsigned long long high=0;
        if(!maximum_before(item.pattern,count,high) || high<threshold) continue;
        for(int b=0;b<S;++b) {
          auto p=I-b-1;
          if(item.pattern[p]!='0') {
            auto candidate=item.pattern; candidate[p]='1';
            unsigned long long last=0;
            if(maximum_before(candidate,count,last) && last>=threshold) any|=1ULL<<b;
          }
          if(item.pattern[p]!='1') {
            auto candidate=item.pattern; candidate[p]='0';
            unsigned long long last=0;
            if(maximum_before(candidate,count,last) && last>=threshold) all&=~(1ULL<<b);
          }
        }
      }
      for(int b=0;b<S;++b)
        selected[b]=((all^any)&(1ULL<<b)) ? bit(sc_dt::SC_LOGIC_X)
            : bit(((all>>b)&1)!=0);
    }
    return {found,selected};
  }
};
#endif
''';
