// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// kv_cache_block_table_core.dart
// Protocol-neutral paged KV-cache logical-to-physical block table.
//
// 2026 November 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/memory/associative/associative_invalidator.dart';
import 'package:rohd_hcl/src/memory/associative/scheduled_associative_memory.dart';
import 'package:rohd_hcl/src/memory/contracts/memory_backing.dart';
import 'package:rohd_hcl/src/static_or_runtime_control.dart';
import 'package:rohd_hcl/src/utils.dart';

/// Indexed binding update for one logical KV-cache block.
/// {@category Memory}
class KvCacheBlockBinding extends LogicStructure {
  /// Physical table entry to update.
  Logic get entryIndex => elements[0];

  /// Sequence or context identifier.
  Logic get sequenceId => elements[1];

  /// Logical block number within the sequence.
  Logic get logicalBlock => elements[2];

  /// Physical cache-block number.
  Logic get physicalBlock => elements[3];

  /// Number of owners sharing this binding.
  Logic get referenceCount => elements[4];

  /// Whether the updated entry is valid.
  Logic get entryValid => elements[5];

  /// Number of table entries.
  final int entryCount;

  /// Width of sequence identifiers.
  final int sequenceIdWidth;

  /// Width of logical block numbers.
  final int logicalBlockWidth;

  /// Width of physical block numbers.
  final int physicalBlockWidth;

  /// Width of reference counts.
  final int referenceCountWidth;

  /// Creates a KV-cache block binding update.
  KvCacheBlockBinding({
    required this.entryCount,
    required this.sequenceIdWidth,
    required this.logicalBlockWidth,
    required this.physicalBlockWidth,
    required this.referenceCountWidth,
    String name = 'kvCacheBlockBinding',
  }) : super(
          [
            Logic(name: 'entryIndex', width: widthFor(entryCount)),
            Logic(name: 'sequenceId', width: sequenceIdWidth),
            Logic(name: 'logicalBlock', width: logicalBlockWidth),
            Logic(name: 'physicalBlock', width: physicalBlockWidth),
            Logic(name: 'referenceCount', width: referenceCountWidth),
            Logic(name: 'entryValid'),
          ],
          name: name,
        ) {
    validateKvCacheBlockShape(
      entryCount: entryCount,
      sequenceIdWidth: sequenceIdWidth,
      logicalBlockWidth: logicalBlockWidth,
      physicalBlockWidth: physicalBlockWidth,
      referenceCountWidth: referenceCountWidth,
    );
  }

  KvCacheBlockBinding._clone(
    LogicStructure original, {
    required this.entryCount,
    required this.sequenceIdWidth,
    required this.logicalBlockWidth,
    required this.physicalBlockWidth,
    required this.referenceCountWidth,
    required String name,
  }) : super(
          original.elements
              .map((element) => element.clone(name: element.name))
              .toList(),
          name: name,
        );

  @override
  KvCacheBlockBinding clone({String? name}) => KvCacheBlockBinding._clone(
        this,
        entryCount: entryCount,
        sequenceIdWidth: sequenceIdWidth,
        logicalBlockWidth: logicalBlockWidth,
        physicalBlockWidth: physicalBlockWidth,
        referenceCountWidth: referenceCountWidth,
        name: name ?? this.name,
      );
}

/// Logical KV-cache block lookup request.
/// {@category Memory}
class KvCacheBlockLookup extends LogicStructure {
  /// Sequence or context identifier.
  Logic get sequenceId => elements[0];

  /// Logical block number within the sequence.
  Logic get logicalBlock => elements[1];

  /// Width of sequence identifiers.
  final int sequenceIdWidth;

  /// Width of logical block numbers.
  final int logicalBlockWidth;

  /// Creates a logical KV-cache block lookup.
  KvCacheBlockLookup({
    required this.sequenceIdWidth,
    required this.logicalBlockWidth,
    String name = 'kvCacheBlockLookup',
  }) : super(
          [
            Logic(name: 'sequenceId', width: sequenceIdWidth),
            Logic(name: 'logicalBlock', width: logicalBlockWidth),
          ],
          name: name,
        ) {
    if (sequenceIdWidth < 1 || logicalBlockWidth < 1) {
      throw ArgumentError('KV-cache lookup widths must be positive.');
    }
  }

  KvCacheBlockLookup._clone(
    LogicStructure original, {
    required this.sequenceIdWidth,
    required this.logicalBlockWidth,
    required String name,
  }) : super(
          original.elements
              .map((element) => element.clone(name: element.name))
              .toList(),
          name: name,
        );

  @override
  KvCacheBlockLookup clone({String? name}) => KvCacheBlockLookup._clone(
        this,
        sequenceIdWidth: sequenceIdWidth,
        logicalBlockWidth: logicalBlockWidth,
        name: name ?? this.name,
      );
}

/// Physical KV-cache block binding returned by a lookup.
/// {@category Memory}
class KvCacheBlockLookupResult extends LogicStructure {
  /// Whether a valid logical binding matched.
  Logic get hit => elements[0];

  /// Selected physical table entry.
  Logic get entryIndex => elements[1];

  /// Physical cache-block number.
  Logic get physicalBlock => elements[2];

  /// Number of owners sharing the selected binding.
  Logic get referenceCount => elements[3];

  /// Whether more than one valid entry matched the logical key.
  Logic get duplicateMatch => elements[4];

  /// Number of table entries.
  final int entryCount;

  /// Width of physical block numbers.
  final int physicalBlockWidth;

  /// Width of reference counts.
  final int referenceCountWidth;

  /// Creates a KV-cache block lookup result.
  KvCacheBlockLookupResult({
    required this.entryCount,
    required this.physicalBlockWidth,
    required this.referenceCountWidth,
    String name = 'kvCacheBlockLookupResult',
  }) : super(
          [
            Logic(name: 'hit'),
            Logic(name: 'entryIndex', width: widthFor(entryCount)),
            Logic(name: 'physicalBlock', width: physicalBlockWidth),
            Logic(name: 'referenceCount', width: referenceCountWidth),
            Logic(name: 'duplicateMatch'),
          ],
          name: name,
        ) {
    if (entryCount < 1 || physicalBlockWidth < 1 || referenceCountWidth < 1) {
      throw ArgumentError('KV-cache lookup-result shape is invalid.');
    }
  }

  KvCacheBlockLookupResult._clone(
    LogicStructure original, {
    required this.entryCount,
    required this.physicalBlockWidth,
    required this.referenceCountWidth,
    required String name,
  }) : super(
          original.elements
              .map((element) => element.clone(name: element.name))
              .toList(),
          name: name,
        );

  @override
  KvCacheBlockLookupResult clone({String? name}) =>
      KvCacheBlockLookupResult._clone(
        this,
        entryCount: entryCount,
        physicalBlockWidth: physicalBlockWidth,
        referenceCountWidth: referenceCountWidth,
        name: name ?? this.name,
      );
}

/// Protocol-neutral paged KV-cache logical-to-physical block table.
///
/// Bindings are installed at caller-selected entry indices. A lookup scans the
/// associative logical key, a concatenation of the sequence identifier and
/// logical block, with [SynchronousScanAssociativeMemory], and returns the
/// selected physical block and reference count. Bulk invalidation is
/// sequenced by [AssociativeInvalidator]; its entry updates have priority over
/// binding updates.
///
/// Each action is an offer accepted when its `can` output is high: `install`
/// with [canInstall], `lookup` with [canLookup], and `invalidate` with
/// [canInvalidate]. [result] is valid while [resultValid] is high, and a
/// completed invalidation is reported by [invalidationCompletionValid].
///
/// How long each is presented is chosen when the core is generated, by
/// `consumeResult` and `consumeInvalidationCompletion`. With a runtime
/// control, the result or completion is held until that action takes it.
/// With the control omitted or fixed true, its consumer is scheduled: the
/// result or completion is presented for exactly one cycle, and the core has
/// no input and no retention for it. The choice passes to the
/// [SynchronousScanAssociativeMemory] and [AssociativeInvalidator] inside.
///
/// Callers should avoid installing duplicate logical keys. If duplicates
/// exist, the lowest physical table entry is returned and
/// [KvCacheBlockLookupResult.duplicateMatch] is asserted.
/// {@category Memory}
class KvCacheBlockTable extends Module {
  /// Number of associative entries.
  final int entryCount;

  /// Width of sequence identifiers.
  final int sequenceIdWidth;

  /// Width of logical block numbers.
  final int logicalBlockWidth;

  /// Width of physical block numbers.
  final int physicalBlockWidth;

  /// Width of reference counts.
  final int referenceCountWidth;

  /// High when an offered binding would be accepted.
  Logic get canInstall => output('canInstall');

  /// High when the offered binding is accepted on this clock edge.
  Logic get installAccepted => output('installAccepted');

  /// High when an offered lookup would be accepted.
  Logic get canLookup => output('canLookup');

  /// High when the offered lookup is accepted on this clock edge.
  Logic get lookupAccepted => output('lookupAccepted');

  /// High when an offered invalidation would be accepted.
  Logic get canInvalidate => output('canInvalidate');

  /// High when the offered invalidation is accepted on this clock edge.
  Logic get invalidateAccepted => output('invalidateAccepted');

  /// High while [result] holds a completed lookup.
  Logic get resultValid => output('resultValid');

  /// High while a bulk invalidation completion awaits consumption.
  Logic get invalidationCompletionValid =>
      output('invalidationCompletionValid');

  /// High while a bulk invalidation is issuing entry updates.
  Logic get invalidationBusy => output('invalidationBusy');

  /// Completed lookup result, meaningful while [resultValid] is high.
  late final KvCacheBlockLookupResult result;

  /// Whether [result] is retained until a runtime `consumeResult` action.
  final bool retainsResult;

  /// Whether an invalidation completion is retained until a runtime
  /// `consumeInvalidationCompletion` action.
  final bool retainsInvalidationCompletion;

  /// Creates a paged KV-cache block-table core.
  KvCacheBlockTable({
    required Logic clk,
    required Logic reset,
    required Logic install,
    required KvCacheBlockBinding binding,
    required Logic lookup,
    required KvCacheBlockLookup lookupRequest,
    required Logic invalidate,
    required AssociativeInvalidationRequest invalidation,
    StaticOrRuntimeParameter? consumeResult,
    StaticOrRuntimeParameter? consumeInvalidationCompletion,
    int lookupReadLatency = 1,
    MemoryConfiguration? memoryConfiguration,
    super.name = 'kv_cache_block_table',
  })  : entryCount = binding.entryCount,
        sequenceIdWidth = binding.sequenceIdWidth,
        logicalBlockWidth = binding.logicalBlockWidth,
        physicalBlockWidth = binding.physicalBlockWidth,
        referenceCountWidth = binding.referenceCountWidth,
        retainsResult = transferIsRetained(consumeResult),
        retainsInvalidationCompletion =
            transferIsRetained(consumeInvalidationCompletion),
        super(
          definitionName: 'KvCacheBlockTable_'
              'E${binding.entryCount}_S${binding.sequenceIdWidth}_'
              'L${binding.logicalBlockWidth}_'
              'P${binding.physicalBlockWidth}_'
              'R${binding.referenceCountWidth}_'
              'T$lookupReadLatency'
              '${scheduledTransferSuffix(consumeResult, 'ScheduledResult')}'
              '${scheduledTransferSuffix(
            consumeInvalidationCompletion,
            'ScheduledCompletion',
          )}',
        ) {
    validateKvCacheBlockShape(
      entryCount: entryCount,
      sequenceIdWidth: sequenceIdWidth,
      logicalBlockWidth: logicalBlockWidth,
      physicalBlockWidth: physicalBlockWidth,
      referenceCountWidth: referenceCountWidth,
    );
    if (lookupRequest.sequenceIdWidth != sequenceIdWidth ||
        lookupRequest.logicalBlockWidth != logicalBlockWidth ||
        invalidation.entryMask.width != entryCount) {
      throw ArgumentError('KV-cache block-table core shapes mismatch.');
    }
    final indexWidth = widthFor(entryCount);
    final keyWidth = sequenceIdWidth + logicalBlockWidth;
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    install = addInput('install', install);
    lookup = addInput('lookup', lookup);
    // A runtime control becomes this core's input here and is handed to the
    // child that retains for it; a scheduled one stays a generation choice.
    final resultControl =
        resolveTransferControl(consumeResult, name: 'consumeResult')
          ..getRuntimeInput(this);
    invalidate = addInput('invalidate', invalidate);
    final completionControl = resolveTransferControl(
        consumeInvalidationCompletion,
        name: 'consumeInvalidationCompletion')
      ..getRuntimeInput(this);
    final localBinding = addTypedInput('binding', binding);
    final localLookup = addTypedInput('lookupRequest', lookupRequest);
    final localInvalidation = addTypedInput('invalidation', invalidation);
    result = addTypedOutput(
        'result',
        ({name = 'result'}) => KvCacheBlockLookupResult(
              entryCount: entryCount,
              physicalBlockWidth: physicalBlockWidth,
              referenceCountWidth: referenceCountWidth,
              name: name,
            ));

    final invalidationAdvance = Logic(name: '${name}_invalidation_advance');
    final invalidator = AssociativeInvalidator(
      clk: clk,
      reset: reset,
      load: invalidate,
      request: localInvalidation,
      advance: StaticOrRuntimeParameter.runtime(invalidationAdvance,
          name: 'advance'),
      consumeCompletion:
          completionControl.forChild(this, name: 'consumeCompletion'),
      name: '${name}_invalidator',
    );
    final invalidating = invalidator.updateValid;

    final update = AssociativeUpdateRequest(
        keyWidth: keyWidth, indexWidth: indexWidth, name: '${name}_update');
    update.index <=
        mux(invalidating, invalidator.updateIndex, localBinding.entryIndex);
    update.key <=
        mux(invalidating, Const(0, width: keyWidth),
            [localBinding.sequenceId, localBinding.logicalBlock].concat());
    update.entryValid <= ~invalidating & localBinding.entryValid;
    final associativeLookup =
        AssociativeLookupRequest(keyWidth: keyWidth, name: '${name}_lookup');
    associativeLookup.key <=
        [localLookup.sequenceId, localLookup.logicalBlock].concat();

    final memory = SynchronousScanAssociativeMemory(
      clk: clk,
      reset: reset,
      update: invalidating | install,
      updateRequest: update,
      lookup: lookup,
      lookupRequest: associativeLookup,
      consumeResponse: resultControl.forChild(this, name: 'consumeResponse'),
      entryCount: entryCount,
      readLatency: lookupReadLatency,
      memoryConfiguration: memoryConfiguration,
      name: '${name}_associative_memory',
    );
    invalidationAdvance <= invalidating & memory.canUpdate;
    final installTaken = (install & memory.canUpdate & ~invalidating)
        .named('${name}_install_taken');

    addOutput('canInstall') <= memory.canUpdate & ~invalidating;
    addOutput('installAccepted') <= installTaken;
    addOutput('canLookup') <= memory.canLookup;
    addOutput('lookupAccepted') <= memory.lookupAccepted;
    addOutput('canInvalidate') <= invalidator.canLoad;
    addOutput('invalidateAccepted') <= invalidator.loadAccepted;
    addOutput('resultValid') <= memory.responseValid;
    addOutput('invalidationCompletionValid') <= invalidator.completionValid;
    addOutput('invalidationBusy') <= invalidator.busy;

    final physicalBlocks = [
      for (var entry = 0; entry < entryCount; entry++)
        Logic(name: '${name}_physical_block_$entry', width: physicalBlockWidth),
    ];
    final referenceCounts = [
      for (var entry = 0; entry < entryCount; entry++)
        Logic(
            name: '${name}_reference_count_$entry', width: referenceCountWidth),
    ];
    Sequential(clk, reset: reset, resetValues: {
      for (final block in physicalBlocks) block: 0,
      for (final count in referenceCounts) count: 0,
    }, [
      for (var entry = 0; entry < entryCount; entry++) ...[
        If(installTaken & localBinding.entryIndex.eq(entry), then: [
          physicalBlocks[entry] < localBinding.physicalBlock,
          referenceCounts[entry] < localBinding.referenceCount,
        ]),
        If(invalidationAdvance & invalidator.updateIndex.eq(entry), then: [
          physicalBlocks[entry] < 0,
          referenceCounts[entry] < 0,
        ]),
      ],
    ]);

    final response = memory.response;
    final selectedPhysical = physicalBlocks.selectIndex(response.index);
    final selectedReference = referenceCounts.selectIndex(response.index);
    result.hit <= response.hit;
    result.entryIndex <= response.index;
    result.physicalBlock <=
        mux(response.hit, selectedPhysical,
            Const(0, width: physicalBlockWidth));
    result.referenceCount <=
        mux(response.hit, selectedReference,
            Const(0, width: referenceCountWidth));
    result.duplicateMatch <=
        (response.matchVector &
                (response.matchVector - Const(1, width: entryCount)))
            .or();
  }
}

/// Validates positive KV-cache block-table dimensions.
void validateKvCacheBlockShape({
  required int entryCount,
  required int sequenceIdWidth,
  required int logicalBlockWidth,
  required int physicalBlockWidth,
  required int referenceCountWidth,
}) {
  if (entryCount < 1 ||
      sequenceIdWidth < 1 ||
      logicalBlockWidth < 1 ||
      physicalBlockWidth < 1 ||
      referenceCountWidth < 1) {
    throw ArgumentError('KV-cache block-table dimensions must be positive.');
  }
}
