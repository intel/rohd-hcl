// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// inferred_synchronous_ram.dart
// Inferable RTL backing for a synchronous memory with supplied ports.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/memory/state/stored_value.dart';

/// Infers an RTL array from the requested depth, width and read/write ports.
///
/// The array has one clock, edge-committed writes, read-first collisions and
/// no reset on stored words. The requested read latency includes any extra
/// output stages. Simultaneous writes to one word are dropped and reported.
/// The target synthesis flow determines whether this geometry and port
/// combination uses hard RAM or is implemented as flops.
SynchronousMemoryFunctor inferredSynchronousRamFunctor(
        {void Function(String)? onViolation}) =>
    const SynchronousMemoryFunctor(
            identity: 'inferred_ram',
            capabilities: SynchronousMemoryCapabilities.immutable(
                supportsMaskedWrites: true,
                supportedReadUnderWrite: {
                  SynchronousRamReadUnderWrite.readFirst,
                },
                resetBehavior: SynchronousMemoryResetBehavior.none,
                implementationKind:
                    SynchronousMemoryImplementationKind.synthesizable),
            build: _buildInferredRam)
        .withDistinctWriteAddresses(onViolation: onViolation);

void _buildInferredRam({
  required Logic clk,
  required Logic reset,
  required List<DataPortInterface> writePorts,
  required List<SynchronousReadDataPortInterface> readPorts,
  required int entryCount,
  required int readLatency,
  required int writeLatency,
  required SynchronousRamReadUnderWrite readUnderWrite,
  required String name,
}) {
  _InferredRamCell(clk, reset, writePorts, readPorts,
      entryCount: entryCount, readLatency: readLatency, name: name);
}

class _InferredRamCell extends Module with SystemVerilog {
  final int _entryCount;
  final int _readLatency;
  final int _addrWidth;
  final int _dataWidth;
  final List<int?> _segments;
  final int _readCount;

  _InferredRamCell(Logic clk, Logic reset, List<DataPortInterface> writes,
      List<SynchronousReadDataPortInterface> reads,
      {required int entryCount, required int readLatency, required super.name})
      : _entryCount = entryCount,
        _readLatency = readLatency,
        _addrWidth = (writes.firstOrNull ?? reads.first).addrWidth,
        _dataWidth = (writes.firstOrNull ?? reads.first).dataWidth,
        _segments = [
          for (final write in writes)
            if (write is MaskedDataPortInterface) write.segmentWidth else null,
        ],
        _readCount = reads.length,
        super(
            definitionName: 'InferredSynchronousRam'
                '_W${writes.length}_R${reads.length}'
                '_D${entryCount}_L$readLatency') {
    if (!rohdPayloadsCompatible([
      for (final port in [...writes, ...reads]) port.data,
    ])) {
      throw ArgumentError('Inferred RAM ports must share a payload schema.');
    }
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    final modelWrites = [
      for (final (index, port) in writes.indexed)
        (port is MaskedDataPortInterface
            ? (MaskedDataPortInterface(_dataWidth, _addrWidth,
                segmentWidth: port.segmentWidth)
              ..mask.gets(addInput('wr_mask_$index', port.mask,
                  width: port.mask.width)))
            : DataPortInterface(_dataWidth, _addrWidth))
          ..en.gets(addInput('wr_en_$index', port.en))
          ..addr.gets(addInput('wr_addr_$index', port.addr, width: _addrWidth))
          ..data.gets(
              addInput('wr_data_$index', port.data.packed, width: _dataWidth)),
    ];
    final modelReads = [
      for (final (index, port) in reads.indexed)
        SynchronousReadDataPortInterface(_dataWidth, _addrWidth)
          ..en.gets(addInput('rd_en_$index', port.en))
          ..addr.gets(addInput('rd_addr_$index', port.addr, width: _addrWidth)),
    ];
    for (final (index, port) in reads.indexed) {
      port.data <= addOutput('rd_data_$index', width: _dataWidth);
      port.valid <= addOutput('rd_valid_$index');
    }
    _simulate(clk, reset, modelWrites, modelReads);
  }

  void _simulate(Logic clk, Logic reset, List<DataPortInterface> writes,
      List<DataPortInterface> reads) {
    final unknown = LogicValue.filled(_dataWidth, LogicValue.x);
    final storage = SparseMemoryStorage(
        addrWidth: _addrWidth,
        dataWidth: _dataWidth,
        onInvalidRead: (_, __) => unknown);
    final data =
        List.generate(reads.length, (_) => List.filled(_readLatency, unknown));
    final valid = List.generate(
        reads.length, (_) => List.filled(_readLatency, LogicValue.x));
    bool inRange(LogicValue address) =>
        address.isValid && address.toBigInt() < BigInt.from(_entryCount);
    clk.posedge.listen((_) {
      final rst = reset.previousValue!;
      for (final (index, read) in reads.indexed) {
        final en = read.en.previousValue!;
        final addr = read.addr.previousValue!;
        for (var stage = _readLatency - 1; stage > 0; stage--) {
          data[index][stage] = data[index][stage - 1];
          valid[index][stage] = valid[index][stage - 1];
        }
        data[index][0] = en == LogicValue.one && inRange(addr)
            ? storage.readData(addr)
            : unknown;
        valid[index][0] = en;
        if (rst != LogicValue.zero) {
          data[index].fillRange(0, _readLatency, unknown);
          valid[index].fillRange(0, _readLatency,
              rst == LogicValue.one ? LogicValue.zero : LogicValue.x);
        }
        output('rd_data_$index').put(data[index].last);
        output('rd_valid_$index').put(valid[index].last);
      }
      if (rst != LogicValue.zero) {
        if (rst != LogicValue.one) {
          storage.reset();
        }
        return;
      }
      for (final write in writes) {
        final en = write.en.previousValue!;
        final addr = write.addr.previousValue!;
        if (en == LogicValue.zero) {
          continue;
        }
        if (!addr.isValid) {
          storage.writeUncertainAddress(
              LogicValue.filled(_addrWidth, LogicValue.x),
              LogicValue.filled(_dataWidth, LogicValue.one));
        } else if (inRange(addr)) {
          final value = write.data.previousValue!;
          if (en != LogicValue.one) {
            storage.setData(addr, unknown);
          } else if (write is MaskedDataPortInterface) {
            final old = storage.readData(addr);
            final size = write.segmentWidth;
            final mask = write.mask.previousValue!;
            storage.setData(
                addr,
                [
                  for (var bit = 0; bit < mask.width; bit++)
                    selectLogicValue(
                        mask[bit],
                        value.getRange(bit * size, (bit + 1) * size),
                        old.getRange(bit * size, (bit + 1) * size)),
                ].rconcat());
          } else {
            storage.setData(addr, value);
          }
        }
      }
    });
  }

  @override
  String definitionVerilog(String definitionType) {
    String inRange(String address) =>
        BigInt.from(_entryCount) == BigInt.one << _addrWidth
            ? "1'b1"
            : "$address < $_addrWidth'd$_entryCount";
    final declarations = [
      for (final port in inputs.entries)
        'input logic [${port.value.width - 1}:0] ${port.key}',
      for (final port in outputs.entries)
        'output logic [${port.value.width - 1}:0] ${port.key}',
    ];
    final rtl = StringBuffer()
      ..writeln('module $definitionType (${declarations.join(',\n  ')});')
      ..writeln('  logic [${_dataWidth - 1}:0] words [0:${_entryCount - 1}];');
    final last = _readLatency - 1;
    for (var port = 0; port < _readCount; port++) {
      rtl
        ..writeln('  logic [${_dataWidth - 1}:0] data_$port [0:$last];')
        ..writeln('  logic [$last:0] valid_$port;')
        ..writeln('  assign rd_data_$port = data_$port[$last];')
        ..writeln('  assign rd_valid_$port = valid_$port[$last];');
    }
    rtl
      ..writeln('  always @(posedge clk) begin')
      ..writeln('`ifndef SYNTHESIS')
      ..writeln("    if (reset !== 1'b0 && reset !== 1'b1)")
      ..writeln('      for (integer row=0; row<$_entryCount; row=row+1)')
      ..writeln("        words[row] <= 'x;")
      ..writeln('`endif');
    for (final (port, segment) in _segments.indexed) {
      final addr = 'wr_addr_$port';
      rtl
        ..writeln('`ifndef SYNTHESIS')
        ..writeln("    if (!reset && wr_en_$port !== 1'b0 && "
            "(^$addr) === 1'bx) begin")
        ..writeln('      for (integer row=0; row<$_entryCount; row=row+1)')
        ..writeln("        words[row] <= 'x;")
        ..writeln('    end else')
        ..writeln('`endif')
        ..writeln('    if (!reset && (${inRange(addr)})) begin');
      if (segment == null) {
        rtl.writeln('      if (wr_en_$port) words[$addr] <= wr_data_$port;');
      } else {
        rtl
          ..writeln('      if (wr_en_$port) begin')
          ..writeln(
              '        for (integer lane=0; lane<${_dataWidth ~/ segment};'
              ' lane=lane+1)')
          ..writeln('          if (wr_mask_$port[lane])')
          ..writeln('            words[$addr][lane*$segment +: $segment] <= '
              'wr_data_$port[lane*$segment +: $segment];')
          ..writeln('`ifndef SYNTHESIS')
          ..writeln("          else if (wr_mask_$port[lane] !== 1'b0)")
          ..writeln('            words[$addr][lane*$segment +: $segment] <= '
              'wr_mask_$port[lane] ? wr_data_$port[lane*$segment +: $segment] '
              ': words[$addr][lane*$segment +: $segment];')
          ..writeln('`endif')
          ..writeln('      end');
      }
      rtl
        ..writeln('`ifndef SYNTHESIS')
        ..writeln("      else if (wr_en_$port !== 1'b0) words[$addr] <= 'x;")
        ..writeln('`endif')
        ..writeln('    end');
    }
    for (var port = 0; port < _readCount; port++) {
      final addr = 'rd_addr_$port';
      rtl
        ..writeln("    if (reset) valid_$port <= '0;")
        ..writeln('`ifndef SYNTHESIS')
        ..writeln("    else if (reset !== 1'b0) valid_$port <= 'x;")
        ..writeln('`endif')
        ..writeln('    else begin')
        ..writeln('      valid_$port[0] <= rd_en_$port;');
      for (var stage = 1; stage <= last; stage++) {
        rtl.writeln('      valid_$port[$stage] <= valid_$port[${stage - 1}];');
      }
      rtl
        ..writeln('    end')
        ..writeln('    data_$port[0] <= (!reset && rd_en_$port && '
            '(${inRange(addr)}))')
        ..writeln("        ? words[$addr] ^ {$_dataWidth{1'b0}} : 'x;");
      for (var stage = 1; stage <= last; stage++) {
        rtl.writeln('    data_$port[$stage] <= data_$port[${stage - 1}];');
      }
    }
    return (rtl..writeln('  end\nendmodule')).toString();
  }
}
