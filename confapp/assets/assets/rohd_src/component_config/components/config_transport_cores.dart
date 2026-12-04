// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// config_transport_cores.dart
// Configurators for transport action cores and their ready/valid shells.
//
// 2026 December 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// A [Configurator] for a transport action core and its ready/valid shell.
///
/// The `Boundary` knob selects the protocol-neutral core, whose actions the
/// parent drives directly, or the ready/valid shell attached to that core.
abstract class _TransportCoreConfigurator extends Configurator {
  /// Selects the action core or its ready/valid shell.
  final boundaryKnob = ChoiceConfigKnob(ConfiguratorBoundary.values,
      value: ConfiguratorBoundary.readyValid);

  /// Controls the payload width.
  final IntConfigKnob dataWidthKnob = PositiveIntConfigKnob(value: 8);

  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'control';

  bool get _actions => boundaryKnob.value == ConfiguratorBoundary.actions;

  int get _dataWidth => max(1, dataWidthKnob.value);

  Logic _data(String name) => Logic(name: name, width: _dataWidth);
}

/// A [Configurator] for [StorageQueue] and [ReadyValidStorageQueue].
/// {@category Component Config}
class StorageQueueConfigurator extends _TransportCoreConfigurator {
  /// Controls the number of entries held by the storage.
  final IntConfigKnob depthKnob = PositiveIntConfigKnob(value: 4);

  /// Controls the number of elastic stages after the storage.
  final IntConfigKnob outputBufferDepthKnob = IntConfigKnob(value: 1);

  @override
  Module createModule() {
    final depth = max(1, depthKnob.value);
    final outputBufferDepth = max(0, outputBufferDepthKnob.value);
    if (_actions) {
      return StorageQueue<Logic>(
        clk: Logic(name: 'clk'),
        reset: Logic(name: 'reset'),
        enqueue: Logic(name: 'enqueue'),
        enqueueData: _data('enqueueData'),
        dequeue: Logic(name: 'dequeue'),
        storageDepth: depth,
        outputBufferDepth: outputBufferDepth,
      );
    }
    return ReadyValidStorageQueue<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      upstream: ReadyAndValidInterface<Logic>(_data('input')),
      downstream: ReadyAndValidInterface<Logic>(_data('output')),
      storageDepth: depth,
      outputBufferDepth: outputBufferDepth,
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Boundary': boundaryKnob,
        'Data Width': dataWidthKnob,
        'Depth': depthKnob,
        'Output Buffer Depth': outputBufferDepthKnob,
      };

  @override
  String get name => 'Storage Queue';
}

/// A [Configurator] for [QueueBank] and [ReadyValidQueueBank].
/// {@category Component Config}
class QueueBankConfigurator extends _TransportCoreConfigurator {
  /// Controls the number of independent queues.
  final IntConfigKnob queueCountKnob = PositiveIntConfigKnob(value: 2);

  /// Controls the number of entries held by each queue's storage.
  final IntConfigKnob depthKnob = PositiveIntConfigKnob(value: 2);

  @override
  Module createModule() {
    final queueCount = max(1, queueCountKnob.value);
    final depth = max(1, depthKnob.value);
    if (_actions) {
      return QueueBank<Logic>(
        clk: Logic(name: 'clk'),
        reset: Logic(name: 'reset'),
        enqueue: Logic(name: 'enqueue'),
        enqueueQueue:
            Logic(name: 'enqueueQueue', width: max(1, queueCount.log2Ceil)),
        enqueueData: _data('enqueueData'),
        dequeue: Logic(name: 'dequeue', width: queueCount),
        storageDepths: List.filled(queueCount, depth),
      );
    }
    return ReadyValidQueueBank<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      enqueue: ReadyAndValidInterface<PoolRequest<Logic>>(
          PoolRequest<Logic>(_data('data'), poolCount: queueCount)),
      downstreams: [
        for (var queue = 0; queue < queueCount; queue++)
          ReadyAndValidInterface<Logic>(_data('output')),
      ],
      storageDepth: depth,
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Boundary': boundaryKnob,
        'Data Width': dataWidthKnob,
        'Queue Count': queueCountKnob,
        'Depth': depthKnob,
      };

  @override
  String get name => 'Queue Bank';
}

/// A [Configurator] for [CountedQueue] and [ReadyValidCountedQueue].
/// {@category Component Config}
class CountedQueueConfigurator extends _TransportCoreConfigurator {
  /// Controls the number of lanes stored or offered by one action.
  final IntConfigKnob laneCountKnob = PositiveIntConfigKnob(value: 2);

  /// Controls the number of lanes the queue retains.
  final IntConfigKnob capacityKnob = PositiveIntConfigKnob(value: 4);

  CompactedLanes<Logic> _lanes(String name, int laneCount) =>
      CompactedLanes<Logic>(
        TypedLogicArray<Logic, LogicValue>(
          [laneCount],
          ({name}) => Logic(name: name, width: _dataWidth),
          name: name,
        ),
        countWidth: (laneCount + 1).log2Ceil,
        name: name,
      );

  @override
  Module createModule() {
    final laneCount = max(1, laneCountKnob.value);
    final capacity = max(1, capacityKnob.value);
    final dequeueCount =
        Logic(name: 'dequeueCount', width: (laneCount + 1).log2Ceil);
    if (_actions) {
      return CountedQueue<Logic>(
        clk: Logic(name: 'clk'),
        reset: Logic(name: 'reset'),
        enqueue: Logic(name: 'enqueue'),
        enqueueData: _lanes('lanes', laneCount),
        dequeue: Logic(name: 'dequeue'),
        dequeueCount: dequeueCount,
        capacity: capacity,
      );
    }
    return ReadyValidCountedQueue<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      upstream: ReadyAndValidInterface(_lanes('lanes', laneCount)),
      downstream: ReadyAndValidInterface(_lanes('lanes', laneCount)),
      dequeueCount: dequeueCount,
      capacity: capacity,
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Boundary': boundaryKnob,
        'Data Width': dataWidthKnob,
        'Lane Count': laneCountKnob,
        'Capacity': capacityKnob,
      };

  @override
  String get name => 'Counted Queue';
}

/// A [Configurator] for [RamLifo] and [ReadyValidRamLifo].
/// {@category Component Config}
class RamLifoConfigurator extends _TransportCoreConfigurator {
  /// Controls the number of entries the stack retains.
  final IntConfigKnob depthKnob = PositiveIntConfigKnob(value: 4);

  @override
  Module createModule() {
    final depth = max(1, depthKnob.value);
    if (_actions) {
      return RamLifo<Logic>(
        clk: Logic(name: 'clk'),
        reset: Logic(name: 'reset'),
        push: Logic(name: 'push'),
        pushData: _data('pushData'),
        pop: Logic(name: 'pop'),
        depth: depth,
        memoryFunctor: synchronousRegisterFileFunctor,
      );
    }
    return ReadyValidRamLifo<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      upstream: ReadyAndValidInterface<Logic>(_data('input')),
      downstream: ReadyAndValidInterface<Logic>(_data('output')),
      depth: depth,
      memoryFunctor: synchronousRegisterFileFunctor,
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Boundary': boundaryKnob,
        'Data Width': dataWidthKnob,
        'Depth': depthKnob,
      };

  @override
  String get name => 'RAM-Backed Stack';
}

/// A [Configurator] for [FramedResourceOwner] and
/// [ReadyValidFramedResourceOwner].
///
/// Bit zero of a beat marks the first beat of a frame and bit one the final
/// beat.
/// {@category Component Config}
class FramedResourceOwnerConfigurator extends _TransportCoreConfigurator {
  /// Controls the number of resources that can be named.
  final IntConfigKnob resourceCountKnob = PositiveIntConfigKnob(value: 4);

  @override
  int get _dataWidth => max(2, dataWidthKnob.value);

  static Logic _isFirst(Logic beat) => beat[0];

  static Logic _isFinal(Logic beat) => beat[1];

  @override
  Module createModule() {
    final resourceCount = max(1, resourceCountKnob.value);
    final resourceWidth = max(1, resourceCount.log2Ceil);
    if (_actions) {
      return FramedResourceOwner<Logic>(
        clk: Logic(name: 'clk'),
        reset: Logic(name: 'reset'),
        beatValid: Logic(name: 'beatValid'),
        beat: _data('beat'),
        transfer: Logic(name: 'transfer'),
        allocate: Logic(name: 'allocate'),
        allocatedResource:
            Logic(name: 'allocatedResource', width: resourceWidth),
        takeRelease: Logic(name: 'takeRelease'),
        resourceCount: resourceCount,
        isFirst: _isFirst,
        isFinal: _isFinal,
      );
    }
    return ReadyValidFramedResourceOwner<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      upstream: IrrevocableReadyValidInterface<Logic>(_data('input')),
      downstream: ReadyAndValidInterface<Logic>(_data('output')),
      allocation: IrrevocableReadyValidInterface<Logic>(
          Logic(name: 'allocation', width: resourceWidth)),
      release: ReadyAndValidInterface<TagRelease>(
          TagRelease(tagWidth: resourceWidth)),
      resourceCount: resourceCount,
      isFirst: _isFirst,
      isFinal: _isFinal,
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Boundary': boundaryKnob,
        'Data Width': dataWidthKnob,
        'Resource Count': resourceCountKnob,
      };

  @override
  String get name => 'Framed Resource Owner';
}

/// A [Configurator] for [RecoveryBarrier] and [ReadyValidRecoveryBarrier].
/// {@category Component Config}
class RecoveryBarrierConfigurator extends _TransportCoreConfigurator {
  /// Controls the number of recovery participants.
  final IntConfigKnob participantCountKnob = PositiveIntConfigKnob(value: 2);

  @override
  Module createModule() {
    final participantCount = max(1, participantCountKnob.value);
    Logic participants(String name) =>
        Logic(name: name, width: participantCount);
    if (_actions) {
      return RecoveryBarrier<Logic>(
        clk: Logic(name: 'clk'),
        reset: Logic(name: 'reset'),
        request: Logic(name: 'request'),
        requestContext: _data('requestContext'),
        participantReady: participants('participantReady'),
        participantDone: participants('participantDone'),
        participantFailed: participants('participantFailed'),
        complete: Logic(name: 'complete'),
      );
    }
    return ReadyValidRecoveryBarrier<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      request: ReadyAndValidInterface<Logic>(_data('request')),
      participantReady: participants('participantReady'),
      participantDone: participants('participantDone'),
      participantFailed: participants('participantFailed'),
      completion: ReadyAndValidInterface<Logic>(_data('completion')),
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Boundary': boundaryKnob,
        'Context Width': dataWidthKnob,
        'Participant Count': participantCountKnob,
      };

  @override
  String get name => 'Recovery Barrier';
}

/// A [Configurator] for [TokenBucket] and [ReadyValidTokenBucket].
/// {@category Component Config}
class TokenBucketConfigurator extends _TransportCoreConfigurator {
  /// Controls the largest token balance.
  final IntConfigKnob capacityKnob = PositiveIntConfigKnob(value: 8);

  /// Controls the tokens added by each refill.
  final IntConfigKnob refillAmountKnob = PositiveIntConfigKnob(value: 1);

  /// Controls the number of cycles between refills.
  final IntConfigKnob refillPeriodKnob = PositiveIntConfigKnob(value: 4);

  @override
  String get subcategory => 'credit';

  @override
  Module createModule() {
    final capacity = max(1, capacityKnob.value);
    final refillAmount = min(capacity, max(1, refillAmountKnob.value));
    final refillPeriod = max(1, refillPeriodKnob.value);
    final cost = Logic(name: 'cost', width: (capacity + 1).log2Ceil);
    if (_actions) {
      return TokenBucket(
        clk: Logic(name: 'clk'),
        reset: Logic(name: 'reset'),
        spend: Logic(name: 'spend'),
        cost: cost,
        capacity: capacity,
        refillAmount: refillAmount,
        refillPeriod: refillPeriod,
      );
    }
    return ReadyValidTokenBucket<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      upstream: ReadyValidInterface<Logic>(_data('input'),
          contract: ReadyValidContract.validThenReady),
      downstream: ReadyAndValidInterface<Logic>(_data('output')),
      cost: cost,
      capacity: capacity,
      refillAmount: refillAmount,
      refillPeriod: refillPeriod,
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Boundary': boundaryKnob,
        'Data Width': dataWidthKnob,
        'Capacity': capacityKnob,
        'Refill Amount': refillAmountKnob,
        'Refill Period': refillPeriodKnob,
      };

  @override
  String get name => 'Token Bucket';
}
