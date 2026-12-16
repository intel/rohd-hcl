// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// wrapping_age_mask.dart
// Per-entry wrapping-age relation masks.
//
// 2026 August 31
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Classifies valid entries relative to one wrapping reference age.
///
/// Ages increase modulo `2^width`. Correct classification requires all valid
/// entry ages and the reference age to span less than half that space.
/// [equalOrYoungerEntries] is useful when the reference denotes the first age
/// after a retained boundary; [youngerEntries] is useful when the reference
/// denotes the retained operation itself.
/// {@category Flow Control}
class WrappingAgeMask extends Module {
  /// Number of classified entries.
  final int entryCount;

  /// Width of every wrapping age.
  final int ageWidth;

  /// Maximum number of simultaneously live ages.
  final int maximumLiveEntries;

  /// Valid entries older than the reference age.
  Logic get olderEntries => output('olderEntries');

  /// Valid entries equal to the reference age.
  Logic get equalEntries => output('equalEntries');

  /// Valid entries younger than the reference age.
  Logic get youngerEntries => output('youngerEntries');

  /// Valid entries equal to or younger than the reference age.
  Logic get equalOrYoungerEntries => output('equalOrYoungerEntries');

  /// Creates wrapping-age relation masks.
  WrappingAgeMask(
      {required Logic validEntries,
      required List<Logic> entryAges,
      required Logic referenceAge,
      required this.maximumLiveEntries,
      super.name = 'wrapping_age_mask'})
      : entryCount = validEntries.width,
        ageWidth = referenceAge.width,
        super(
            definitionName: 'WrappingAgeMask_E${validEntries.width}_'
                'A${referenceAge.width}_L$maximumLiveEntries') {
    if (entryCount < 1 ||
        entryAges.length != entryCount ||
        entryAges.any((age) => age.width != ageWidth)) {
      throw ArgumentError(
          'Every valid entry requires one age matching referenceAge.');
    }
    if (ageWidth < 2 ||
        maximumLiveEntries < 1 ||
        maximumLiveEntries >= (1 << (ageWidth - 1))) {
      throw ArgumentError.value(maximumLiveEntries, 'maximumLiveEntries',
          'Must fit in less than half the wrapping age space.');
    }

    final localValid =
        addInput('validEntries', validEntries, width: entryCount);
    final localAges = [
      for (var index = 0; index < entryCount; index++)
        addInput('entryAge$index', entryAges[index], width: ageWidth)
    ];
    final localReference =
        addInput('referenceAge', referenceAge, width: ageWidth);
    final older = <Logic>[];
    final equal = <Logic>[];
    final younger = <Logic>[];
    for (var index = 0; index < entryCount; index++) {
      final entryOlder = isOlderWrappingAge(
          candidateAge: localAges[index],
          selectedAge: localReference,
          name: '${name}_entry_${index}_older');
      final entryYounger = isOlderWrappingAge(
          candidateAge: localReference,
          selectedAge: localAges[index],
          name: '${name}_entry_${index}_younger');
      older.add(
          (localValid[index] & entryOlder).named('${name}_older_entry_$index'));
      equal.add((localValid[index] & localAges[index].eq(localReference))
          .named('${name}_equal_entry_$index'));
      younger.add((localValid[index] & entryYounger)
          .named('${name}_younger_entry_$index'));
    }

    addOutput('olderEntries', width: entryCount) <= older.rconcat();
    addOutput('equalEntries', width: entryCount) <= equal.rconcat();
    addOutput('youngerEntries', width: entryCount) <= younger.rconcat();
    addOutput('equalOrYoungerEntries', width: entryCount) <=
        (equal.rconcat() | younger.rconcat());
  }
}
