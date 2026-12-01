// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// lifo.dart
// Register-backed LIFO storage and ready/valid wrapper.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A register-backed last-in, first-out storage stack.
///
/// `topData` continuously peeks at the most recently pushed entry. A
/// simultaneous accepted push and pop replaces that top entry and preserves
/// `occupancy`. `replaceTopEnable` updates the current top in place and must
/// not be asserted with push or pop. Invalid or conflicting requests assert
/// `operationError` for the requesting cycle and are discarded.
/// {@category Flow Control}
class Lifo<LogicType extends Logic> extends Module {
  /// Maximum number of retained entries.
  final int depth;

  /// High when no entry is retained.
  Logic get empty => output('empty');

  /// High when every entry is retained.
  Logic get full => output('full');

  /// Number of retained entries.
  Logic get occupancy => output('occupancy');

  /// High when the corresponding push request is accepted.
  Logic get pushAccepted => output('pushAccepted');

  /// High when the corresponding pop request is accepted.
  Logic get popAccepted => output('popAccepted');

  /// High when the corresponding replace-top request is accepted.
  Logic get replaceTopAccepted => output('replaceTopAccepted');

  /// High for an invalid empty/full request or conflicting replacement.
  Logic get operationError => output('operationError');

  /// Continuously visible top entry. It is meaningful while [empty] is low.
  late final LogicType topData;

  /// Creates a register-backed LIFO.
  Lifo(Logic clk, Logic reset,
      {required Logic pushEnable,
      required LogicType pushData,
      required Logic popEnable,
      required Logic replaceTopEnable,
      required LogicType replaceTopData,
      required this.depth,
      super.name = 'lifo'})
      : super(
            definitionName: 'Lifo_D${depth}_'
                '${payloadShapesIdentity([pushData, replaceTopData])}') {
    if (depth < 1) {
      throw ArgumentError.value(depth, 'depth', 'Must be at least one.');
    }
    if (!rohdPayloadsCompatible([pushData, replaceTopData],
        ignoreConstantNames: true)) {
      throw ArgumentError('Push and replacement payloads must be compatible.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localPushEnable = addInput('pushEnable', pushEnable);
    final localPushData = addTypedInput('pushData', pushData);
    final localPopEnable = addInput('popEnable', popEnable);
    final localReplaceTopEnable =
        addInput('replaceTopEnable', replaceTopEnable);
    final localReplaceTopData = addTypedInput('replaceTopData', replaceTopData);
    final occupancyWidth = max(1, (depth + 1).log2Ceil);
    addOutput('empty');
    addOutput('full');
    addOutput('occupancy', width: occupancyWidth);
    addOutput('pushAccepted');
    addOutput('popAccepted');
    addOutput('replaceTopAccepted');
    addOutput('operationError');
    topData = addTypedPayloadOutput(this, 'topData', pushData);

    final entries = List<LogicType>.generate(
        depth, (index) => pushData.cloneTyped(name: '${name}_entry_$index'));
    final replaceConflict =
        (localReplaceTopEnable & (localPushEnable | localPopEnable))
            .named('${name}_replace_conflict');
    pushAccepted <=
        localPushEnable & ~localReplaceTopEnable & (~full | localPopEnable);
    popAccepted <= localPopEnable & ~localReplaceTopEnable & ~empty;
    replaceTopAccepted <=
        localReplaceTopEnable & ~localPushEnable & ~localPopEnable & ~empty;
    operationError <=
        replaceConflict |
            (localPushEnable &
                ~localReplaceTopEnable &
                full &
                ~localPopEnable) |
            (localPopEnable & ~localReplaceTopEnable & empty) |
            (localReplaceTopEnable &
                ~localPushEnable &
                ~localPopEnable &
                empty);
    empty <= occupancy.eq(0);
    full <= occupancy.eq(depth);

    Logic selectedTop = Const(0, width: pushData.width);
    for (var index = 0; index < depth; index++) {
      selectedTop = mux(occupancy.eq(index + 1), entries[index], selectedTop);
    }
    topData <= selectedTop;

    Sequential(localClk, reset: localReset, resetValues: {
      occupancy: 0,
      for (final entry in entries) entry: 0,
    }, [
      If(pushAccepted & ~popAccepted, then: [occupancy < occupancy + 1]),
      If(popAccepted & ~pushAccepted, then: [occupancy < occupancy - 1]),
      for (var index = 0; index < depth; index++) ...[
        If(pushAccepted & popAccepted & occupancy.eq(index + 1),
            then: [entries[index] < localPushData]),
        If(pushAccepted & ~popAccepted & occupancy.eq(index),
            then: [entries[index] < localPushData]),
        If(replaceTopAccepted & occupancy.eq(index + 1),
            then: [entries[index] < localReplaceTopData]),
      ],
    ]);
  }
}

/// A ready/valid interface around a register-backed [Lifo].
///
/// Upstream transfers push entries and downstream transfers pop entries. The
/// downstream offer is irrevocable. Use [Lifo] directly when an explicit
/// replace-top operation is required: changing an offered top entry would
/// violate this wrapper's irrevocable output contract while downstream stalls.
/// {@category Flow Control}
