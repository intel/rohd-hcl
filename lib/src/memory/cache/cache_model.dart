// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// cache_model.dart
// Concurrent simulation-only transactional cache and backing store.
//
// 2026 November 7
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';
import 'package:rohd_hcl/src/memory/behavioral/memory_state_access.dart';
import 'package:rohd_hcl/src/memory/behavioral/memory_value_codec.dart';
import 'package:rohd_hcl/src/memory/cache/cache_model_backends.dart';
import 'package:rohd_hcl/src/memory/cache/cache_model_description.dart';
import 'package:rohd_hcl/src/memory/cache/cache_transaction_contract.dart';
import 'package:rohd_hcl/src/memory/contracts/legacy_names.dart';
import 'package:rohd_hcl/src/memory/state/state_transactions.dart';
import 'package:rohd_hcl/src/memory/state/stored_value.dart';
import 'package:rohd_hcl/src/models/sparse_memory_storage.dart';

part 'cache_model_image_codec.dart';
part 'cache_model_serialized.dart';
part 'cache_model_stream_codec.dart';

final _cacheMaxCycle = BigInt.parse('9223372036854775807');

/// Portable whole-cache image representations.
@experimental
enum CacheExecutionImageFormat {
  /// Original JSON representation for Dart tools.
  json,

  /// Whitespace-delimited representation shared by execution backends.
  stream,
}

/// Former name of [CacheBackingOperation].
@experimental
@Deprecated('Use CacheBackingOperation.')
typedef BehavioralCacheOperation = CacheBackingOperation;

/// Legacy name for [CacheModelBlock].
@experimental
@Deprecated('Use CacheModelBlock instead.')
typedef BehavioralCacheBlock = CacheModelBlock;

/// Legacy name for [CacheModelBackingStoreImage].
@experimental
@Deprecated('Use CacheModelBackingStoreImage instead.')
typedef BehavioralCacheBackingStoreImage = CacheModelBackingStoreImage;

/// Legacy name for [CacheModelBackingStore].
@experimental
@Deprecated('Use CacheModelBackingStore instead.')
typedef BehavioralCacheBackingStore = CacheModelBackingStore;

/// Legacy name for [CacheModelReplacement].
@experimental
@Deprecated('Use CacheModelReplacement instead.')
typedef BehavioralCacheReplacement = CacheModelReplacement;

/// Legacy name for [SnapshotableCacheModelReplacement].
@experimental
@Deprecated('Use SnapshotableCacheModelReplacement instead.')
typedef SnapshotableBehavioralCacheReplacement
    = SnapshotableCacheModelReplacement;

/// Legacy name for [CacheModelRoundRobin].
@experimental
@Deprecated('Use CacheModelRoundRobin instead.')
typedef BehavioralCacheRoundRobin = CacheModelRoundRobin;

/// Legacy name for [CacheModelImage].
@experimental
@Deprecated('Use CacheModelImage instead.')
typedef BehavioralCacheImage = CacheModelImage;

/// Legacy name for [CacheModel].
@experimental
@Deprecated('Use CacheModel instead.')
typedef BehavioralCache<T extends Logic, M extends Logic, C extends Logic,
        R extends Logic>
    = CacheModel<T, M, C, R>;

/// Timing of a [CacheModel].
@experimental
enum CacheModelTiming {
  /// Several transactions in flight, each eligible after a fixed operation
  /// latency, with immediate backing-store access.
  concurrent,

  /// One transaction at a time with the cycle timing of `SerializedCache`,
  /// including its data-array and backing-store read latencies.
  serialized,
}

/// A block and its opaque metadata in a behavioral backing store.
@experimental
typedef CacheModelBlock = ({LogicValue data, LogicValue metadata});

/// Detached sparse backing-store state, including opaque line metadata.
@experimental
class CacheModelBackingStoreImage {
  /// Width of a block address.
  final int addrWidth;

  /// Former name of [addrWidth].
  @Deprecated('Use addrWidth instead.')
  int get addressWidth => addrWidth;

  /// Width of block data.
  final int dataWidth;

  /// Width of line metadata.
  final int metadataWidth;

  /// Explicitly stored blocks.
  final Map<BigInt, CacheModelBlock> entries;

  /// Creates an immutable image.
  ///
  /// `addressWidth` is the deprecated former name of [addrWidth].
  CacheModelBackingStoreImage({
    required this.dataWidth,
    required this.metadataWidth,
    required Map<BigInt, CacheModelBlock> entries,
    int? addrWidth,
    @Deprecated('Use addrWidth instead.') int? addressWidth,
  })  : addrWidth = resolveAddrWidth(addrWidth, addressWidth),
        entries = Map.unmodifiable(entries);
}

/// Sparse, persistent backing storage for [CacheModel].
///
/// Unwritten blocks contain unknown data and metadata. Resetting a cache does
/// not reset this object; callers may share it or initialize it explicitly.
@experimental
class CacheModelBackingStore
    implements MemoryStateAccess<CacheModelBackingStoreImage> {
  /// Width of a block address.
  final int addrWidth;

  /// Former name of [addrWidth].
  @Deprecated('Use addrWidth instead.')
  int get addressWidth => addrWidth;

  /// Width of block data.
  final int dataWidth;

  /// Width of opaque line metadata.
  final int metadataWidth;

  late final SparseMemoryStorage _storage;

  /// Creates an empty backing store.
  ///
  /// `addressWidth` is the deprecated former name of [addrWidth].
  CacheModelBackingStore({
    required this.dataWidth,
    required this.metadataWidth,
    int? addrWidth,
    @Deprecated('Use addrWidth instead.') int? addressWidth,
  }) : addrWidth = resolveAddrWidth(addrWidth, addressWidth) {
    if (this.addrWidth < 1 || dataWidth < 1 || metadataWidth < 1) {
      throw ArgumentError('Backing-store widths must be positive.');
    }
    _storage = SparseMemoryStorage(
        addrWidth: this.addrWidth, dataWidth: dataWidth + metadataWidth);
  }

  void _validateAddress(BigInt address) {
    if (address.isNegative || address >= (BigInt.one << addrWidth)) {
      throw RangeError('Backing-store address does not fit its width.');
    }
  }

  LogicValue _address(BigInt address) {
    _validateAddress(address);
    return LogicValue.ofBigInt(address, addrWidth);
  }

  CacheModelBlock _unpack(LogicValue value) => (
        data: value.getRange(0, dataWidth),
        metadata: value.getRange(dataWidth, dataWidth + metadataWidth),
      );

  LogicValue _pack(CacheModelBlock block) =>
      LogicValue.of([block.data, block.metadata]);

  /// Reads a block, returning unknown values for an uninitialized address.
  CacheModelBlock read(BigInt address) {
    final value = _storage.getData(_address(address));
    return value == null
        ? (
            data: LogicValue.filled(dataWidth, LogicValue.x),
            metadata: LogicValue.filled(metadataWidth, LogicValue.x),
          )
        : _unpack(value);
  }

  /// Writes a complete block and its metadata.
  void write(BigInt address,
      {required LogicValue data, required LogicValue metadata}) {
    final target = _address(address);
    if (data.width != dataWidth || metadata.width != metadataWidth) {
      throw ArgumentError('Backing-store block widths do not match.');
    }
    _storage.setData(target, _pack((data: data, metadata: metadata)));
  }

  /// Reads raw data, or null when the block has not been initialized.
  @override
  LogicValue? peek(int address) => peekBigInt(BigInt.from(address));

  @override
  LogicValue? peekBigInt(BigInt address) {
    final value = _storage.getData(_address(address));
    return value == null ? null : _unpack(value).data;
  }

  /// Writes raw data, preserving existing metadata or initializing it to X.
  @override
  void poke(int address, LogicValue value) =>
      pokeBigInt(BigInt.from(address), value);

  @override
  void pokeBigInt(BigInt address, LogicValue value) {
    final stored = _storage.getData(_address(address));
    write(address,
        data: value,
        metadata: (stored == null ? null : _unpack(stored).metadata) ??
            LogicValue.filled(metadataWidth, LogicValue.x));
  }

  /// Captures a detached image of every initialized block and its metadata.
  @override
  CacheModelBackingStoreImage snapshot() => CacheModelBackingStoreImage(
        addrWidth: addrWidth,
        dataWidth: dataWidth,
        metadataWidth: metadataWidth,
        entries: {
          for (final address in _storage.addresses)
            address.toBigInt(): _unpack(_storage.getData(address)!)
        },
      );

  void _validateImage(CacheModelBackingStoreImage image) {
    if (image.addrWidth != addrWidth ||
        image.dataWidth != dataWidth ||
        image.metadataWidth != metadataWidth) {
      throw ArgumentError('Backing-store image geometry does not match.');
    }
    for (final entry in image.entries.entries) {
      _validateAddress(entry.key);
      if (entry.value.data.width != dataWidth ||
          entry.value.metadata.width != metadataWidth) {
        throw ArgumentError('Backing-store image block widths do not match.');
      }
    }
  }

  /// Validates and atomically overlays or replaces the sparse backing state.
  @override
  void load(CacheModelBackingStoreImage image, {bool replace = false}) {
    _validateImage(image);
    _storage.loadSymbolicState({
      for (final entry in image.entries.entries)
        _address(entry.key): _pack(entry.value)
    }, const [], replace: replace);
  }
}

/// Software replacement state used by a [CacheModel].
///
/// [select] must not mutate policy state. Accesses and allocations are
/// reported only when their cache operation takes effect.
@experimental
abstract interface class CacheModelReplacement {
  /// Selects a way in [set] given the current validity of its ways.
  int select(int set, List<bool> valid);

  /// Records a successful access to an existing way.
  void access(int set, int way);

  /// Records allocation of a way for a previously absent block.
  void allocate(int set, int way);

  /// Resets all replacement state.
  void reset();
}

/// Optional snapshot support for a behavioral replacement policy.
///
/// Images must be detached and immutable. After [validateSnapshot] succeeds,
/// [restoreSnapshot] must not fail or partially apply the image.
@experimental
abstract interface class SnapshotableCacheModelReplacement {
  /// Captures the complete replacement state.
  Object snapshotReplacement();

  /// Rejects an image that cannot be restored by this policy.
  void validateSnapshot(Object image);

  /// Replaces the state with an already validated image.
  void restoreSnapshot(Object image);
}

/// Round-robin replacement which prefers invalid ways.
@experimental
class CacheModelRoundRobin
    implements CacheModelReplacement, SnapshotableCacheModelReplacement {
  final Map<int, int> _next = {};
  final int _setCount;
  final int _ways;

  /// Creates independent round-robin state for each set.
  CacheModelRoundRobin({required int setCount, required int waysPerSet})
      : _setCount = setCount,
        _ways = waysPerSet {
    if (setCount < 1 || waysPerSet < 1) {
      throw ArgumentError('Replacement geometry must be positive.');
    }
  }

  @override
  int select(int set, List<bool> valid) {
    if (set < 0 || set >= _setCount || valid.length != _ways) {
      throw ArgumentError('Replacement geometry does not match the cache.');
    }
    if (valid is _CacheValidity) {
      return valid.ways.firstFreeFrom(_next[set] ?? 0) ?? (_next[set] ?? 0);
    }
    for (var offset = 0; offset < _ways; offset++) {
      final candidate = ((_next[set] ?? 0) + offset) % _ways;
      if (!valid[candidate]) {
        return candidate;
      }
    }
    return _next[set] ?? 0;
  }

  @override
  void access(int set, int way) {}

  @override
  void allocate(int set, int way) {
    RangeError.checkValidIndex(set, this, 'set', _setCount);
    _next[set] = (way + 1) % _ways;
  }

  @override
  void reset() => _next.clear();

  @override
  Object snapshotReplacement() => List<int>.unmodifiable(
      Iterable.generate(_setCount, (set) => _next[set] ?? 0));

  @override
  void validateSnapshot(Object image) {
    if (image is! List<int> ||
        image.length != _setCount ||
        image.any((way) => way < 0 || way >= _ways)) {
      throw ArgumentError('Invalid round-robin replacement image.');
    }
  }

  @override
  void restoreSnapshot(Object image) {
    validateSnapshot(image);
    _next
      ..clear()
      ..addEntries([
        for (final (set, way) in (image as List<int>).indexed)
          if (way != 0) MapEntry(set, way),
      ]);
  }
}

class _CacheSets extends ListBase<_CacheWays> {
  @override
  final int length;
  final _CacheWays Function(int set) ways;

  _CacheSets(this.length, this.ways);

  @override
  set length(int value) => throw UnsupportedError('Cache set count is fixed.');

  @override
  _CacheWays operator [](int index) {
    RangeError.checkValidIndex(index, this);
    return ways(index);
  }

  @override
  void operator []=(int index, _CacheWays value) =>
      throw UnsupportedError('Cache sets cannot be replaced.');
}

class _CacheValidity extends ListBase<bool> {
  final _CacheWays ways;

  _CacheValidity(this.ways);

  @override
  int get length => ways.length;

  @override
  set length(int value) => throw UnsupportedError('Validity is read-only.');

  @override
  bool operator [](int index) {
    RangeError.checkValidIndex(index, this);
    return ways.occupied.contains(index);
  }

  @override
  void operator []=(int index, bool value) =>
      throw UnsupportedError('Validity is read-only.');
}

class _Line {
  final BigInt address;
  final LogicValue data;
  final LogicValue metadata;

  _Line(this.address, this.data, this.metadata);
}

class _CacheWays extends ListBase<_Line?> {
  final SparseMemoryStorage storage;
  final int start;
  final int count;
  final int addressWidth;
  final int dataWidth;
  final int metadataWidth;
  final Map<int, Set<int>> residentWays;

  _CacheWays(this.storage, this.start, this.count, this.addressWidth,
      this.dataWidth, this.metadataWidth, this.residentWays);

  Set<int> get occupied => residentWays[start ~/ count] ?? const <int>{};

  int findAddress(BigInt address) {
    var selected = -1;
    for (final way in occupied) {
      if (this[way]?.address == address && (selected < 0 || way < selected)) {
        selected = way;
      }
    }
    return selected;
  }

  int? firstFreeFrom(int first) {
    final allocated = occupied;
    if (allocated.length == count) {
      return null;
    }
    var candidate = first;
    while (allocated.contains(candidate)) {
      candidate = (candidate + 1) % count;
    }
    return candidate;
  }

  @override
  int get length => count;

  @override
  set length(int value) => throw UnsupportedError('Cache way count is fixed.');

  LogicValue _address(int index) {
    if (index < 0 || index >= count) {
      throw RangeError.range(index, 0, count - 1, 'index');
    }
    return LogicValue.ofInt(start + index, storage.addrWidth);
  }

  @override
  _Line? operator [](int index) {
    final value = storage.getData(_address(index));
    if (value == null || value[value.width - 1] == LogicValue.zero) {
      return null;
    }
    if (value[value.width - 1] != LogicValue.one) {
      throw StateError('Stored cache line validity is unknown.');
    }
    return _Line(
        value.getRange(0, addressWidth).toBigInt(),
        value.getRange(addressWidth, addressWidth + dataWidth),
        value.getRange(addressWidth + dataWidth,
            addressWidth + dataWidth + metadataWidth));
  }

  @override
  void operator []=(int index, _Line? line) {
    final address = _address(index);
    if (line == null) {
      final set = start ~/ count;
      final allocated = residentWays[set];
      if (!(allocated?.remove(index) ?? false)) {
        return;
      }
      if (allocated?.isEmpty ?? false) {
        residentWays.remove(set);
      }
      storage.setData(
          address, LogicValue.filled(storage.dataWidth, LogicValue.zero));
      return;
    }
    (residentWays[start ~/ count] ??= <int>{}).add(index);
    storage.setData(
        address,
        LogicValue.of([
          LogicValue.ofBigInt(line.address, addressWidth),
          line.data,
          line.metadata,
          LogicValue.one,
        ]));
  }
}

class _Transaction {
  final int port;
  final int operation;
  final BigInt address;
  final LogicValue token;
  final LogicValue data;
  final LogicValue mask;
  final LogicValue metadata;
  final LogicValue context;
  final BigInt eligibleCycle;
  _Line? eviction;
  int? evictionCause;
  _PendingCommit? pending;
  int? status;
  LogicValue? responseData;
  LogicValue? responseMetadata;

  _Transaction({
    required this.port,
    required this.operation,
    required this.address,
    required this.token,
    required this.data,
    required this.mask,
    required this.metadata,
    required this.context,
    required this.eligibleCycle,
  });

  bool get complete => status != null;

  _Transaction copy() => _Transaction(
        port: port,
        operation: operation,
        address: address,
        token: token,
        data: data,
        mask: mask,
        metadata: metadata,
        context: context,
        eligibleCycle: eligibleCycle,
      )
        ..eviction = eviction
        ..evictionCause = evictionCause
        ..pending = pending
        ..status = status
        ..responseData = responseData
        ..responseMetadata = responseMetadata;
}

class _PendingCommit {
  final int way;
  final bool hit;
  final LogicValue? beforeData;
  final LogicValue? beforeMetadata;

  const _PendingCommit(
      {required this.way,
      required this.hit,
      required this.beforeData,
      required this.beforeMetadata});
}

/// Detached full behavioral-cache state, including in-flight transactions.
@experimental
class CacheModelImage {
  final String _configuration;
  final List<Logic> _portSchemas;
  final Type _replacementType;
  final Object _replacementState;
  final List<List<_Line?>> _lines;
  final List<_Transaction> _transactions;
  final List<List<int>> _evictionOffers;
  final BigInt _cycle;
  final List<Object?>? _serializedRegisters;

  /// Backing state at the same model boundary.
  final CacheModelBackingStoreImage backing;

  /// Number of accepted requests captured in this image.
  int get outstandingCount => _transactions.length;

  CacheModelImage._({
    required String configuration,
    required List<Logic> portSchemas,
    required Type replacementType,
    required Object replacementState,
    required List<List<_Line?>> lines,
    required List<_Transaction> transactions,
    required List<List<int>> evictionOffers,
    required BigInt cycle,
    required this.backing,
    List<Object?>? serializedRegisters,
  })  : _configuration = configuration,
        _serializedRegisters = serializedRegisters == null
            ? null
            : List.unmodifiable(serializedRegisters),
        _portSchemas = List.unmodifiable(portSchemas),
        _replacementType = replacementType,
        _replacementState = replacementState,
        _lines = List.unmodifiable(lines.map(List<_Line?>.unmodifiable)),
        _transactions =
            List.unmodifiable(transactions.map((txn) => txn.copy())),
        _evictionOffers =
            List.unmodifiable(evictionOffers.map(List<int>.unmodifiable)),
        _cycle = cycle;
}

List<Logic> _portPayloads<T extends Logic, M extends Logic, C extends Logic,
        R extends Logic>(List<CacheTransactionPort<T, M, C, R>> ports) =>
    [
      if (ports.isNotEmpty) ...[
        ports.first.requests.data,
        ports.first.responses.data,
        ports.first.evictions.data,
      ]
    ];

/// Simulation-only transactional cache.
///
/// With the default concurrent timing, requests to the same set take effect in
/// acceptance order. Requests to different sets can proceed independently,
/// even while an eviction stalls. Responses remain ordered on each port. For
/// simultaneous requests, lower port numbers are accepted first.
/// [CacheModel.serialized] instead reproduces the cycle timing of a
/// `SerializedCache` with a backing store. This model does not generate RTL;
/// supported configurations generate behavioral Verilog and SystemC.
/// {@category Memory}
@experimental
class CacheModel<T extends Logic, M extends Logic, C extends Logic,
        R extends Logic> extends Module
    with SystemVerilog
    implements
        CacheTransactionCore<T, M, C, R>,
        StateTransactionProvider<CacheModelImage>,
        StateTransactionCapabilityProvider,
        ComponentModelProvider,
        ComponentModelVerilogProvider {
  @override
  final List<CacheTransactionPort<T, M, C, R>> ports;

  @override
  final CacheTransactionCapabilities capabilities;

  /// Backing store, retained across cache reset.
  final CacheModelBackingStore backingStore;

  /// Number of sets.
  final int setCount;

  /// Number of entries in each set.
  final int waysPerSet;

  /// Maximum operations that may begin in one cycle.
  final int operationsPerCycle;

  /// Minimum cycles from request acceptance to beginning an operation.
  final int operationLatency;

  /// Caller-supplied policy, or independent round-robin state by default.
  final CacheModelReplacement replacement;

  /// Concurrent or serialized timing.
  final CacheModelTiming timing;

  /// Data-array read latency of the modeled `SerializedCache`; serialized
  /// timing only.
  final int dataReadLatency;

  /// Backing-store read latency of the modeled `SerializedCache`; serialized
  /// timing only.
  final int backingReadLatency;

  _SerializedCacheEngine? _serialized;

  @override
  late final StateTransactionEndpoint<CacheModelImage> stateTransactions =
      SoftwareStateTransactionAdapter(
          snapshot: snapshot,
          restore: restore,
          capabilities: () => stateTransactionCapabilities);

  @override
  StateTransactionCapabilities get stateTransactionCapabilities =>
      replacement is SnapshotableCacheModelReplacement &&
              backingStore.runtimeType == CacheModelBackingStore
          ? StateTransactionCapabilities.software
          : StateTransactionCapabilities.unsupported;

  late final String _configuration;

  /// Backing contents when the cache was constructed, which generated models
  /// start with.
  late final Map<BigInt, CacheModelBlock> _initialBacking;
  late final _CacheSets _lines;
  late final SparseMemoryStorage _lineStorage;
  final Map<int, Set<int>> _residentWays = {};

  void _resetLines() {
    _lineStorage.reset();
    _residentWays.clear();
  }

  int _selectWay(int set, _CacheWays ways) => replacement.select(
      set,
      replacement.runtimeType == CacheModelRoundRobin
          ? _CacheValidity(ways)
          : List.unmodifiable(ways.map((line) => line != null)));

  late final List<_Transaction> _transactions;
  late final List<List<_Transaction>> _evictionOffers;
  late final void Function() _refresh;
  BigInt _cycle = BigInt.zero;

  List<Logic> get _portSchemas => [
        for (final port in ports) ...[
          port.requests.data,
          port.responses.data,
          port.evictions.data,
        ],
      ];

  bool get _portableConfiguration {
    final request = ports.first.requests.data;
    return replacement.runtimeType == CacheModelRoundRobin &&
        backingStore.runtimeType == CacheModelBackingStore &&
        request.data.runtimeType == Logic &&
        request.lineMetadata.runtimeType == Logic &&
        request.context.runtimeType == Logic &&
        ports.first.responses.data.result.runtimeType == Logic;
  }

  @override
  ComponentModel? get componentModel {
    if (!_portableConfiguration) {
      return null;
    }
    Map<String, int> fields(LogicStructure value) =>
        {for (final field in value.elements) field.name: field.width};
    return CacheModelBackends(CacheModelDescription(
      identity: _configuration,
      setCount: setCount,
      waysPerSet: waysPerSet,
      portCount: ports.length,
      maxOutstanding: capabilities.maxOutstanding,
      operationsPerCycle: operationsPerCycle,
      operationLatency: operationLatency,
      requestFields: fields(ports.first.requests.data),
      responseFields: fields(ports.first.responses.data),
      evictionFields: fields(ports.first.evictions.data),
      initialBacking: _initialBacking,
      serialized: timing == CacheModelTiming.serialized,
      dataReadLatency: dataReadLatency,
      backingReadLatency: backingReadLatency,
    ));
  }

  @override
  ComponentModelVerilog? get componentModelVerilog =>
      componentModel as CacheModelBackends?;

  /// The behavioral Verilog of a supported configuration, so generated
  /// SystemVerilog simulates this model.
  @override
  String? definitionVerilog(String definitionType) {
    final model = componentModelVerilog;
    return model == null ? null : modelVerilogDefinition(model, definitionType);
  }

  /// Creates the model. The port operation width must encode the extensions.
  CacheModel({
    required Logic clk,
    required Logic reset,
    required List<CacheTransactionPort<T, M, C, R>> ports,
    required int setCount,
    required int waysPerSet,
    required int maxOutstanding,
    required CacheModelBackingStore backingStore,
    int operationsPerCycle = 1,
    int operationLatency = 1,
    CacheModelReplacement? replacement,
    String name = 'behavioral_cache',
  }) : this._create(
          clk: clk,
          reset: reset,
          ports: ports,
          setCount: setCount,
          waysPerSet: waysPerSet,
          maxOutstanding: maxOutstanding,
          backingStore: backingStore,
          operationsPerCycle: operationsPerCycle,
          operationLatency: operationLatency,
          replacement: replacement,
          timing: CacheModelTiming.concurrent,
          dataReadLatency: 1,
          backingReadLatency: 0,
          name: name,
        );

  /// Creates a model with the cycle timing of a `SerializedCache` that has a
  /// `backing` store, round-robin replacement, a data array of
  /// [dataReadLatency] and a backing store of [backingReadLatency].
  ///
  /// Ports, responses, evictions and storage match that RTL cycle for cycle;
  /// payloads are defined while their valid is high. Snapshots and portable
  /// execution images include the controller registers.
  CacheModel.serialized({
    required Logic clk,
    required Logic reset,
    required List<CacheTransactionPort<T, M, C, R>> ports,
    required int setCount,
    required int waysPerSet,
    required CacheModelBackingStore backingStore,
    int dataReadLatency = 1,
    int backingReadLatency = 1,
    String name = 'cache_model',
  }) : this._create(
          clk: clk,
          reset: reset,
          ports: ports,
          setCount: setCount,
          waysPerSet: waysPerSet,
          maxOutstanding: 1,
          backingStore: backingStore,
          operationsPerCycle: 1,
          operationLatency: 1,
          replacement: null,
          timing: CacheModelTiming.serialized,
          dataReadLatency: dataReadLatency,
          backingReadLatency: backingReadLatency,
          name: name,
        );

  CacheModel._create({
    required Logic clk,
    required Logic reset,
    required List<CacheTransactionPort<T, M, C, R>> ports,
    required this.setCount,
    required this.waysPerSet,
    required int maxOutstanding,
    required this.backingStore,
    required this.operationsPerCycle,
    required this.operationLatency,
    required CacheModelReplacement? replacement,
    required this.timing,
    required this.dataReadLatency,
    required this.backingReadLatency,
    required super.name,
  })  : ports = List.unmodifiable(ports),
        replacement = replacement ??
            CacheModelRoundRobin(setCount: setCount, waysPerSet: waysPerSet),
        capabilities = CacheTransactionCapabilities(
          operations: CacheTransactionOperation.values.toSet(),
          extensionOperations:
              CacheBackingOperation.values.map((op) => op.code).toSet(),
          maxOutstanding: maxOutstanding,
          responseOrdering: CacheTransactionOrdering.inOrder,
          sameBlockOrdering: CacheSameBlockOrdering.acceptanceOrder,
          sameCycleOrdering: CacheSameCycleOrdering.lowerPortFirst,
          supportsMaskedUpdates: true,
          reportsInvalidations: true,
        ),
        super(
            definitionName: 'BehavioralCache_S${setCount}_W${waysPerSet}_'
                'P${ports.length}_N${maxOutstanding}_'
                'I${operationsPerCycle}_L${operationLatency}_'
                '${_timingSuffix(timing, dataReadLatency, backingReadLatency)}'
                '${payloadWidthsLabel(_portPayloads(ports))}') {
    if (ports.isEmpty ||
        clk.width != 1 ||
        reset.width != 1 ||
        setCount < 1 ||
        (setCount & (setCount - 1)) != 0 ||
        waysPerSet < 1 ||
        operationsPerCycle < 1 ||
        operationLatency < 1 ||
        dataReadLatency < 0 ||
        backingReadLatency < 0) {
      throw ArgumentError('Invalid behavioral-cache geometry or timing.');
    }
    final request = ports.first.requests.data;
    final response = ports.first.responses.data;
    final eviction = ports.first.evictions.data;
    if (BigInt.from(setCount) > (BigInt.one << request.address.width) ||
        backingStore.addrWidth != request.address.width ||
        backingStore.dataWidth != request.data.width ||
        backingStore.metadataWidth != request.lineMetadata.width ||
        ports.any((port) =>
            !sameRohdPayloadShape(request, port.requests.data) ||
            !sameRohdPayloadShape(response, port.responses.data) ||
            !sameRohdPayloadShape(eviction, port.evictions.data))) {
      throw ArgumentError('Cache ports and backing store must have matching '
          'geometry and payload shapes.');
    }
    ports.forEach(capabilities.validatePort);
    _initialBacking = backingStore.runtimeType == CacheModelBackingStore
        ? backingStore.snapshot().entries
        : const {};
    _configuration = '$setCount:$waysPerSet:$maxOutstanding:'
        '$operationsPerCycle:$operationLatency:${ports.length}:'
        '${_timingSuffix(timing, dataReadLatency, backingReadLatency)}'
        '${_portPayloads(ports).map(payloadShapeIdentity).join('_')}';

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localPorts = [
      for (final (index, port) in ports.indexed)
        addInterfacePorts(port,
            inputTags: [PairDirection.fromProvider],
            outputTags: [PairDirection.fromConsumer],
            uniquify: (signal) => 'port_${index}_$signal'),
    ];
    final entryAddressWidth = (setCount * waysPerSet - 1).bitLength;
    final lineStorage = _lineStorage = SparseMemoryStorage(
        addrWidth: entryAddressWidth == 0 ? 1 : entryAddressWidth,
        dataWidth: request.address.width +
            request.data.width +
            request.lineMetadata.width +
            1);
    final lines = _lines = _CacheSets(
        setCount,
        (set) => _CacheWays(
            lineStorage,
            set * waysPerSet,
            waysPerSet,
            request.address.width,
            request.data.width,
            request.lineMetadata.width,
            _residentWays));
    final transactions = _transactions = <_Transaction>[];
    final evictionOffers = _evictionOffers = [
      for (var index = 0; index < ports.length; index++) <_Transaction>[],
    ];
    if (timing == CacheModelTiming.serialized) {
      final engine = _serialized =
          _SerializedCacheEngine(this, localClk, localReset, localPorts, lines);
      _refresh = engine.refresh;
      return;
    }
    int setOf(BigInt address) => (address % BigInt.from(setCount)).toInt();
    LogicValue zero(int width) => LogicValue.filled(width, LogicValue.zero);
    LogicValue bits(Logic signal, {bool previous = false}) {
      LogicValue read(Logic leaf) =>
          previous ? leaf.previousValue! : leaf.value;
      return signal is LogicStructure
          ? signal.leafElements.map(read).toList().rconcat()
          : read(signal);
    }

    void drive(Logic signal, LogicValue value) {
      if (signal is LogicStructure) {
        var offset = 0;
        for (final leaf in signal.leafElements) {
          leaf.put(value.getRange(offset, offset + leaf.width));
          offset += leaf.width;
        }
      } else {
        signal.put(value);
      }
    }

    LogicValue merged(LogicValue oldData, LogicValue newData, LogicValue mask) {
      final unitWidth = oldData.width ~/ mask.width;
      return [
        for (var bit = 0; bit < oldData.width; bit++)
          if (mask[bit ~/ unitWidth] == LogicValue.zero)
            oldData[bit]
          else if (mask[bit ~/ unitWidth] == LogicValue.one)
            newData[bit]
          else if (oldData[bit] == newData[bit] && oldData[bit].isValid)
            oldData[bit]
          else
            LogicValue.x,
      ].rconcat();
    }

    void refresh() {
      final resetValue = localReset.value;
      var available = maxOutstanding - transactions.length;
      var uncertainGrant = false;
      for (final (index, port) in localPorts.indexed) {
        final valid = port.requests.valid.value;
        final token = bits(port.requests.data.token);
        final conflict = valid == LogicValue.one &&
            token.isValid &&
            transactions.any((txn) => txn.port == index && txn.token == token);
        final tokenUnknown = valid == LogicValue.one && !token.isValid;
        final unknown = !resetValue.isValid ||
            (resetValue == LogicValue.zero &&
                (uncertainGrant || !valid.isValid || tokenUnknown));
        port.tokenConflict.put(resetValue == LogicValue.one
            ? LogicValue.zero
            : tokenUnknown || !valid.isValid || !resetValue.isValid
                ? LogicValue.x
                : conflict
                    ? LogicValue.one
                    : LogicValue.zero);
        final ready = resetValue == LogicValue.one
            ? LogicValue.zero
            : unknown
                ? LogicValue.x
                : available > 0 && !conflict
                    ? LogicValue.one
                    : LogicValue.zero;
        port.requests.ready.put(ready);
        if (ready == LogicValue.one && valid == LogicValue.one) {
          available--;
        } else if (ready == LogicValue.x && available > 0) {
          uncertainGrant = true;
        }

        final own = transactions.where((txn) => txn.port == index).toList();
        final responseTxn =
            own.isNotEmpty && own.first.complete ? own.first : null;
        final evictionTxn = evictionOffers[index].firstOrNull;
        port.responses.valid.put(resetValue == LogicValue.one
            ? LogicValue.zero
            : !resetValue.isValid
                ? LogicValue.x
                : responseTxn == null
                    ? LogicValue.zero
                    : LogicValue.one);
        port.evictions.valid.put(resetValue == LogicValue.one
            ? LogicValue.zero
            : !resetValue.isValid
                ? LogicValue.x
                : evictionTxn == null
                    ? LogicValue.zero
                    : LogicValue.one);
        if (responseTxn != null) {
          final out = port.responses.data;
          drive(out.token, responseTxn.token);
          drive(out.status, LogicValue.ofInt(responseTxn.status!, 2));
          drive(out.data, responseTxn.responseData!);
          drive(out.lineMetadata, responseTxn.responseMetadata!);
          drive(out.context, responseTxn.context);
          drive(out.result, zero(out.result.width));
        }
        if (evictionTxn != null) {
          final out = port.evictions.data;
          final victim = evictionTxn.eviction!;
          drive(out.token, evictionTxn.token);
          drive(out.cause,
              LogicValue.ofInt(evictionTxn.evictionCause!, out.cause.width));
          drive(out.address,
              LogicValue.ofBigInt(victim.address, out.address.width));
          drive(out.data, victim.data);
          drive(out.lineMetadata, victim.metadata);
          drive(out.context, evictionTxn.context);
        }
      }
    }

    void finish(_Transaction txn, int status,
        [LogicValue? data, LogicValue? metadata]) {
      txn
        ..status = status
        ..responseData = data ?? zero(request.data.width)
        ..responseMetadata = metadata ?? zero(request.lineMetadata.width);
    }

    void commit(_Transaction txn) {
      final pending = txn.pending!;
      final set = setOf(txn.address);
      final ways = lines[set];
      final isInvalidate =
          txn.operation == CacheTransactionOperation.invalidate.code;
      final isFill = txn.operation == CacheTransactionOperation.fill.code;
      final isUpdate = txn.operation == CacheTransactionOperation.update.code;
      final readThrough =
          txn.operation == CacheBackingOperation.readThrough.code;
      final writeAllocate =
          txn.operation == CacheBackingOperation.writeAllocate.code;
      if (pending.hit) {
        this.replacement.access(set, pending.way);
      }
      if (isInvalidate) {
        ways[pending.way] = null;
      } else {
        final updated = isUpdate || writeAllocate;
        final data = updated
            ? merged(pending.beforeData!, txn.data, txn.mask)
            : readThrough
                ? pending.beforeData!
                : txn.data;
        final metadata = readThrough ? pending.beforeMetadata! : txn.metadata;
        ways[pending.way] = _Line(txn.address, normalizeStoredValue(data),
            normalizeStoredValue(metadata));
        if (!pending.hit) {
          this.replacement.allocate(set, pending.way);
        }
      }
      if (isFill) {
        finish(txn, CacheTransactionStatus.completed.code);
      } else {
        finish(
            txn,
            pending.hit
                ? CacheTransactionStatus.hit.code
                : CacheTransactionStatus.miss.code,
            pending.beforeData,
            pending.beforeMetadata);
      }
      txn.pending = null;
    }

    void begin(_Transaction txn) {
      final set = setOf(txn.address);
      final ways = lines[set];
      final hitWay = ways.findAddress(txn.address);
      final hit = hitWay >= 0;
      final old = hit ? ways[hitWay] : null;
      final readThrough =
          txn.operation == CacheBackingOperation.readThrough.code;
      final writeAllocate =
          txn.operation == CacheBackingOperation.writeAllocate.code;
      final isFill = txn.operation == CacheTransactionOperation.fill.code;
      final isUpdate = txn.operation == CacheTransactionOperation.update.code;
      final isLookup = txn.operation == CacheTransactionOperation.lookup.code;
      final isInvalidate =
          txn.operation == CacheTransactionOperation.invalidate.code;
      if (!isFill &&
          !isUpdate &&
          !isLookup &&
          !isInvalidate &&
          !readThrough &&
          !writeAllocate) {
        finish(txn, CacheTransactionStatus.error.code);
        return;
      }
      if (!hit && !isFill && !readThrough && !writeAllocate) {
        finish(txn, CacheTransactionStatus.miss.code);
        return;
      }
      if (hit && (isLookup || readThrough)) {
        this.replacement.access(set, hitWay);
        finish(txn, CacheTransactionStatus.hit.code, old!.data, old.metadata);
        return;
      }
      final fetched = !hit && (readThrough || writeAllocate)
          ? backingStore.read(txn.address)
          : null;
      final beforeData = old?.data ?? fetched?.data;
      final beforeMetadata = old?.metadata ?? fetched?.metadata;
      var way = hitWay;
      if (!hit) {
        way = _selectWay(set, ways);
        if (way < 0 || way >= waysPerSet) {
          throw StateError('Replacement policy selected an invalid way.');
        }
      }
      final victim = isInvalidate
          ? old
          : !hit
              ? ways[way]
              : null;
      txn.pending = _PendingCommit(
          way: way,
          hit: hit,
          beforeData: beforeData,
          beforeMetadata: beforeMetadata);
      if (victim == null) {
        commit(txn);
      } else {
        txn
          ..eviction = victim
          ..evictionCause = isInvalidate
              ? CacheTransactionEvictionCause.invalidation.code
              : CacheTransactionEvictionCause.replacement.code;
        evictionOffers[txn.port].add(txn);
      }
    }

    localClk.posedge.listen((_) {
      final resetValue = localReset.previousValue!;
      if (!resetValue.isValid) {
        throw StateError('Behavioral cache sampled an unknown reset.');
      }
      if (resetValue == LogicValue.one) {
        transactions.clear();
        for (final offers in evictionOffers) {
          offers.clear();
        }
        _resetLines();
        this.replacement.reset();
        _cycle = BigInt.zero;
        refresh();
        return;
      }
      if (_cycle == _cacheMaxCycle) {
        throw StateError('Behavioral cache cycle counter overflow.');
      }
      _cycle += BigInt.one;
      for (final (index, port) in localPorts.indexed) {
        final responseValid = port.responses.valid.previousValue!;
        final responseReady = port.responses.ready.previousValue!;
        if (responseValid == LogicValue.one && !responseReady.isValid) {
          throw StateError('Behavioral cache sampled unknown response ready.');
        }
        if (responseValid == LogicValue.one &&
            responseReady == LogicValue.one) {
          final txn = transactions.firstWhere((txn) => txn.port == index);
          transactions.remove(txn);
        }
        final evictionValid = port.evictions.valid.previousValue!;
        final evictionReady = port.evictions.ready.previousValue!;
        if (evictionValid == LogicValue.one && !evictionReady.isValid) {
          throw StateError('Behavioral cache sampled unknown eviction ready.');
        }
        if (evictionValid == LogicValue.one &&
            evictionReady == LogicValue.one) {
          final txn = evictionOffers[index].removeAt(0);
          final victim = txn.eviction!;
          backingStore.write(victim.address,
              data: victim.data, metadata: victim.metadata);
          txn.eviction = null;
          commit(txn);
        }
      }
      for (final (index, port) in localPorts.indexed) {
        final valid = port.requests.valid.previousValue!;
        final ready = port.requests.ready.previousValue!;
        if (!valid.isValid || (valid == LogicValue.one && !ready.isValid)) {
          throw StateError('Behavioral cache sampled unknown request control.');
        }
        if (valid != LogicValue.one || ready != LogicValue.one) {
          continue;
        }
        final input = port.requests.data;
        final operation = bits(input.operation, previous: true);
        final address = bits(input.address, previous: true);
        final token = bits(input.token, previous: true);
        if (!operation.isValid || !address.isValid || !token.isValid) {
          throw StateError('Behavioral cache requires known operation, address '
              'and token at request acceptance.');
        }
        if (_cycle > _cacheMaxCycle - BigInt.from(operationLatency)) {
          throw StateError('Behavioral cache operation eligibility overflow.');
        }
        transactions.add(_Transaction(
          port: index,
          operation:
              operation.toBigInt() <= BigInt.from(5) ? operation.toInt() : -1,
          address: address.toBigInt(),
          token: token,
          data: bits(input.data, previous: true),
          mask: bits(input.writeMask, previous: true),
          metadata: bits(input.lineMetadata, previous: true),
          context: bits(input.context, previous: true),
          eligibleCycle: _cycle + BigInt.from(operationLatency),
        ));
      }
      var begun = 0;
      final blockedSets = <int>{};
      for (final txn in transactions) {
        if (txn.complete) {
          continue;
        }
        final set = setOf(txn.address);
        if (blockedSets.contains(set)) {
          continue;
        }
        if (txn.eviction != null ||
            txn.eligibleCycle > _cycle ||
            begun == operationsPerCycle) {
          blockedSets.add(set);
          continue;
        }
        begin(txn);
        begun++;
        if (!txn.complete) {
          blockedSets.add(set);
        }
      }
      refresh();
    });
    for (final port in localPorts) {
      port.requests.valid.glitch.listen((_) => refresh());
      port.requests.data.token.glitch.listen((_) => refresh());
    }
    localReset.glitch.listen((_) => refresh());
    _refresh = refresh;
    Simulator.injectAction(refresh);
  }

  /// Inspects a resident block without changing replacement state.
  CacheModelBlock? peek(BigInt address) {
    backingStore._validateAddress(address);
    final set = (address % BigInt.from(setCount)).toInt();
    final ways = _lines[set];
    final way = ways.findAddress(address);
    final line = way < 0 ? null : ways[way];
    return line == null ? null : (data: line.data, metadata: line.metadata);
  }

  /// Replaces or inserts raw resident state without issuing an eviction.
  ///
  /// The cache must have no outstanding transactions. Inserting a new block
  /// into a full set is rejected rather than silently discarding a line.
  void poke(BigInt address,
      {required LogicValue data, required LogicValue metadata}) {
    backingStore._validateAddress(address);
    if (_transactions.isNotEmpty || (_serialized?.busy ?? false)) {
      throw StateError('Raw cache writes require no outstanding transactions.');
    }
    if (data.width != backingStore.dataWidth ||
        metadata.width != backingStore.metadataWidth) {
      throw ArgumentError('Cache block widths do not match.');
    }
    final set = (address % BigInt.from(setCount)).toInt();
    final ways = _lines[set];
    var way = ways.findAddress(address);
    if (way < 0) {
      way = ways.firstFreeFrom(0) ?? -1;
      if (way < 0) {
        throw StateError('Raw cache insertion requires an invalid way.');
      }
    }
    ways[way] = _Line(
        address, normalizeStoredValue(data), normalizeStoredValue(metadata));
  }

  /// Captures the cache, backing store, replacement and in-flight transactions.
  ///
  /// External channel peers and already transferred events are not rolled
  /// back. Custom replacement policies must implement
  /// [SnapshotableCacheModelReplacement].
  CacheModelImage snapshot() {
    final policy = replacement;
    if (policy is! SnapshotableCacheModelReplacement) {
      throw UnsupportedError('Replacement policy does not support snapshots.');
    }
    if (backingStore.runtimeType != CacheModelBackingStore) {
      throw UnsupportedError('Custom backing stores cannot be snapshotted.');
    }
    final indices = {
      for (final (index, txn) in _transactions.indexed) txn: index,
    };
    return CacheModelImage._(
      configuration: _configuration,
      portSchemas: [
        for (final schema in _portSchemas) cloneTypedPayload(schema)
      ],
      replacementType: policy.runtimeType,
      replacementState:
          (policy as SnapshotableCacheModelReplacement).snapshotReplacement(),
      lines: _lines,
      transactions: _transactions,
      evictionOffers: [
        for (final offers in _evictionOffers)
          [for (final txn in offers) indices[txn]!],
      ],
      cycle: _cycle,
      backing: backingStore.snapshot(),
      serializedRegisters: _serialized?.encodeRegisters(),
    );
  }

  /// Encodes complete state for compatible Dart instances or backends.
  ///
  /// Only the built-in round-robin policy and backing store are supported.
  /// The simulator must be settled, and external channel state is excluded.
  /// JSON is the default; [CacheExecutionImageFormat.stream] is shared with
  /// generated Verilog and SystemC models.
  String portableExecutionImage({
    CacheExecutionImageFormat format = CacheExecutionImageFormat.json,
  }) {
    final json = _encodeCacheImage(this);
    return format == CacheExecutionImageFormat.json
        ? json
        : _cacheJsonToStream(json);
  }

  /// Restores a validated portable image at a matching settled clock phase.
  ///
  /// Callers must also restore or coordinate external channel peers.
  void restorePortableExecutionImage(String text) => _decodeCacheImage(
      this,
      text.trimLeft().startsWith('RHCL_CACHE_EXEC_V2')
          ? _cacheStreamToJson(this, text)
          : text);

  /// Atomically restores a compatible full image.
  ///
  /// Callers must also restore or coordinate external channel peers.
  void restore(CacheModelImage image) {
    final policy = replacement;
    if (policy is! SnapshotableCacheModelReplacement) {
      throw UnsupportedError('Replacement policy does not support snapshots.');
    }
    if (backingStore.runtimeType != CacheModelBackingStore) {
      throw UnsupportedError('Custom backing stores cannot be restored.');
    }
    if (image._configuration != _configuration ||
        !samePayloadSchemas(image._portSchemas, _portSchemas) ||
        image._replacementType != policy.runtimeType) {
      throw ArgumentError('Cache image configuration does not match.');
    }
    backingStore._validateImage(image.backing);
    final commitRegisters = _serialized?.decodeRegisters(
        image._serializedRegisters ??
            (throw ArgumentError('Cache image has no serialized state.')));
    final snapshotPolicy = policy as SnapshotableCacheModelReplacement;
    final restored = [for (final txn in image._transactions) txn.copy()];
    snapshotPolicy
      ..validateSnapshot(image._replacementState)
      ..restoreSnapshot(image._replacementState);
    backingStore.load(image.backing, replace: true);
    for (final (index, ways) in image._lines.indexed) {
      _lines[index].setAll(0, ways);
    }
    _transactions
      ..clear()
      ..addAll(restored);
    for (final (index, offers) in image._evictionOffers.indexed) {
      _evictionOffers[index]
        ..clear()
        ..addAll(offers.map((txn) => restored[txn]));
    }
    _cycle = image._cycle;
    commitRegisters?.call();
    _refresh();
  }
}

String _timingSuffix(
        CacheModelTiming timing, int dataReadLatency, int backingReadLatency) =>
    timing == CacheModelTiming.serialized
        ? 'SER_D${dataReadLatency}_B${backingReadLatency}_'
        : '';
