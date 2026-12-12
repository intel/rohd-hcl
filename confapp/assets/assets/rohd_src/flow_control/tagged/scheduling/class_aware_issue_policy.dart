// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// class_aware_issue_policy.dart
// Resource-class eligibility for multi-issue queues.
//
// 2026 September 4
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

/// Derives per-issue-lane structural eligibility from resource classes.
///
/// [entryResourceMasks] contains one resource-class mask per reservation
/// station slot. Each [issueLaneResourceMasks] entry describes the classes
/// supported by that issue lane, while [resourceAvailableMasks] describes
/// classes currently able to accept work. A slot is eligible when the three
/// masks intersect.
///
/// The returned vectors can be passed directly as the `structuralReady`
/// argument of `ReadyValidMultiIssueQueue`. Age selection, distinct-slot
/// arbitration, and dispatch ownership remain responsibilities of that queue.
/// {@category Flow Control}
List<Logic> classAwareIssueStructuralReady({
  required List<Logic> entryResourceMasks,
  required List<Logic> issueLaneResourceMasks,
  required List<Logic> resourceAvailableMasks,
  required int resourceCount,
  required String name,
}) {
  if (resourceCount < 1 ||
      entryResourceMasks.isEmpty ||
      issueLaneResourceMasks.isEmpty ||
      issueLaneResourceMasks.length != resourceAvailableMasks.length ||
      entryResourceMasks.any((mask) => mask.width != resourceCount) ||
      issueLaneResourceMasks.any((mask) => mask.width != resourceCount) ||
      resourceAvailableMasks.any((mask) => mask.width != resourceCount)) {
    throw ArgumentError(
        'Class masks, lane masks, and availability masks must have matching '
        'positive dimensions.');
  }

  return [
    for (var lane = 0; lane < issueLaneResourceMasks.length; lane++)
      [
        for (final entryMask in entryResourceMasks)
          (entryMask &
                  issueLaneResourceMasks[lane] &
                  resourceAvailableMasks[lane])
              .or()
      ].rconcat().named('${name}_lane_${lane}_structural_ready')
  ];
}

/// Derives issue eligibility from encoded per-entry resource classes.
///
/// This is the encoded counterpart of [classAwareIssueStructuralReady].
/// [entryClasses] uses an integer encoding. Each issue lane and its current
/// availability use one bit per class. Entries with out-of-range encodings
/// are ineligible on every lane.
List<Logic> encodedClassIssueStructuralReady({
  required List<Logic> entryClasses,
  required List<Logic> issueLaneClassMasks,
  required List<Logic> classAvailableMasks,
  required int classCount,
  required String name,
}) {
  if (classCount < 1 ||
      entryClasses.isEmpty ||
      issueLaneClassMasks.isEmpty ||
      issueLaneClassMasks.length != classAvailableMasks.length ||
      issueLaneClassMasks.any((mask) => mask.width != classCount) ||
      classAvailableMasks.any((mask) => mask.width != classCount)) {
    throw ArgumentError(
      'Encoded classes and lane masks must have matching positive dimensions.',
    );
  }
  final requiredWidth = classCount.log2Ceil < 1 ? 1 : classCount.log2Ceil;
  if (entryClasses.any((entryClass) => entryClass.width < requiredWidth)) {
    throw ArgumentError(
      'Every encoded entry class must represent the configured class count.',
    );
  }

  return [
    for (var lane = 0; lane < issueLaneClassMasks.length; lane++)
      [
        for (var entry = 0; entry < entryClasses.length; entry++)
          [
            for (var resource = 0; resource < classCount; resource++)
              entryClasses[entry].eq(resource) &
                  issueLaneClassMasks[lane][resource] &
                  classAvailableMasks[lane][resource],
          ].rconcat().or(),
      ].rconcat().named('${name}_lane_${lane}_structural_ready'),
  ];
}
