// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// store_forward_selector.dart
// Youngest-older store forwarding selection.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/memory/associative/associative_match_selector.dart'
    as typed;
import 'package:rohd_hcl/rohd_hcl.dart';

/// Selects the youngest older store overlapping a load.
///
/// Selection first considers all `olderStores` with an address and byte
/// overlap. If the youngest such store fully covers the load, [forwardValid]
/// identifies it. If that youngest store only partially overlaps, the load
/// must replay; older stores are not silently combined.
/// {@category Flow Control}
class StoreForwardSelector extends Module {
  /// Number of candidate stores.
  final int entryCount;

  /// Width of global memory sequence values.
  final int sequenceWidth;

  /// High when a fully covering store was selected.
  Logic get forwardValid => output('forwardValid');

  /// Index of the selected youngest overlapping older store.
  Logic get selectedIndex => output('selectedIndex');

  /// One-hot selected store, including a partial-overlap selection.
  Logic get selectedOneHot => output('selectedOneHot');

  /// High when the youngest overlapping store does not fully cover the load.
  Logic get replayRequired => output('replayRequired');

  /// High when no older store overlaps the load.
  Logic get memoryRequired => output('memoryRequired');

  /// Creates a youngest-older store forwarding selector.
  StoreForwardSelector({
    required Logic olderStores,
    required Logic addressMatches,
    required Logic byteOverlaps,
    required Logic fullCoverage,
    required List<Logic> storeSequences,
    required int maximumLiveEntries,
    super.name = 'store_forward_selector',
  })  : entryCount = olderStores.width,
        sequenceWidth = storeSequences.isEmpty ? 0 : storeSequences.first.width,
        super(
          definitionName: 'StoreForwardSelector_E${olderStores.width}_'
              'S${storeSequences.isEmpty ? 0 : storeSequences.first.width}_'
              'L$maximumLiveEntries',
        ) {
    if (entryCount < 1 ||
        addressMatches.width != entryCount ||
        byteOverlaps.width != entryCount ||
        fullCoverage.width != entryCount ||
        storeSequences.length != entryCount ||
        storeSequences.any((sequence) => sequence.width != sequenceWidth)) {
      throw ArgumentError('Every candidate store requires matching vectors '
          'and sequence width.');
    }
    if (sequenceWidth < 2 ||
        maximumLiveEntries < 1 ||
        maximumLiveEntries >= (1 << (sequenceWidth - 1))) {
      throw ArgumentError.value(maximumLiveEntries, 'maximumLiveEntries',
          'Must fit in less than half the wrapping sequence space.');
    }
    final localOlder = addInput('olderStores', olderStores, width: entryCount);
    final localAddressMatches =
        addInput('addressMatches', addressMatches, width: entryCount);
    final localOverlaps =
        addInput('byteOverlaps', byteOverlaps, width: entryCount);
    final localCoverage =
        addInput('fullCoverage', fullCoverage, width: entryCount);
    final localSequences = [
      for (var index = 0; index < entryCount; index++)
        addInput('storeSequence$index', storeSequences[index],
            width: sequenceWidth)
    ];
    final candidates = (localOlder & localAddressMatches & localOverlaps)
        .named('${name}_overlapping_older_stores');
    final selector = typed.AssociativeMatchSelector<Logic>(
      matchVector: candidates,
      selectionValues: localSequences,
      preference: ({
        required candidateValue,
        required selectedValue,
        required candidateIndex,
        required selectedIndex,
        required name,
      }) =>
          isOlderWrappingAge(
        candidateAge: selectedValue,
        selectedAge: candidateValue,
        name: '${name}_candidate_$candidateIndex',
      ),
      selectionName: 'youngest_wrapping',
      name: '${name}_youngest_store',
    );
    final selectedCovers = (selector.selectedOneHot & localCoverage).or();
    addOutput('forwardValid') <= selector.valid & selectedCovers;
    addOutput('selectedIndex', width: selector.indexWidth) <=
        selector.selectedIndex;
    addOutput('selectedOneHot', width: entryCount) <= selector.selectedOneHot;
    addOutput('replayRequired') <= selector.valid & ~selectedCovers;
    addOutput('memoryRequired') <= ~selector.valid;
  }
}
