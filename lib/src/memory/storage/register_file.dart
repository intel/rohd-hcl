// Copyright (C) 2023-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// register_file.dart
// A register file.
//
// 2023 June 12
// Author: Max Korbel <max.korbel@intel.com>

import 'package:collection/collection.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/memory/state/stored_value.dart';

/// Behavior for a combinational read colliding with an enabled write.
enum RegisterFileReadUnderWrite {
  /// Return the currently stored value until the write edge.
  readFirst,

  /// Return the value that the highest-priority matching write will store.
  writeFirst,
}

/// Treatment of high impedance and ambiguous register-file controls.
enum RegisterFileFourStatePolicy {
  /// Normalize stored Z to X, read X at an unknown address, and, as in
  /// SystemVerilog, ignore writes with an unknown enable, address or mask.
  pessimistic,

  /// Preserve stored X/Z and merge ambiguous reads and writes bit by bit
  /// across every entry they could select.
  bitwise,
}

/// Resolution of simultaneous writes to the same register-file entry.
enum RegisterFileWriteConflictResolution {
  /// Later write ports override earlier write ports.
  lastPortWins,
}

/// Static capabilities of a combinational register-file implementation.
class RegisterFileCapabilities {
  /// Capabilities of the standard flop-backed implementation.
  static const flop = RegisterFileCapabilities(
    readLatency: 0,
    writeLatency: 0,
    supportedReadUnderWrite: {
      RegisterFileReadUnderWrite.readFirst,
      RegisterFileReadUnderWrite.writeFirst,
    },
    supportsMaskedWrites: true,
    writeConflictResolution: RegisterFileWriteConflictResolution.lastPortWins,
    stateTransactions: StateTransactionCapabilities.unsupported,
  );

  /// Number of cycles from a read request to visible data.
  final int readLatency;

  /// Number of cycles from a write sampling edge to committed data.
  final int writeLatency;

  /// Supported same-address read/write collision policies.
  final Set<RegisterFileReadUnderWrite> supportedReadUnderWrite;

  /// Whether byte-masked write ports are supported.
  final bool supportsMaskedWrites;

  /// Same-address multiwrite collision behavior.
  final RegisterFileWriteConflictResolution writeConflictResolution;

  /// Snapshot and restore behavior.
  final StateTransactionCapabilities stateTransactions;

  /// Creates a combinational register-file capability declaration.
  const RegisterFileCapabilities({
    required this.readLatency,
    required this.writeLatency,
    required this.supportedReadUnderWrite,
    required this.supportsMaskedWrites,
    required this.writeConflictResolution,
    required this.stateTransactions,
  });
}

DataPortInterface _firstRegisterFilePort(
  List<DataPortInterface> writePorts,
  List<DataPortInterface> readPorts,
) =>
    writePorts.isNotEmpty
        ? writePorts.first
        : readPorts.isNotEmpty
            ? readPorts.first
            : throw ArgumentError(
                'At least one read or write port is required.',
              );

/// Requested topology and behavior for one register-file instance.
class RegisterFileRequest {
  /// Number of addressable entries.
  final int entryCount;

  /// Width of each stored entry.
  final int dataWidth;

  /// Width of each entry address.
  final int addrWidth;

  /// Number of independent combinational read ports.
  final int readPortCount;

  /// Number of ordered write ports.
  final int writePortCount;

  /// Whether any write port uses byte masking.
  final bool usesMaskedWrites;

  /// Required same-address read/write behavior.
  final RegisterFileReadUnderWrite readUnderWrite;

  /// Required same-address multiwrite collision behavior.
  final RegisterFileWriteConflictResolution writeConflictResolution;

  /// Creates and validates a register-file request.
  RegisterFileRequest({
    required this.entryCount,
    required List<DataPortInterface> writePorts,
    required List<DataPortInterface> readPorts,
    required this.readUnderWrite,
    required this.writeConflictResolution,
  })  : dataWidth = _firstRegisterFilePort(writePorts, readPorts).dataWidth,
        addrWidth = _firstRegisterFilePort(writePorts, readPorts).addrWidth,
        readPortCount = readPorts.length,
        writePortCount = writePorts.length,
        usesMaskedWrites = writePorts.any(
          (port) => port is MaskedDataPortInterface,
        ) {
    if (entryCount < 1) {
      throw ArgumentError.value(entryCount, 'entryCount', 'Must be positive.');
    }
    if ([...writePorts, ...readPorts].any(
      (port) => port.dataWidth != dataWidth || port.addrWidth != addrWidth,
    )) {
      throw ArgumentError('All register-file ports must have matching widths.');
    }
    if (entryCount > (1 << addrWidth)) {
      throw ArgumentError('The address width cannot represent every entry.');
    }
  }
}

/// A register-file module paired with its validated request and capabilities.
class RegisterFileBinding {
  /// Stable implementation identity.
  final String identity;

  /// Requested topology and behavior.
  final RegisterFileRequest request;

  /// Capabilities promised by the implementation.
  final RegisterFileCapabilities capabilities;

  /// Constructed memory module.
  final Memory memory;

  /// Creates a validated register-file binding.
  const RegisterFileBinding({
    required this.identity,
    required this.request,
    required this.capabilities,
    required this.memory,
  });
}

/// Builds one register-file implementation.
typedef RegisterFileBuilder = Memory Function({
  required Logic clk,
  required Logic reset,
  required List<DataPortInterface> writePorts,
  required List<DataPortInterface> readPorts,
  required int entryCount,
  required RegisterFileReadUnderWrite readUnderWrite,
  required Object? resetValue,
  required String name,
});

/// Capability-checked constructor for combinational register-file storage.
class RegisterFileFunctor {
  /// Stable SystemVerilog-safe implementation identity.
  final String identity;

  /// Capabilities promised by this implementation.
  final RegisterFileCapabilities capabilities;

  final RegisterFileBuilder _build;

  /// Creates a register-file functor.
  const RegisterFileFunctor(this.identity, this.capabilities, this._build);

  /// Builds a register file satisfying the requested topology and behavior.
  RegisterFileBinding call({
    required Logic clk,
    required Logic reset,
    required List<DataPortInterface> writePorts,
    required List<DataPortInterface> readPorts,
    required int entryCount,
    required RegisterFileReadUnderWrite readUnderWrite,
    required String name,
    RegisterFileWriteConflictResolution writeConflictResolution =
        RegisterFileWriteConflictResolution.lastPortWins,
    Object? resetValue,
  }) {
    if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(identity)) {
      throw ArgumentError.value(
        identity,
        'identity',
        'Must be SystemVerilog-safe.',
      );
    }
    final request = RegisterFileRequest(
      entryCount: entryCount,
      writePorts: writePorts,
      readPorts: readPorts,
      readUnderWrite: readUnderWrite,
      writeConflictResolution: writeConflictResolution,
    );
    if (capabilities.readLatency != 0 || capabilities.writeLatency != 0) {
      throw ArgumentError(
        'Register-file implementations must have zero-cycle reads and '
        'edge-committed writes.',
      );
    }
    if (!capabilities.supportedReadUnderWrite.contains(readUnderWrite)) {
      throw UnsupportedError(
        '$identity does not support ${readUnderWrite.name}.',
      );
    }
    if (request.usesMaskedWrites && !capabilities.supportsMaskedWrites) {
      throw UnsupportedError('$identity does not support masked writes.');
    }
    if (capabilities.writeConflictResolution != writeConflictResolution) {
      throw UnsupportedError(
        '$identity does not support '
        '${writeConflictResolution.name} write collisions.',
      );
    }
    final memory = _build(
      clk: clk,
      reset: reset,
      writePorts: writePorts,
      readPorts: readPorts,
      entryCount: entryCount,
      readUnderWrite: readUnderWrite,
      resetValue: resetValue,
      name: name,
    );
    if (memory.readLatency != capabilities.readLatency ||
        memory.numReads != request.readPortCount ||
        memory.numWrites != request.writePortCount ||
        memory.dataWidth != request.dataWidth ||
        memory.addrWidth != request.addrWidth) {
      throw StateError(
        '$identity returned a module that violates its request '
        'or declared capabilities.',
      );
    }
    return RegisterFileBinding(
      identity: identity,
      request: request,
      capabilities: capabilities,
      memory: memory,
    );
  }
}

Memory _buildFlopRegisterFile({
  required Logic clk,
  required Logic reset,
  required List<DataPortInterface> writePorts,
  required List<DataPortInterface> readPorts,
  required int entryCount,
  required RegisterFileReadUnderWrite readUnderWrite,
  required Object? resetValue,
  required String name,
}) =>
    RegisterFile(
      clk,
      reset,
      writePorts,
      readPorts,
      entryCount: entryCount,
      readUnderWrite: readUnderWrite,
      resetValue: resetValue,
      name: name,
    );

/// Standard direct-flop register-file implementation.
const flopRegisterFileFunctor = RegisterFileFunctor(
  'flopDirect',
  RegisterFileCapabilities.flop,
  _buildFlopRegisterFile,
);

String _registerFileDefinitionName(
  int writePortCount,
  int readPortCount,
  int entryCount,
  RegisterFileReadUnderWrite readUnderWrite,
  RegisterFileFourStatePolicy fourStatePolicy,
) {
  final policySuffix = readUnderWrite == RegisterFileReadUnderWrite.readFirst
      ? ''
      : '_RUW${readUnderWrite.name}';
  final stateSuffix =
      fourStatePolicy == RegisterFileFourStatePolicy.bitwise ? '_Bitwise' : '';
  return 'RegisterFile_WP${writePortCount}_RP${readPortCount}_'
      'E$entryCount$policySuffix$stateSuffix';
}

int _resolveEntryCount(int? entryCount, int? numEntries) {
  if (entryCount != null && numEntries != null) {
    throw ArgumentError('Specify entryCount or its deprecated former name '
        'numEntries, not both.');
  }
  return entryCount ?? numEntries ?? 8;
}

/// A flop-based [Memory].
class RegisterFile<LogicType extends Logic> extends Memory<LogicType>
    with ResettableEntries {
  /// Accesses the read data for the provided [index].
  LogicType rdData(int index) => reads[index].data;

  /// The number of entries in the RF.
  final int entryCount;

  /// Former name of [entryCount].
  @Deprecated('Use entryCount instead.')
  int get numEntries => entryCount;

  /// Same-address combinational read/write collision behavior.
  final RegisterFileReadUnderWrite readUnderWrite;

  /// Storage and read behavior for four-state values.
  final RegisterFileFourStatePolicy fourStatePolicy;

  bool get _preserveBits =>
      fourStatePolicy == RegisterFileFourStatePolicy.bitwise;

  /// Entry-indexed reset values for the [_storageBank].
  late final List<Logic> _resetValues;

  /// Constructs a new RF.
  ///
  /// [MaskedDataPortInterface]s are supported on `writePorts`, but not on
  /// `readPorts`.
  ///
  /// The [resetValue] follows the semantics of [ResettableEntries].
  /// [entryCount] defaults to 8; `numEntries` is its deprecated former name.
  RegisterFile(
    super.clk,
    super.reset,
    super.writePorts,
    super.readPorts, {
    int? entryCount,
    @Deprecated('Use entryCount instead.') int? numEntries,
    super.name = 'rf',
    super.reserveName,
    super.reserveDefinitionName,
    String? definitionName,
    this.readUnderWrite = RegisterFileReadUnderWrite.readFirst,
    this.fourStatePolicy = RegisterFileFourStatePolicy.pessimistic,
    dynamic resetValue,
  })  : entryCount = _resolveEntryCount(entryCount, numEntries),
        super(
          definitionName: definitionName ??
              _registerFileDefinitionName(
                writePorts.length,
                readPorts.length,
                _resolveEntryCount(entryCount, numEntries),
                readUnderWrite,
                fourStatePolicy,
              ),
        ) {
    _resetValues = makeResetValues(
      resetValue,
      entryCount: this.entryCount,
      entryWidth: dataWidth,
    );
    _buildLogic();
  }

  int _indexForAddress(LogicValue addr) {
    final index = addr.toBigInt();
    if (index >= BigInt.from(entryCount)) {
      throw RangeError('Address $index is outside register-file geometry.');
    }
    return index.toInt();
  }

  /// A testbench hook to access data at a given address.
  ///
  /// Throws a [RangeError] when the address is outside the register file.
  LogicValue? getData(LogicValue addr) =>
      _storageBank.at([_indexForAddress(addr)]).value;

  /// A testbench hook to write data at a given address.
  ///
  /// Throws a [RangeError] when the address is outside the register file.
  void setData(LogicValue addr, LogicValue value) {
    _storageBank.at([_indexForAddress(addr)]).put(
        _preserveBits ? value : normalizeStoredValue(value));
  }

  /// Flop-based storage of all memory.
  late final TypedLogicArray<LogicType, LogicValue> _storageBank;

  Logic _storedBits(Logic data) =>
      _preserveBits ? data : normalizeStoredLogic(data);

  Logic _selectByte(Logic select, Logic data, Logic previous) {
    if (_preserveBits) {
      return mux(select, data, previous);
    }
    final result = Logic(width: data.width);
    Combinational([
      Case(
          select,
          [
            CaseItem(Const(0), [result < previous]),
            CaseItem(Const(1), [result < data]),
          ],
          exactMatch: true,
          defaultItem: [
            result < Const(LogicValue.filled(data.width, LogicValue.x)),
          ]),
    ]);
    return result;
  }

  /// Whether [wrPort]'s enable, address and mask are all known, as `1` or `0`
  /// rather than X, so that an unknown write can be ignored.
  Logic _writeIsKnown(DataPortInterface<LogicType> wrPort) =>
      _writeKnown.putIfAbsent(wrPort, () {
        final control = [
          wrPort.en,
          wrPort.addr,
          if (wrPort is MaskedDataPortInterface<LogicType>) wrPort.mask,
        ].concat();
        final known =
            Logic(name: '${name}_write_${wrPorts.indexOf(wrPort)}_known');
        Combinational([
          Case(
            control ^ control,
            [
              CaseItem(Const(0, width: control.width), [known < 1]),
            ],
            exactMatch: true,
            defaultItem: [known < 0],
          ),
        ]);
        return known;
      });

  final Map<DataPortInterface<LogicType>, Logic> _writeKnown = {};

  Logic _maskedWriteValue(
          DataPortInterface<LogicType> port, Logic value, Logic previous) =>
      port is MaskedDataPortInterface<LogicType>
          ? [
              for (var byte = 0; byte < port.mask.width; byte++)
                _selectByte(
                  port.mask[byte],
                  value.getRange(
                      byte * port.segmentWidth, (byte + 1) * port.segmentWidth),
                  previous.getRange(
                      byte * port.segmentWidth, (byte + 1) * port.segmentWidth),
                ),
            ].rconcat()
          : value;

  void _buildLogic() {
    // create local storage bank
    final prototype = (wrPorts.isNotEmpty ? wrPorts.first : rdPorts.first).data;
    _storageBank = TypedLogicArray<LogicType, LogicValue>(
        [entryCount], prototype.cloneTyped,
        name: 'storageBank');

    final unknown = Logic(width: dataWidth)
      ..gets(Const(LogicValue.filled(dataWidth, LogicValue.x)));
    final writeData = {
      for (final port in wrPorts) port: _storedBits(port.data)
    };
    Sequential(clk, [
      Case(
          reset,
          [
            CaseItem(Const(1), [
              ..._storageBank.arrayElements
                  .mapIndexed((i, e) => e < _storedBits(_resetValues[i])),
            ]),
            CaseItem(Const(0), [
              if (!_preserveBits)
                // As in SystemVerilog, a write whose enable, address or mask
                // is unknown does nothing, nor does one with no mask bits
                // set, so a known address selects its entry directly
                // instead of comparing every entry.
                for (final wrPort in wrPorts)
                  Case(
                    _writeIsKnown(wrPort) &
                        wrPort.en &
                        (wrPort is MaskedDataPortInterface<LogicType>
                            ? wrPort.mask.or()
                            : Const(1)),
                    [
                      CaseItem(Const(1), [
                        Case(
                          wrPort.addr,
                          [
                            for (var entry = 0;
                                entry < entryCount &&
                                    BigInt.from(entry) <
                                        BigInt.one << addrWidth;
                                entry++)
                              CaseItem(Const(entry, width: addrWidth), [
                                _storageBank.at([entry]) <
                                    _maskedWriteValue(
                                        wrPort,
                                        writeData[wrPort]!,
                                        _storageBank.at([entry]).packed),
                              ]),
                          ],
                          exactMatch: true,
                        ),
                      ]),
                    ],
                    exactMatch: true,
                  )
              else
                for (var entry = 0; entry < entryCount; entry++)
                  ...wrPorts.map((wrPort) {
                    final stored = _storageBank.at([entry]).packed;
                    return Case(
                      wrPort.en & storedIndexMatches(wrPort.addr, entry),
                      [
                        CaseItem(Const(0), []),
                        CaseItem(Const(1), [
                          _storageBank.at([entry]) <
                              _maskedWriteValue(
                                  wrPort, writeData[wrPort]!, stored),
                        ]),
                      ],
                      exactMatch: true,
                      defaultItem: [
                        _storageBank.at([entry]) <
                            _maskedWriteValue(wrPort, unknown, stored),
                      ],
                    );
                  }),
            ]),
          ],
          exactMatch: true,
          defaultItem: [
            ..._storageBank.arrayElements.map((entry) => entry < unknown),
          ]),
    ]);

    final readValues = <Logic>[];
    for (var readIndex = 0; readIndex < rdPorts.length; readIndex++) {
      final rdPort = rdPorts[readIndex];
      Logic storedValue;
      if (_preserveBits) {
        // Bitwise reads keep the bits on which the entries a partially
        // unknown address could select agree, so compare every entry.
        storedValue = Const(0, width: dataWidth);
        for (var entry = entryCount - 1; entry >= 0; entry--) {
          storedValue = mux(
            storedIndexMatches(rdPort.addr, entry),
            _storageBank.at([entry]).packed,
            storedValue,
          ).named('${name}_read_${readIndex}_stored_$entry');
        }
      } else {
        // Pessimistic reads at an unknown address are X, so the stored value
        // is only used at a known address and is selected directly.
        storedValue =
            Logic(name: '${name}_read_${readIndex}_stored', width: dataWidth);
        Combinational([
          Case(
            rdPort.addr,
            [
              for (var entry = 0;
                  entry < entryCount &&
                      BigInt.from(entry) < BigInt.one << addrWidth;
                  entry++)
                CaseItem(Const(entry, width: addrWidth), [
                  storedValue < _storageBank.at([entry]).packed
                ]),
            ],
            defaultItem: [storedValue < Const(0, width: dataWidth)],
          ),
        ]);
      }
      var readValue = storedValue;
      if (readUnderWrite == RegisterFileReadUnderWrite.writeFirst) {
        final readAddressInRange = entryCount == (1 << addrWidth)
            ? Const(1)
            : rdPort.addr.lt(Const(entryCount, width: addrWidth));
        for (var writeIndex = 0; writeIndex < wrPorts.length; writeIndex++) {
          final wrPort = wrPorts[writeIndex];
          final writeValue =
              _maskedWriteValue(wrPort, writeData[wrPort]!, storedValue);
          final writeMatches = (~reset &
                  wrPort.en &
                  (_preserveBits ? Const(1) : _writeIsKnown(wrPort)) &
                  storedAddressMatches(wrPort.addr, rdPort.addr) &
                  readAddressInRange)
              .named('${name}_read_${readIndex}_write_$writeIndex');
          readValue = mux(
            writeMatches,
            writeValue,
            readValue,
          ).named('${name}_read_${readIndex}_after_write_$writeIndex');
        }
      }
      if (_preserveBits) {
        readValues.add(mux(
          rdPort.en,
          readValue,
          Const(0, width: dataWidth),
        ).named('${name}_read_${readIndex}_value'));
      } else {
        final gated =
            Logic(name: '${name}_read_${readIndex}_value', width: dataWidth);
        Combinational([
          Case(
              rdPort.en,
              [
                CaseItem(Const(0), [gated < Const(0, width: dataWidth)]),
                CaseItem(Const(1), [
                  Case(
                      rdPort.addr ^ rdPort.addr,
                      [
                        CaseItem(Const(0, width: addrWidth),
                            [gated < normalizeStoredLogic(readValue)]),
                      ],
                      exactMatch: true,
                      defaultItem: [gated < unknown]),
                ]),
              ],
              exactMatch: true,
              defaultItem: [gated < unknown]),
        ]);
        readValues.add(gated);
      }
    }
    Combinational([
      for (var index = 0; index < rdPorts.length; index++)
        rdPorts[index].data < readValues[index],
    ]);
  }

  @override
  int get readLatency => 0;
}
