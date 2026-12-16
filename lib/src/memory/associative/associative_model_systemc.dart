// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// associative_model_systemc.dart
// SystemC export for clock-stepped associative software models.
//
// 2026 November 7
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/src/memory/associative/associative_memory_contract.dart';
import 'package:rohd_hcl/src/memory/associative/associative_model_verilog.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';
import 'package:rohd_hcl/src/memory/behavioral/systemc_storage.dart';

/// Legacy name for [AssociativeModelDescription].
@Deprecated('Use AssociativeModelDescription instead.')
typedef AssociativeSoftwareDescription = AssociativeModelDescription;

/// Portable port geometry for a clock-stepped associative software model.
class AssociativeModelDescription
    implements ComponentModelDescription, ComponentModelVerilog {
  /// Frozen associative-memory request.
  final AssociativeMemoryRequest configuration;

  /// Creates a description of a model using [configuration].
  AssociativeModelDescription(this.configuration);

  @override
  String get kind => 'associative';

  @override
  Map<String, int> get inputPorts {
    if (configuration.matchMode == AssociativeMatchMode.contextQualified) {
      throw UnsupportedError('Context width is defined by the custom matcher.');
    }
    return Map.unmodifiable({
      'clk': 1,
      'reset': 1,
      for (var i = 0; i < configuration.updatePortCount; i++) ...{
        'update_${i}_en': 1,
        'update_${i}_index': configuration.indexWidth,
        'update_${i}_key': configuration.keyWidth,
        'update_${i}_valid': 1,
      },
      for (var i = 0; i < configuration.lookupPortCount; i++) ...{
        'lookup_${i}_en': 1,
        'lookup_${i}_key': configuration.keyWidth,
        if (configuration.matchMode == AssociativeMatchMode.masked)
          'lookup_${i}_mask': configuration.keyWidth,
      },
    });
  }

  @override
  Map<String, int> get outputPorts => Map.unmodifiable({
        for (var i = 0; i < configuration.lookupPortCount; i++) ...{
          'lookup_${i}_valid': 1,
          'lookup_${i}_hit': 1,
          'lookup_${i}_index': configuration.indexWidth,
          'lookup_${i}_matches': configuration.entryCount,
        }
      });

  /// Generates simulation-only Verilog with the semantics of
  /// [generateSystemC]; see [generateAssociativeModelVerilog].
  @override
  String generateModelSystemVerilog({required String moduleName}) =>
      generateAssociativeModelVerilog(this, moduleName);

  /// Generates the supported SystemC implementation.
  ///
  /// Requests are sampled at rising clock edges, including zero-latency
  /// lookups. Unknown enables and indices are reported as errors. Custom
  /// matching is not implemented by this exporter and is rejected.
  String generateSystemC({
    required String className,
    SystemCModelOptions options = const SystemCModelOptions(),
  }) {
    if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(className)) {
      throw ArgumentError.value(
          className, 'className', 'Invalid C++ identifier.');
    }
    final c = configuration;
    if (c.matchMode == AssociativeMatchMode.contextQualified ||
        c.lookupUpdatePolicy == AssociativeLookupUpdatePolicy.undefined) {
      throw UnsupportedError('This associative SystemC configuration is not '
          'implemented by the clock-stepped exporter.');
    }
    if (options.portType == SystemCModelPortType.twoState) {
      return _generateTwoStateSystemC(className, options);
    }
    return _generateFourStateSystemC(className);
  }

  bool _isScalar(String name) =>
      name == 'clk' ||
      name == 'reset' ||
      name.endsWith('_en') ||
      name.endsWith('_hit') ||
      name.endsWith('_valid');

  String _generateFourStateSystemC(String className,
      {bool reportReset = false}) {
    final c = configuration;
    final output = StringBuffer()
      ..writeln('#pragma once')
      ..writeln('#include <systemc>')
      ..writeln('#include <algorithm>')
      ..writeln('#include <array>')
      ..writeln('#include <cstdint>')
      ..writeln('#include <map>')
      ..writeln('#include <vector>')
      ..writeln(systemCSparseStorageDefinition)
      ..writeln('SC_MODULE($className) {')
      ..writeln('  using bit = sc_dt::sc_logic;')
      ..writeln('  using key = sc_dt::sc_lv<${c.keyWidth}>;')
      ..writeln('  using index = sc_dt::sc_lv<${c.indexWidth}>;')
      ..writeln('  using matches = sc_dt::sc_lv<${c.entryCount}>;');
    for (final (ports, direction) in [
      (inputPorts, 'in'),
      (outputPorts, 'out')
    ]) {
      for (final port in ports.entries) {
        final scalar = _isScalar(port.key);
        final type = scalar ? 'bit' : 'sc_dt::sc_lv<${port.value}>';
        output.writeln('  sc_core::sc_$direction<$type> '
            '${port.key}{"${port.key}"};');
      }
    }
    if (reportReset) {
      output.writeln('  sc_core::sc_out<bool> resetObserved{"resetObserved"};');
    }
    output.writeln('''
  struct entry { key value; bit valid; };
  struct update { std::uint64_t due; int port; unsigned index_value;
                  key value; bit valid; };
  struct result { bit hit; index selected; matches vector; };
  struct lookup { std::uint64_t due; int port; result value; };
  using entry_storage = RohdHclSystemCSparseStorage<${c.keyWidth + 1}>;
  struct state {
    std::uint64_t cycle=0;
    entry_storage entries;
    std::vector<update> updates;
    std::vector<lookup> lookups;
    std::array<result, ${c.lookupPortCount}> visible;
    std::array<bool, ${c.lookupPortCount}> valid{};
    bit old_clk=sc_dt::SC_LOGIC_0;
    bool resetSeen=false;
  };
  class image {
    friend struct $className;
    state value;
    explicit image(const state& s) : value(s) {}
  };
  state data;
  sc_core::sc_event changed;
  image snapshot() const { return image(data); }
  void restore(const image& saved) {
    data=saved.value;
    changed.notify(sc_core::SC_ZERO_TIME);
  }
  static bool known(bit x) {
    return x==sc_dt::SC_LOGIC_0 || x==sc_dt::SC_LOGIC_1;
  }
  static bit normalize(bit x) {
    return x==sc_dt::SC_LOGIC_Z ? bit(sc_dt::SC_LOGIC_X) : x;
  }
  static key normalize_key(key value) {
    for(int i=0;i<${c.keyWidth};++i) value[i]=normalize(value[i]);
    return value;
  }
  static bit equal_key(const key& left, const key& right) {
    bit result=sc_dt::SC_LOGIC_1;
    for(int i=0;i<${c.keyWidth};++i) {
      bit a=left[i], b=right[i];
      bit same=known(a) && known(b) ? bit(a==b) : bit(sc_dt::SC_LOGIC_X);
      result=result & same;
    }
    return result;
  }
  static entry read_entry(const entry_storage& entries, int i) {
    auto value=entries.read(std::to_string(i),typename entry_storage::word(0));
    entry result{key(0),bit(value[${c.keyWidth}])};
    for(int bit=0;bit<${c.keyWidth};++bit) result.value[bit]=value[bit];
    return result;
  }
  static void write_entry(entry_storage& entries, int i, const entry& value) {
    typename entry_storage::word packed(0);
    for(int bit=0;bit<${c.keyWidth};++bit) packed[bit]=value.value[bit];
    packed[${c.keyWidth}]=value.valid;
    entries.write(std::to_string(i),packed);
  }
  static std::vector<int> stored_indices(const entry_storage& entries) {
    std::vector<int> indices;
    for(const auto& item:entries.explicit_entries())
      indices.push_back(std::stoi(item.first));
    std::sort(indices.begin(),indices.end());
    return indices;
  }
  static index select_index(bit control, const index& yes, const index& no) {
    if(control==sc_dt::SC_LOGIC_1) return yes;
    if(control==sc_dt::SC_LOGIC_0) return no;
    index result;
    for(int i=0;i<${c.indexWidth};++i)
      result[i]=(yes[i]==no[i]) ? yes[i] : bit(sc_dt::SC_LOGIC_X);
    return result;
  }
  result find(const key& query, const key& mask,
              const entry_storage& entries) const {
    result out{sc_dt::SC_LOGIC_0, index(0), matches(0)};
    bit found=sc_dt::SC_LOGIC_0;
    index selected(0);
    for(int i:stored_indices(entries)) {
      auto stored=read_entry(entries,i);
      if(stored.valid==sc_dt::SC_LOGIC_0) continue;
      bit equal=${c.matchMode == AssociativeMatchMode.masked ? 'equal_key(query & mask, stored.value & mask)' : 'equal_key(query, stored.value)'};
      bit match=stored.valid & equal;
      out.vector[i]=match;
      bit preferred=selected.is_01()
          ? bit(i ${c.matchSelection == AssociativeMatchSelection.lowestIndex ? '<' : '>'} selected.to_uint64())
          : bit(sc_dt::SC_LOGIC_X);
      bit choose=match & (~found | preferred);
      selected=select_index(choose,index(i),selected);
      found=found | match;
    }
    out.hit=found;
    out.selected=select_index(found,selected,index(0));
    return out;
  }
  void clear_entries() {
    data.entries.clear();
    data.updates.clear(); data.lookups.clear(); data.valid.fill(false);
  }
  void drive() {
''');
    for (var i = 0; i < c.lookupPortCount; i++) {
      output
        ..writeln('    lookup_${i}_valid.write(bit(data.valid[$i]));')
        ..writeln('    lookup_${i}_hit.write(data.visible[$i].hit);')
        ..writeln('    lookup_${i}_index.write(data.visible[$i].selected);')
        ..writeln('    lookup_${i}_matches.write(data.visible[$i].vector);');
    }
    if (reportReset) {
      output.writeln('    resetObserved.write(data.resetSeen);');
    }
    output.writeln('''
  }
  void tick() {
    bit clock=clk.read();
    if(!known(clock) || !known(data.old_clk)) {
      SC_REPORT_ERROR("ASSOCIATIVE_CLOCK", "Unknown clock transition");
      data.old_clk=clock; return;
    }
    bool edge=data.old_clk==sc_dt::SC_LOGIC_0 && clock==sc_dt::SC_LOGIC_1;
    data.old_clk=clock;
    if(!edge) return;
    bit rst=reset.read();
    if(!known(rst)) {
      SC_REPORT_ERROR("ASSOCIATIVE_RESET", "Unknown reset"); return;
    }
    if(rst==sc_dt::SC_LOGIC_1) {
''');
    if (c.requiredResetBehavior == AssociativeMemoryResetBehavior.none) {
      output.writeln('      SC_REPORT_ERROR("ASSOCIATIVE_RESET", '
          '"Reset behavior is not configured"); return;');
    } else {
      output.writeln('      clear_entries(); data.resetSeen=true; '
          'changed.notify(sc_core::SC_ZERO_TIME);'
          ' return;');
    }
    output.writeln('''
    }
    std::vector<update> incoming;
''');
    for (var i = 0; i < c.updatePortCount; i++) {
      output.writeln('''
    if(!known(update_${i}_en.read())) {
      SC_REPORT_ERROR("ASSOCIATIVE_UPDATE", "Unknown update enable"); return;
    }
    if(update_${i}_en.read()==sc_dt::SC_LOGIC_1) {
      if(!update_${i}_index.read().is_01() ||
          sc_dt::sc_biguint<${c.indexWidth}>(update_${i}_index.read())>=${c.entryCount}) {
        SC_REPORT_ERROR("ASSOCIATIVE_UPDATE", "Invalid update index"); return;
      }
      incoming.push_back({data.cycle+${c.updateLatency}, $i,
          static_cast<unsigned>(update_${i}_index.read().to_uint64()),
          normalize_key(update_${i}_key.read()), normalize(update_${i}_valid.read())});
    }
''');
    }
    for (var i = 0; i < c.lookupPortCount; i++) {
      output.writeln('''
    if(!known(lookup_${i}_en.read())) {
      SC_REPORT_ERROR("ASSOCIATIVE_LOOKUP", "Unknown lookup enable"); return;
    }
''');
    }
    if (c.updateCollisionPolicy == AssociativeUpdateCollisionPolicy.disallow) {
      output.writeln('''
    for(std::size_t i=0;i<incoming.size();++i)
      for(std::size_t j=i+1;j<incoming.size();++j)
        if(incoming[i].index_value==incoming[j].index_value) {
          SC_REPORT_ERROR("ASSOCIATIVE_UPDATE", "Update collision"); return;
        }
''');
    }
    output.writeln('''
    auto next=data.entries;
    std::vector<update> all=data.updates;
    all.insert(all.end(),incoming.begin(),incoming.end());
    auto apply_due=[&](entry_storage& entries, std::uint64_t due) {
      std::map<unsigned,const update*> chosen;
      for(const auto& item:all) {
        if(item.due!=due) continue;
        auto found=chosen.find(item.index_value);
        if(found==chosen.end() || item.port ${c.updateCollisionPolicy == AssociativeUpdateCollisionPolicy.lowestPortWins ? '<' : '>'} found->second->port)
          chosen[item.index_value]=&item;
      }
      for(const auto& item:chosen)
        write_entry(entries,item.first,{item.second->value,item.second->valid});
    };
    apply_due(next,data.cycle);
''');
    if (c.duplicateKeyPolicy == AssociativeDuplicateKeyPolicy.disallow) {
      output.writeln('''
    auto validate=[&](const entry_storage& entries) {
      auto indices=stored_indices(entries);
      for(std::size_t i=0;i<indices.size();++i) {
        auto a=read_entry(entries,indices[i]);
        if(a.valid==sc_dt::SC_LOGIC_0) continue;
        for(std::size_t j=i+1;j<indices.size();++j) {
          auto b=read_entry(entries,indices[j]);
          if(b.valid==sc_dt::SC_LOGIC_0) continue;
          if((a.valid & b.valid & equal_key(a.value,b.value))
              !=sc_dt::SC_LOGIC_0) {
            SC_REPORT_ERROR("ASSOCIATIVE_DUPLICATE",
                "Entries may contain duplicate keys");
            return false;
          }
        }
      }
      return true;
    };
    if(!validate(next)) return;
    auto projected=next;
    std::vector<std::uint64_t> future;
    for(const auto& item:all)
      if(item.due>data.cycle) future.push_back(item.due);
    std::sort(future.begin(),future.end());
    future.erase(std::unique(future.begin(),future.end()),future.end());
    for(auto due:future) {
      apply_due(projected,due);
      if(!validate(projected)) return;
    }
''');
    }
    output.writeln('''
    auto visible_entries=${c.lookupUpdatePolicy == AssociativeLookupUpdatePolicy.lookupBeforeUpdate ? 'data.entries' : 'next'};
    std::vector<lookup> accepted;
''');
    for (var i = 0; i < c.lookupPortCount; i++) {
      final mask = c.matchMode == AssociativeMatchMode.masked
          ? 'lookup_${i}_mask.read()'
          : 'key(0)';
      output.writeln('''
    if(lookup_${i}_en.read()==sc_dt::SC_LOGIC_1)
      accepted.push_back({data.cycle+${c.lookupLatency}, $i,
          find(lookup_${i}_key.read(), $mask, visible_entries)});
''');
    }
    output.writeln('''
    data.entries=next;
    data.updates.clear();
    for(const auto& item:all)
      if(item.due!=data.cycle) data.updates.push_back(item);
    data.lookups.insert(data.lookups.end(),accepted.begin(),accepted.end());
    data.valid.fill(false);
    std::vector<lookup> pending;
    for(const auto& item:data.lookups) {
      if(item.due==data.cycle) {
        data.visible[item.port]=item.value; data.valid[item.port]=true;
      } else pending.push_back(item);
    }
    data.lookups=std::move(pending);
    ++data.cycle;
    changed.notify(sc_core::SC_ZERO_TIME);
  }
''');
    if (c.requiredResetTiming == AssociativeMemoryResetTiming.asynchronous) {
      output.writeln('''
  void reset_async() {
    bit rst=reset.read();
    if(!known(rst)) {
      SC_REPORT_ERROR("ASSOCIATIVE_RESET", "Unknown reset"); return;
    }
    if(rst!=sc_dt::SC_LOGIC_1) return;
''');
      if (c.requiredResetBehavior == AssociativeMemoryResetBehavior.none) {
        output.writeln('    SC_REPORT_ERROR("ASSOCIATIVE_RESET", '
            '"Reset behavior is not configured");');
      } else {
        output.writeln('    clear_entries(); data.resetSeen=true; '
            'changed.notify(sc_core::SC_ZERO_TIME);');
      }
      output.writeln('  }');
    }
    output.writeln('''
  SC_CTOR($className) {
    clear_entries();
    for(auto& r:data.visible)
      r={sc_dt::SC_LOGIC_0, index(0), matches(0)};
    SC_METHOD(tick); sensitive << clk; dont_initialize();
    SC_METHOD(drive); sensitive << changed;
''');
    if (c.requiredResetTiming == AssociativeMemoryResetTiming.asynchronous) {
      output.writeln(
          '    SC_METHOD(reset_async); sensitive << reset; dont_initialize();');
    }
    output.writeln('  }\n};');
    return output.toString();
  }

  String _generateTwoStateSystemC(
      String className, SystemCModelOptions options) {
    final coreName = '${className}__RohdHclAssociativeCore';
    String portType(int width) => width == 1
        ? 'bool'
        : width <= 64
            ? 'sc_dt::sc_uint<$width>'
            : 'sc_dt::sc_biguint<$width>';
    final output = StringBuffer()
      ..writeln(_generateFourStateSystemC(coreName, reportReset: true))
      ..writeln('SC_MODULE($className) {');
    for (final (ports, direction) in [
      (inputPorts, 'in'),
      (outputPorts, 'out')
    ]) {
      for (final port in ports.entries) {
        final innerType = _isScalar(port.key)
            ? 'sc_dt::sc_logic'
            : 'sc_dt::sc_lv<${port.value}>';
        output
          ..writeln('  sc_core::sc_$direction<${portType(port.value)}> '
              '${port.key}{"${port.key}"};')
          ..writeln('  sc_core::sc_signal<$innerType> '
              'internal_${port.key}{"internal_${port.key}"};');
      }
    }
    output.writeln('''
  sc_core::sc_signal<bool> resetObserved{"resetObserved"};
  $coreName core{"core"};
  using image=$coreName::image;
  image snapshot() const { return core.snapshot(); }
  void restore(const image& saved) { core.restore(saved); }
  void convert_inputs() {
''');
    for (final port in inputPorts.entries) {
      final type = _isScalar(port.key)
          ? 'sc_dt::sc_logic'
          : 'sc_dt::sc_lv<${port.value}>';
      output.writeln(
          '    internal_${port.key}.write($type(${port.key}.read()));');
    }
    output.writeln('  }\n  void convert_outputs() {');
    for (final port in outputPorts.entries) {
      final allow =
          options.unknownOutputs == SystemCUnknownOutputPolicy.zeroUntilReset
              ? '!resetObserved.read()'
              : 'false';
      final conversion = port.value == 1
          ? _isScalar(port.key)
              ? 'value==sc_dt::SC_LOGIC_1'
              : 'value[0]==sc_dt::SC_LOGIC_1'
          : '${portType(port.value)}(value)';
      output.writeln('''
    {
      auto value=internal_${port.key}.read();
      if(!value.is_01() && !($allow))
        SC_REPORT_ERROR("$className",
            "Unknown associative output at two-state boundary");
      if(value.is_01()) ${port.key}.write($conversion);
      else ${port.key}.write(0);
    }
''');
    }
    output.writeln('''
  }
  SC_CTOR($className) {
    core.resetObserved(resetObserved);
''');
    for (final port in [...inputPorts.keys, ...outputPorts.keys]) {
      output.writeln('    core.$port(internal_$port);');
    }
    output.writeln('    SC_METHOD(convert_inputs); sensitive');
    for (final port in inputPorts.keys) {
      output.writeln('      << $port');
    }
    output
      ..writeln('      ;')
      ..writeln('    SC_METHOD(convert_outputs); sensitive << resetObserved');
    for (final port in outputPorts.keys) {
      output.writeln('      << internal_$port');
    }
    output.writeln('      ; dont_initialize();\n  }\n};');
    return output.toString();
  }
}
