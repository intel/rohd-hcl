// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synchronous_ram_model_systemc.dart
// Portable SystemC implementation of the synchronous RAM contract model.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';
import 'package:rohd_hcl/src/memory/behavioral/systemc_two_state_adapter.dart';
import 'package:rohd_hcl/src/memory/contracts/synchronous_memory.dart';
import 'package:rohd_hcl/src/models/memory/memory_model_systemc.dart';

/// Immutable configuration of a `SynchronousRamModel`.
///
/// The generated SystemC keeps words in the four-state model of [storage]
/// and applies the same contract around it as the Dart model: bits that are
/// unknown until written, same-address collisions, and reads of unused
/// addresses. Its internal state is four-state for either port type.
class SynchronousRamModelDescription implements ComponentModelDescription {
  /// Address width.
  final int addrWidth;

  /// Word width.
  final int dataWidth;

  /// Number of addressable words.
  final int entryCount;

  /// Cycles from an enabled read to its data and `valid`.
  final int readLatency;

  /// Behavior of a read of an address written in the same cycle.
  final SynchronousRamReadUnderWrite readUnderWrite;

  /// Whether reset clears stored words or leaves them unchanged.
  final SynchronousMemoryResetBehavior storageReset;

  /// Data bits per mask bit for each write port, or null when unmasked.
  final List<int?> writeMaskSegmentWidths;

  /// Number of read ports.
  final int readPortCount;

  /// The sparse word storage, including any per-bit written flags.
  final MemoryModelDescription storage;

  /// Creates a description around the model's [storage].
  SynchronousRamModelDescription({
    required this.addrWidth,
    required this.dataWidth,
    required this.entryCount,
    required this.readLatency,
    required this.readUnderWrite,
    required this.storageReset,
    required List<int?> writeMaskSegmentWidths,
    required this.readPortCount,
    required this.storage,
  }) : writeMaskSegmentWidths = List.unmodifiable(writeMaskSegmentWidths) {
    if (addrWidth < 1 ||
        dataWidth < 1 ||
        entryCount < 1 ||
        BigInt.from(entryCount) > (BigInt.one << addrWidth) ||
        readLatency < 1 ||
        this.writeMaskSegmentWidths.any((segment) =>
            segment != null && (segment < 1 || dataWidth % segment != 0)) ||
        storage.dataWidth != _storedWidth ||
        storage.addrWidth != addrWidth) {
      throw ArgumentError('Invalid synchronous RAM model geometry.');
    }
  }

  bool get _tracksWritten =>
      storageReset == SynchronousMemoryResetBehavior.none;

  int get _storedWidth => _tracksWritten ? 2 * dataWidth : dataWidth;

  bool get _hasUnusedAddresses =>
      BigInt.from(entryCount) < (BigInt.one << addrWidth);

  @override
  String get kind => 'synchronousRam';

  @override
  Map<String, int> get inputPorts => Map.unmodifiable({
        'clk': 1,
        'reset': 1,
        for (final (index, segment) in writeMaskSegmentWidths.indexed) ...{
          'wr_en_$index': 1,
          'wr_addr_$index': addrWidth,
          'wr_data_$index': dataWidth,
          if (segment != null) 'wr_mask_$index': dataWidth ~/ segment,
        },
        for (var index = 0; index < readPortCount; index++) ...{
          'rd_en_$index': 1,
          'rd_addr_$index': addrWidth,
        },
      });

  @override
  Map<String, int> get outputPorts => Map.unmodifiable({
        for (var index = 0; index < readPortCount; index++) ...{
          'rd_data_$index': dataWidth,
          'rd_valid_$index': 1,
        },
      });

  /// Generates standalone SystemC for this model.
  ///
  /// Two-state ports report an unknown read data bit as an error while its
  /// `valid` is high; data is not checked otherwise.
  String generateSystemC({
    required String className,
    SystemCModelOptions options = const SystemCModelOptions(),
  }) {
    if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(className)) {
      throw ArgumentError.value(
          className, 'className', 'Invalid C++ identifier.');
    }
    if (options.portType == SystemCModelPortType.twoState) {
      return generateTwoStateSystemCAdapter(
        className: className,
        coreClassName: '${className}_four_state',
        coreSource: _fourState('${className}_four_state'),
        inputPorts: inputPorts,
        outputPorts: outputPorts,
        options: options,
        qualifiedBy: {
          for (var index = 0; index < readPortCount; index++)
            'rd_data_$index': 'rd_valid_$index',
        },
      );
    }
    return _fourState(className);
  }

  String _fourState(String className) {
    String type(int width) =>
        width == 1 ? 'sc_dt::sc_logic' : 'sc_dt::sc_lv<$width>';
    // Reads of ports and signals as vectors, and vectors as their values.
    String vector(String read, int width) => width == 1 ? 'vec1($read)' : read;
    String value(String vector, int width) =>
        width == 1 ? 'bit($vector[0])' : vector;

    final writers = writeMaskSegmentWidths.length;
    final collides = writers > 0;
    final undefined =
        collides && readUnderWrite == SynchronousRamReadUnderWrite.undefined;
    final noChange =
        collides && readUnderWrite == SynchronousRamReadUnderWrite.noChange;
    final last = readLatency - 1;
    final storageClass = '${className}_storage';

    final source = StringBuffer()
      ..writeln(storage.generateSystemC(className: storageClass))
      ..writeln('#include <cstdint>')
      ..writeln('SC_MODULE($className) {')
      ..writeln('  using bit=sc_dt::sc_logic;')
      ..writeln('  using word=sc_dt::sc_lv<$dataWidth>;')
      ..writeln('  using stored=sc_dt::sc_lv<$_storedWidth>;')
      ..writeln('  using address=sc_dt::sc_lv<$addrWidth>;');
    for (final (ports, direction) in [
      (inputPorts, 'in'),
      (outputPorts, 'out')
    ]) {
      for (final port in ports.entries) {
        source.writeln('  sc_core::sc_$direction<${type(port.value)}> '
            '${port.key}{"${port.key}"};');
      }
    }

    source
      ..writeln('  $storageClass storage{"storage"};')
      ..writeln('  sc_core::sc_signal<bool> clocked{"clocked"};');
    for (final (index, segment) in writeMaskSegmentWidths.indexed) {
      source.writeln('  sc_core::sc_signal<${type(_storedWidth)}> '
          's_wr_data_$index{"s_wr_data_$index"};');
      if (segment != null) {
        final width = storage.inputPorts['wr_mask_$index']!;
        source.writeln('  sc_core::sc_signal<${type(width)}> '
            's_wr_mask_$index{"s_wr_mask_$index"};');
      }
    }
    for (var index = 0; index < readPortCount; index++) {
      source
        ..writeln('  sc_core::sc_signal<${type(_storedWidth)}> '
            's_rd_data_$index{"s_rd_data_$index"};')
        ..writeln('  sc_core::sc_signal<bit> '
            's_rd_valid_$index{"s_rd_valid_$index"};');
      for (var stage = 0; stage < readLatency; stage++) {
        if (undefined) {
          source.writeln('  sc_core::sc_signal<word> '
              'affected_${index}_$stage{"affected_${index}_$stage"};');
        }
        if (noChange) {
          source.writeln('  sc_core::sc_signal<bit> '
              'collided_${index}_$stage{"collided_${index}_$stage"};');
        }
        if (_hasUnusedAddresses) {
          source.writeln('  sc_core::sc_signal<bit> '
              'outside_${index}_$stage{"outside_${index}_$stage"};');
        }
      }
      if (noChange) {
        source
          ..writeln('  sc_core::sc_signal<word> '
              'held_$index{"held_$index"};')
          ..writeln('  sc_core::sc_signal<word> '
              'previous_$index{"previous_$index"};');
      }
    }

    source.writeln('''
  static sc_dt::sc_lv<1> vec1(bit value) {
    sc_dt::sc_lv<1> result; result[0]=value; return result;
  }
  static word unknown() { return word(sc_dt::SC_LOGIC_X); }
  static word fill(bit value) {
    word result; for(int b=0;b<$dataWidth;++b) result[b]=value; return result;
  }
  // Comparisons and selections are unknown when their operands are.
  static bit equal(const address& left, const address& right) {
    if(!left.is_01() || !right.is_01()) return sc_dt::SC_LOGIC_X;
    return bit(left==right);
  }
  static bit outside(const address& addr) {
    if(!addr.is_01()) return sc_dt::SC_LOGIC_X;
    return bit(sc_dt::sc_biguint<$addrWidth>(addr) >=
        std::uint64_t(${entryCount}ULL));
  }
  // An unknown select keeps the bits on which both choices agree.
  static word choose(bit select, const word& high, const word& low) {
    if(select==sc_dt::SC_LOGIC_1) return high;
    if(select==sc_dt::SC_LOGIC_0) return low;
    word result;
    for(int b=0;b<$dataWidth;++b) {
      bit value=high[b];
      bool known=value==sc_dt::SC_LOGIC_0 || value==sc_dt::SC_LOGIC_1;
      result[b]=known && value==bit(low[b]) ? value : bit(sc_dt::SC_LOGIC_X);
    }
    return result;
  }
  // The next value of a register with a synchronous reset to zero.
  static bit next(bit rst, bit value) {
    if(rst==sc_dt::SC_LOGIC_1) return sc_dt::SC_LOGIC_0;
    return rst==sc_dt::SC_LOGIC_0 ? value : bit(sc_dt::SC_LOGIC_X);
  }
  static word next(bit rst, const word& value) {
    if(rst==sc_dt::SC_LOGIC_1) return word(sc_dt::SC_LOGIC_0);
    return rst==sc_dt::SC_LOGIC_0 ? value : unknown();
  }''');

    // The data bits selected by each write port's mask.
    for (final (index, segment) in writeMaskSegmentWidths.indexed) {
      if (segment == null) {
        source.writeln('  word written_$index() const '
            '{ return word(sc_dt::SC_LOGIC_1); }');
      } else {
        final lanes = dataWidth ~/ segment;
        source.writeln('''
  word written_$index() const {
    auto mask=${vector('wr_mask_$index.read()', lanes)};
    word result;
    for(int lane=0;lane<$lanes;++lane)
      for(int b=0;b<$segment;++b) result[lane*$segment+b]=mask[lane];
    return result;
  }''');
      }
    }

    if (writers > 0) {
      source.writeln('  void drive_storage() {');
      for (final (index, segment) in writeMaskSegmentWidths.indexed) {
        source.writeln('''
    {
      word data=${vector('wr_data_$index.read()', dataWidth)};
      stored entry;
      for(int b=0;b<$dataWidth;++b) entry[b]=data[b];''');
        if (_tracksWritten) {
          source.writeln('      for(int b=0;b<$dataWidth;++b) '
              'entry[$dataWidth+b]=sc_dt::SC_LOGIC_1;');
        }
        source.writeln(
            '      s_wr_data_$index.write(${value('entry', _storedWidth)});');
        if (segment != null && _tracksWritten) {
          source.writeln('''
      word written=written_$index();
      stored mask;
      for(int b=0;b<$dataWidth;++b) {
        mask[b]=written[b]; mask[$dataWidth+b]=written[b];
      }
      s_wr_mask_$index.write(mask);''');
        } else if (segment != null) {
          source
              .writeln('      s_wr_mask_$index.write(wr_mask_$index.read());');
        }
        source.writeln('    }');
      }
      source.writeln('  }');
    }

    final hasPipelines = undefined || noChange || _hasUnusedAddresses;
    if (hasPipelines) {
      source.writeln('''
  void tick() {
    bit rst=reset.read();''');
      for (var index = 0; index < readPortCount; index++) {
        source.writeln('''
    {
      bit enable=rd_en_$index.read();
      address addr=${vector('rd_addr_$index.read()', addrWidth)};''');
        if (collides) {
          for (var writer = 0; writer < writers; writer++) {
            source.writeln('      bit hit_$writer=wr_en_$writer.read() & '
                'enable & equal('
                '${vector('wr_addr_$writer.read()', addrWidth)},addr);');
          }
        }
        String shift(String name, String first) {
          final stages =
              StringBuffer('      ${name}_${index}_0.write(next(rst,$first));');
          for (var stage = 1; stage < readLatency; stage++) {
            final previous = '${name}_${index}_${stage - 1}.read()';
            stages.write(
                '\n      ${name}_${index}_$stage.write(next(rst,$previous));');
          }
          return stages.toString();
        }

        if (undefined) {
          source.writeln('      word affected(sc_dt::SC_LOGIC_0);');
          for (var writer = 0; writer < writers; writer++) {
            final written = 'fill(hit_$writer) & written_$writer()';
            source.writeln('      affected=affected | ($written);');
          }
          source.writeln(shift('affected', 'affected'));
        }
        if (noChange) {
          final any = [
            for (var writer = 0; writer < writers; writer++) 'hit_$writer',
          ].join(' | ');
          source
            ..writeln(shift('collided', any))
            ..writeln(
                '      previous_$index.write(next(rst,held_$index.read()));');
        }
        if (_hasUnusedAddresses) {
          source.writeln(shift('outside', 'enable & outside(addr)'));
        }
        source.writeln('    }');
      }
      source.writeln('  }');
    }

    // The storage model floats its outputs before the first clock edge,
    // where the Dart model reads them as unknown.
    source.writeln('''
  void mark_clocked() { clocked.write(true); }
  void emit() {
    if(!clocked.read()) {''');
    for (var index = 0; index < readPortCount; index++) {
      source
        ..writeln('      rd_data_$index.write('
            '${value('unknown()', dataWidth)});')
        ..writeln('      rd_valid_$index.write(bit(sc_dt::SC_LOGIC_X));');
    }
    source.writeln('''
      return;
    }''');
    for (var index = 0; index < readPortCount; index++) {
      source.writeln('''
    {
      stored entry=${vector('s_rd_data_$index.read()', _storedWidth)};
      word data;
      for(int b=0;b<$dataWidth;++b) data[b]=entry[b];''');
      if (_tracksWritten) {
        source.writeln('''
      word written;
      for(int b=0;b<$dataWidth;++b) written[b]=entry[$dataWidth+b];
      data=(data & written) | (unknown() & ~written);''');
      }
      if (undefined) {
        source.writeln('''
      word affected=affected_${index}_$last.read();
      data=(data & ~affected) | (unknown() & affected);''');
      }
      if (noChange) {
        source.writeln('''
      data=choose(collided_${index}_$last.read(),previous_$index.read(),data);
      held_$index.write(data);''');
      }
      if (_hasUnusedAddresses) {
        source.writeln(
            '      data=choose(outside_${index}_$last.read(),unknown(),data);');
      }
      source.writeln('''
      rd_data_$index.write(${value('data', dataWidth)});
      rd_valid_$index.write(s_rd_valid_$index.read());
    }''');
    }
    source
      ..writeln('  }')
      ..writeln('  SC_CTOR($className) {')
      ..writeln('    storage.clk(clk); storage.reset(reset);');
    for (final (index, segment) in writeMaskSegmentWidths.indexed) {
      source
        ..writeln('    storage.wr_en_$index(wr_en_$index); '
            'storage.wr_addr_$index(wr_addr_$index);')
        ..writeln('    storage.wr_data_$index(s_wr_data_$index);');
      if (segment != null) {
        source.writeln('    storage.wr_mask_$index(s_wr_mask_$index);');
      }
    }
    for (var index = 0; index < readPortCount; index++) {
      source
        ..writeln('    storage.rd_en_$index(rd_en_$index); '
            'storage.rd_addr_$index(rd_addr_$index);')
        ..writeln('    storage.rd_data_$index(s_rd_data_$index); '
            'storage.rd_valid_$index(s_rd_valid_$index);');
    }
    if (writers > 0) {
      source.writeln('    SC_METHOD(drive_storage); sensitive${[
        for (final (index, segment) in writeMaskSegmentWidths.indexed) ...[
          ' << wr_data_$index',
          if (segment != null) ' << wr_mask_$index',
        ],
      ].join()};');
    }
    if (hasPipelines) {
      source.writeln(
          '    SC_METHOD(tick); sensitive << clk.pos(); dont_initialize();');
    }
    source
      ..writeln('    clocked.write(false);')
      ..writeln('    SC_METHOD(mark_clocked); sensitive << clk.pos(); '
          'dont_initialize();')
      ..writeln('    SC_METHOD(emit); sensitive << clocked${[
        for (var index = 0; index < readPortCount; index++) ...[
          ' << s_rd_data_$index << s_rd_valid_$index',
          if (undefined) ' << affected_${index}_$last',
          if (noChange) ' << collided_${index}_$last << previous_$index',
          if (_hasUnusedAddresses) ' << outside_${index}_$last',
        ],
      ].join()};')
      ..writeln('  }')
      ..writeln('};');
    return source.toString();
  }
}
