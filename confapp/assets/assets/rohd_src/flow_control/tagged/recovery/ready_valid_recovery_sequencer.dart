// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_recovery_sequencer.dart
// Ordered state-recovery stream generation.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/dataflow/serialization/scheduled_serializer_engine.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/recovery/indexed_recovery_event_decorator.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/tagged_lifecycle.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Captures parallel state and emits it as an ordered recovery stream.
///
/// An accepted [start] atomically captures every `sourceEntries` value. The
/// output then offers entries from index zero upward and remains irrevocable
/// while stalled. Normal traffic can use [busy] to remain excluded until the
/// final event is accepted.
///
/// This shell owns ready/valid acceptance. [ScheduledSerializerEngine] owns
/// snapshot capture, index progression, and active state, while
/// [IndexedRecoveryEventDecorator] owns only recovery-event formatting.
///
/// Full-snapshot checkpoints and committed-shadow tables can both provide the
/// parallel source. Undo-log policies can instead feed the same
/// `ReadyValidInterface<RecoveryEvent<T>>` contract from a ready/valid LIFO.
/// {@category Flow Control}
class ReadyValidRecoverySequencer<LogicType extends Logic> extends Module {
  /// Number of state entries in each recovery.
  final int entryCount;

  /// Width of recovery indices.
  final int indexWidth;

  /// Request to capture state and begin recovery.
  late final ReadyValidInterface<Logic> start;

  /// Ordered, irrevocable recovery updates.
  late final IrrevocableReadyValidInterface<RecoveryEvent<LogicType>> events;

  /// High from accepted start through accepted final event.
  Logic get busy => output('busy');

  /// High when the final recovery event is accepted.
  Logic get done => output('done');

  /// Creates an ordered recovery sequencer.
  ReadyValidRecoverySequencer({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<Logic> start,
    required ReadyValidInterface<RecoveryEvent<LogicType>> events,
    required List<LogicType> sourceEntries,
    super.name = 'ready_valid_recovery_sequencer',
  })  : entryCount = sourceEntries.length,
        indexWidth = max(1, sourceEntries.length.log2Ceil),
        super(
          definitionName: 'ReadyValidRecoverySequencer_'
              'E${sourceEntries.length}_'
              '${payloadShapesIdentity([...sourceEntries, events.data.data])}',
        ) {
    if (sourceEntries.isEmpty) {
      throw ArgumentError.value(
        sourceEntries,
        'sourceEntries',
        'Must not be empty.',
      );
    }
    if (!rohdPayloadsCompatible([...sourceEntries, events.data.data],
            ignoreConstantNames: true) ||
        events.data.indexWidth != indexWidth) {
      throw ArgumentError(
        'Source entries and recovery event payloads must be compatible.',
      );
    }
    start.requireProviderComposableWith(
      ReadyValidContract.readyAndValid,
      consumerName: name,
    );
    events.requireConsumerComposableWith(
      ReadyValidContract.irrevocable,
      providerName: name,
    );

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localSources = [
      for (var index = 0; index < sourceEntries.length; index++)
        addTypedInput(
          'sourceEntry$index',
          sourceEntries[index],
        ),
    ];
    this.start = addPairInterface(
      start,
      PairRole.consumer,
      uniquify: (original) => 'start_$original',
    );
    this.events = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<RecoveryEvent<LogicType>>(
        events.data.cloneTyped(),
      ),
      events,
      PairRole.provider,
      uniquify: (original) => 'events_$original',
    );
    addOutput('busy');
    addOutput('done');

    final sourceArray = TypedLogicArray<LogicType, LogicValue>(
      [entryCount],
      ({name}) => sourceEntries.first.cloneTyped(name: name),
      name: '${name}_source_entries',
    );
    for (var index = 0; index < entryCount; index++) {
      sourceArray.arrayElements[index] <= localSources[index];
    }
    final inputAccepted = Logic(name: '${name}_input_accepted');
    final outputAccepted = Logic(name: '${name}_output_accepted');
    final engine = ScheduledSerializerEngine<LogicType>(
      clk: localClk,
      reset: localReset,
      loadData: sourceArray,
      load: inputAccepted,
      advance: outputAccepted,
      clear: Const(0),
      name: '${name}_engine',
    );
    final decorator = IndexedRecoveryEventDecorator<LogicType>(
      data: engine.data,
      index: engine.index,
      entryCount: entryCount,
      name: '${name}_event_decorator',
    );

    // The engine takes a load unconditionally, and done needs the accepted
    // transfer, so both attachments qualify their actions here.
    ReadyValidIngressAttachmentPolicy<Logic>(
      supportsSameCycleReplacement: false,
    ).attach(
      upstream: this.start,
      canAccept: ~engine.active,
      accept: inputAccepted,
      // A start request carries no information.
      payload: cloneInterfacePayload(this.start.data),
    );
    // The event payload may be a packed bridge of the source schema.
    final offer = cloneTypedPayload(this.events.data);
    connectPackedPayload(offer.data, decorator.event.data.packed);
    offer.index <= decorator.event.index;
    offer.finalEntry <= decorator.event.finalEntry;
    offer.writeEnable <= decorator.event.writeEnable;
    ReadyValidEgressAttachmentPolicy<RecoveryEvent<LogicType>>().attach(
      downstream: this.events,
      offerValid: engine.active,
      payload: offer,
      transfer: outputAccepted,
    );
    busy <= engine.active;
    done <= outputAccepted & decorator.event.finalEntry;
  }
}
