// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// indexed_memory_write_bypass.dart
// Pending-write bypass for indexed memory reads.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/memory/associative/associative_matcher.dart' as typed;
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/memory/access/memory_port_arbiter.dart';
import 'package:rohd_hcl/src/memory/associative/associative_match_selector.dart';
import 'package:rohd_hcl/src/memory/associative/associative_memory_contract.dart';

/// Selects a pending write that bypasses an indexed-memory read.
///
/// `pendingWrites` are ordered by physical index. When several valid writes
/// match `readAddress`, [matchSelection] determines which write supplies
/// [data]. Highest-index selection is appropriate when the list is ordered
/// oldest to youngest. On no pending match, `backingData` and `backingValid`
/// pass through unchanged. Pending-write data and `backingData` must share one
/// declared payload schema, which [data] preserves.
/// {@category Memory}
class IndexedMemoryWriteBypass<LogicType extends Logic> extends Module {
  /// Number of pending-write candidates.
  final int pendingWriteCount;

  /// Duplicate-match selection policy.
  final AssociativeMatchSelection matchSelection;

  /// High when [data] is valid.
  Logic get dataValid => output('dataValid');

  /// Bypassed or backing-memory data.
  LogicType get data => output('data') as LogicType;

  /// High when a pending write supplies [data].
  Logic get bypassed => output('bypassed');

  /// Selected pending-write index, or zero when [bypassed] is low.
  Logic get pendingIndex => output('pendingIndex');

  /// One bit per valid pending write matching the read address.
  Logic get matchVector => output('matchVector');

  /// Creates an indexed-memory pending-write bypass selector.
  IndexedMemoryWriteBypass({
    required Logic readAddress,
    required LogicType backingData,
    required Logic backingValid,
    required List<MemoryWriteRequest<LogicType>> pendingWrites,
    required Logic pendingValidMask,
    this.matchSelection = AssociativeMatchSelection.highestIndex,
    super.name = 'indexed_memory_write_bypass',
  })  : pendingWriteCount = pendingWrites.length,
        super(
          definitionName: 'IndexedMemoryWriteBypass_'
              'P${pendingWrites.length}_A${readAddress.width}_'
              'D${backingData.width}_${matchSelection.name}',
        ) {
    if (pendingWrites.isEmpty ||
        pendingValidMask.width != pendingWrites.length) {
      throw ArgumentError(
          'A validity bit is required for every pending write.');
    }
    if (pendingWrites.any((write) => write.addr.width != readAddress.width)) {
      throw ArgumentError('Pending write address widths must match the read.');
    }
    if (!rohdPayloadsCompatible([
      backingData,
      ...pendingWrites.map((write) => write.data),
    ])) {
      throw ArgumentError(
          'Pending write data and backing data must share one payload schema.');
    }

    final localReadAddress =
        addInput('readAddress', readAddress, width: readAddress.width);
    final localBackingData = addTypedInput('backingData', backingData);
    final localBackingValid = addInput('backingValid', backingValid);
    final localPendingValidMask = addInput('pendingValidMask', pendingValidMask,
        width: pendingWrites.length);
    final localPendingWrites = [
      for (var index = 0; index < pendingWrites.length; index++)
        addTypedInput('pendingWrite$index', pendingWrites[index])
    ];

    final matcher = typed.AssociativeMatcher<Logic>(
      query: localReadAddress,
      storedKeys: [
        for (final write in localPendingWrites) write.addr,
      ],
      validMask: localPendingValidMask,
      name: '${name}_matcher',
    );
    // The compatibility selector supplies implicit index values.
    // ignore: deprecated_member_use_from_same_package
    final selector = AssociativeMatchSelector(
      matchVector: matcher.matchVector,
      preference: matchSelection == AssociativeMatchSelection.lowestIndex
          ? lowerAssociativeSelectionValue
          : higherAssociativeSelectionValue,
      selectionName: matchSelection.name,
      name: '${name}_selector',
    );
    Logic selectedData = Const(0, width: backingData.width);
    for (var index = pendingWrites.length - 1; index >= 0; index--) {
      selectedData = mux(
        selector.selectedIndex.eq(index),
        localPendingWrites[index].data.packed,
        selectedData,
      ).named('${name}_selected_data_$index');
    }

    addOutput('dataValid') <= matcher.hit | localBackingValid;
    connectPackedPayload(addTypedPayloadOutput(this, 'data', localBackingData),
        mux(matcher.hit, selectedData, localBackingData.packed));
    addOutput('bypassed') <= matcher.hit;
    addOutput('pendingIndex',
            width: max(1, (pendingWrites.length - 1).bitLength)) <=
        mux(
          matcher.hit,
          selector.selectedIndex,
          Const(0, width: selector.selectedIndex.width),
        );
    addOutput('matchVector', width: pendingWrites.length) <=
        matcher.matchVector;
  }
}
