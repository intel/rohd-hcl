// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_associative_memory.dart
// Ready/valid scheduled associative-memory shells.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Base API for an ordered ready/valid associative memory.
///
/// Lookup and update requests are consumers. Lookup responses are irrevocable:
/// once presented, the payload remains stable until accepted.
/// {@category Memory}
abstract class ReadyValidAssociativeMemory extends Module {
  /// Effective behavior and timing.
  final ScheduledAssociativeMemoryContract contract;

  /// Clock used by the implementation.
  @protected
  late final Logic clk;

  /// Active-high synchronous reset.
  @protected
  late final Logic reset;

  /// Lookup request channel.
  @protected
  late final ReadyValidInterface<AssociativeLookupRequest> lookupRequest;

  /// Indexed update request channel.
  @protected
  late final ReadyValidInterface<AssociativeUpdateRequest> updateRequest;

  /// Irrevocable lookup response channel.
  @protected
  late final IrrevocableReadyValidInterface<AssociativeLookupResponse>
      lookupResponse;

  /// Creates and connects the common scheduled associative-memory ports.
  ReadyValidAssociativeMemory({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<AssociativeLookupRequest> lookupRequest,
    required ReadyValidInterface<AssociativeUpdateRequest> updateRequest,
    required IrrevocableReadyValidInterface<AssociativeLookupResponse>
        lookupResponse,
    required this.contract,
    required super.name,
    required super.definitionName,
  }) {
    if (lookupRequest.data.key.width != contract.keyWidth ||
        updateRequest.data.key.width != contract.keyWidth ||
        updateRequest.data.index.width != contract.indexWidth ||
        lookupResponse.data.index.width != contract.indexWidth ||
        lookupResponse.data.matchVector.width != contract.entryCount) {
      throw ArgumentError(
          'Ready/valid associative-memory ports do not match the contract.');
    }
    this.clk = addInput('clk', clk);
    this.reset = addInput('reset', reset);
    this.lookupRequest = addPairInterface(lookupRequest, PairRole.consumer,
        uniquify: (original) => 'lookupRequest_$original');
    this.updateRequest = addPairInterface(updateRequest, PairRole.consumer,
        uniquify: (original) => 'updateRequest_$original');
    this.lookupResponse = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<AssociativeLookupResponse>(
          lookupResponse.data.clone()),
      lookupResponse,
      PairRole.provider,
      uniquify: (original) => 'lookupResponse_$original',
    );
  }
}

/// A ready/valid shell around [SynchronousScanAssociativeMemory].
///
/// At most one lookup is outstanding. The core scans entries in ascending
/// physical-index order and uses [contract]'s selection policy to choose among
/// duplicate matches. Updates are admitted only while no scan or stalled
/// response is active, and have priority over simultaneous lookups.
/// {@category Memory}
class ReadyValidSynchronousScanAssociativeMemory
    extends ReadyValidAssociativeMemory {
  /// Backing-memory binding selected for this instance.
  late final SynchronousMemoryBinding memoryBinding;

  /// Creates a deterministic SRAM-style associative-memory scan controller.
  ReadyValidSynchronousScanAssociativeMemory({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<AssociativeLookupRequest> lookupRequest,
    required ReadyValidInterface<AssociativeUpdateRequest> updateRequest,
    required IrrevocableReadyValidInterface<AssociativeLookupResponse>
        lookupResponse,
    required int entryCount,
    required int readLatency,
    AssociativeMatchMode matchMode = AssociativeMatchMode.exact,
    AssociativeMatchSelection matchSelection =
        AssociativeMatchSelection.lowestIndex,
    AssociativeResultShape resultShape =
        AssociativeResultShape.matchVectorAndSelectedIndex,
    SynchronousMemoryFunctor? memoryFunctor,
    MemoryConfiguration? memoryConfiguration,
    AssociativeMemoryResetTiming resetTiming =
        AssociativeMemoryResetTiming.synchronous,
    String name = 'ready_valid_synchronous_scan_associative_memory',
  }) : this._resolved(
          clk: clk,
          reset: reset,
          lookupRequest: lookupRequest,
          updateRequest: updateRequest,
          lookupResponse: lookupResponse,
          entryCount: entryCount,
          readLatency: readLatency,
          matchSelection: matchSelection,
          resultShape: resultShape,
          matchMode: matchMode,
          resetTiming: resetTiming,
          memoryFunctor: memoryFunctor ??
              selectAssociativeScanFunctor(
                memoryConfiguration,
                keyWidth: lookupRequest.data.key.width,
                entryCount: entryCount,
                readLatency: readLatency,
              ),
          name: name,
        );

  // The explicit super call also constructs the resolved contract.
  // ignore: use_super_parameters
  ReadyValidSynchronousScanAssociativeMemory._resolved({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<AssociativeLookupRequest> lookupRequest,
    required ReadyValidInterface<AssociativeUpdateRequest> updateRequest,
    required IrrevocableReadyValidInterface<AssociativeLookupResponse>
        lookupResponse,
    required int entryCount,
    required int readLatency,
    required AssociativeMatchSelection matchSelection,
    required AssociativeResultShape resultShape,
    required AssociativeMatchMode matchMode,
    required AssociativeMemoryResetTiming resetTiming,
    required SynchronousMemoryFunctor memoryFunctor,
    required String name,
  }) : super(
          clk: clk,
          reset: reset,
          lookupRequest: lookupRequest,
          updateRequest: updateRequest,
          lookupResponse: lookupResponse,
          contract: synchronousScanAssociativeMemoryContract(
            keyWidth: lookupRequest.data.key.width,
            entryCount: entryCount,
            readLatency: readLatency,
            memoryFunctor: memoryFunctor,
            matchMode: matchMode,
            matchSelection: matchSelection,
            resultShape: resultShape,
            resetTiming: resetTiming,
          ),
          definitionName: 'ReadyValidSynchronousScanAssociativeMemory'
              '_${memoryFunctor.identity}'
              '_D$entryCount'
              '_W${lookupRequest.data.key.width}'
              '_L$readLatency'
              '_${matchSelection.name}'
              '_${resultShape.name}',
          name: name,
        ) {
    final update = Logic(name: '${name}_update');
    final updatePayload =
        this.updateRequest.data.cloneTyped(name: '${name}_update_request');
    final lookup = Logic(name: '${name}_lookup');
    final lookupPayload =
        this.lookupRequest.data.cloneTyped(name: '${name}_lookup_request');
    final consumeResponse = Logic(name: '${name}_consume_response');
    final responseEgress =
        ReadyValidEgressAttachmentPolicy<AssociativeLookupResponse>(
      coreGatesTransfer: true,
    );
    final core = SynchronousScanAssociativeMemory(
      clk: this.clk,
      reset: this.reset,
      update: update,
      updateRequest: updatePayload,
      lookup: lookup,
      lookupRequest: lookupPayload,
      consumeResponse: responseEgress.transferControl(consumeResponse,
          name: 'consumeResponse'),
      entryCount: entryCount,
      readLatency: readLatency,
      matchMode: matchMode,
      matchSelection: matchSelection,
      resultShape: resultShape,
      memoryFunctor: memoryFunctor,
      resetTiming: resetTiming,
      name: '${name}_core',
    );
    // The core qualifies every action with its own condition.
    ReadyValidIngressAttachmentPolicy<AssociativeUpdateRequest>(
      supportsSameCycleReplacement: false,
      coreGatesAccept: true,
    ).attach(
      upstream: this.updateRequest,
      canAccept: core.canUpdate,
      accept: update,
      payload: updatePayload,
    );
    ReadyValidIngressAttachmentPolicy<AssociativeLookupRequest>(
      supportsSameCycleReplacement: false,
      coreGatesAccept: true,
    ).attach(
      upstream: this.lookupRequest,
      canAccept: core.canLookup,
      accept: lookup,
      payload: lookupPayload,
    );
    responseEgress.attach(
      downstream: this.lookupResponse,
      offerValid: core.responseValid,
      payload: core.response,
      transfer: consumeResponse,
    );
    memoryBinding = core.memoryBinding;
  }
}
