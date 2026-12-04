// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// age_selectors.dart
// Virtual-age and age-matrix oldest-eligible selection.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';

/// Returns whether [candidateAge] is older than [selectedAge].
///
/// Ages increase modulo `2^width`. Correct ordering requires all compared live
/// ages to span less than half that space.
Logic isOlderWrappingAge(
    {required Logic candidateAge,
    required Logic selectedAge,
    required String name}) {
  if (candidateAge.width != selectedAge.width) {
    throw ArgumentError('Wrapping ages must have matching widths.');
  }
  final difference =
      (selectedAge - candidateAge).named('${name}_age_difference');
  return (difference.neq(0) & ~difference[difference.width - 1])
      .named('${name}_candidate_is_older');
}

/// Selects the oldest eligible entry from wrapping virtual ages.
///
/// Equal ages resolve toward the lowest index. [maximumLiveEntries] constrains
/// the legal live-age span and must fit in less than half the age space.
/// {@category Flow Control}
class WrappingAgeSelector extends Module {
  /// Number of selectable entries.
  final int entryCount;

  /// Width of each virtual age.
  final int ageWidth;

  /// Maximum number of simultaneously live ages.
  final int maximumLiveEntries;

  /// High when at least one eligible entry is selected.
  Logic get valid => output('valid');

  /// Index of the selected entry.
  Logic get selectedIndex => output('selectedIndex');

  /// One-hot selected entry.
  Logic get selectedOneHot => output('selectedOneHot');

  /// Creates a wrapping virtual-age selector.
  WrappingAgeSelector({
    required Logic eligible,
    required List<Logic> ages,
    int? maximumLiveEntries,
    super.name = 'wrapping_age_selector',
  })  : entryCount = eligible.width,
        ageWidth = ages.isEmpty ? 0 : ages.first.width,
        maximumLiveEntries = maximumLiveEntries ?? eligible.width,
        super(
          definitionName: 'WrappingAgeSelector_'
              'E${eligible.width}_A${ages.isEmpty ? 0 : ages.first.width}_'
              'L${maximumLiveEntries ?? eligible.width}',
        ) {
    if (entryCount < 1 ||
        ages.length != entryCount ||
        ages.isEmpty ||
        ages.any((age) => age.width != ageWidth)) {
      throw ArgumentError(
          'A non-empty, equally sized age is required for every entry.');
    }
    if (ageWidth < 2 ||
        this.maximumLiveEntries < 1 ||
        this.maximumLiveEntries >= (1 << (ageWidth - 1))) {
      throw ArgumentError.value(this.maximumLiveEntries, 'maximumLiveEntries',
          'Must fit in less than half the wrapping age space.');
    }

    final localEligible = addInput('eligible', eligible, width: entryCount);
    final localAges = [
      for (var index = 0; index < entryCount; index++)
        addInput('age$index', ages[index], width: ageWidth)
    ];
    final indexWidth = max(1, (entryCount - 1).bitLength);
    Logic found = Const(0);
    Logic selected = Const(0, width: indexWidth);
    Logic selectedAge = Const(0, width: ageWidth);
    for (var index = 0; index < entryCount; index++) {
      final candidateOlder = isOlderWrappingAge(
          candidateAge: localAges[index],
          selectedAge: selectedAge,
          name: '${name}_entry_$index');
      final choose = (localEligible[index] & (~found | candidateOlder))
          .named('${name}_choose_$index');
      selected = mux(choose, Const(index, width: indexWidth), selected)
          .named('${name}_selected_index_$index');
      selectedAge = mux(choose, localAges[index], selectedAge)
          .named('${name}_selected_age_$index');
      found = (found | localEligible[index]).named('${name}_found_$index');
    }

    addOutput('valid') <= found;
    addOutput('selectedIndex', width: indexWidth) <= selected;
    addOutput('selectedOneHot', width: entryCount);
    selectedOneHot <=
        List.generate(
            entryCount,
            (index) => (found & selected.eq(index))
                .named('${name}_selected_one_hot_$index')).rconcat();
  }
}

/// Selects the oldest eligible entry from a row-major older-than matrix.
///
/// Matrix bit `olderThan[i * entryCount + j]` states that entry `i` is older
/// than entry `j`. A well-formed matrix yields exactly one oldest eligible
/// entry. [multipleOldest] diagnoses inconsistent caller-supplied state.
/// {@category Flow Control}
class AgeMatrixSelector extends Module {
  /// Number of selectable entries.
  final int entryCount;

  /// High when at least one oldest eligible entry exists.
  Logic get valid => output('valid');

  /// Index of the selected oldest entry.
  Logic get selectedIndex => output('selectedIndex');

  /// One-hot selected oldest entry.
  Logic get selectedOneHot => output('selectedOneHot');

  /// High when an inconsistent matrix identifies multiple oldest entries.
  Logic get multipleOldest => output('multipleOldest');

  /// Creates an oldest-eligible age-matrix selector.
  AgeMatrixSelector({
    required Logic eligible,
    required Logic olderThan,
    super.name = 'age_matrix_selector',
  })  : entryCount = eligible.width,
        super(
          definitionName: 'AgeMatrixSelector_E${eligible.width}',
        ) {
    if (entryCount < 1 || olderThan.width != entryCount * entryCount) {
      throw ArgumentError(
          'olderThan must contain one row-major bit per entry pair.');
    }
    final localEligible = addInput('eligible', eligible, width: entryCount);
    final localOlderThan =
        addInput('olderThan', olderThan, width: olderThan.width);
    final oldest = <Logic>[];
    for (var candidate = 0; candidate < entryCount; candidate++) {
      Logic olderThanAll = Const(1);
      for (var other = 0; other < entryCount; other++) {
        if (candidate == other) {
          continue;
        }
        olderThanAll = (olderThanAll &
                (~localEligible[other] |
                    localOlderThan[candidate * entryCount + other]))
            .named('${name}_${candidate}_older_through_$other');
      }
      oldest.add((localEligible[candidate] & olderThanAll)
          .named('${name}_oldest_$candidate'));
    }
    final indexWidth = max(1, (entryCount - 1).bitLength);
    Logic selected = Const(0, width: indexWidth);
    Logic seenOldest = Const(0);
    Logic multiple = Const(0);
    final selectedBits = <Logic>[];
    for (var index = 0; index < entryCount; index++) {
      final choose =
          (oldest[index] & ~seenOldest).named('${name}_choose_oldest_$index');
      selectedBits.add(choose);
      selected = mux(choose, Const(index, width: indexWidth), selected)
          .named('${name}_selected_index_$index');
      multiple = (multiple | (seenOldest & oldest[index]))
          .named('${name}_multiple_through_$index');
      seenOldest =
          (seenOldest | oldest[index]).named('${name}_seen_through_$index');
    }
    addOutput('valid') <= seenOldest;
    addOutput('selectedIndex', width: indexWidth) <= selected;
    addOutput('selectedOneHot', width: entryCount) <= selectedBits.rconcat();
    addOutput('multipleOldest') <= multiple;
  }
}
