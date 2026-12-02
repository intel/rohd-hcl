// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// associative_memory.dart
// Common role-specific interfaces for associative memories.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/memory/associative/associative_memory_contract.dart';
import 'package:rohd_hcl/src/memory/contracts/memory.dart';

/// Common shape shared by associative update and lookup ports.
/// {@category Memory}
abstract class AssociativePortInterface extends Interface<DataPortGroup> {
  /// Width of each associative key.
  final int keyWidth;

  /// Width of an entry index.
  final int indexWidth;

  /// The key payload carried by this port.
  Logic get key;

  DataPortGroup get _keyGroup;
  bool _suppressKey = false;

  /// Creates a shaped associative-memory port.
  AssociativePortInterface({required this.keyWidth, required this.indexWidth}) {
    if (keyWidth < 1 || indexWidth < 1) {
      throw ArgumentError('Key and index widths must be positive.');
    }
  }

  @override
  Map<String, Logic> getPorts([Iterable<DataPortGroup>? tags]) {
    final ports = super.getPorts(tags);
    return _suppressKey ? (Map<String, Logic>.of(ports)..remove('key')) : ports;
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
    final isInput = inputs?.contains(_keyGroup) ?? false;
    final isOutput = outputs?.contains(_keyGroup) ?? false;
    final isInOut = inOuts?.contains(_keyGroup) ?? false;
    if (isInput || isOutput || isInOut) {
      final source = srcInterface.port('key');
      if (source.width != keyWidth || !_compatibleKeys(key, source)) {
        throw PortTypeException.forIntendedName(
            'key',
            'Associative key layout does not match '
                '${payloadShapeIdentity(key)}.');
      }
      final keyName = uniquify?.call('key') ?? 'key';
      connectTypedPayloadPorts(module,
          name: keyName,
          local: key,
          source: source,
          input: isInput,
          output: isOutput,
          inOut: isInOut);
    }
    _suppressKey = isInput || isOutput || isInOut;
    try {
      super.connectIO(module, srcInterface,
          inputTags: inputs,
          outputTags: outputs,
          inOutTags: inOuts,
          uniquify: uniquify);
    } finally {
      _suppressKey = false;
    }
  }
}

bool _compatibleKeys(Logic left, Logic right) =>
    rohdPayloadsCompatible([left, right]);

/// A port that updates one indexed associative-memory entry.
///
/// When [en] is high, [key] and [entryValid] update the entry selected by
/// [index]. Driving [entryValid] low invalidates that entry.
/// {@category Memory}
class AssociativeUpdatePortInterface extends AssociativePortInterface {
  @override
  DataPortGroup get _keyGroup => DataPortGroup.data;

  /// Enables the update request.
  Logic get en => port('en');

  /// Selects the entry to update.
  Logic get index => port('index');

  /// Key written into the selected entry.
  @override
  Logic get key => port('key');

  /// Valid state written into the selected entry.
  Logic get entryValid => port('entryValid');

  /// Creates an associative-memory update port.
  @Deprecated('Use TypedAssociativeUpdatePortInterface with a key schema '
      '(Logic(width: keyWidth) for packed keys).')
  AssociativeUpdatePortInterface(
      {required super.keyWidth, required super.indexWidth}) {
    _setPorts(Logic.port('key', keyWidth));
  }

  AssociativeUpdatePortInterface._typed(Logic key, {required super.indexWidth})
      : super(keyWidth: key.width) {
    _setPorts(cloneTypedPayload(key, name: 'key'));
  }

  void _setPorts(Logic key) {
    setPorts([
      Logic.port('en'),
      Logic.port('index', indexWidth),
    ], [
      DataPortGroup.control
    ]);
    setPorts([
      key,
      Logic.port('entryValid'),
    ], [
      DataPortGroup.data
    ]);
  }

  /// Makes a copy of this interface with matching configuration.
  @override
  // Preserve the packed constructor for legacy clones.
  // ignore: deprecated_member_use_from_same_package
  AssociativeUpdatePortInterface clone() => AssociativeUpdatePortInterface(
      keyWidth: keyWidth, indexWidth: indexWidth);
}

/// An associative update port preserving a typed key schema.
class TypedAssociativeUpdatePortInterface<T extends Logic>
    extends AssociativeUpdatePortInterface {
  /// Creates an update port whose key has the shape and type of [key].
  TypedAssociativeUpdatePortInterface(T super.key, {required super.indexWidth})
      : super._typed();

  @override
  T get key => super.key as T;

  @override
  TypedAssociativeUpdatePortInterface<T> clone() =>
      TypedAssociativeUpdatePortInterface<T>(key, indexWidth: indexWidth);
}

/// A combinational associative-memory lookup port.
///
/// [en] and [key] form the lookup request. [hit] and [index] return the lookup
/// result. Implementations must drive [index] to zero when [hit] is low.
/// {@category Memory}
class AssociativeLookupPortInterface extends AssociativePortInterface {
  @override
  DataPortGroup get _keyGroup => DataPortGroup.control;

  /// Number of match bits carried by [matchVector], when requested.
  final int? matchEntryCount;

  /// Enables the lookup request.
  Logic get en => port('en');

  /// Key to search for.
  @override
  Logic get key => port('key');

  /// Index selected from the matching entries.
  Logic get index => port('index');

  /// Indicates that a valid matching entry was found.
  Logic get hit => port('hit');

  /// Complete match vector, or `null` when only one index is returned.
  Logic? get matchVector =>
      matchEntryCount == null ? null : port('matchVector');

  /// Creates an associative-memory lookup port.
  @Deprecated('Use TypedAssociativeLookupPortInterface with a key schema '
      '(Logic(width: keyWidth) for packed keys).')
  AssociativeLookupPortInterface(
      {required super.keyWidth,
      required super.indexWidth,
      this.matchEntryCount}) {
    _setPorts(Logic.port('key', keyWidth));
  }

  AssociativeLookupPortInterface._typed(Logic key,
      {required super.indexWidth, this.matchEntryCount})
      : super(keyWidth: key.width) {
    _setPorts(cloneTypedPayload(key, name: 'key'));
  }

  void _setPorts(Logic key) {
    if (matchEntryCount != null && matchEntryCount! < 1) {
      throw ArgumentError.value(
          matchEntryCount, 'matchEntryCount', 'Must be positive when present.');
    }
    setPorts([
      Logic.port('en'),
      key,
    ], [
      DataPortGroup.control
    ]);
    setPorts([
      Logic.port('index', indexWidth),
      Logic.port('hit'),
      if (matchEntryCount != null) Logic.port('matchVector', matchEntryCount!),
    ], [
      DataPortGroup.data
    ]);
  }

  /// Makes a copy of this interface with matching configuration.
  @override
  // Preserve the packed constructor for legacy clones.
  // ignore: deprecated_member_use_from_same_package
  AssociativeLookupPortInterface clone() => AssociativeLookupPortInterface(
      keyWidth: keyWidth,
      indexWidth: indexWidth,
      matchEntryCount: matchEntryCount);
}

/// An associative lookup port preserving a typed key schema.
class TypedAssociativeLookupPortInterface<T extends Logic>
    extends AssociativeLookupPortInterface {
  /// Creates a lookup port whose key has the shape and type of [key].
  TypedAssociativeLookupPortInterface(T super.key,
      {required super.indexWidth, super.matchEntryCount})
      : super._typed();

  @override
  T get key => super.key as T;

  @override
  TypedAssociativeLookupPortInterface<T> clone() =>
      TypedAssociativeLookupPortInterface<T>(key,
          indexWidth: indexWidth, matchEntryCount: matchEntryCount);
}

/// A fixed-latency associative-memory lookup port.
///
/// [valid] identifies the cycle in which [hit] and [index] respond to an
/// enabled lookup request.
/// {@category Memory}
class SynchronousAssociativeLookupPortInterface
    extends AssociativeLookupPortInterface {
  /// Indicates that [hit] and [index] carry a lookup response.
  Logic get valid => port('valid');

  /// Creates a synchronous associative-memory lookup port with a packed key.
  @Deprecated("Use import 'package:rohd_hcl/rohd_hcl.dart' hide "
      'SynchronousAssociativeLookupPortInterface; and import '
      "'package:rohd_hcl/memory/associative/synchronous_associative_lookup_port_interface.dart';")
  SynchronousAssociativeLookupPortInterface(
      {required super.keyWidth,
      required super.indexWidth,
      super.matchEntryCount}) {
    _setValidPort();
  }

  SynchronousAssociativeLookupPortInterface._typed(super.key,
      {required super.indexWidth, super.matchEntryCount})
      : super._typed() {
    _setValidPort();
  }

  void _setValidPort() {
    setPorts([
      Logic.port('valid'),
    ], [
      DataPortGroup.data
    ]);
  }

  /// Makes a copy of this interface with matching configuration.
  @override
  SynchronousAssociativeLookupPortInterface clone() =>
      // The packed constructor remains the compatibility path.
      // ignore: deprecated_member_use_from_same_package
      SynchronousAssociativeLookupPortInterface(
          keyWidth: keyWidth,
          indexWidth: indexWidth,
          matchEntryCount: matchEntryCount);
}

/// A synchronous associative lookup port preserving a typed key schema.
/// {@category Memory}
class SynchronousAssociativeLookupPortInterfaceImplementation<T extends Logic>
    extends SynchronousAssociativeLookupPortInterface {
  /// Creates a synchronous lookup port with the shape and type of [key].
  SynchronousAssociativeLookupPortInterfaceImplementation(T super.key,
      {required super.indexWidth, super.matchEntryCount})
      : super._typed();

  @override
  T get key => super.key as T;

  @override
  SynchronousAssociativeLookupPortInterfaceImplementation<T> clone() =>
      SynchronousAssociativeLookupPortInterfaceImplementation<T>(key,
          indexWidth: indexWidth, matchEntryCount: matchEntryCount);
}

/// A raw associative memory with fixed lookup timing and initiation interval.
///
/// Every enabled lookup port accepts a request every cycle. Implementations
/// unable to sustain that rate belong behind a scheduled ready/valid API.
///
/// [KeyType] is the declared key schema shared by every port; see
/// [keySchema]. A plain `AssociativeMemory` is an `AssociativeMemory<Logic>`,
/// which accepts any compatible keys.
/// {@category Memory}
abstract class AssociativeMemory<KeyType extends Logic> extends Module {
  /// Number of searchable entries.
  final int entryCount;

  /// Width of each associative key.
  final int keyWidth;

  /// Width of an entry index.
  final int indexWidth;

  /// Number of independent update ports.
  int get numUpdates => localUpdates.length;

  /// Number of independent lookup ports.
  int get numLookups => localLookups.length;

  /// Enabled lookup to result latency.
  int get lookupLatency => contract.lookupLatency;

  /// Update sampling-edge to commit latency.
  int get updateLatency => contract.updateLatency;

  /// Resolved timing and semantic contract.
  final AssociativeMemoryContract contract;

  /// The internal key of the first port declaring [KeyType].
  ///
  /// Use it as the schema for typed key storage and for
  /// [typedSideReadResponses]. Ports whose keys are packed bridges do not
  /// supply the schema.
  late final KeyType keySchema;

  /// Returns typed views of all indexed side reads in request order.
  ///
  /// [key] supplies the result schema and must be compatible with every
  /// declared update and lookup key. Packed keys are explicit bridges. A
  /// memory without an indexed side-read provider throws [StateError].
  List<TypedAssociativeIndexedSideReadResponse<T>>
      typedSideReadResponses<T extends Logic>(T key) =>
          _typedSideReadResponses(key);

  List<TypedAssociativeIndexedSideReadResponse<T>>
      _typedSideReadResponses<T extends Logic>(T key,
          {bool preferSingle = false}) {
    if (<AssociativePortInterface>[
      ...localUpdates,
      ...localLookups
    ].any((port) =>
        !rohdPayloadsCompatible([key, port.key], allowRenamedClones: true))) {
      throw ArgumentError('The side-read key schema must be compatible with '
          'all associative ports.');
    }

    final provider = this;
    final List<TypedAssociativeIndexedSideReadResponse<Logic>> responses;
    if (preferSingle && provider is AssociativeIndexedSideReadProvider) {
      final response =
          (provider as AssociativeIndexedSideReadProvider).sideReadResponse;
      responses = response == null ? [] : [response];
    } else if (provider is AssociativeMultiIndexedSideReadProvider) {
      responses = (provider as AssociativeMultiIndexedSideReadProvider)
          .sideReadResponses;
    } else if (provider is AssociativeIndexedSideReadProvider) {
      final response =
          (provider as AssociativeIndexedSideReadProvider).sideReadResponse;
      responses = response == null ? [] : [response];
    } else {
      throw StateError('This associative memory does not provide indexed '
          'side reads.');
    }
    return List.unmodifiable(responses.map((response) {
      final typed = TypedAssociativeIndexedSideReadResponse<T>(key);
      typed.key <= response.key;
      typed.entryValid <= response.entryValid;
      return typed;
    }));
  }

  /// Returns the first typed side read, or null when no read is configured.
  ///
  /// The schema and provider requirements are the same as for
  /// [typedSideReadResponses].
  TypedAssociativeIndexedSideReadResponse<T>?
      typedSideReadResponse<T extends Logic>(T key) {
    final responses = _typedSideReadResponses(key, preferSingle: true);
    return responses.isEmpty ? null : responses.first;
  }

  /// Internal update ports connected to the caller-owned update ports.
  @protected
  final List<AssociativeUpdatePortInterface> localUpdates = [];

  /// Internal lookup ports connected to the caller-owned lookup ports.
  @protected
  final List<AssociativeLookupPortInterface> localLookups = [];

  /// Internal clock.
  @protected
  Logic get clk => input('clk');

  /// Internal reset.
  @protected
  Logic get reset => input('reset');

  /// Creates the common associative-memory port boundary.
  ///
  /// [updatePorts] and [lookupPorts] are required; `updates` and `lookups`
  /// are their deprecated former names.
  AssociativeMemory({
    required Logic clk,
    required Logic reset,
    required this.entryCount,
    required this.contract,
    List<AssociativeUpdatePortInterface>? updatePorts,
    List<AssociativeLookupPortInterface>? lookupPorts,
    @Deprecated('Use updatePorts instead.')
    List<AssociativeUpdatePortInterface>? updates,
    @Deprecated('Use lookupPorts instead.')
    List<AssociativeLookupPortInterface>? lookups,
    super.name = 'associative_memory',
    super.reserveName,
    super.reserveDefinitionName,
    super.definitionName,
  })  : keyWidth = _keyWidth(
            resolveAssociativePortList(updatePorts, updates, 'updatePorts'),
            resolveAssociativePortList(lookupPorts, lookups, 'lookupPorts')),
        indexWidth = _indexWidth(
            resolveAssociativePortList(updatePorts, updates, 'updatePorts'),
            resolveAssociativePortList(lookupPorts, lookups, 'lookupPorts')) {
    final updateList =
        resolveAssociativePortList(updatePorts, updates, 'updatePorts');
    final lookupList =
        resolveAssociativePortList(lookupPorts, lookups, 'lookupPorts');
    if (lookupList.isEmpty) {
      throw ArgumentError('At least one associative lookup port is required.');
    }
    if (entryCount < 1 ||
        (BigInt.one << indexWidth) < BigInt.from(entryCount)) {
      throw ArgumentError('Entry count must be positive and representable.');
    }
    for (final port in <AssociativePortInterface>[
      ...updateList,
      ...lookupList
    ]) {
      if (port.keyWidth != keyWidth || port.indexWidth != indexWidth) {
        throw ArgumentError('All associative ports must have matching shapes.');
      }
    }
    final ports = <AssociativePortInterface>[...updateList, ...lookupList];
    if (!rohdPayloadsCompatible(ports.map((port) => port.key))) {
      throw ArgumentError('All associative keys must have compatible '
          'declared layouts.');
    }
    if (contract.resultShape ==
            AssociativeResultShape.matchVectorAndSelectedIndex &&
        lookupList.any((lookup) => lookup.matchEntryCount != entryCount)) {
      throw ArgumentError('Every lookup port must carry one match bit per '
          'entry when the contract requests match vectors.');
    }

    addInput('clk', clk);
    addInput('reset', reset);
    for (var index = 0; index < updateList.length; index++) {
      localUpdates.add(addInterfacePorts(
        updateList[index],
        inputTags: {DataPortGroup.control, DataPortGroup.data},
        outputTags: <DataPortGroup>{},
        uniquify: (original) => 'update_${original}_$index',
      ));
    }
    for (var index = 0; index < lookupList.length; index++) {
      localLookups.add(addInterfacePorts(
        lookupList[index],
        inputTags: {DataPortGroup.control},
        outputTags: {DataPortGroup.data},
        uniquify: (original) => 'lookup_${original}_$index',
      ));
    }
    final schema = <AssociativePortInterface>[...localUpdates, ...localLookups]
        .map((port) => port.key)
        .whereType<KeyType>()
        .firstOrNull;
    if (schema == null) {
      throw ArgumentError('At least one associative port must declare a '
          '$KeyType key.');
    }
    keySchema = schema;
  }

  static int _keyWidth(List<AssociativeUpdatePortInterface> updateList,
      List<AssociativeLookupPortInterface> lookupList) {
    final ports = <AssociativePortInterface>[...updateList, ...lookupList];
    if (ports.isEmpty) {
      throw ArgumentError('At least one associative port is required.');
    }
    return ports.first.keyWidth;
  }

  static int _indexWidth(List<AssociativeUpdatePortInterface> updateList,
          List<AssociativeLookupPortInterface> lookupList) =>
      <AssociativePortInterface>[...updateList, ...lookupList].first.indexWidth;
}

/// Resolves a port list given by its current or deprecated former name.
@internal
List<P> resolveAssociativePortList<P>(
    List<P>? ports, List<P>? legacy, String name) {
  if (ports != null && legacy != null) {
    throw ArgumentError('Specify $name or its deprecated former name, '
        'not both.');
  }
  final resolved = ports ?? legacy;
  if (resolved == null) {
    throw ArgumentError('$name is required.');
  }
  return resolved;
}

/// A raw associative memory with positive fixed lookup latency.
/// {@category Memory}
abstract class SynchronousAssociativeMemory<KeyType extends Logic>
    extends AssociativeMemory<KeyType> {
  /// Creates a synchronous associative-memory port boundary.
  ///
  /// `updates` and `lookups` are deprecated former names of [updatePorts]
  /// and [lookupPorts].
  SynchronousAssociativeMemory({
    required super.clk,
    required super.reset,
    required super.entryCount,
    required super.contract,
    super.updatePorts,
    List<SynchronousAssociativeLookupPortInterface>? lookupPorts,
    @Deprecated('Use updatePorts instead.') super.updates,
    @Deprecated('Use lookupPorts instead.')
    List<SynchronousAssociativeLookupPortInterface>? lookups,
    super.name = 'synchronous_associative_memory',
    super.reserveName,
    super.reserveDefinitionName,
    super.definitionName,
  }) : super(
            lookupPorts: resolveAssociativePortList(
                lookupPorts, lookups, 'lookupPorts')) {
    if (lookupLatency < 1) {
      throw ArgumentError(
          'Synchronous associative lookup latency must be positive.');
    }
  }
}
