// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_multi_scoreboard.dart
// Multi-lane direct-index busy and ready tracking.
//
// 2026 August 31
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/multi_scoreboard_core.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/memory/allocation/tag_release.dart';
import 'package:rohd_hcl/src/memory/state/state_transactions.dart';
import 'package:rohd_hcl/src/memory/storage/register_file.dart';

/// Ready/valid shell for [MultiScoreboard].
///
/// Every boundary is always ready. Accepted [markReady] lanes clear resources
/// first in lane order. Accepted [markBusy] lanes then reserve resources in
/// lane order, so completion and replacement allocation of one tag on the
/// same edge leaves that tag busy. Later same-kind lanes observe earlier
/// lanes for duplicate diagnostics. Combinational queries and
/// [busyResourcesAfterUpdates] include all accepted same-cycle updates.
/// {@category Flow Control}
class ReadyValidMultiScoreboard extends Module
    implements StateTransactionCapabilityProvider {
  /// Number of independently tracked resources.
  final int capacity;

  /// Width required to identify every resource.
  final int tagWidth;

  /// Number of ordered busy-update lanes.
  final int busyLaneCount;

  /// Number of ordered ready-update lanes.
  final int readyLaneCount;

  @override
  StateTransactionCapabilities get stateTransactionCapabilities =>
      restore == null
          ? StateTransactionCapabilities.unsupported
          : StateTransactionCapabilities.quiescedHardwareRestore;

  /// Ordered streams marking resources busy.
  late final List<ReadyValidInterface<Logic>> markBusy;

  /// Ordered streams marking resources ready.
  late final List<ReadyValidInterface<TagRelease>> markReady;

  /// Optional atomic replacement for the registered busy bitmap.
  late final ReadyValidInterface<Logic>? restore;

  /// One registered busy bit per resource.
  Logic get busyResources => output('busyResources');

  /// Busy state after all accepted same-cycle updates.
  Logic get busyResourcesAfterUpdates => output('busyResourcesAfterUpdates');

  /// One same-cycle-visible busy result per query.
  Logic get queryBusy => output('queryBusy');

  /// One bit per accepted out-of-range busy update.
  Logic get invalidBusy => output('invalidBusy');

  /// One bit per accepted busy update that finds the resource busy.
  Logic get duplicateBusy => output('duplicateBusy');

  /// One bit per accepted out-of-range ready update.
  Logic get invalidReady => output('invalidReady');

  /// One bit per accepted ready update that finds the resource ready.
  Logic get duplicateReady => output('duplicateReady');

  /// One bit per out-of-range query tag.
  Logic get invalidQueries => output('invalidQueries');

  /// Creates a multi-lane direct-indexed scoreboard.
  ///
  /// [storageImplementation] selects the busy bitmap backing; the default is
  /// synthesizable flop state.
  ReadyValidMultiScoreboard(
      {required Logic clk,
      required Logic reset,
      required List<ReadyValidInterface<Logic>> markBusy,
      required List<ReadyValidInterface<TagRelease>> markReady,
      required List<Logic> queryTags,
      required this.capacity,
      ReadyValidInterface<Logic>? restore,
      RegisterFileFunctor? storageImplementation,
      super.name = 'ready_valid_multi_scoreboard'})
      : tagWidth = markBusy.isEmpty ? 0 : markBusy.first.data.width,
        busyLaneCount = markBusy.length,
        readyLaneCount = markReady.length,
        super(
            definitionName: 'ReadyValidMultiScoreboard_C${capacity}_'
                'B${markBusy.length}_R${markReady.length}_'
                'Q${queryTags.length}_'
                'T${markBusy.isEmpty ? 0 : markBusy.first.data.width}'
                '${restore == null ? '' : '_Restore'}'
                '${storageImplementation == null ? '' : '_'}'
                '${storageImplementation?.identity ?? ''}') {
    for (final update in markBusy) {
      update.requireProviderComposableWith(ReadyValidContract.readyAndValid,
          consumerName: name);
    }
    for (final update in markReady) {
      update.requireProviderComposableWith(ReadyValidContract.readyAndValid,
          consumerName: name);
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localQueries = [
      for (var index = 0; index < queryTags.length; index++)
        addInput('queryTag$index', queryTags[index],
            width: queryTags[index].width)
    ];
    this.markBusy = [
      for (var lane = 0; lane < busyLaneCount; lane++)
        addPairInterface(markBusy[lane], PairRole.consumer,
            uniquify: (original) => 'mark_busy_${lane}_$original')
    ];
    this.markReady = [
      for (var lane = 0; lane < readyLaneCount; lane++)
        addPairInterface(markReady[lane], PairRole.consumer,
            uniquify: (original) => 'mark_ready_${lane}_$original')
    ];
    this.restore = restore == null
        ? null
        : addPairInterface(restore, PairRole.consumer,
            uniquify: (original) => 'restore_$original');

    final busyActions = [
      for (var lane = 0; lane < busyLaneCount; lane++)
        Logic(name: '${name}_mark_busy_$lane')
    ];
    final busyTags = [
      for (final update in this.markBusy) cloneInterfacePayload(update.data)
    ];
    final readyActions = [
      for (var lane = 0; lane < readyLaneCount; lane++)
        Logic(name: '${name}_mark_ready_$lane')
    ];
    final readyData = [
      for (final update in this.markReady) cloneTypedPayload(update.data)
    ];
    final localRestore = this.restore;
    final restoreAction =
        localRestore == null ? null : Logic(name: '${name}_restore');
    final restoreData =
        localRestore == null ? null : cloneInterfacePayload(localRestore.data);
    final core = MultiScoreboard(
      clk: localClk,
      reset: localReset,
      markBusy: busyActions,
      busyTags: busyTags,
      markReady: readyActions,
      readyTags: [for (final release in readyData) release.tag],
      queryTags: localQueries,
      capacity: capacity,
      restore: restoreAction,
      restoreBusyResources: restoreData,
      storageImplementation: storageImplementation,
      name: '${name}_core',
    );
    // The core takes every update, so each boundary is always ready.
    for (var lane = 0; lane < busyLaneCount; lane++) {
      ReadyValidIngressAttachmentPolicy<Logic>(
        supportsSameCycleReplacement: true,
        coreGatesAccept: true,
      ).attach(
        upstream: this.markBusy[lane],
        canAccept: Const(1),
        accept: busyActions[lane],
        payload: busyTags[lane],
      );
    }
    for (var lane = 0; lane < readyLaneCount; lane++) {
      ReadyValidIngressAttachmentPolicy<TagRelease>(
        supportsSameCycleReplacement: true,
        coreGatesAccept: true,
      ).attach(
        upstream: this.markReady[lane],
        canAccept: Const(1),
        accept: readyActions[lane],
        payload: readyData[lane],
      );
    }
    if (localRestore != null) {
      ReadyValidIngressAttachmentPolicy<Logic>(
        supportsSameCycleReplacement: false,
        coreGatesAccept: true,
      ).attach(
        upstream: localRestore,
        canAccept: Const(1),
        accept: restoreAction!,
        payload: restoreData!,
      );
    }

    addOutput('busyResources', width: capacity) <= core.busyResources;
    addOutput('busyResourcesAfterUpdates', width: capacity) <=
        core.busyResourcesAfterUpdates;
    addOutput('queryBusy', width: queryTags.length) <= core.queryBusy;
    addOutput('invalidBusy', width: busyLaneCount) <= core.invalidBusy;
    addOutput('duplicateBusy', width: busyLaneCount) <= core.duplicateBusy;
    addOutput('invalidReady', width: readyLaneCount) <= core.invalidReady;
    addOutput('duplicateReady', width: readyLaneCount) <= core.duplicateReady;
    addOutput('invalidQueries', width: queryTags.length) <= core.invalidQueries;
  }
}
