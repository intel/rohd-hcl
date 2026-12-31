// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// associative_invalidate_memory_model_systemc.dart
// SystemC implementation of the invalidate-by-key associative memory model.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

// ROHD's sanitizer also rejects C++ and SystemVerilog keywords.
// ignore: implementation_imports
import 'package:rohd/src/utilities/sanitizer.dart';
import 'package:rohd_hcl/src/memory/associative/associative_invalidate_memory_model_verilog.dart';
import 'package:rohd_hcl/src/memory/associative/associative_model_native_regions.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';
import 'package:rohd_hcl/src/memory/behavioral/systemc_storage.dart';

/// Frozen port geometry of a model-backed `AssociativeInvalidateMemory`.
///
/// The SystemC and Verilog backends match the Dart model cycle for cycle,
/// including its four-state behavior.
class AssociativeInvalidateMemoryModelDescription
    implements ComponentModelDescription, ComponentModelVerilog {
  /// Number of stored entries.
  final int entryCount;

  /// Key width.
  final int keyWidth;

  /// Index width shared by write addresses and lookup results.
  final int indexWidth;

  /// Number of indexed write ports.
  final int writeCount;

  /// Number of lookup and invalidate ports.
  final int lookupCount;

  /// Whether validity summary outputs are exposed.
  final bool trackValidity;

  /// Creates immutable invalidate-by-key associative memory geometry.
  AssociativeInvalidateMemoryModelDescription({
    required this.entryCount,
    required this.keyWidth,
    required this.indexWidth,
    required this.writeCount,
    required this.lookupCount,
    required this.trackValidity,
  }) {
    if (entryCount < 1 ||
        keyWidth < 1 ||
        indexWidth < 1 ||
        indexWidth < (entryCount - 1).bitLength ||
        writeCount < 0 ||
        lookupCount < 1) {
      throw ArgumentError('Invalid invalidate associative geometry.');
    }
  }

  /// Width of the valid entry count output.
  int get countWidth => entryCount.bitLength;

  @override
  String get kind => 'associativeInvalidate';

  @override
  Map<String, int> get inputPorts => Map.unmodifiable({
        'clk': 1,
        'reset': 1,
        for (var i = 0; i < writeCount; i++) ...{
          'write_en_$i': 1,
          'write_addr_$i': indexWidth,
          'write_data_$i': keyWidth,
        },
        for (var i = 0; i < lookupCount; i++) ...{
          'lookup_key_$i': keyWidth,
          'lookup_invalidate_$i': 1,
        },
      });

  @override
  Map<String, int> get outputPorts => Map.unmodifiable({
        for (var i = 0; i < lookupCount; i++) ...{
          'lookup_index_$i': indexWidth,
          'lookup_hit_$i': 1,
        },
        if (trackValidity) ...{
          'valid_count': countWidth,
          'full': 1,
          'empty': 1,
        },
      });

  @override
  String generateModelSystemVerilog({required String moduleName}) =>
      generateAssociativeInvalidateMemoryModelVerilog(this, moduleName);

  /// Generates a combinational-lookup, synchronous-update SystemC module.
  ///
  /// Internal state is four-state; two-state ports convert at the boundary
  /// according to [SystemCModelOptions.unknownOutputs].
  String generateSystemC({
    required String className,
    SystemCModelOptions options = const SystemCModelOptions(),
  }) {
    if (!Sanitizer.isSanitary(className)) {
      throw ArgumentError.value(className, 'className', 'Invalid identifier.');
    }
    final k = keyWidth;
    final e = entryCount;
    final io = _SystemCPorts(className, options);
    final twoState = io.twoState;
    final emit = io.emit;
    const clockCheck = '''
    bit clock=clk.read(), previous=old_clock;
    old_clock=clock;
    if(!known(previous) || !known(clock)) {
      clear(sc_dt::SC_LOGIC_X);
      changed.notify(sc_core::SC_ZERO_TIME);
      return;
    }
    if(previous!=sc_dt::SC_LOGIC_0 || clock!=sc_dt::SC_LOGIC_1) return;''';
    final source = StringBuffer()
      ..writeln('#pragma once')
      ..writeln(systemCSparseStorageDefinition)
      ..writeln(systemCAssociativeRegionDefinition)
      ..writeln('SC_MODULE($className) {')
      ..writeln('  using bit=sc_dt::sc_logic;')
      ..writeln('  using key=sc_dt::sc_lv<$k>;')
      ..writeln('  using tag=sc_dt::sc_lv<${k + 1}>;')
      ..writeln('  using address=sc_dt::sc_lv<$indexWidth>;');
    for (final (ports, direction) in [
      (inputPorts, 'in'),
      (outputPorts, 'out')
    ]) {
      for (final port in ports.entries) {
        source.writeln('  sc_core::sc_$direction<${io.type(port.value)}> '
            '${port.key}{"${port.key}"};');
      }
    }
    source.writeln('''
  using region_tools=RohdHclAssociativeRegions<$k,$indexWidth,true>;
  using storage_type=typename region_tools::storage;
  storage_type entries;
  bit default_value=sc_dt::SC_LOGIC_X;
  tag read(unsigned long long index) const {
    return entries.read(region_tools::address(index),tag(default_value));
  }
  bit old_clock=sc_dt::SC_LOGIC_X;
  bool reset_seen=false;
  sc_core::sc_event changed;
  static sc_dt::sc_lv<1> lv(const bit& value) {
    sc_dt::sc_lv<1> result; result[0]=value; return result;
  }
  template<int W> static sc_dt::sc_lv<W> lv(const sc_dt::sc_lv<W>& value) {
    return value;
  }
  static bool known(bit x) {
    return x==sc_dt::SC_LOGIC_0 || x==sc_dt::SC_LOGIC_1;
  }
  template<int W> static bit equal(
      const sc_dt::sc_lv<W>& a, const sc_dt::sc_lv<W>& b) {
    bool unknown=false;
    for(int bidx=0;bidx<W;++bidx) {
      bit left=a[bidx], right=b[bidx];
      if(!known(left) || !known(right)) unknown=true;
      else if(left!=right) return bit(sc_dt::SC_LOGIC_0);
    }
    return bit(unknown ? sc_dt::SC_LOGIC_X : sc_dt::SC_LOGIC_1);
  }
  static tag make_tag(bit valid, const key& value) {
    tag result;
    for(int b=0;b<$k;++b) result[b]=value[b];
    result[$k]=valid;
    return result;
  }
  static tag choose(bit control, const tag& yes, const tag& no) {
    if(control==sc_dt::SC_LOGIC_1) return yes;
    if(control==sc_dt::SC_LOGIC_0) return no;
    tag result;
    for(int b=0;b<=$k;++b)
      result[b]=bit(yes[b])==bit(no[b]) ? bit(yes[b]) : bit(sc_dt::SC_LOGIC_X);
    return result;
  }
  void clear(bit value) {
    entries.clear(); default_value=value;
  }
  void tick() {
    ${twoState ? '' : clockCheck}
    bit rst=${io.scalar('reset')};
    if(rst==sc_dt::SC_LOGIC_1) { clear(sc_dt::SC_LOGIC_0); reset_seen=true; }
    else if(rst!=sc_dt::SC_LOGIC_0) clear(sc_dt::SC_LOGIC_X);
    else {
      std::vector<std::string> split_patterns;
''');
    for (var w = 0; w < writeCount; w++) {
      source.writeln('''
      if(${io.scalar('write_en_$w')}!=sc_dt::SC_LOGIC_0) {
        address addr=${io.vector('write_addr_$w', indexWidth)};
        if(addr.is_01()) {
          sc_dt::sc_biguint<$indexWidth> index(addr);
          if(index<${e}ULL) {
            auto i=index.to_uint64();
            entries.write(region_tools::address(i),read(i));
          }
        } else split_patterns.push_back(addr.to_string());
      }
''');
    }
    source.writeln('''
      auto old=region_tools::all(entries,${e}ULL,tag(default_value),split_patterns);
      std::vector<typename storage_type::transform> updates;
      for(const auto& item:old) {
        auto i=region_tools::minimum(item.pattern);
        tag stored=item.value;
        bit write=sc_dt::SC_LOGIC_0, invalidate=sc_dt::SC_LOGIC_0;''');
    for (var w = 0; w < writeCount; w++) {
      source.writeln('        write=write | (${io.scalar('write_en_$w')} & '
          'equal(${io.vector('write_addr_$w', indexWidth)},address(i)));');
    }
    for (var l = 0; l < lookupCount; l++) {
      source.writeln('        invalidate=invalidate | '
          '(${io.scalar('lookup_invalidate_$l')} & equal(stored, '
          'make_tag(sc_dt::SC_LOGIC_1,'
          '${io.vector('lookup_key_$l', keyWidth)})));');
    }
    final writeData = writeCount == 0
        ? 'tag(sc_dt::SC_LOGIC_0)'
        : 'make_tag(sc_dt::SC_LOGIC_1,${io.vector('write_data_0', keyWidth)})';
    source.writeln('''
        tag invalid_data=stored;
        invalid_data[$k]=sc_dt::SC_LOGIC_0;
        tag value=choose(invalidate,invalid_data,
            choose(write,$writeData,stored));
        if(entries.contains(item.pattern)) entries.write(item.pattern,value);
        else if(value!=stored)
          updates.push_back({item.pattern,value,value,value,value});
      }
      if(!updates.empty()) entries.write_batch(updates,region_tools::limit(${e}ULL));
    }
    changed.notify(sc_core::SC_ZERO_TIME);
  }
  void drive() {''');
    for (var j = 0; j < lookupCount; j++) {
      source.writeln('''
    { tag query=make_tag(sc_dt::SC_LOGIC_1,
        ${io.vector('lookup_key_$j', keyWidth)});
      address index(0); bit hit=sc_dt::SC_LOGIC_0;
      if(!query.is_01()) {
        index=address(sc_dt::SC_LOGIC_X); hit=sc_dt::SC_LOGIC_X;
      } else {
        unsigned long long best=${e}ULL;
        for(const auto& item:region_tools::all(entries,${e}ULL,tag(default_value))) {
          auto i=region_tools::minimum(item.pattern);
          if(i<best && (!item.value.is_01() || query==item.value)) {
            best=i;
            if(item.value.is_01()) { index=address(i); hit=sc_dt::SC_LOGIC_1; }
            else { index=address(sc_dt::SC_LOGIC_X); hit=sc_dt::SC_LOGIC_X; }
          }
        }
      }
      ${emit('lookup_index_$j', 'index', indexWidth)}
      ${emit('lookup_hit_$j', 'lv(hit)', 1)}
    }''');
    }
    if (trackValidity) {
      source.writeln('''
    { bool settled=true; unsigned long long count=0;
      for(const auto& item:region_tools::all(entries,${e}ULL,tag(default_value))) {
        bit valid=item.value[$k];
        if(!known(valid)) settled=false;
        else if(valid==sc_dt::SC_LOGIC_1) count+=item.count;
      }
      sc_dt::sc_lv<$countWidth> total(sc_dt::SC_LOGIC_X);
      bit all=sc_dt::SC_LOGIC_X, none=sc_dt::SC_LOGIC_X;
      if(settled) {
        total=sc_dt::sc_lv<$countWidth>(count);
        all=bit(count==${e}u); none=bit(count==0u);
      }
      ${emit('valid_count', 'total', countWidth)}
      ${emit('full', 'lv(all)', 1)}
      ${emit('empty', 'lv(none)', 1)}
    }''');
    }
    source
      ..writeln('  }')
      ..writeln('  SC_CTOR($className) {')
      ..writeln('    clear(sc_dt::SC_LOGIC_X);')
      ..writeln('    SC_METHOD(tick); sensitive << '
          '${twoState ? 'clk.pos()' : 'clk'}; dont_initialize();')
      ..write('    SC_METHOD(drive); sensitive << changed');
    for (var j = 0; j < lookupCount; j++) {
      source.write(' << lookup_key_$j');
    }
    source
      ..writeln(';')
      ..writeln('  }')
      ..writeln('};');
    return source.toString();
  }
}

/// Port declarations and conversions for four- or two-state SystemC ports.
class _SystemCPorts {
  final bool twoState;
  final String className;
  final SystemCUnknownOutputPolicy unknownOutputs;

  _SystemCPorts(this.className, SystemCModelOptions options)
      : twoState = options.portType == SystemCModelPortType.twoState,
        unknownOutputs = options.unknownOutputs;

  String type(int width) => twoState
      ? width == 1
          ? 'bool'
          : width <= 64
              ? 'sc_dt::sc_uint<$width>'
              : 'sc_dt::sc_biguint<$width>'
      : width == 1
          ? 'sc_dt::sc_logic'
          : 'sc_dt::sc_lv<$width>';

  /// Reads [port] as an `sc_lv` of [width] bits.
  String vector(String port, int width) => twoState
      ? width == 1
          ? 'lv(bit($port.read()))'
          : 'sc_dt::sc_lv<$width>($port.read())'
      : 'lv($port.read())';

  /// Reads a one-bit [port] as an `sc_logic`.
  String scalar(String port) => twoState ? 'bit($port.read())' : '$port.read()';

  /// Writes the `sc_lv` expression [value] of [width] bits to [port].
  String emit(String port, String value, int width) {
    if (!twoState) {
      return width == 1
          ? '$port.write(bit(($value)[0]));'
          : '$port.write($value);';
    }
    final allow = unknownOutputs == SystemCUnknownOutputPolicy.zeroUntilReset
        ? '!reset_seen'
        : 'false';
    final converted = width == 1
        ? 'bit(value[0])==sc_dt::SC_LOGIC_1'
        : '${type(width)}(value)';
    return '''
      { sc_dt::sc_lv<$width> value=$value;
        if(!value.is_01() && !($allow))
          SC_REPORT_ERROR("$className", "Unknown output $port at two-state boundary");
        if(value.is_01()) $port.write($converted); else $port.write(0);
      }''';
  }
}
