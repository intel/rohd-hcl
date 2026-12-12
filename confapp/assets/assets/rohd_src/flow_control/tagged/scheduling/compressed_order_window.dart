// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// compressed_order_window.dart
// Grouped ordered retirement metadata and selection.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Ordered metadata for one compressed instruction group.
///
/// A group may contain fewer than [maxUops] valid uops. Completion and
/// exception/flush state are represented per uop so a retirement policy can
/// stop at the oldest unresolved or faulting group without expanding the
/// storage into one slot per uop.
class CompressedOrderEntry<LogicType extends Logic> extends LogicStructure {
  /// Group-specific metadata retained by the backend.
  LogicType get metadata => elements[0] as LogicType;

  /// Number of valid uops in this group.
  Logic get uopCount => elements[1];

  /// Completion bit for each possible uop.
  Logic get completedMask => elements[2];

  /// Exception bit for each possible uop.
  Logic get exceptionMask => elements[3];

  /// Redirect/flush bit for each possible uop.
  Logic get flushMask => elements[4];

  /// Number of physical destinations represented by this group.
  Logic get realDestCount => elements[5];

  /// Maximum uops represented by one group.
  final int maxUops;

  /// Width of [uopCount].
  final int uopCountWidth;

  /// Width of [realDestCount].
  final int realDestCountWidth;

  /// Creates grouped ordered metadata.
  CompressedOrderEntry({
    required LogicType metadata,
    required this.maxUops,
    required this.uopCountWidth,
    required this.realDestCountWidth,
    String? name,
  }) : super([
          metadata,
          Logic(name: 'uopCount', width: uopCountWidth),
          Logic(name: 'completedMask', width: maxUops),
          Logic(name: 'exceptionMask', width: maxUops),
          Logic(name: 'flushMask', width: maxUops),
          Logic(name: 'realDestCount', width: realDestCountWidth),
        ], name: name ?? '${metadata.name}_compressed_entry') {
    if (maxUops < 1 || uopCountWidth < 1 || realDestCountWidth < 1) {
      throw ArgumentError('Compressed entry widths must be positive.');
    }
    if (uopCountWidth < max(1, (maxUops + 1).log2Ceil)) {
      throw ArgumentError('uopCountWidth must represent maxUops.');
    }
  }

  CompressedOrderEntry._clone(LogicStructure original, this.maxUops,
      this.uopCountWidth, this.realDestCountWidth, String? name)
      : super(original.elements.map((element) => element.cloneTyped()).toList(),
            name: name ?? original.name);

  @override
  CompressedOrderEntry<LogicType> clone({String? name}) =>
      CompressedOrderEntry<LogicType>._clone(
          this, maxUops, uopCountWidth, realDestCountWidth, name);
}

String _compressedRetirementDefinitionName<LogicType extends Logic,
        EntryType extends CompressedOrderEntry<LogicType>>(
    CompactedLanes<Logic> headWindow,
    List<EntryType> entries,
    CompactedLanes<Tagged<EntryType>> downstream) {
  final entry = entries.firstOrNull;
  return 'ReadyValidCompressedRetirementSelector_'
      'L${headWindow.laneCount}_U${entry?.maxUops ?? 0}_'
      'M${entry?.metadata.width ?? 0}_'
      '${payloadShapesIdentity([headWindow, ...entries, downstream])}';
}

/// Selects the oldest complete prefix of compressed instruction groups.
///
/// This module computes grouped completion and retirement eligibility, then
/// delegates buffering and irrevocable output behavior to
/// [ReadyValidMultiRetirementSelector]. A group is complete when all valid uops
/// have completed. Exception or flush bits stop retirement at that group,
/// leaving precise trap/redirect policy to the caller.
class ReadyValidCompressedRetirementSelector<LogicType extends Logic,
    EntryType extends CompressedOrderEntry<LogicType>> extends Module {
  /// Number of grouped order lanes.
  final int laneCount;

  /// Existing contiguous-prefix retirement implementation.
  late final ReadyValidMultiRetirementSelector<EntryType> selector;

  /// Creates a compressed grouped retirement selector.
  ReadyValidCompressedRetirementSelector({
    required Logic clk,
    required Logic reset,
    required Logic quiesce,
    required CompactedLanes<Logic> headWindow,
    required List<EntryType> entries,
    required ReadyValidInterface<CompactedLanes<Tagged<EntryType>>> downstream,
    super.name = 'ready_valid_compressed_retirement_selector',
  })  : laneCount = headWindow.laneCount,
        super(
          definitionName: _compressedRetirementDefinitionName(
              headWindow, entries, downstream.data),
        ) {
    if (entries.length != headWindow.laneCount || entries.isEmpty) {
      throw ArgumentError('Compressed entries must match head-window lanes.');
    }
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localQuiesce = addInput('quiesce', quiesce);
    final localHeadWindow = addTypedInput('headWindow', headWindow);
    final localEntries = [
      for (var lane = 0; lane < entries.length; lane++)
        addTypedInput('entry$lane', entries[lane])
    ];
    final localDownstream = addPairInterface(
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );

    Logic activeMask(Logic uopCount, int maxUops, String signalName) {
      Logic selected = Const(0, width: maxUops);
      for (var count = maxUops; count >= 0; count--) {
        selected = mux(uopCount.eq(count),
            Const((1 << count) - 1, width: maxUops), selected);
      }
      return selected.named(signalName);
    }

    final completionValid = <Logic>[];
    final retirementAllowed = <Logic>[];
    for (var lane = 0; lane < entries.length; lane++) {
      final entry = localEntries[lane];
      final active = activeMask(
          entry.uopCount, entry.maxUops, '${name}_active_uops_$lane');
      completionValid.add(
          (entry.uopCount.neq(0) & (entry.completedMask & active).eq(active))
              .named('${name}_complete_$lane'));
      retirementAllowed.add(((entry.exceptionMask & active).eq(0) &
              (entry.flushMask & active).eq(0))
          .named('${name}_allowed_$lane'));
    }

    selector = ReadyValidMultiRetirementSelector<EntryType>(
      clk: localClk,
      reset: localReset,
      quiesce: localQuiesce,
      headWindow: localHeadWindow,
      completionValid: completionValid.rconcat(),
      completionData: localEntries,
      retirementAllowed: retirementAllowed.rconcat(),
      downstream: localDownstream,
      name: 'compressed_retirement_prefix',
    );
  }
}
