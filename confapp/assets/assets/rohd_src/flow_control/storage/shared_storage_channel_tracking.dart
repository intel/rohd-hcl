// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// shared_storage_channel_tracking.dart
// Head and tail tracking for one channel of a SharedStorageQueue.
//
// 2026 December 2
// Author: Max Korbel <max.korbel@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Tracks the head and tail indices of a single channel in a
/// [SharedStorageQueue].
class SharedStorageChannelTracking extends Module {
  /// The first index in the channel's queue, if not [empty].
  Logic get firstIndex => output('firstIndex');

  /// The last index in the channel's queue, if not [empty].
  Logic get lastIndex => output('lastIndex');

  /// Indicates that there are no elements tracked by this channel.
  Logic get empty => output('empty');

  /// The width of indices.
  final int indexWidth;

  /// The channel being tracked by this module.
  final int channelId;

  /// The [firstIndex] in the next cycle;
  Logic get nextFirstIndex => output('nextFirstIndex');

  /// Indicates that the [nextFirstIndex] is valid to be used.
  Logic get nextFirstIndexValid => output('nextFirstIndexValid');

  /// Indicates that a push and pop are occurring simultaneously with occupancy
  /// 1, so if you need to use the [nextFirstIndex] data, you should grab it
  /// from the write port directly.
  late final Logic bypass = addOutput('bypass');

  /// The clock.
  @protected
  late final Logic clk;

  /// The reset.
  @protected
  late final Logic reset;

  /// Indicates that an entry is being pushed to the shared queue on this
  /// channel.
  @protected
  late final Logic push;

  /// The index being pushed to the shared queue.
  @protected
  late final Logic pushIndex;

  /// Indicates that an entry is being popped from the shared queue on this
  /// channel.
  @protected
  late final Logic pop;

  /// The index that should be used as the new head of the queue when an entry
  /// is popped from the shared queue.
  @protected
  late final Logic popReplacementIndex;

  /// Creates a tracker for a single channel in a large shared queue.
  ///
  /// The [popReplacementIndex] is the new head of the queue for this channel
  /// from storage.
  SharedStorageChannelTracking(
    this.channelId, {
    required this.indexWidth,
    required Logic clk,
    required Logic reset,
    required Logic push,
    required Logic pushIndex,
    required Logic pop,
    required Logic popReplacementIndex,
    SharedStorageOccupancyObserver? occupancyObserver,
  }) : super(name: 'ch${channelId}_tracking') {
    this.clk = addInput('clk', clk);
    this.reset = addInput('reset', reset);
    this.push = addInput('push', push);
    this.pushIndex = addInput('pushIndex', pushIndex, width: pushIndex.width);
    this.pop = addInput('pop', pop);
    this.popReplacementIndex = addInput(
      'popReplacementIndex',
      popReplacementIndex,
      width: popReplacementIndex.width,
    );
    addOutput('firstIndex', width: indexWidth);
    addOutput('lastIndex', width: indexWidth);
    addOutput('empty');
    addOutput('nextFirstIndex', width: indexWidth);
    addOutput('nextFirstIndexValid');

    _buildLogic(occupancyObserver);
  }

  void _buildLogic(SharedStorageOccupancyObserver? occupancyObserver) {
    final occupancyIncrInterfaces = [
      SumInterface(fixedAmount: 1, hasEnable: true, width: 1)
        ..enable!.gets(push),
      SumInterface(fixedAmount: 1, increments: false, hasEnable: true, width: 1)
        ..enable!.gets(pop),
    ];

    final maxValue = 1 << indexWidth;
    final occupancyCounter = Counter(
      clk: clk,
      reset: reset,
      maxValue: maxValue,
      occupancyIncrInterfaces,
    );

    final occupancy = occupancyCounter.count.named('occupancy');

    occupancyObserver?.call(occupancy, maxValue);

    empty <= occupancy.eq(0);

    Combinational([
      Case(
        Const(1),
        conditionalType: ConditionalType.priority,
        [
          CaseItem(empty & push, [
            nextFirstIndexValid < 1,
            nextFirstIndex < pushIndex,
            bypass < 0,
          ]),
          CaseItem(push & pop & occupancy.eq(1), [
            nextFirstIndexValid < 1,
            nextFirstIndex < pushIndex,
            bypass < 1,
          ]),
          CaseItem(pop & occupancy.gte(2), [
            nextFirstIndexValid < 1,
            nextFirstIndex < popReplacementIndex,
            bypass < 0,
          ]),
          CaseItem(empty, [
            nextFirstIndexValid < 0,
            nextFirstIndex < firstIndex,
            bypass < 0,
          ]),
        ],
        defaultItem: [
          nextFirstIndexValid < 1,
          nextFirstIndex < firstIndex,
          bypass < 0,
        ],
      ),
    ]);

    firstIndex <= flop(clk, reset: reset, nextFirstIndex);

    lastIndex <= flop(clk, reset: reset, mux(push, pushIndex, lastIndex));
  }
}
