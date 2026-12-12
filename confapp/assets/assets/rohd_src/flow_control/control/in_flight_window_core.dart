// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// in_flight_window_core.dart
// Protocol-neutral bounded in-flight work accounting.
//
// 2026 October 10
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';

/// Tracks bounded in-flight work with explicit issue and retirement actions.
///
/// An asserted [issue] adds one item when [canAccept] is high.
/// [retireCount] removes up to the occupancy present at the start of the cycle.
/// Excess retirements assert [invalidRetire] and saturate at zero. A valid
/// retirement from a full window makes [canAccept] high for one same-cycle
/// replacement issue. Retirement is evaluated before issue, so a retirement
/// cannot consume an item first issued in the same cycle.
///
/// The core contains no transport interfaces. Protocol wrappers are
/// responsible for translating accepted transfers into [issue] actions.
///
/// {@category Flow Control}
class InFlightWindowCore extends Module {
  /// Maximum number of simultaneously in-flight items.
  final int maximumInFlight;

  /// One-item issue action.
  late final Logic issue;

  /// Counted retirement action.
  late final Logic retireCount;

  /// Current number of issued but unretired items.
  Logic get occupancy => output('occupancy');

  /// High when one issue can be accepted in the current cycle.
  Logic get canAccept => output('canAccept');

  /// High when [occupancy] equals [maximumInFlight].
  Logic get full => output('full');

  /// High when no items are in flight.
  Logic get quiescent => output('quiescent');

  /// High when [retireCount] exceeds the start-of-cycle occupancy.
  Logic get invalidRetire => output('invalidRetire');

  /// Count of retirements applied on the next active clock edge.
  Logic get acceptedRetireCount => output('acceptedRetireCount');

  /// Creates a bounded protocol-neutral in-flight window.
  InFlightWindowCore({
    required Logic clk,
    required Logic reset,
    required Logic issue,
    required Logic retireCount,
    required this.maximumInFlight,
    super.name = 'in_flight_window_core',
  }) : super(
          definitionName: 'InFlightWindowCore_M$maximumInFlight'
              '_R${retireCount.width}',
        ) {
    if (maximumInFlight < 1) {
      throw ArgumentError.value(
        maximumInFlight,
        'maximumInFlight',
        'Must be positive.',
      );
    }
    if (issue.width != 1) {
      throw ArgumentError.value(issue.width, 'issue.width', 'Must be one.');
    }
    if (retireCount.width < 1) {
      throw ArgumentError.value(
        retireCount.width,
        'retireCount.width',
        'Must not be empty.',
      );
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.issue = addInput('issue', issue);
    this.retireCount = addInput(
      'retireCount',
      retireCount,
      width: retireCount.width,
    );

    final countWidth = max(1, maximumInFlight.bitLength);
    final arithmeticWidth = max(countWidth, retireCount.width) + 1;
    final occupancyRegister = Logic(
      name: '${name}_occupancy_register',
      width: countWidth,
    );
    final current = occupancyRegister
        .zeroExtend(arithmeticWidth)
        .named('${name}_current_occupancy');
    final requestedRetirements = this
        .retireCount
        .zeroExtend(arithmeticWidth)
        .named('${name}_requested_retirements');
    final retirementsExceedCurrent = current
        .lt(requestedRetirements)
        .named('${name}_retirements_exceed_current');
    final acceptedRetirements = mux(
      retirementsExceedCurrent,
      current,
      requestedRetirements,
    ).named('${name}_accepted_retirements');
    final windowFull =
        occupancyRegister.eq(maximumInFlight).named('${name}_full');
    final capacityAvailable = (~windowFull | acceptedRetirements.neq(0)).named(
      '${name}_can_accept',
    );
    final acceptedIssue = (this.issue & capacityAvailable).named(
      '${name}_accepted_issue',
    );
    final afterRetirements = (current - acceptedRetirements).named(
      '${name}_after_retirements',
    );
    final nextOccupancy =
        (afterRetirements + acceptedIssue.zeroExtend(arithmeticWidth)).named(
      '${name}_next_occupancy',
    );

    addOutput('occupancy', width: countWidth) <= occupancyRegister;
    addOutput('canAccept') <= capacityAvailable;
    addOutput('full') <= windowFull;
    addOutput('quiescent') <= occupancyRegister.eq(0);
    addOutput('invalidRetire') <= retirementsExceedCurrent;
    addOutput('acceptedRetireCount', width: countWidth) <=
        acceptedRetirements.getRange(0, countWidth);

    Sequential(
      localClk,
      reset: localReset,
      resetValues: {occupancyRegister: 0},
      [occupancyRegister < nextOccupancy.getRange(0, countWidth)],
    );
  }
}
