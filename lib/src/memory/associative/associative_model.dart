// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// associative_model.dart
// Clock-stepped associative memory reference model.
//
// 2026 November 7
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/memory/associative/associative_memory.dart';
import 'package:rohd_hcl/src/memory/associative/associative_memory_contract.dart';
import 'package:rohd_hcl/src/memory/associative/associative_model_regions.dart';
import 'package:rohd_hcl/src/memory/associative/associative_model_systemc.dart';
import 'package:rohd_hcl/src/memory/associative/parallel_associative_memory_model_systemc.dart';
import 'package:rohd_hcl/src/memory/associative/parallel_associative_memory_model_verilog.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';
import 'package:rohd_hcl/src/memory/behavioral/memory_state_access.dart';
import 'package:rohd_hcl/src/memory/behavioral/memory_value_codec.dart';
import 'package:rohd_hcl/src/memory/state/state_transactions.dart';
import 'package:rohd_hcl/src/memory/state/stored_value.dart';
import 'package:rohd_hcl/src/models/sparse_memory_storage.dart';

/// Legacy name for [AssociativeModelEntry].
@Deprecated('Use AssociativeModelEntry instead.')
typedef AssociativeSoftwareEntry = AssociativeModelEntry;

/// Legacy name for [AssociativeModelUpdate].
@Deprecated('Use AssociativeModelUpdate instead.')
typedef AssociativeSoftwareUpdate = AssociativeModelUpdate;

/// Legacy name for [AssociativeModelLookup].
@Deprecated('Use AssociativeModelLookup instead.')
typedef AssociativeSoftwareLookup = AssociativeModelLookup;

/// Legacy name for [AssociativeModelResult].
@Deprecated('Use AssociativeModelResult instead.')
typedef AssociativeSoftwareResult = AssociativeModelResult;

/// Legacy name for [AssociativeModelMatcher].
@Deprecated('Use AssociativeModelMatcher instead.')
typedef AssociativeSoftwareMatcher = AssociativeModelMatcher;

/// Legacy name for [AssociativeModelState].
@Deprecated('Use AssociativeModelState instead.')
typedef AssociativeSoftwareState = AssociativeModelState;

/// Legacy name for [AssociativeModelExecutionImage].
@Deprecated('Use AssociativeModelExecutionImage instead.')
typedef AssociativeSoftwareExecutionImage = AssociativeModelExecutionImage;

/// Legacy name for [AssociativeModel].
@Deprecated('Use AssociativeModel instead.')
typedef AssociativeSoftwareModel = AssociativeModel;

/// Legacy name for [ParallelAssociativeMemoryModel].
@Deprecated('Use ParallelAssociativeMemoryModel instead.')
typedef BehavioralParallelAssociativeMemory = ParallelAssociativeMemoryModel;

/// One indexed associative entry. Validity may be 0, 1, or unknown.
typedef AssociativeModelEntry = ({LogicValue key, LogicValue valid});

/// A sampled update. A null update means its port is disabled.
class AssociativeModelUpdate {
  /// Entry to update.
  final int index;

  /// Key to store.
  final LogicValue key;

  /// Validity to store.
  final LogicValue valid;

  /// Creates an update request.
  const AssociativeModelUpdate(
      {required this.index, required this.key, required this.valid});
}

/// A sampled lookup. A null lookup means its port is disabled.
class AssociativeModelLookup {
  /// Query key.
  final LogicValue key;

  /// Query mask, required only for masked matching.
  final LogicValue? mask;

  /// Context passed to a context-qualified matcher.
  final LogicValue? context;

  /// Creates a lookup request.
  const AssociativeModelLookup({required this.key, this.mask, this.context});
}

/// Result of a sampled lookup, including its entire match vector.
typedef AssociativeModelResult = ({
  LogicValue hit,
  LogicValue index,
  LogicValue matchVector,
});

/// A pure, stateless implementation-defined comparison.
///
/// The returned value must be one bit wide. A provider with external mutable
/// state cannot be replayed by this model's snapshots.
typedef AssociativeModelMatcher = LogicValue Function(
    {required AssociativeModelLookup lookup,
    required LogicValue storedKey,
    required int index});

/// Detached raw associative state. Entries omitted during load are unchanged,
/// or reset when `replace` is requested.
class AssociativeModelState {
  /// Key width.
  final int keyWidth;

  /// Number of entries.
  final int entryCount;

  /// Indexed entries.
  final Map<int, AssociativeModelEntry> entries;

  /// Creates an immutable raw-state image.
  AssociativeModelState(
      {required this.keyWidth,
      required this.entryCount,
      required Map<int, AssociativeModelEntry> entries})
      : entries = Map.unmodifiable(entries);

  /// Encodes a complete storage image, without execution or external state.
  String toPortableString() {
    if (keyWidth <= 0 || entryCount <= 0 || entries.length != entryCount) {
      throw StateError('A portable associative image must be complete.');
    }
    final result =
        StringBuffer('RHCL_ASSOC_STORAGE_V1 $keyWidth $entryCount\n');
    for (var index = 0; index < entryCount; index++) {
      final entry = entries[index];
      if (entry == null ||
          entry.key.width != keyWidth ||
          entry.valid.width != 1) {
        throw StateError('Invalid associative image entry.');
      }
      final key = MemoryValueCodec.binary(entry.key);
      final valid = MemoryValueCodec.binary(entry.valid);
      if (key.contains('z') || valid.contains('z')) {
        throw StateError('Stored associative images cannot contain Z.');
      }
      result.writeln('$valid $key');
    }
    return result.toString();
  }

  /// Decodes a complete image with the expected storage geometry.
  factory AssociativeModelState.fromPortableString(String text,
      {required int keyWidth, required int entryCount}) {
    if (keyWidth <= 0 || entryCount <= 0) {
      throw ArgumentError('Associative image geometry must be positive.');
    }
    final tokens = text.trim().split(RegExp(r'\s+'));
    if (tokens.length != 3 + entryCount * 2 ||
        tokens[0] != 'RHCL_ASSOC_STORAGE_V1' ||
        tokens[1] != '$keyWidth' ||
        tokens[2] != '$entryCount') {
      throw const FormatException('Invalid associative storage image header.');
    }
    final entries = <int, AssociativeModelEntry>{};
    for (var index = 0; index < entryCount; index++) {
      final valid = tokens[3 + index * 2];
      final key = tokens[4 + index * 2];
      if (valid.length != 1 ||
          key.length != keyWidth ||
          !RegExp(r'^[01xX]+$').hasMatch(valid) ||
          !RegExp(r'^[01xX]+$').hasMatch(key)) {
        throw const FormatException('Invalid associative storage image entry.');
      }
      entries[index] = (
        valid: LogicValue.ofString(valid.toLowerCase()),
        key: LogicValue.ofString(key.toLowerCase()),
      );
    }
    return AssociativeModelState(
        keyWidth: keyWidth, entryCount: entryCount, entries: entries);
  }
}

class _PendingUpdate {
  final int due;
  final int port;
  final AssociativeModelUpdate request;
  const _PendingUpdate(this.due, this.port, this.request);
}

class _PendingLookup {
  final int due;
  final int port;
  final AssociativeModelResult result;
  const _PendingLookup(this.due, this.port, this.result);
}

/// Detached execution state, including in-flight updates and lookups.
class AssociativeModelExecutionImage {
  final AssociativeMemoryRequest _configuration;
  final AssociativeModelMatcher? _matcher;
  final List<Logic>? _portSchemas;
  final bool? _parallelResetSeen;
  final AssociativeModelState _state;
  final int _cycle;
  final List<_PendingUpdate> _updates;
  final List<_PendingLookup> _lookups;

  AssociativeModelExecutionImage._(AssociativeModel model,
      {List<Logic>? portSchemas, bool? parallelResetSeen})
      : _configuration = model.configuration,
        _matcher = model.matcher,
        _portSchemas = portSchemas == null
            ? null
            : List.unmodifiable(portSchemas.map(cloneTypedPayload)),
        _parallelResetSeen = parallelResetSeen,
        _state = model.snapshot(),
        _cycle = model._cycle,
        _updates = List.unmodifiable(model._updates),
        _lookups = List.unmodifiable(model._lookups);
}

/// Clock-stepped software model for indexed CAM updates and associative lookup.
///
/// Each call to [step] samples one request per port. An update with latency
/// zero commits on that step; a lookup with latency zero completes on that
/// step. Longer latencies are measured in subsequent calls to [step]. Lookup
/// visibility is relative to updates committing on the same step.
///
/// This API uses null for a disabled request, rather than modeling uncertain
/// enables or indices. Keys, masks, and stored validity retain four-state
/// values. Raw access and snapshots do not capture external callers.
class AssociativeModel
    implements
        MemoryStateAccess<AssociativeModelState>,
        ComponentModel,
        ComponentModelProvider,
        // Preserve compatibility with released model providers.
        // ignore: deprecated_member_use_from_same_package
        BehavioralModelProvider,
        ComponentModelVerilogProvider,
        StateTransactionProvider<AssociativeModelExecutionImage>,
        StateTransactionCapabilityProvider {
  /// Requested geometry and behavior.
  final AssociativeMemoryRequest configuration;

  /// Required pure implementation for context-qualified matching.
  final AssociativeModelMatcher? matcher;

  late final SparseMemoryStorage _storage;
  AssociativeModelEntry? _defaultEntry;
  int _cycle = 0;
  final List<_PendingUpdate> _updates = [];
  final List<_PendingLookup> _lookups = [];

  /// Creates an initially invalid associative memory.
  AssociativeModel(this.configuration, {this.matcher}) {
    configuration.validate();
    if (configuration.lookupUpdatePolicy ==
        AssociativeLookupUpdatePolicy.undefined) {
      throw UnsupportedError('An undefined lookup/update policy cannot be '
          'used as a deterministic software model.');
    }

    if ((configuration.matchMode == AssociativeMatchMode.contextQualified) !=
        (matcher != null)) {
      throw ArgumentError('Context-qualified matching requires exactly one '
          'explicit matcher.');
    }
    _storage = SparseMemoryStorage(
        addrWidth: configuration.indexWidth,
        dataWidth: configuration.keyWidth + 1);
  }

  AssociativeModelEntry _emptyEntry() => (
        key: LogicValue.filled(configuration.keyWidth, LogicValue.zero),
        valid: LogicValue.zero,
      );

  LogicValue _address(int index) =>
      LogicValue.ofInt(index, configuration.indexWidth);

  AssociativeModelEntry _readEntry(int index) {
    final value = _storage.getData(_address(index));
    return value == null
        ? _defaultEntry ?? _emptyEntry()
        : (
            key: value.getRange(0, configuration.keyWidth),
            valid: value[configuration.keyWidth],
          );
  }

  Map<int, AssociativeModelEntry> get _entries => {
        for (final address in _storage.addresses)
          address.toInt(): _readEntry(address.toInt()),
      };

  set _entries(Map<int, AssociativeModelEntry> entries) {
    _storage.loadSymbolicState({
      for (final entry in entries.entries)
        if (entry.value != (_defaultEntry ?? _emptyEntry()))
          _address(entry.key):
              LogicValue.of([entry.value.key, entry.value.valid])
    }, const [], replace: true);
  }

  /// Number of calls to [step] since creation or the last restored snapshot.
  int get cycle => _cycle;

  @override
  late final AssociativeModelDescription description =
      AssociativeModelDescription(configuration);

  @override
  ComponentModel get componentModel => this;

  @override
  @Deprecated('Use componentModel instead.')
  ComponentModel get behavioralModel => componentModel;

  @override
  ComponentModelVerilog get componentModelVerilog => description;

  @override
  String generateSystemC({
    required String className,
    SystemCModelOptions options = const SystemCModelOptions(),
  }) =>
      description.generateSystemC(className: className, options: options);

  @override
  StateTransactionCapabilities get stateTransactionCapabilities =>
      StateTransactionCapabilities.software;

  @override
  late final StateTransactionEndpoint<AssociativeModelExecutionImage>
      stateTransactions = SoftwareStateTransactionAdapter(
          snapshot: snapshotExecution, restore: restoreExecution);

  void _validateEntry(int index, AssociativeModelEntry entry) {
    if (index < 0 || index >= configuration.entryCount) {
      throw RangeError.range(index, 0, configuration.entryCount - 1, 'index');
    }
    if (entry.key.width != configuration.keyWidth || entry.valid.width != 1) {
      throw ArgumentError('Associative entry widths do not match.');
    }
  }

  void _validateDuplicates(Map<int, AssociativeModelEntry> entries) {
    if (configuration.duplicateKeyPolicy ==
        AssociativeDuplicateKeyPolicy.allow) {
      return;
    }
    final indices = [
      for (final entry in entries.entries)
        if (entry.value.valid != LogicValue.zero) entry.key,
    ]..sort();
    for (var i = 0; i < indices.length; i++) {
      for (var j = i + 1; j < indices.length; j++) {
        final first = entries[indices[i]]!;
        final second = entries[indices[j]]!;
        final possibleDuplicate = first.valid &
            second.valid &
            storedValuesEqual(first.key, second.key);
        if (possibleDuplicate != LogicValue.zero) {
          throw StateError('Entries ${indices[i]} and ${indices[j]} '
              'may contain duplicate keys.');
        }
      }
    }
  }

  /// Reads key and validity without applying lookup semantics.
  AssociativeModelEntry entry(int index) {
    if (index < 0 || index >= configuration.entryCount) {
      throw RangeError.range(index, 0, configuration.entryCount - 1, 'index');
    }
    return _readEntry(index);
  }

  /// Reads a key, or null when the entry is definitely invalid.
  @override
  LogicValue? peek(int address) {
    final value = entry(address);
    return value.valid == LogicValue.zero ? null : value.key;
  }

  @override
  LogicValue? peekBigInt(BigInt address) {
    if (address.isNegative ||
        address >= BigInt.from(configuration.entryCount)) {
      throw RangeError('Address $address is outside associative storage.');
    }
    return peek(address.toInt());
  }

  /// Writes a valid key without architectural update timing.
  @override
  void poke(int address, LogicValue value) =>
      writeEntry(address, key: value, valid: LogicValue.one);

  @override
  void pokeBigInt(BigInt address, LogicValue value) {
    if (address.isNegative ||
        address >= BigInt.from(configuration.entryCount)) {
      throw RangeError('Address $address is outside associative storage.');
    }
    poke(address.toInt(), value);
  }

  /// Writes raw key and validity, atomically validating duplicate policy.
  void writeEntry(int index,
      {required LogicValue key, required LogicValue valid}) {
    if (_updates.isNotEmpty) {
      throw StateError('Raw writes require pending updates to be drained.');
    }
    final value =
        (key: normalizeStoredValue(key), valid: normalizeStoredValue(valid));
    _validateEntry(index, value);
    final next = Map<int, AssociativeModelEntry>.of(_entries)..[index] = value;
    _validateDuplicates(next);
    _entries = next;
  }

  @override
  AssociativeModelState snapshot() => AssociativeModelState(
        keyWidth: configuration.keyWidth,
        entryCount: configuration.entryCount,
        entries: {
          for (var i = 0; i < configuration.entryCount; i++) i: _readEntry(i),
        },
      );

  @override
  void load(AssociativeModelState image, {bool replace = false}) {
    if (_updates.isNotEmpty) {
      throw StateError('Raw loads require pending updates to be drained.');
    }
    _load(image, replace: replace);
  }

  void _load(AssociativeModelState image, {required bool replace}) {
    if (image.keyWidth != configuration.keyWidth ||
        image.entryCount != configuration.entryCount) {
      throw ArgumentError('Associative image geometry does not match.');
    }
    final next = replace ? <int, AssociativeModelEntry>{} : _entries;
    for (final item in image.entries.entries) {
      _validateEntry(item.key, item.value);
      next[item.key] = (
        key: normalizeStoredValue(item.value.key),
        valid: normalizeStoredValue(item.value.valid),
      );
    }
    _validateDuplicates(next);
    if (replace) {
      _defaultEntry = null;
      _storage.reset();
    }
    for (final item in image.entries.entries) {
      final value = next[item.key]!;
      _storage.setData(
          _address(item.key), LogicValue.of([value.key, value.valid]));
    }
  }

  /// Invalidates all entries and cancels in-flight work.
  void reset() {
    if (configuration.requiredResetBehavior ==
        AssociativeMemoryResetBehavior.none) {
      throw UnsupportedError(
          'This configuration does not specify reset behavior.');
    }
    _storage.reset();
    _defaultEntry = null;
    _updates.clear();
    _lookups.clear();
  }

  void _validateLookup(AssociativeModelLookup request) {
    if (request.key.width != configuration.keyWidth) {
      throw ArgumentError('Lookup key width does not match.');
    }
    switch (configuration.matchMode) {
      case AssociativeMatchMode.exact:
        if (request.mask != null || request.context != null) {
          throw ArgumentError(
              'Exact lookup does not accept a mask or context.');
        }
      case AssociativeMatchMode.masked:
        if (request.mask?.width != configuration.keyWidth ||
            request.context != null) {
          throw ArgumentError('Masked lookup requires a key-width mask.');
        }
      case AssociativeMatchMode.contextQualified:
        if (request.context == null || request.mask != null) {
          throw ArgumentError('Context-qualified lookup requires context.');
        }
    }
  }

  LogicValue _mux(LogicValue select, LogicValue yes, LogicValue no) =>
      selectLogicValue(select, yes, no);

  Map<int, AssociativeModelEntry> _applyUpdates(
      Map<int, AssociativeModelEntry> entries,
      Iterable<_PendingUpdate> updates) {
    final byIndex = <int, _PendingUpdate>{};
    for (final update in updates) {
      final existing = byIndex[update.request.index];
      if (existing != null) {
        switch (configuration.updateCollisionPolicy) {
          case AssociativeUpdateCollisionPolicy.disallow:
            throw StateError(
                'Multiple updates target entry ${update.request.index}.');
          case AssociativeUpdateCollisionPolicy.lowestPortWins:
            if (existing.port < update.port) {
              continue;
            }
          case AssociativeUpdateCollisionPolicy.highestPortWins:
            if (existing.port > update.port) {
              continue;
            }
        }
      }
      byIndex[update.request.index] = update;
    }
    final next = Map<int, AssociativeModelEntry>.of(entries);
    for (final update in byIndex.values) {
      next[update.request.index] =
          (key: update.request.key, valid: update.request.valid);
    }
    _validateDuplicates(next);
    return next;
  }

  AssociativeModelResult _lookup(
      AssociativeModelLookup lookup, Map<int, AssociativeModelEntry> entries,
      {bool includeMatchVector = true}) {
    if (configuration.matchMode == AssociativeMatchMode.contextQualified) {
      return _lookupContext(lookup, entries);
    }
    final regions = <AssociativeMatchRegion>[];
    void add(LogicValue pattern, AssociativeModelEntry stored) {
      if (stored.valid == LogicValue.zero) {
        return;
      }
      final equal = configuration.matchMode == AssociativeMatchMode.exact
          ? storedValuesEqual(lookup.key, stored.key)
          : storedValuesEqual(
              lookup.key & lookup.mask!, stored.key & lookup.mask!);
      regions.add((pattern: pattern, match: stored.valid & equal));
    }

    for (final entry in entries.entries) {
      add(_address(entry.key), entry.value);
    }
    if (_defaultEntry != null || _storage.uncertainWrites.isNotEmpty) {
      final fallback = _defaultEntry ?? _emptyEntry();
      for (final region in _storage.implicitWordRegions(
          pattern: LogicValue.filled(configuration.indexWidth, LogicValue.x),
          entryCount: configuration.entryCount,
          fallback: LogicValue.of([fallback.key, fallback.valid]))) {
        add(region.pattern, (
          key: region.value.getRange(0, configuration.keyWidth),
          valid: region.value[configuration.keyWidth],
        ));
      }
    }
    final selection = associativeRegionSelection(regions,
        entryCount: configuration.entryCount,
        indexWidth: max(1, (configuration.entryCount - 1).bitLength),
        highest: configuration.matchSelection ==
            AssociativeMatchSelection.highestIndex);
    var vector = includeMatchVector
        ? LogicValue.filled(configuration.entryCount, LogicValue.zero)
        : LogicValue.zero;
    if (includeMatchVector) {
      for (final region in regions) {
        if (region.match == LogicValue.zero) {
          continue;
        }
        for (final index in associativeRegionIndices(
            region.pattern, configuration.entryCount)) {
          vector = vector.withSet(index, region.match);
        }
      }
    }
    return (
      hit: selection.hit,
      index: _mux(
          selection.hit,
          selection.index.zeroExtend(configuration.indexWidth),
          LogicValue.filled(configuration.indexWidth, LogicValue.zero)),
      matchVector: vector,
    );
  }

  AssociativeModelResult _lookupContext(
      AssociativeModelLookup lookup, Map<int, AssociativeModelEntry> entries) {
    final matches = <int, LogicValue>{};
    final indices = entries.keys.toList()..sort();
    var vector = LogicValue.filled(configuration.entryCount, LogicValue.zero);
    for (final index in indices) {
      final stored = entries[index]!;
      if (stored.valid == LogicValue.zero) {
        continue;
      }
      final equal = switch (configuration.matchMode) {
        AssociativeMatchMode.exact => storedValuesEqual(lookup.key, stored.key),
        AssociativeMatchMode.masked => storedValuesEqual(
            lookup.key & lookup.mask!, stored.key & lookup.mask!),
        AssociativeMatchMode.contextQualified =>
          matcher!(lookup: lookup, storedKey: stored.key, index: index),
      };
      if (equal.width != 1) {
        throw StateError('Associative matcher must return one bit.');
      }
      final match = stored.valid & equal;
      matches[index] = match;
      vector = vector.withSet(index, match);
    }
    final indexWidth = max(1, (configuration.entryCount - 1).bitLength);
    var found = LogicValue.zero;
    var selected = LogicValue.filled(indexWidth, LogicValue.zero);
    for (final i in matches.keys) {
      final candidate = LogicValue.ofInt(i, indexWidth);
      final preferred =
          configuration.matchSelection == AssociativeMatchSelection.lowestIndex
              ? candidate < selected
              : candidate > selected;
      final choose = matches[i]! & (~found | preferred);
      selected = _mux(choose, candidate, selected);
      found |= matches[i]!;
    }
    final extended = LogicValue.of([
      selected,
      if (configuration.indexWidth > indexWidth)
        LogicValue.filled(
            configuration.indexWidth - indexWidth, LogicValue.zero),
    ]);
    return (
      hit: vector.or(),
      index: _mux(vector.or(), extended,
          LogicValue.filled(configuration.indexWidth, LogicValue.zero)),
      matchVector: vector,
    );
  }

  /// Samples requests and returns completions due on this step, by port.
  ///
  /// Validation and matching complete before any state is changed.
  List<AssociativeModelResult?> step({
    required List<AssociativeModelLookup?> lookups,
    required List<AssociativeModelUpdate?> updates,
  }) {
    if (lookups.length != configuration.lookupPortCount ||
        updates.length != configuration.updatePortCount) {
      throw ArgumentError('Request counts do not match configured ports.');
    }
    lookups.nonNulls.forEach(_validateLookup);
    final newUpdates = <_PendingUpdate>[];
    for (var port = 0; port < updates.length; port++) {
      final update = updates[port];
      if (update == null) {
        continue;
      }
      _validateEntry(update.index, (key: update.key, valid: update.valid));
      newUpdates.add(_PendingUpdate(
          _cycle + configuration.updateLatency,
          port,
          AssociativeModelUpdate(
              index: update.index,
              key: normalizeStoredValue(update.key),
              valid: normalizeStoredValue(update.valid))));
    }
    final allUpdates = [..._updates, ...newUpdates];
    final current = _entries;
    final dueUpdates =
        allUpdates.where((update) => update.due == _cycle).toList();
    final next = _applyUpdates(current, dueUpdates);
    var projected = next;
    final futureCycles = allUpdates
        .where((update) => update.due > _cycle)
        .map((update) => update.due)
        .toSet()
        .toList()
      ..sort();
    for (final due in futureCycles) {
      projected = _applyUpdates(
          projected, allUpdates.where((update) => update.due == due));
    }
    final lookupState = configuration.lookupUpdatePolicy ==
            AssociativeLookupUpdatePolicy.lookupBeforeUpdate
        ? current
        : next;
    final newLookups = <_PendingLookup>[];
    for (var port = 0; port < lookups.length; port++) {
      final lookup = lookups[port];
      if (lookup != null) {
        newLookups.add(_PendingLookup(_cycle + configuration.lookupLatency,
            port, _lookup(lookup, lookupState)));
      }
    }
    final dueLookups =
        [..._lookups, ...newLookups].where((lookup) => lookup.due == _cycle);
    final completed = List<AssociativeModelResult?>.filled(
        configuration.lookupPortCount, null);
    for (final lookup in dueLookups) {
      completed[lookup.port] = lookup.result;
    }
    if (dueUpdates.isNotEmpty) {
      _entries = next;
    }
    _updates
      ..removeWhere((update) => update.due == _cycle)
      ..addAll(newUpdates.where((update) => update.due != _cycle));
    _lookups
      ..removeWhere((lookup) => lookup.due == _cycle)
      ..addAll(newLookups.where((lookup) => lookup.due != _cycle));
    _cycle++;
    return List.unmodifiable(completed);
  }

  /// Captures raw state and all in-flight operations.
  // ignore: use_to_and_as_if_applicable
  AssociativeModelExecutionImage snapshotExecution() =>
      AssociativeModelExecutionImage._(this);

  /// Atomically restores an execution image from a compatible configuration.
  void restoreExecution(AssociativeModelExecutionImage image) =>
      _restoreExecution(image);

  void _restoreExecution(AssociativeModelExecutionImage image,
      {List<Logic>? portSchemas}) {
    final other = image._configuration;
    final current = configuration;
    if ((image._portSchemas == null) != (portSchemas == null) ||
        (image._portSchemas != null &&
            !samePayloadSchemas(image._portSchemas!, portSchemas!)) ||
        other.keyWidth != current.keyWidth ||
        other.indexWidth != current.indexWidth ||
        other.entryCount != current.entryCount ||
        other.updatePortCount != current.updatePortCount ||
        other.lookupPortCount != current.lookupPortCount ||
        other.lookupLatency != current.lookupLatency ||
        other.updateLatency != current.updateLatency ||
        other.duplicateKeyPolicy != current.duplicateKeyPolicy ||
        other.matchSelection != current.matchSelection ||
        other.matchMode != current.matchMode ||
        other.resultShape != current.resultShape ||
        other.lookupUpdatePolicy != current.lookupUpdatePolicy ||
        other.updateCollisionPolicy != current.updateCollisionPolicy ||
        other.requiredResetBehavior != current.requiredResetBehavior ||
        other.requiredResetTiming != current.requiredResetTiming ||
        !identical(image._matcher, matcher)) {
      throw ArgumentError('Associative execution image configuration differs.');
    }
    _load(image._state, replace: true);
    _cycle = image._cycle;
    _updates
      ..clear()
      ..addAll(image._updates);
    _lookups
      ..clear()
      ..addAll(image._lookups);
  }
}

/// Software equivalent of the combinational-lookup parallel-flop memory.
///
/// Lookup, validity and indexed side-read outputs react combinationally.
/// Updates and synchronous reset are sampled on the rising edge.
class ParallelAssociativeMemoryModel extends AssociativeMemory
    with
        SystemVerilog
    implements
        AssociativeIndexedSideReadProvider,
        AssociativeMultiIndexedSideReadProvider,
        AssociativeValidityMaskProvider,
        ComponentModel,
        ComponentModelVerilog,
        ComponentModelProvider,
        // Preserve compatibility with released model providers.
        // ignore: deprecated_member_use_from_same_package
        BehavioralModelProvider,
        StateTransactionProvider<AssociativeModelExecutionImage>,
        StateTransactionCapabilityProvider {
  /// Whether validity tracking outputs are present.
  final bool enableValidTracking;
  final List<AssociativeIndexedSideReadRequest> _sideReads;
  final List<Logic> _sideIndices = [];
  late final AssociativeModel _model;
  late final void Function() _refresh;
  bool? _resetSeen = false;

  @override
  late final ParallelAssociativeMemoryModelDescription description;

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
  String generateModelSystemVerilog({required String moduleName}) =>
      generateParallelAssociativeMemoryModelVerilog(description, moduleName);

  @override
  // Retain the packed provider interface for existing consumers.
  // Preserve compatibility with released model providers.
  // ignore: deprecated_member_use_from_same_package
  final List<AssociativeIndexedSideReadResponse> sideReadResponses;

  @override
  // Retain the packed provider interface for existing consumers.
  // Preserve compatibility with released model providers.
  // ignore: deprecated_member_use_from_same_package
  AssociativeIndexedSideReadResponse? get sideReadResponse =>
      sideReadResponses.isEmpty ? null : sideReadResponses.first;

  @override
  Logic? get validMask => enableValidTracking ? output('valid_mask') : null;

  /// The number of valid entries, if validity tracking is enabled.
  Logic? get validCount => enableValidTracking ? output('valid_count') : null;

  /// Whether all entries are valid, if validity tracking is enabled.
  Logic? get full => enableValidTracking ? output('full') : null;

  /// Whether all entries are invalid, if validity tracking is enabled.
  Logic? get empty => enableValidTracking ? output('empty') : null;

  @override
  StateTransactionCapabilities get stateTransactionCapabilities =>
      StateTransactionCapabilities.software;

  @override
  late final StateTransactionEndpoint<AssociativeModelExecutionImage>
      stateTransactions =
      SoftwareStateTransactionAdapter(snapshot: snapshot, restore: restore);

  /// Creates a simulation-only implementation of the parallel RTL contract.
  ///
  /// `updates` and `lookups` are deprecated former names of [updatePorts]
  /// and [lookupPorts].
  ParallelAssociativeMemoryModel({
    required super.clk,
    required super.reset,
    required super.entryCount,
    required super.contract,
    super.updatePorts,
    super.lookupPorts,
    this.enableValidTracking = false,
    List<AssociativeIndexedSideReadRequest> sideReadRequests = const [],
    super.name = 'behavioral_parallel_associative_memory',
    @Deprecated('Use updatePorts instead.') super.updates,
    @Deprecated('Use lookupPorts instead.') super.lookups,
  })  : _sideReads = List.unmodifiable(sideReadRequests),
        sideReadResponses = List.unmodifiable([
          for (final _ in sideReadRequests)
            // Retain packed responses on the compatibility provider.
            // Preserve compatibility with released model providers.
            // ignore: deprecated_member_use_from_same_package
            AssociativeIndexedSideReadResponse(
                keyWidth: resolveAssociativePortList(
                        lookupPorts, lookups, 'lookupPorts')
                    .first
                    .keyWidth)
        ]),
        super(definitionName: 'BehavioralParallelAssociativeMemory') {
    if (contract.implementationKind !=
            AssociativeMemoryImplementationKind.simulationOnly ||
        contract.lookupLatency != 0 ||
        contract.updateLatency != 0 ||
        contract.duplicateKeyPolicy != AssociativeDuplicateKeyPolicy.allow ||
        contract.lookupUpdatePolicy !=
            AssociativeLookupUpdatePolicy.lookupAfterUpdate ||
        contract.updateCollisionPolicy ==
            AssociativeUpdateCollisionPolicy.disallow ||
        contract.resetBehavior !=
            AssociativeMemoryResetBehavior.clearValidity ||
        contract.resetTiming != AssociativeMemoryResetTiming.synchronous ||
        _sideReads.any((request) => request.index.width != indexWidth)) {
      throw ArgumentError('The behavioral parallel associative memory requires '
          'the parallel RTL contract.');
    }
    _model = AssociativeModel(AssociativeMemoryRequest(
      keyWidth: keyWidth,
      indexWidth: indexWidth,
      entryCount: entryCount,
      updatePortCount: numUpdates,
      lookupPortCount: numLookups,
      lookupLatency: 0,
      duplicateKeyPolicy: contract.duplicateKeyPolicy,
      matchSelection: contract.matchSelection,
      resultShape: contract.resultShape,
      lookupUpdatePolicy: contract.lookupUpdatePolicy,
      updateCollisionPolicy: contract.updateCollisionPolicy,
      requiredResetBehavior: contract.resetBehavior,
    ));
    description = ParallelAssociativeMemoryModelDescription(
      entryCount: entryCount,
      keyWidth: keyWidth,
      indexWidth: indexWidth,
      updateCount: numUpdates,
      matchVectors: [
        for (final lookup in localLookups) lookup.matchVector != null
      ],
      sideReadCount: _sideReads.length,
      trackValidity: enableValidTracking,
      selection: contract.matchSelection,
      collision: contract.updateCollisionPolicy,
    );
    void makeUnknown() {
      _model._storage.reset();
      _model._defaultEntry = (
        key: LogicValue.filled(keyWidth, LogicValue.x),
        valid: LogicValue.x,
      );
    }

    makeUnknown();

    if (enableValidTracking) {
      addOutput('valid_count', width: (entryCount + 1).log2Ceil);
      addOutput('full');
      addOutput('empty');
      addOutput('valid_mask', width: entryCount);
    }
    for (final (port, request) in _sideReads.indexed) {
      final suffix = port == 0 ? '' : '_$port';
      _sideIndices.add(
          addInput('side_read_index$suffix', request.index, width: indexWidth));
      final key = addOutput('side_read_key$suffix', width: keyWidth);
      final valid = addOutput('side_read_valid$suffix');
      sideReadResponses[port].key <= key;
      sideReadResponses[port].entryValid <= valid;
    }

    void refreshLookup(AssociativeLookupPortInterface lookup) {
      final entries = _model._entries;
      final result = _model._lookup(
          AssociativeModelLookup(key: lookup.key.value), entries,
          includeMatchVector: lookup.matchVector != null);
      final enabledHit = lookup.en.value & result.hit;
      lookup.hit.put(enabledHit);
      lookup.index.put(selectLogicValue(enabledHit, result.index,
          LogicValue.filled(indexWidth, LogicValue.zero)));
      lookup.matchVector?.put(selectLogicValue(lookup.en.value,
          result.matchVector, LogicValue.filled(entryCount, LogicValue.zero)));
    }

    void refreshSide(int port) {
      final value = _sideIndices[port].value;
      final AssociativeModelEntry entry;
      if (!value.isValid) {
        entry = (
          key: LogicValue.filled(keyWidth, LogicValue.x),
          valid: LogicValue.x
        );
      } else if (value.toBigInt() >= BigInt.from(entryCount)) {
        entry = _model._emptyEntry();
      } else {
        entry = _model._readEntry(value.toInt());
      }
      final suffix = port == 0 ? '' : '_$port';
      output('side_read_key$suffix').put(entry.key);
      output('side_read_valid$suffix').put(entry.valid);
    }

    void refresh() {
      if (enableValidTracking) {
        var mask = LogicValue.filled(entryCount, LogicValue.zero);
        final width = (entryCount + 1).log2Ceil;
        var count = LogicValue.filled(width, LogicValue.zero);
        for (var index = 0; index < entryCount; index++) {
          final valid = _model._readEntry(index).valid;
          mask = mask.withSet(index, valid);
          count += valid.zeroExtend(width);
        }
        validCount!.put(count);
        full!.put(mask.and());
        empty!.put(~mask.or());
        validMask!.put(mask);
      }
      localLookups.forEach(refreshLookup);
      for (var port = 0; port < _sideIndices.length; port++) {
        refreshSide(port);
      }
    }

    _refresh = refresh;
    for (final lookup in localLookups) {
      lookup.en.glitch.listen((_) => refreshLookup(lookup));
      lookup.key.glitch.listen((_) => refreshLookup(lookup));
    }
    for (final (port, index) in _sideIndices.indexed) {
      index.glitch.listen((_) => refreshSide(port));
    }
    clk.changed.listen((event) {
      if (!event.previousValue.isValid || !event.newValue.isValid) {
        makeUnknown();
        refresh();
        return;
      }
      if (event.previousValue != LogicValue.zero ||
          event.newValue != LogicValue.one) {
        return;
      }
      final resetValue = reset.previousValue!;
      if (resetValue == LogicValue.one) {
        _resetSeen = true;
        _model.reset();
      } else if (resetValue != LogicValue.zero) {
        makeUnknown();
      } else {
        final ordered = contract.updateCollisionPolicy ==
                AssociativeUpdateCollisionPolicy.lowestPortWins
            ? localUpdates.reversed
            : localUpdates;
        for (final update in ordered) {
          if (update.en.previousValue == LogicValue.zero) {
            continue;
          }
          final updateIndex = update.index.previousValue!;
          if (updateIndex.isValid) {
            if (updateIndex.toBigInt() >= BigInt.from(entryCount)) {
              continue;
            }
            _model._storage.setData(
                updateIndex,
                update.en.previousValue == LogicValue.one
                    ? normalizeStoredValue(LogicValue.of([
                        update.key.previousValue!,
                        update.entryValid.previousValue!
                      ]))
                    : LogicValue.filled(keyWidth + 1, LogicValue.x));
          } else {
            final unknown = LogicValue.filled(keyWidth + 1, LogicValue.x);
            final fallback = _model._defaultEntry ?? _model._emptyEntry();
            _model._storage.writeSimultaneous(SimultaneousMemoryWrite(
                addrWidth: indexWidth,
                entryCount: entryCount,
                fallback: LogicValue.of([fallback.key, fallback.valid]),
                writes: [
                  MemoryWriteTransform(updateIndex,
                      zero: unknown,
                      one: unknown,
                      unknown: unknown,
                      highImpedance: unknown)
                ]));
          }
        }
      }
      refresh();
    });
    Simulator.injectAction(refresh);
  }

  List<Logic>? get _portSchemas {
    final schemas = [
      for (final port in localUpdates) port.key,
      for (final port in localLookups) port.key,
    ];
    return schemas.any(hasDeclaredPayloadShape) ? schemas : null;
  }

  /// Captures the resident entries and declared key schemas for replay.
  AssociativeModelExecutionImage snapshot() =>
      AssociativeModelExecutionImage._(_model,
          portSchemas: _portSchemas, parallelResetSeen: _resetSeen);

  /// Restores a compatible image and refreshes combinational outputs.
  void restore(AssociativeModelExecutionImage image) {
    _model._restoreExecution(image, portSchemas: _portSchemas);
    _resetSeen = image._parallelResetSeen;
    _refresh();
  }

  /// Captures the component's execution state at a settled tick boundary.
  ///
  /// Future events and external inputs are not included. The clock must be
  /// known and unchanged across the boundary.
  String portableExecutionImage() {
    if (Simulator.phase != SimulatorPhase.outOfTick) {
      throw StateError('Associative execution images require a tick boundary.');
    }
    if (!clk.value.isValid || _resetSeen == null) {
      throw StateError(
          'Execution image requires a known clock and reset history.');
    }
    return '${description.portableExecutionIdentity} '
        '${MemoryValueCodec.binary(clk.value)} ${_resetSeen! ? '1' : '0'}\n'
        '${_model.snapshot().toPortableString()}';
  }

  /// Restores a compatible execution image at a settled tick boundary.
  ///
  /// The external clock must match the captured phase. External inputs and
  /// scheduled events remain the caller's responsibility.
  void restorePortableExecutionImage(String text) {
    if (Simulator.phase != SimulatorPhase.outOfTick) {
      throw StateError('Associative execution images require a tick boundary.');
    }
    final tokens = text.trim().split(RegExp(r'\s+'));
    if (tokens.length < 4 ||
        tokens[0] != description.portableExecutionIdentity ||
        (tokens[1] != '0' && tokens[1] != '1') ||
        (tokens[2] != '0' && tokens[2] != '1')) {
      throw const FormatException('Invalid associative execution header.');
    }
    if (!clk.value.isValid || MemoryValueCodec.binary(clk.value) != tokens[1]) {
      throw StateError('Execution image clock does not match.');
    }
    final image = AssociativeModelState.fromPortableString(
        tokens.skip(3).join(' '),
        keyWidth: keyWidth,
        entryCount: entryCount);
    _model.load(image, replace: true);
    _resetSeen = tokens[2] == '1';
    _refresh();
  }

  /// Encodes the resident storage, excluding external and execution state.
  ///
  /// Call at a settled tick boundary without concurrent signal updates.
  String portableStorageImage() {
    if (Simulator.phase != SimulatorPhase.outOfTick) {
      throw StateError('Associative storage images require a tick boundary.');
    }
    return _model.snapshot().toPortableString();
  }

  /// Validates and replaces resident storage from a portable image.
  ///
  /// Call at a settled tick boundary without concurrent signal updates. Clock
  /// state, inputs, simulator events, and downstream listeners are not saved.
  void restorePortableStorageImage(String text) {
    if (Simulator.phase != SimulatorPhase.outOfTick) {
      throw StateError('Associative storage images require a tick boundary.');
    }
    final image = AssociativeModelState.fromPortableString(text,
        keyWidth: keyWidth, entryCount: entryCount);
    _model.load(image, replace: true);
    _refresh();
  }

  @override
  DefinitionGenerationType get generatedDefinitionType =>
      DefinitionGenerationType.custom;

  /// Emits the behavioral Verilog, so enclosing designs simulate this model.
  @override
  String? definitionVerilog(String definitionType) =>
      modelVerilogDefinition(this, definitionType);
}

const _parallelAssociativeModelCapabilities =
    AssociativeMemoryCapabilities.immutable(
  maximumLookupLatency: 0,
  supportedDuplicateKeyPolicies: {AssociativeDuplicateKeyPolicy.allow},
  supportedMatchSelections: {
    AssociativeMatchSelection.lowestIndex,
    AssociativeMatchSelection.highestIndex
  },
  supportedResultShapes: {
    AssociativeResultShape.selectedIndex,
    AssociativeResultShape.matchVectorAndSelectedIndex
  },
  supportedLookupUpdatePolicies: {
    AssociativeLookupUpdatePolicy.lookupAfterUpdate
  },
  supportedUpdateCollisionPolicies: {
    AssociativeUpdateCollisionPolicy.lowestPortWins,
    AssociativeUpdateCollisionPolicy.highestPortWins
  },
  resetBehavior: AssociativeMemoryResetBehavior.clearValidity,
  implementationKind: AssociativeMemoryImplementationKind.simulationOnly,
  sustainsOneLookupPerPortPerCycle: true,
  supportsIndexedSideRead: true,
  maximumIndexedSideReads: null,
  supportsValidityMask: true,
  stateTransactions: StateTransactionCapabilities.software,
);

/// Simulation-only parallel associative storage for cache tag factories.
const parallelAssociativeMemoryModelFunctor = AssociativeMemoryFunctor(
  identity: 'parallelModel',
  capabilities: _parallelAssociativeModelCapabilities,
  build: _buildBehavioralParallel,
  buildMultipleSideReads: _buildBehavioralParallelWithSideReads,
);

/// Legacy name for [parallelAssociativeMemoryModelFunctor].
@Deprecated('Use parallelAssociativeMemoryModelFunctor instead.')
const behavioralParallelAssociativeMemoryFunctor = AssociativeMemoryFunctor(
  identity: 'behavioralParallel',
  capabilities: _parallelAssociativeModelCapabilities,
  build: _buildBehavioralParallel,
  buildMultipleSideReads: _buildBehavioralParallelWithSideReads,
);

AssociativeMemory _buildBehavioralParallel({
  required Logic clk,
  required Logic reset,
  required List<AssociativeUpdatePortInterface> updatePorts,
  required List<AssociativeLookupPortInterface> lookupPorts,
  required AssociativeMemoryRequest request,
  required AssociativeMemoryContract contract,
  required String name,
}) =>
    ParallelAssociativeMemoryModel(
      clk: clk,
      reset: reset,
      updatePorts: updatePorts,
      lookupPorts: lookupPorts,
      entryCount: request.entryCount,
      contract: contract,
      enableValidTracking: request.requiresValidityMask,
      name: name,
    );

AssociativeMemory _buildBehavioralParallelWithSideReads({
  required Logic clk,
  required Logic reset,
  required List<AssociativeUpdatePortInterface> updatePorts,
  required List<AssociativeLookupPortInterface> lookupPorts,
  required List<AssociativeIndexedSideReadRequest> sideReadRequests,
  required AssociativeMemoryRequest request,
  required AssociativeMemoryContract contract,
  required String name,
}) =>
    ParallelAssociativeMemoryModel(
      clk: clk,
      reset: reset,
      updatePorts: updatePorts,
      lookupPorts: lookupPorts,
      entryCount: request.entryCount,
      contract: contract,
      sideReadRequests: sideReadRequests,
      enableValidTracking: request.requiresValidityMask,
      name: name,
    );
