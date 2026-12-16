// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// fifo_execution_state.dart
// Shared software-backed FIFO execution state.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// A detached execution image for a compatible software-backed FIFO.
///
/// Images are in-memory objects, not a portable file or backend format.
class FifoExecutionImage {
  final List<Object> _configuration;
  final Logic _payloadShape;
  final MemoryModelImage _payload;
  final List<LogicValue> _registers;

  FifoExecutionImage._(List<Object> configuration, this._payloadShape,
      this._payload, Iterable<LogicValue> registers)
      : _configuration = List.unmodifiable(configuration),
        _registers = List.unmodifiable(registers);
}

/// Shared execution-state adapter for FIFO implementations.
///
/// This is internal to the FIFO implementations; callers use their snapshot
/// methods or transaction endpoints.
class FifoExecutionState {
  static final _capabilities = StateTransactionCapabilities(
    transport: StateTransactionTransport.software,
    supportsSnapshot: true,
    supportsRestore: true,
    snapshotQuiescence: StateTransactionQuiescence.required,
    restoreQuiescence: StateTransactionQuiescence.required,
    completionMode: StateTransactionCompletionMode.immediate,
    atomicRestore: false,
  );

  final List<Object> _configuration;
  final Logic _payloadShape;
  final MemoryModel? _payload;
  final List<Logic> _registers;
  final List<Logic> _clocks;

  /// Creates an adapter over the actual sequential drivers.
  FifoExecutionState({
    required List<Object> configuration,
    required Logic payloadShape,
    required MemoryModel? payload,
    required List<Logic> registers,
    required List<Logic> clocks,
  })  : _configuration = List.unmodifiable(configuration),
        _payloadShape = payloadShape,
        _payload = payload,
        _registers = List.unmodifiable(registers),
        _clocks = List.unmodifiable(clocks);

  /// The available execution-state transaction capabilities.
  StateTransactionCapabilities get capabilities => _payload == null
      ? StateTransactionCapabilities.unsupported
      : _capabilities;

  /// Transaction endpoint for the execution state.
  late final StateTransactionEndpoint<FifoExecutionImage> transactions =
      SoftwareStateTransactionAdapter(
          snapshot: snapshot,
          restore: restore,
          capabilities: () => capabilities);

  void _requireBoundary() {
    if (_payload == null) {
      throw UnsupportedError(
          'FIFO execution snapshots require the built-in model backing.');
    }
    if (Simulator.phase != SimulatorPhase.outOfTick) {
      throw StateError('FIFO execution snapshots require a tick boundary.');
    }
  }

  /// Captures payload and sequential registers.
  FifoExecutionImage snapshot() {
    _requireBoundary();
    return FifoExecutionImage._(_configuration, _payloadShape.clone(),
        _payload!.snapshot(), _registers.map((r) => r.value));
  }

  /// Validates and restores a compatible FIFO image.
  void restore(FifoExecutionImage image) {
    _requireBoundary();
    if (!const ListEquality<Object>()
            .equals(image._configuration, _configuration) ||
        !sameRohdPayloadShape(image._payloadShape, _payloadShape) ||
        image._registers.length != _registers.length ||
        _registers.indexed.any(
            (entry) => image._registers[entry.$1].width != entry.$2.width)) {
      throw ArgumentError('FIFO execution image configuration does not match.');
    }
    _payload!.restore(image._payload);
    for (final (index, register) in _registers.indexed) {
      register.put(image._registers[index]);
    }
  }

  String _portableIdentity() {
    if (_payloadShape.runtimeType != Logic) {
      throw UnsupportedError(
          'Portable FIFO images require a plain Logic payload.');
    }
    final model = _payload!;
    final registerFile = model.registerFile;
    if (registerFile == null || model.readLatency != 0) {
      throw UnsupportedError(
          'Portable FIFO images require register-file storage.');
    }
    final identity = jsonEncode([
      _configuration,
      registerFile.entryCount,
      registerFile.readUnderWrite.name,
      registerFile.resetValues.map(MemoryValueCodec.binary).toList(),
      model.description.dynamicResetValues,
      model.addrWidth,
      model.dataWidth,
      _registers.map((register) => register.width).toList(),
      _clocks.length,
    ]);
    return base64Url.encode(utf8.encode(identity));
  }

  /// Versioned configuration identity shared by portable backend adapters.
  String get portableIdentity {
    if (_payload == null) {
      throw UnsupportedError('Portable FIFO images require model backing.');
    }
    return _portableIdentity();
  }

  String _clockPhases() {
    if (_clocks.any((clock) => !clock.value.isValid)) {
      throw StateError('FIFO execution images require known clocks.');
    }
    return _clocks.map((clock) => MemoryValueCodec.binary(clock.value)).join();
  }

  /// Encodes complete FIFO state at a settled tick boundary.
  String portableExecutionImage() {
    _requireBoundary();
    final identity = _portableIdentity();
    final phases = _clockPhases();
    final image = snapshot();
    final storage = image._payload.storage;
    if (image._payload.pendingReadCount != 0 ||
        storage.uncertainWrites.isNotEmpty) {
      throw StateError('FIFO payload has unsupported pending state.');
    }
    final words = <BigInt, LogicValue>{
      if (storage.defaultEntryCount case final count?)
        for (var index = 0; index < count; index++)
          BigInt.from(index):
              storage.defaultValue ?? storage.defaultValues![index],
      ...storage.entries,
    };
    final addresses = words.keys.toList()..sort();
    final result = StringBuffer(
        'RHCL_FIFO_EXEC_V1 $identity $phases ${addresses.length}\n');
    for (final address in addresses) {
      result.writeln(
          '${address.toRadixString(2).padLeft(_payload!.addrWidth, '0')} '
          '${MemoryValueCodec.binary(words[address]!)}');
    }
    for (final register in image._registers) {
      result.writeln(MemoryValueCodec.binary(register));
    }
    return result.toString();
  }

  /// Validates and restores a compatible FIFO execution image.
  void restorePortableExecutionImage(String text) {
    _requireBoundary();
    final identity = _portableIdentity();
    final phases = _clockPhases();
    final tokens = text.trim().split(RegExp(r'\s+'));
    if (tokens.length < 4 ||
        tokens[0] != 'RHCL_FIFO_EXEC_V1' ||
        tokens[1] != identity ||
        tokens[2].length != _clocks.length ||
        !RegExp(r'^[01]+$').hasMatch(tokens[2]) ||
        !RegExp(r'^(0|[1-9][0-9]*)$').hasMatch(tokens[3])) {
      throw const FormatException('Invalid FIFO execution header.');
    }
    if (tokens[2] != phases) {
      throw StateError('FIFO execution image clock phases do not match.');
    }
    final count = int.tryParse(tokens[3]);
    final model = _payload!;
    if (count == null ||
        count > model.registerFile!.entryCount ||
        tokens.length != 4 + 2 * count + _registers.length) {
      throw const FormatException('Invalid FIFO execution image length.');
    }
    LogicValue parseBits(String bits, int width) {
      if (bits.length != width || !RegExp(r'^[01xXzZ]+$').hasMatch(bits)) {
        throw const FormatException('Invalid FIFO execution value.');
      }
      return LogicValue.ofString(bits.toLowerCase());
    }

    final entries = <BigInt, LogicValue>{};
    for (var index = 0; index < count; index++) {
      final addressBits = tokens[4 + index * 2];
      if (addressBits.length != model.addrWidth ||
          !RegExp(r'^[01]+$').hasMatch(addressBits)) {
        throw const FormatException('Invalid FIFO payload address.');
      }
      final address = BigInt.parse(addressBits, radix: 2);
      if (address >= BigInt.from(model.registerFile!.entryCount) ||
          entries.containsKey(address)) {
        throw const FormatException('Duplicate or out-of-range FIFO address.');
      }
      entries[address] = parseBits(tokens[5 + index * 2], model.dataWidth);
    }
    final registers = [
      for (final (index, register) in _registers.indexed)
        parseBits(tokens[4 + 2 * count + index], register.width)
    ];
    model.restoreRegisterFileStorage(MemoryStorageImage.wide(entries));
    for (final (index, register) in _registers.indexed) {
      register.put(registers[index]);
    }
  }
}
