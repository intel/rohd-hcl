// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// scheduled_associative_memory.dart
// Scheduled associative-memory payloads, contract, and SRAM scan core.
//
// 2026 November 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Index width for a scheduled associative memory of [entryCount] entries.
int scheduledAssociativeIndexWidth(int entryCount) {
  if (entryCount <= 0) {
    throw ArgumentError.value(entryCount, 'entryCount', 'Must be positive.');
  }
  return max(1, entryCount.log2Ceil);
}

/// Selects the key-store functor for an SRAM scan of [entryCount] keys.
SynchronousMemoryFunctor selectAssociativeScanFunctor(
  MemoryConfiguration? memoryConfiguration, {
  required int keyWidth,
  required int entryCount,
  required int readLatency,
}) {
  final request = SynchronousMemoryRequest(
    dataWidth: keyWidth,
    addrWidth: scheduledAssociativeIndexWidth(entryCount),
    entryCount: entryCount,
    writePortCount: 1,
    readPortCount: 1,
    maskedWritePorts: const [false],
    readLatency: readLatency,
    readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
  );
  return resolveMemoryConfiguration(memoryConfiguration).selectFunctor(request);
}

/// A scheduled associative lookup request.
///
/// Use [AssociativeLookupRequest.typed] for a structured key; [key] then
/// preserves that schema.
/// {@category Memory}
class AssociativeLookupRequest<KeyType extends Logic> extends LogicStructure {
  /// Key to search for.
  KeyType get key => elements[0] as KeyType;

  /// Creates an associative lookup request shape with a packed key.
  AssociativeLookupRequest({
    required int keyWidth,
    String name = 'associativeLookupRequest',
  }) : super([Logic(name: 'key', width: keyWidth)], name: name) {
    if (KeyType != Logic) {
      throw ArgumentError(
          'Use AssociativeLookupRequest.typed for a specialized key type.');
    }
  }

  /// Creates a lookup request whose [key] preserves the schema of [key].
  ///
  /// [key] is a schema, not a driver.
  AssociativeLookupRequest.typed(
    KeyType key, {
    String name = 'associativeLookupRequest',
  }) : super([cloneTypedPayload(key, name: 'key')], name: name);

  AssociativeLookupRequest._clone(AssociativeLookupRequest<KeyType> original,
      {String? name})
      : super([cloneTypedPayload(original.key, name: original.key.name)],
            name: name ?? original.name);

  /// Makes a copy with the same shape.
  @override
  AssociativeLookupRequest<KeyType> clone({String? name}) =>
      AssociativeLookupRequest<KeyType>._clone(this, name: name);
}

/// A scheduled indexed associative-memory update.
///
/// Use [AssociativeUpdateRequest.typed] for a structured key; [key] then
/// preserves that schema.
/// {@category Memory}
class AssociativeUpdateRequest<KeyType extends Logic> extends LogicStructure {
  /// Entry index to update.
  Logic get index => elements[0];

  /// Key to store.
  KeyType get key => elements[1] as KeyType;

  /// Valid state to write.
  Logic get entryValid => elements[2];

  /// Creates an associative update request shape with a packed key.
  AssociativeUpdateRequest({
    required int keyWidth,
    required int indexWidth,
    String name = 'associativeUpdateRequest',
  }) : super([
          Logic(name: 'index', width: indexWidth),
          Logic(name: 'key', width: keyWidth),
          Logic(name: 'entryValid'),
        ], name: name) {
    if (KeyType != Logic) {
      throw ArgumentError(
          'Use AssociativeUpdateRequest.typed for a specialized key type.');
    }
  }

  /// Creates an update request whose [key] preserves the schema of [key].
  ///
  /// [key] is a schema, not a driver.
  AssociativeUpdateRequest.typed(
    KeyType key, {
    required int indexWidth,
    String name = 'associativeUpdateRequest',
  }) : super([
          Logic(name: 'index', width: indexWidth),
          cloneTypedPayload(key, name: 'key'),
          Logic(name: 'entryValid'),
        ], name: name);

  AssociativeUpdateRequest._clone(AssociativeUpdateRequest<KeyType> original,
      {String? name})
      : super([
          original.index.clone(),
          cloneTypedPayload(original.key, name: original.key.name),
          original.entryValid.clone(),
        ], name: name ?? original.name);

  /// Makes a copy with the same shape.
  @override
  AssociativeUpdateRequest<KeyType> clone({String? name}) =>
      AssociativeUpdateRequest<KeyType>._clone(this, name: name);
}

/// A scheduled associative lookup response.
/// {@category Memory}
class AssociativeLookupResponse extends LogicStructure {
  /// Whether any valid entry matched.
  Logic get hit => elements[0];

  /// Selected matching entry, or zero on a miss.
  Logic get index => elements[1];

  /// One bit per matching entry.
  Logic get matchVector => elements[2];

  /// Creates an associative lookup response shape.
  AssociativeLookupResponse({
    required int indexWidth,
    required int entryCount,
    String name = 'associativeLookupResponse',
  }) : super([
          Logic(name: 'hit'),
          Logic(name: 'index', width: indexWidth),
          Logic(name: 'matchVector', width: entryCount),
        ], name: name);

  AssociativeLookupResponse._clone(LogicStructure original, {String? name})
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  /// Makes a copy with the same shape.
  @override
  AssociativeLookupResponse clone({String? name}) =>
      AssociativeLookupResponse._clone(this, name: name);
}

/// Admission policy for updates to a scheduled associative memory.
enum ScheduledAssociativeUpdateAdmission {
  /// Updates are accepted only when no lookup scan or held response is active.
  ///
  /// If an update and lookup are offered together while idle, the update has
  /// priority and the lookup remains stalled.
  whenIdleUpdatePriority
}

/// Throughput and behavior of a scheduled associative-memory implementation.
///
/// Lookup latency is measured from request acceptance through the first cycle
/// in which the response is presented. Response backpressure may extend how
/// long that response remains valid, but cannot change its payload.
/// {@category Memory}
class ScheduledAssociativeMemoryContract {
  /// Width of each key.
  final int keyWidth;

  /// Width of each entry index.
  final int indexWidth;

  /// Number of searchable entries.
  final int entryCount;

  /// Whether duplicate keys may be stored.
  final AssociativeDuplicateKeyPolicy duplicateKeyPolicy;

  /// Match selected when several entries contain the requested key.
  final AssociativeMatchSelection matchSelection;

  /// Information returned for each lookup.
  final AssociativeResultShape resultShape;

  /// Key comparison semantics implemented by the search engine.
  final AssociativeMatchMode matchMode;

  /// Policy controlling when indexed updates are accepted.
  final ScheduledAssociativeUpdateAdmission updateAdmission;

  /// Maximum number of accepted lookups without a completed response.
  final int maximumOutstandingLookups;

  /// Whether responses preserve accepted request order.
  final bool responsesInOrder;

  /// Minimum accepted-request to presented-response latency.
  final int minimumResponseLatency;

  /// Maximum accepted-request to presented-response latency.
  final int maximumResponseLatency;

  /// Minimum cycles between lookup acceptances without backpressure.
  final int minimumInitiationInterval;

  /// Reset behavior of associative validity state.
  final AssociativeMemoryResetBehavior resetBehavior;

  /// Reset timing of associative validity state.
  final AssociativeMemoryResetTiming resetTiming;

  /// How the implementation participates in generated RTL.
  final AssociativeMemoryImplementationKind implementationKind;

  /// Stable identity of the selected key-store implementation.
  final String backingIdentity;

  /// Reset behavior required from the backing key store.
  final SynchronousMemoryResetBehavior backingResetBehavior;

  /// How the backing key store participates in generated RTL.
  final SynchronousMemoryImplementationKind backingImplementationKind;

  /// Creates a scheduled associative-memory contract.
  const ScheduledAssociativeMemoryContract({
    required this.keyWidth,
    required this.indexWidth,
    required this.entryCount,
    required this.duplicateKeyPolicy,
    required this.matchSelection,
    required this.resultShape,
    required this.updateAdmission,
    required this.maximumOutstandingLookups,
    required this.responsesInOrder,
    required this.minimumResponseLatency,
    required this.maximumResponseLatency,
    required this.minimumInitiationInterval,
    required this.resetBehavior,
    required this.implementationKind,
    required this.backingIdentity,
    required this.backingResetBehavior,
    required this.backingImplementationKind,
    this.resetTiming = AssociativeMemoryResetTiming.synchronous,
    this.matchMode = AssociativeMatchMode.exact,
  });
}

/// Protocol-neutral deterministic full-scan associative memory.
///
/// The key store is a synchronous 1R1W memory scanned in ascending physical
/// index order for each lookup; [contract] reports the resulting latency and
/// initiation interval. Entry validity is held outside the key store, so
/// reset invalidates every entry without an array clear.
///
/// Offer an indexed update with `update` and a lookup with `lookup`. An offer
/// is accepted on a clock edge when [canUpdate] or [canLookup] is high,
/// as reported by [updateAccepted] and [lookupAccepted]. Both are possible
/// only while no scan is active and any held response is retiring. An update
/// has priority, so [canLookup] is low while an update is offered.
///
/// [response] is valid while [responseValid] is high. How long that lasts is
/// chosen when the core is generated, by `consumeResponse`:
///
/// - With a runtime control, [response] stays stable until that action
///   retires it, and no request is accepted while a response waits. A new
///   request can be accepted in the cycle that the previous response retires.
/// - With the control omitted or fixed true, the consumer is scheduled:
///   [responseValid] is high for exactly one cycle, at the latency that
///   [contract] reports. The core then has no `consumeResponse` input and
///   presents the result from its scan registers instead of a separate
///   response register. It behaves as the retained form does when every
///   response is consumed in its first cycle.
/// {@category Memory}
class SramScanAssociativeMemory<KeyType extends Logic> extends Module {
  /// Effective behavior and timing.
  final ScheduledAssociativeMemoryContract contract;

  /// Whether [response] is retained until a runtime `consumeResponse` action.
  final bool retainsResponse;

  /// Backing-memory binding selected for this instance.
  late final SynchronousMemoryBinding memoryBinding;

  /// High when an offered update would be accepted.
  Logic get canUpdate => output('canUpdate');

  /// High when an offered lookup would be accepted.
  Logic get canLookup => output('canLookup');

  /// High when the offered update is accepted on this clock edge.
  Logic get updateAccepted => output('updateAccepted');

  /// High when the offered lookup is accepted on this clock edge.
  Logic get lookupAccepted => output('lookupAccepted');

  /// High while a lookup scan is in progress.
  Logic get busy => output('busy');

  /// High while [response] holds a completed lookup.
  Logic get responseValid => output('responseValid');

  /// Completed lookup result, meaningful while [responseValid] is high.
  late final AssociativeLookupResponse response;

  /// Creates a scan core, selecting the key store from [memoryFunctor] or,
  /// if omitted, from [memoryConfiguration].
  SramScanAssociativeMemory({
    required Logic clk,
    required Logic reset,
    required Logic update,
    required AssociativeUpdateRequest<KeyType> updateRequest,
    required Logic lookup,
    required AssociativeLookupRequest<KeyType> lookupRequest,
    required int entryCount,
    required int readLatency,
    StaticOrRuntimeParameter? consumeResponse,
    AssociativeMatchMode matchMode = AssociativeMatchMode.exact,
    AssociativeMatchSelection matchSelection =
        AssociativeMatchSelection.lowestIndex,
    AssociativeResultShape resultShape =
        AssociativeResultShape.matchVectorAndSelectedIndex,
    SynchronousMemoryFunctor? memoryFunctor,
    MemoryConfiguration? memoryConfiguration,
    AssociativeMemoryResetTiming resetTiming =
        AssociativeMemoryResetTiming.synchronous,
    String name = 'sram_scan_associative_memory',
  }) : this._resolved(
          clk: clk,
          reset: reset,
          update: update,
          updateRequest: updateRequest,
          lookup: lookup,
          lookupRequest: lookupRequest,
          consumeResponse: consumeResponse,
          entryCount: entryCount,
          readLatency: readLatency,
          matchMode: matchMode,
          matchSelection: matchSelection,
          resultShape: resultShape,
          resetTiming: resetTiming,
          memoryFunctor: memoryFunctor ??
              selectAssociativeScanFunctor(
                memoryConfiguration,
                keyWidth: lookupRequest.key.width,
                entryCount: entryCount,
                readLatency: readLatency,
              ),
          name: name,
        );

  SramScanAssociativeMemory._resolved({
    required Logic clk,
    required Logic reset,
    required Logic update,
    required AssociativeUpdateRequest<KeyType> updateRequest,
    required Logic lookup,
    required AssociativeLookupRequest<KeyType> lookupRequest,
    required StaticOrRuntimeParameter? consumeResponse,
    required int entryCount,
    required int readLatency,
    required AssociativeMatchMode matchMode,
    required AssociativeMatchSelection matchSelection,
    required AssociativeResultShape resultShape,
    required AssociativeMemoryResetTiming resetTiming,
    required SynchronousMemoryFunctor memoryFunctor,
    required String name,
  })  : contract = sramScanAssociativeMemoryContract(
          keyWidth: lookupRequest.key.width,
          entryCount: entryCount,
          readLatency: readLatency,
          matchMode: matchMode,
          matchSelection: matchSelection,
          resultShape: resultShape,
          resetTiming: resetTiming,
          memoryFunctor: memoryFunctor,
        ),
        retainsResponse = transferIsRetained(consumeResponse),
        super(
          name: name,
          definitionName: schemaQualifiedDefinitionName(
              'SramScanAssociativeMemory'
              '_${memoryFunctor.identity}'
              '_D$entryCount'
              '_L$readLatency'
              '_${matchSelection.name}'
              '_${resultShape.name}'
              '${scheduledTransferSuffix(consumeResponse, 'Scheduled')}_',
              [lookupRequest.key]),
        ) {
    if (readLatency <= 0) {
      throw ArgumentError.value(
          readLatency, 'readLatency', 'Must be positive.');
    }
    if (matchMode != AssociativeMatchMode.exact) {
      throw UnsupportedError('SramScanAssociativeMemory currently '
          'supports exact matching only.');
    }
    final indexWidth = contract.indexWidth;
    if (!rohdPayloadsCompatible([updateRequest.key, lookupRequest.key]) ||
        updateRequest.index.width != indexWidth) {
      throw ArgumentError(
          'Update key and index shapes must match the lookup key and '
          'entryCount.');
    }
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    update = addInput('update', update);
    lookup = addInput('lookup', lookup);
    // Null for a scheduled consumer, which generates no retention below.
    final consume =
        resolveTransferControl(consumeResponse, name: 'consumeResponse')
            .getRuntimeInput(this);
    final localUpdate = addTypedInput('updateRequest', updateRequest);
    final localLookup = addTypedInput('lookupRequest', lookupRequest);
    response = addTypedOutput(
        'response',
        ({name = 'response'}) => AssociativeLookupResponse(
              indexWidth: indexWidth,
              entryCount: entryCount,
              name: name,
            ));

    final memoryRead = SynchronousReadDataPortInterface<KeyType>.typed(
        localLookup.key, indexWidth);
    final memoryWrite =
        DataPortInterface<KeyType>.typed(localLookup.key, indexWidth);
    final entryValid = List.generate(
        entryCount, (index) => Logic(name: '${name}_entry_${index}_valid'));
    final scanning = Logic(name: '${name}_scanning');
    final readPending = Logic(name: '${name}_read_pending');
    final scanIndex = Logic(name: '${name}_scan_index', width: indexWidth);
    final lookupKey =
        Logic(name: '${name}_lookup_key', width: contract.keyWidth);
    final found = Logic(name: '${name}_found');
    final selectedIndex =
        Logic(name: '${name}_selected_index', width: indexWidth);
    final accumulatedMatches =
        Logic(name: '${name}_accumulated_matches', width: entryCount);
    final held = Logic(name: '${name}_response_valid');
    final reportsMatches =
        resultShape == AssociativeResultShape.matchVectorAndSelectedIndex;

    final responseRetiring = consume == null ? held : held & consume;
    final admissionAvailable = (consume == null
            ? ~scanning & ~reset
            : ~scanning & (~held | responseRetiring) & ~reset)
        .named('${name}_admission_available');
    final updateTaken = (update & admissionAvailable).named('${name}_update');
    final lookupTaken =
        (lookup & admissionAvailable & ~update).named('${name}_lookup');
    addOutput('canUpdate') <= admissionAvailable;
    addOutput('canLookup') <= admissionAvailable & ~update;
    addOutput('updateAccepted') <= updateTaken;
    addOutput('lookupAccepted') <= lookupTaken;
    addOutput('busy') <= scanning;
    addOutput('responseValid') <= held;

    memoryWrite.en <= updateTaken & localUpdate.entryValid;
    memoryWrite.addr <= localUpdate.index;
    memoryWrite.data <= localUpdate.key;
    memoryRead.en <= scanning & ~readPending;
    memoryRead.addr <= scanIndex;

    final selectedEntryValid = entryValid.selectIndex(scanIndex);
    final currentMatch =
        (selectedEntryValid & memoryRead.data.packed.eq(lookupKey))
            .named('${name}_current_match');
    final currentMatchMask = mux(currentMatch,
        Const(1, width: entryCount) << scanIndex, Const(0, width: entryCount));
    final nextMatches =
        (accumulatedMatches | currentMatchMask).named('${name}_next_matches');
    final nextFound = (found | currentMatch).named('${name}_next_found');
    final chooseCurrent =
        matchSelection == AssociativeMatchSelection.lowestIndex
            ? currentMatch & ~found
            : currentMatch;
    final nextSelected = mux(chooseCurrent, scanIndex, selectedIndex)
        .named('${name}_next_index');
    final isLast = scanIndex.eq(entryCount - 1).named('${name}_last_entry');

    final asyncReset = resetTiming == AssociativeMemoryResetTiming.asynchronous;
    final scanResetValues = {
      scanning: 0,
      readPending: 0,
      scanIndex: 0,
      lookupKey: 0,
      found: 0,
      selectedIndex: 0,
      accumulatedMatches: 0,
      held: 0,
    };
    final entryResetValues = {for (final valid in entryValid) valid: 0};
    final retire = If(responseRetiring, then: [held < 0]);
    final applyUpdate = If(updateTaken, then: [
      for (var index = 0; index < entryCount; index++)
        If(localUpdate.index.eq(index),
            then: [entryValid[index] < localUpdate.entryValid])
    ]);
    final startScan = If(lookupTaken, then: [
      scanning < 1,
      readPending < 0,
      scanIndex < 0,
      lookupKey < localLookup.key.packed,
      found < 0,
      selectedIndex < 0,
      accumulatedMatches < 0,
    ]);
    final issueRead = If(memoryRead.en, then: [readPending < 1]);

    if (consume == null) {
      // The scan registers keep the completed result through its one cycle,
      // so no response register is generated. A lookup accepted in that
      // cycle clears them only at the following edge.
      response.hit <= found;
      response.index <= selectedIndex;
      response.matchVector <=
          (reportsMatches ? accumulatedMatches : Const(0, width: entryCount));
      Sequential(clk, reset: reset, asyncReset: asyncReset, resetValues: {
        ...scanResetValues,
        ...entryResetValues,
      }, [
        retire,
        applyUpdate,
        startScan,
        issueRead,
        If(memoryRead.valid & scanning, then: [
          readPending < 0,
          found < nextFound,
          selectedIndex < nextSelected,
          accumulatedMatches < nextMatches,
          If(isLast,
              then: [scanning < 0, held < 1],
              orElse: [scanIndex < scanIndex + 1]),
        ]),
      ]);
    } else {
      final responseHit = Logic(name: '${name}_response_hit');
      final responseIndex =
          Logic(name: '${name}_response_index', width: indexWidth);
      final responseMatches =
          Logic(name: '${name}_response_matches', width: entryCount);
      response.hit <= responseHit;
      response.index <= responseIndex;
      response.matchVector <= responseMatches;
      Sequential(clk, reset: reset, asyncReset: asyncReset, resetValues: {
        ...scanResetValues,
        responseHit: 0,
        responseIndex: 0,
        responseMatches: 0,
        ...entryResetValues,
      }, [
        retire,
        applyUpdate,
        startScan,
        issueRead,
        If(memoryRead.valid & scanning, then: [
          readPending < 0,
          If(isLast, then: [
            scanning < 0,
            held < 1,
            responseHit < nextFound,
            responseIndex <
                mux(nextFound, nextSelected, Const(0, width: indexWidth)),
            responseMatches <
                (reportsMatches ? nextMatches : Const(0, width: entryCount)),
          ], orElse: [
            scanIndex < scanIndex + 1,
            found < nextFound,
            selectedIndex < nextSelected,
            accumulatedMatches < nextMatches,
          ]),
        ]),
      ]);
    }

    memoryBinding = memoryFunctor(
      clk: clk,
      reset: reset,
      writePorts: [memoryWrite],
      readPorts: [memoryRead],
      entryCount: entryCount,
      readLatency: readLatency,
      readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
      name: '${name}_keys',
    );
  }
}

/// The contract of an SRAM scan over [entryCount] keys of [keyWidth] bits.
ScheduledAssociativeMemoryContract sramScanAssociativeMemoryContract({
  required int keyWidth,
  required int entryCount,
  required int readLatency,
  required SynchronousMemoryFunctor memoryFunctor,
  AssociativeMatchMode matchMode = AssociativeMatchMode.exact,
  AssociativeMatchSelection matchSelection =
      AssociativeMatchSelection.lowestIndex,
  AssociativeResultShape resultShape =
      AssociativeResultShape.matchVectorAndSelectedIndex,
  AssociativeMemoryResetTiming resetTiming =
      AssociativeMemoryResetTiming.synchronous,
}) =>
    ScheduledAssociativeMemoryContract(
      keyWidth: keyWidth,
      indexWidth: scheduledAssociativeIndexWidth(entryCount),
      entryCount: entryCount,
      duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
      matchSelection: matchSelection,
      resultShape: resultShape,
      matchMode: matchMode,
      updateAdmission:
          ScheduledAssociativeUpdateAdmission.whenIdleUpdatePriority,
      maximumOutstandingLookups: 1,
      responsesInOrder: true,
      minimumResponseLatency: entryCount * (readLatency + 1),
      maximumResponseLatency: entryCount * (readLatency + 1),
      minimumInitiationInterval: entryCount * (readLatency + 1) + 1,
      resetBehavior: AssociativeMemoryResetBehavior.clearValidity,
      resetTiming: resetTiming,
      implementationKind: AssociativeMemoryImplementationKind.synthesizable,
      backingIdentity: memoryFunctor.identity,
      backingResetBehavior: memoryFunctor.capabilities.resetBehavior,
      backingImplementationKind: memoryFunctor.capabilities.implementationKind,
    );
