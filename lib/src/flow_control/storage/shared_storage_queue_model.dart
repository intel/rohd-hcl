// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// shared_storage_queue_model.dart
// Cycle-equivalent software model of SharedStorageQueue.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Selects how a shared-storage queue is implemented.
enum SharedStorageQueueImplementation {
  /// Structural ROHD hardware that can be exported.
  rtl,

  /// A cycle-equivalent Dart model for simulation only.
  model,
}

/// Zone-scoped default for [SharedStorageQueueImplementation].
abstract final class SharedStorageQueueImplementationScope {
  static final Object _zoneKey = Object();

  /// The implementation selected by the innermost enclosing [run].
  static SharedStorageQueueImplementation get current =>
      Zone.current[_zoneKey] as SharedStorageQueueImplementation? ??
      SharedStorageQueueImplementation.rtl;

  /// Runs [body] with [implementation] as the default.
  static T run<T>(
    SharedStorageQueueImplementation implementation,
    T Function() body,
  ) =>
      runZoned(body, zoneValues: {_zoneKey: implementation});
}

/// A Dart model of `SharedStorageChannelTracking`.
class SharedStorageChannelTrackingModel {
  /// The channel tracked.
  final int channelId;

  /// Width of entry indices.
  final int indexWidth;

  /// Occupancy counter wrap point.
  late final int _maxOccupancy = 1 << indexWidth;

  /// Number of entries in this channel.
  int occupancy = 0;

  /// Index at the head of this channel.
  int firstIndex = 0;

  /// Index at the tail of this channel.
  int lastIndex = 0;

  /// The head index after the pending edge.
  int nextFirstIndex = 0;

  /// Whether [nextFirstIndex] is usable.
  bool nextFirstIndexValid = false;

  /// Whether a push and pop occur together with one entry stored.
  bool bypass = false;

  bool _push = false;
  bool _pop = false;
  int _pushIndex = 0;

  /// Creates a channel tracking model.
  SharedStorageChannelTrackingModel(this.channelId, {required this.indexWidth});

  /// Whether the channel has no entries.
  bool get empty => occupancy == 0;

  /// Clears all state.
  @mustCallSuper
  void reset() {
    occupancy = 0;
    firstIndex = 0;
    lastIndex = 0;
  }

  /// Computes the combinational next-head values for a pending edge.
  @mustCallSuper
  void prepare({
    required bool push,
    required int pushIndex,
    required bool pop,
    required int popReplacementIndex,
  }) {
    _push = push;
    _pop = pop;
    _pushIndex = pushIndex;
    bypass = false;
    if (empty && push) {
      nextFirstIndexValid = true;
      nextFirstIndex = pushIndex;
    } else if (push && pop && occupancy == 1) {
      nextFirstIndexValid = true;
      nextFirstIndex = pushIndex;
      bypass = true;
    } else if (pop && occupancy >= 2) {
      nextFirstIndexValid = true;
      nextFirstIndex = popReplacementIndex;
    } else {
      nextFirstIndexValid = !empty;
      nextFirstIndex = firstIndex;
    }
  }

  /// Commits the edge prepared by [prepare].
  @mustCallSuper
  void apply() {
    final next = occupancy + (_push ? 1 : 0) - (_pop ? 1 : 0);
    final range = _maxOccupancy + 1;
    occupancy = next > _maxOccupancy
        ? (next - _maxOccupancy - 1) % range
        : next < 0
            ? _maxOccupancy - ((-next - 1) % range)
            : next;
    firstIndex = nextFirstIndex;
    if (_push) {
      lastIndex = _pushIndex;
    }
  }
}

/// A cycle-equivalent Dart model of `SharedStorageQueue`.
///
/// Subclasses mirror the hardware subclasses: [createChannelTracking] mirrors
/// `buildChannelTracking`, [isArbitable] mirrors `arbitable`, and
/// [popFromDataQueue] mirrors the module hook of the same name. Each clock
/// edge first prepares every next-state value from pre-edge state, then
/// applies it, matching read-before-write register-file behavior.
class SharedStorageQueueModel {
  /// Number of independent channels.
  final int numChannels;

  /// Number of shared entries.
  final int numEntries;

  /// Width of entry indices.
  final int indexWidth;

  /// Width of the push channel.
  final int channelWidth;

  /// Width of stored payloads.
  final int dataWidth;

  /// Reports hardware checker violations.
  final void Function(String message) onError;

  /// Sampled reset.
  LogicValue reset = LogicValue.x;

  /// Sampled push request.
  LogicValue push = LogicValue.x;

  /// Sampled push channel.
  LogicValue pushChannel = LogicValue.x;

  /// Sampled push payload.
  LogicValue pushData = LogicValue.x;

  /// Sampled pop request.
  LogicValue pop = LogicValue.x;

  LogicValue _channelEnable = LogicValue.x;
  final List<bool> _enabled;

  /// Whether the model state is known.
  bool get known => _known;
  bool _known = false;

  /// Free entry indices.
  late final FifoSoftwareModel<int> freeIndices = FifoSoftwareModel<int>(
    numEntries,
    resetFill: 0,
    initialValues: List.generate(numEntries, (i) => i),
  );

  /// Linked-list successor of each entry.
  late final List<int> nextPointers = List.filled(numEntries, 0);

  /// Stored payloads.
  late final List<LogicValue> payloads = List.filled(numEntries, _zeroData);

  late final LogicValue _zeroData = LogicValue.filled(
    dataWidth,
    LogicValue.zero,
  );

  /// Round-robin selection over arbitable channels.
  late final MaskRoundRobinArbiterModel arbiter = MaskRoundRobinArbiterModel(
    numChannels,
  );

  /// Per-channel trackers built by [createChannelTracking].
  late final List<SharedStorageChannelTrackingModel> channels = [
    for (var i = 0; i < numChannels; i++) createChannelTracking(i),
  ];

  bool _arbitrationDirty = true;
  bool _grantKnown = false;
  int? _grant;

  /// Creates a queue model.
  SharedStorageQueueModel({
    required this.numChannels,
    required this.numEntries,
    required this.indexWidth,
    required this.channelWidth,
    required this.dataWidth,
    required this.onError,
  }) : _enabled = List.filled(numChannels, false);

  /// Sampled channel enables.
  LogicValue get channelEnable => _channelEnable;

  set channelEnable(LogicValue value) {
    if (value == _channelEnable) {
      return;
    }
    _channelEnable = value;
    _arbitrationDirty = true;
    if (value.isValid) {
      final bits = value.toBigInt();
      for (var i = 0; i < numChannels; i++) {
        _enabled[i] = (bits >> i).isOdd;
      }
    }
  }

  /// Builds the tracker for [channel].
  @protected
  @visibleForOverriding
  SharedStorageChannelTrackingModel createChannelTracking(int channel) =>
      SharedStorageChannelTrackingModel(channel, indexWidth: indexWidth);

  /// Whether [channel] may be selected for popping.
  @protected
  @visibleForOverriding
  bool isArbitable(int channel) =>
      !channels[channel].empty && _enabled[channel];

  /// Whether arbitration inputs are known; subclasses may add conditions.
  @protected
  @visibleForOverriding
  bool get arbitrationInputsKnown => _channelEnable.isValid;

  /// Whether the selected entry leaves the data queue at this edge.
  @protected
  @visibleForOverriding
  bool? popFromDataQueue() => pop.knownBool;

  /// Marks state-derived arbitration as stale.
  @protected
  void invalidateArbitration() => _arbitrationDirty = true;

  /// Whether the current grant is known.
  bool get grantKnown => _known && _grantKnown;

  /// The granted channel, or `null` if no channel is granted.
  int? get grant => _grant;

  /// The popped channel number presented by the hardware.
  int get popChannelIndex => _grant ?? 0;

  /// The popped entry index, or `null` when no channel is granted.
  int? get popIndex => _grant == null ? null : channels[_grant!].firstIndex;

  /// The next free entry index.
  int get pushIndex => freeIndices.readData;

  /// Whether no entries are free.
  bool get full => freeIndices.empty;

  /// Reads a combinationally addressed register file the way hardware does.
  @protected
  LogicValue readPort(
    List<LogicValue> storage, {
    required bool? enable,
    required int? address,
  }) {
    final width = storage.first.width;
    if (enable == false) {
      return LogicValue.filled(width, LogicValue.zero);
    }
    if (enable == null || address == null) {
      return LogicValue.filled(width, LogicValue.x);
    }
    return address < storage.length
        ? storage[address]
        : LogicValue.filled(width, LogicValue.zero);
  }

  /// The payload read at [popIndex] when popping from the data queue.
  LogicValue get popData =>
      readPort(payloads, enable: popFromDataQueue(), address: popIndex);

  /// Refreshes subclass values that [isArbitable] depends on.
  @protected
  @visibleForOverriding
  void beforeArbitration() {}

  /// Recomputes combinational values from state and current inputs.
  @mustCallSuper
  void evaluate() {
    if (!_known) {
      return;
    }
    if (_arbitrationDirty) {
      _arbitrationDirty = false;
      beforeArbitration();
      _grantKnown = arbitrationInputsKnown;
      _grant = _grantKnown ? arbiter.select(isArbitable) : null;
    }
  }

  /// Forces all state and outputs to unknown until the next reset.
  void invalidate() {
    _known = false;
    _grantKnown = false;
    _grant = null;
    _stateVersion++;
  }

  /// Changes whenever clocked state may have changed.
  int get stateVersion => _stateVersion;
  int _stateVersion = 0;

  /// Restores reset state.
  @protected
  @mustCallSuper
  void resetState() {
    freeIndices.reset();
    nextPointers.fillRange(0, numEntries, 0);
    payloads.fillRange(0, numEntries, _zeroData);
    arbiter.reset();
    for (final channel in channels) {
      channel.reset();
    }
  }

  /// Computes subclass next state from pre-edge state.
  ///
  /// Returns `false` if a required control is unknown.
  @protected
  @visibleForOverriding
  bool prepareExtensions({
    required int? pushChannelIndex,
    required int pushEntry,
    required bool popFromData,
  }) =>
      true;

  /// Applies subclass next state computed by [prepareExtensions].
  @protected
  @visibleForOverriding
  void applyExtensions() {}

  /// Applies one rising clock edge using the sampled inputs.
  void clockEdge() {
    _stateVersion++;
    final resetValue = reset.knownBool;
    if (resetValue == null) {
      invalidate();
      return;
    }
    if (resetValue) {
      resetState();
      _known = true;
      _arbitrationDirty = true;
      return;
    }
    if (!_known) {
      return;
    }
    _arbitrationDirty = true;
    evaluate();
    if (!_commit()) {
      invalidate();
    }
    _arbitrationDirty = true;
  }

  bool _commit() {
    final pushing = push.knownBool;
    final popping = pop.knownBool;
    if (pushing == null || popping == null || !_grantKnown) {
      return false;
    }
    if (popping && _grant == null) {
      return false;
    }
    int? pushChannelIndex;
    if (pushing) {
      if (!pushChannel.isValid) {
        return false;
      }
      final channel = pushChannel.toBigInt();
      if (channel >= BigInt.from(numChannels)) {
        return false;
      }
      pushChannelIndex = channel.toInt();
    }
    final popFromData = popFromDataQueue();
    if (popFromData == null) {
      return false;
    }
    final pushEntry = freeIndices.readData;
    final popEntry = popIndex;
    final popReplacementIndex =
        popFromData && popEntry! < numEntries ? nextPointers[popEntry] : 0;

    for (final channel in channels) {
      channel.prepare(
        push: channel.channelId == pushChannelIndex,
        pushIndex: pushEntry,
        pop: popFromData && channel.channelId == _grant,
        popReplacementIndex: popReplacementIndex,
      );
    }
    if (!prepareExtensions(
      pushChannelIndex: pushChannelIndex,
      pushEntry: pushEntry,
      popFromData: popFromData,
    )) {
      return false;
    }

    if (pushing && freeIndices.empty) {
      onError('pushed while no entries were free');
    }
    if (popFromData && freeIndices.full && !pushing) {
      onError('released an entry while every entry was free');
    }

    if (pushChannelIndex != null) {
      final tail = channels[pushChannelIndex];
      if (!tail.empty && tail.lastIndex < numEntries) {
        nextPointers[tail.lastIndex] = pushEntry;
      }
      if (pushEntry < numEntries) {
        payloads[pushEntry] = pushData;
      }
    }
    freeIndices.commit(write: popFromData, read: pushing, writeData: popEntry);
    arbiter.commit(_grant);
    for (final channel in channels) {
      channel.apply();
    }
    applyExtensions();
    return true;
  }
}
