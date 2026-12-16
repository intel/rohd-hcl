// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// case_associative_memory_model_systemc.dart
// SystemC implementation of the exact-case associative memory model.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

// ROHD's sanitizer also rejects C++ and SystemVerilog keywords.
// ignore: implementation_imports
import 'package:rohd/src/utilities/sanitizer.dart';
import 'package:rohd_hcl/src/memory/associative/associative_model_native_regions.dart';
import 'package:rohd_hcl/src/memory/associative/case_associative_memory_model_verilog.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';
import 'package:rohd_hcl/src/memory/behavioral/systemc_storage.dart';

/// Frozen port geometry of a model-backed `CaseAssociativeMemory`.
///
/// The SystemC and Verilog backends match the Dart model cycle for cycle,
/// including its four-state behavior.
class CaseAssociativeMemoryModelDescription
    implements ComponentModelDescription, ComponentModelVerilog {
  /// Number of stored entries.
  final int entryCount;

  /// Key width.
  final int keyWidth;

  /// Index width of each update port.
  final List<int> updateIndexWidths;

  /// Index width of each lookup port.
  final List<int> lookupIndexWidths;

  /// Whether validity summary outputs are exposed.
  final bool trackValidity;

  /// Creates immutable exact-case associative memory geometry.
  CaseAssociativeMemoryModelDescription({
    required this.entryCount,
    required this.keyWidth,
    required List<int> updateIndexWidths,
    required List<int> lookupIndexWidths,
    required this.trackValidity,
  })  : updateIndexWidths = List.unmodifiable(updateIndexWidths),
        lookupIndexWidths = List.unmodifiable(lookupIndexWidths) {
    final minimumIndexWidth = (entryCount - 1).bitLength;
    if (entryCount < 1 ||
        keyWidth < 1 ||
        lookupIndexWidths.isEmpty ||
        [...updateIndexWidths, ...lookupIndexWidths]
            .any((width) => width < 1 || width < minimumIndexWidth)) {
      throw ArgumentError('Invalid exact-case associative geometry.');
    }
  }

  /// Width of the valid entry count output.
  int get countWidth => entryCount.bitLength;

  @override
  String get kind => 'caseAssociative';

  @override
  Map<String, int> get inputPorts => Map.unmodifiable({
        'clk': 1,
        'reset': 1,
        for (var i = 0; i < updateIndexWidths.length; i++) ...{
          'update_en_$i': 1,
          'update_index_$i': updateIndexWidths[i],
          'update_key_$i': keyWidth,
          'update_entryValid_$i': 1,
        },
        for (var i = 0; i < lookupIndexWidths.length; i++) ...{
          'lookup_en_$i': 1,
          'lookup_key_$i': keyWidth,
        },
      });

  @override
  Map<String, int> get outputPorts => Map.unmodifiable({
        for (var i = 0; i < lookupIndexWidths.length; i++) ...{
          'lookup_index_$i': lookupIndexWidths[i],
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
      generateCaseAssociativeMemoryModelVerilog(this, moduleName);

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
    final io = _SystemCPorts(className, options);
    final twoState = io.twoState;
    final emit = io.emit;
    final storageWidth = [
      ...updateIndexWidths,
      ...lookupIndexWidths,
    ].reduce((a, b) => a > b ? a : b);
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
      ..writeln('  using key=sc_dt::sc_lv<$keyWidth>;');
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
  struct entry { key value; bit valid; };
  using region_tools=RohdHclAssociativeRegions<$keyWidth,$storageWidth>;
  using storage_type=typename region_tools::storage;
  storage_type entries;
  void write(unsigned long long index,const entry& value) {
    typename storage_type::word packed;
    for(int b=0;b<$keyWidth;++b) packed[b]=value.value[b];
    packed[$keyWidth]=value.valid;
    entries.write(region_tools::address(index),packed);
  }
  bit default_valid=sc_dt::SC_LOGIC_X;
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
  static bit normalize(bit x) {
    return x==sc_dt::SC_LOGIC_Z ? bit(sc_dt::SC_LOGIC_X) : x;
  }
  static bit equal(bit a, bit b) {
    return known(a) && known(b) ? bit(a==b) : bit(sc_dt::SC_LOGIC_X);
  }
  template<int W> static bit matches_index(const sc_dt::sc_lv<W>& addr, int index) {
    bit result=sc_dt::SC_LOGIC_1;
    for(int i=0;i<W;++i)
      result=result & equal(addr[i],bit(i<31 && ((index>>i)&1)));
    return result;
  }
  void clear(bit value) {
    entries.clear(); default_valid=value;
  }
  void tick() {
    ${twoState ? '' : clockCheck}
    bit rst=${io.scalar('reset')};
    if(rst==sc_dt::SC_LOGIC_1) { clear(sc_dt::SC_LOGIC_0); reset_seen=true; }
    else if(rst!=sc_dt::SC_LOGIC_0) clear(sc_dt::SC_LOGIC_X);
    else {''');
    for (var u = 0; u < updateIndexWidths.length; u++) {
      source.writeln('''
      { bit en=${io.scalar('update_en_$u')};
        auto addr=${io.vector('update_index_$u', updateIndexWidths[u])};
        if(en!=sc_dt::SC_LOGIC_0) {
          if(addr.is_01()) {
            sc_dt::sc_biguint<${updateIndexWidths[u]}> index(addr);
            if(index<${entryCount}ULL) {
              auto i=index.to_uint64();
              if(en==sc_dt::SC_LOGIC_1) {
            key value=${io.vector('update_key_$u', keyWidth)};
            for(int b=0;b<$keyWidth;++b) value[b]=normalize(value[b]);
                write(i,{value,normalize(${io.scalar('update_entryValid_$u')})});
              } else write(i,{key(sc_dt::SC_LOGIC_X),bit(sc_dt::SC_LOGIC_X)});
            }
          } else {
            sc_dt::sc_lv<$storageWidth> pattern(0);
            for(int b=0;b<${updateIndexWidths[u]};++b) pattern[b]=addr[b];
            region_tools::assign(entries,pattern.to_string(),
                typename storage_type::word(sc_dt::SC_LOGIC_X),${entryCount}ULL);
          }
        }
      }''');
    }
    source.writeln('''
    }
    changed.notify(sc_core::SC_ZERO_TIME);
  }
  void drive() {''');
    for (var j = 0; j < lookupIndexWidths.length; j++) {
      final w = lookupIndexWidths[j];
      source.writeln('''
    { key query=${io.vector('lookup_key_$j', keyWidth)};
      unsigned long long index=0; bool hit=false;
      for(const auto& item:entries.explicit_entries()) {
        auto i=region_tools::minimum(item.first);
        const auto& stored=item.second;
        if(bit(stored[$keyWidth])!=sc_dt::SC_LOGIC_1) continue;
        bool same=true;
        for(int b=0;b<$keyWidth;++b)
          if(bit(stored[b])!=bit(query[b])) same=false;
        if(same && (!hit || i<index)) { index=i; hit=true; }
      }
      ${emit('lookup_index_$j', 'sc_dt::sc_lv<$w>(index)', w)}
      ${emit('lookup_hit_$j', 'lv(bit(hit))', 1)}
    }''');
    }
    if (trackValidity) {
      source.writeln('''
    { bool settled=true; unsigned long long count=0;
      for(const auto& item:region_tools::all(entries,${entryCount}ULL,
          typename storage_type::word(default_valid))) {
        bit valid=item.value[$keyWidth];
        if(!known(valid)) settled=false;
        else if(valid==sc_dt::SC_LOGIC_1) count+=item.count;
      }
      sc_dt::sc_lv<$countWidth> total(sc_dt::SC_LOGIC_X);
      bit all=sc_dt::SC_LOGIC_X, none=sc_dt::SC_LOGIC_X;
      if(settled) {
        total=sc_dt::sc_lv<$countWidth>(count);
        all=bit(count==${entryCount}u); none=bit(count==0u);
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
    for (var j = 0; j < lookupIndexWidths.length; j++) {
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
