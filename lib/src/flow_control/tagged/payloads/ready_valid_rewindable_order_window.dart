// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_rewindable_order_window.dart
// Ready/valid shell for dense program-order storage with suffix rewind.
//
// 2026 September 3
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/payloads/lane_payloads.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/payloads/rewindable_order_window_core.dart';
import 'package:rohd_hcl/src/flow_control/tagged/scheduling/ordered_speculative_window.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/tagged_lifecycle.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/memory/state/state_transactions.dart';
import 'package:rohd_hcl/src/memory/storage/register_file.dart';

/// Ready/valid enqueue, retirement, and rewind for [RewindableOrderWindow].
///
/// [headWindow] is a live view of the oldest entries. It is not a
/// ready/valid egress: a separate [retire] request specifies how many entries
/// to remove, and a [rewind] request may discard a suffix.
/// {@category Flow Control}
class ReadyValidRewindableOrderWindow<LogicType extends Logic> extends Module
    implements OrderedSpeculativeWindow<LogicType> {
  /// Number of retained entries.
  @override
  final int capacity;

  /// Number of enqueue and head-view lanes.
  @override
  final int laneCount;

  /// Width of physical ring indices.
  @override
  final int indexWidth;

  /// Width of wrapping sequence identities.
  @override
  final int sequenceWidth;

  /// Whether retirement may be accepted on the same edge as a rewind.
  final bool allowRetireWithRewind;

  @override
  StateTransactionCapabilities get stateTransactionCapabilities =>
      StateTransactionCapabilities.unsupported;

  /// Dense program-order enqueue bundle.
  @override
  late final ReadyValidInterface<CompactedLanes<LogicType>> enqueue;

  /// Transaction requesting removal of oldest entries.
  @override
  late final ReadyValidInterface<Logic> retire;

  /// Transaction restoring a previously exposed tail checkpoint.
  @override
  late final ReadyValidInterface<OrderedTag> rewind;

  /// Oldest retained entries, dense from lane zero.
  @override
  late final CompactedLanes<LogicType> headWindow;

  /// Current insertion boundary.
  @override
  late final OrderedTag tailCheckpoint;

  /// Proposed insertion boundary after every enqueue-lane prefix.
  ///
  /// Prefix zero is [tailCheckpoint]. Prefix `n` includes up to the first `n`
  /// valid lanes of the currently offered enqueue bundle.
  @override
  late final List<OrderedTag> tailCheckpointsAfterLanePrefixes;

  /// Number of currently retained entries.
  @override
  Logic get occupancy => output('occupancy');

  /// Number of unused entries.
  @override
  Logic get availableCount => output('availableCount');

  /// High when no entry is retained.
  @override
  Logic get empty => output('empty');

  /// High when every entry is retained.
  @override
  Logic get full => output('full');

  /// High for an accepted zero or oversized enqueue count.
  @override
  Logic get invalidEnqueueCount => output('invalidEnqueueCount');

  /// High for an accepted zero or oversized retirement count.
  @override
  Logic get invalidRetireCount => output('invalidRetireCount');

  /// High when an accepted rewind checkpoint does not match the live interval.
  @override
  Logic get invalidRewind => output('invalidRewind');

  /// Creates a rewindable program-order ring on ready/valid boundaries.
  ReadyValidRewindableOrderWindow(
      {required Logic clk,
      required Logic reset,
      required Logic flush,
      required ReadyValidInterface<CompactedLanes<LogicType>> enqueue,
      required ReadyValidInterface<Logic> retire,
      required ReadyValidInterface<OrderedTag> rewind,
      required this.capacity,
      int? sequenceWidth,
      this.allowRetireWithRewind = false,
      RegisterFileFunctor? storageImplementation,
      super.name = 'ready_valid_rewindable_order_window'})
      : laneCount = enqueue.data.laneCount,
        indexWidth = max(1, capacity.log2Ceil),
        sequenceWidth = sequenceWidth ?? max(2, capacity.log2Ceil + 2),
        super(
            definitionName: 'ReadyValidRewindableOrderWindow_'
                'C${capacity}_L${enqueue.data.laneCount}_'
                'S${sequenceWidth ?? max(2, capacity.log2Ceil + 2)}_'
                'RWRT${allowRetireWithRewind ? 1 : 0}_'
                'W${enqueue.data.lanes.elementWidth}_'
                'R${retire.data.width}_'
                '${payloadShapeIdentity(enqueue.data)}'
                '${storageImplementation == null ? '' : '_'}'
                '${storageImplementation?.identity ?? ''}') {
    enqueue.requireProviderComposableWith(ReadyValidContract.irrevocable,
        consumerName: name);
    retire.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    rewind.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localFlush = addInput('flush', flush);
    this.enqueue = addPairInterface(enqueue, PairRole.consumer,
        uniquify: (original) => 'enqueue_$original');
    this.retire = addPairInterface(retire, PairRole.consumer,
        uniquify: (original) => 'retire_$original');
    this.rewind = addPairInterface(rewind, PairRole.consumer,
        uniquify: (original) => 'rewind_$original');

    final enqueueAction = Logic(name: '${name}_enqueue');
    final enqueueData = cloneTypedPayload(this.enqueue.data);
    final retireAction = Logic(name: '${name}_retire');
    final retireCount = cloneInterfacePayload(this.retire.data);
    final rewindAction = Logic(name: '${name}_rewind');
    final rewindCheckpoint = cloneTypedPayload(this.rewind.data);
    final core = RewindableOrderWindow(
      clk: localClk,
      reset: localReset,
      flush: localFlush,
      enqueue: enqueueAction,
      enqueueData: enqueueData,
      retire: retireAction,
      retireCount: retireCount,
      rewind: rewindAction,
      rewindCheckpoint: rewindCheckpoint,
      capacity: capacity,
      sequenceWidth: this.sequenceWidth,
      allowRetireWithRewind: allowRetireWithRewind,
      storageImplementation: storageImplementation,
      name: '${name}_core',
    );
    ReadyValidIngressAttachmentPolicy<CompactedLanes<LogicType>>(
      supportsSameCycleReplacement: true,
      coreGatesAccept: true,
    ).attach(
      upstream: this.enqueue,
      canAccept: core.canEnqueue,
      accept: enqueueAction,
      payload: enqueueData,
    );
    ReadyValidIngressAttachmentPolicy<Logic>(
      supportsSameCycleReplacement: false,
      coreGatesAccept: true,
    ).attach(
      upstream: this.retire,
      canAccept: core.canRetire,
      accept: retireAction,
      payload: retireCount,
    );
    ReadyValidIngressAttachmentPolicy<OrderedTag>(
      supportsSameCycleReplacement: false,
      coreGatesAccept: true,
    ).attach(
      upstream: this.rewind,
      canAccept: core.canRewind,
      accept: rewindAction,
      payload: rewindCheckpoint,
    );

    headWindow = addTypedPayloadOutput(this, 'headWindow', core.headWindow)
      ..gets(core.headWindow);
    tailCheckpoint =
        addTypedPayloadOutput(this, 'tailCheckpoint', core.tailCheckpoint)
          ..gets(core.tailCheckpoint);
    tailCheckpointsAfterLanePrefixes = [
      tailCheckpoint,
      for (var prefix = 1; prefix <= laneCount; prefix++)
        addTypedPayloadOutput(this, 'tailCheckpointAfterLanePrefix$prefix',
            core.tailCheckpointsAfterLanePrefixes[prefix])
          ..gets(core.tailCheckpointsAfterLanePrefixes[prefix]),
    ];
    addOutput('occupancy', width: core.occupancy.width) <= core.occupancy;
    addOutput('availableCount', width: core.availableCount.width) <=
        core.availableCount;
    addOutput('empty') <= core.empty;
    addOutput('full') <= core.full;
    addOutput('invalidEnqueueCount') <= core.invalidEnqueueCount;
    addOutput('invalidRetireCount') <= core.invalidRetireCount;
    addOutput('invalidRewind') <= core.invalidRewind;
  }
}
