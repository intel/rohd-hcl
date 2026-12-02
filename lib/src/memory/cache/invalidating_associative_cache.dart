// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// invalidating_associative_cache.dart
// Fully associative cache with invalidate-by-key and silent replacement.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A fully associative cache with one lookup, one fill, invalidation by key,
/// and silent replacement.
///
/// Unlike [Cache], replacing a valid entry needs no eviction handshake; the
/// victim is reported by [fillEvicts] and simply overwritten. This suits
/// lookup tables and outstanding-request trackers that must drop or recycle
/// entries without stalling.
///
/// - **Lookup:** combinational. When [lookupHit] is high, [lookupIndex] and
///   [lookupData] describe the matching entry; otherwise [lookupData] is zero.
///   With `lookupInvalidate`, a hitting lookup removes its entry at the next
///   clock edge.
/// - **Fill:** when `fillEnable` is high, a valid fill (`fillValid`) updates a
///   matching entry in place or allocates one; an invalid fill removes a
///   matching entry. [fillIndex] is the entry written or removed.
/// - **Allocation:** prefers entries that are invalid, including one being
///   removed by the same cycle's lookup, before asking [replacement] for a
///   victim. [fillEvicts] is high when a live entry is replaced.
/// - **Collisions:** a fill writing the entry that the lookup removes wins, so
///   the entry stays valid with the fill's contents. Lookups read pre-edge
///   data.
/// - **Reset:** synchronous; all entries become invalid and replacement state
///   resets.
///
/// Tags use [AssociativeInvalidateMemory] and data uses a combinational-read
/// register file. A model-backed [MemoryConfiguration], explicit or scoped,
/// simulates both in Dart and, unless [replacement] is given, also selects
/// the software tree pseudo-LRU. The model-backed form is simulation-only.
class InvalidatingAssociativeCache<T extends Logic> extends Module {
  /// Number of entries.
  final int ways;

  /// Replacement policy used when no entry is free.
  ///
  /// Defaults to [CacheReplacement.model] tree pseudo-LRU when the resolved
  /// memory backing is a model, and [CacheReplacement.treePseudoLru]
  /// otherwise.
  final CacheReplacement replacement;

  /// Whether an enabled lookup found its key.
  Logic get lookupHit => output('lookupHit');

  /// Entry matching an enabled lookup, or zero on a miss.
  Logic get lookupIndex => output('lookupIndex');

  /// Data of the matching entry, or zero on a miss.
  late final T lookupData;

  /// Entry written or removed by an enabled fill.
  Logic get fillIndex => output('fillIndex');

  /// Whether the fill replaces a live entry.
  Logic get fillEvicts => output('fillEvicts');

  /// Number of valid entries.
  Logic get occupancy => output('occupancy');

  /// Whether every entry is valid.
  Logic get full => output('full');

  /// Whether no entry is valid.
  Logic get empty => output('empty');

  /// Creates a cache with [ways] entries.
  InvalidatingAssociativeCache({
    required Logic clk,
    required Logic reset,
    required Logic lookupEnable,
    required Logic lookupKey,
    required Logic fillEnable,
    required Logic fillValid,
    required Logic fillKey,
    required T fillData,
    required this.ways,
    Logic? lookupInvalidate,
    CacheReplacement? replacement,
    MemoryConfiguration? memoryConfiguration,
    super.name = 'invalidating_associative_cache',
  })  : replacement = _resolveReplacement(replacement, memoryConfiguration),
        super(
            definitionName: 'InvalidatingAssociativeCache_W${ways}_'
                'K${lookupKey.width}_${payloadShapeIdentity(fillData)}_'
                '${_replacementIdentity(replacement, memoryConfiguration)}'
                '${lookupInvalidate == null ? '' : '_LI'}_'
                '${_backingIdentity(memoryConfiguration)}') {
    if (ways < 1) {
      throw ArgumentError.value(ways, 'ways', 'Must be positive.');
    }
    if (lookupKey.width != fillKey.width || lookupKey.width < 1) {
      throw ArgumentError('Lookup and fill keys must have the same width.');
    }
    for (final signal in [
      clk,
      reset,
      lookupEnable,
      fillEnable,
      fillValid,
      if (lookupInvalidate != null) lookupInvalidate,
    ]) {
      if (signal.width != 1) {
        throw ArgumentError('Clock, reset, and controls must be bits.');
      }
    }

    final keyWidth = lookupKey.width;
    final indexWidth = max(1, (ways - 1).bitLength);
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    lookupEnable = addInput('lookupEnable', lookupEnable);
    lookupKey = addInput('lookupKey', lookupKey, width: keyWidth);
    final localInvalidate = lookupInvalidate == null
        ? Const(0)
        : addInput('lookupInvalidate', lookupInvalidate);
    fillEnable = addInput('fillEnable', fillEnable);
    fillValid = addInput('fillValid', fillValid);
    fillKey = addInput('fillKey', fillKey, width: keyWidth);
    fillData = addTypedInput('fillData', fillData);

    addOutput('lookupHit');
    addOutput('lookupIndex', width: indexWidth);
    lookupData = addTypedPayloadOutput<T>(this, 'lookupData', fillData);
    addOutput('fillIndex', width: indexWidth);
    addOutput('fillEvicts');
    addOutput('occupancy', width: (ways + 1).log2Ceil);
    addOutput('full');
    addOutput('empty');

    final lookupTag = AssociativeInvalidateLookupPort(
        indexWidth: indexWidth, keyWidth: keyWidth);
    final fillTag = AssociativeInvalidateLookupPort(
        indexWidth: indexWidth, keyWidth: keyWidth);
    final tagWrite = DataPortInterface(keyWidth, indexWidth);
    final tags = AssociativeInvalidateMemory(
        clk, reset, [tagWrite], [lookupTag, fillTag],
        entryCount: ways,
        enableValidTracking: true,
        memoryConfiguration: memoryConfiguration,
        name: 'tags');
    lookupTag.key <= lookupKey;
    fillTag.key <= fillKey;

    final lookupMatch = (lookupEnable & lookupTag.hit).named('lookupMatch');
    final lookupRemoves =
        (lookupMatch & localInvalidate).named('lookupRemoves');
    final fillMatch = (fillEnable & fillTag.hit).named('fillMatch');
    final fillUpdate = (fillMatch & fillValid).named('fillUpdate');
    final fillAllocate =
        (fillEnable & fillValid & ~fillTag.hit).named('fillAllocate');
    final fillRemove = (fillMatch & ~fillValid).named('fillRemove');

    final valid = Logic(name: 'valid', width: ways);
    final lookupFreed = [
      for (var i = 0; i < ways; i++) lookupRemoves & lookupTag.index.eq(i),
    ].rconcat().named('lookupFreed');

    final lookupAccess = ReplacementAccessInterface(ways);
    lookupAccess.en <= lookupMatch;
    lookupAccess.index <= lookupTag.index;
    final fillAccess = ReplacementAccessInterface(ways);
    fillAccess.en <= fillUpdate;
    fillAccess.index <= fillTag.index;
    final allocation = ReplacementAllocationInterface(ways);
    allocation.en <= fillAllocate;
    allocation.commit <= fillAllocate;
    this.replacement.build(
          clk: clk,
          reset: reset,
          validMask: (valid & ~lookupFreed).named('allocatableValid'),
          eligibleMask: Const(1, width: ways, fill: true),
          accesses: [lookupAccess, fillAccess],
          allocations: [allocation],
          entryCount: ways,
          name: 'replacement',
        );

    final writeIndex =
        mux(fillTag.hit, fillTag.index, allocation.index).named('writeIndex');
    final fillWrites = (fillUpdate | fillAllocate).named('fillWrites');
    final lookupInvalidates =
        (lookupRemoves & ~(fillWrites & writeIndex.eq(lookupTag.index)))
            .named('lookupInvalidates');
    lookupTag.invalidate <= lookupInvalidates;
    fillTag.invalidate <= fillRemove;
    tagWrite.en <= fillAllocate;
    tagWrite.addr <= allocation.index;
    tagWrite.data <= fillKey;

    valid <=
        [
          for (var i = 0; i < ways; i++)
            flop(
                clk,
                (fillWrites & writeIndex.eq(i)) |
                    (valid[i] &
                        ~(lookupInvalidates & lookupTag.index.eq(i)) &
                        ~(fillRemove & fillTag.index.eq(i))),
                reset: reset),
        ].rconcat();

    final dataWrite = DataPortInterface(fillData.width, indexWidth);
    dataWrite.en <= fillWrites;
    dataWrite.addr <= writeIndex;
    dataWrite.data <= fillData;
    final dataRead = DataPortInterface(fillData.width, indexWidth);
    dataRead.en <= lookupMatch;
    dataRead.addr <= lookupTag.index;
    configuredRegisterFile(clk, reset, [dataWrite], [dataRead],
        entryCount: ways,
        memoryConfiguration: memoryConfiguration,
        name: 'data');

    lookupHit <= lookupMatch;
    lookupIndex <=
        mux(lookupMatch, lookupTag.index, Const(0, width: indexWidth));
    lookupData <= dataRead.data;
    fillIndex <= writeIndex;
    fillEvicts <= fillAllocate & allocation.evict;
    occupancy <= tags.validCount!;
    full <= tags.full!;
    empty <= tags.empty!;
  }
}

String _backingIdentity(MemoryConfiguration? configuration) =>
    resolveMemoryConfiguration(configuration).backing.name;

CacheReplacement _resolveReplacement(
        CacheReplacement? replacement, MemoryConfiguration? configuration) =>
    replacement ??
    (resolveMemoryConfiguration(configuration).backing == MemoryBacking.model
        ? CacheReplacement.model(ReplacementPolicyModelKind.treePseudoLru)
        : CacheReplacement.treePseudoLru);

String _replacementIdentity(
        CacheReplacement? replacement, MemoryConfiguration? configuration) =>
    _resolveReplacement(replacement, configuration).identity;
