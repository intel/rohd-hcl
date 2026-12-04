// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_kv_cache_block_table.dart
// Ready/valid paged KV-cache logical-to-physical block table.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/memory/associative/associative_invalidator.dart';
import 'package:rohd_hcl/src/memory/cache/kv_cache_block_table_core.dart';

/// Ready/valid shell around [KvCacheBlockTable].
///
/// Bindings are installed at caller-selected entry indices. Lookups scan the
/// associative logical key and return the selected physical block and
/// reference count. Bulk invalidation delegates ordered entry clearing to
/// [AssociativeInvalidator]. Invalidation updates have priority over
/// binding updates.
///
/// Callers should avoid installing duplicate logical keys. If duplicates
/// exist, the lowest physical table entry is returned and
/// [KvCacheBlockLookupResult.duplicateMatch] is asserted.
/// {@category Inference}
class ReadyValidKvCacheBlockTable extends Module {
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

  /// High while a bulk invalidation is issuing entry updates.
  Logic get invalidationBusy => output('invalidationBusy');

  late final ReadyValidInterface<KvCacheBlockBinding> _bindings;
  late final ReadyValidInterface<KvCacheBlockLookup> _lookups;
  late final IrrevocableReadyValidInterface<KvCacheBlockLookupResult>
      _lookupResults;
  late final ReadyValidInterface<AssociativeInvalidationRequest> _invalidations;
  late final IrrevocableReadyValidInterface<Logic> _invalidationCompletions;

  /// Creates a paged KV-cache block table.
  ReadyValidKvCacheBlockTable({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<KvCacheBlockBinding> bindings,
    required ReadyValidInterface<KvCacheBlockLookup> lookups,
    required ReadyValidInterface<KvCacheBlockLookupResult> lookupResults,
    required ReadyValidInterface<AssociativeInvalidationRequest> invalidations,
    required ReadyValidInterface<Logic> invalidationCompletions,
    required this.entryCount,
    required this.sequenceIdWidth,
    required this.logicalBlockWidth,
    required this.physicalBlockWidth,
    required this.referenceCountWidth,
    int lookupReadLatency = 1,
    super.name = 'ready_valid_kv_cache_block_table',
  }) : super(
          definitionName: 'ReadyValidKvCacheBlockTable_'
              'E${entryCount}_S${sequenceIdWidth}_L${logicalBlockWidth}_'
              'P${physicalBlockWidth}_R${referenceCountWidth}_'
              'T$lookupReadLatency',
        ) {
    validateKvCacheBlockShape(
      entryCount: entryCount,
      sequenceIdWidth: sequenceIdWidth,
      logicalBlockWidth: logicalBlockWidth,
      physicalBlockWidth: physicalBlockWidth,
      referenceCountWidth: referenceCountWidth,
    );
    if (bindings.data.entryCount != entryCount ||
        bindings.data.sequenceIdWidth != sequenceIdWidth ||
        bindings.data.logicalBlockWidth != logicalBlockWidth ||
        bindings.data.physicalBlockWidth != physicalBlockWidth ||
        bindings.data.referenceCountWidth != referenceCountWidth ||
        lookups.data.sequenceIdWidth != sequenceIdWidth ||
        lookups.data.logicalBlockWidth != logicalBlockWidth ||
        lookupResults.data.entryCount != entryCount ||
        lookupResults.data.physicalBlockWidth != physicalBlockWidth ||
        lookupResults.data.referenceCountWidth != referenceCountWidth ||
        invalidations.data.entryMask.width != entryCount ||
        invalidationCompletions.data.width != 1) {
      throw ArgumentError('KV-cache block-table interface shapes mismatch.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    _bindings = addPairInterface(
      bindings,
      PairRole.consumer,
      uniquify: (original) => 'bindings_$original',
    );
    _lookups = addPairInterface(
      lookups,
      PairRole.consumer,
      uniquify: (original) => 'lookups_$original',
    );
    _lookupResults = addPairInterfaceFrom(
      IrrevocableReadyValidInterface(lookupResults.data.clone()),
      lookupResults,
      PairRole.provider,
      uniquify: (original) => 'lookupResults_$original',
    );
    _invalidations = addPairInterface(
      invalidations,
      PairRole.consumer,
      uniquify: (original) => 'invalidations_$original',
    );
    _invalidationCompletions = addPairInterfaceFrom(
      IrrevocableReadyValidInterface(invalidationCompletions.data.clone()),
      invalidationCompletions,
      PairRole.provider,
      uniquify: (original) => 'invalidationCompletions_$original',
    );

    final install = Logic(name: '${name}_install');
    final binding = _bindings.data.cloneTyped(name: '${name}_binding');
    final lookup = Logic(name: '${name}_lookup');
    final lookupRequest =
        _lookups.data.cloneTyped(name: '${name}_lookup_request');
    final consumeResult = Logic(name: '${name}_consume_result');
    final invalidate = Logic(name: '${name}_invalidate');
    final invalidation =
        _invalidations.data.cloneTyped(name: '${name}_invalidation');
    final consumeInvalidationCompletion =
        Logic(name: '${name}_consume_invalidation_completion');
    final resultEgress =
        ReadyValidEgressAttachmentPolicy<KvCacheBlockLookupResult>(
      coreGatesTransfer: true,
    );
    final completionEgress =
        ReadyValidEgressAttachmentPolicy<Logic>(coreGatesTransfer: true);
    final core = KvCacheBlockTable(
      clk: localClk,
      reset: localReset,
      install: install,
      binding: binding,
      lookup: lookup,
      lookupRequest: lookupRequest,
      consumeResult:
          resultEgress.transferControl(consumeResult, name: 'consumeResult'),
      invalidate: invalidate,
      invalidation: invalidation,
      consumeInvalidationCompletion: completionEgress.transferControl(
          consumeInvalidationCompletion,
          name: 'consumeInvalidationCompletion'),
      lookupReadLatency: lookupReadLatency,
      name: '${name}_core',
    );
    // The core qualifies every action with its own condition.
    ReadyValidIngressAttachmentPolicy<KvCacheBlockBinding>(
      supportsSameCycleReplacement: false,
      coreGatesAccept: true,
    ).attach(
      upstream: _bindings,
      canAccept: core.canInstall,
      accept: install,
      payload: binding,
    );
    ReadyValidIngressAttachmentPolicy<KvCacheBlockLookup>(
      supportsSameCycleReplacement: false,
      coreGatesAccept: true,
    ).attach(
      upstream: _lookups,
      canAccept: core.canLookup,
      accept: lookup,
      payload: lookupRequest,
    );
    ReadyValidIngressAttachmentPolicy<AssociativeInvalidationRequest>(
      supportsSameCycleReplacement: false,
      coreGatesAccept: true,
    ).attach(
      upstream: _invalidations,
      canAccept: core.canInvalidate,
      accept: invalidate,
      payload: invalidation,
    );
    resultEgress.attach(
      downstream: _lookupResults,
      offerValid: core.resultValid,
      payload: core.result,
      transfer: consumeResult,
    );
    completionEgress.attach(
      downstream: _invalidationCompletions,
      offerValid: core.invalidationCompletionValid,
      payload: Const(1),
      transfer: consumeInvalidationCompletion,
    );
    addOutput('invalidationBusy') <= core.invalidationBusy;
  }
}
