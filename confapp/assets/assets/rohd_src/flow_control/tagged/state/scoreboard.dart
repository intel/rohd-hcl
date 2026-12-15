// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// scoreboard.dart
// Direct-index busy and ready tracking for variable-latency work.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Tracks busy state for a bounded direct-indexed resource set.
///
/// Accepted [markBusy] events reserve a resource. Accepted [markReady] events
/// clear it. A same-tag busy and ready event creates a new busy owner, allowing
/// completion and replacement allocation on one edge. Combinational queries
/// include both accepted same-cycle events.
///
/// This is the single-update-lane facade of [ReadyValidMultiScoreboard].
/// {@category Flow Control}
class Scoreboard extends Module {
  /// Number of independently tracked resources.
  final int capacity;

  /// Width required to identify every resource.
  final int tagWidth;

  /// Stream marking resources busy.
  late final ReadyValidInterface<Logic> markBusy;

  /// Stream marking resources ready.
  late final ReadyValidInterface<TagRelease> markReady;

  /// One registered busy bit per resource.
  Logic get busyResources => output('busyResources');

  /// One same-cycle-visible busy result per query.
  Logic get queryBusy => output('queryBusy');

  /// High for an out-of-range accepted busy tag.
  Logic get invalidBusy => output('invalidBusy');

  /// High when an accepted busy tag is already busy without replacement.
  Logic get duplicateBusy => output('duplicateBusy');

  /// High for an out-of-range accepted ready tag.
  Logic get invalidReady => output('invalidReady');

  /// High when an accepted ready tag is already ready.
  Logic get duplicateReady => output('duplicateReady');

  /// Creates a direct-indexed scoreboard.
  Scoreboard({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<Logic> markBusy,
    required ReadyValidInterface<TagRelease> markReady,
    required List<Logic> queryTags,
    required this.capacity,
    super.name = 'scoreboard',
  })  : tagWidth = markBusy.data.width,
        super(
          definitionName: 'Scoreboard_C${capacity}_Q${queryTags.length}_'
              'T${markBusy.data.width}',
        ) {
    if (capacity < 1 || queryTags.isEmpty) {
      throw ArgumentError(
          'Capacity and the number of query ports must be positive.');
    }
    final minimumTagWidth = max(1, capacity.log2Ceil);
    if (tagWidth < minimumTagWidth ||
        markReady.data.tag.width != tagWidth ||
        queryTags.any((query) => query.width != tagWidth)) {
      throw ArgumentError(
          'Busy, ready, and query tags must match and represent capacity.');
    }
    markBusy.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    markReady.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localQueries = [
      for (var index = 0; index < queryTags.length; index++)
        addInput('queryTag$index', queryTags[index], width: tagWidth)
    ];
    this.markBusy = addPairInterface(markBusy, PairRole.consumer,
        uniquify: (original) => 'mark_busy_$original');
    this.markReady = addPairInterface(markReady, PairRole.consumer,
        uniquify: (original) => 'mark_ready_$original');
    addOutput('busyResources', width: capacity);
    addOutput('queryBusy', width: queryTags.length);
    addOutput('invalidBusy');
    addOutput('duplicateBusy');
    addOutput('invalidReady');
    addOutput('duplicateReady');
    final scoreboard = ReadyValidMultiScoreboard(
      clk: localClk,
      reset: localReset,
      markBusy: [this.markBusy],
      markReady: [this.markReady],
      queryTags: localQueries,
      capacity: capacity,
      name: '${name}_state',
    );
    busyResources <= scoreboard.busyResources;
    queryBusy <= scoreboard.queryBusy;
    invalidBusy <= scoreboard.invalidBusy;
    duplicateBusy <= scoreboard.duplicateBusy;
    invalidReady <= scoreboard.invalidReady;
    duplicateReady <= scoreboard.duplicateReady;
  }
}
