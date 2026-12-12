// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// config_tagged_architecture.dart
// Configurators for tagged-architecture and associative-memory components.
//
// 2026 September 3
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/memory/associative/associative_matcher.dart' as typed;
import 'package:rohd_hcl/rohd_hcl.dart';

/// Selects the resource indexed by the low-order bits of `request`.
///
/// A narrower `request` is zero-extended and a wider `request` is truncated
/// before comparison. Values outside a non-power-of-two resource domain
/// intentionally produce no match for the classifier to report.
List<Logic> _lowBitsResourceSelectionGenerator(
    {required Logic request,
    required int resourceCount,
    required String name}) {
  final selectWidth = max(1, resourceCount.log2Ceil);
  final selector = request.width >= selectWidth
      ? request.getRange(0, selectWidth)
      : request.zeroExtend(selectWidth);
  return [
    for (var index = 0; index < resourceCount; index++)
      selector
          .eq(Const(index, width: selectWidth))
          .named('${name}_resource_select_$index')
  ];
}

/// A [Configurator] for [WrappingAgeSelector].
/// {@category Component Config}
class WrappingAgeSelectorConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'tagged-scheduling';

  /// Controls the number of selectable entries.
  final IntConfigKnob entryCountKnob = IntConfigKnob(value: 4);

  /// Controls the width of each virtual age.
  final IntConfigKnob ageWidthKnob = IntConfigKnob(value: 4);

  /// Controls the maximum number of simultaneously live ages.
  final IntConfigKnob maximumLiveEntriesKnob = IntConfigKnob(value: 3);

  @override
  final String name = 'Wrapping Age Selector';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Entry Count': entryCountKnob,
    'Age Width': ageWidthKnob,
    'Maximum Live Entries': maximumLiveEntriesKnob,
  });

  @override
  Module createModule() {
    final entryCount = max(1, entryCountKnob.value);
    final ageWidth = max(2, ageWidthKnob.value);
    final maximumAllowedLive = (1 << (ageWidth - 1)) - 1;
    final maximumLiveEntries =
        min(max(1, maximumLiveEntriesKnob.value), maximumAllowedLive);
    return WrappingAgeSelector(
      eligible: Logic(name: 'eligible', width: entryCount),
      ages: [
        for (var index = 0; index < entryCount; index++)
          Logic(name: 'age$index', width: ageWidth)
      ],
      maximumLiveEntries: maximumLiveEntries,
    );
  }
}

/// A [Configurator] for [AgeMatrixSelector].
/// {@category Component Config}
class AgeMatrixSelectorConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'tagged-scheduling';

  /// Controls the number of selectable entries.
  final IntConfigKnob entryCountKnob = IntConfigKnob(value: 4);

  @override
  final String name = 'Age Matrix Selector';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs =
      UnmodifiableMapView({'Entry Count': entryCountKnob});

  @override
  Module createModule() {
    final entryCount = max(1, entryCountKnob.value);
    return AgeMatrixSelector(
      eligible: Logic(name: 'eligible', width: entryCount),
      olderThan: Logic(name: 'olderThan', width: entryCount * entryCount),
    );
  }
}

/// A [Configurator] for [AgeMatrixTracker].
/// {@category Component Config}
class AgeMatrixTrackerConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'tagged-scheduling';

  /// Controls the number of tracked entries.
  final IntConfigKnob entryCountKnob = IntConfigKnob(value: 4);

  @override
  final String name = 'Age Matrix Tracker';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs =
      UnmodifiableMapView({'Entry Count': entryCountKnob});

  @override
  Module createModule() {
    final entryCount = max(1, entryCountKnob.value);
    final indexWidth = max(1, entryCount.log2Ceil);
    return AgeMatrixTracker(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      allocation: ReadyAndValidInterface<Logic>(
          Logic(name: 'allocation_index', width: indexWidth)),
      release:
          ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: indexWidth)),
      entryCount: entryCount,
    );
  }
}

/// A [Configurator] for [DependencyTracker].
/// {@category Component Config}
class DependencyTrackerConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'tagged-scheduling';

  /// Controls the captured operand payload width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  /// Controls the producer tag width.
  final IntConfigKnob tagWidthKnob = IntConfigKnob(value: 4);

  /// Controls the number of independent wakeup lanes.
  final IntConfigKnob wakeupLaneCountKnob = IntConfigKnob(value: 2);

  @override
  final String name = 'Dependency Tracker';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Data Width': dataWidthKnob,
    'Tag Width': tagWidthKnob,
    'Wakeup Lane Count': wakeupLaneCountKnob,
  });

  @override
  Module createModule() {
    final dataWidth = max(1, dataWidthKnob.value);
    final tagWidth = max(1, tagWidthKnob.value);
    final wakeupLaneCount = max(1, wakeupLaneCountKnob.value);
    DependencyOperand<Logic> operand(String name) =>
        DependencyOperand(Logic(name: name, width: dataWidth),
            tagWidth: tagWidth);
    return DependencyTracker<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      load: ReadyAndValidInterface<DependencyOperand<Logic>>(
          operand('load_operand')),
      wakeups: [
        for (var lane = 0; lane < wakeupLaneCount; lane++)
          ReadyAndValidInterface<WakeupEvent<Logic>>(WakeupEvent(
              Logic(name: 'wakeup_${lane}_data', width: dataWidth),
              tagWidth: tagWidth))
      ],
      invalidation: ReadyAndValidInterface<WakeupInvalidation>(
          WakeupInvalidation(tagWidth: tagWidth)),
    );
  }
}

/// A [Configurator] for [MemoryAddressMatcher].
/// {@category Component Config}
class MemoryAddressMatcherConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'tagged-memory';

  /// Controls the number of candidate accesses.
  final IntConfigKnob entryCountKnob = IntConfigKnob(value: 4);

  /// Controls the width of compared addresses.
  final IntConfigKnob addressWidthKnob = IntConfigKnob(value: 8);

  /// Controls the number of byte-enable bits per access.
  final IntConfigKnob byteCountKnob = IntConfigKnob(value: 4);

  @override
  final String name = 'Memory Address Matcher';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Entry Count': entryCountKnob,
    'Address Width': addressWidthKnob,
    'Byte Count': byteCountKnob,
  });

  @override
  Module createModule() {
    final entryCount = max(1, entryCountKnob.value);
    final addressWidth = max(1, addressWidthKnob.value);
    final byteCount = max(1, byteCountKnob.value);
    return MemoryAddressMatcher(
      queryAddress: Logic(name: 'queryAddress', width: addressWidth),
      queryByteEnable: Logic(name: 'queryByteEnable', width: byteCount),
      candidateValid: Logic(name: 'candidateValid', width: entryCount),
      candidateAddresses: [
        for (var index = 0; index < entryCount; index++)
          Logic(name: 'candidateAddress$index', width: addressWidth)
      ],
      candidateByteEnables: [
        for (var index = 0; index < entryCount; index++)
          Logic(name: 'candidateByteEnable$index', width: byteCount)
      ],
    );
  }
}

/// A [Configurator] for [MemoryViolationDetector].
/// {@category Component Config}
class MemoryViolationDetectorConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'tagged-memory';

  /// Controls the number of candidate loads.
  final IntConfigKnob loadCountKnob = IntConfigKnob(value: 4);

  /// Controls the width of compared addresses.
  final IntConfigKnob addressWidthKnob = IntConfigKnob(value: 8);

  /// Controls the number of byte-enable bits per access.
  final IntConfigKnob byteCountKnob = IntConfigKnob(value: 4);

  /// Controls the width of the wrapping memory sequence.
  final IntConfigKnob sequenceWidthKnob = IntConfigKnob(value: 4);

  /// Controls the maximum number of simultaneously live sequences.
  final IntConfigKnob maximumLiveEntriesKnob = IntConfigKnob(value: 3);

  @override
  final String name = 'Memory Violation Detector';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Load Count': loadCountKnob,
    'Address Width': addressWidthKnob,
    'Byte Count': byteCountKnob,
    'Sequence Width': sequenceWidthKnob,
    'Maximum Live Entries': maximumLiveEntriesKnob,
  });

  @override
  Module createModule() {
    final loadCount = max(1, loadCountKnob.value);
    final addressWidth = max(1, addressWidthKnob.value);
    final byteCount = max(1, byteCountKnob.value);
    final sequenceWidth = max(2, sequenceWidthKnob.value);
    final maximumAllowedLive = (1 << (sequenceWidth - 1)) - 1;
    final maximumLiveEntries =
        min(max(1, maximumLiveEntriesKnob.value), maximumAllowedLive);
    return MemoryViolationDetector(
      storeValid: Logic(name: 'storeValid'),
      storeAddress: Logic(name: 'storeAddress', width: addressWidth),
      storeByteEnable: Logic(name: 'storeByteEnable', width: byteCount),
      storeSequence: Logic(name: 'storeSequence', width: sequenceWidth),
      loadValid: Logic(name: 'loadValid', width: loadCount),
      loadExecuted: Logic(name: 'loadExecuted', width: loadCount),
      loadAddressValid: Logic(name: 'loadAddressValid', width: loadCount),
      loadAddresses: [
        for (var index = 0; index < loadCount; index++)
          Logic(name: 'loadAddress$index', width: addressWidth)
      ],
      loadByteEnables: [
        for (var index = 0; index < loadCount; index++)
          Logic(name: 'loadByteEnable$index', width: byteCount)
      ],
      loadSequences: [
        for (var index = 0; index < loadCount; index++)
          Logic(name: 'loadSequence$index', width: sequenceWidth)
      ],
      maximumLiveEntries: maximumLiveEntries,
    );
  }
}

/// A [Configurator] for [OlderStoreMaskTracker].
/// {@category Component Config}
class OlderStoreMaskTrackerConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'tagged-memory';

  /// Controls the number of independently tracked stores.
  final IntConfigKnob storeCountKnob = IntConfigKnob(value: 4);

  /// Controls the number of independently tracked loads.
  final IntConfigKnob loadCountKnob = IntConfigKnob(value: 4);

  /// Controls whether same-cycle store allocation precedes load allocation.
  final ToggleConfigKnob storeAllocationPrecedesLoadKnob =
      ToggleConfigKnob(value: true);

  @override
  final String name = 'Older Store Mask Tracker';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Store Count': storeCountKnob,
    'Load Count': loadCountKnob,
    'Store Allocation Precedes Load': storeAllocationPrecedesLoadKnob,
  });

  @override
  Module createModule() {
    final storeCount = max(1, storeCountKnob.value);
    final loadCount = max(1, loadCountKnob.value);
    final storeWidth = max(1, storeCount.log2Ceil);
    final loadWidth = max(1, loadCount.log2Ceil);
    return OlderStoreMaskTracker(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      storeAllocation: ReadyAndValidInterface<Logic>(
          Logic(name: 'store_allocation_index', width: storeWidth)),
      storeRelease:
          ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: storeWidth)),
      loadAllocation: ReadyAndValidInterface<Logic>(
          Logic(name: 'load_allocation_index', width: loadWidth)),
      loadRelease:
          ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: loadWidth)),
      selectedLoad: Logic(name: 'selectedLoad', width: loadWidth),
      storeCount: storeCount,
      loadCount: loadCount,
      storeAllocationPrecedesLoad: storeAllocationPrecedesLoadKnob.value,
    );
  }
}

/// A [Configurator] for [ReadyValidIssueQueue].
/// {@category Component Config}
class ReadyValidIssueQueueConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'tagged-scheduling';

  /// Controls the number of non-compacting reservation-station slots.
  final IntConfigKnob capacityKnob = IntConfigKnob(value: 4);

  /// Controls the number of source operands in each entry.
  final IntConfigKnob operandCountKnob = IntConfigKnob(value: 2);

  /// Controls the width of the operation payload.
  final IntConfigKnob operationWidthKnob = IntConfigKnob(value: 8);

  /// Controls the width of each operand payload.
  final IntConfigKnob operandWidthKnob = IntConfigKnob(value: 8);

  /// Controls the width of destination and producer tags.
  final IntConfigKnob tagWidthKnob = IntConfigKnob(value: 4);

  /// Controls the width of the virtual age carried by each entry.
  final IntConfigKnob ageWidthKnob = IntConfigKnob(value: 4);

  /// Controls the number of independent wakeup lanes.
  final IntConfigKnob wakeupLaneCountKnob = IntConfigKnob(value: 2);

  @override
  final String name = 'Ready/Valid Issue Queue';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Capacity': capacityKnob,
    'Operand Count': operandCountKnob,
    'Operation Width': operationWidthKnob,
    'Operand Width': operandWidthKnob,
    'Tag Width': tagWidthKnob,
    'Age Width': ageWidthKnob,
    'Wakeup Lane Count': wakeupLaneCountKnob,
  });

  @override
  Module createModule() {
    final capacity = max(1, capacityKnob.value);
    final operandCount = max(0, operandCountKnob.value);
    final operationWidth = max(1, operationWidthKnob.value);
    final operandWidth = max(1, operandWidthKnob.value);
    final tagWidth = max(1, tagWidthKnob.value);
    final ageWidth = max(1, ageWidthKnob.value);
    final wakeupLaneCount = max(1, wakeupLaneCountKnob.value);
    ReservationStationEntry<Logic, Logic> entry(String entryName) =>
        ReservationStationEntry<Logic, Logic>(
          Logic(name: '${entryName}_operation', width: operationWidth),
          operands: [
            for (var index = 0; index < operandCount; index++)
              DependencyOperand<Logic>(
                  Logic(
                      name: '${entryName}_operand$index', width: operandWidth),
                  tagWidth: tagWidth)
          ],
          tagWidth: tagWidth,
          ageWidth: ageWidth,
          name: entryName,
        );
    return ReadyValidIssueQueue<Logic, Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      dispatch: ReadyAndValidInterface<ReservationStationEntry<Logic, Logic>>(
          entry('dispatch_entry')),
      wakeups: [
        for (var lane = 0; lane < wakeupLaneCount; lane++)
          ReadyAndValidInterface<WakeupEvent<Logic>>(WakeupEvent(
              Logic(name: 'wakeup_${lane}_data', width: operandWidth),
              tagWidth: tagWidth))
      ],
      invalidation: ReadyAndValidInterface<WakeupInvalidation>(
          WakeupInvalidation(tagWidth: tagWidth)),
      cancel: ReadyAndValidInterface<TagCancel>(TagCancel(tagWidth: tagWidth)),
      structuralReady: Logic(name: 'structuralReady', width: capacity),
      issue: ReadyAndValidInterface<ReservationStationEntry<Logic, Logic>>(
          entry('issue_entry')),
      capacity: capacity,
    );
  }
}

/// A [Configurator] for [ReadyValidRecoverySequencer].
/// {@category Component Config}
class ReadyValidRecoverySequencerConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'tagged-recovery';

  /// Controls the number of state entries captured per recovery.
  final IntConfigKnob entryCountKnob = IntConfigKnob(value: 4);

  /// Controls the width of each recovered state entry.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  @override
  final String name = 'Ready/Valid Recovery Sequencer';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Entry Count': entryCountKnob,
    'Data Width': dataWidthKnob,
  });

  @override
  Module createModule() {
    final entryCount = max(1, entryCountKnob.value);
    final dataWidth = max(1, dataWidthKnob.value);
    final indexWidth = max(1, entryCount.log2Ceil);
    return ReadyValidRecoverySequencer<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      start: ReadyAndValidInterface<Logic>(Logic(name: 'start_data')),
      events: ReadyAndValidInterface<RecoveryEvent<Logic>>(RecoveryEvent(
          Logic(name: 'event_data', width: dataWidth),
          indexWidth: indexWidth)),
      sourceEntries: [
        for (var index = 0; index < entryCount; index++)
          Logic(name: 'sourceEntry$index', width: dataWidth)
      ],
    );
  }
}

/// A [Configurator] for [ReadyValidRenameUndoLog].
/// {@category Component Config}
class ReadyValidRenameUndoLogConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'tagged-recovery';

  /// Controls the maximum number of retained mapping changes and markers.
  final IntConfigKnob depthKnob = IntConfigKnob(value: 4);

  /// Controls the width of logical identities.
  final IntConfigKnob logicalTagWidthKnob = IntConfigKnob(value: 4);

  /// Controls the width of physical mappings.
  final IntConfigKnob physicalTagWidthKnob = IntConfigKnob(value: 4);

  /// Controls the width of checkpoint identities.
  final IntConfigKnob checkpointTagWidthKnob = IntConfigKnob(value: 4);

  @override
  final String name = 'Ready/Valid Rename Undo Log';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Depth': depthKnob,
    'Logical Tag Width': logicalTagWidthKnob,
    'Physical Tag Width': physicalTagWidthKnob,
    'Checkpoint Tag Width': checkpointTagWidthKnob,
  });

  @override
  Module createModule() {
    final depth = max(1, depthKnob.value);
    final logicalTagWidth = max(1, logicalTagWidthKnob.value);
    final physicalTagWidth = max(1, physicalTagWidthKnob.value);
    final checkpointTagWidth = max(1, checkpointTagWidthKnob.value);
    return ReadyValidRenameUndoLog(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      record: ReadyAndValidInterface<RenameUndoEntry>(RenameUndoEntry(
          logicalTagWidth: logicalTagWidth,
          physicalTagWidth: physicalTagWidth,
          checkpointTagWidth: checkpointTagWidth)),
      recover: ReadyAndValidInterface<Logic>(
          Logic(name: 'recover_checkpoint', width: checkpointTagWidth)),
      events: ReadyAndValidInterface<RecoveryEvent<Logic>>(RecoveryEvent(
          Logic(name: 'event_data', width: physicalTagWidth),
          indexWidth: logicalTagWidth)),
      depth: depth,
    );
  }
}

/// A [Configurator] for [ReadyValidResourceClassifier].
/// {@category Component Config}
class ReadyValidResourceClassifierConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'tagged-scheduling';

  /// Controls the request and response payload width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  /// Controls the number of resources the classifier may select.
  final IntConfigKnob resourceCountKnob = IntConfigKnob(value: 4);

  /// Controls the width of the request/transaction tag.
  final IntConfigKnob tagWidthKnob = IntConfigKnob(value: 4);

  @override
  final String name = 'Ready/Valid Resource Classifier';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Data Width': dataWidthKnob,
    'Resource Count': resourceCountKnob,
    'Tag Width': tagWidthKnob,
  });

  @override
  Module createModule() {
    final dataWidth = max(1, dataWidthKnob.value);
    final resourceCount = max(1, resourceCountKnob.value);
    final tagWidth = max(1, tagWidthKnob.value);
    return ReadyValidResourceClassifier<Logic>(
      upstream: ReadyAndValidInterface<Tagged<Logic>>(Tagged(
          Logic(name: 'upstream_data', width: dataWidth),
          tagWidth: tagWidth)),
      downstream: ReadyAndValidInterface<ResourceTransaction<Logic>>(
          ResourceTransaction(Logic(name: 'downstream_data', width: dataWidth),
              tagWidth: tagWidth, resourceCount: resourceCount)),
      resourceCount: resourceCount,
      selectionGenerator: _lowBitsResourceSelectionGenerator,
      selectionName: 'lowBits',
    );
  }
}

/// A [Configurator] for [ReadyValidRetirementSelector].
/// {@category Component Config}
class ReadyValidRetirementSelectorConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'tagged-completion';

  /// Controls the completion payload width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  /// Controls the width of the retirement order and completion tags.
  final IntConfigKnob tagWidthKnob = IntConfigKnob(value: 4);

  @override
  final String name = 'Ready/Valid Retirement Selector';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Data Width': dataWidthKnob,
    'Tag Width': tagWidthKnob,
  });

  @override
  Module createModule() {
    final dataWidth = max(1, dataWidthKnob.value);
    final tagWidth = max(1, tagWidthKnob.value);
    TaggedCompletion<Logic> completion(String completionName) =>
        TaggedCompletion(Logic(name: completionName, width: dataWidth),
            tagWidth: tagWidth);
    return ReadyValidRetirementSelector<Logic>(
      order: ReadyAndValidInterface<Logic>(
          Logic(name: 'order_tag', width: tagWidth)),
      completion: ReadyAndValidInterface<TaggedCompletion<Logic>>(
          completion('completion_data')),
      downstream: ReadyAndValidInterface<TaggedCompletion<Logic>>(
          completion('downstream_data')),
    );
  }
}

/// A [Configurator] for [ReadyValidTagAllocator].
/// {@category Component Config}
class ReadyValidTagAllocatorConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'tagged-allocation';

  /// Controls the untagged payload width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  /// Controls the width of allocated tags.
  final IntConfigKnob tagWidthKnob = IntConfigKnob(value: 4);

  @override
  final String name = 'Ready/Valid Tag Allocator';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Data Width': dataWidthKnob,
    'Tag Width': tagWidthKnob,
  });

  @override
  Module createModule() {
    final dataWidth = max(1, dataWidthKnob.value);
    final tagWidth = max(1, tagWidthKnob.value);
    return ReadyValidTagAllocator<Logic>(
      upstream: ReadyAndValidInterface<Logic>(
          Logic(name: 'upstream_data', width: dataWidth)),
      allocation: IrrevocableReadyValidInterface<Logic>(
          Logic(name: 'allocated_tag', width: tagWidth)),
      downstream: ReadyAndValidInterface<Tagged<Logic>>(Tagged(
          Logic(name: 'downstream_data', width: dataWidth),
          tagWidth: tagWidth)),
    );
  }
}

/// A [Configurator] for [ReadyValidTagTranslator].
/// {@category Component Config}
class ReadyValidTagTranslatorConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'tagged-allocation';

  /// Controls the maximum number of mapped requests in flight.
  final IntConfigKnob maxInFlightKnob = IntConfigKnob(value: 4);

  /// Controls the width of caller-owned request and response tags.
  final IntConfigKnob callerTagWidthKnob = IntConfigKnob(value: 6);

  /// Controls the request payload width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  /// Controls the response payload width.
  final IntConfigKnob responseWidthKnob = IntConfigKnob(value: 8);

  @override
  final String name = 'Ready/Valid Tag Translator';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Max In Flight': maxInFlightKnob,
    'Caller Tag Width': callerTagWidthKnob,
    'Data Width': dataWidthKnob,
    'Response Width': responseWidthKnob,
  });

  @override
  Module createModule() {
    final maxInFlight = max(1, maxInFlightKnob.value);
    final callerTagWidth = max(1, callerTagWidthKnob.value);
    final dataWidth = max(1, dataWidthKnob.value);
    final responseWidth = max(1, responseWidthKnob.value);
    final compactTagWidth = max(1, maxInFlight.log2Ceil);
    return ReadyValidTagTranslator<Logic, Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      upstreamRequests: ReadyAndValidInterface<Tagged<Logic>>(Tagged(
          Logic(name: 'upstream_request_data', width: dataWidth),
          tagWidth: callerTagWidth)),
      downstreamRequests: ReadyAndValidInterface<Tagged<Logic>>(Tagged(
          Logic(name: 'downstream_request_data', width: dataWidth),
          tagWidth: compactTagWidth)),
      downstreamResponses: ReadyAndValidInterface<Tagged<Logic>>(Tagged(
          Logic(name: 'downstream_response_data', width: responseWidth),
          tagWidth: compactTagWidth)),
      upstreamResponses: ReadyAndValidInterface<Tagged<Logic>>(Tagged(
          Logic(name: 'upstream_response_data', width: responseWidth),
          tagWidth: callerTagWidth)),
      maxInFlight: maxInFlight,
    );
  }
}

/// A [Configurator] for [ReadyValidTaggedCompletionBuffer].
/// {@category Component Config}
class ReadyValidTaggedCompletionBufferConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'tagged-completion';

  /// Controls the number of independently buffered tags.
  final IntConfigKnob tagCountKnob = IntConfigKnob(value: 4);

  /// Controls the number of completion beats retained per tag.
  final IntConfigKnob depthPerTagKnob = IntConfigKnob(value: 2);

  /// Controls the completion payload width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  @override
  final String name = 'Ready/Valid Tagged Completion Buffer';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Tag Count': tagCountKnob,
    'Depth Per Tag': depthPerTagKnob,
    'Data Width': dataWidthKnob,
  });

  @override
  Module createModule() {
    final tagCount = max(1, tagCountKnob.value);
    final depthPerTag = max(1, depthPerTagKnob.value);
    final dataWidth = max(1, dataWidthKnob.value);
    final tagWidth = max(1, tagCount.log2Ceil);
    TaggedCompletion<Logic> completion(String completionName) =>
        TaggedCompletion(Logic(name: completionName, width: dataWidth),
            tagWidth: tagWidth);
    return ReadyValidTaggedCompletionBuffer<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      upstream: ReadyAndValidInterface<TaggedCompletion<Logic>>(
          completion('upstream_data')),
      cancel: ReadyAndValidInterface<TagCancel>(TagCancel(tagWidth: tagWidth)),
      selectedTag: Logic(name: 'selectedTag', width: tagWidth),
      downstream: ReadyAndValidInterface<TaggedCompletion<Logic>>(
          completion('downstream_data')),
      tagCount: tagCount,
      depthPerTag: depthPerTag,
    );
  }
}

/// A [Configurator] for [ReadyValidTaggedReplayBuffer].
/// {@category Component Config}
class ReadyValidTaggedReplayBufferConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'tagged-memory';

  /// Controls the number of directly indexed replay entries.
  final IntConfigKnob tagCountKnob = IntConfigKnob(value: 4);

  /// Controls the replay payload width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  /// Controls the width of the policy-defined replay reason.
  final IntConfigKnob reasonWidthKnob = IntConfigKnob(value: 1);

  /// Controls the minimum number of cycles before a replay is eligible.
  final IntConfigKnob backoffCyclesKnob = IntConfigKnob(value: 0);

  @override
  final String name = 'Ready/Valid Tagged Replay Buffer';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Tag Count': tagCountKnob,
    'Data Width': dataWidthKnob,
    'Reason Width': reasonWidthKnob,
    'Backoff Cycles': backoffCyclesKnob,
  });

  @override
  Module createModule() {
    final tagCount = max(1, tagCountKnob.value);
    final dataWidth = max(1, dataWidthKnob.value);
    final reasonWidth = max(1, reasonWidthKnob.value);
    final backoffCycles = max(0, backoffCyclesKnob.value);
    final tagWidth = max(1, tagCount.log2Ceil);
    TaggedReplay<Logic> replay(String replayName) =>
        TaggedReplay(Logic(name: replayName, width: dataWidth),
            tagWidth: tagWidth, reasonWidth: reasonWidth);
    return ReadyValidTaggedReplayBuffer<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      upstream:
          ReadyAndValidInterface<TaggedReplay<Logic>>(replay('upstream_data')),
      cancel: ReadyAndValidInterface<TagCancel>(TagCancel(tagWidth: tagWidth)),
      selectedTag: Logic(name: 'selectedTag', width: tagWidth),
      downstream: ReadyAndValidInterface<TaggedReplay<Logic>>(
          replay('downstream_data')),
      tagCount: tagCount,
      backoffCycles: backoffCycles,
    );
  }
}

/// A [Configurator] for [RenameCheckpointBank].
/// {@category Component Config}
class RenameCheckpointBankConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'tagged-recovery';

  /// Controls the number of simultaneously retained checkpoints.
  final IntConfigKnob checkpointCountKnob = IntConfigKnob(value: 4);

  /// Controls the number of mappings in each snapshot.
  final IntConfigKnob logicalCountKnob = IntConfigKnob(value: 4);

  /// Controls the width of each stored mapping.
  final IntConfigKnob mappingWidthKnob = IntConfigKnob(value: 6);

  @override
  final String name = 'Rename Checkpoint Bank';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Checkpoint Count': checkpointCountKnob,
    'Logical Count': logicalCountKnob,
    'Mapping Width': mappingWidthKnob,
  });

  @override
  Module createModule() {
    final checkpointCount = max(1, checkpointCountKnob.value);
    final logicalCount = max(1, logicalCountKnob.value);
    final mappingWidth = max(1, mappingWidthKnob.value);
    final checkpointTagWidth = max(1, checkpointCount.log2Ceil);
    return RenameCheckpointBank(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      capture: ReadyAndValidInterface<Logic>(
          Logic(name: 'capture_checkpoint', width: checkpointTagWidth)),
      release: ReadyAndValidInterface<TagRelease>(
          TagRelease(tagWidth: checkpointTagWidth)),
      liveMappings: [
        for (var index = 0; index < logicalCount; index++)
          Logic(name: 'liveMapping$index', width: mappingWidth)
      ],
      selectedCheckpoint:
          Logic(name: 'selectedCheckpoint', width: checkpointTagWidth),
      checkpointCount: checkpointCount,
    );
  }
}

/// A [Configurator] for [RenameMap].
/// {@category Component Config}
class RenameMapConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'tagged-recovery';

  /// Controls the number of logical identities.
  final IntConfigKnob logicalCountKnob = IntConfigKnob(value: 4);

  /// Controls the width of physical tags.
  final IntConfigKnob physicalTagWidthKnob = IntConfigKnob(value: 4);

  /// Controls the number of ordered normal update lanes.
  final IntConfigKnob updateLaneCountKnob = IntConfigKnob(value: 1);

  /// Controls the number of combinational lookup ports.
  final IntConfigKnob lookupPortCountKnob = IntConfigKnob(value: 1);

  @override
  final String name = 'Rename Map';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Logical Count': logicalCountKnob,
    'Physical Tag Width': physicalTagWidthKnob,
    'Update Lane Count': updateLaneCountKnob,
    'Lookup Port Count': lookupPortCountKnob,
  });

  @override
  Module createModule() {
    final logicalCount = max(1, logicalCountKnob.value);
    final physicalTagWidth = max(1, physicalTagWidthKnob.value);
    final updateLaneCount = max(1, updateLaneCountKnob.value);
    final lookupPortCount = max(1, lookupPortCountKnob.value);
    final logicalTagWidth = max(1, logicalCount.log2Ceil);
    return RenameMap(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      updates: [
        for (var lane = 0; lane < updateLaneCount; lane++)
          ReadyAndValidInterface<RenameUpdate>(RenameUpdate(
              logicalTagWidth: logicalTagWidth,
              physicalTagWidth: physicalTagWidth,
              name: 'update_${lane}_rename'))
      ],
      lookupLogicalTags: [
        for (var port = 0; port < lookupPortCount; port++)
          Logic(name: 'lookupLogicalTag$port', width: logicalTagWidth)
      ],
      recoveryActive: Logic(name: 'recoveryActive'),
      recovery: ReadyAndValidInterface<RecoveryEvent<Logic>>(RecoveryEvent(
          Logic(name: 'recovery_data', width: physicalTagWidth),
          indexWidth: logicalTagWidth)),
      logicalCount: logicalCount,
    );
  }
}

/// A [Configurator] for [Scoreboard].
/// {@category Component Config}
class ScoreboardConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'tagged-state';

  /// Controls the number of independently tracked resources.
  final IntConfigKnob capacityKnob = IntConfigKnob(value: 4);

  /// Controls the number of combinational query ports.
  final IntConfigKnob queryPortCountKnob = IntConfigKnob(value: 2);

  @override
  final String name = 'Scoreboard';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Capacity': capacityKnob,
    'Query Port Count': queryPortCountKnob,
  });

  @override
  Module createModule() {
    final capacity = max(1, capacityKnob.value);
    final queryPortCount = max(1, queryPortCountKnob.value);
    final tagWidth = max(1, capacity.log2Ceil);
    return Scoreboard(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      markBusy: ReadyAndValidInterface<Logic>(
          Logic(name: 'markBusy_tag', width: tagWidth)),
      markReady:
          ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: tagWidth)),
      queryTags: [
        for (var port = 0; port < queryPortCount; port++)
          Logic(name: 'queryTag$port', width: tagWidth)
      ],
      capacity: capacity,
    );
  }
}

/// A [Configurator] for [SpeculationTagManager].
/// {@category Component Config}
class SpeculationTagManagerConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'tagged-recovery';

  /// Controls the number of independently tracked speculation contexts.
  final IntConfigKnob capacityKnob = IntConfigKnob(value: 4);

  @override
  final String name = 'Speculation Tag Manager';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs =
      UnmodifiableMapView({'Capacity': capacityKnob});

  @override
  Module createModule() {
    final capacity = max(1, capacityKnob.value);
    final tagWidth = max(1, capacity.log2Ceil);
    return SpeculationTagManager(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      allocation: ReadyAndValidInterface<SpeculationContext>(
          SpeculationContext(capacity: capacity)),
      release:
          ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: tagWidth)),
      capacity: capacity,
    );
  }
}

/// A [Configurator] for [StoreForwardSelector].
/// {@category Component Config}
class StoreForwardSelectorConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'tagged-memory';

  /// Controls the number of candidate stores.
  final IntConfigKnob entryCountKnob = IntConfigKnob(value: 4);

  /// Controls the width of the wrapping memory sequence.
  final IntConfigKnob sequenceWidthKnob = IntConfigKnob(value: 4);

  /// Controls the maximum number of simultaneously live sequences.
  final IntConfigKnob maximumLiveEntriesKnob = IntConfigKnob(value: 3);

  @override
  final String name = 'Store Forward Selector';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Entry Count': entryCountKnob,
    'Sequence Width': sequenceWidthKnob,
    'Maximum Live Entries': maximumLiveEntriesKnob,
  });

  @override
  Module createModule() {
    final entryCount = max(1, entryCountKnob.value);
    final sequenceWidth = max(2, sequenceWidthKnob.value);
    final maximumAllowedLive = (1 << (sequenceWidth - 1)) - 1;
    final maximumLiveEntries =
        min(max(1, maximumLiveEntriesKnob.value), maximumAllowedLive);
    return StoreForwardSelector(
      olderStores: Logic(name: 'olderStores', width: entryCount),
      addressMatches: Logic(name: 'addressMatches', width: entryCount),
      byteOverlaps: Logic(name: 'byteOverlaps', width: entryCount),
      fullCoverage: Logic(name: 'fullCoverage', width: entryCount),
      storeSequences: [
        for (var index = 0; index < entryCount; index++)
          Logic(name: 'storeSequence$index', width: sequenceWidth)
      ],
      maximumLiveEntries: maximumLiveEntries,
    );
  }
}

/// A [Configurator] for [TagGenerationTracker].
/// {@category Component Config}
class TagGenerationTrackerConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'tagged-recovery';

  /// Controls the number of independently generated tags.
  final IntConfigKnob capacityKnob = IntConfigKnob(value: 4);

  /// Controls the width of each wrapping generation counter.
  final IntConfigKnob generationWidthKnob = IntConfigKnob(value: 4);

  @override
  final String name = 'Tag Generation Tracker';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Capacity': capacityKnob,
    'Generation Width': generationWidthKnob,
  });

  @override
  Module createModule() {
    final capacity = max(1, capacityKnob.value);
    final generationWidth = max(1, generationWidthKnob.value);
    final tagWidth = max(1, capacity.log2Ceil);
    return TagGenerationTracker(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      release:
          ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: tagWidth)),
      lookupTag: Logic(name: 'lookupTag', width: tagWidth),
      observedIdentity:
          GenerationalTag(tagWidth: tagWidth, generationWidth: generationWidth),
      capacity: capacity,
      generationWidth: generationWidth,
    );
  }
}

/// A [Configurator] for [TaggedLifecycleTracker].
/// {@category Component Config}
class TaggedLifecycleTrackerConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'tagged-state';

  /// Controls the number of directly indexed lifecycle entries.
  final IntConfigKnob capacityKnob = IntConfigKnob(value: 4);

  /// Controls the owner metadata payload width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  /// Controls the width of the policy-defined cancellation reason.
  final IntConfigKnob reasonWidthKnob = IntConfigKnob(value: 1);

  @override
  final String name = 'Tagged Lifecycle Tracker';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Capacity': capacityKnob,
    'Data Width': dataWidthKnob,
    'Reason Width': reasonWidthKnob,
  });

  @override
  Module createModule() {
    final capacity = max(1, capacityKnob.value);
    final dataWidth = max(1, dataWidthKnob.value);
    final reasonWidth = max(1, reasonWidthKnob.value);
    final tagWidth = max(1, capacity.log2Ceil);
    return TaggedLifecycleTracker<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      allocation: ReadyAndValidInterface<Tagged<Logic>>(Tagged(
          Logic(name: 'allocation_data', width: dataWidth),
          tagWidth: tagWidth)),
      cancel: ReadyAndValidInterface<TagCancel>(
          TagCancel(tagWidth: tagWidth, reasonWidth: reasonWidth)),
      release:
          ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: tagWidth)),
      lookupTag: Logic(name: 'lookupTag', width: tagWidth),
      capacity: capacity,
    );
  }
}

/// A [Configurator] for [CombinationalTaggedStateTable].
/// {@category Component Config}
class CombinationalTaggedStateTableConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.memory;

  @override
  String get subcategory => 'tagged-state';

  /// Controls the number of directly indexed entries.
  final IntConfigKnob capacityKnob = IntConfigKnob(value: 4);

  /// Controls the stored payload width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  /// Controls whether a same-tag release wins over a same-cycle write.
  final ToggleConfigKnob releaseWinsKnob = ToggleConfigKnob(value: false);

  @override
  final String name = 'Combinational Tagged State Table';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Capacity': capacityKnob,
    'Data Width': dataWidthKnob,
    'Release Wins': releaseWinsKnob,
  });

  @override
  Module createModule() {
    final capacity = max(1, capacityKnob.value);
    final dataWidth = max(1, dataWidthKnob.value);
    final tagWidth = max(1, capacity.log2Ceil);
    return CombinationalTaggedStateTable<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      write: ReadyAndValidInterface<Tagged<Logic>>(Tagged(
          Logic(name: 'write_data', width: dataWidth),
          tagWidth: tagWidth)),
      release:
          ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: tagWidth)),
      lookupTag: Logic(name: 'lookupTag', width: tagWidth),
      capacity: capacity,
      collisionPolicy: releaseWinsKnob.value
          ? TaggedStateCollisionPolicy.releaseWins
          : TaggedStateCollisionPolicy.writeWins,
    );
  }
}

/// A [Configurator] for [TaggedStateTable].
/// {@category Component Config}
class TaggedStateTableConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.memory;

  @override
  String get subcategory => 'tagged-state';

  /// Controls the number of directly indexed entries.
  final IntConfigKnob capacityKnob = IntConfigKnob(value: 4);

  /// Controls the stored payload width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  /// Controls the fixed request-to-response lookup latency.
  final IntConfigKnob readLatencyKnob = IntConfigKnob(value: 1);

  /// Controls whether a same-tag release wins over a same-cycle write.
  final ToggleConfigKnob releaseWinsKnob = ToggleConfigKnob(value: false);

  @override
  final String name = 'Tagged State Table';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Capacity': capacityKnob,
    'Data Width': dataWidthKnob,
    'Read Latency': readLatencyKnob,
    'Release Wins': releaseWinsKnob,
  });

  @override
  Module createModule() {
    final capacity = max(1, capacityKnob.value);
    final dataWidth = max(1, dataWidthKnob.value);
    final readLatency = max(1, readLatencyKnob.value);
    final tagWidth = max(1, capacity.log2Ceil);
    return TaggedStateTable<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      write: ReadyAndValidInterface<Tagged<Logic>>(Tagged(
          Logic(name: 'write_data', width: dataWidth),
          tagWidth: tagWidth)),
      release:
          ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: tagWidth)),
      lookupEnable: Logic(name: 'lookupEnable'),
      lookupTag: Logic(name: 'lookupTag', width: tagWidth),
      capacity: capacity,
      readLatency: readLatency,
      collisionPolicy: releaseWinsKnob.value
          ? TaggedStateCollisionPolicy.releaseWins
          : TaggedStateCollisionPolicy.writeWins,
    );
  }
}

/// A [Configurator] for [typed.AssociativeMatcher].
/// {@category Component Config}
class AssociativeMatcherConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.memory;

  @override
  String get subcategory => 'associative';

  /// Controls the number of associatively compared candidates.
  final IntConfigKnob entryCountKnob = IntConfigKnob(value: 4);

  /// Controls the width of every query and stored key.
  final IntConfigKnob keyWidthKnob = IntConfigKnob(value: 8);

  @override
  final String name = 'Associative Matcher';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Entry Count': entryCountKnob,
    'Key Width': keyWidthKnob,
  });

  @override
  Module createModule() {
    final entryCount = max(1, entryCountKnob.value);
    final keyWidth = max(1, keyWidthKnob.value);
    return typed.AssociativeMatcher<Logic>(
      query: Logic(name: 'query', width: keyWidth),
      storedKeys: [
        for (var index = 0; index < entryCount; index++)
          Logic(name: 'storedKey$index', width: keyWidth)
      ],
      validMask: Logic(name: 'validMask', width: entryCount),
    );
  }
}

/// A [Configurator] for packed associative match selection.
/// {@category Component Config}
class AssociativeMatchSelectorConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.memory;

  @override
  String get subcategory => 'associative';

  /// Controls the number of selectable entries.
  final IntConfigKnob entryCountKnob = IntConfigKnob(value: 4);

  /// Controls whether explicit per-entry selection values are supplied.
  ///
  /// When disabled, entry indices are used, so the default selects the
  /// lowest matching index.
  final ToggleConfigKnob useSelectionValuesKnob =
      ToggleConfigKnob(value: false);

  /// Controls the width of each selection value when enabled.
  final IntConfigKnob valueWidthKnob = IntConfigKnob(value: 4);

  @override
  final String name = 'Associative Match Selector';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Entry Count': entryCountKnob,
    'Use Selection Values': useSelectionValuesKnob,
    'Value Width': valueWidthKnob,
  });

  @override
  Module createModule() {
    final entryCount = max(1, entryCountKnob.value);
    final valueWidth = max(1, valueWidthKnob.value);
    // Keep the index-only configuration free of selection-value ports.
    // ignore: deprecated_member_use_from_same_package
    return AssociativeMatchSelector(
      matchVector: Logic(name: 'matchVector', width: entryCount),
      selectionValues: useSelectionValuesKnob.value
          ? [
              for (var index = 0; index < entryCount; index++)
                Logic(name: 'selectionValue$index', width: valueWidth)
            ]
          : null,
    );
  }
}

/// A [Configurator] for [CombinationalMissStatusTable].
/// {@category Component Config}
class CombinationalMissStatusTableConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.memory;

  @override
  String get subcategory => 'miss-status';

  /// Controls the number of distinct cache-line misses.
  final IntConfigKnob capacityKnob = IntConfigKnob(value: 4);

  /// Controls the maximum number of requests merged into one line miss.
  final IntConfigKnob maximumMergesKnob = IntConfigKnob(value: 2);

  /// Controls the width of cache-line addresses.
  final IntConfigKnob lineAddressWidthKnob = IntConfigKnob(value: 8);

  /// Controls the width of the internal transaction tag.
  final IntConfigKnob transactionTagWidthKnob = IntConfigKnob(value: 4);

  /// Controls the width of caller-defined miss metadata.
  final IntConfigKnob metadataWidthKnob = IntConfigKnob(value: 4);

  @override
  final String name = 'Combinational Miss Status Table';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Capacity': capacityKnob,
    'Maximum Merges': maximumMergesKnob,
    'Line Address Width': lineAddressWidthKnob,
    'Transaction Tag Width': transactionTagWidthKnob,
    'Metadata Width': metadataWidthKnob,
  });

  @override
  Module createModule() {
    final capacity = max(1, capacityKnob.value);
    final maximumMerges = max(1, maximumMergesKnob.value);
    final lineAddressWidth = max(1, lineAddressWidthKnob.value);
    final transactionTagWidth = max(1, transactionTagWidthKnob.value);
    final metadataWidth = max(1, metadataWidthKnob.value);
    final indexWidth = max(1, capacity.log2Ceil);
    final mergeCountWidth = max(1, (maximumMerges + 1).log2Ceil);
    MissStatusEntry<Logic> entry(String entryName) =>
        MissStatusEntry(Logic(name: entryName, width: metadataWidth),
            lineAddressWidth: lineAddressWidth,
            transactionTagWidth: transactionTagWidth,
            mergeCountWidth: mergeCountWidth);
    return CombinationalMissStatusTable<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      acquire: ReadyAndValidInterface<MissStatusEntry<Logic>>(
          entry('acquire_metadata')),
      release:
          ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: indexWidth)),
      issue:
          ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: indexWidth)),
      complete:
          ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: indexWidth)),
      lookupLineAddress:
          Logic(name: 'lookupLineAddress', width: lineAddressWidth),
      capacity: capacity,
      maximumMerges: maximumMerges,
    );
  }
}

/// A [Configurator] for [MissStatusTable].
/// {@category Component Config}
class MissStatusTableConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.memory;

  @override
  String get subcategory => 'miss-status';

  /// Controls the number of distinct cache-line misses.
  final IntConfigKnob capacityKnob = IntConfigKnob(value: 4);

  /// Controls the maximum number of requests merged into one line miss.
  final IntConfigKnob maximumMergesKnob = IntConfigKnob(value: 2);

  /// Controls the width of cache-line addresses.
  final IntConfigKnob lineAddressWidthKnob = IntConfigKnob(value: 8);

  /// Controls the width of the internal transaction tag.
  final IntConfigKnob transactionTagWidthKnob = IntConfigKnob(value: 4);

  /// Controls the width of caller-defined miss metadata.
  final IntConfigKnob metadataWidthKnob = IntConfigKnob(value: 4);

  /// Controls fixed metadata lookup latency.
  final IntConfigKnob readLatencyKnob = IntConfigKnob(value: 1);

  @override
  final String name = 'Miss Status Table';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Capacity': capacityKnob,
    'Maximum Merges': maximumMergesKnob,
    'Line Address Width': lineAddressWidthKnob,
    'Transaction Tag Width': transactionTagWidthKnob,
    'Metadata Width': metadataWidthKnob,
    'Read Latency': readLatencyKnob,
  });

  @override
  Module createModule() {
    final capacity = max(1, capacityKnob.value);
    final maximumMerges = max(1, maximumMergesKnob.value);
    final lineAddressWidth = max(1, lineAddressWidthKnob.value);
    final transactionTagWidth = max(1, transactionTagWidthKnob.value);
    final metadataWidth = max(1, metadataWidthKnob.value);
    final indexWidth = max(1, capacity.log2Ceil);
    final mergeCountWidth = max(1, (maximumMerges + 1).log2Ceil);
    final entry = MissStatusEntry(
      Logic(name: 'acquire_metadata', width: metadataWidth),
      lineAddressWidth: lineAddressWidth,
      transactionTagWidth: transactionTagWidth,
      mergeCountWidth: mergeCountWidth,
    );
    return MissStatusTable<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      acquire: ReadyAndValidInterface<MissStatusEntry<Logic>>(entry),
      release:
          ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: indexWidth)),
      issue:
          ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: indexWidth)),
      complete:
          ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: indexWidth)),
      lookupEnable: Logic(name: 'lookupEnable'),
      lookupLineAddress:
          Logic(name: 'lookupLineAddress', width: lineAddressWidth),
      capacity: capacity,
      maximumMerges: maximumMerges,
      readLatency: max(1, readLatencyKnob.value),
    );
  }
}
