// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_model_systemc.dart
// Behavioral SystemC export for sparse addressed memory models.
//
// 2026 November 7
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';
import 'package:rohd_hcl/src/memory/behavioral/memory_value_codec.dart';
import 'package:rohd_hcl/src/memory/behavioral/systemc_storage.dart';
import 'package:rohd_hcl/src/memory/contracts/legacy_names.dart';
import 'package:rohd_hcl/src/memory/storage/register_file.dart';
import 'package:rohd_hcl/src/models/memory/memory_model.dart';
import 'package:rohd_hcl/src/models/sparse_memory_storage.dart';

/// Enum encoding constraints for one packed payload field.
class MemoryModelEnumConstraint {
  /// Least-significant bit of the field.
  final int offset;

  /// Width of the field.
  final int width;

  /// Legal encoded values.
  final List<BigInt> encodings;

  /// Freezes the field's legal encodings.
  MemoryModelEnumConstraint({
    required this.offset,
    required this.width,
    required Iterable<BigInt> encodings,
  }) : encodings = List.unmodifiable(encodings) {
    if (offset < 0 ||
        width < 1 ||
        this.encodings.isEmpty ||
        this.encodings.any(
            (value) => value < BigInt.zero || value >= (BigInt.one << width))) {
      throw ArgumentError('Invalid enum payload constraint.');
    }
  }
}

/// Simulator-independent geometry of an addressed software memory.
class MemoryModelDescription implements ComponentModelDescription {
  /// Address width.
  final int addrWidth;

  /// Former name of [addrWidth].
  @Deprecated('Use addrWidth instead.')
  int get addressWidth => addrWidth;

  /// Data width.
  final int dataWidth;

  /// Read latency in sampling edges.
  final int readLatency;

  /// Whether reset asynchronously clears storage.
  final bool asyncReset;

  /// Policy for stored words when reset is asserted.
  final MemoryModelResetPolicy resetPolicy;

  /// Policy for invalid or uncertain writes.
  final MemoryStorageInvalidWritePolicy invalidWritePolicy;

  /// Whether clocked reads sample storage before writes on the same edge.
  final bool readBeforeWrites;

  /// Finite synchronous-memory entry count, or null for general memory
  /// semantics.
  final int? synchronousEntryCount;

  /// Optional finite register-file semantics.
  final RegisterFileModelConfiguration? registerFile;

  /// Entry-indexed dynamic reset ports.
  final List<bool> dynamicResetValues;

  /// Whether one sampled reset input supplies every register-file word.
  final bool uniformDynamicReset;

  /// Whether each write port carries a byte mask.
  final List<bool> writeMasked;

  /// Mask segment counts for write ports (one for unmasked ports).
  final List<int> writeMaskWidths;

  /// Mask segment counts for read ports (one for unmasked ports).
  final List<int> readMaskWidths;

  /// Whether each read port carries an unused mask input.
  final List<bool> readMasked;

  /// Whether each read port carries a latency-aligned valid output.
  final List<bool> readValid;

  /// Enum constraints for each write payload.
  final List<List<MemoryModelEnumConstraint>> writeEnums;

  /// Enum constraints for each read payload.
  final List<List<MemoryModelEnumConstraint>> readEnums;

  /// Fixed missing-read value, or null for the default warning and X value.
  final LogicValue? missingReadValue;

  /// Creates frozen memory geometry.
  ///
  /// `addressWidth` is the deprecated former name of [addrWidth].
  MemoryModelDescription({
    required this.dataWidth,
    required this.readLatency,
    required this.asyncReset,
    required List<bool> writeMasked,
    required List<bool> readMasked,
    List<int?>? writeMaskWidths,
    List<int?>? readMaskWidths,
    int? addrWidth,
    this.resetPolicy = MemoryModelResetPolicy.clear,
    this.invalidWritePolicy =
        MemoryStorageInvalidWritePolicy.setAffectedBitsToX,
    this.readBeforeWrites = false,
    this.synchronousEntryCount,
    List<bool>? readValid,
    List<List<MemoryModelEnumConstraint>>? writeEnums,
    List<List<MemoryModelEnumConstraint>>? readEnums,
    this.missingReadValue,
    this.registerFile,
    this.uniformDynamicReset = false,
    List<bool> dynamicResetValues = const [],
    @Deprecated('Use addrWidth instead.') int? addressWidth,
  })  : addrWidth = resolveAddrWidth(addrWidth, addressWidth),
        writeMasked = List.unmodifiable(writeMasked),
        writeMaskWidths = List.unmodifiable(
            writeMaskWidths?.map((w) => w ?? 1) ??
                writeMasked.map((masked) => masked ? dataWidth ~/ 8 : 1)),
        readMaskWidths = List.unmodifiable(readMaskWidths?.map((w) => w ?? 1) ??
            readMasked.map((masked) => masked ? dataWidth ~/ 8 : 1)),
        readMasked = List.unmodifiable(readMasked),
        readValid = List.unmodifiable(
            readValid ?? List<bool>.filled(readMasked.length, false)),
        writeEnums = List.unmodifiable((writeEnums ??
                List.generate(
                    writeMasked.length, (_) => <MemoryModelEnumConstraint>[]))
            .map(List<MemoryModelEnumConstraint>.unmodifiable)),
        readEnums = List.unmodifiable((readEnums ??
                List.generate(
                    readMasked.length, (_) => <MemoryModelEnumConstraint>[]))
            .map(List<MemoryModelEnumConstraint>.unmodifiable)),
        dynamicResetValues = List.unmodifiable(dynamicResetValues) {
    if (this.addrWidth < 1 ||
        dataWidth < 1 ||
        readLatency < 0 ||
        (readBeforeWrites && (readLatency == 0 || registerFile != null)) ||
        (synchronousEntryCount != null &&
            (synchronousEntryCount! < 1 ||
                BigInt.from(synchronousEntryCount!) >
                    (BigInt.one << this.addrWidth) ||
                readLatency < 1 ||
                asyncReset ||
                registerFile != null ||
                this.readValid.contains(false))) ||
        this.readValid.length != readMasked.length ||
        this.writeEnums.length != writeMasked.length ||
        this.readEnums.length != readMasked.length ||
        (missingReadValue != null && missingReadValue!.width != dataWidth) ||
        [...this.writeEnums, ...this.readEnums].any((constraints) =>
            constraints.any((item) => item.offset + item.width > dataWidth)) ||
        (writeMasked.isEmpty && readMasked.isEmpty) ||
        (writeMaskWidths == null &&
            writeMasked.contains(true) &&
            dataWidth % 8 != 0) ||
        (readMaskWidths == null &&
            readMasked.contains(true) &&
            dataWidth % 8 != 0) ||
        this.writeMaskWidths.length != writeMasked.length ||
        this
            .writeMaskWidths
            .any((width) => width < 1 || dataWidth % width != 0) ||
        this.readMaskWidths.length != readMasked.length ||
        this
            .readMaskWidths
            .any((width) => width < 1 || dataWidth % width != 0) ||
        (dynamicResetValues.isNotEmpty &&
            (registerFile == null ||
                dynamicResetValues.length != registerFile!.entryCount)) ||
        (uniformDynamicReset &&
            (registerFile == null || dynamicResetValues.contains(true))) ||
        (registerFile != null &&
            (readLatency != 0 ||
                asyncReset ||
                readMasked.contains(true) ||
                this.readValid.contains(true) ||
                (registerFile!.uniformResetValue != null
                    ? registerFile!.uniformResetValue!.width != dataWidth
                    : registerFile!.resetValues
                        .any((value) => value.width != dataWidth))))) {
      throw ArgumentError('Invalid memory model geometry.');
    }
  }

  @override
  String get kind => 'memory';

  @override
  Map<String, int> get inputPorts => Map.unmodifiable({
        'clk': 1,
        'reset': 1,
        if (uniformDynamicReset) 'resetValue': dataWidth,
        for (var i = 0; i < dynamicResetValues.length; i++)
          if (dynamicResetValues[i]) 'resetValue_$i': dataWidth,
        for (var i = 0; i < writeMasked.length; i++) ...{
          'wr_en_$i': 1,
          'wr_addr_$i': addrWidth,
          'wr_data_$i': dataWidth,
          if (writeMasked[i]) 'wr_mask_$i': writeMaskWidths[i],
        },
        for (var i = 0; i < readMasked.length; i++) ...{
          'rd_en_$i': 1,
          'rd_addr_$i': addrWidth,
          if (readMasked[i]) 'rd_mask_$i': readMaskWidths[i],
        },
      });

  @override
  Map<String, int> get outputPorts => Map.unmodifiable({
        for (var i = 0; i < readMasked.length; i++) ...{
          'rd_data_$i': dataWidth,
          if (readValid[i]) 'rd_valid_$i': 1,
        }
      });

  void _emitPayloadNormalizers(StringBuffer source) {
    for (final (name, ports) in [
      ('write', writeEnums),
      ('read', readEnums),
    ]) {
      for (final (index, fields) in ports.indexed) {
        if (fields.isEmpty) {
          continue;
        }
        source.writeln('  static word normalize_${name}_$index(word value) {');
        for (final field in fields) {
          final legal = field.encodings
              .map((value) =>
                  'bits=="${value.toRadixString(2).padLeft(field.width, '0')}"')
              .join(' || ');
          source.writeln('''
    {
      std::string bits;
      for(int bit=${field.offset + field.width - 1};bit>=${field.offset};--bit)
        bits+=sc_dt::sc_logic(value[bit]).to_char();
      if(bits.find_first_not_of('Z')!=std::string::npos && !($legal))
        for(int bit=${field.offset};bit<${field.offset + field.width};++bit)
          value[bit]=sc_dt::SC_LOGIC_X;
    }
''');
        }
        source.writeln('    return value;\n  }');
      }
    }
  }

  String _normalizePayload(String direction, int index, String expression) {
    final constraints = direction == 'write' ? writeEnums : readEnums;
    return constraints[index].isEmpty
        ? expression
        : 'normalize_${direction}_$index($expression)';
  }

  void _emitClockedReads(StringBuffer source) {
    for (var i = 0; i < readMasked.length; i++) {
      source.writeln('''
    {
      auto r=data.reads[$i];
      word value=(!known(r.en) || r.en==sc_dt::SC_LOGIC_0 || !r.addr.is_01())
          ? word(sc_dt::SC_LOGIC_X) : read_word(r.addr);
''');
      if (readLatency == 1) {
        source.writeln('      data.outputs[$i]=value;');
      } else {
        source.writeln('      data.reads_pending.push_back'
            ' ({$i,${readLatency - 1},value});');
      }
      source.writeln('    }');
    }
  }

  void _emitSynchronousTick(StringBuffer source) {
    final limit = BigInt.from(synchronousEntryCount!);
    final allAddresses = limit == (BigInt.one << addrWidth);
    final bound = limit.toRadixString(2).padLeft(addrWidth, '0');
    source.writeln('''
    auto in_range=[](const address& addr) {
      return ${allAddresses ? 'true' : 'addr.to_string()<"$bound"'};
    };
    auto requested=[&](const read_sample& read) -> word {
      if(read.en==sc_dt::SC_LOGIC_0) return word(sc_dt::SC_LOGIC_0);
      if(read.en!=sc_dt::SC_LOGIC_1 || !read.addr.is_01())
        return word(sc_dt::SC_LOGIC_X);
      if(!in_range(read.addr)) return word(sc_dt::SC_LOGIC_0);
      return read_word(read.addr);
    };
    std::array<word, ${readMasked.length}> requests;
    if(data.reset==sc_dt::SC_LOGIC_0) {
''');
    if (readBeforeWrites) {
      source.writeln('''
      for(std::size_t i=0;i<data.reads.size();++i)
        requests[i]=requested(data.reads[i]);
''');
    }
    source.writeln('''
      std::array<word, ${writeMasked.length}> old_words;
      for(std::size_t i=0;i<data.writes.size();++i) {
        const auto& w=data.writes[i];
        if(w.addr.is_01() && in_range(w.addr)) old_words[i]=read_word(w.addr);
      }
''');
    for (var i = 0; i < writeMasked.length; i++) {
      final maskWidth = writeMaskWidths[i];
      final segmentWidth = dataWidth ~/ maskWidth;
      if (invalidWritePolicy !=
          MemoryStorageInvalidWritePolicy.setAffectedBitsToX) {
        final invalidMask = writeMasked[i] ? '!w.bytes.is_01() || ' : '';
        source.writeln('''
      {
        const auto& w=data.writes[$i];
        bool enabled=w.en!=sc_dt::SC_LOGIC_0;
''');
        if (writeMasked[i]) {
          source.writeln('''
        bool any_mask=false;
        for(int byte=0;byte<$maskWidth;++byte)
          if(w.bytes[byte]!=sc_dt::SC_LOGIC_0) any_mask=true;
        enabled=enabled && any_mask;
''');
        }
        source.writeln('''
        if(enabled && (!known(w.en) || !w.addr.is_01() || $invalidMask false)) {
          SC_REPORT_WARNING("MEMORY_INVALID_WRITE", "Uncertain write");
          ${invalidWritePolicy == MemoryStorageInvalidWritePolicy.clearAll ? 'data.words.clear();' : ''}
        } else if(enabled && in_range(w.addr)) {
          word value(sc_dt::SC_LOGIC_X);
          if(w.en==sc_dt::SC_LOGIC_1) {
''');
        if (writeMasked[i]) {
          source.writeln('''
            for(int bitIndex=0;bitIndex<$dataWidth;++bitIndex) {
              const bit select=w.bytes[bitIndex/$segmentWidth];
              value[bitIndex]=select==sc_dt::SC_LOGIC_1 ? bit(w.data[bitIndex])
                  : bit(old_words[$i][bitIndex]);
            }
''');
        } else {
          source.writeln('            value=w.data;');
        }
        source.writeln('''
          }
          data.words.write(w.addr.to_string(),value);
        }
      }
''');
        continue;
      }
      source.writeln('''
      {
        const auto& w=data.writes[$i];
        if(w.en!=sc_dt::SC_LOGIC_0) {
          if(!w.addr.is_01()) {
            data.words.write_uncertain(address(sc_dt::SC_LOGIC_X).to_string(),
                                       word(sc_dt::SC_LOGIC_1));
            SC_REPORT_WARNING("MEMORY_INVALID_WRITE", "Uncertain write address");
          } else if(in_range(w.addr)) {
            word value(sc_dt::SC_LOGIC_X);
            if(w.en==sc_dt::SC_LOGIC_1) {
''');
      if (writeMasked[i]) {
        source.writeln('''
              for(int bitIndex=0;bitIndex<$dataWidth;++bitIndex) {
                bit select=w.bytes[bitIndex/$segmentWidth];
                bit incoming=w.data[bitIndex];
                bit old=old_words[$i][bitIndex];
                value[bitIndex]=select==sc_dt::SC_LOGIC_1 ? incoming
                    : select==sc_dt::SC_LOGIC_0 ? old
                    : incoming==old ? incoming : bit(sc_dt::SC_LOGIC_X);
              }
''');
      } else {
        source.writeln('              value=w.data;');
      }
      source.writeln('''
            }
            data.words.write(w.addr.to_string(),value);
          }
        }
      }
''');
    }
    if (!readBeforeWrites) {
      source.writeln('''
      for(std::size_t i=0;i<data.reads.size();++i)
        requests[i]=requested(data.reads[i]);
''');
    }
    source.writeln('''
    } else {
      ${resetPolicy == MemoryModelResetPolicy.clear ? 'data.words.clear();' : 'if(data.reset!=sc_dt::SC_LOGIC_1) data.words.clear();'}
      data.missing=word(data.reset==sc_dt::SC_LOGIC_1
          ? sc_dt::SC_LOGIC_0 : sc_dt::SC_LOGIC_X);
      if(data.reset==sc_dt::SC_LOGIC_1) data.resetSeen=true;
    }
    for(std::size_t port=0;port<data.reads.size();++port) {
      for(int stage=$readLatency-1;stage>=0;--stage) {
        data.data_pipe[port][stage]=data.reset==sc_dt::SC_LOGIC_1
            ? word(sc_dt::SC_LOGIC_0) : data.reset!=sc_dt::SC_LOGIC_0
                ? word(sc_dt::SC_LOGIC_X)
                : stage==0 ? requests[port] : data.data_pipe[port][stage-1];
        data.valid_pipe[port][stage]=data.reset==sc_dt::SC_LOGIC_1
            ? bit(sc_dt::SC_LOGIC_0) : data.reset!=sc_dt::SC_LOGIC_0
                ? bit(sc_dt::SC_LOGIC_X)
                : stage==0 ? data.reads[port].en : data.valid_pipe[port][stage-1];
      }
      data.outputs[port]=data.data_pipe[port][$readLatency-1];
      data.valid_outputs[port]=data.valid_pipe[port][$readLatency-1];
    }
    changed.notify(sc_core::SC_ZERO_TIME);
''');
  }

  /// Emits the default sparse-memory implementation.
  String generateSystemC({
    required String className,
    SystemCModelOptions options = const SystemCModelOptions(),
  }) {
    if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(className)) {
      throw ArgumentError.value(
          className, 'className', 'Invalid C++ identifier.');
    }
    if (options.portType == SystemCModelPortType.twoState) {
      return _generateTwoStateSystemC(className, options);
    }
    return _generateFourStateSystemC(className);
  }

  String _generateFourStateSystemC(String className,
      {bool reportReset = false}) {
    if (registerFile != null) {
      return _generateRegisterFileSystemC(className, reportReset: reportReset);
    }
    String portType(int width) => width == 1 ? 'bit' : 'sc_dt::sc_lv<$width>';
    String readVector(String port, int width, String type) =>
        width == 1 ? '$type($port.read())' : '$port.read()';
    final maskWidth = writeMaskWidths.fold<int>(1, (a, b) => a > b ? a : b);
    final source = StringBuffer()
      ..writeln('#pragma once')
      ..writeln('#include <array>')
      ..writeln('#include <vector>')
      ..writeln(systemCSparseStorageDefinition)
      ..writeln('SC_MODULE($className) {')
      ..writeln('  using bit=sc_dt::sc_logic;')
      ..writeln('  using address=sc_dt::sc_lv<$addrWidth>;')
      ..writeln('  using word=sc_dt::sc_lv<$dataWidth>;')
      ..writeln('  using mask=sc_dt::sc_lv<$maskWidth>;')
      ..writeln('  using storage=RohdHclSystemCSparseStorage<$dataWidth'
          '${synchronousEntryCount == null ? '' : ',true'}>;');
    for (final (ports, direction) in [
      (inputPorts, 'in'),
      (outputPorts, 'out')
    ]) {
      for (final port in ports.entries) {
        source.writeln('  sc_core::sc_$direction<${portType(port.value)}> '
            '${port.key}{"${port.key}"};');
      }
    }
    if (reportReset) {
      source.writeln('  sc_core::sc_out<bool> resetObserved{"resetObserved"};');
    }
    _emitPayloadNormalizers(source);
    source.writeln('''
  struct write_sample { bit en; address addr; word data; mask bytes; };
  struct read_sample { bit en; address addr; };
  struct pending { int port, remaining; word value; };
  struct state {
    storage words;
    std::array<write_sample, ${writeMasked.length}> writes;
    std::array<read_sample, ${readMasked.length}> reads;
    std::array<word, ${readMasked.length}> outputs;
    std::array<bit, ${readMasked.length}> valid_outputs;
    std::array<std::array<bit, $readLatency>, ${readMasked.length}> valid_pipe;
    ${synchronousEntryCount == null ? '' : 'std::array<std::array<word, $readLatency>, ${readMasked.length}> data_pipe;'}
    ${synchronousEntryCount == null ? '' : 'word missing=word(sc_dt::SC_LOGIC_Z);'}
    std::vector<pending> reads_pending;
    bit reset=sc_dt::SC_LOGIC_X;
    bool resetSeen=false;
  };
  class image {
    friend struct $className;
    state value;
    explicit image(const state& s) : value(s) {}
  };
  state data;
  sc_core::sc_event sampled, changed, recompute;
  ${synchronousEntryCount == null ? '' : 'bit previous_clock=sc_dt::SC_LOGIC_X; bool clock_initialized=false;'}
  image snapshot() const { return image(data); }
  void restore(const image& saved) {
    data=saved.value;
    changed.notify(sc_core::SC_ZERO_TIME);
    ${synchronousEntryCount == null ? '' : 'sampled.notify(sc_core::SC_ZERO_TIME);'}
  }
  static bool known(bit x) {
    return x==sc_dt::SC_LOGIC_0 || x==sc_dt::SC_LOGIC_1;
  }
  static address scalar_address(bit x) { address v; v[0]=x; return v; }
  static word scalar_word(bit x) { word v; v[0]=x; return v; }
  static mask scalar_mask(bit x) { mask v(0); v[0]=x; return v; }
  static void check_address(const std::string& value) {
    if(value.size()!=$addrWidth ||
        value.find_first_not_of("01")!=std::string::npos)
      throw std::invalid_argument("Invalid memory address");
  }
  bool contains(const std::string& addr) const {
    check_address(addr); return data.words.contains(addr);
  }
  word peek(const std::string& addr) const {
    check_address(addr);
    if(!data.words.contains(addr)) throw std::out_of_range("Unpopulated memory");
    return data.words.read(addr,word(sc_dt::SC_LOGIC_X));
  }
  void poke(const std::string& addr, const word& value) {
    check_address(addr); data.words.write(addr,value);
  }
  word read_word(const address& addr) const {
    auto key=addr.to_string();
''');
    if (missingReadValue == null && synchronousEntryCount == null) {
      source.writeln('    if(!data.words.contains(key))\n'
          '      SC_REPORT_WARNING("MEMORY_INVALID_READ", '
          '"Reading unpopulated memory");');
    }
    source.writeln(synchronousEntryCount == null
        ? '    word missing(sc_dt::SC_LOGIC_X);'
        : '    word missing=data.missing;');
    if (missingReadValue != null && synchronousEntryCount == null) {
      for (var bit = 0; bit < dataWidth; bit++) {
        final digit =
            missingReadValue![bit].toString(includeWidth: false).toUpperCase();
        source.writeln("    missing[$bit]=sc_dt::sc_logic('$digit');");
      }
    }
    source.writeln('''
    return data.words.read(key,missing);
  }
  void input_changed() { sampled.notify(sc_core::SC_ZERO_TIME); }
  void sample() {
    data.reset=reset.read();
''');
    for (var i = 0; i < writeMasked.length; i++) {
      final mask = writeMasked[i]
          ? readVector('wr_mask_$i', writeMaskWidths[i], 'scalar_mask')
          : 'mask(sc_dt::SC_LOGIC_1)';
      final writeData = _normalizePayload(
          'write', i, readVector('wr_data_$i', dataWidth, 'scalar_word'));
      source.writeln('    data.writes[$i]={wr_en_$i.read(),'
          '${readVector('wr_addr_$i', addrWidth, 'scalar_address')},'
          '$writeData,$mask};');
    }
    for (var i = 0; i < readMasked.length; i++) {
      source.writeln('    data.reads[$i]={rd_en_$i.read(),'
          '${readVector('rd_addr_$i', addrWidth, 'scalar_address')}};');
    }
    source.writeln('''
  }
  void drive() {
''');
    for (var i = 0; i < readMasked.length; i++) {
      final output = _normalizePayload('read', i, 'data.outputs[$i]');
      source.writeln(dataWidth == 1
          ? '    rd_data_$i.write(bit(($output)[0]));'
          : '    rd_data_$i.write($output);');
      if (readValid[i]) {
        source.writeln('    rd_valid_$i.write(data.valid_outputs[$i]);');
      }
    }
    if (reportReset) {
      source.writeln('    resetObserved.write(data.resetSeen);');
    }
    if (synchronousEntryCount != null) {
      source.writeln('''
  }
  void clock_changed() {
    bit current=clk.read();
    if(!clock_initialized) {
      previous_clock=current;
      clock_initialized=true;
      return;
    }
    bit before=previous_clock;
    previous_clock=current;
    if(!known(before) || !known(current)) {
      data.words.clear();
      data.missing=word(sc_dt::SC_LOGIC_X);
      for(auto& pipeline:data.data_pipe)
        for(auto& value:pipeline) value=word(sc_dt::SC_LOGIC_X);
      for(auto& pipeline:data.valid_pipe)
        for(auto& value:pipeline) value=bit(sc_dt::SC_LOGIC_X);
      for(auto& output:data.outputs) output=word(sc_dt::SC_LOGIC_X);
      for(auto& valid:data.valid_outputs) valid=bit(sc_dt::SC_LOGIC_X);
      changed.notify(sc_core::SC_ZERO_TIME);
    } else if(before==sc_dt::SC_LOGIC_0 && current==sc_dt::SC_LOGIC_1) {
      tick();
    }
''');
    }
    source.writeln('''
  }
  void tick() {
''');
    if (synchronousEntryCount != null) {
      _emitSynchronousTick(source);
    } else {
      source.writeln('''
    std::vector<pending> remaining;
    for(auto item:data.reads_pending) {
      if(--item.remaining==0) data.outputs[item.port]=item.value;
      else remaining.push_back(item);
    }
    data.reads_pending=std::move(remaining);
    changed.notify(sc_core::SC_ZERO_TIME);
''');
      if (readLatency > 0) {
        for (var i = 0; i < readValid.length; i++) {
          if (readValid[i]) {
            source.writeln('''
    {
      auto old=data.valid_pipe[$i];
      for(int stage=0;stage<$readLatency;++stage) {
        bit next=stage==0 ? data.reads[$i].en : old[stage-1];
        data.valid_pipe[$i][stage]=data.reset==sc_dt::SC_LOGIC_1
            ? bit(sc_dt::SC_LOGIC_0) : data.reset==sc_dt::SC_LOGIC_0
                ? next : bit(sc_dt::SC_LOGIC_X);
      }
      data.valid_outputs[$i]=data.valid_pipe[$i][$readLatency-1];
    }
''');
          }
        }
      }
      source.writeln('''
    if(data.reset==sc_dt::SC_LOGIC_1) {
      data.resetSeen=true;
      ${resetPolicy == MemoryModelResetPolicy.clear ? 'data.words.clear();' : ''}
      return;
    }
''');
      if (readBeforeWrites) {
        _emitClockedReads(source);
      }
      for (var i = 0; i < writeMasked.length; i++) {
        final maskWidth = writeMaskWidths[i];
        final segmentWidth = dataWidth ~/ maskWidth;
        if (invalidWritePolicy !=
            MemoryStorageInvalidWritePolicy.setAffectedBitsToX) {
          final invalidMask = writeMasked[i] ? '!w.bytes.is_01() || ' : '';
          source.writeln('''
    {
      auto w=data.writes[$i];
      bool enabled=w.en!=sc_dt::SC_LOGIC_0;
''');
          if (writeMasked[i]) {
            source.writeln('''
      bool any_mask=false;
      for(int byte=0;byte<$maskWidth;++byte)
        if(w.bytes[byte]!=sc_dt::SC_LOGIC_0) any_mask=true;
      enabled=enabled && any_mask;
''');
          }
          source.writeln('''
      if(enabled && (!known(w.en) || !w.addr.is_01() || $invalidMask false)) {
        SC_REPORT_WARNING("MEMORY_INVALID_WRITE", "Uncertain write");
        ${invalidWritePolicy == MemoryStorageInvalidWritePolicy.clearAll ? 'data.words.clear();' : ''}
      } else if(enabled) {
''');
          if (writeMasked[i]) {
            source.writeln('''
        bool need_old=false;
        for(int byte=0;byte<$maskWidth;++byte)
          if(w.bytes[byte]==sc_dt::SC_LOGIC_0) need_old=true;
        word result=need_old ? read_word(w.addr) : word(sc_dt::SC_LOGIC_X);
        for(int byte=0;byte<$maskWidth;++byte) {
          if(w.bytes[byte]==sc_dt::SC_LOGIC_0) continue;
          for(int bit=byte*$segmentWidth;bit<(byte+1)*$segmentWidth;++bit)
            result[bit]=sc_dt::sc_logic(w.data[bit]);
        }
        data.words.write(w.addr.to_string(),result);
''');
          } else {
            source.writeln(
                '        data.words.write(w.addr.to_string(),w.data);');
          }
          source.writeln('      }\n    }');
          continue;
        }
        source.writeln('''
    {
      auto w=data.writes[$i];
      bool enabled=w.en!=sc_dt::SC_LOGIC_0;
''');
        if (writeMasked[i]) {
          source.writeln('''
      bool any_mask=false;
      for(int byte=0;byte<$maskWidth;++byte)
        if(w.bytes[byte]!=sc_dt::SC_LOGIC_0) any_mask=true;
      enabled=enabled && any_mask;
''');
        }
        source.writeln('''
      if(enabled && !w.addr.is_01()) {
        word affected(0);
''');
        if (writeMasked[i]) {
          source.writeln('''
        for(int byte=0;byte<$maskWidth;++byte)
          if(w.bytes[byte]!=sc_dt::SC_LOGIC_0)
            for(int bit=byte*$segmentWidth;bit<(byte+1)*$segmentWidth;++bit) affected[bit]=sc_dt::SC_LOGIC_1;
''');
        } else {
          source.writeln('        affected=word(sc_dt::SC_LOGIC_1);');
        }
        source.writeln('''
        data.words.write_uncertain(w.addr.to_string(),affected);
        SC_REPORT_WARNING("MEMORY_INVALID_WRITE", "Uncertain write address");
      } else if(enabled) {
''');
        if (writeMasked[i]) {
          source.writeln('''
        if(!known(w.en) || !w.bytes.is_01())
          SC_REPORT_WARNING("MEMORY_INVALID_WRITE", "Uncertain write control");
        bool need_old=false;
        for(int byte=0;byte<$maskWidth;++byte)
          if(w.bytes[byte]==sc_dt::SC_LOGIC_0) need_old=true;
        word result=need_old ? read_word(w.addr) : word(sc_dt::SC_LOGIC_X);
        for(int byte=0;byte<$maskWidth;++byte) {
          if(w.bytes[byte]==sc_dt::SC_LOGIC_0) continue;
          for(int bit=byte*$segmentWidth;bit<(byte+1)*$segmentWidth;++bit)
            result[bit]=(!known(w.en) || !known(w.bytes[byte]))
              ? sc_dt::sc_logic(sc_dt::SC_LOGIC_X) : sc_dt::sc_logic(w.data[bit]);
        }
        data.words.write(w.addr.to_string(),result);
''');
        } else {
          source.writeln('''
        if(!known(w.en))
          SC_REPORT_WARNING("MEMORY_INVALID_WRITE", "Uncertain write enable");
        data.words.write(w.addr.to_string(),
            known(w.en) ? w.data : word(sc_dt::SC_LOGIC_X));
''');
        }
        source.writeln('      }\n    }');
      }
      if (readLatency == 0) {
        source.writeln('    recompute.notify(sc_core::SC_ZERO_TIME);');
      } else if (!readBeforeWrites) {
        _emitClockedReads(source);
      }
    }
    source.writeln('  }');
    if (asyncReset) {
      source
        ..writeln('  void reset_async() {')
        ..writeln(resetPolicy == MemoryModelResetPolicy.clear
            ? '    data.words.clear();'
            : '')
        ..writeln('    data.resetSeen=true;')
        ..writeln('    changed.notify(sc_core::SC_ZERO_TIME);')
        ..writeln('  }');
    }
    if (readLatency == 0) {
      source.writeln('  void read_comb() {');
      for (var i = 0; i < readMasked.length; i++) {
        source.writeln('''
    {
      bit en=rd_en_$i.read();
      address addr=${readVector('rd_addr_$i', addrWidth, 'scalar_address')};
      data.outputs[$i]=(!known(en) || en==sc_dt::SC_LOGIC_0 || !addr.is_01())
          ? word(sc_dt::SC_LOGIC_X) : read_word(addr);
    }
''');
        if (readValid[i]) {
          source.writeln('    data.valid_outputs[$i]=rd_en_$i.read();');
        }
      }
      source.writeln('    changed.notify(sc_core::SC_ZERO_TIME);\n  }');
    }
    source.writeln('''
  SC_CTOR($className) {
    for(auto& output:data.outputs) output=word(sc_dt::SC_LOGIC_Z);
    ${synchronousEntryCount == null ? '' : 'for(auto& pipeline:data.data_pipe) for(auto& value:pipeline) value=word(sc_dt::SC_LOGIC_Z);'}
    ${synchronousEntryCount == null ? '' : 'for(auto& pipeline:data.valid_pipe) for(auto& value:pipeline) value=bit(sc_dt::SC_LOGIC_Z);'}
    ${synchronousEntryCount == null ? '' : 'for(auto& value:data.valid_outputs) value=bit(sc_dt::SC_LOGIC_Z);'}
    ${synchronousEntryCount == null ? 'SC_METHOD(tick); sensitive << clk.pos(); dont_initialize();' : 'SC_METHOD(clock_changed); sensitive << clk; dont_initialize();'}
    SC_METHOD(input_changed); sensitive << reset
''');
    for (var i = 0; i < writeMasked.length; i++) {
      source.writeln('      << wr_en_$i << wr_addr_$i << wr_data_$i'
          '${writeMasked[i] ? ' << wr_mask_$i' : ''}');
    }
    for (var i = 0; i < readMasked.length; i++) {
      source.writeln('      << rd_en_$i << rd_addr_$i');
    }
    source
      ..writeln('      ; dont_initialize();')
      ..writeln('    SC_METHOD(sample); sensitive << sampled;')
      ..writeln('    SC_METHOD(drive); sensitive << changed;');
    if (asyncReset) {
      source.writeln('    SC_METHOD(reset_async); sensitive << reset.pos();'
          ' dont_initialize();');
    }
    if (readLatency == 0) {
      source.writeln('    SC_METHOD(read_comb); sensitive << recompute');
      for (var i = 0; i < readMasked.length; i++) {
        source.writeln('      << rd_en_$i << rd_addr_$i');
      }
      source.writeln('      ; dont_initialize();');
    }
    source.writeln('  }\n};');
    return source.toString();
  }

  String _generateTwoStateSystemC(
      String className, SystemCModelOptions options) {
    final coreName = '${className}__RohdHclMemoryCore';
    String portType(int width) => width == 1
        ? 'bool'
        : width <= 64
            ? 'sc_dt::sc_uint<$width>'
            : 'sc_dt::sc_biguint<$width>';
    String innerType(int width) =>
        width == 1 ? 'sc_dt::sc_logic' : 'sc_dt::sc_lv<$width>';
    final source = StringBuffer()
      ..writeln(_generateFourStateSystemC(coreName, reportReset: true))
      ..writeln('SC_MODULE($className) {');
    for (final (ports, direction) in [
      (inputPorts, 'in'),
      (outputPorts, 'out')
    ]) {
      for (final port in ports.entries) {
        source
          ..writeln('  sc_core::sc_$direction<${portType(port.value)}> '
              '${port.key}{"${port.key}"};')
          ..writeln('  sc_core::sc_signal<${innerType(port.value)}> '
              'internal_${port.key}{"internal_${port.key}"};');
      }
    }
    source.writeln('''
  sc_core::sc_signal<bool> resetObserved{"resetObserved"};
  sc_core::sc_event outputChanged;
  $coreName core{"core"};
  using image=$coreName::image;
  using word=$coreName::word;
  image snapshot() const { return core.snapshot(); }
  void restore(const image& saved) { core.restore(saved); }
  bool contains(const std::string& addr) const { return core.contains(addr); }
  word peek(const std::string& addr) const { return core.peek(addr); }
  void poke(const std::string& addr, const word& value) { core.poke(addr,value); }
  void convert_inputs() {
''');
    for (final port in inputPorts.entries) {
      final value = port.value == 1
          ? 'sc_dt::sc_logic(${port.key}.read())'
          : 'sc_dt::sc_lv<${port.value}>(${port.key}.read())';
      source.writeln('    internal_${port.key}.write($value);');
    }
    source.writeln('  }\n'
        '  void schedule_outputs() {\n'
        '    outputChanged.notify(sc_core::SC_ZERO_TIME);\n'
        '  }\n'
        '  void convert_outputs() {');
    for (final port in outputPorts.entries) {
      final allow =
          options.unknownOutputs == SystemCUnknownOutputPolicy.zeroUntilReset
              ? '!resetObserved.read()'
              : 'false';
      final conversion = port.value == 1
          ? 'value==sc_dt::SC_LOGIC_1'
          : '${portType(port.value)}(value)';
      source.writeln('''
    {
      auto value=internal_${port.key}.read();
      if(!value.is_01() && !($allow))
        SC_REPORT_ERROR("$className",
            "Unknown memory output at two-state boundary");
      if(value.is_01()) ${port.key}.write($conversion);
      else ${port.key}.write(0);
    }
''');
    }
    source.writeln('''
  }
  SC_CTOR($className) {
    core.resetObserved(resetObserved);
''');
    for (final port in [...inputPorts.keys, ...outputPorts.keys]) {
      source.writeln('    core.$port(internal_$port);');
    }
    source.writeln('    SC_METHOD(convert_inputs); sensitive');
    for (final port in inputPorts.keys) {
      source.writeln('      << $port');
    }
    source
      ..writeln('      ;')
      ..writeln('    SC_METHOD(schedule_outputs); sensitive << resetObserved');
    for (final port in outputPorts.keys) {
      source.writeln('      << internal_$port');
    }
    source.writeln('      ; dont_initialize();\n'
        '    SC_METHOD(convert_outputs); sensitive << outputChanged; '
        'dont_initialize();\n  }\n};');
    return source.toString();
  }

  String _generateRegisterFileSystemC(String className,
      {bool reportReset = false}) {
    final config = registerFile!;
    final preserveBits =
        config.fourStatePolicy == RegisterFileFourStatePolicy.bitwise;
    final unwritten = preserveBits ? 'SC_LOGIC_Z' : 'SC_LOGIC_X';
    String literal(LogicValue value) {
      final bits = MemoryValueCodec.binary(value).toUpperCase();
      return 'word("${preserveBits ? bits : bits.replaceAll('Z', 'X')}")';
    }

    final selectMask = preserveBits ? 'select_word' : 'select_mask_word';
    String portType(int width) => width == 1 ? 'bit' : 'sc_dt::sc_lv<$width>';
    String readVector(String port, int width, String type) =>
        width == 1 ? '$type($port.read())' : '$port.read()';
    String address(int index) => index.toRadixString(2).padLeft(addrWidth, '0');
    final count = BigInt.from(config.entryCount) < (BigInt.one << addrWidth)
        ? config.entryCount
        : (BigInt.one << addrWidth).toInt();
    final maskWidth = writeMaskWidths.fold<int>(1, (a, b) => a > b ? a : b);
    final source = StringBuffer()
      ..writeln('#pragma once')
      ..writeln('#include <array>')
      ..writeln(systemCSparseStorageDefinition)
      ..writeln('SC_MODULE($className) {')
      ..writeln('  using bit=sc_dt::sc_logic;')
      ..writeln('  using address=sc_dt::sc_lv<$addrWidth>;')
      ..writeln('  using word=sc_dt::sc_lv<$dataWidth>;')
      ..writeln('  using mask=sc_dt::sc_lv<$maskWidth>;')
      ..writeln('  using storage=RohdHclSystemCSparseStorage<'
          '$dataWidth,$preserveBits>;');
    for (final (ports, direction) in [
      (inputPorts, 'in'),
      (outputPorts, 'out')
    ]) {
      for (final port in ports.entries) {
        source.writeln('  sc_core::sc_$direction<${portType(port.value)}> '
            '${port.key}{"${port.key}"};');
      }
    }
    if (reportReset) {
      source.writeln('  sc_core::sc_out<bool> resetObserved{"resetObserved"};');
    }
    _emitPayloadNormalizers(source);
    source.writeln('''
  struct write_sample {
    bit en; address addr; word data; mask bytes; bool masked; int segments;
  };
  struct state {
    storage words;
    word missing=word(sc_dt::$unwritten);
    bool defaultPopulated=false;
    std::array<write_sample, ${writeMasked.length}> writes;
    std::array<word, ${readMasked.length}> outputs;
    std::unordered_map<int,word> resetValues;
    bit reset=sc_dt::SC_LOGIC_X;
    bool resetSeen=false;
  };
  class image {
    friend struct $className;
    state value;
    explicit image(const state& s) : value(s) {}
  };
  state data;
  sc_core::sc_event sampled, changed, recompute;
  image snapshot() const { return image(data); }
  void restore(const image& saved) {
    data=saved.value;
    changed.notify(sc_core::SC_ZERO_TIME);
  }
  static address scalar_address(bit x) { address v; v[0]=x; return v; }
  static word scalar_word(bit x) { word v; v[0]=x; return v; }
  static mask scalar_mask(bit x) { mask v(0); v[0]=x; return v; }
  static word normalize_stored(word value) {
    ${preserveBits ? '' : '''
    for(int b=0;b<$dataWidth;++b)
      if(value[b]==sc_dt::SC_LOGIC_Z) value[b]=sc_dt::SC_LOGIC_X;
'''}
    return value;
  }
  static bit equal_address(const address& left, const address& right) {
    bit result=sc_dt::SC_LOGIC_1;
    for(int i=0;i<$addrWidth;++i) {
      bit a=left[i], b=right[i];
      result=result & (a.is_01() && b.is_01()
          ? bit(a==b ? sc_dt::SC_LOGIC_1 : sc_dt::SC_LOGIC_0)
          : bit(sc_dt::SC_LOGIC_X));
    }
    return result;
  }
  static void check_address(const std::string& value) {
    if(value.size()!=$addrWidth ||
        value.find_first_not_of("01")!=std::string::npos)
      throw std::invalid_argument("Invalid memory address");
  }
  bool contains(const std::string& addr) const {
    check_address(addr);
    return data.words.contains(addr) ||
        (data.defaultPopulated && in_range(address(addr.c_str()))==sc_dt::SC_LOGIC_1);
  }
  word peek(const std::string& addr) const {
    check_address(addr);
    if(!contains(addr)) throw std::out_of_range("Unpopulated memory");
    return data.words.read(addr,data.missing);
  }
  void poke(const std::string& addr, const word& value) {
    check_address(addr); data.words.write(addr,value);
  }
  word read_word(const address& addr) const {
    return in_range(addr)==sc_dt::SC_LOGIC_1
        ? data.words.read(addr.to_string(),data.missing) : word(0);
  }
  bit in_range(const address& addr) const {
    if(!addr.is_01()) return bit(sc_dt::SC_LOGIC_X);
''');
    if (BigInt.from(count) == (BigInt.one << addrWidth)) {
      source.writeln('    return bit(sc_dt::SC_LOGIC_1);');
    } else {
      source.writeln('    return bit(addr.to_string()< '
          '"${address(count)}" ? sc_dt::SC_LOGIC_1 : sc_dt::SC_LOGIC_0);');
    }
    source.writeln('''
  }

  static word select_word(bit select, const word& yes, const word& no) {
    if(select==sc_dt::SC_LOGIC_1) return yes;
    if(select==sc_dt::SC_LOGIC_0) return no;
    word result;
    for(int b=0;b<$dataWidth;++b)
      result[b]=bit(yes[b])==bit(no[b]) ? bit(yes[b]) : bit(sc_dt::SC_LOGIC_X);
    return result;
  }
  word read_unknown_address(const address& addr) const {
    if(addr.is_01()) return read_word(addr);
    ${config.caseRead ? 'return word(0);' : preserveBits ? '' : 'return word(sc_dt::SC_LOGIC_X);'}
    // Digit-DP counts compatible in-range addresses without enumerating them.
    word result(0);
    for(const auto& entry:data.words.explicit_entries()) {
      const address candidate(entry.first.c_str());
      const bit selected=equal_address(addr,candidate);
      if(in_range(candidate)==sc_dt::SC_LOGIC_1 && selected!=sc_dt::SC_LOGIC_0) {
        result=select_word(selected,entry.second,result);
      }
    }
    for(const auto& region:data.words.implicit_regions(addr.to_string(),
        "${count.toRadixString(2).padLeft(addrWidth + 1, '0')}",data.missing,false))
      result=select_word(bit(sc_dt::SC_LOGIC_X),region.value,result);
    return result;
  }
''');
    if (!preserveBits) {
      source.writeln('''
  static word select_mask_word(bit select, const word& yes, const word& no) {
    if(!select.is_01()) return word(sc_dt::SC_LOGIC_X);
    return select_word(select,yes,no);
  }
''');
    }
    source.writeln('''
  void input_changed() { sampled.notify(sc_core::SC_ZERO_TIME); }
  void sample() {
    data.reset=reset.read();
''');
    for (var i = 0; i < writeMasked.length; i++) {
      final mask = writeMasked[i]
          ? readVector('wr_mask_$i', writeMaskWidths[i], 'scalar_mask')
          : 'mask(sc_dt::SC_LOGIC_1)';
      final writeData = _normalizePayload(
          'write', i, readVector('wr_data_$i', dataWidth, 'scalar_word'));
      source.writeln('    data.writes[$i]={wr_en_$i.read(),'
          '${readVector('wr_addr_$i', addrWidth, 'scalar_address')},'
          '$writeData,$mask,'
          '${writeMasked[i]},${writeMaskWidths[i]}};');
    }
    if (uniformDynamicReset) {
      source.writeln('    data.resetValues[0]='
          '${readVector('resetValue', dataWidth, 'scalar_word')};');
    }
    for (var index = 0; index < dynamicResetValues.length; index++) {
      if (dynamicResetValues[index]) {
        source.writeln('    data.resetValues[$index]='
            '${readVector('resetValue_$index', dataWidth, 'scalar_word')};');
      }
    }
    source.writeln('''
  }
  void drive() {
''');
    for (var i = 0; i < readMasked.length; i++) {
      final output = _normalizePayload('read', i, 'data.outputs[$i]');
      source.writeln(dataWidth == 1
          ? '    rd_data_$i.write(bit(($output)[0]));'
          : '    rd_data_$i.write($output);');
    }
    if (reportReset) {
      source.writeln('    resetObserved.write(data.resetSeen);');
    }
    source.writeln('''
  }
  void tick() {
    if(data.reset==sc_dt::SC_LOGIC_1) {
      data.resetSeen=true;
''');
    if (resetPolicy == MemoryModelResetPolicy.clear) {
      final common = config.resetValues.first;
      final baseline = uniformDynamicReset
          ? 'normalize_stored(data.resetValues[0])'
          : literal(common);
      source.writeln('      data.words.clear();\n'
          '      data.missing=$baseline;\n'
          '      data.defaultPopulated=true;');
      for (var index = 0;
          index <
              (uniformDynamicReset ||
                      config.uniformResetValue != null &&
                          !dynamicResetValues.contains(true)
                  ? 0
                  : count);
          index++) {
        if (dynamicResetValues.isNotEmpty && dynamicResetValues[index]) {
          source.writeln('      data.words.write("${address(index)}", '
              'data.resetValues[$index]);');
          continue;
        }
        final value = config.resetValues[index];
        if (value != common) {
          source.writeln('      data.words.write("${address(index)}",'
              '${literal(value)});');
        }
      }
    }
    source.writeln('''
    } else if(data.reset!=sc_dt::SC_LOGIC_0) {
      data.words.clear();
      data.missing=word(sc_dt::SC_LOGIC_X);
      data.defaultPopulated=true;
    } else {
      bool uncertain=false;
      std::array<word, ${writeMasked.length}> old_words;
      for(std::size_t i=0;i<data.writes.size();++i) {
        const auto& w=data.writes[i];
        if(w.addr.is_01()) old_words[i]=read_word(w.addr);
        else if(w.en!=sc_dt::SC_LOGIC_0) uncertain=true;
      }
      auto merge_write=[&](const write_sample& w,word incoming,const word& old) {
          word result=incoming;
          if(w.masked) {
            for(int byte=0;byte<w.segments;++byte) {
              word merged=$selectMask(bit(w.bytes[byte]),incoming,old);
              for(int b=byte*($dataWidth/w.segments);b<(byte+1)*($dataWidth/w.segments);++b)
                result[b]=${config.bitwiseWriteMask ? '(bit(incoming[b]) & bit(w.bytes[byte])) | (bit(old[b]) & ~bit(w.bytes[byte]))' : 'merged[b]'};
            }
          }
          return result;
      };
      auto apply_write=[&](const std::string& key, const write_sample& w, word old) {
        bit selected=w.en & equal_address(w.addr,address(key.c_str()));
        if(selected==sc_dt::SC_LOGIC_0) return;
        const word incoming=selected==sc_dt::SC_LOGIC_1
            ? w.data : word(sc_dt::SC_LOGIC_X);
        data.words.write(key,merge_write(w,incoming,old));
      };
      if(uncertain && ${invalidWritePolicy == MemoryStorageInvalidWritePolicy.setAffectedBitsToX}) {
        std::vector<storage::transform> writes;
        for(const auto& w:data.writes) {
          if(w.en==sc_dt::SC_LOGIC_0) continue;
          const word incoming=w.en==sc_dt::SC_LOGIC_1 && w.addr.is_01()
              ? w.data : word(sc_dt::SC_LOGIC_X);
          writes.push_back({w.addr.to_string(),
              merge_write(w,incoming,word(sc_dt::SC_LOGIC_0)),
              merge_write(w,incoming,word(sc_dt::SC_LOGIC_1)),
              merge_write(w,incoming,word(sc_dt::SC_LOGIC_X)),
              merge_write(w,incoming,word(sc_dt::SC_LOGIC_Z))});
        }
        data.words.write_batch(writes,
            "${count.toRadixString(2).padLeft(addrWidth + 1, '0')}");
        for(const auto& w:data.writes)
          if(w.en!=sc_dt::SC_LOGIC_0 && w.addr.is_01() &&
              in_range(w.addr)==sc_dt::SC_LOGIC_1)
            data.words.write(w.addr.to_string(),read_word(w.addr));
      } else {
      for(std::size_t i=0;i<data.writes.size();++i) {
        const auto& w=data.writes[i];
        if(w.en==sc_dt::SC_LOGIC_0) continue;
''');
    if (invalidWritePolicy !=
        MemoryStorageInvalidWritePolicy.setAffectedBitsToX) {
      source.writeln('''
        if(w.masked) {
          bool any_mask=false;
          for(int segment=0;segment<w.segments;++segment)
            if(w.bytes[segment]!=sc_dt::SC_LOGIC_0) any_mask=true;
          if(!any_mask) continue;
        }
        if(!w.en.is_01() || !w.addr.is_01() ||
            (w.masked && !w.bytes.is_01())) {
          SC_REPORT_WARNING("MEMORY_INVALID_WRITE", "Uncertain write");
''');
      if (invalidWritePolicy == MemoryStorageInvalidWritePolicy.clearAll) {
        source.writeln('''
          data.words.clear();
          data.missing=word(sc_dt::SC_LOGIC_X);
          data.defaultPopulated=true;
          for(auto& old:old_words) old=word(sc_dt::SC_LOGIC_X);
''');
      }
      source.writeln('          continue;\n        }');
    }
    source.writeln('''
        if(w.addr.is_01()) {
          if(in_range(w.addr)==sc_dt::SC_LOGIC_1)
            apply_write(w.addr.to_string(),w,old_words[i]);
        }
      }
      }
    }
    recompute.notify(sc_core::SC_ZERO_TIME);
  }
  void read_comb() {
''');
    for (var i = 0; i < readMasked.length; i++) {
      source.writeln('''
    {
      bit en=rd_en_$i.read();
      address addr=${readVector('rd_addr_$i', addrWidth, 'scalar_address')};
      word stored=read_unknown_address(addr);
      word result=stored;
''');
      if (config.readUnderWrite == RegisterFileReadUnderWrite.writeFirst) {
        for (var w = 0; w < writeMasked.length; w++) {
          final writeAddress =
              readVector('wr_addr_$w', addrWidth, 'scalar_address');
          final writeData = _normalizePayload(
              'write', w, readVector('wr_data_$w', dataWidth, 'scalar_word'));
          source.writeln('''
      {
        address write_addr=$writeAddress;
        word write_data=$writeData;
        bit equal=equal_address(addr,write_addr);
        bit match=(~reset.read()) & wr_en_$w.read() & equal & in_range(addr);
''');
          if (!preserveBits) {
            source.writeln('''
        for(int b=0;b<$dataWidth;++b)
          if(write_data[b]==sc_dt::SC_LOGIC_Z) write_data[b]=sc_dt::SC_LOGIC_X;
''');
          }
          if (invalidWritePolicy !=
              MemoryStorageInvalidWritePolicy.setAffectedBitsToX) {
            final mask =
                readVector('wr_mask_$w', writeMaskWidths[w], 'scalar_mask');
            final invalidMask = writeMasked[w] ? '!$mask.is_01()' : 'false';
            source.writeln('''
        if(!wr_en_$w.read().is_01() || !write_addr.is_01() || $invalidMask)
          match=bit(sc_dt::SC_LOGIC_0);
''');
          }
          if (writeMasked[w]) {
            final segments = writeMaskWidths[w];
            final segmentWidth = dataWidth ~/ segments;
            source.writeln('''
        mask bytes=${readVector('wr_mask_$w', segments, 'scalar_mask')};
        for(int byte=0;byte<$segments;++byte) {
          word selected=$selectMask(bit(bytes[byte]),write_data,stored);
          for(int b=byte*$segmentWidth;b<(byte+1)*$segmentWidth;++b)
            write_data[b]=${config.bitwiseWriteMask ? '(bit(write_data[b]) & bit(bytes[byte])) | (bit(stored[b]) & ~bit(bytes[byte]))' : 'selected[b]'};
        }
''');
          }
          source.writeln('''
        result=select_word(match,write_data,result);
      }
''');
        }
      }
      if (config.caseRead) {
        source.writeln('      if(!addr.is_01()) result=word(0);');
      }
      final readData = preserveBits
          ? 'select_word(en,result,word(0))'
          : 'en==sc_dt::SC_LOGIC_0 ? word(0) : '
              '(!en.is_01() ${config.caseRead ? '' : '|| !addr.is_01()'}) ? '
              'word(sc_dt::SC_LOGIC_X) : result';
      source.writeln('      data.outputs[$i]=$readData;\n    }');
    }
    source.writeln('''
    changed.notify(sc_core::SC_ZERO_TIME);
  }
  SC_CTOR($className) {
    for(auto& output:data.outputs) output=word(sc_dt::$unwritten);
''');
    final initialValues = config.initialValues;
    if (initialValues != null) {
      final common = initialValues.first;
      source.writeln('    data.missing=${literal(common)};\n'
          '    data.defaultPopulated=true;');
      for (var index = 0;
          index < (config.uniformInitialValue != null ? 0 : count);
          index++) {
        final value = initialValues[index];
        if (value != common) {
          source.writeln('    data.words.write("${address(index)}",'
              '${literal(value)});');
        }
      }
    }
    source.writeln('''
    SC_METHOD(tick); sensitive << clk.pos(); dont_initialize();
    SC_METHOD(input_changed); sensitive << reset
''');
    if (uniformDynamicReset) {
      source.writeln('      << resetValue');
    }
    for (var index = 0; index < dynamicResetValues.length; index++) {
      if (dynamicResetValues[index]) {
        source.writeln('      << resetValue_$index');
      }
    }
    for (var i = 0; i < writeMasked.length; i++) {
      source.writeln('      << wr_en_$i << wr_addr_$i << wr_data_$i'
          '${writeMasked[i] ? ' << wr_mask_$i' : ''}');
    }
    source
      ..writeln('      ; dont_initialize();')
      ..writeln('    SC_METHOD(sample); sensitive << sampled;')
      ..writeln('    SC_METHOD(drive); sensitive << changed;')
      ..writeln('    SC_METHOD(read_comb); sensitive << recompute');
    for (var i = 0; i < readMasked.length; i++) {
      source.writeln('      << rd_en_$i << rd_addr_$i');
    }
    if (config.readUnderWrite == RegisterFileReadUnderWrite.writeFirst) {
      source.writeln('      << reset');
      for (var i = 0; i < writeMasked.length; i++) {
        source.writeln('      << wr_en_$i << wr_addr_$i << wr_data_$i'
            '${writeMasked[i] ? ' << wr_mask_$i' : ''}');
      }
    }
    source
      ..writeln('      ;')
      ..writeln('  }\n};');
    return source.toString();
  }
}
