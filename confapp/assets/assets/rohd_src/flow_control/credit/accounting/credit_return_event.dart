// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_return_event.dart
// Typed counted and pool-attributed credit-return events.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

/// A counted, pool-attributed credit return carried by ready/valid.
///
/// A transfer returns [count] credits to [pool]. A zero count is legal but has
/// no accounting effect. The ready/valid handshake determines whether the
/// event is accepted. [count] measures restored receiver-capacity tokens; it
/// is independent of a data beat's lane count, such as
/// `CompactedLanes.validCount` or `CountedFrame.validElements`.
/// {@category Flow Control}
class CreditReturnEvent extends LogicStructure {
  /// Number of credits returned by this event.
  Logic get count => elements[0];

  /// Pool receiving the returned credits.
  Logic get pool => elements[1];

  /// Width of [count].
  final int countWidth;

  /// Number of pools addressable by [pool].
  final int poolCount;

  /// Creates a counted credit-return payload.
  CreditReturnEvent(
      {required this.countWidth,
      this.poolCount = 1,
      String name = 'credit_return_event'})
      : super([
          Logic(name: 'count', width: countWidth),
          Logic(
              name: 'pool',
              width: (poolCount - 1).bitLength < 1
                  ? 1
                  : (poolCount - 1).bitLength),
        ], name: name) {
    if (countWidth < 1) {
      throw ArgumentError.value(
          countWidth, 'countWidth', 'Must be at least one.');
    }
    if (poolCount < 1) {
      throw ArgumentError.value(poolCount, 'poolCount', 'Must be positive.');
    }
  }

  CreditReturnEvent._clone(
      LogicStructure original, this.countWidth, this.poolCount, {String? name})
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  CreditReturnEvent clone({String? name}) =>
      CreditReturnEvent._clone(this, countWidth, poolCount, name: name);
}
