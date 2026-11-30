// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// fifo_systemc_image.dart
// Shared SystemC FIFO four-state and portable-image helpers.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

/// Emits the shared FIFO helpers for ordered clocks and state registers.
String fifoSystemCImageHelpers({
  required String identity,
  required int depth,
  required int dataWidth,
  required int addressWidth,
  required List<({String name, String previous})> clocks,
  required List<({String name, String type, int width, bool scalar})> registers,
}) =>
    '''
  static bool known(bit x) {
    return x==sc_dt::SC_LOGIC_0 || x==sc_dt::SC_LOGIC_1;
  }
  template<int W> static bit equal(const sc_dt::sc_lv<W>& a,
                                   const sc_dt::sc_lv<W>& b) {
    bit result=sc_dt::SC_LOGIC_1;
    for(int i=0;i<W;++i) {
      bit x=a[i], y=b[i];
      bit eq=known(x) && known(y) ? bit(x==y) : bit(sc_dt::SC_LOGIC_X);
      result=result & eq;
    }
    return result;
  }
  template<int W> static sc_dt::sc_lv<W> choose(
      bit select, const sc_dt::sc_lv<W>& yes, const sc_dt::sc_lv<W>& no) {
    if(select==sc_dt::SC_LOGIC_1) return yes;
    if(select==sc_dt::SC_LOGIC_0) return no;
    sc_dt::sc_lv<W> result;
    for(int i=0;i<W;++i)
      result[i]=yes[i]==no[i] ? bit(yes[i]) : bit(sc_dt::SC_LOGIC_X);
    return result;
  }
  static std::string bits(std::string value, std::size_t width) {
    if(value.size()!=width) throw std::invalid_argument("Invalid FIFO width");
    for(char& c:value) {
      c=static_cast<char>(std::toupper(static_cast<unsigned char>(c)));
      if(c!='0' && c!='1' && c!='X' && c!='Z')
        throw std::invalid_argument("Invalid FIFO bit");
    }
    return value;
  }
  void require_boundary() const {
    if(sc_core::sc_get_status()==sc_core::SC_RUNNING ||
       sc_core::sc_pending_activity_at_current_time())
      throw std::logic_error("FIFO image requires a settled paused simulator");
    if(${clocks.map((c) => '!known(${c.name}.read()) || ${c.previous}!=${c.name}.read()').join(' ||\n       ')})
      throw std::logic_error("FIFO image requires settled known clocks");
  }
  std::string portable_execution_image() const {
    require_boundary();
    int n=0;
    for(bool value:present) if(value) ++n;
    std::ostringstream result;
    result << "RHCL_FIFO_EXEC_V1 $identity "
           ${clocks.map((c) => '<< ${c.name}.read().to_char()').join(' ')}
           << " " << n << "\\n";
    for(int i=0;i<$depth;++i)
      if(present[i]) result << address_type(i).to_string() << " "
                            << words[i].to_string() << "\\n";
    ${registers.map((r) => 'result << ${r.name}.${r.scalar ? 'to_char()' : 'to_string()'} << "\\n";').join('\n    ')}
    return result.str();
  }
  void restore_portable_execution_image(const std::string& text) {
    require_boundary();
    std::istringstream input(text);
    std::string magic, identity, phase, count, addr, data, extra;
    if(!(input >> magic >> identity >> phase >> count) ||
       magic!="RHCL_FIFO_EXEC_V1" || identity!="$identity" ||
       phase.size()!=${clocks.length} ||
       phase.find_first_not_of("01")!=std::string::npos ||
       count.empty() || (count.size()>1 && count[0]=='0'))
      throw std::invalid_argument("Invalid FIFO image header");
    if(${clocks.indexed.map((c) => 'phase[${c.$1}]!=${c.$2.name}.read().to_char()').join(' || ')})
      throw std::logic_error("FIFO image clock phase does not match");
    unsigned n=0;
    for(char c:count) {
      if(c<'0' || c>'9' || n>$depth/10 ||
         (n==$depth/10 && unsigned(c-'0')>$depth%10))
        throw std::invalid_argument("Invalid FIFO word count");
      n=n*10+unsigned(c-'0');
    }
    std::array<word,$depth> loaded_words;
    std::array<bool,$depth> loaded_present{};
    for(unsigned i=0;i<n;++i) {
      if(!(input >> addr >> data) || addr.size()!=$addressWidth ||
         addr.find_first_not_of("01")!=std::string::npos)
        throw std::invalid_argument("Invalid FIFO address");
      auto index=std::stoull(addr,nullptr,2);
      if(index >= $depth || loaded_present[index])
        throw std::invalid_argument("Duplicate or out-of-range FIFO address");
      loaded_words[index]=word(bits(data,$dataWidth).c_str());
      loaded_present[index]=true;
    }
    ${registers.map((r) => '''
    std::string text_${r.name};
    if(!(input >> text_${r.name}))
      throw std::invalid_argument("Missing FIFO register");
    ${r.type} loaded_${r.name}(bits(text_${r.name},${r.width})${r.scalar ? '[0]' : '.c_str()'});
    ''').join()}
    if(input >> extra) throw std::invalid_argument("Trailing FIFO image data");
    if(!input.eof()) throw std::invalid_argument("Invalid FIFO image");
    words=loaded_words; present=loaded_present;
    ${registers.map((r) => '${r.name}=loaded_${r.name};').join('\n    ')}
    changed.notify(sc_core::SC_ZERO_TIME);
  }
''';
