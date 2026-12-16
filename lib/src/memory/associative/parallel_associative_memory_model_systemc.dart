// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// parallel_associative_memory_model_systemc.dart
// SystemC implementation of parallel associative memory.
//
// 2026 November 8
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd_hcl/src/memory/associative/associative_memory_contract.dart';
import 'package:rohd_hcl/src/memory/associative/associative_model_native_regions.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';
import 'package:rohd_hcl/src/memory/behavioral/systemc_storage.dart';

/// Legacy name for [ParallelAssociativeMemoryModelDescription].
@Deprecated('Use ParallelAssociativeMemoryModelDescription instead.')
typedef BehavioralParallelAssociativeDescription
    = ParallelAssociativeMemoryModelDescription;

/// Frozen port geometry for a parallel associative behavioral model.
class ParallelAssociativeMemoryModelDescription
    implements ComponentModelDescription {
  /// Entry count.
  final int entryCount;

  /// Key width.
  final int keyWidth;

  /// Index width.
  final int indexWidth;

  /// Number of update ports.
  final int updateCount;

  /// Whether each lookup port exposes the full match vector.
  final List<bool> matchVectors;

  /// Number of indexed side reads.
  final int sideReadCount;

  /// Whether validity tracking ports are exposed.
  final bool trackValidity;

  /// Match preference.
  final AssociativeMatchSelection selection;

  /// Update collision priority.
  final AssociativeUpdateCollisionPolicy collision;

  /// Creates immutable parallel-memory geometry.
  ParallelAssociativeMemoryModelDescription({
    required this.entryCount,
    required this.keyWidth,
    required this.indexWidth,
    required this.updateCount,
    required List<bool> matchVectors,
    required this.sideReadCount,
    required this.trackValidity,
    required this.selection,
    required this.collision,
  }) : matchVectors = List.unmodifiable(matchVectors) {
    if (entryCount < 1 ||
        keyWidth < 1 ||
        indexWidth < 1 ||
        BigInt.from(entryCount) > (BigInt.one << indexWidth) ||
        updateCount < 0 ||
        matchVectors.isEmpty ||
        sideReadCount < 0 ||
        collision == AssociativeUpdateCollisionPolicy.disallow) {
      throw ArgumentError('Invalid parallel associative geometry.');
    }
  }

  @override
  String get kind => 'parallelAssociative';

  /// Identity of the complete execution contract, used by portable images.
  String get portableExecutionIdentity {
    final vectors = matchVectors.map((enabled) => enabled ? '1' : '0').join();
    final tracking = trackValidity ? '1' : '0';
    return 'RHCL_ASSOC_EXEC_V1_${keyWidth}_${entryCount}_${indexWidth}_'
        '${updateCount}_${vectors}_${sideReadCount}_${tracking}_'
        '${selection.name}_${collision.name}';
  }

  @override
  Map<String, int> get inputPorts => Map.unmodifiable({
        'clk': 1,
        'reset': 1,
        for (var i = 0; i < updateCount; i++) ...{
          'update_en_$i': 1,
          'update_index_$i': indexWidth,
          'update_key_$i': keyWidth,
          'update_entryValid_$i': 1,
        },
        for (var i = 0; i < matchVectors.length; i++) ...{
          'lookup_en_$i': 1,
          'lookup_key_$i': keyWidth,
        },
        for (var i = 0; i < sideReadCount; i++)
          'side_read_index${i == 0 ? '' : '_$i'}': indexWidth,
      });

  @override
  Map<String, int> get outputPorts => Map.unmodifiable({
        for (var i = 0; i < matchVectors.length; i++) ...{
          'lookup_hit_$i': 1,
          'lookup_index_$i': indexWidth,
          if (matchVectors[i]) 'lookup_matchVector_$i': entryCount,
        },
        if (trackValidity) ...{
          'valid_count': entryCount.bitLength,
          'full': 1,
          'empty': 1,
          'valid_mask': entryCount,
        },
        for (var i = 0; i < sideReadCount; i++) ...{
          'side_read_key${i == 0 ? '' : '_$i'}': keyWidth,
          'side_read_valid${i == 0 ? '' : '_$i'}': 1,
        },
      });

  /// Generates a combinational-lookup, synchronous-update SystemC module.
  String generateSystemC({
    required String className,
    SystemCModelOptions options = const SystemCModelOptions(),
  }) {
    if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(className)) {
      throw ArgumentError.value(className, 'className', 'Invalid identifier.');
    }
    final twoState = options.portType == SystemCModelPortType.twoState;
    final selectWidth = max(1, (entryCount - 1).bitLength);
    final countWidth = entryCount.bitLength;
    String portType(int width) => twoState
        ? width == 1
            ? 'bool'
            : width <= 64
                ? 'sc_dt::sc_uint<$width>'
                : 'sc_dt::sc_biguint<$width>'
        : width == 1
            ? 'sc_dt::sc_logic'
            : 'sc_dt::sc_lv<$width>';
    String vector(String port, int width) => width == 1
        ? 'scalar(${twoState ? 'bit($port.read())' : '$port.read()'})'
        : twoState
            ? 'sc_dt::sc_lv<$width>($port.read())'
            : '$port.read()';
    String scalarRead(String port) =>
        twoState ? 'bit($port.read())' : '$port.read()';
    String emit(String port, String expr, int width) {
      if (!twoState) {
        return width == 1
            ? '$port.write(bit(($expr)[0]));'
            : '$port.write($expr);';
      }
      final allow =
          options.unknownOutputs == SystemCUnknownOutputPolicy.zeroUntilReset
              ? '!reset_seen'
              : 'false';
      final converted = width == 1
          ? 'bit(value[0])==sc_dt::SC_LOGIC_1'
          : '${portType(width)}(value)';
      return '''
    { sc_dt::sc_lv<$width> value=$expr;
      if(!value.is_01() && !($allow))
        SC_REPORT_ERROR("$className", "Unknown output $port at two-state boundary");
      if(value.is_01()) $port.write($converted); else $port.write(0);
    }''';
    }

    final source = StringBuffer()
      ..writeln('#pragma once')
      ..writeln(systemCSparseStorageDefinition)
      ..writeln(systemCAssociativeRegionDefinition)
      ..writeln('#include <algorithm>')
      ..writeln('#include <array>')
      ..writeln('#include <cctype>')
      ..writeln('#include <cstdint>')
      ..writeln('#include <iterator>')
      ..writeln('#include <sstream>')
      ..writeln('SC_MODULE($className) {')
      ..writeln('  using bit=sc_dt::sc_logic;')
      ..writeln('  using key=sc_dt::sc_lv<$keyWidth>;')
      ..writeln('  using address=sc_dt::sc_lv<$indexWidth>;')
      ..writeln('  using selected=sc_dt::sc_lv<$selectWidth>;')
      ..writeln(trackValidity || matchVectors.any((enabled) => enabled)
          ? '  using mask=sc_dt::sc_lv<$entryCount>;'
          : '')
      ..writeln(
          '  using storage_type=RohdHclSystemCSparseStorage<${keyWidth + 1}>;');
    for (final (ports, direction) in [
      (inputPorts, 'in'),
      (outputPorts, 'out')
    ]) {
      for (final port in ports.entries) {
        source.writeln('  sc_core::sc_$direction<${portType(port.value)}> '
            '${port.key}{"${port.key}"};');
      }
    }
    source.writeln('''
  struct image { storage_type::image entries; bool default_invalid; bool reset_seen; ${twoState ? '' : 'bit old_clock;'} };
  storage_type entries;
  using region_tools=RohdHclAssociativeRegions<$keyWidth,$indexWidth>;
  bool default_invalid=false;
  bool reset_seen=false;
  ${twoState ? '' : 'bit old_clock=sc_dt::SC_LOGIC_X;'}
  sc_core::sc_event changed;
  static sc_dt::sc_lv<1> scalar(bit value) {
    sc_dt::sc_lv<1> result; result[0]=value; return result;
  }
  static bool known(bit x) {
    return x==sc_dt::SC_LOGIC_0 || x==sc_dt::SC_LOGIC_1;
  }
  static bit equal(bit a, bit b) {
    return known(a) && known(b) ? bit(a==b) : bit(sc_dt::SC_LOGIC_X);
  }
  static bit normalize(bit x) {
    return x==sc_dt::SC_LOGIC_Z ? bit(sc_dt::SC_LOGIC_X) : x;
  }
  template<int W> static sc_dt::sc_lv<W> choose(
      bit control, const sc_dt::sc_lv<W>& yes, const sc_dt::sc_lv<W>& no) {
    if(control==sc_dt::SC_LOGIC_1) return yes;
    if(control==sc_dt::SC_LOGIC_0) return no;
    sc_dt::sc_lv<W> result;
    for(int i=0;i<W;++i)
      result[i]=yes[i]==no[i] ? bit(yes[i]) : bit(sc_dt::SC_LOGIC_X);
    return result;
  }
  static bit matches_index(const address& addr, int index) {
    bit result=sc_dt::SC_LOGIC_1;
    address wanted(index);
    for(int i=0;i<$indexWidth;++i) result=result & equal(addr[i],wanted[i]);
    return result;
  }
  struct entry { key value; bit valid; };
  entry read(unsigned long long index) const {
    auto stored=entries.read(region_tools::address(index),
        default_invalid ? typename storage_type::word(0)
                        : typename storage_type::word(sc_dt::SC_LOGIC_X));
    entry result{key(sc_dt::SC_LOGIC_X),bit(stored[$keyWidth])};
    for(int i=0;i<$keyWidth;++i) result.value[i]=stored[i];
    return result;
  }
  void write(unsigned long long index, const entry& value) {
    typename storage_type::word packed;
    for(int i=0;i<$keyWidth;++i) packed[i]=normalize(value.value[i]);
    packed[$keyWidth]=normalize(value.valid);
    entries.write(region_tools::address(index),packed);
  }
  std::vector<int> lookup_indices() const {
    std::vector<int> indices;
    for(int i=0;i<$entryCount;++i) indices.push_back(i);
    return indices;
  }
  void clear_entries(bool invalid) {
    entries.clear(); default_invalid=invalid;
  }
  image snapshot() const { return {entries.snapshot(),default_invalid,reset_seen${twoState ? '' : ',old_clock'}}; }
  void restore(const image& saved) {
    for(const auto& item:saved.entries.entries) {
      bool valid=item.first.size()==$indexWidth &&
          item.first.find_first_not_of("01")==std::string::npos;
      if(valid) valid=region_tools::minimum(item.first)<${entryCount}ULL;
      if(!valid)
        throw std::invalid_argument("Invalid associative index");
    }
    entries.restore(saved.entries); default_invalid=saved.default_invalid;
    reset_seen=saved.reset_seen;
    ${twoState ? '' : 'old_clock=saved.old_clock;'}
    changed.notify(sc_core::SC_ZERO_TIME);
  }
  std::string portable_storage_image() const {
    std::ostringstream result;
    result << "RHCL_ASSOC_STORAGE_V1 $keyWidth $entryCount\\n";
    for(int i=0;i<$entryCount;++i) {
      entry value=read(i);
      result << value.valid.to_char() << " " << value.value.to_string() << "\\n";
    }
    return result.str();
  }
  static typename storage_type::image parse_portable_storage_image(const std::string& text) {
    std::istringstream input(text);
    std::string magic, width, count, valid_bits, key_bits, extra;
    if(!(input >> magic >> width >> count) ||
       magic!="RHCL_ASSOC_STORAGE_V1" || width!="$keyWidth" ||
       count!="$entryCount")
      throw std::invalid_argument("Invalid associative storage header");
    typename storage_type::image saved;
    for(int i=0;i<$entryCount;++i) {
      if(!(input >> valid_bits >> key_bits) ||
         valid_bits.size()!=1 || key_bits.size()!=$keyWidth)
        throw std::invalid_argument("Invalid associative storage entry");
      for(char& c:valid_bits)
        c=static_cast<char>(std::toupper(static_cast<unsigned char>(c)));
      for(char& c:key_bits)
        c=static_cast<char>(std::toupper(static_cast<unsigned char>(c)));
      if(valid_bits.find_first_not_of("01X")!=std::string::npos ||
         key_bits.find_first_not_of("01X")!=std::string::npos)
        throw std::invalid_argument("Invalid associative storage bits");
      saved.entries.emplace(region_tools::address(i),
          typename storage_type::word((valid_bits+key_bits).c_str()));
    }
    if(input >> extra) throw std::invalid_argument("Trailing associative data");
    if(!input.eof()) throw std::invalid_argument("Invalid associative input");
    return saved;
  }
  void restore_portable_storage_image(const std::string& text) {
    auto saved=parse_portable_storage_image(text);
    entries.restore(saved);
    changed.notify(sc_core::SC_ZERO_TIME);
  }
  std::string portable_execution_image() const {
    if(sc_core::sc_get_status()==sc_core::SC_RUNNING)
      throw std::logic_error("Execution images require a paused simulator");
    ${twoState ? 'bit clock=bit(clk.read());' : 'bit clock=clk.read();'}
    if(!known(clock)${twoState ? '' : ' || old_clock!=clock'})
      throw std::logic_error("Execution images require a settled known clock");
    std::ostringstream result;
    result << "$portableExecutionIdentity " << clock.to_char()
           << " " << (reset_seen ? "1" : "0") << "\\n"
           << portable_storage_image();
    return result.str();
  }
  void restore_portable_execution_image(const std::string& text) {
    if(sc_core::sc_get_status()==sc_core::SC_RUNNING)
      throw std::logic_error("Execution images require a paused simulator");
    std::istringstream input(text);
    std::string identity, phase, reset_history;
    if(!(input >> identity >> phase >> reset_history) ||
       identity!="$portableExecutionIdentity" ||
       (phase!="0" && phase!="1") ||
       (reset_history!="0" && reset_history!="1"))
      throw std::invalid_argument("Invalid associative execution header");
    ${twoState ? 'bit clock=bit(clk.read());' : 'bit clock=clk.read();'}
    if(!known(clock) || clock.to_char()!=phase[0]${twoState ? '' : ' || old_clock!=clock'})
      throw std::logic_error("Execution image clock does not match");
    std::string storage((std::istreambuf_iterator<char>(input)),
                        std::istreambuf_iterator<char>());
    auto saved=parse_portable_storage_image(storage);
    entries.restore(saved);
    reset_seen=reset_history=="1";
    changed.notify(sc_core::SC_ZERO_TIME);
  }
  void tick() {
    ${twoState ? '' : '''
    bit clock=clk.read(), previous=old_clock;
    old_clock=clock;
    if(!known(previous) || !known(clock)) {
      clear_entries(false);
      changed.notify(sc_core::SC_ZERO_TIME);
      return;
    }
    if(previous!=sc_dt::SC_LOGIC_0 || clock!=sc_dt::SC_LOGIC_1) return;
    '''}
    bit rst=${scalarRead('reset')};
    if(rst==sc_dt::SC_LOGIC_1) {
      clear_entries(true);
      reset_seen=true;
    } else if(rst!=sc_dt::SC_LOGIC_0) {
      clear_entries(false);
    } else {
''');
    final ports = collision == AssociativeUpdateCollisionPolicy.lowestPortWins
        ? List.generate(updateCount, (i) => updateCount - i - 1)
        : List.generate(updateCount, (i) => i);
    for (final i in ports) {
      source.writeln('''
      { bit en=${scalarRead('update_en_$i')};
          address addr=${vector('update_index_$i', indexWidth)};
          if(en!=sc_dt::SC_LOGIC_0) {
            if(addr.is_01()) {
              sc_dt::sc_biguint<$indexWidth> n(addr);
              if(n<${entryCount}ULL) {
                if(en==sc_dt::SC_LOGIC_1)
                  write(n.to_uint64(),
                      {${vector('update_key_$i', keyWidth)},${scalarRead('update_entryValid_$i')}});
                else write(n.to_uint64(),
                    {key(sc_dt::SC_LOGIC_X),bit(sc_dt::SC_LOGIC_X)});
              }
            } else {
              region_tools::assign(entries,addr.to_string(),
                  typename storage_type::word(sc_dt::SC_LOGIC_X),${entryCount}ULL);
            }
          }
      }
''');
    }
    source.writeln('''
    }
    changed.notify(sc_core::SC_ZERO_TIME);
  }
  void drive() {
''');
    if (trackValidity) {
      source.writeln('''
    mask validity(0);
    for(int i=0;i<$entryCount;++i) validity[i]=read(i).valid;
    sc_dt::sc_lv<$countWidth> count(0);
    if(!validity.is_01()) count=sc_dt::sc_lv<$countWidth>(sc_dt::SC_LOGIC_X);
    else { unsigned n=0; for(int i=0;i<$entryCount;++i)
      if(bit(validity[i])==sc_dt::SC_LOGIC_1) ++n;
      count=sc_dt::sc_lv<$countWidth>(n); }
    bit all=sc_dt::SC_LOGIC_1, any=sc_dt::SC_LOGIC_0;
    for(int i=0;i<$entryCount;++i) { all=all & bit(validity[i]); any=any | bit(validity[i]); }
    ${emit('valid_count', 'count', countWidth)}
    ${emit('full', 'scalar(all)', 1)}
    ${emit('empty', 'scalar(~any)', 1)}
    ${emit('valid_mask', 'validity', entryCount)}
''');
    }
    for (var i = 0; i < matchVectors.length; i++) {
      if (!matchVectors[i]) {
        source.writeln('''
    { auto result=region_tools::select<$selectWidth>(
          region_tools::all(entries,${entryCount}ULL,
              default_invalid ? typename storage_type::word(0)
                  : typename storage_type::word(sc_dt::SC_LOGIC_X)),
          ${vector('lookup_key_$i', keyWidth)},
          ${selection == AssociativeMatchSelection.highestIndex},${entryCount}ULL);
      bit hit=${scalarRead('lookup_en_$i')} & result.first;
      address extended(0);
      for(int b=0;b<$selectWidth;++b) extended[b]=result.second[b];
      address index=choose<$indexWidth>(hit,extended,address(0));
      ${emit('lookup_hit_$i', 'scalar(hit)', 1)}
      ${emit('lookup_index_$i', 'index', indexWidth)}
    }
''');
        continue;
      }
      source.writeln('''
    { key query=${vector('lookup_key_$i', keyWidth)};
      bit en=${scalarRead('lookup_en_$i')};
      mask matches(0); bit found=sc_dt::SC_LOGIC_0; selected chosen(0);
      for(int j:lookup_indices()) {
        entry stored=read(j); bit same=sc_dt::SC_LOGIC_1;
        if(stored.valid==sc_dt::SC_LOGIC_0) continue;
        for(int b=0;b<$keyWidth;++b) same=same & equal(query[b],stored.value[b]);
        bit match=stored.valid & same; matches[j]=match;
        bit preferred=chosen.is_01()
            ? bit(j ${selection == AssociativeMatchSelection.lowestIndex ? '<' : '>'} chosen.to_uint64())
            : bit(sc_dt::SC_LOGIC_X);
        chosen=choose<$selectWidth>(match & (~found | preferred),selected(j),chosen);
        found=found | match;
      }
      bit hit=en & found;
      address extended(0);
      for(int b=0;b<$selectWidth;++b) extended[b]=chosen[b];
      address index=choose<$indexWidth>(hit,extended,address(0));
      mask enabled=choose<$entryCount>(en,matches,mask(0));
      ${emit('lookup_hit_$i', 'scalar(hit)', 1)}
      ${emit('lookup_index_$i', 'index', indexWidth)}
      ${matchVectors[i] ? emit('lookup_matchVector_$i', 'enabled', entryCount) : ''}
    }
''');
    }
    for (var i = 0; i < sideReadCount; i++) {
      final suffix = i == 0 ? '' : '_$i';
      source.writeln('''
    { address addr=${vector('side_read_index$suffix', indexWidth)};
      entry result{key(sc_dt::SC_LOGIC_X),bit(sc_dt::SC_LOGIC_X)};
      if(addr.is_01()) {
        sc_dt::sc_biguint<$indexWidth> n(addr);
        result=n<std::uint64_t(${entryCount}ULL)
            ? read(n.to_uint64())
            : entry{key(0),bit(sc_dt::SC_LOGIC_0)};
      }
      ${emit('side_read_key$suffix', 'result.value', keyWidth)}
      ${emit('side_read_valid$suffix', 'scalar(result.valid)', 1)}
    }
''');
    }
    source.writeln('''
  }
  SC_CTOR($className) {
    SC_METHOD(tick); sensitive << ${twoState ? 'clk.pos()' : 'clk'}; dont_initialize();
    SC_METHOD(drive); sensitive << changed
''');
    for (var i = 0; i < matchVectors.length; i++) {
      source.writeln('      << lookup_en_$i << lookup_key_$i');
    }
    for (var i = 0; i < sideReadCount; i++) {
      source.writeln('      << side_read_index${i == 0 ? '' : '_$i'}');
    }
    source.writeln('    ;\n  }\n};');
    return source.toString();
  }
}
