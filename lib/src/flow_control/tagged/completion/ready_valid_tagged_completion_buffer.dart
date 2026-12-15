// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_tagged_completion_buffer.dart
// Per-tag buffering for out-of-order completion streams.
//
// 2026 August 30
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/completion/tagged_completion_buffer_core.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/tagged_lifecycle.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Ready/valid shell for [TaggedCompletionBuffer].
///
/// The selected tag chooses which per-tag FIFO is exposed on [downstream].
/// Ordering policy is deliberately external: an ordered-token queue, age
/// selector, or explicit requester can drive the selection. `selectEnable`,
/// when supplied, qualifies new offers. Beats can still be enqueued while
/// there is space. Once an output is stalled, its selected tag is retained
/// until acceptance even if the external selection changes or is disabled. An
/// accepted [cancel] purges every retained beat for its tag and drops a
/// same-cycle completion for that tag. Cancellation can suppress a matching
/// beat before it stalls, but waits until after any held beat transfers.
/// Neither cancellation readiness nor output validity depends on the
/// downstream's readiness.
///
/// This module owns only completion storage. The caller must coordinate the
/// same cancellation with any lifecycle owner and ordered-retirement token;
/// purging a completion alone does not release either one.
/// {@category Flow Control}
class ReadyValidTaggedCompletionBuffer<LogicType extends Logic> extends Module {
  /// Number of independently buffered tags.
  final int tagCount;

  /// Number of completion beats retained per tag.
  final int depthPerTag;

  /// Out-of-order completion stream accepted by the buffer.
  late final ReadyValidInterface<TaggedCompletion<LogicType>> upstream;

  /// Transaction purging every retained completion for one tag.
  late final ReadyValidInterface<TagCancel> cancel;

  /// Selected per-tag completion stream.
  late final IrrevocableReadyValidInterface<TaggedCompletion<LogicType>>
      downstream;

  /// High when [upstream] offers a tag outside the configured domain.
  Logic get invalidCompletionTag => output('invalidCompletionTag');

  /// High when the enabled selection tag is outside the configured domain.
  Logic get invalidSelectedTag => output('invalidSelectedTag');

  /// High when an accepted cancellation tag is outside the configured domain.
  Logic get invalidCancelTag => output('invalidCancelTag');

  /// High when an accepted cancellation finds no buffered completion.
  Logic get cancelMiss => output('cancelMiss');

  /// High when an accepted completion is discarded by cancellation.
  Logic get completionCanceled => output('completionCanceled');

  /// High when all per-tag FIFOs are empty.
  Logic get empty => output('empty');

  /// Number of buffered completion beats across all tags.
  Logic get occupancy => output('occupancy');

  /// Creates a per-tag completion buffer.
  ReadyValidTaggedCompletionBuffer({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<TaggedCompletion<LogicType>> upstream,
    required ReadyValidInterface<TagCancel> cancel,
    required Logic selectedTag,
    required ReadyValidInterface<TaggedCompletion<LogicType>> downstream,
    required this.tagCount,
    required this.depthPerTag,
    Logic? selectEnable,
    super.name = 'ready_valid_tagged_completion_buffer',
  }) : super(
          definitionName: 'ReadyValidTaggedCompletionBuffer_'
              'T${tagCount}_D${depthPerTag}_W${upstream.data.data.width}_'
              'TW${upstream.data.tagWidth}_R${cancel.data.reasonWidth}'
              '${selectEnable == null ? '' : '_SelectEnable'}',
        ) {
    if (downstream.data.tagWidth != upstream.data.tagWidth ||
        !rohdPayloadsCompatible([upstream.data.data, downstream.data.data],
            ignoreConstantNames: true)) {
      throw ArgumentError('Input and output completion schemas must match.');
    }
    upstream.requireProviderComposableWith(ReadyValidContract.validThenReady,
        consumerName: name);
    cancel.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    downstream.requireConsumerComposableWith(ReadyValidContract.readyAndValid,
        providerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localSelectedTag =
        addInput('selectedTag', selectedTag, width: selectedTag.width);
    final localSelectEnable =
        selectEnable == null ? null : addInput('selectEnable', selectEnable);
    this.upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    this.cancel = addPairInterface(cancel, PairRole.consumer,
        uniquify: (original) => 'cancel_$original');
    this.downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<TaggedCompletion<LogicType>>(
          downstream.data.cloneTyped()),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );
    final enqueue = Logic(name: 'enqueue');
    final enqueueData = cloneTypedPayload(this.upstream.data);
    final cancelAction = Logic(name: 'cancel');
    final cancelData = cloneTypedPayload(this.cancel.data);
    final dequeue = Logic(name: 'dequeue');
    final egress =
        ReadyValidEgressAttachmentPolicy<TaggedCompletion<LogicType>>(
      coreGatesTransfer: true,
    );
    final core = TaggedCompletionBuffer<LogicType>(
      clk: localClk,
      reset: localReset,
      enqueue: enqueue,
      enqueueData: enqueueData,
      selectedTag: localSelectedTag,
      selectEnable: localSelectEnable,
      cancel: cancelAction,
      cancelTag: cancelData.tag,
      tagCount: tagCount,
      depthPerTag: depthPerTag,
      dequeue: egress.transferControl(dequeue, name: 'dequeue'),
      name: 'core',
    );

    ReadyValidIngressAttachmentPolicy<TaggedCompletion<LogicType>>(
      supportsSameCycleReplacement: true,
      coreGatesAccept: true,
    ).attach(
      upstream: this.upstream,
      canAccept: core.canEnqueue,
      accept: enqueue,
      payload: enqueueData,
    );
    ReadyValidIngressAttachmentPolicy<TagCancel>(
      supportsSameCycleReplacement: false,
      coreGatesAccept: true,
    ).attach(
      upstream: this.cancel,
      canAccept: core.canCancel,
      accept: cancelAction,
      payload: cancelData,
    );
    final offer = cloneTypedPayload(this.downstream.data);
    connectPackedPayload(offer.data, core.selectedCompletion.data.packed);
    offer.tag <= core.selectedCompletion.tag;
    offer.finalBeat <= core.selectedCompletion.finalBeat;
    egress.attach(
      downstream: this.downstream,
      offerValid: core.outputValid,
      payload: offer,
      transfer: dequeue,
    );

    addOutput('invalidCompletionTag') <= core.invalidCompletionTag;
    addOutput('invalidSelectedTag') <= core.invalidSelectedTag;
    addOutput('invalidCancelTag') <= core.invalidCancelTag;
    addOutput('cancelMiss') <= core.cancelMiss;
    addOutput('completionCanceled') <= core.completionCanceled;
    addOutput('empty') <= core.empty;
    addOutput('occupancy', width: core.occupancy.width) <= core.occupancy;
  }
}
