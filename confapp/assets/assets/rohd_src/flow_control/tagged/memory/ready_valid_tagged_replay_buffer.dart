// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_tagged_replay_buffer.dart
// Direct-index replay retention, backoff, and cancellation.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/memory/tagged_replay_buffer_core.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/tagged_lifecycle.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Ready/valid shell for [TaggedReplayBuffer].
///
/// The externally supplied selection leaves scheduling policy external. The
/// output is not irrevocable: a new selection or cancellation may change an
/// offer that was not accepted. Cancellation is always accepted, and
/// discards any same-cycle enqueue for its tag without suppressing a
/// transfer of an already eligible replay on that edge.
/// {@category Flow Control}
class ReadyValidTaggedReplayBuffer<LogicType extends Logic> extends Module {
  /// Number of directly indexed replay entries.
  final int tagCount;

  /// Minimum number of complete cycles before a replay becomes eligible.
  final int backoffCycles;

  /// Replay stream accepted by this buffer.
  late final ReadyValidInterface<TaggedReplay<LogicType>> upstream;

  /// Cancellation stream used to filter retained replay work.
  late final ReadyValidInterface<TagCancel> cancel;

  /// Eligible replay chosen by the external selection tag.
  late final ReadyValidInterface<TaggedReplay<LogicType>> downstream;

  /// One occupancy bit per tag.
  Logic get occupiedTags => output('occupiedTags');

  /// One currently eligible bit per tag.
  Logic get eligibleTags => output('eligibleTags');

  /// Number of retained replay entries.
  Logic get occupancy => output('occupancy');

  /// High when no replay is retained.
  Logic get empty => output('empty');

  /// High when an offered replay tag is outside the configured domain.
  Logic get invalidReplayTag => output('invalidReplayTag');

  /// High when the selected tag is outside the configured domain.
  Logic get invalidSelectedTag => output('invalidSelectedTag');

  /// High when an accepted cancellation tag is outside the configured domain.
  Logic get invalidCancelTag => output('invalidCancelTag');

  /// High when an accepted cancellation has no retained replay.
  Logic get cancelMiss => output('cancelMiss');

  /// Creates a direct-index tagged replay buffer.
  ReadyValidTaggedReplayBuffer({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<TaggedReplay<LogicType>> upstream,
    required ReadyValidInterface<TagCancel> cancel,
    required Logic selectedTag,
    required ReadyValidInterface<TaggedReplay<LogicType>> downstream,
    required this.tagCount,
    this.backoffCycles = 0,
    super.name = 'ready_valid_tagged_replay_buffer',
  }) : super(
          definitionName: 'ReadyValidTaggedReplayBuffer_'
              'T${tagCount}_B${backoffCycles}_W${upstream.data.data.width}_'
              'TW${upstream.data.tagWidth}_R${upstream.data.reasonWidth}_'
              'CR${cancel.data.reasonWidth}',
        ) {
    if (downstream.data.tagWidth != upstream.data.tagWidth ||
        downstream.data.reasonWidth != upstream.data.reasonWidth ||
        downstream.data.data.width != upstream.data.data.width) {
      throw ArgumentError('Input and output replay geometry must match.');
    }
    if (!rohdPayloadsCompatible([upstream.data.data, downstream.data.data],
        ignoreConstantNames: true)) {
      throw ArgumentError('Replay payloads must be compatible.');
    }
    upstream.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    cancel.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    downstream.requireConsumerComposableWith(ReadyValidContract.readyAndValid,
        providerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localSelectedTag =
        addInput('selectedTag', selectedTag, width: selectedTag.width);
    this.upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    this.cancel = addPairInterface(cancel, PairRole.consumer,
        uniquify: (original) => 'cancel_$original');
    this.downstream = addPairInterfaceFrom(
      ReadyValidInterface<TaggedReplay<LogicType>>(downstream.data.cloneTyped(),
          contract: ReadyValidContract.readyAndValid),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );
    this.cancel.ready <= Const(1);

    final enqueue = Logic(name: 'enqueue');
    final enqueueData = cloneTypedPayload(this.upstream.data);
    final dequeue = Logic(name: 'dequeue');
    final core = TaggedReplayBuffer<LogicType>(
      clk: localClk,
      reset: localReset,
      enqueue: enqueue,
      enqueueData: enqueueData,
      dequeue: dequeue,
      selectedTag: localSelectedTag,
      cancel: this.cancel.accepted,
      cancelTag: this.cancel.data.tag,
      tagCount: tagCount,
      backoffCycles: backoffCycles,
      name: 'core',
    );
    ReadyValidIngressAttachmentPolicy<TaggedReplay<LogicType>>(
      supportsSameCycleReplacement: true,
      coreGatesAccept: true,
    ).attach(
      upstream: this.upstream,
      canAccept: core.canEnqueue,
      accept: enqueue,
      payload: enqueueData,
    );

    final offer = cloneTypedPayload(this.downstream.data);
    connectPackedPayload(offer.data, core.selectedReplay.data.packed);
    offer.tag <= core.selectedReplay.tag;
    offer.reason <= core.selectedReplay.reason;
    ReadyValidEgressAttachmentPolicy<TaggedReplay<LogicType>>(
      requiresRetention: false,
      coreGatesTransfer: true,
    ).attach(
      downstream: this.downstream,
      offerValid: core.outputValid,
      payload: offer,
      transfer: dequeue,
    );

    addOutput('occupiedTags', width: tagCount) <= core.occupiedTags;
    addOutput('eligibleTags', width: tagCount) <= core.eligibleTags;
    addOutput('occupancy', width: core.occupancy.width) <= core.occupancy;
    addOutput('empty') <= core.empty;
    addOutput('invalidReplayTag') <= core.invalidReplayTag;
    addOutput('invalidSelectedTag') <= core.invalidSelectedTag;
    addOutput('invalidCancelTag') <= core.invalidCancelTag;
    addOutput('cancelMiss') <= core.cancelMiss;
  }
}
