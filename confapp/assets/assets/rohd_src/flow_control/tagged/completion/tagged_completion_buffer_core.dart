// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tagged_completion_buffer_core.dart
// Protocol-neutral storage and actions for tagged completion beats.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/storage/fifo.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/tagged_lifecycle.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/static_or_runtime_control.dart';

/// Buffers completion beats in FIFO order independently for each tag.
///
/// The parent selects the offered FIFO with `selectedTag`. An `enqueue`
/// admits one beat while [canEnqueue] is high. A dequeue for the same tag
/// can make room for a beat on the same edge even while that FIFO is full.
/// If supplied, `selectEnable` qualifies new offers from `selectedTag`.
///
/// Omitting `dequeue`, or fixing it true, takes every valid selected beat
/// and generates no dequeue input or offer retention. With a runtime
/// `dequeue`, a valid beat not taken on an edge holds its selection until
/// taken, regardless of changes to `selectedTag`.
///
/// A `cancel` for `cancelTag` is taken only while [canCancel] is high.
/// A taken cancellation purges its tag, suppressing a matching unretained
/// offer and dropping any same-edge enqueue to that tag. While a beat is
/// held, cancellation waits until after that beat transfers. A purge does
/// not retire or release a transaction's tag; the parent owns that policy.
///
/// Synchronous `reset` empties all FIFOs and clears any held selection.
/// {@category Flow Control}
class TaggedCompletionBuffer<LogicType extends Logic> extends Module {
  /// Number of independently buffered tags.
  final int tagCount;

  /// Number of completion beats retained per tag.
  final int depthPerTag;

  /// High when the offered enqueue tag can admit a beat.
  Logic get canEnqueue => output('canEnqueue');

  /// High when no stalled selection prevents a cancellation.
  Logic get canCancel => output('canCancel');

  /// High when [selectedCompletion] offers a beat.
  Logic get outputValid => output('outputValid');

  /// Current selected beat, meaningful while [outputValid] is high.
  late final TaggedCompletion<LogicType> selectedCompletion;

  /// High when `enqueue` offers a tag outside the configured domain.
  Logic get invalidCompletionTag => output('invalidCompletionTag');

  /// High when the enabled selection tag is outside the configured domain.
  Logic get invalidSelectedTag => output('invalidSelectedTag');

  /// High when a taken cancellation tag is outside the configured domain.
  Logic get invalidCancelTag => output('invalidCancelTag');

  /// High when a taken, in-range cancellation finds no buffered beat.
  Logic get cancelMiss => output('cancelMiss');

  /// High when an admitted completion is discarded by cancellation.
  Logic get completionCanceled => output('completionCanceled');

  /// High when all per-tag FIFOs are empty.
  Logic get empty => output('empty');

  /// Number of buffered completion beats across all tags.
  Logic get occupancy => output('occupancy');

  /// Creates per-tag completion storage driven by explicit actions.
  TaggedCompletionBuffer({
    required Logic clk,
    required Logic reset,
    required Logic enqueue,
    required TaggedCompletion<LogicType> enqueueData,
    required Logic selectedTag,
    required Logic cancel,
    required Logic cancelTag,
    required this.tagCount,
    required this.depthPerTag,
    Logic? selectEnable,
    StaticOrRuntimeParameter? dequeue,
    super.name = 'tagged_completion_buffer',
  }) : super(
          definitionName: 'TaggedCompletionBuffer_T${tagCount}_D${depthPerTag}_'
              'W${enqueueData.data.width}_TW${enqueueData.tagWidth}'
              '${selectEnable == null ? '' : '_SelectEnable'}'
              '${scheduledTransferSuffix(dequeue, 'Scheduled')}',
        ) {
    if (tagCount < 1) {
      throw ArgumentError.value(tagCount, 'tagCount', 'Must be positive.');
    }
    if (depthPerTag < 1) {
      throw ArgumentError.value(
          depthPerTag, 'depthPerTag', 'Must be positive.');
    }
    final tagWidth = enqueueData.tagWidth;
    if (tagWidth < max(1, tagCount.log2Ceil) ||
        cancelTag.width != tagWidth ||
        selectedTag.width != tagWidth) {
      throw ArgumentError('Completion, cancellation, and selection tags must '
          'match and represent every completion FIFO.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localEnqueue = addInput('enqueue', enqueue);
    final localEnqueueData = addTypedInput('enqueueData', enqueueData);
    final localSelectedTag =
        addInput('selectedTag', selectedTag, width: tagWidth);
    final localSelectEnable = selectEnable == null
        ? Const(1)
        : addInput('selectEnable', selectEnable);
    final localCancel = addInput('cancel', cancel);
    final localCancelTag = addInput('cancelTag', cancelTag, width: tagWidth);
    final localDequeue =
        resolveTransferControl(dequeue, name: 'dequeue').getRuntimeInput(this);

    final held = localDequeue == null
        ? null
        : (
            valid: Logic(name: 'selection_retained'),
            tag: Logic(name: 'retained_selected_tag', width: tagWidth),
          );
    final effectiveSelectedTag = held == null
        ? localSelectedTag
        : mux(held.valid, held.tag, localSelectedTag);

    List<Logic> matchTags(Logic key, String operation) => [
          for (var tag = 0; tag < tagCount; tag++)
            key
                .eq(Const(tag, width: tagWidth))
                .named('${operation}_matches_$tag'),
        ];
    final responseMatches = matchTags(localEnqueueData.tag, 'completion');
    final cancelMatches = matchTags(localCancelTag, 'cancel');
    final selectedMatches = matchTags(effectiveSelectedTag, 'selected');
    final completionTagValid = responseMatches.rconcat().or();
    final effectiveSelectedTagValid = selectedMatches.rconcat().or();
    final selectedTagValid = held == null
        ? effectiveSelectedTagValid
        : matchTags(localSelectedTag, 'input_selected').rconcat().or();
    final cancelTagValid = cancelMatches.rconcat().or();
    // Only registered ownership can block cancellation, so it cannot make
    // outputValid depend on a consumer that derives its readiness from valid.
    addOutput('canCancel') <= (held == null ? Const(1) : ~held.valid);
    final cancelAccepted = held == null ? localCancel : localCancel & canCancel;
    final canceledTags = [
      for (final matches in cancelMatches) cancelAccepted & matches,
    ];

    final fifos = <Fifo<TaggedCompletion<LogicType>>>[];
    final writeEnables = <Logic>[];
    final readEnables = <Logic>[];
    for (var tag = 0; tag < tagCount; tag++) {
      final writeEnable = Logic(name: 'write_$tag');
      final readEnable = Logic(name: 'read_$tag');
      writeEnables.add(writeEnable);
      readEnables.add(readEnable);
      final fifoReset =
          (localReset | canceledTags[tag]).named('tag_${tag}_reset');
      fifos.add(Fifo<TaggedCompletion<LogicType>>(localClk, fifoReset,
          writeEnable: writeEnable,
          writeData: localEnqueueData,
          readEnable: readEnable,
          depth: depthPerTag,
          generateOccupancy: true,
          name: 'tag_$tag'));
    }

    final selectedValid = [
      for (var tag = 0; tag < tagCount; tag++)
        selectedMatches[tag] & ~fifos[tag].empty,
    ].rconcat().or();
    final selectedCanceled = selectedValid &
        [
          for (var tag = 0; tag < tagCount; tag++)
            selectedMatches[tag] & canceledTags[tag],
        ].rconcat().or();
    final selectionEnabled =
        held == null ? localSelectEnable : localSelectEnable | held.valid;
    addOutput('outputValid') <=
        selectionEnabled &
            effectiveSelectedTagValid &
            selectedValid &
            ~selectedCanceled;
    final selectedTaken =
        localDequeue == null ? outputValid : outputValid & localDequeue;

    Logic selectedData = fifos.last.readData;
    var canceledFifoEmpty = fifos.last.empty;
    for (var tag = tagCount - 2; tag >= 0; tag--) {
      selectedData =
          mux(selectedMatches[tag], fifos[tag].readData, selectedData)
              .named('selected_data_$tag');
      canceledFifoEmpty =
          mux(cancelMatches[tag], fifos[tag].empty, canceledFifoEmpty);
    }
    selectedCompletion =
        addTypedPayloadOutput(this, 'selectedCompletion', localEnqueueData)
          ..gets(selectedData);

    final canAccept = [
      for (var tag = 0; tag < tagCount; tag++)
        responseMatches[tag] &
            (~fifos[tag].full |
                (selectedTaken & selectedMatches[tag]) |
                canceledTags[tag]),
    ].rconcat().or();
    addOutput('canEnqueue') <= completionTagValid & canAccept;
    final completionCaptured = localEnqueue & canEnqueue;
    for (var tag = 0; tag < tagCount; tag++) {
      writeEnables[tag] <= completionCaptured & responseMatches[tag];
      readEnables[tag] <= selectedTaken & selectedMatches[tag];
    }
    addOutput('invalidCompletionTag') <= localEnqueue & ~completionTagValid;
    addOutput('invalidSelectedTag') <= localSelectEnable & ~selectedTagValid;
    addOutput('invalidCancelTag') <= cancelAccepted & ~cancelTagValid;
    addOutput('cancelMiss') <=
        cancelAccepted & cancelTagValid & canceledFifoEmpty;
    addOutput('completionCanceled') <=
        completionCaptured &
            cancelAccepted &
            cancelTagValid &
            localCancelTag.eq(localEnqueueData.tag);
    addOutput('empty') <=
        fifos.map((fifo) => fifo.empty).reduce((left, right) => left & right);
    final occupancyWidth = max(1, (tagCount * depthPerTag + 1).log2Ceil);
    addOutput('occupancy', width: occupancyWidth) <=
        fifos
            .map((fifo) => fifo.occupancy!.zeroExtend(occupancyWidth))
            .reduce((left, right) => left + right);

    if (held != null && localDequeue != null) {
      Sequential(localClk, reset: localReset, resetValues: {
        held.valid: 0,
        held.tag: 0
      }, [
        If(~held.valid & outputValid & ~localDequeue, then: [
          held.valid < 1,
          held.tag < localSelectedTag,
        ]),
        If(held.valid & selectedTaken, then: [held.valid < 0]),
      ]);
    }
  }
}
