// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// config_memory_utilities.dart
// Configurators for reusable memory structures.
//
// 2026 August 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/memory/associative/synchronous_associative_lookup_port_interface.dart'
    as typed;
import 'package:rohd_hcl/rohd_hcl.dart';

/// Selectable architecture for [AssociativeMemoryConfigurator].
/// {@category Component Config}
enum AssociativeMemoryArchitecture {
  /// Combinational parallel-flop lookup.
  parallel,

  /// Fixed-latency pipelined parallel-flop lookup.
  synchronousParallel,

  /// Ready/valid full scan over synchronous storage.
  synchronousScan,
}

/// Configures associative lookup and indexed updates across architectures.
/// {@category Component Config}
class AssociativeMemoryConfigurator extends Configurator {
  /// Associative lookup architecture.
  final ChoiceConfigKnob<AssociativeMemoryArchitecture> architectureKnob =
      ChoiceConfigKnob(
    AssociativeMemoryArchitecture.values,
    value: AssociativeMemoryArchitecture.parallel,
  );

  /// Number of searchable entries.
  final IntConfigKnob entryCountKnob = PositiveIntConfigKnob(value: 4);

  /// Width of each key.
  final IntConfigKnob keyWidthKnob = PositiveIntConfigKnob(value: 8);

  /// Latency of the registered lookup or synchronous scan backing.
  final IntConfigKnob readLatencyKnob = PositiveIntConfigKnob(value: 1);

  /// Whether to select the highest matching index instead of the lowest.
  final ToggleConfigKnob highestMatchKnob = ToggleConfigKnob(value: false);

  /// Whether to include the full match vector.
  final ToggleConfigKnob matchVectorKnob = ToggleConfigKnob(value: true);

  @override
  ComponentCategory get category => ComponentCategory.memory;

  @override
  String get subcategory => 'associative';

  @override
  Module createModule() {
    final entryCount = entryCountKnob.value;
    final keyWidth = keyWidthKnob.value;
    final indexWidth = max(1, entryCount.log2Ceil);
    final readLatency = readLatencyKnob.value;
    final clk = Logic(name: 'clk');
    final reset = Logic(name: 'reset');
    final matchSelection = highestMatchKnob.value
        ? AssociativeMatchSelection.highestIndex
        : AssociativeMatchSelection.lowestIndex;
    final resultShape = matchVectorKnob.value
        ? AssociativeResultShape.matchVectorAndSelectedIndex
        : AssociativeResultShape.selectedIndex;

    if (architectureKnob.value ==
        AssociativeMemoryArchitecture.synchronousScan) {
      final request = AssociativeLookupRequest(keyWidth: keyWidth);
      final response = AssociativeLookupResponse(
        indexWidth: indexWidth,
        entryCount: entryCount,
      );
      return ReadyValidSynchronousScanAssociativeMemory(
        clk: clk,
        reset: reset,
        lookupRequest: ReadyAndValidInterface(request),
        updateRequest: ReadyAndValidInterface(AssociativeUpdateRequest(
          keyWidth: keyWidth,
          indexWidth: indexWidth,
        )),
        lookupResponse: IrrevocableReadyValidInterface(response),
        entryCount: entryCount,
        readLatency: readLatency,
        matchSelection: matchSelection,
        resultShape: resultShape,
      );
    }

    final parallel =
        architectureKnob.value == AssociativeMemoryArchitecture.parallel;
    final implementation = parallel
        ? parallelAssociativeMemoryFunctor
        : synchronousParallelAssociativeMemoryFunctor;
    final matchEntryCount = matchVectorKnob.value ? entryCount : null;
    return implementation(
      clk: clk,
      reset: reset,
      updatePorts: [
        TypedAssociativeUpdatePortInterface(
          Logic(name: 'key', width: keyWidth),
          indexWidth: indexWidth,
        ),
      ],
      lookupPorts: [
        if (parallel)
          TypedAssociativeLookupPortInterface(
            Logic(name: 'key', width: keyWidth),
            indexWidth: indexWidth,
            matchEntryCount: matchEntryCount,
          )
        else
          typed.SynchronousAssociativeLookupPortInterface(
            Logic(name: 'key', width: keyWidth),
            indexWidth: indexWidth,
            matchEntryCount: matchEntryCount,
          ),
      ],
      entryCount: entryCount,
      lookupLatency: parallel ? 0 : readLatency,
      duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
      matchSelection: matchSelection,
      resultShape: resultShape,
      lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
      updateCollisionPolicy: AssociativeUpdateCollisionPolicy.highestPortWins,
      requiredResetBehavior: AssociativeMemoryResetBehavior.clearValidity,
      name: parallel
          ? 'parallel_associative_memory'
          : 'synchronous_parallel_associative_memory',
    ).memory!;
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Architecture': architectureKnob,
        'Entry Count': entryCountKnob,
        'Key Width': keyWidthKnob,
        'Read Latency': readLatencyKnob,
        'Highest Match': highestMatchKnob,
        'Match Vector': matchVectorKnob,
      };

  @override
  String get name => 'Associative Memory';
}

/// A [Configurator] for [MemoryReadResponseBuffer].
/// {@category Component Config}
class MemoryReadResponseBufferConfigurator extends Configurator {
  /// Controls the response payload width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  /// Controls the number of retained responses.
  final IntConfigKnob depthKnob = IntConfigKnob(value: 2);

  @override
  ComponentCategory get category => ComponentCategory.memory;

  @override
  String get subcategory => 'access';

  @override
  Module createModule() {
    final data =
        Logic(name: 'responseData', width: max(1, dataWidthKnob.value));
    return MemoryReadResponseBuffer<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      responseValid: Logic(name: 'responseValid'),
      responseData: data,
      downstream: ReadyAndValidInterface<Logic>(data.clone(name: 'data')),
      depth: max(1, depthKnob.value),
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Data Width': dataWidthKnob,
        'Depth': depthKnob,
      };

  @override
  String get name => 'Memory Front Buffer';
}

/// A [Configurator] for [OutstandingRequestLimiter].
/// {@category Component Config}
class OutstandingRequestLimiterConfigurator extends Configurator {
  /// Controls the number of requests permitted before a response arrives.
  final IntConfigKnob maximumOutstandingKnob = IntConfigKnob(value: 4);

  @override
  ComponentCategory get category => ComponentCategory.memory;

  @override
  String get subcategory => 'access';

  @override
  Module createModule() => OutstandingRequestLimiter(
        clk: Logic(name: 'clk'),
        reset: Logic(name: 'reset'),
        requestRequested: Logic(name: 'requestRequested'),
        responseValid: Logic(name: 'responseValid'),
        maximumOutstanding: max(1, maximumOutstandingKnob.value),
      );

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Maximum Outstanding': maximumOutstandingKnob,
      };

  @override
  String get name => 'Outstanding Request Limiter';
}

/// A [Configurator] for [ReadResponseTracker].
/// {@category Component Config}
class ReadResponseTrackerConfigurator extends Configurator {
  /// Controls the width of each request metadata item.
  final IntConfigKnob metadataWidthKnob = IntConfigKnob(value: 8);

  /// Controls the number of outstanding responses tracked.
  final IntConfigKnob maximumOutstandingKnob = IntConfigKnob(value: 4);

  @override
  ComponentCategory get category => ComponentCategory.memory;

  @override
  String get subcategory => 'access';

  @override
  Module createModule() => ReadResponseTracker<Logic>(
        clk: Logic(name: 'clk'),
        reset: Logic(name: 'reset'),
        requestIssued: Logic(name: 'requestIssued'),
        requestMetadata: Logic(
            name: 'requestMetadata', width: max(1, metadataWidthKnob.value)),
        responseValid: Logic(name: 'responseValid'),
        maximumOutstanding: max(1, maximumOutstandingKnob.value),
      );

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Metadata Width': metadataWidthKnob,
        'Maximum Outstanding': maximumOutstandingKnob,
      };

  @override
  String get name => 'Synchronous Read Response Tracker';
}

/// A [Configurator] for [HeadMetadataCache].
/// {@category Component Config}
class HeadMetadataCacheConfigurator extends Configurator {
  /// Controls the number of cache entries.
  final IntConfigKnob entryCountKnob = IntConfigKnob(value: 4);

  /// Controls the width of each cached response length.
  final IntConfigKnob responseLengthWidthKnob = IntConfigKnob(value: 8);

  @override
  ComponentCategory get category => ComponentCategory.memory;

  @override
  String get subcategory => 'cache';

  @override
  Module createModule() {
    final entryCount = max(1, entryCountKnob.value);
    final indexWidth = max(1, entryCount.log2Ceil);
    final responseLengthWidth = max(1, responseLengthWidthKnob.value);
    return HeadMetadataCache(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      lookupIndex: Logic(name: 'lookupIndex', width: indexWidth),
      writeEnable: Logic(name: 'writeEnable'),
      writeIndex: Logic(name: 'writeIndex', width: indexWidth),
      writeEntry: HeadMetadataEntry(
          indexWidth: indexWidth, responseLengthWidth: responseLengthWidth),
      entryCount: entryCount,
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Entry Count': entryCountKnob,
        'Response Length Width': responseLengthWidthKnob,
      };

  @override
  String get name => 'Head Metadata Cache';
}

/// A [Configurator] for [ReferenceCountedAssociativeTable].
/// {@category Component Config}
class ReferenceCountedAssociativeTableConfigurator extends Configurator {
  /// Number of associatively allocated entries.
  final IntConfigKnob capacityKnob = PositiveIntConfigKnob(value: 4);

  /// Width of each tag.
  final IntConfigKnob tagWidthKnob = PositiveIntConfigKnob(value: 8);

  /// Maximum retained references per entry.
  final IntConfigKnob maximumReferencesKnob = PositiveIntConfigKnob(value: 4);

  @override
  ComponentCategory get category => ComponentCategory.memory;

  @override
  String get subcategory => 'associative';

  @override
  Module createModule() {
    final capacity = capacityKnob.value;
    final tagWidth = tagWidthKnob.value;
    return ReferenceCountedAssociativeTable(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      acquireEnable: Logic(name: 'acquireEnable'),
      acquireTag: Logic(name: 'acquireTag', width: tagWidth),
      releaseEnable: Logic(name: 'releaseEnable'),
      releaseIndex:
          Logic(name: 'releaseIndex', width: max(1, capacity.log2Ceil)),
      lookupTag: Logic(name: 'lookupTag', width: tagWidth),
      capacity: capacity,
      maximumReferences: maximumReferencesKnob.value,
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Capacity': capacityKnob,
        'Tag Width': tagWidthKnob,
        'Maximum References': maximumReferencesKnob,
      };

  @override
  String get name => 'Reference-Counted Associative Table';
}

/// A [Configurator] for [ReadyValidMemoryIndexAllocator].
/// {@category Component Config}
class MemoryIndexAllocatorConfigurator extends Configurator {
  /// Selects the action core or its ready/valid shell.
  final boundaryKnob = ChoiceConfigKnob(ConfiguratorBoundary.values,
      value: ConfiguratorBoundary.readyValid);

  /// Controls the number of allocatable indices.
  final IntConfigKnob capacityKnob = IntConfigKnob(value: 4);

  @override
  ComponentCategory get category => ComponentCategory.memory;

  @override
  String get subcategory => 'allocation';

  @override
  Module createModule() {
    final capacity = max(1, capacityKnob.value);
    final indexWidth = max(1, capacity.log2Ceil);
    if (boundaryKnob.value == ConfiguratorBoundary.actions) {
      return MemoryIndexAllocator(
        clk: Logic(name: 'clk'),
        reset: Logic(name: 'reset'),
        allocate: Logic(name: 'allocate'),
        release: Logic(name: 'release'),
        releaseIndex: Logic(name: 'releaseIndex', width: indexWidth),
        capacity: capacity,
        memoryFunctor: synchronousRegisterFileFunctor,
      );
    }
    return ReadyValidMemoryIndexAllocator(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      allocation: ReadyAndValidInterface<Logic>(
          Logic(name: 'allocation', width: indexWidth)),
      release:
          ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: indexWidth)),
      capacity: capacity,
      memoryFunctor: synchronousRegisterFileFunctor,
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs =>
      {'Boundary': boundaryKnob, 'Capacity': capacityKnob};

  @override
  String get name => 'Synchronous Index Allocator';
}

/// A [Configurator] for [ReadyValidFreeIndexQueue].
/// {@category Component Config}
class FreeIndexQueueConfigurator extends Configurator {
  /// Selects the action core or its ready/valid shell.
  final boundaryKnob = ChoiceConfigKnob(ConfiguratorBoundary.values,
      value: ConfiguratorBoundary.readyValid);

  /// Controls the number of managed indices.
  final IntConfigKnob capacityKnob = IntConfigKnob(value: 4);

  /// Controls the number of pipelined reads retained.
  final IntConfigKnob prefetchDepthKnob = IntConfigKnob(value: 2);

  @override
  ComponentCategory get category => ComponentCategory.memory;

  @override
  String get subcategory => 'allocation';

  @override
  Module createModule() {
    final capacity = max(1, capacityKnob.value);
    final indexWidth = max(1, capacity.log2Ceil);
    final prefetchDepth = min(capacity, max(1, prefetchDepthKnob.value));
    if (boundaryKnob.value == ConfiguratorBoundary.actions) {
      return FreeIndexQueue(
        clk: Logic(name: 'clk'),
        reset: Logic(name: 'reset'),
        allocate: Logic(name: 'allocate'),
        release: Logic(name: 'release'),
        releaseIndex: Logic(name: 'releaseIndex', width: indexWidth),
        capacity: capacity,
        prefetchDepth: prefetchDepth,
        memoryFunctor: synchronousRegisterFileFunctor,
      );
    }
    return ReadyValidFreeIndexQueue(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      allocation: ReadyAndValidInterface<Logic>(
          Logic(name: 'allocation', width: indexWidth)),
      release:
          ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: indexWidth)),
      capacity: capacity,
      prefetchDepth: prefetchDepth,
      memoryFunctor: synchronousRegisterFileFunctor,
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Boundary': boundaryKnob,
        'Capacity': capacityKnob,
        'Prefetch Depth': prefetchDepthKnob,
      };

  @override
  String get name => 'Synchronous Free Index Queue';
}
