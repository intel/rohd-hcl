// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tagged_lifecycle.dart
// Protocol-neutral tagged lifecycle and dependency event structures.
//
// 2026 September 3
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';

export 'package:rohd_hcl/src/flow_control/control/transaction_predicates.dart'
    show TransactionCompletionPredicate, completesTransactionOnEveryBeat;
export 'package:rohd_hcl/src/memory/allocation/tag_release.dart';

/// Extracts the key used to associate a transaction with retained state.
///
/// A key is a projection used for matching. It may be the transaction's tag,
/// but callers can select another field without relabeling that field as the
/// transaction identity.
/// {@category Flow Control}
typedef TransactionKeyGenerator<LogicType extends Logic> = Logic Function(
    LogicType data);

/// A typed payload associated with a transaction tag.
///
/// The structure is independent of the transport carrying it. It can be used
/// directly, carried by a ready/valid channel, or stored in tagged state.
/// {@category Flow Control}
class Tagged<LogicType extends Logic> extends LogicStructure {
  /// Payload associated with [tag].
  LogicType get data => elements[0] as LogicType;

  /// Transaction identifier.
  Logic get tag => elements[1];

  /// Width of [tag].
  final int tagWidth;

  /// Creates a tagged payload.
  Tagged(LogicType data, {required this.tagWidth, String? name})
      : super([data, Logic(name: 'tag', width: tagWidth)],
            name: name ?? '${data.name}_tagged') {
    _validatePositiveWidth(tagWidth, 'tagWidth');
  }

  Tagged._clone(LogicStructure original, this.tagWidth, {String? name})
      : super(original.elements.map((element) => element.cloneTyped()).toList(),
            name: name ?? original.name);

  @override
  Tagged<LogicType> clone({String? name}) =>
      Tagged<LogicType>._clone(this, tagWidth, name: name);
}

/// A tagged transaction attributed to one resource pool.
///
/// This structure is independent of the transport carrying it.
/// {@category Flow Control}
class ResourceTransaction<LogicType extends Logic> extends LogicStructure {
  /// Request or response payload.
  LogicType get data => elements[0] as LogicType;

  /// Tag that identifies the request/response lifecycle.
  Logic get tag => elements[1];

  /// Resource selected for this lifecycle.
  Logic get resource => elements[2];

  /// Number of selectable resources.
  final int resourceCount;

  /// Width of [tag].
  final int tagWidth;

  /// Creates a resource-attributed transaction.
  ResourceTransaction(LogicType data,
      {required this.tagWidth, required this.resourceCount, String? name})
      : super([
          data,
          Logic(name: 'tag', width: tagWidth),
          Logic(name: 'resource', width: max(1, resourceCount.log2Ceil))
        ], name: name ?? '${data.name}_resource_transaction') {
    _validatePositiveWidth(tagWidth, 'tagWidth');
    _validatePositiveWidth(resourceCount, 'resourceCount');
  }

  ResourceTransaction._clone(
      LogicStructure original, this.tagWidth, this.resourceCount,
      {String? name})
      : super(original.elements.map((element) => element.cloneTyped()).toList(),
            name: name ?? original.name);

  @override
  ResourceTransaction<LogicType> clone({String? name}) =>
      ResourceTransaction<LogicType>._clone(this, tagWidth, resourceCount,
          name: name);
}

/// A tagged completion carrying a result and final-beat indication.
///
/// [finalBeat] ends the lifecycle only when the surrounding channel accepts
/// this structure. Non-final beats retain ownership of [tag].
/// {@category Flow Control}
class TaggedCompletion<LogicType extends Logic> extends LogicStructure {
  /// Completion result.
  LogicType get data => elements[0] as LogicType;

  /// Tag identifying the operation being completed.
  Logic get tag => elements[1];

  /// High when this accepted completion ends the tagged lifecycle.
  Logic get finalBeat => elements[2];

  /// Width of [tag].
  final int tagWidth;

  /// Creates a tagged completion.
  TaggedCompletion(LogicType data, {required this.tagWidth, String? name})
      : super([
          data,
          Logic(name: 'tag', width: tagWidth),
          Logic(name: 'finalBeat'),
        ], name: name ?? '${data.name}_completion') {
    _validatePositiveWidth(tagWidth, 'tagWidth');
  }

  TaggedCompletion._clone(LogicStructure original, this.tagWidth, String? name)
      : super(original.elements.map((element) => element.cloneTyped()).toList(),
            name: name ?? original.name);

  @override
  TaggedCompletion<LogicType> clone({String? name}) =>
      TaggedCompletion<LogicType>._clone(this, tagWidth, name);
}

/// Requests cancellation of a live tag without implicitly releasing it.
///
/// Cancellation normally quarantines [tag] until any stale completion is
/// drained. [reason] is policy-defined.
/// {@category Flow Control}
class TagCancel extends LogicStructure {
  /// Tag whose operation is canceled.
  Logic get tag => elements[0];

  /// Policy-defined cancellation reason.
  Logic get reason => elements[1];

  /// Width of [tag].
  final int tagWidth;

  /// Width of [reason].
  final int reasonWidth;

  /// Creates a tag-cancellation event.
  TagCancel(
      {required this.tagWidth,
      this.reasonWidth = 1,
      String name = 'tag_cancel'})
      : super([
          Logic(name: 'tag', width: tagWidth),
          Logic(name: 'reason', width: reasonWidth),
        ], name: name) {
    _validatePositiveWidth(tagWidth, 'tagWidth');
    _validatePositiveWidth(reasonWidth, 'reasonWidth');
  }

  TagCancel._clone(
      LogicStructure original, this.tagWidth, this.reasonWidth, String? name)
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  TagCancel clone({String? name}) =>
      TagCancel._clone(this, tagWidth, reasonWidth, name);
}

/// Work retained for a later retry of [tag].
///
/// Eligibility and backoff are properties of the replay queue, not this
/// payload.
/// {@category Flow Control}
class TaggedReplay<LogicType extends Logic> extends LogicStructure {
  /// Payload required to retry the operation.
  LogicType get data => elements[0] as LogicType;

  /// Original operation tag.
  Logic get tag => elements[1];

  /// Policy-defined replay reason.
  Logic get reason => elements[2];

  /// Width of [tag].
  final int tagWidth;

  /// Width of [reason].
  final int reasonWidth;

  /// Creates a tagged replay payload.
  TaggedReplay(LogicType data,
      {required this.tagWidth, this.reasonWidth = 1, String? name})
      : super([
          data,
          Logic(name: 'tag', width: tagWidth),
          Logic(name: 'reason', width: reasonWidth),
        ], name: name ?? '${data.name}_replay') {
    _validatePositiveWidth(tagWidth, 'tagWidth');
    _validatePositiveWidth(reasonWidth, 'reasonWidth');
  }

  TaggedReplay._clone(
      LogicStructure original, this.tagWidth, this.reasonWidth, String? name)
      : super(original.elements.map((element) => element.cloneTyped()).toList(),
            name: name ?? original.name);

  @override
  TaggedReplay<LogicType> clone({String? name}) =>
      TaggedReplay<LogicType>._clone(this, tagWidth, reasonWidth, name);
}

/// An operand represented by a producer tag and optional captured value.
///
/// When [ready] is low, [tag] identifies the producer to match against wakeup
/// events and [data] is not meaningful. When [ready] is high, [data] contains
/// the captured operand. [speculative] marks readiness that may be revoked.
/// {@category Flow Control}
class DependencyOperand<LogicType extends Logic> extends LogicStructure {
  /// Captured operand value, meaningful when [ready] is high.
  LogicType get data => elements[0] as LogicType;

  /// Producer identity, meaningful while [ready] is low.
  Logic get tag => elements[1];

  /// High when [data] is available.
  Logic get ready => elements[2];

  /// High when readiness may be revoked by a later invalidation.
  Logic get speculative => elements[3];

  /// Width of [tag].
  final int tagWidth;

  /// Creates a dependency operand.
  DependencyOperand(LogicType data, {required this.tagWidth, String? name})
      : super([
          data,
          Logic(name: 'tag', width: tagWidth),
          Logic(name: 'ready'),
          Logic(name: 'speculative'),
        ], name: name ?? '${data.name}_dependency') {
    _validatePositiveWidth(tagWidth, 'tagWidth');
  }

  DependencyOperand._clone(LogicStructure original, this.tagWidth, String? name)
      : super(original.elements.map((element) => element.cloneTyped()).toList(),
            name: name ?? original.name);

  @override
  DependencyOperand<LogicType> clone({String? name}) =>
      DependencyOperand<LogicType>._clone(this, tagWidth, name);
}

/// A producer wakeup carrying an optional value.
///
/// Consumers match [tag]. A speculative wakeup sets [speculative] and must have
/// a corresponding invalidation path before it is used in a design that can
/// revoke early readiness.
/// {@category Flow Control}
class WakeupEvent<LogicType extends Logic> extends LogicStructure {
  /// Value produced by the wakeup source.
  LogicType get data => elements[0] as LogicType;

  /// Producer identity matched by dependent operands.
  Logic get tag => elements[1];

  /// High when this readiness notification may later be revoked.
  Logic get speculative => elements[2];

  /// Width of [tag].
  final int tagWidth;

  /// Creates a wakeup event.
  WakeupEvent(LogicType data, {required this.tagWidth, String? name})
      : super([
          data,
          Logic(name: 'tag', width: tagWidth),
          Logic(name: 'speculative'),
        ], name: name ?? '${data.name}_wakeup') {
    _validatePositiveWidth(tagWidth, 'tagWidth');
  }

  WakeupEvent._clone(LogicStructure original, this.tagWidth, String? name)
      : super(original.elements.map((element) => element.cloneTyped()).toList(),
            name: name ?? original.name);

  @override
  WakeupEvent<LogicType> clone({String? name}) =>
      WakeupEvent<LogicType>._clone(this, tagWidth, name);
}

/// Revokes speculative readiness associated with a producer [tag].
///
/// An accepted invalidation affects only operands that captured a speculative
/// wakeup for [tag]. Confirmed operands remain ready.
/// {@category Flow Control}
class WakeupInvalidation extends LogicStructure {
  /// Producer whose speculative wakeup is revoked.
  Logic get tag => elements[0];

  /// Width of [tag].
  final int tagWidth;

  /// Creates a speculative-wakeup invalidation.
  WakeupInvalidation(
      {required this.tagWidth, String name = 'wakeup_invalidation'})
      : super([Logic(name: 'tag', width: tagWidth)], name: name) {
    _validatePositiveWidth(tagWidth, 'tagWidth');
  }

  WakeupInvalidation._clone(
      LogicStructure original, this.tagWidth, String? name)
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  WakeupInvalidation clone({String? name}) =>
      WakeupInvalidation._clone(this, tagWidth, name);
}

/// Operation state retained by a reservation station.
///
/// When [destinationValid] is high, [destinationTag] identifies the result
/// produced by [operation]. [age] is an independent virtual age for
/// compositions that compare work across queues. Each element of [operands]
/// carries either a captured value or a producer tag.
/// {@category Flow Control}
class ReservationStationEntry<OperationType extends Logic,
    OperandType extends Logic> extends LogicStructure {
  /// Operation-specific payload.
  OperationType get operation => elements[0] as OperationType;

  /// Source dependency operands.
  late final List<DependencyOperand<OperandType>> operands = [
    for (var index = 0; index < operandCount; index++)
      elements[index + 1] as DependencyOperand<OperandType>
  ];

  /// Tag produced when this operation completes.
  Logic get destinationTag => elements[operandCount + 1];

  /// High when [destinationTag] names a produced result.
  Logic get destinationValid => elements[operandCount + 2];

  /// Virtual age independent of physical queue position.
  Logic get age => elements[operandCount + 3];

  /// Number of source operands.
  final int operandCount;

  /// Width of [destinationTag] and producer tags in [operands].
  final int tagWidth;

  /// Width of [age].
  final int ageWidth;

  /// Creates a reservation-station entry.
  ReservationStationEntry(
    OperationType operation, {
    required List<DependencyOperand<OperandType>> operands,
    required this.tagWidth,
    required this.ageWidth,
    String? name,
  })  : operandCount = operands.length,
        super([
          operation,
          ...operands,
          Logic(name: 'destinationTag', width: tagWidth),
          Logic(name: 'destinationValid'),
          Logic(name: 'age', width: ageWidth),
        ], name: name ?? '${operation.name}_reservation_station_entry') {
    _validatePositiveWidth(tagWidth, 'tagWidth');
    _validatePositiveWidth(ageWidth, 'ageWidth');
    if (operands.any((operand) => operand.tagWidth != tagWidth)) {
      throw ArgumentError(
          'Every dependency operand must use the destination tag width.');
    }
  }

  ReservationStationEntry._clone(LogicStructure original, this.operandCount,
      this.tagWidth, this.ageWidth, String? name)
      : super(original.elements.map((element) => element.cloneTyped()).toList(),
            name: name ?? original.name);

  @override
  ReservationStationEntry<OperationType, OperandType> clone({String? name}) =>
      ReservationStationEntry<OperationType, OperandType>._clone(
          this, operandCount, tagWidth, ageWidth, name);
}

/// Replaces the physical mapping of one logical identity.
///
/// Rename maps apply accepted multi-lane updates in lane order. A later lane
/// therefore observes and supersedes an earlier same-cycle update.
/// {@category Flow Control}
class RenameUpdate extends LogicStructure {
  /// Logical identity whose mapping changes.
  Logic get logicalTag => elements[0];

  /// New physical identity.
  Logic get physicalTag => elements[1];

  /// Width of [logicalTag].
  final int logicalTagWidth;

  /// Width of [physicalTag].
  final int physicalTagWidth;

  /// Creates a rename-map update.
  RenameUpdate(
      {required this.logicalTagWidth,
      required this.physicalTagWidth,
      String name = 'rename_update'})
      : super([
          Logic(name: 'logicalTag', width: logicalTagWidth),
          Logic(name: 'physicalTag', width: physicalTagWidth),
        ], name: name) {
    _validatePositiveWidth(logicalTagWidth, 'logicalTagWidth');
    _validatePositiveWidth(physicalTagWidth, 'physicalTagWidth');
  }

  RenameUpdate._clone(LogicStructure original, this.logicalTagWidth,
      this.physicalTagWidth, String? name)
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  RenameUpdate clone({String? name}) =>
      RenameUpdate._clone(this, logicalTagWidth, physicalTagWidth, name);
}

/// One ordered state update produced during recovery.
///
/// [finalEntry] marks the last update of the recovery walk and takes effect
/// only when the surrounding transport accepts this structure.
/// {@category Flow Control}
class RecoveryEvent<LogicType extends Logic> extends LogicStructure {
  /// Recovered state for [index].
  LogicType get data => elements[0] as LogicType;

  /// State index updated by this event.
  Logic get index => elements[1];

  /// High on the final accepted update of a recovery walk.
  Logic get finalEntry => elements[2];

  /// High when this event modifies recovered state.
  ///
  /// Undo walks use a final event with this bit low when consuming the
  /// checkpoint marker that terminates the walk.
  Logic get writeEnable => elements[3];

  /// Width of [index].
  final int indexWidth;

  /// Creates an ordered recovery event.
  RecoveryEvent(LogicType data, {required this.indexWidth, String? name})
      : super([
          data,
          Logic(name: 'index', width: indexWidth),
          Logic(name: 'finalEntry'),
          Logic(name: 'writeEnable'),
        ], name: name ?? '${data.name}_recovery_event') {
    _validatePositiveWidth(indexWidth, 'indexWidth');
  }

  RecoveryEvent._clone(LogicStructure original, this.indexWidth, String? name)
      : super(original.elements.map((element) => element.cloneTyped()).toList(),
            name: name ?? original.name);

  @override
  RecoveryEvent<LogicType> clone({String? name}) =>
      RecoveryEvent<LogicType>._clone(this, indexWidth, name);
}

/// One mapping change or checkpoint marker retained by an undo log.
///
/// Mapping entries restore [stalePhysicalTag] at [logicalTag]. Marker entries
/// identify the log position associated with [checkpointTag].
/// {@category Flow Control}
class RenameUndoEntry extends LogicStructure {
  /// Logical identity restored by a mapping entry.
  Logic get logicalTag => elements[0];

  /// Previous physical mapping restored by a mapping entry.
  Logic get stalePhysicalTag => elements[1];

  /// High when this entry is a checkpoint marker.
  Logic get checkpointMarker => elements[2];

  /// Checkpoint identity associated with a marker.
  Logic get checkpointTag => elements[3];

  /// Width of logical identities.
  final int logicalTagWidth;

  /// Width of physical identities.
  final int physicalTagWidth;

  /// Width of checkpoint identities.
  final int checkpointTagWidth;

  /// Creates a rename undo-log entry.
  RenameUndoEntry(
      {required this.logicalTagWidth,
      required this.physicalTagWidth,
      required this.checkpointTagWidth,
      String name = 'rename_undo_entry'})
      : super([
          Logic(name: 'logicalTag', width: logicalTagWidth),
          Logic(name: 'stalePhysicalTag', width: physicalTagWidth),
          Logic(name: 'checkpointMarker'),
          Logic(name: 'checkpointTag', width: checkpointTagWidth),
        ], name: name) {
    _validatePositiveWidth(logicalTagWidth, 'logicalTagWidth');
    _validatePositiveWidth(physicalTagWidth, 'physicalTagWidth');
    _validatePositiveWidth(checkpointTagWidth, 'checkpointTagWidth');
  }

  RenameUndoEntry._clone(LogicStructure original, this.logicalTagWidth,
      this.physicalTagWidth, this.checkpointTagWidth, String? name)
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  RenameUndoEntry clone({String? name}) => RenameUndoEntry._clone(
      this, logicalTagWidth, physicalTagWidth, checkpointTagWidth, name);
}

/// A speculation identity and the older contexts it depends on.
///
/// A set bit in [dependencyMask] identifies an active context that was older
/// when this context was allocated.
/// {@category Flow Control}
class SpeculationContext extends LogicStructure {
  /// Newly allocated speculation tag.
  Logic get tag => elements[0];

  /// Active older speculation contexts.
  Logic get dependencyMask => elements[1];

  /// Number of independently tracked speculation contexts.
  final int capacity;

  /// Width of [tag].
  final int tagWidth;

  /// Creates a speculation allocation result.
  SpeculationContext(
      {required this.capacity, String name = 'speculation_context'})
      : tagWidth = max(1, capacity.log2Ceil),
        super([
          Logic(name: 'tag', width: max(1, capacity.log2Ceil)),
          Logic(name: 'dependencyMask', width: capacity),
        ], name: name) {
    _validatePositiveWidth(capacity, 'capacity');
  }

  SpeculationContext._clone(
      LogicStructure original, this.capacity, this.tagWidth, String? name)
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  SpeculationContext clone({String? name}) =>
      SpeculationContext._clone(this, capacity, tagWidth, name);
}

/// A storage identity paired with an independent wrapping age.
///
/// [tag] locates or matches an entry. [age] exists only for relative ordering
/// and must be compared using a configured wrapping-age policy.
/// {@category Flow Control}
class OrderedTag extends LogicStructure {
  /// Storage or transaction identity.
  Logic get tag => elements[0];

  /// Wrapping virtual age used for ordering.
  Logic get age => elements[1];

  /// Width of [tag].
  final int tagWidth;

  /// Width of [age].
  final int ageWidth;

  /// Creates an independently ordered tag.
  OrderedTag(
      {required this.tagWidth,
      required this.ageWidth,
      String name = 'ordered_tag'})
      : super([
          Logic(name: 'tag', width: tagWidth),
          Logic(name: 'age', width: ageWidth),
        ], name: name) {
    _validatePositiveWidth(tagWidth, 'tagWidth');
    _validatePositiveWidth(ageWidth, 'ageWidth');
  }

  OrderedTag._clone(
      LogicStructure original, this.tagWidth, this.ageWidth, String? name)
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  OrderedTag clone({String? name}) =>
      OrderedTag._clone(this, tagWidth, ageWidth, name);
}

/// A bounded tag paired with a reuse generation.
///
/// Use this identity only when a design permits tag reuse while stale traffic
/// can still arrive. Simpler quarantined lifecycles should retain plain tags.
/// {@category Flow Control}
class GenerationalTag extends LogicStructure {
  /// Bounded storage or transaction tag.
  Logic get tag => elements[0];

  /// Generation distinguishing successive owners of [tag].
  Logic get generation => elements[1];

  /// Width of [tag].
  final int tagWidth;

  /// Width of [generation].
  final int generationWidth;

  /// Creates a tag identity with an explicit reuse generation.
  GenerationalTag(
      {required this.tagWidth,
      required this.generationWidth,
      String name = 'generational_tag'})
      : super([
          Logic(name: 'tag', width: tagWidth),
          Logic(name: 'generation', width: generationWidth),
        ], name: name) {
    _validatePositiveWidth(tagWidth, 'tagWidth');
    _validatePositiveWidth(generationWidth, 'generationWidth');
  }

  GenerationalTag._clone(LogicStructure original, this.tagWidth,
      this.generationWidth, String? name)
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  GenerationalTag clone({String? name}) =>
      GenerationalTag._clone(this, tagWidth, generationWidth, name);
}

void _validatePositiveWidth(int width, String name) {
  if (width < 1) {
    throw ArgumentError.value(width, name, 'Must be positive.');
  }
}
