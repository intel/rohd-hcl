// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_violation_detector.dart
// Oldest-younger load violation selection.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/memory/associative/associative_match_selector.dart'
    as typed;
import 'package:rohd_hcl/rohd_hcl.dart';

/// Finds the oldest younger executed load conflicting with a resolved store.
///
/// A conflict requires valid resolved addresses, equal compared address bits,
/// and at least one overlapping byte. The caller may compare page offsets
/// early or full physical addresses later by choosing the supplied address
/// width.
/// {@category Flow Control}
class MemoryViolationDetector extends Module {
  /// Number of candidate loads.
  final int loadCount;

  /// High when a violating load was found.
  Logic get violation => output('violation');

  /// Index of the oldest violating younger load.
  Logic get violatingLoadIndex => output('violatingLoadIndex');

  /// One-hot oldest violating load.
  Logic get violatingLoadOneHot => output('violatingLoadOneHot');

  /// Every younger executed load conflicting with the store.
  Logic get violatingLoads => output('violatingLoads');

  /// Creates an oldest-younger memory violation detector.
  MemoryViolationDetector({
    required Logic storeValid,
    required Logic storeAddress,
    required Logic storeByteEnable,
    required Logic storeSequence,
    required Logic loadValid,
    required Logic loadExecuted,
    required Logic loadAddressValid,
    required List<Logic> loadAddresses,
    required List<Logic> loadByteEnables,
    required List<Logic> loadSequences,
    required int maximumLiveEntries,
    super.name = 'memory_violation_detector',
  })  : loadCount = loadValid.width,
        super(
          definitionName: 'MemoryViolationDetector_L${loadValid.width}_'
              'A${storeAddress.width}_B${storeByteEnable.width}_'
              'S${storeSequence.width}_M$maximumLiveEntries',
        ) {
    if (loadCount < 1 ||
        loadExecuted.width != loadCount ||
        loadAddressValid.width != loadCount ||
        loadAddresses.length != loadCount ||
        loadByteEnables.length != loadCount ||
        loadSequences.length != loadCount ||
        loadAddresses.any((address) => address.width != storeAddress.width) ||
        loadByteEnables
            .any((enable) => enable.width != storeByteEnable.width) ||
        loadSequences
            .any((sequence) => sequence.width != storeSequence.width)) {
      throw ArgumentError('Every load requires consistent state and widths.');
    }
    if (storeSequence.width < 2 ||
        maximumLiveEntries < 1 ||
        maximumLiveEntries >= (1 << (storeSequence.width - 1))) {
      throw ArgumentError.value(maximumLiveEntries, 'maximumLiveEntries',
          'Must fit in less than half the wrapping sequence space.');
    }
    final localStoreValid = addInput('storeValid', storeValid);
    final localStoreAddress =
        addInput('storeAddress', storeAddress, width: storeAddress.width);
    final localStoreByteEnable = addInput('storeByteEnable', storeByteEnable,
        width: storeByteEnable.width);
    final localStoreSequence =
        addInput('storeSequence', storeSequence, width: storeSequence.width);
    final localLoadValid = addInput('loadValid', loadValid, width: loadCount);
    final localLoadExecuted =
        addInput('loadExecuted', loadExecuted, width: loadCount);
    final localLoadAddressValid =
        addInput('loadAddressValid', loadAddressValid, width: loadCount);
    final localAddresses = [
      for (var index = 0; index < loadCount; index++)
        addInput('loadAddress$index', loadAddresses[index],
            width: storeAddress.width)
    ];
    final localByteEnables = [
      for (var index = 0; index < loadCount; index++)
        addInput('loadByteEnable$index', loadByteEnables[index],
            width: storeByteEnable.width)
    ];
    final localSequences = [
      for (var index = 0; index < loadCount; index++)
        addInput('loadSequence$index', loadSequences[index],
            width: storeSequence.width)
    ];

    final candidates = <Logic>[];
    for (var index = 0; index < loadCount; index++) {
      final younger = isOlderWrappingAge(
          candidateAge: localStoreSequence,
          selectedAge: localSequences[index],
          name: '${name}_load_${index}_younger');
      candidates.add((localStoreValid &
              localLoadValid[index] &
              localLoadExecuted[index] &
              localLoadAddressValid[index] &
              younger)
          .named('${name}_candidate_$index'));
    }
    final matcher = MemoryAddressMatcher(
      queryAddress: localStoreAddress,
      queryByteEnable: localStoreByteEnable,
      candidateValid: candidates.rconcat(),
      candidateAddresses: localAddresses,
      candidateByteEnables: localByteEnables,
      name: '${name}_address_matcher',
    );
    final selector = typed.AssociativeMatchSelector<Logic>(
      matchVector: matcher.byteOverlaps,
      selectionValues: localSequences,
      preference: ({
        required candidateValue,
        required selectedValue,
        required candidateIndex,
        required selectedIndex,
        required name,
      }) =>
          isOlderWrappingAge(
        candidateAge: candidateValue,
        selectedAge: selectedValue,
        name: '${name}_candidate_$candidateIndex',
      ),
      selectionName: 'oldest_wrapping',
      name: '${name}_oldest_load',
    );
    addOutput('violation') <= selector.valid;
    addOutput('violatingLoadIndex', width: selector.indexWidth) <=
        selector.selectedIndex;
    addOutput('violatingLoadOneHot', width: loadCount) <=
        selector.selectedOneHot;
    addOutput('violatingLoads', width: loadCount) <= matcher.byteOverlaps;
  }
}
