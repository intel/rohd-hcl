// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// dependency_transition.dart
// Implementation of dependency transition.
//
// 2026 October 9
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Computes one operand's next state without adding registers.
///
/// Loading selects the producer before wakeup matching. Confirmed wakeups win
/// over invalidation, which wins over speculative wakeups. Within each wakeup
/// class the lowest lane wins. [updateEnabled] qualifies wakeups and
/// invalidation for occupied, surviving slots; it does not inhibit
/// [loadAccepted].
({
  DependencyOperand<T> next,
  Logic multipleMatchingWakeups,
  Logic rebusied,
}) dependencyTransition<T extends Logic>({
  required DependencyOperand<T> stored,
  required DependencyOperand<T> incoming,
  required Logic loadAccepted,
  required Logic updateEnabled,
  required List<ReadyValidInterface<WakeupEvent<T>>> wakeups,
  required ReadyValidInterface<WakeupInvalidation> invalidation,
  required String name,
}) {
  if (wakeups.isEmpty ||
      !rohdPayloadsCompatible([
        stored.data,
        incoming.data,
        ...wakeups.map((wakeup) => wakeup.data.data),
      ], ignoreConstantNames: true)) {
    throw ArgumentError('Dependency and wakeup payloads must be compatible '
        'and at least one wakeup is required.');
  }
  final active = stored.cloneTyped(name: '${name}_active');
  active <= mux(loadAccepted, incoming, stored);
  final receptive = updateEnabled & (~active.ready | active.speculative);
  final matches = [
    for (final wakeup in wakeups)
      wakeup.accepted & wakeup.data.tag.eq(active.tag) & receptive
  ];
  final confirmed = [
    for (var lane = 0; lane < wakeups.length; lane++)
      matches[lane] & ~wakeups[lane].data.speculative
  ];
  final anyWakeup = matches.rconcat().or();
  final anyConfirmed = confirmed.rconcat().or();
  Logic selectedData = wakeups.last.data.data;
  var selectedSpeculative = wakeups.last.data.speculative;
  for (var lane = wakeups.length - 2; lane >= 0; lane--) {
    final selected = mux(anyConfirmed, confirmed[lane], matches[lane]);
    selectedData = mux(selected, wakeups[lane].data.data, selectedData);
    selectedSpeculative =
        mux(selected, wakeups[lane].data.speculative, selectedSpeculative);
  }
  Logic seen = Const(0);
  Logic multiple = Const(0);
  for (final match in matches) {
    multiple = multiple | (seen & match);
    seen = seen | match;
  }
  final rebusied = (updateEnabled &
          invalidation.accepted &
          invalidation.data.tag.eq(active.tag) &
          active.ready &
          active.speculative &
          ~anyConfirmed)
      .named('${name}_rebusied');
  final capture = anyWakeup & ~rebusied;
  final next = stored.cloneTyped(name: '${name}_next');
  next.tag <= active.tag;
  next.data <= mux(capture, selectedData, active.data);
  next.ready <= mux(rebusied, Const(0), active.ready | anyWakeup);
  next.speculative <=
      mux(rebusied, Const(0),
          mux(anyWakeup, selectedSpeculative, active.speculative));
  return (
    next: next,
    multipleMatchingWakeups: multiple.named('${name}_multiple_wakeups'),
    rebusied: rebusied,
  );
}
