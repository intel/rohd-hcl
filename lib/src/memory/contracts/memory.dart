// Copyright (C) 2023-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory.dart
// Memory interfaces and modules.
//
// 2021 November 3
// Author: Max Korbel <max.korbel@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/exceptions.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A grouping for interface signals of [DataPortInterface]s.
enum DataPortGroup {
  /// For signals associated with controlling/requesting actions for memory.
  control,

  /// For data signals to/from memory.
  data
}

/// A [DataPortInterface] with independently enabled data segments.
///
/// Segments are bytes unless [segmentWidth] is specified.
class MaskedDataPortInterface<LogicType extends Logic>
    extends DataPortInterface<LogicType> {
  /// Number of data bits controlled by each mask bit.
  final int segmentWidth;

  /// Each high mask bit enables one [segmentWidth]-bit data segment.
  Logic get mask => port('mask');

  /// Constructs a [DataPortInterface] with mask.
  MaskedDataPortInterface(super.dataWidth, super.addrWidth,
      {this.segmentWidth = 8}) {
    _addMask();
  }

  /// Constructs a masked port preserving the payload schema of [data].
  MaskedDataPortInterface.typed(super.data, super.addrWidth,
      {this.segmentWidth = 8})
      : super.typed() {
    _addMask();
  }

  void _addMask() {
    if (segmentWidth < 1 || dataWidth % segmentWidth != 0) {
      throw RohdHclException('The segment width must divide the data width.');
    }
    setPorts([
      Logic.port('mask', dataWidth ~/ segmentWidth),
    ], [
      DataPortGroup.control
    ]);
  }

  @override
  MaskedDataPortInterface<LogicType> clone() =>
      MaskedDataPortInterface<LogicType>.typed(data, addrWidth,
          segmentWidth: segmentWidth);
}

/// An interface to a simple memory that only needs enable, address, and data.
///
/// Can be used for either read or write direction by grouping signals using
/// [DataPortGroup]. For a write port, drive [en], [addr], and [data]. For a
/// read port, drive [en] and [addr] and consume [data] from the memory.
///
/// In a structural design, connect the ports to existing signals with `<=`:
///
/// ```dart
/// final write = DataPortInterface<Logic>(32, 5);
/// final read = DataPortInterface<Logic>(32, 5);
/// RegisterFile<Logic>(clk, reset, [write], [read], numEntries: 20);
///
/// write.en <= writeEnable;
/// write.addr <= writeAddress;
/// write.data <= writeData;
/// read.en <= readEnable;
/// read.addr <= readAddress;
/// final readData = read.data;
/// ```
///
/// Here `clk`, `reset`, and the request signals are supplied by the
/// surrounding design. The address signals are 5 bits wide and the data
/// signals are 32 bits wide. `RegisterFile` writes on the clock edge and
/// reads combinationally when the read port is enabled.
///
/// In a testbench, drive values instead of connecting hardware signals:
///
/// ```dart
/// final clk = Logic()..put(0);
/// final reset = Logic()..put(0);
/// final write = DataPortInterface<Logic>(32, 5);
/// final read = DataPortInterface<Logic>(32, 5);
/// final memory =
///     RegisterFile<Logic>(clk, reset, [write], [read], numEntries: 20);
/// await memory.build();
///
/// write.en.put(1);
/// write.addr.put(3);
/// write.data.put(0xdeadbeef);
/// read.en.put(1);
/// read.addr.put(3);
/// await Simulator.tick();
/// clk.inject(1);
/// await Simulator.tick();
/// clk.inject(0);
/// await Simulator.tick();
/// assert(read.data.value == LogicValue.ofInt(0xdeadbeef, 32));
/// ```
///
/// Other memory implementations can have different read latency and reset
/// behavior. Use [DataPortInterface.typed] for a structured or otherwise
/// specialized payload, and [MaskedDataPortInterface] for byte-enabled writes.
class DataPortInterface<LogicType extends Logic>
    extends Interface<DataPortGroup> {
  /// The width of data in the memory.
  final int dataWidth;

  /// The width of addresses in the memory.
  final int addrWidth;

  /// The "enable" bit for this interface, enabling a request.
  Logic get en => port('en');

  /// The "address" bit for a request when [en] is high.
  Logic get addr => port('addr');

  /// The data sent or received with the associated request.
  LogicType get data => port('data') as LogicType;

  /// Constructs a new interface of specified [dataWidth] and [addrWidth] for
  /// interacting with a memory in either the read or write direction.
  DataPortInterface(this.dataWidth, this.addrWidth) {
    if (LogicType != Logic) {
      throw ArgumentError(
          'Use DataPortInterface.typed for a specialized payload type.');
    }
    setPorts([
      Logic.port('en'),
      Logic.port('addr', addrWidth),
    ], [
      DataPortGroup.control
    ]);

    setPorts([
      Logic.port('data', dataWidth),
    ], [
      DataPortGroup.data
    ]);
  }

  /// Constructs a memory port with a type-preserving clone of [data].
  ///
  /// [data] is a schema, not a driver. Drive the returned interface's [data]
  /// for writes, or consume it for reads.
  DataPortInterface.typed(LogicType data, this.addrWidth)
      : dataWidth = data.width {
    setPorts([Logic.port('en'), Logic.port('addr', addrWidth)],
        [DataPortGroup.control]);
    setPorts([cloneTypedPayload(data, name: 'data')], [DataPortGroup.data]);
  }

  /// Makes a copy of this [Interface] with matching configuration.
  @override
  DataPortInterface<LogicType> clone() =>
      DataPortInterface<LogicType>.typed(data, addrWidth);

  bool _suppressData = false;

  @override
  Map<String, Logic> getPorts([Iterable<DataPortGroup>? tags]) {
    final ports = super.getPorts(tags);
    return _suppressData
        ? (Map<String, Logic>.of(ports)..remove('data'))
        : ports;
  }

  @override
  void connectIO(Module module, Interface<dynamic> srcInterface,
      {Iterable<DataPortGroup>? inputTags,
      Iterable<DataPortGroup>? outputTags,
      Iterable<DataPortGroup>? inOutTags,
      String Function(String original)? uniquify}) {
    final inputs = inputTags?.toSet();
    final outputs = outputTags?.toSet();
    final inOuts = inOutTags?.toSet();
    final isInput = inputs?.contains(DataPortGroup.data) ?? false;
    final isOutput = outputs?.contains(DataPortGroup.data) ?? false;
    final isInOut = inOuts?.contains(DataPortGroup.data) ?? false;
    if (isInput || isOutput || isInOut) {
      final source = srcInterface.port('data');
      if (!rohdPayloadsCompatible([data, source])) {
        throw PortTypeException.forIntendedName(
            'data',
            'Memory payload layout does not match '
                '${payloadShapeIdentity(data)}.');
      }
      final dataName = uniquify?.call('data') ?? 'data';
      connectTypedPayloadPorts(module,
          name: dataName,
          local: data,
          source: source,
          input: isInput,
          output: isOutput,
          inOut: isInOut);
    }
    _suppressData = isInput || isOutput || isInOut;
    try {
      super.connectIO(module, srcInterface,
          inputTags: inputs,
          outputTags: outputs,
          inOutTags: inOuts,
          uniquify: uniquify);
    } finally {
      _suppressData = false;
    }
  }
}

/// A read port whose data is accompanied by an explicit response-valid bit.
///
/// A request is presented through [en] and [addr]. The implementation asserts
/// [valid] when [data] is a response to an enabled request. The request-to-
/// response latency is defined by the memory implementation rather than this
/// interface, allowing the same client to target registers, a behavioral SRAM
/// model, or a technology macro. Use [SynchronousReadDataPortInterface.typed]
/// to carry a structured or otherwise specialized payload.
/// {@category Memory}
class SynchronousReadDataPortInterface<LogicType extends Logic>
    extends DataPortInterface<LogicType> {
  /// Indicates that [data] is a valid read response.
  Logic get valid => port('valid');

  /// Constructs a synchronous read request/response port.
  SynchronousReadDataPortInterface(super.dataWidth, super.addrWidth) {
    _addValid();
  }

  /// Constructs a synchronous read port preserving the payload schema of
  /// [data].
  SynchronousReadDataPortInterface.typed(super.data, super.addrWidth)
      : super.typed() {
    _addValid();
  }

  void _addValid() {
    setPorts([
      Logic.port('valid'),
    ], [
      DataPortGroup.data
    ]);
  }

  /// Makes a copy of this interface with matching configuration.
  @override
  SynchronousReadDataPortInterface<LogicType> clone() =>
      SynchronousReadDataPortInterface<LogicType>.typed(data, addrWidth);
}

/// A generic memory with variable numbers of read and write ports.
abstract class Memory<LogicType extends Logic> extends Module {
  /// The number of write ports.
  final int numWrites;

  /// The number of read ports.
  final int numReads;

  /// The address width.
  final int addrWidth;

  /// The data width.
  final int dataWidth;

  /// The number of cycles before data is returned after a read.
  ///
  /// Must be non-negative.
  int get readLatency;

  /// Exported access to connected external write ports.
  List<DataPortInterface<LogicType>> get writes => _extWrites;

  /// Exported access to connected external read ports.
  List<DataPortInterface<LogicType>> get reads => _extReads;

  /// External write ports passed into the RF constructor.
  final List<DataPortInterface<LogicType>> _extWrites;

  /// External read ports passed into the RF constructor.
  final List<DataPortInterface<LogicType>> _extReads;

  /// Internal write ports.
  @protected
  final List<DataPortInterface<LogicType>> wrPorts = [];

  /// Internal read ports.
  @protected
  final List<DataPortInterface<LogicType>> rdPorts = [];

  /// Internal clock.
  @protected
  Logic get clk => input('clk');

  /// Internal reset.
  @protected
  Logic get reset => input('reset');

  /// Construct a new memory.
  ///
  /// Must provide at least one port (read or write).
  Memory(Logic clk, Logic reset, List<DataPortInterface<LogicType>> writePorts,
      List<DataPortInterface<LogicType>> readPorts,
      {super.name = 'memory',
      super.reserveName,
      super.reserveDefinitionName,
      String? definitionName})
      : _extWrites = writePorts,
        _extReads = readPorts,
        numWrites = writePorts.length,
        numReads = readPorts.length,
        dataWidth = (writePorts.isNotEmpty)
            ? writePorts[0].dataWidth
            : (readPorts.isNotEmpty)
                ? readPorts[0].dataWidth
                : 0, // at least one of these must exist
        addrWidth = (writePorts.isNotEmpty)
            ? writePorts[0].addrWidth
            : (readPorts.isNotEmpty)
                ? readPorts[0].addrWidth
                : 0, // at least one of these must exist
        super(
            definitionName: definitionName ??
                'Memory_WP${writePorts.length}_RP${readPorts.length}') {
    if (writePorts.isEmpty && readPorts.isEmpty) {
      throw RohdHclException(
          'Must specify at least one read port or one write port.');
    }
    if (readLatency < 0) {
      throw RohdHclException('Read latency must be non-negative.');
    }

    for (final port in [...writePorts, ...readPorts]) {
      if (port.addrWidth != addrWidth) {
        throw RohdHclException('All ports must have the same address width.');
      }
      if (port.dataWidth != dataWidth) {
        throw RohdHclException('All ports must have the same data width.');
      }
    }
    if (!rohdPayloadsCompatible(
        [...writePorts, ...readPorts].map((port) => port.data))) {
      throw RohdHclException('All memory ports must have matching payload '
          'layouts and value codecs.');
    }

    addInput('clk', clk);
    addInput('reset', reset);

    for (var i = 0; i < numReads; i++) {
      rdPorts.add(addInterfacePorts(readPorts[i],
          inputTags: {DataPortGroup.control},
          outputTags: {DataPortGroup.data},
          uniquify: (original) => 'rd_${original}_$i'));
    }
    for (var i = 0; i < numWrites; i++) {
      wrPorts.add(addInterfacePorts(writePorts[i],
          inputTags: {DataPortGroup.control, DataPortGroup.data},
          uniquify: (original) => 'wr_${original}_$i'));
    }
  }
}
