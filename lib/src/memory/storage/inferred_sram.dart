// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// inferred_sram.dart
// Single-port synchronous inferred SRAM.
//
// 2026 November 7
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
// ROHD does not expose the sanitizer required for generated names publicly.
// ignore: implementation_imports
import 'package:rohd/src/utilities/sanitizer.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';
import 'package:rohd_hcl/src/memory/behavioral/memory_value_codec.dart';
import 'package:rohd_hcl/src/memory/behavioral/sparse_memory_verilog_storage.dart';
import 'package:rohd_hcl/src/memory/contracts/memory.dart';
import 'package:rohd_hcl/src/memory/contracts/memory_array.dart';
import 'package:rohd_hcl/src/memory/state/state_transactions.dart';
import 'package:rohd_hcl/src/memory/state/stored_value.dart';
import 'package:rohd_hcl/src/memory/storage/inferred_sram_systemc.dart';
import 'package:rohd_hcl/src/models/memory/memory_storage_state.dart';
import 'package:rohd_hcl/src/models/sparse_memory_storage.dart';

String _maskSuffix(DataPortInterface port) =>
    port is MaskedDataPortInterface ? '_M${port.segmentWidth}' : '';

String _sramDefinition<T extends Logic>(
    int entryCount, List<DataPortInterface<T>> writes) {
  if (writes.length != 1) {
    throw ArgumentError('An inferred SRAM requires exactly one write port.');
  }
  final port = writes.single;
  return 'InferredSram_E${entryCount}_A${port.addrWidth}_D${port.dataWidth}'
      '${_maskSuffix(port)}';
}

bool _hasUnpackedPayload(Logic signal) {
  if (signal is TypedLogicArray && signal.numUnpackedDimensions > 0) {
    return true;
  }
  return signal is LogicStructure && signal.elements.any(_hasUnpackedPayload);
}

String _sramVerilog(
        String definitionType, int addrWidth, int dataWidth, int entryCount,
        {int? maskSegmentWidth}) =>
    '''
module $definitionType (
  input logic clk, input logic reset,
  input logic wr_en_0, input logic [${addrWidth - 1}:0] wr_addr_0,
  input logic [${dataWidth - 1}:0] wr_data_0,
  ${maskSegmentWidth == null ? '' : 'input logic [${dataWidth ~/ maskSegmentWidth - 1}:0] wr_mask_0,'}
  input logic rd_en_0, input logic [${addrWidth - 1}:0] rd_addr_0,
  output logic [${dataWidth - 1}:0] rd_data_0
);
  logic [${dataWidth - 1}:0] memory [0:${entryCount - 1}];
  always @(posedge clk) begin
    if (reset)
      rd_data_0 <= '0;
    else if (wr_en_0) begin
      ${maskSegmentWidth == null ? "memory[wr_addr_0] <= wr_data_0 ^ {$dataWidth{1'b0}};" : '''
      for (integer lane=0; lane<${dataWidth ~/ maskSegmentWidth}; lane=lane+1)
        if (wr_mask_0[lane])
          memory[wr_addr_0][lane*$maskSegmentWidth +: $maskSegmentWidth] <=
              wr_data_0[lane*$maskSegmentWidth +: $maskSegmentWidth] ^ {$maskSegmentWidth{1'b0}};
      '''}
    end
    else if (rd_en_0)
      rd_data_0 <= memory[rd_addr_0];
  end
endmodule
''';

class _PackedSramCell extends Module with SystemVerilog {
  final int addrWidth;
  final int dataWidth;
  final int entryCount;
  final int? maskSegmentWidth;

  Logic get readData => output('rd_data_0');

  _PackedSramCell(
    Logic clk,
    Logic reset,
    DataPortInterface<Logic> write,
    DataPortInterface<Logic> read, {
    required this.entryCount,
  })  : addrWidth = write.addrWidth,
        dataWidth = write.dataWidth,
        maskSegmentWidth =
            write is MaskedDataPortInterface ? write.segmentWidth : null,
        super(
            name: 'sram_cell',
            definitionName: 'InferredSramCell_E${entryCount}_'
                'A${write.addrWidth}_'
                'D${write.dataWidth}${_maskSuffix(write)}') {
    addInput('clk', clk);
    addInput('reset', reset);
    addInput('wr_en_0', write.en);
    addInput('wr_addr_0', write.addr, width: addrWidth);
    addInput('wr_data_0', write.data.packed, width: dataWidth);
    if (write is MaskedDataPortInterface) {
      addInput('wr_mask_0', write.mask, width: write.mask.width);
    }
    addInput('rd_en_0', read.en);
    addInput('rd_addr_0', read.addr, width: addrWidth);
    addOutput('rd_data_0', width: dataWidth);
  }

  @override
  String definitionVerilog(String definitionType) =>
      _sramVerilog(definitionType, addrWidth, dataWidth, entryCount,
          maskSegmentWidth: maskSegmentWidth);
}

/// A detached SRAM execution image, including the registered read output.
class InferredSramImage {
  final int _entryCount;
  final int _addressWidth;
  final int _dataWidth;
  final List<Logic> _schemas;
  final MemoryStorageImage _storage;
  final LogicValue _output;
  final bool _resetSeen;

  InferredSramImage._(this._entryCount, this._addressWidth, this._dataWidth,
      List<Logic> schemas, this._storage, this._output, this._resetSeen)
      : _schemas = List.unmodifiable(schemas);
}

/// A synchronous, single-port SRAM described as an inferable Verilog array.
///
/// At most one read or write may be enabled per cycle. Reads take one edge
/// and hold their result when disabled. Reset clears the read output but not
/// the SRAM contents. Uninitialized and out-of-range reads return X; writes to
/// an unknown or out-of-range address do not modify storage.
/// A masked write updates each selected segment. X/Z mask bits do not select
/// their segments, matching the generated Verilog's conditional writes.
///
/// The array declaration is intended for synthesis-tool SRAM inference;
/// technology-specific macro mapping is determined by the synthesis flow.
class InferredSram<T extends Logic> extends Memory<T>
    with
        SystemVerilog
    implements
        ComponentModel,
        ComponentModelVerilog,
        ComponentModelProvider,
        // Preserve compatibility with released model providers.
        // ignore: deprecated_member_use_from_same_package
        BehavioralModelProvider,
        StateTransactionProvider<InferredSramImage>,
        StateTransactionCapabilityProvider {
  /// Number of words in the array.
  final int entryCount;

  /// Data bits per write-mask bit, or null for an unmasked write port.
  int? get maskSegmentWidth => wrPorts.single is MaskedDataPortInterface
      ? (wrPorts.single as MaskedDataPortInterface).segmentWidth
      : null;

  late final SparseMemoryStorage _storage;
  late final MemoryStorageState _raw;
  late final Logic _readValue;
  late final bool _usesPackedCell;
  bool _resetSeen = false;

  @override
  late final InferredSramDescription description = InferredSramDescription(
      addrWidth: addrWidth,
      dataWidth: dataWidth,
      entryCount: entryCount,
      maskSegmentWidth: maskSegmentWidth);

  @override
  ComponentModel get componentModel => this;

  @override
  @Deprecated('Use componentModel instead.')
  ComponentModel get behavioralModel => componentModel;

  @override
  String generateSystemC({
    required String className,
    SystemCModelOptions options = const SystemCModelOptions(),
  }) =>
      description.generateSystemC(className: className, options: options);

  @override
  String generateModelSystemVerilog({required String moduleName}) {
    if (!Sanitizer.isSanitary(moduleName)) {
      throw ArgumentError.value(
          moduleName, 'moduleName', 'Invalid identifier.');
    }
    return _behavioralVerilogDefinition(moduleName);
  }

  @override
  int get readLatency => 1;

  @override
  StateTransactionCapabilities get stateTransactionCapabilities =>
      StateTransactionCapabilities.software;

  @override
  late final StateTransactionEndpoint<InferredSramImage> stateTransactions =
      SoftwareStateTransactionAdapter(snapshot: snapshot, restore: restore);

  /// Creates an SRAM with one read port and one write port.
  InferredSram(super.clk, super.reset, super.writePorts, super.readPorts,
      {required this.entryCount, super.name = 'inferred_sram'})
      : super(definitionName: _sramDefinition(entryCount, writePorts)) {
    if (numWrites != 1 ||
        numReads != 1 ||
        entryCount < 1 ||
        BigInt.from(entryCount) > (BigInt.one << addrWidth) ||
        rdPorts.single is MaskedDataPortInterface<T>) {
      throw ArgumentError(
          'An inferred SRAM needs one write and one unmasked read '
          'port with valid geometry.');
    }
    _storage = SparseMemoryStorage(addrWidth: addrWidth, dataWidth: dataWidth);
    _raw = MemoryStorageState(_storage);
    _usesPackedCell = _hasUnpackedPayload(wrPorts.single.data) ||
        _hasUnpackedPayload(rdPorts.single.data);
    if (_usesPackedCell) {
      final cell = _PackedSramCell(clk, reset, wrPorts.single, rdPorts.single,
          entryCount: entryCount);
      _readValue = cell.readData;
      rdPorts.single.data <= _readValue;
    } else {
      _readValue = rdPorts.single.data;
    }
    putPackedLogicValue(_readValue, LogicValue.filled(dataWidth, LogicValue.x));
    clk.posedge.listen((_) {
      if (reset.previousValue == LogicValue.one) {
        _resetSeen = true;
        putPackedLogicValue(
            _readValue, LogicValue.filled(dataWidth, LogicValue.zero));
        return;
      }
      final write = wrPorts.single;
      if (write.en.previousValue == LogicValue.one) {
        final address = write.addr.previousValue!;
        if (address.isValid && address.toBigInt() < BigInt.from(entryCount)) {
          final data = normalizeStoredValue(write.data.previousValue!);
          if (write is MaskedDataPortInterface<T>) {
            final mask = write.mask.previousValue!;
            if ([for (var i = 0; i < mask.width; i++) mask[i]]
                .contains(LogicValue.one)) {
              final old = _storage.getData(address) ??
                  LogicValue.filled(dataWidth, LogicValue.x);
              _storage.setData(
                  address,
                  [
                    for (var lane = 0; lane < mask.width; lane++)
                      (mask[lane] == LogicValue.one ? data : old).getRange(
                          lane * write.segmentWidth,
                          (lane + 1) * write.segmentWidth)
                  ].rconcat());
            }
          } else {
            _storage.setData(address, data);
          }
        }
      } else {
        final read = rdPorts.single;
        if (read.en.previousValue == LogicValue.one) {
          final address = read.addr.previousValue!;
          final value =
              address.isValid && address.toBigInt() < BigInt.from(entryCount)
                  ? _storage.getData(address)
                  : null;
          putPackedLogicValue(
              _readValue, value ?? LogicValue.filled(dataWidth, LogicValue.x));
        }
      }
    });
  }

  void _checkAddress(int address) {
    if (address < 0 || address >= entryCount) {
      throw RangeError.range(address, 0, entryCount - 1, 'address');
    }
  }

  /// Inspects an entry without using the hardware port.
  LogicValue? peek(int address) {
    _checkAddress(address);
    return _raw.peek(address);
  }

  /// Inspects an entry using an arbitrary-width address.
  LogicValue? peekBigInt(BigInt address) {
    if (address.isNegative || address >= BigInt.from(entryCount)) {
      throw RangeError('Address $address is outside SRAM geometry.');
    }
    return _raw.peekBigInt(address);
  }

  /// Initializes an entry without using the hardware port.
  void poke(int address, LogicValue value) {
    _checkAddress(address);
    _raw.poke(address, value);
  }

  /// Initializes an entry using an arbitrary-width address.
  void pokeBigInt(BigInt address, LogicValue value) {
    if (address.isNegative || address >= BigInt.from(entryCount)) {
      throw RangeError('Address $address is outside SRAM geometry.');
    }
    _raw.pokeBigInt(address, value);
  }

  /// Captures the array contents and registered read result.
  InferredSramImage snapshot() => InferredSramImage._(
      entryCount,
      addrWidth,
      dataWidth,
      [
        cloneTypedPayload(wrPorts.single.data),
        cloneTypedPayload(rdPorts.single.data)
      ],
      _raw.snapshot(),
      rdPorts.single.data.value,
      _resetSeen);

  /// Atomically restores an array and read result with matching port schemas.
  void restore(InferredSramImage image) {
    if (image._entryCount != entryCount ||
        image._addressWidth != addrWidth ||
        image._dataWidth != dataWidth ||
        !samePayloadSchemas(
            image._schemas, [wrPorts.single.data, rdPorts.single.data]) ||
        image._output.width != dataWidth ||
        image._storage.uncertainWrites.isNotEmpty ||
        image._storage.entries.keys
            .any((address) => address >= BigInt.from(entryCount))) {
      throw ArgumentError.value(image, 'image', 'Incompatible SRAM state.');
    }
    _raw.load(image._storage, replace: true);
    _resetSeen = image._resetSeen;
    putPackedLogicValue(_readValue, image._output);
  }

  /// Encodes the settled four-state execution state for behavioral backends.
  ///
  /// External signals and scheduled events are not included.
  String portableSnapshot() {
    final image = snapshot();
    final addresses = image._storage.entries.keys.toList()..sort();
    final result = StringBuffer(
        'RHCL_SRAM_V1 $addrWidth $dataWidth $entryCount ${addresses.length}\n')
      ..writeln(MemoryValueCodec.binary(image._output));
    for (final address in addresses) {
      result.writeln('${address.toRadixString(2).padLeft(addrWidth, '0')} '
          '${MemoryValueCodec.binary(image._storage.entries[address]!)}');
    }
    return result.toString();
  }

  /// Validates and restores a portable execution image atomically.
  void restorePortableSnapshot(String text) {
    final tokens = text.trim().split(RegExp(r'\s+'));
    if (tokens.length < 6 ||
        tokens[0] != 'RHCL_SRAM_V1' ||
        tokens[1] != '$addrWidth' ||
        tokens[2] != '$dataWidth' ||
        tokens[3] != '$entryCount') {
      throw const FormatException('Invalid SRAM state header.');
    }
    final count = int.tryParse(tokens[4]);
    if (!RegExp(r'^(0|[1-9][0-9]*)$').hasMatch(tokens[4]) ||
        count == null ||
        count < 0 ||
        count > entryCount ||
        tokens.length != 6 + 2 * count) {
      throw const FormatException('Invalid SRAM state entry count.');
    }
    LogicValue value(String bits, {required bool allowZ}) {
      if (bits.length != dataWidth ||
          !(allowZ ? RegExp(r'^[01xXzZ]+$') : RegExp(r'^[01xX]+$'))
              .hasMatch(bits)) {
        throw const FormatException('Invalid SRAM state value.');
      }
      return LogicValue.ofString(bits.toLowerCase());
    }

    final output = value(tokens[5], allowZ: true);
    final entries = <BigInt, LogicValue>{};
    for (var index = 0; index < count; index++) {
      final bits = tokens[6 + 2 * index];
      if (bits.length != addrWidth || !RegExp(r'^[01]+$').hasMatch(bits)) {
        throw const FormatException('Invalid SRAM state address.');
      }
      final address = BigInt.parse(bits, radix: 2);
      if (address >= BigInt.from(entryCount) || entries.containsKey(address)) {
        throw const FormatException('Out-of-range or duplicate SRAM address.');
      }
      entries[address] = value(tokens[7 + 2 * index], allowZ: false);
    }
    restore(InferredSramImage._(
        entryCount,
        addrWidth,
        dataWidth,
        [
          cloneTypedPayload(wrPorts.single.data),
          cloneTypedPayload(rdPorts.single.data)
        ],
        MemoryStorageImage.wide(entries),
        output,
        _resetSeen));
  }

  /// Encodes storage, read output and reset history at a settled tick boundary.
  ///
  /// External signals and scheduled events are not included.
  String portableExecutionImage() {
    if (Simulator.phase != SimulatorPhase.outOfTick || !clk.value.isValid) {
      throw StateError('SRAM execution images require a settled known clock.');
    }
    return 'RHCL_SRAM_EXEC_V1 ${MemoryValueCodec.binary(clk.value)} '
        '${_resetSeen ? '1' : '0'}\n${portableSnapshot()}';
  }

  /// Restores an execution image when the external clock phase matches.
  void restorePortableExecutionImage(String text) {
    if (Simulator.phase != SimulatorPhase.outOfTick) {
      throw StateError('SRAM execution images require a tick boundary.');
    }
    final tokens = text.trim().split(RegExp(r'\s+'));
    if (tokens.length < 4 ||
        tokens[0] != 'RHCL_SRAM_EXEC_V1' ||
        (tokens[1] != '0' && tokens[1] != '1') ||
        (tokens[2] != '0' && tokens[2] != '1')) {
      throw const FormatException('Invalid SRAM execution header.');
    }
    if (!clk.value.isValid || MemoryValueCodec.binary(clk.value) != tokens[1]) {
      throw StateError('SRAM execution image clock does not match.');
    }
    restorePortableSnapshot(tokens.skip(3).join(' '));
    _resetSeen = tokens[2] == '1';
  }

  @override
  // Unpacked payloads need a structural bridge to the packed SRAM cell.
  DefinitionGenerationType get generatedDefinitionType => _usesPackedCell
      ? DefinitionGenerationType.standard
      : DefinitionGenerationType.custom;

  @override
  String definitionVerilog(String definitionType) =>
      _sramVerilog(definitionType, addrWidth, dataWidth, entryCount,
          maskSegmentWidth: maskSegmentWidth);
  String _behavioralVerilogDefinition(String definitionType) => '''
module $definitionType (
  input logic clk, input logic reset,
  input logic wr_en_0, input logic [${addrWidth - 1}:0] wr_addr_0,
  input logic [${dataWidth - 1}:0] wr_data_0,
  ${maskSegmentWidth == null ? '' : 'input logic [${dataWidth ~/ maskSegmentWidth! - 1}:0] wr_mask_0,'}
  input logic rd_en_0, input logic [${addrWidth - 1}:0] rd_addr_0,
  output logic [${dataWidth - 1}:0] rd_data_0
);
${sparseMemoryVerilogStorage(addrWidth: addrWidth, dataWidth: dataWidth)}
${sparseMemoryVerilogStorage(addrWidth: addrWidth, dataWidth: dataWidth, prefix: 'loaded_')}
$_behavioralStateTasks
  ${maskSegmentWidth == null ? '' : 'logic [${dataWidth - 1}:0] masked_word; logic masked_touched;'}
  always @(posedge clk) begin
    if (reset) begin
      rd_data_0 <= '0;
      reset_seen <= 1'b1;
    end else if (wr_en_0) begin
      if (!\$isunknown(wr_addr_0) &&
          wr_addr_0 <= $addrWidth'd${entryCount - 1}) begin
        ${maskSegmentWidth == null ? "store_word(wr_addr_0,wr_data_0 ^ {$dataWidth{1'b0}});" : '''
        masked_word=stored_word(wr_addr_0); masked_touched=0;
        for (integer lane=0; lane<${dataWidth ~/ maskSegmentWidth!}; lane=lane+1)
          if (wr_mask_0[lane]) begin
            masked_word[lane*$maskSegmentWidth +: $maskSegmentWidth]=
                wr_data_0[lane*$maskSegmentWidth +: $maskSegmentWidth] ^ {$maskSegmentWidth{1'b0}};
            masked_touched=1;
          end
        if (masked_touched) store_word(wr_addr_0,masked_word);
        '''}
      end
    end else if (rd_en_0) begin
      if (!\$isunknown(rd_addr_0) &&
          rd_addr_0 <= $addrWidth'd${entryCount - 1})
        rd_data_0 <= stored_word(rd_addr_0);
      else rd_data_0 <= 'x;
    end
  end
endmodule
''';

  String get _behavioralStateTasks => '''
  reg reset_seen = 1'b0;

  task automatic write_state(input integer fd);
    integer positions[];
    begin
      stored_snapshot_order(positions);
      \$fwrite(fd, "RHCL_SRAM_V1 $addrWidth $dataWidth $entryCount %0d\\n", stored_count);
      \$fwrite(fd, "%b\\n", rd_data_0);
      for (integer i=0;i<positions.size();i=i+1)
        \$fwrite(fd, "%b %b\\n",
            stored_address(positions[i]),stored_value(positions[i]));
    end
  endtask

  task automatic read_state(input integer fd);
    integer status, digit, j;
    longint unsigned count;
    string magic, aw, dw, depth, count_text, output_bits, address_bits, data_bits, extra;
    reg [${dataWidth - 1}:0] next_output, next_word;
    reg [${addrWidth - 1}:0] address_value;
    begin
      status = \$fscanf(fd, "%s %s %s %s %s", magic, aw, dw, depth, count_text);
      if (status != 5 || magic != "RHCL_SRAM_V1" ||
          aw != "$addrWidth" || dw != "$dataWidth" || depth != "$entryCount" ||
          count_text.len() == 0 || (count_text.len() > 1 && count_text[0] == "0"))
        \$fatal(1, "Invalid SRAM state header");
      count = 0;
      for (j = 0; j < count_text.len(); j = j + 1) begin
        if (count_text[j] < "0" || count_text[j] > "9")
          \$fatal(1, "Invalid SRAM state entry count");
        digit = count_text[j] - "0";
        if (count > ${entryCount ~/ 10} ||
            (count == ${entryCount ~/ 10} && digit > ${entryCount % 10}))
          \$fatal(1, "Invalid SRAM state entry count");
        count = count * 10 + digit;
      end
      status = \$fscanf(fd, "%s", output_bits);
      if (status != 1 || output_bits.len() != $dataWidth)
        \$fatal(1, "Invalid SRAM output");
      for (j = 0; j < $dataWidth; j = j + 1) begin
        case (output_bits[j])
          "0": next_output[$dataWidth-1-j] = 1'b0;
          "1": next_output[$dataWidth-1-j] = 1'b1;
          "x", "X": next_output[$dataWidth-1-j] = 1'bx;
          "z", "Z": next_output[$dataWidth-1-j] = 1'bz;
          default: \$fatal(1, "Invalid SRAM output bit");
        endcase
      end
      loaded_clear_words('x);
      for (longint unsigned i=0;i<count;i=i+1) begin
        status = \$fscanf(fd, "%s %s", address_bits, data_bits);
        if (status != 2 || address_bits.len() != $addrWidth ||
            data_bits.len() != $dataWidth)
          \$fatal(1, "Invalid SRAM entry");
        for (j = 0; j < $addrWidth; j = j + 1) begin
          case (address_bits[j])
            "0": address_value[$addrWidth-1-j] = 1'b0;
            "1": address_value[$addrWidth-1-j] = 1'b1;
            default: \$fatal(1, "Invalid SRAM address");
          endcase
        end
        if (address_value > $addrWidth'd${entryCount - 1})
          \$fatal(1, "SRAM address out of range");
        if (loaded_find_stored_word(address_value)>=0)
          \$fatal(1, "Duplicate SRAM address");
        for (j = 0; j < $dataWidth; j = j + 1) begin
          case (data_bits[j])
            "0": next_word[$dataWidth-1-j] = 1'b0;
            "1": next_word[$dataWidth-1-j] = 1'b1;
            "x", "X": next_word[$dataWidth-1-j] = 1'bx;
            default: \$fatal(1, "Invalid SRAM data bit");
          endcase
        end
        loaded_store_word(address_value,next_word);
      end
      status = \$fscanf(fd, "%s", extra);
      if (status > 0 || !\$feof(fd)) \$fatal(1, "Trailing SRAM state data");
      clear_words('x);
      for(integer i=0;i<loaded_stored_count;i=i+1)
        store_word(loaded_stored_address(i),loaded_stored_value(i));
      loaded_clear_words('x);
      rd_data_0 = next_output;
    end
  endtask

  task automatic save_state(input string path);
    integer fd, error_code;
    reg [1023:0] error_message;
    begin
      fd = \$fopen(path, "w");
      if (fd == 0) \$fatal(1, "Cannot open SRAM state for writing");
      write_state(fd);
      error_code = \$ferror(fd, error_message);
      \$fclose(fd);
      if (error_code != 0) \$fatal(1, "Cannot write SRAM state: %s", error_message);
    end
  endtask
  task automatic load_state(input string path);
    integer fd;
    begin
      fd = \$fopen(path, "r");
      if (fd == 0) \$fatal(1, "Cannot open SRAM state for reading");
      read_state(fd);
      \$fclose(fd);
    end
  endtask
  task automatic save_execution(input string path);
    integer fd, error_code;
    reg [1023:0] error_message;
    begin
      if (\$isunknown(clk)) \$fatal(1, "Execution image requires a known clock");
      fd = \$fopen(path, "w");
      if (fd == 0) \$fatal(1, "Cannot open SRAM execution file");
      \$fwrite(fd, "RHCL_SRAM_EXEC_V1 %b %b\\n", clk, reset_seen);
      write_state(fd);
      error_code = \$ferror(fd, error_message);
      \$fclose(fd);
      if (error_code != 0) \$fatal(1, "Cannot write SRAM execution: %s", error_message);
    end
  endtask
  task automatic load_execution(input string path);
    integer fd, status;
    string magic, phase, reset_history;
    begin
      fd = \$fopen(path, "r");
      if (fd == 0) \$fatal(1, "Cannot open SRAM execution file");
      status = \$fscanf(fd, "%s %s %s", magic, phase, reset_history);
      if (status != 3 || magic != "RHCL_SRAM_EXEC_V1" ||
          (phase != "0" && phase != "1") ||
          (reset_history != "0" && reset_history != "1"))
        \$fatal(1, "Invalid SRAM execution header");
      if (\$isunknown(clk) || (phase == "0" && clk !== 1'b0) ||
          (phase == "1" && clk !== 1'b1))
        \$fatal(1, "SRAM execution clock does not match");
      read_state(fd);
      \$fclose(fd);
      reset_seen = reset_history == "1";
    end
  endtask
''';
}

/// Creates a single-port, one-cycle inferred SRAM factory.
MemoryArrayFunctor<T> inferredSramArray<T extends Logic>() =>
    MemoryArrayFunctor<T>(
      identity: 'inferredSram1p',
      capabilities: const MemoryArrayCapabilities(
        readLatency: 1,
        readCollision: MemoryArrayReadCollision.unspecified,
        writeCollision: MemoryArrayWriteCollision.disallow,
        supportsMaskedWrites: true,
        implementation: MemoryArrayImplementation.synthesizable,
        maxReadPorts: 1,
        maxWritePorts: 1,
        maxConcurrentReads: 1,
        maxConcurrentWrites: 1,
        maxConcurrentAccesses: 1,
      ),
      build: ({
        required clk,
        required reset,
        required writePorts,
        required readPorts,
        required entryCount,
        required name,
      }) =>
          InferredSram<T>(clk, reset, writePorts, readPorts,
              entryCount: entryCount, name: name),
    );
