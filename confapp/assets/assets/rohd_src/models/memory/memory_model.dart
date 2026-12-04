// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_model.dart
// A model for `Memory`
//
// 2023 June 12
// Author: Max Korbel <max.korbel@intel.com>

import 'dart:async';

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/memory/state/stored_value.dart';

/// How a [MemoryModel] treats stored words when reset is asserted.
enum MemoryModelResetPolicy {
  /// Clear storage and apply any configured reset values.
  clear,

  /// Preserve stored words while resetting read and control state.
  retain,
}

int _requireEntryCount(int? entryCount, int? numEntries) {
  if ((entryCount == null) == (numEntries == null)) {
    throw ArgumentError('Specify exactly one of entryCount and numEntries.');
  }
  return entryCount ?? numEntries!;
}

int _resolveEntryCount(int? entryCount, int? numEntries) {
  if (entryCount != null && numEntries != null) {
    throw ArgumentError('Specify entryCount or its deprecated former name '
        'numEntries, not both.');
  }
  return entryCount ?? numEntries ?? 8;
}

/// Static configuration for a behavioral model of a [RegisterFile].
class RegisterFileModelConfiguration {
  /// Number of implemented entries.
  final int entryCount;

  /// Former name of [entryCount].
  @Deprecated('Use entryCount instead.')
  int get numEntries => entryCount;

  /// Reset values in entry order.
  final List<LogicValue> resetValues;

  /// Same-address combinational read/write collision behavior.
  final RegisterFileReadUnderWrite readUnderWrite;

  /// Storage and read behavior for four-state values.
  final RegisterFileFourStatePolicy fourStatePolicy;

  /// Power-on contents in entry order, present before the first reset, or
  /// null to leave entries unwritten until reset.
  ///
  /// With [MemoryModelResetPolicy.clear], reset loads [resetValues]. A
  /// read-only memory uses the same words for both so its contents never
  /// depend on reset.
  final List<LogicValue>? initialValues;

  /// Creates a configuration with one reset value per entry.
  ///
  /// `numEntries` is the deprecated former name of [entryCount].
  RegisterFileModelConfiguration({
    required Iterable<LogicValue> resetValues,
    int? entryCount,
    this.readUnderWrite = RegisterFileReadUnderWrite.readFirst,
    this.fourStatePolicy = RegisterFileFourStatePolicy.pessimistic,
    Iterable<LogicValue>? initialValues,
    @Deprecated('Use entryCount instead.') int? numEntries,
  })  : entryCount = _requireEntryCount(entryCount, numEntries),
        resetValues = List.unmodifiable(resetValues),
        initialValues =
            initialValues == null ? null : List.unmodifiable(initialValues) {
    if (this.entryCount < 1 || this.resetValues.length != this.entryCount) {
      throw ArgumentError('Register-file reset values must match its size.');
    }
    if (this.initialValues != null &&
        this.initialValues!.length != this.entryCount) {
      throw ArgumentError('Register-file initial values must match its size.');
    }
  }
}

class _PendingMemoryRead {
  final int port;
  final LogicValue value;
  int remaining;
  bool scheduled = false;

  _PendingMemoryRead(this.port, this.value, this.remaining);

  _PendingMemoryRead copy() => _PendingMemoryRead(port, value, remaining);
}

class _SynchronousWriteSample {
  final LogicValue enable;
  final LogicValue address;
  final LogicValue data;
  final LogicValue? mask;

  const _SynchronousWriteSample(
      this.enable, this.address, this.data, this.mask);
}

String _registerFileModelDefinitionName(
    RegisterFileReadUnderWrite readUnderWrite,
    int writeCount,
    int readCount,
    List<Logic?>? resetSignals,
    RegisterFileFourStatePolicy fourStatePolicy) {
  final suffix = resetSignals == null
      ? ''
      : '_D${resetSignals.map((signal) => signal == null ? 0 : 1).join()}';
  final stateSuffix =
      fourStatePolicy == RegisterFileFourStatePolicy.bitwise ? '_Bitwise' : '';
  return 'RegisterFileModel_${readUnderWrite.name}'
      '_W${writeCount}_R$readCount$suffix$stateSuffix';
}

bool _hasPortablePackedPayload(Logic value) {
  if (value is LogicEnum) {
    return true;
  }
  if (value is TypedLogicArray) {
    return value.arrayElements.every(_hasPortablePackedPayload);
  }
  if (value is LogicStructure) {
    return value.elements.every(_hasPortablePackedPayload);
  }
  return value.runtimeType == Logic || value is FixedPoint;
}

List<MemoryModelEnumConstraint> _enumConstraints(Logic value) {
  final leaves = value is LogicStructure ? value.leafElements : [value];
  var offset = 0;
  final result = <MemoryModelEnumConstraint>[];
  for (final leaf in leaves) {
    if (leaf is LogicEnum) {
      result.add(MemoryModelEnumConstraint(
        offset: offset,
        width: leaf.width,
        encodings: leaf.mapping.values.map((encoding) => encoding.toBigInt()),
      ));
    }
    offset += leaf.width;
  }
  return result;
}

/// Detached memory state including delayed reads and their output values.
class MemoryModelImage {
  /// Stored words and symbolic uncertain-address writes.
  final MemoryStorageImage storage;

  final int _addressWidth;
  final int _dataWidth;
  final int _readLatency;
  final int _writePortCount;
  final bool _asyncReset;
  final MemoryModelResetPolicy _resetPolicy;
  final MemoryStorageInvalidWritePolicy _invalidWritePolicy;
  final RegisterFileModelConfiguration? _registerFile;
  final List<String> _portShapes;
  final List<Logic> _portSchemas;
  final List<LogicValue> _readOutputs;
  final List<_PendingMemoryRead> _pending;
  final LogicValue? _synchronousDefault;
  final List<List<LogicValue>> _synchronousData;
  final List<List<LogicValue>> _synchronousValid;
  final List<List<bool>> _synchronousPending;

  /// Number of sampled reads that have not yet updated their outputs.
  int get pendingReadCount =>
      _pending.length +
      _synchronousPending.fold<int>(
          0,
          (total, pipeline) =>
              total +
              pipeline
                  .take(pipeline.length - 1)
                  .where((pending) => pending)
                  .length);

  MemoryModelImage._({
    required this.storage,
    required int addressWidth,
    required int dataWidth,
    required int readLatency,
    required int writePortCount,
    required bool asyncReset,
    required MemoryModelResetPolicy resetPolicy,
    required MemoryStorageInvalidWritePolicy invalidWritePolicy,
    required RegisterFileModelConfiguration? registerFile,
    required List<String> portShapes,
    required List<Logic> portSchemas,
    required List<LogicValue> readOutputs,
    required List<_PendingMemoryRead> pending,
    required LogicValue? synchronousDefault,
    required List<List<LogicValue>> synchronousData,
    required List<List<LogicValue>> synchronousValid,
    required List<List<bool>> synchronousPending,
  })  : _addressWidth = addressWidth,
        _dataWidth = dataWidth,
        _readLatency = readLatency,
        _writePortCount = writePortCount,
        _asyncReset = asyncReset,
        _resetPolicy = resetPolicy,
        _invalidWritePolicy = invalidWritePolicy,
        _registerFile = registerFile,
        _portShapes = List.unmodifiable(portShapes),
        _portSchemas = List.unmodifiable(portSchemas),
        _readOutputs = List.unmodifiable(readOutputs),
        _pending = List.unmodifiable(pending.map((read) => read.copy())),
        _synchronousDefault = synchronousDefault,
        _synchronousData = List.unmodifiable(
            synchronousData.map(List<LogicValue>.unmodifiable)),
        _synchronousValid = List.unmodifiable(
            synchronousValid.map(List<LogicValue>.unmodifiable)),
        _synchronousPending =
            List.unmodifiable(synchronousPending.map(List<bool>.unmodifiable));
}

/// A model of a [Memory] which uses a software-based [SparseMemoryStorage] to
/// store data.
///
/// This is useful to mimic a large memory.  This is *not* synthesizable, it is
/// only a model. Ports preserve payload type [T]; storage retains lossless
/// four-state bit patterns rather than converting through semantic values.
class MemoryModel<T extends Logic> extends Memory<T>
    with
        SystemVerilog
    implements
        ComponentModel,
        ComponentModelProvider,
        // Preserve compatibility with released model providers.
        // ignore: deprecated_member_use_from_same_package
        BehavioralModelProvider,
        ComponentModelVerilogProvider,
        StateTransactionProvider<MemoryModelImage>,
        StateTransactionCapabilityProvider {
  /// The memory storage underlying this model.
  late final MemoryStorage storage;

  /// If `true`, reset policy is applied asynchronously on a positive edge.
  final bool asyncReset;

  /// Policy for stored words when reset is asserted. Read and control state
  /// still resets with either policy.
  final MemoryModelResetPolicy resetPolicy;

  /// Effective invalid-write policy from the selected storage.
  late final MemoryStorageInvalidWritePolicy invalidWritePolicy;

  final bool _usesDefaultStorage;

  /// Register-file semantics, or null for the general sparse-memory model.
  final RegisterFileModelConfiguration? registerFile;

  late final List<Logic?> _registerFileResetSignals;

  @override
  final int readLatency;

  /// Whether synchronous read ports drive a latency-aligned valid response.
  final bool synchronousReadValidity;

  /// Whether clocked reads sample storage before writes on the same edge.
  final bool readBeforeWrites;

  /// Finite synchronous-memory entry count, or null for general memory
  /// semantics.
  final int? synchronousEntryCount;

  late LogicValue _synchronousDefault =
      LogicValue.filled(dataWidth, LogicValue.z);
  late final List<List<LogicValue>> _synchronousData = [
    for (final _ in rdPorts)
      List.filled(readLatency, LogicValue.filled(dataWidth, LogicValue.z))
  ];
  late final List<List<LogicValue>> _synchronousValid = [
    for (final _ in rdPorts) List.filled(readLatency, LogicValue.z)
  ];
  late final List<List<bool>> _synchronousPending = [
    for (final _ in rdPorts) List.filled(readLatency, false)
  ];
  late final List<LogicValue> _synchronousRequests = [
    for (final read in rdPorts) _synchronousRead(read.en.value, read.addr.value)
  ];

  final List<_PendingMemoryRead> _pendingReads = [];
  int _readGeneration = 0;

  @override
  late final MemoryModelDescription description = MemoryModelDescription(
      addrWidth: addrWidth,
      dataWidth: dataWidth,
      readLatency: readLatency,
      asyncReset: asyncReset,
      readBeforeWrites: readBeforeWrites,
      synchronousEntryCount: synchronousEntryCount,
      registerFile: registerFile,
      resetPolicy: resetPolicy,
      invalidWritePolicy: invalidWritePolicy,
      dynamicResetValues: [
        for (final signal in _registerFileResetSignals) signal != null
      ],
      writeMasked: [
        for (final port in wrPorts) port is MaskedDataPortInterface<T>
      ],
      readMasked: [
        for (final port in rdPorts) port is MaskedDataPortInterface<T>
      ],
      readValid: [
        for (final port in rdPorts)
          synchronousReadValidity && port is SynchronousReadDataPortInterface
      ],
      writeEnums: [for (final port in wrPorts) _enumConstraints(port.data)],
      readEnums: [for (final port in rdPorts) _enumConstraints(port.data)],
      missingReadValue: storage is PortableSparseMemoryStorage
          ? (storage as PortableSparseMemoryStorage).missingReadValue
          : null);

  @override
  ComponentModel get componentModel => this;

  @override
  @Deprecated('Use componentModel instead.')
  ComponentModel get behavioralModel => componentModel;

  @override
  ComponentModelVerilog? get componentModelVerilog =>
      registerFile != null || synchronousEntryCount != null
          ? MemoryModelVerilog(description)
          : null;

  /// Finite register-file and synchronous models generate their behavioral
  /// Verilog as the module definition, so enclosing designs simulate them.
  @override
  String? definitionVerilog(String definitionType) {
    final model = componentModelVerilog;
    return model == null ? null : modelVerilogDefinition(model, definitionType);
  }

  @override
  String generateSystemC({
    required String className,
    SystemCModelOptions options = const SystemCModelOptions(),
  }) {
    final compatibleStorage = storage.runtimeType == SparseMemoryStorage &&
        storage.hasDefaultPortableBehavior &&
        !(storage as SparseMemoryStorage).preserveHighImpedance;
    if (!_usesDefaultStorage &&
        !compatibleStorage &&
        storage is! PortableSparseMemoryStorage) {
      throw UnsupportedError('MemoryModel SystemC requires default storage; '
          'custom behavior requires a portable provider.');
    }
    if ([...wrPorts, ...rdPorts]
        .any((port) => !_hasPortablePackedPayload(port.data))) {
      throw UnsupportedError(
          'MemoryModel SystemC does not support custom signal semantics.');
    }
    if (!synchronousReadValidity &&
        rdPorts.any((port) => port is SynchronousReadDataPortInterface)) {
      throw UnsupportedError('MemoryModel SystemC does not yet support '
          'undriven synchronous read-valid ports.');
    }
    return description.generateSystemC(className: className, options: options);
  }

  @override
  StateTransactionCapabilities get stateTransactionCapabilities =>
      StateTransactionCapabilities.software;

  @override
  late final StateTransactionEndpoint<MemoryModelImage> stateTransactions =
      SoftwareStateTransactionAdapter(snapshot: snapshot, restore: restore);

  /// Creates a new [MemoryModel].
  ///
  /// If no [storage] is provided, a default storage will be created.
  MemoryModel(
    super.clk,
    super.reset,
    super.writePorts,
    super.readPorts, {
    this.readLatency = 1,
    this.asyncReset = true,
    this.synchronousReadValidity = false,
    this.readBeforeWrites = false,
    this.synchronousEntryCount,
    MemoryStorage? storage,
    this.resetPolicy = MemoryModelResetPolicy.clear,
    MemoryStorageInvalidWritePolicy? invalidWritePolicy,
    this.registerFile,
    List<Logic?>? registerFileResetSignals,
    super.name = 'memory_model',
    super.reserveName,
    super.reserveDefinitionName,
    String? definitionName,
  })  : _usesDefaultStorage = storage == null,
        super(
            definitionName: definitionName ??
                'MemoryModel_W${writePorts.length}_R${readPorts.length}'
                    '${readBeforeWrites ? '_readFirst' : ''}') {
    if (synchronousEntryCount != null &&
        (synchronousEntryCount! < 1 ||
            BigInt.from(synchronousEntryCount!) > (BigInt.one << addrWidth) ||
            readLatency < 1 ||
            asyncReset ||
            !synchronousReadValidity ||
            registerFile != null ||
            storage != null)) {
      throw ArgumentError('Invalid finite synchronous-memory configuration.');
    }
    if (readBeforeWrites && (readLatency == 0 || registerFile != null)) {
      throw ArgumentError('Read-before-write sampling requires a clocked '
          'general memory model.');
    }
    if (registerFile != null) {
      if (readLatency != 0 || asyncReset || storage != null) {
        throw ArgumentError(
            'Register-file modeling requires zero read latency, '
            'synchronous reset, and default storage.');
      }
      if (registerFile!.resetValues.any((value) => value.width != dataWidth)) {
        throw ArgumentError('Register-file reset value width does not match.');
      }
      if (registerFile!.initialValues
              ?.any((value) => value.width != dataWidth) ??
          false) {
        throw ArgumentError(
            'Register-file initial value width does not match.');
      }
      if (rdPorts.any((port) => port is MaskedDataPortInterface<T>)) {
        throw ArgumentError('RegisterFile does not support masked read ports.');
      }
    }
    if (registerFileResetSignals != null &&
        (registerFile == null ||
            registerFileResetSignals.length != registerFile!.entryCount ||
            registerFileResetSignals.any(
                (signal) => signal != null && signal.width != dataWidth))) {
      throw ArgumentError('Register-file reset signals must match its size '
          'and data width.');
    }
    _registerFileResetSignals = [
      for (var index = 0; index < (registerFile?.entryCount ?? 0); index++)
        if (registerFileResetSignals?[index] case final Logic signal)
          addTypedInput('resetValue_$index', signal)
        else
          null,
    ];
    this.storage = synchronousEntryCount != null
        ? SparseMemoryStorage(
            addrWidth: addrWidth,
            dataWidth: dataWidth,
            preserveHighImpedance: true,
            invalidWritePolicy: invalidWritePolicy ??
                MemoryStorageInvalidWritePolicy.setAffectedBitsToX,
            onInvalidRead: (_, __) => _synchronousDefault,
          )
        : storage ??
            SparseMemoryStorage(
              addrWidth: addrWidth,
              dataWidth: dataWidth,
              preserveHighImpedance: _preserveRegisterFileBits,
              invalidWritePolicy: invalidWritePolicy ??
                  MemoryStorageInvalidWritePolicy.setAffectedBitsToX,
            );
    this.invalidWritePolicy = this.storage.invalidWritePolicy;
    if (storage != null &&
        invalidWritePolicy != null &&
        storage.invalidWritePolicy != invalidWritePolicy) {
      throw ArgumentError(
          'MemoryModel and supplied storage invalid-write policies '
          'must match.');
    }
    final initialValues = registerFile?.initialValues;
    if (initialValues != null) {
      for (var index = 0; index < initialValues.length; index++) {
        if (BigInt.from(index) < BigInt.one << addrWidth) {
          this.storage.setData(LogicValue.ofInt(index, addrWidth),
              _registerFileStoredBits(initialValues[index]));
        }
      }
    }

    _buildLogic();
  }

  /// Models the finite, synchronously reset, combinational-read [RegisterFile].
  ///
  /// Reset values are static and given per entry. A null list resets to zero.
  /// [resetValueSignals] optionally overrides entries with sampled signals;
  /// null entries use the corresponding static reset value. [resetPolicy]
  /// defaults to clearing and reinitializing entries on reset.
  /// Reads default to [RegisterFileReadUnderWrite.readFirst].
  MemoryModel.registerFile(
    Logic clk,
    Logic reset,
    List<DataPortInterface<T>> writePorts,
    List<DataPortInterface<T>> readPorts, {
    int? entryCount,
    @Deprecated('Use entryCount instead.') int? numEntries,
    List<LogicValue>? resetValues,
    List<Logic?>? resetValueSignals,
    RegisterFileReadUnderWrite readUnderWrite =
        RegisterFileReadUnderWrite.readFirst,
    RegisterFileFourStatePolicy fourStatePolicy =
        RegisterFileFourStatePolicy.pessimistic,
    List<LogicValue>? initialValues,
    MemoryModelResetPolicy resetPolicy = MemoryModelResetPolicy.clear,
    MemoryStorageInvalidWritePolicy? invalidWritePolicy,
    String name = 'memory_model',
    bool reserveName = false,
    bool reserveDefinitionName = false,
    String? definitionName,
  }) : this(
          clk,
          reset,
          writePorts,
          readPorts,
          readLatency: 0,
          asyncReset: false,
          resetPolicy: resetPolicy,
          invalidWritePolicy: invalidWritePolicy,
          registerFile: RegisterFileModelConfiguration(
            entryCount: _resolveEntryCount(entryCount, numEntries),
            readUnderWrite: readUnderWrite,
            fourStatePolicy: fourStatePolicy,
            initialValues: initialValues,
            resetValues: resetValues ??
                List.filled(
                    _resolveEntryCount(entryCount, numEntries),
                    LogicValue.filled(
                        writePorts.isNotEmpty
                            ? writePorts.first.dataWidth
                            : readPorts.isNotEmpty
                                ? readPorts.first.dataWidth
                                : 1,
                        LogicValue.zero)),
          ),
          registerFileResetSignals: resetValueSignals,
          name: name,
          reserveName: reserveName,
          reserveDefinitionName: reserveDefinitionName,
          definitionName: definitionName ??
              _registerFileModelDefinitionName(
                  readUnderWrite,
                  writePorts.length,
                  readPorts.length,
                  resetValueSignals,
                  fourStatePolicy),
        );

  bool get _preserveRegisterFileBits =>
      registerFile?.fourStatePolicy == RegisterFileFourStatePolicy.bitwise;

  LogicValue _registerFileStoredBits(LogicValue value) =>
      _preserveRegisterFileBits ? value : normalizeStoredValue(value);

  LogicValue get _unwrittenRegisterFileWord => LogicValue.filled(
      dataWidth, _preserveRegisterFileBits ? LogicValue.z : LogicValue.x);

  LogicValue _selectRegisterFileByte(
          LogicValue mask, LogicValue data, LogicValue old) =>
      !_preserveRegisterFileBits && !mask.isValid
          ? LogicValue.filled(8, LogicValue.x)
          : selectLogicValue(mask, data, old);

  void _buildRegisterFileLogic() {
    final config = registerFile!;
    var pendingClock = false;
    LogicValue? clockBefore;
    clk.glitch.listen((event) {
      clockBefore ??= event.previousValue;
      if (pendingClock) {
        return;
      }
      pendingClock = true;
      final derivedClock = Simulator.phase == SimulatorPhase.clkStable;
      // Commit with sequential state, rather than after post-tick observers.
      void update() {
        final before = clockBefore!;
        clockBefore = null;
        pendingClock = false;
        if (!LogicValue.isPosedge(before, clk.value, ignoreInvalid: true)) {
          return;
        }
        LogicValue sample(Logic signal) =>
            derivedClock ? signal.value : signal.previousValue!;
        if (sample(reset) == LogicValue.one) {
          if (resetPolicy == MemoryModelResetPolicy.clear) {
            storage.reset();
            for (var index = 0; index < config.entryCount; index++) {
              if (BigInt.from(index) < BigInt.one << addrWidth) {
                final dynamicReset = _registerFileResetSignals[index];
                storage.setData(
                    LogicValue.ofInt(index, addrWidth),
                    _registerFileStoredBits(dynamicReset == null
                        ? config.resetValues[index]
                        : sample(dynamicReset)));
              }
            }
          }
        } else if (sample(reset) != LogicValue.zero) {
          for (var index = 0; index < config.entryCount; index++) {
            if (BigInt.from(index) < BigInt.one << addrWidth) {
              storage.setData(LogicValue.ofInt(index, addrWidth),
                  LogicValue.filled(dataWidth, LogicValue.x));
            }
          }
        } else if (invalidWritePolicy !=
            MemoryStorageInvalidWritePolicy.setAffectedBitsToX) {
          final oldValues = [
            for (var index = 0; index < config.entryCount; index++)
              storage.getData(LogicValue.ofInt(index, addrWidth)) ??
                  _unwrittenRegisterFileWord,
          ];
          for (final port in wrPorts) {
            final enable = sample(port.en);
            if (enable == LogicValue.zero) {
              continue;
            }
            final pattern = sample(port.addr);
            final mask =
                port is MaskedDataPortInterface<T> ? sample(port.mask) : null;
            if (mask != null && mask.isZero) {
              continue;
            }
            if (!enable.isValid ||
                !pattern.isValid ||
                (mask != null && !mask.isValid)) {
              storage.invalidWrite();
              if (invalidWritePolicy ==
                  MemoryStorageInvalidWritePolicy.clearAll) {
                oldValues.fillRange(0, oldValues.length,
                    LogicValue.filled(dataWidth, LogicValue.x));
              }
              continue;
            }
            if (pattern.toBigInt() >= BigInt.from(config.entryCount)) {
              continue;
            }
            final index = pattern.toBigInt().toInt();
            final address = LogicValue.ofInt(index, addrWidth);
            final data = _registerFileStoredBits(sample(port.data));
            final result = [
              if (mask == null)
                data
              else
                for (var byte = 0; byte < mask.width; byte++)
                  if (mask[byte] == LogicValue.one)
                    data.getRange(byte * 8, (byte + 1) * 8)
                  else
                    oldValues[index].getRange(byte * 8, (byte + 1) * 8)
            ].rconcat();
            storage.setData(address, result);
          }
        } else if (wrPorts.every((port) {
          final enable = sample(port.en);
          return enable == LogicValue.zero ||
              (enable == LogicValue.one && sample(port.addr).isValid);
        })) {
          // Colliding masked ports all use the pre-edge word.
          Map<LogicValue, LogicValue>? oldValues;
          for (final port in wrPorts) {
            if (sample(port.en) == LogicValue.zero) {
              continue;
            }
            final address = sample(port.addr);
            if (address.toBigInt() >= BigInt.from(config.entryCount)) {
              continue;
            }
            final mask =
                port is MaskedDataPortInterface<T> ? sample(port.mask) : null;
            final old = wrPorts.length > 1 || mask != null
                ? (oldValues ??= {}).putIfAbsent(
                    address,
                    () =>
                        storage.getData(address) ?? _unwrittenRegisterFileWord)
                : null;
            final data = _registerFileStoredBits(sample(port.data));
            final result = mask == null
                ? data
                : [
                    for (var byte = 0; byte < mask.width; byte++)
                      _selectRegisterFileByte(
                        mask[byte],
                        data.getRange(byte * 8, (byte + 1) * 8),
                        old!.getRange(byte * 8, (byte + 1) * 8),
                      )
                  ].rconcat();
            storage.setData(address, result);
          }
        } else {
          for (var index = 0; index < config.entryCount; index++) {
            if (BigInt.from(index) >= BigInt.one << addrWidth) {
              continue;
            }
            final address = LogicValue.ofInt(index, addrWidth);
            final old = storage.getData(address) ?? _unwrittenRegisterFileWord;
            for (final port in wrPorts) {
              final pattern = sample(port.addr);
              final selection =
                  sample(port.en) & storedValuesEqual(pattern, address);
              if (selection == LogicValue.zero) {
                continue;
              }
              final input = selection == LogicValue.one
                  ? _registerFileStoredBits(sample(port.data))
                  : LogicValue.filled(dataWidth, LogicValue.x);
              final mask =
                  port is MaskedDataPortInterface<T> ? sample(port.mask) : null;
              final result = mask == null
                  ? input
                  : [
                      for (var byte = 0; byte < mask.width; byte++)
                        _selectRegisterFileByte(
                          mask[byte],
                          input.getRange(byte * 8, (byte + 1) * 8),
                          old.getRange(byte * 8, (byte + 1) * 8),
                        )
                    ].rconcat();
              storage.setData(address, result);
            }
          }
        }
        rdPorts.forEach(_updateRegisterFileRead);
      }

      if (Simulator.phase == SimulatorPhase.clkStable) {
        Simulator.registerClkStableAction(update);
      } else {
        unawaited(Simulator.clkStable.first.then((_) => update(),
            onError: (Object error, StackTrace stackTrace) {
          if (error is StateError) {
            pendingClock = false;
            clockBefore = null;
            return;
          }
          Error.throwWithStackTrace(error, stackTrace);
        }));
      }
    });
    for (final port in rdPorts) {
      port.en.glitch.listen((_) => _updateRegisterFileRead(port));
      port.addr.glitch.listen((_) => _updateRegisterFileRead(port));
    }
    if (config.readUnderWrite == RegisterFileReadUnderWrite.writeFirst) {
      void updateReads() => rdPorts.forEach(_updateRegisterFileRead);
      reset.glitch.listen((_) => updateReads());
      for (final port in wrPorts) {
        port.en.glitch.listen((_) => updateReads());
        port.addr.glitch.listen((_) => updateReads());
        port.data.glitch.listen((_) => updateReads());
        if (port is MaskedDataPortInterface<T>) {
          port.mask.glitch.listen((_) => updateReads());
        }
      }
    }
    Simulator.injectAction(() => rdPorts.forEach(_updateRegisterFileRead));
  }

  void _updateRegisterFileRead(DataPortInterface<T> port) {
    final enable = port.en.value;
    final address = port.addr.value;
    if (!_preserveRegisterFileBits &&
        (enable != LogicValue.one || !address.isValid)) {
      _putReadData(
          port,
          LogicValue.filled(dataWidth,
              enable == LogicValue.zero ? LogicValue.zero : LogicValue.x));
      return;
    }
    var stored = LogicValue.filled(dataWidth, LogicValue.zero);
    if (address.isValid) {
      if (address.toBigInt() < BigInt.from(registerFile!.entryCount)) {
        stored = storage.getData(address) ?? _unwrittenRegisterFileWord;
      }
    } else {
      for (var index = registerFile!.entryCount - 1; index >= 0; index--) {
        if (BigInt.from(index) >= BigInt.one << addrWidth) {
          continue;
        }
        final indexValue = LogicValue.ofInt(index, addrWidth);
        stored = selectLogicValue(storedValueIndexMatches(address, index),
            storage.getData(indexValue) ?? _unwrittenRegisterFileWord, stored);
      }
    }
    var result = stored;
    if (registerFile!.readUnderWrite == RegisterFileReadUnderWrite.writeFirst) {
      final inRange =
          BigInt.from(registerFile!.entryCount) >= (BigInt.one << addrWidth)
              ? LogicValue.one
              : address < LogicValue.ofInt(registerFile!.entryCount, addrWidth);
      for (final write in wrPorts) {
        final writeEnable = write.en.value;
        final writeAddress = write.addr.value;
        final mask =
            write is MaskedDataPortInterface<T> ? write.mask.value : null;
        if (invalidWritePolicy !=
                MemoryStorageInvalidWritePolicy.setAffectedBitsToX &&
            writeEnable != LogicValue.zero &&
            mask?.isZero != true &&
            (!writeEnable.isValid ||
                !writeAddress.isValid ||
                (mask != null && !mask.isValid))) {
          continue;
        }
        final writeData = _registerFileStoredBits(_rawValue(write.data));
        final value = mask != null
            ? [
                for (var byte = 0; byte < mask.width; byte++)
                  _selectRegisterFileByte(
                    mask[byte],
                    writeData.getRange(byte * 8, (byte + 1) * 8),
                    stored.getRange(byte * 8, (byte + 1) * 8),
                  ),
              ].rconcat()
            : writeData;
        result = selectLogicValue(
          ~reset.value &
              writeEnable &
              storedValuesEqual(writeAddress, address) &
              inRange,
          value,
          result,
        );
      }
    }
    _putReadData(
        port,
        selectLogicValue(
            enable, result, LogicValue.filled(dataWidth, LogicValue.zero)));
  }

  void _buildLogic() {
    if (synchronousEntryCount != null) {
      _buildSynchronousLogic();
      return;
    }
    if (registerFile != null) {
      _buildRegisterFileLogic();
      return;
    }
    if (asyncReset) {
      reset.posedge.listen((event) {
        if (resetPolicy == MemoryModelResetPolicy.clear) {
          storage.reset();
        }
      });
    }

    if (synchronousReadValidity) {
      for (final read
          in rdPorts.whereType<SynchronousReadDataPortInterface>()) {
        var delayedValid = read.en;
        for (var stage = 0; stage < readLatency; stage++) {
          delayedValid = flop(clk, delayedValid, reset: reset);
        }
        read.valid <= delayedValid;
      }
    }

    // on posedge of clock, sample write ports and save to memory
    clk.posedge.listen((event) {
      for (final pending in List<_PendingMemoryRead>.of(_pendingReads)) {
        if (pending.remaining > 0) {
          pending.remaining--;
          if (pending.remaining == 0) {
            _scheduleRead(pending);
          }
        }
      }
      if (reset.previousValue == LogicValue.one) {
        if (resetPolicy == MemoryModelResetPolicy.clear) {
          storage.reset();
        }
        return;
      }
      if (readBeforeWrites) {
        _sampleClockedReads();
      }
      for (final wrPort in wrPorts) {
        final enable = wrPort.en.previousValue!;
        if (enable == LogicValue.zero) {
          continue;
        }

        final address = wrPort.addr.previousValue!;
        final data = wrPort.data.previousValue!;
        final mask = wrPort is MaskedDataPortInterface<T>
            ? wrPort.mask.previousValue!
            : null;
        if (mask != null && mask.isZero) {
          continue;
        }
        if (!address.isValid) {
          final affectedBits = mask == null
              ? LogicValue.filled(dataWidth, LogicValue.one)
              : [
                  for (var index = 0; index < dataWidth ~/ 8; index++)
                    LogicValue.filled(
                        8,
                        mask[index] == LogicValue.zero
                            ? LogicValue.zero
                            : LogicValue.one)
                ].rconcat();
          if (invalidWritePolicy ==
              MemoryStorageInvalidWritePolicy.setAffectedBitsToX) {
            storage.writeUncertainAddress(address, affectedBits);
          } else {
            storage.invalidWrite();
          }
          continue;
        }

        if (!enable.isValid || (mask != null && !mask.isValid)) {
          if (invalidWritePolicy ==
              MemoryStorageInvalidWritePolicy.setAffectedBitsToX) {
            storage.onInvalidWrite();
          } else {
            storage.invalidWrite();
            continue;
          }
        }
        if (mask == null) {
          storage.writeData(
              address,
              enable.isValid
                  ? data
                  : LogicValue.filled(dataWidth, LogicValue.x));
        } else {
          final needsOld = List.generate(mask.width, (index) => mask[index])
              .contains(LogicValue.zero);
          final old = needsOld
              ? storage.readData(address)
              : LogicValue.filled(dataWidth, LogicValue.x);
          storage.writeData(
            address,
            [
              for (var index = 0; index < dataWidth ~/ 8; index++)
                if (mask[index] == LogicValue.zero)
                  old.getRange(index * 8, (index + 1) * 8)
                else if (!enable.isValid || !mask[index].isValid)
                  LogicValue.filled(8, LogicValue.x)
                else
                  data.getRange(index * 8, (index + 1) * 8)
            ].rconcat(),
          );
        }
      }

      if (!readBeforeWrites) {
        _sampleClockedReads();
      }
    });

    // if latency is 0, we need to update immediately
    if (readLatency == 0) {
      for (final rdPort in rdPorts) {
        rdPort.en.glitch.listen((args) => _updateReadZeroLatency(rdPort));
        rdPort.addr.glitch.listen((args) => _updateReadZeroLatency(rdPort));
      }
    }
  }

  void _buildSynchronousLogic() {
    if (rdPorts.any((port) => port is! SynchronousReadDataPortInterface)) {
      throw ArgumentError('Finite synchronous memory requires valid ports.');
    }
    var pendingClock = false;
    LogicValue? clockBefore;
    var clockChangedInTick = false;
    var clearScheduled = false;
    final changedInputs = <Logic>{};
    final changedRequests = List<bool>.filled(rdPorts.length, false);
    final writeHistories = [
      for (final _ in wrPorts) <_SynchronousWriteSample>[]
    ];
    void clearRaceAtPostTick() {
      if (clearScheduled) {
        return;
      }
      clearScheduled = true;
      unawaited(Simulator.postTick.first.then((_) {
        clockChangedInTick = false;
        changedInputs.clear();
        changedRequests.fillRange(0, changedRequests.length, false);
        for (final history in writeHistories) {
          history.clear();
        }
        clearScheduled = false;
      }, onError: (Object error, StackTrace stackTrace) {
        if (error is StateError) {
          clearScheduled = false;
          return;
        }
        Error.throwWithStackTrace(error, stackTrace);
      }));
    }

    void recordInputChange(Logic signal) {
      if (Simulator.phase != SimulatorPhase.clkStable &&
          Simulator.phase != SimulatorPhase.outOfTick) {
        changedInputs.add(signal);
        clearRaceAtPostTick();
      }
    }

    reset.glitch.listen((_) => recordInputChange(reset));
    for (final (index, read) in rdPorts.indexed) {
      void updateRequest() {
        final value = _synchronousRead(read.en.value, read.addr.value);
        if (value != _synchronousRequests[index] &&
            Simulator.phase != SimulatorPhase.clkStable &&
            Simulator.phase != SimulatorPhase.outOfTick) {
          changedRequests[index] = true;
          clearRaceAtPostTick();
        }
        _synchronousRequests[index] = value;
      }

      read.en.glitch.listen((_) {
        recordInputChange(read.en);
        updateRequest();
      });
      read.addr.glitch.listen((_) => updateRequest());
    }
    for (final (index, port) in wrPorts.indexed) {
      _SynchronousWriteSample capture(
          {Logic? previousSignal, LogicValue? old}) {
        LogicValue value(Logic signal) =>
            identical(signal, previousSignal) ? old! : signal.value;
        return _SynchronousWriteSample(
            value(port.en),
            value(port.addr),
            value(port.data),
            port is MaskedDataPortInterface<T> ? value(port.mask) : null);
      }

      void record(Logic signal, LogicValue previous) {
        if (Simulator.phase == SimulatorPhase.clkStable ||
            Simulator.phase == SimulatorPhase.outOfTick) {
          return;
        }
        final history = writeHistories[index];
        if (history.isEmpty) {
          history.add(capture(previousSignal: signal, old: previous));
        }
        history.add(capture());
        clearRaceAtPostTick();
      }

      port.en.glitch.listen((event) => record(port.en, event.previousValue));
      port.addr.glitch
          .listen((event) => record(port.addr, event.previousValue));
      port.data.glitch
          .listen((event) => record(port.data, event.previousValue));
      if (port is MaskedDataPortInterface<T>) {
        port.mask.glitch
            .listen((event) => record(port.mask, event.previousValue));
      }
    }
    clk.glitch.listen((event) {
      if (Simulator.phase != SimulatorPhase.outOfTick) {
        clockChangedInTick = true;
        clearRaceAtPostTick();
      }
      clockBefore ??= event.previousValue;
      if (pendingClock) {
        return;
      }
      pendingClock = true;
      final derivedClock = Simulator.phase == SimulatorPhase.clkStable;
      void update() {
        final before = clockBefore!;
        clockBefore = null;
        pendingClock = false;
        if (!before.isValid || !clk.value.isValid) {
          storage.reset();
          _synchronousDefault = LogicValue.filled(dataWidth, LogicValue.x);
          for (final (index, read) in rdPorts.indexed) {
            _synchronousData[index].fillRange(
                0, readLatency, LogicValue.filled(dataWidth, LogicValue.x));
            _synchronousValid[index].fillRange(0, readLatency, LogicValue.x);
            _synchronousPending[index].fillRange(0, readLatency, false);
            _putReadData(read, _synchronousData[index].last);
            (read as SynchronousReadDataPortInterface).valid.put(LogicValue.x);
            _synchronousRequests[index] =
                _synchronousRead(read.en.value, read.addr.value);
          }
          return;
        }
        if (!LogicValue.isPosedge(before, clk.value, ignoreInvalid: true)) {
          return;
        }
        LogicValue sample(Logic signal) =>
            derivedClock ? signal.value : signal.previousValue!;
        LogicValue sampleControl(Logic signal) =>
            clockChangedInTick && changedInputs.contains(signal)
                ? LogicValue.filled(signal.width, LogicValue.x)
                : sample(signal);
        final rst = sampleControl(reset);
        final requested = <LogicValue>[];
        // ROHD executes derived-clock Sequential blocks in registration order.
        if (rst == LogicValue.zero && readBeforeWrites && !derivedClock) {
          for (final (index, read) in rdPorts.indexed) {
            requested.add(clockChangedInTick && changedRequests[index]
                ? LogicValue.filled(dataWidth, LogicValue.x)
                : _synchronousRead(sample(read.en), sample(read.addr)));
          }
        }
        if (rst == LogicValue.zero) {
          _synchronousWrites(
              sample, clockChangedInTick ? writeHistories : const []);
          if (!readBeforeWrites || derivedClock) {
            for (final (index, read) in rdPorts.indexed) {
              requested.add(clockChangedInTick && changedRequests[index]
                  ? LogicValue.filled(dataWidth, LogicValue.x)
                  : _synchronousRead(sample(read.en), sample(read.addr)));
            }
          }
        } else {
          if (resetPolicy == MemoryModelResetPolicy.clear ||
              rst != LogicValue.one) {
            storage.reset();
          }
          _synchronousDefault = LogicValue.filled(dataWidth,
              rst == LogicValue.one ? LogicValue.zero : LogicValue.x);
        }
        for (final (index, read) in rdPorts.indexed) {
          for (var position = 0; position < readLatency; position++) {
            final stage = derivedClock ? position : readLatency - 1 - position;
            _synchronousData[index][stage] = rst == LogicValue.one
                ? LogicValue.filled(dataWidth, LogicValue.zero)
                : rst != LogicValue.zero
                    ? LogicValue.filled(dataWidth, LogicValue.x)
                    : stage == 0
                        ? requested[index]
                        : _synchronousData[index][stage - 1];
            _synchronousValid[index][stage] = rst == LogicValue.one
                ? LogicValue.zero
                : rst != LogicValue.zero
                    ? LogicValue.x
                    : stage == 0
                        ? sampleControl(read.en)
                        : _synchronousValid[index][stage - 1];
            _synchronousPending[index][stage] = rst == LogicValue.zero &&
                (stage == 0 || _synchronousPending[index][stage - 1]);
          }
          _putReadData(read, _synchronousData[index].last);
          (read as SynchronousReadDataPortInterface)
              .valid
              .put(_synchronousValid[index].last);
          _synchronousRequests[index] =
              _synchronousRead(read.en.value, read.addr.value);
        }
      }

      if (Simulator.phase == SimulatorPhase.clkStable) {
        Simulator.registerClkStableAction(update);
      } else {
        unawaited(Simulator.clkStable.first.then((_) => update(),
            onError: (Object error, StackTrace stackTrace) {
          if (error is StateError) {
            pendingClock = false;
            clockBefore = null;
            return;
          }
          Error.throwWithStackTrace(error, stackTrace);
        }));
      }
    });
  }

  LogicValue _synchronousRead(LogicValue enable, LogicValue address) {
    if (enable == LogicValue.zero) {
      return LogicValue.filled(dataWidth, LogicValue.zero);
    }
    if (enable != LogicValue.one || !address.isValid) {
      return LogicValue.filled(dataWidth, LogicValue.x);
    }
    return address.toBigInt() >= BigInt.from(synchronousEntryCount!)
        ? LogicValue.filled(dataWidth, LogicValue.zero)
        : storage.readData(address);
  }

  LogicValue _synchronousWriteValue(
      _SynchronousWriteSample write, LogicValue old) {
    final mask = write.mask;
    return mask == null
        ? write.data
        : [
            for (var byte = 0; byte < mask.width; byte++)
              selectLogicValue(
                  mask[byte],
                  write.data.getRange(byte * 8, (byte + 1) * 8),
                  old.getRange(byte * 8, (byte + 1) * 8))
          ].rconcat();
  }

  LogicValue _synchronousWriteSelection(
      List<_SynchronousWriteSample> history, LogicValue address) {
    LogicValue selection(_SynchronousWriteSample write) =>
        write.enable & write.address.eq(address);
    var previous = selection(history.first);
    var changed = false;
    for (final write in history.skip(1)) {
      final next = selection(write);
      changed |= next != previous;
      previous = next;
    }
    return changed ? LogicValue.x : previous;
  }

  void _synchronousWrites(LogicValue Function(Logic) sample,
      List<List<_SynchronousWriteSample>> histories) {
    final oldValues = <LogicValue, LogicValue>{};
    for (final (index, port) in wrPorts.indexed) {
      final address = sample(port.addr);
      if (address.isValid &&
          address.toBigInt() < BigInt.from(synchronousEntryCount!)) {
        oldValues.putIfAbsent(address, () => storage.readData(address));
      }
      if (histories.isNotEmpty) {
        for (final write in histories[index]) {
          final address = write.address;
          if (address.isValid &&
              address.toBigInt() < BigInt.from(synchronousEntryCount!)) {
            oldValues.putIfAbsent(address, () => storage.readData(address));
          }
        }
      }
    }
    for (final (index, port) in wrPorts.indexed) {
      final history = histories.isEmpty ? null : histories[index];
      if (history != null && history.isNotEmpty) {
        if (invalidWritePolicy !=
                MemoryStorageInvalidWritePolicy.setAffectedBitsToX &&
            history.any((write) =>
                write.enable != LogicValue.zero &&
                write.mask?.isZero != true &&
                (!write.enable.isValid ||
                    !write.address.isValid ||
                    (write.mask != null && !write.mask!.isValid)))) {
          storage.invalidWrite();
          continue;
        }
        final candidates = {
          for (final write in history)
            if (write.address.isValid &&
                write.address.toBigInt() < BigInt.from(synchronousEntryCount!))
              write.address
        };
        final before = {
          for (final address in candidates) address: storage.readData(address)
        };
        var sentinel = 0;
        while (sentinel < synchronousEntryCount! &&
            candidates.contains(LogicValue.ofInt(sentinel, addrWidth))) {
          sentinel++;
        }
        final affectsOtherWords = sentinel < synchronousEntryCount! &&
            _synchronousWriteSelection(
                    history, LogicValue.ofInt(sentinel, addrWidth)) !=
                LogicValue.zero;
        if (affectsOtherWords) {
          if (invalidWritePolicy !=
              MemoryStorageInvalidWritePolicy.setAffectedBitsToX) {
            storage.invalidWrite();
            continue;
          }
          storage.writeUncertainAddress(
              LogicValue.filled(addrWidth, LogicValue.x),
              LogicValue.filled(dataWidth, LogicValue.one));
        }
        for (final address in candidates) {
          final selection = _synchronousWriteSelection(history, address);
          if (selection == LogicValue.zero) {
            if (affectsOtherWords) {
              storage.setData(address, before[address]!);
            }
            continue;
          }
          var previous =
              _synchronousWriteValue(history.first, oldValues[address]!);
          var changed = false;
          for (final write in history.skip(1)) {
            final next = _synchronousWriteValue(write, oldValues[address]!);
            changed |= next != previous;
            previous = next;
          }
          storage.setData(
              address,
              selection != LogicValue.one || changed
                  ? LogicValue.filled(dataWidth, LogicValue.x)
                  : previous);
        }
        continue;
      }
      final enable = sample(port.en);
      if (enable == LogicValue.zero) {
        continue;
      }
      final address = sample(port.addr);
      final mask =
          port is MaskedDataPortInterface<T> ? sample(port.mask) : null;
      // A zero mask is not an invalid write. Under setAffectedBitsToX the
      // write still proceeds, because RTL turns the entry to X when the
      // enable or address is unknown even if no mask bit is set.
      if (mask != null &&
          mask.isZero &&
          invalidWritePolicy !=
              MemoryStorageInvalidWritePolicy.setAffectedBitsToX) {
        continue;
      }
      if (!address.isValid) {
        // ROHD equality returns X for every entry when the address is invalid.
        if (invalidWritePolicy ==
            MemoryStorageInvalidWritePolicy.setAffectedBitsToX) {
          storage.writeUncertainAddress(
              LogicValue.filled(addrWidth, LogicValue.x),
              LogicValue.filled(dataWidth, LogicValue.one));
        } else {
          storage.invalidWrite();
        }
        continue;
      }
      if (address.toBigInt() >= BigInt.from(synchronousEntryCount!)) {
        continue;
      }
      if (invalidWritePolicy !=
              MemoryStorageInvalidWritePolicy.setAffectedBitsToX &&
          (!enable.isValid || (mask != null && !mask.isValid))) {
        storage.invalidWrite();
        continue;
      }
      final old = oldValues[address]!;
      final value = enable != LogicValue.one
          ? LogicValue.filled(dataWidth, LogicValue.x)
          : _synchronousWriteValue(
              _SynchronousWriteSample(enable, address, sample(port.data), mask),
              old);
      storage.setData(address, value);
    }
  }

  void _sampleClockedReads() {
    for (final (index, rdPort) in rdPorts.indexed) {
      if (readLatency == 0) {
        _updateReadZeroLatency(rdPort);
      } else if (!rdPort.en.previousValue!.isValid ||
          !rdPort.en.previousValue!.toBool() ||
          !rdPort.addr.previousValue!.isValid) {
        _updateRead(index, LogicValue.filled(rdPort.dataWidth, LogicValue.x));
      } else {
        _updateRead(index, storage.readData(rdPort.addr.previousValue!));
      }
    }
  }

  /// Updates read data for [rdPort] immediately (as if combinationally).
  void _updateReadZeroLatency(DataPortInterface<T> rdPort) {
    if (!rdPort.en.value.isValid ||
        !rdPort.en.value.toBool() ||
        !rdPort.addr.value.isValid) {
      _putReadData(rdPort, LogicValue.filled(rdPort.dataWidth, LogicValue.x));
    } else {
      _putReadData(rdPort, storage.readData(rdPort.addr.value));
    }
  }

  /// Drives stored bits without invoking a structure's semantic value API.
  void _putReadData(DataPortInterface<T> rdPort, LogicValue value) =>
      putPackedLogicValue(rdPort.data, value);

  void _updateRead(int port, LogicValue data) {
    final pending = _PendingMemoryRead(port, data, readLatency - 1);
    _pendingReads.add(pending);
    if (pending.remaining == 0) {
      _scheduleRead(pending);
    }
  }

  void _scheduleRead(_PendingMemoryRead pending) {
    if (pending.scheduled) {
      return;
    }
    pending.scheduled = true;
    final generation = _readGeneration;
    Simulator.injectAction(() {
      if (generation == _readGeneration && _pendingReads.remove(pending)) {
        _putReadData(rdPorts[pending.port], pending.value);
      }
    });
  }

  LogicValue _rawValue(Logic data) => data is LogicStructure
      ? data.leafElements.map((leaf) => leaf.value).toList().rconcat()
      : data.value;

  String _writePortShape(DataPortInterface<T> port) {
    final maskWidth = port is MaskedDataPortInterface<T> ? port.mask.width : 0;
    return 'w:${payloadShapeIdentity(port.data)}:$maskWidth';
  }

  List<String> get _portShapes => [
        'readBeforeWrites:$readBeforeWrites',
        'synchronousEntryCount:$synchronousEntryCount',
        for (final port in rdPorts) 'r:${payloadShapeIdentity(port.data)}',
        for (final port in wrPorts) _writePortShape(port),
        for (final signal in _registerFileResetSignals)
          if (signal != null)
            'reset:${payloadShapeIdentity(signal)}'
          else
            'reset:static',
      ];

  List<Logic> get _portSchemas => [
        for (final port in rdPorts) port.data,
        for (final port in wrPorts) port.data,
      ];

  /// Captures storage, read outputs and all outstanding delayed reads.
  MemoryModelImage snapshot() => MemoryModelImage._(
        storage: MemoryStorageState(storage).snapshot(),
        addressWidth: addrWidth,
        dataWidth: dataWidth,
        readLatency: readLatency,
        writePortCount: wrPorts.length,
        asyncReset: asyncReset,
        resetPolicy: resetPolicy,
        invalidWritePolicy: invalidWritePolicy,
        registerFile: registerFile,
        portShapes: _portShapes,
        portSchemas: [
          for (final schema in _portSchemas) cloneTypedPayload(schema)
        ],
        readOutputs: [for (final port in rdPorts) _rawValue(port.data)],
        pending: _pendingReads,
        synchronousDefault:
            synchronousEntryCount == null ? null : _synchronousDefault,
        synchronousData: synchronousEntryCount == null ? [] : _synchronousData,
        synchronousValid:
            synchronousEntryCount == null ? [] : _synchronousValid,
        synchronousPending:
            synchronousEntryCount == null ? [] : _synchronousPending,
      );

  /// Replaces the storage of a zero-latency register-file model.
  ///
  /// Read ports are recomputed from their current inputs. This does not restore
  /// external signals or any enclosing component's control state.
  void restoreRegisterFileStorage(MemoryStorageImage image) {
    final config = registerFile;
    if (config == null || readLatency != 0 || _pendingReads.isNotEmpty) {
      throw UnsupportedError('Expected a zero-latency register-file model.');
    }
    if (image.uncertainWrites.isNotEmpty ||
        image.entries.keys
            .any((address) => address >= BigInt.from(config.entryCount))) {
      throw ArgumentError('Invalid register-file storage image.');
    }
    MemoryStorageState(storage, preserveHighImpedance: true)
        .load(image, replace: true);
    rdPorts.forEach(_updateRegisterFileRead);
  }

  /// Restores an image with matching schemas; external inputs are not saved.
  void restore(MemoryModelImage image) {
    if (image._addressWidth != addrWidth ||
        image._dataWidth != dataWidth ||
        image._readLatency != readLatency ||
        image._writePortCount != wrPorts.length ||
        image._asyncReset != asyncReset ||
        image._resetPolicy != resetPolicy ||
        image._invalidWritePolicy != invalidWritePolicy ||
        !_sameRegisterFile(image._registerFile) ||
        image._readOutputs.length != rdPorts.length ||
        !_samePortShapes(image._portShapes) ||
        !samePayloadSchemas(image._portSchemas, _portSchemas)) {
      throw ArgumentError('Memory model image configuration does not match.');
    }
    MemoryStorageState(storage,
            preserveHighImpedance:
                registerFile != null || synchronousEntryCount != null)
        .load(image.storage, replace: true);
    if (synchronousEntryCount != null) {
      _synchronousDefault = image._synchronousDefault!;
      for (var i = 0; i < rdPorts.length; i++) {
        _synchronousData[i].setAll(0, image._synchronousData[i]);
        _synchronousValid[i].setAll(0, image._synchronousValid[i]);
        _synchronousPending[i].setAll(0, image._synchronousPending[i]);
        _synchronousRequests[i] =
            _synchronousRead(rdPorts[i].en.value, rdPorts[i].addr.value);
        (rdPorts[i] as SynchronousReadDataPortInterface)
            .valid
            .put(_synchronousValid[i].last);
      }
    }
    _readGeneration++;
    _pendingReads
      ..clear()
      ..addAll(image._pending.map((read) => read.copy()));
    for (final (index, value) in image._readOutputs.indexed) {
      _putReadData(rdPorts[index], value);
    }
    for (final pending in _pendingReads) {
      if (pending.remaining == 0) {
        _scheduleRead(pending);
      }
    }
  }

  bool _sameRegisterFile(RegisterFileModelConfiguration? other) {
    final current = registerFile;
    if (current == null || other == null) {
      return current == other;
    }
    if (current.entryCount != other.entryCount ||
        current.readUnderWrite != other.readUnderWrite ||
        current.fourStatePolicy != other.fourStatePolicy) {
      return false;
    }
    for (var i = 0; i < current.entryCount; i++) {
      if (current.resetValues[i] != other.resetValues[i]) {
        return false;
      }
    }
    final initial = current.initialValues;
    final otherInitial = other.initialValues;
    if (initial == null || otherInitial == null) {
      return initial == otherInitial;
    }
    for (var i = 0; i < current.entryCount; i++) {
      if (initial[i] != otherInitial[i]) {
        return false;
      }
    }
    return true;
  }

  bool _samePortShapes(List<String> shapes) {
    final actual = _portShapes;
    if (shapes.length != actual.length) {
      return false;
    }
    for (var index = 0; index < shapes.length; index++) {
      if (shapes[index] != actual[index]) {
        return false;
      }
    }
    return true;
  }
}

Memory _buildRegisterFileModel({
  required Logic clk,
  required Logic reset,
  required List<DataPortInterface> writePorts,
  required List<DataPortInterface> readPorts,
  required int entryCount,
  required RegisterFileReadUnderWrite readUnderWrite,
  required Object? resetValue,
  required String name,
  RegisterFileFourStatePolicy fourStatePolicy =
      RegisterFileFourStatePolicy.pessimistic,
}) {
  final width =
      (writePorts.isNotEmpty ? writePorts.first : readPorts.first).dataWidth;
  LogicValue convert(Object? value) {
    if (value is Logic) {
      if (value.width != width) {
        throw ArgumentError('Register-file reset value width does not match.');
      }
      return LogicValue.filled(width, LogicValue.zero);
    }
    if (value is LogicValue && value.width != width) {
      throw ArgumentError('Register-file reset value width does not match.');
    }
    return LogicValue.of(value ?? 0, width: width);
  }

  final List<Object?> values;
  if (resetValue is List) {
    if (resetValue.length != entryCount) {
      throw ArgumentError('Register-file reset values must match its size.');
    }
    values = List<Object?>.of(resetValue);
  } else if (resetValue is Map<int, dynamic>) {
    if (resetValue.keys.any((key) => key < 0 || key >= entryCount)) {
      throw ArgumentError('Register-file reset index is out of range.');
    }
    values = [
      for (var index = 0; index < entryCount; index++) resetValue[index],
    ];
  } else {
    values = List.filled(entryCount, resetValue);
  }
  final resetValues = [for (final value in values) convert(value)];
  final resetSignals = [
    for (final value in values)
      if (value is Logic) value else null,
  ];
  return MemoryModel.registerFile(
    clk,
    reset,
    writePorts,
    readPorts,
    entryCount: entryCount,
    resetValues: resetValues,
    resetValueSignals:
        resetSignals.any((value) => value != null) ? resetSignals : null,
    readUnderWrite: readUnderWrite,
    fourStatePolicy: fourStatePolicy,
    name: name,
  );
}

/// Simulation-only sparse register-file implementation.
///
/// Reset values may be static or [Logic] scalars, lists or index maps.
const registerFileModelFunctor = RegisterFileFunctor(
  'registerFileModel',
  RegisterFileCapabilities(
    readLatency: 0,
    writeLatency: 0,
    supportedReadUnderWrite: {
      RegisterFileReadUnderWrite.readFirst,
      RegisterFileReadUnderWrite.writeFirst,
    },
    supportsMaskedWrites: true,
    writeConflictResolution: RegisterFileWriteConflictResolution.lastPortWins,
    stateTransactions: StateTransactionCapabilities.software,
  ),
  _buildRegisterFileModel,
);

/// Model backing that retains raw X/Z for FIFO images and parallel flop banks.
@internal
final registerFileBitwiseModelFunctor = RegisterFileFunctor(
  'registerFileModelBitwise',
  registerFileModelFunctor.capabilities,
  ({
    required clk,
    required reset,
    required writePorts,
    required readPorts,
    required entryCount,
    required readUnderWrite,
    required resetValue,
    required name,
  }) =>
      _buildRegisterFileModel(
    clk: clk,
    reset: reset,
    writePorts: writePorts,
    readPorts: readPorts,
    entryCount: entryCount,
    readUnderWrite: readUnderWrite,
    resetValue: resetValue,
    name: name,
    fourStatePolicy: RegisterFileFourStatePolicy.bitwise,
  ),
);

/// Builds a sparse behavioral SRAM model through [SynchronousMemoryBuilder].
void synchronousMemoryModelBuilder({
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
  if (writeLatency != 0) {
    throw ArgumentError.value(
      writeLatency,
      'writeLatency',
      'Only edge-committed writes are supported.',
    );
  }
  if (readUnderWrite != SynchronousRamReadUnderWrite.readFirst &&
      readUnderWrite != SynchronousRamReadUnderWrite.writeFirst) {
    throw ArgumentError.value(
        readUnderWrite, 'readUnderWrite', 'Unsupported collision policy.');
  }
  final ports = <DataPortInterface>[...writePorts, ...readPorts];
  if (ports.isEmpty) {
    throw ArgumentError('At least one memory port is required.');
  }
  MemoryModel(
    clk,
    reset,
    writePorts,
    readPorts,
    synchronousEntryCount: entryCount,
    readLatency: readLatency,
    asyncReset: false,
    synchronousReadValidity: true,
    readBeforeWrites: readUnderWrite == SynchronousRamReadUnderWrite.readFirst,
    name: name,
  );
}

/// Sparse behavioral backing-store functor.
const synchronousMemoryModelFunctor = SynchronousMemoryFunctor(
  identity: 'sparseModel',
  capabilities: SynchronousMemoryCapabilities.immutable(
    supportsMaskedWrites: true,
    supportedReadUnderWrite: {
      SynchronousRamReadUnderWrite.readFirst,
      SynchronousRamReadUnderWrite.writeFirst,
    },
    resetBehavior: SynchronousMemoryResetBehavior.clearToZero,
    implementationKind: SynchronousMemoryImplementationKind.simulationOnly,
    stateTransactions: StateTransactionCapabilities.software,
  ),
  build: synchronousMemoryModelBuilder,
);
