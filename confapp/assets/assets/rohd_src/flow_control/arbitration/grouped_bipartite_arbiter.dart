// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// grouped_bipartite_arbiter.dart
// Legal matching with mutually exclusive requester groups.
//
// 2026 September 8
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Matches requester lanes to outputs with one grant per requester group.
///
/// [requests] and [committed] are requester-major matrices. Output nomination
/// first selects at most one requester lane per output. Group acceptance then
/// selects at most one nominated requester/output crosspoint from each group.
/// The resulting [grant] therefore contains at most one grant per group and per
/// output.
///
/// This is useful when several logical requesters share one physical transport
/// lane, such as virtual channels belonging to one router input. Group members
/// must be contiguous; [groupSizes] declares their ordered sizes.
/// {@category Flow Control}
class GroupedBipartiteArbiter extends Module {
  /// Number of logical requester rows.
  final int requesterCount;

  /// Number of resource columns.
  final int outputCount;

  /// Number of mutually exclusive requester groups.
  int get groupCount => groupSizes.length;

  /// Number of contiguous requester rows in each group.
  final List<int> groupSizes;

  /// Policy used by nomination and group-acceptance arbiters.
  final BipartiteArbiterPolicy policy;

  /// Requester-major request matrix.
  Logic get requests => input('requests');

  /// Requester-major accepted-transfer matrix.
  Logic get committed => input('committed');

  /// Requester-major legal grant matrix.
  Logic get grant => output('grant');

  /// Committed bits outside the current grant.
  Logic get invalidCommit => output('invalidCommit');

  /// Requested crosspoints not selected by this single pass.
  Logic get ungrantedRequests => output('ungrantedRequests');

  /// One bit per requester group receiving a grant.
  Logic get matchedGroups => output('matchedGroups');

  /// One bit per output receiving a grant.
  Logic get matchedOutputs => output('matchedOutputs');

  /// Requesting groups that receive no grant.
  Logic get unmatchedGroups => output('unmatchedGroups');

  /// Requested outputs that receive no grant.
  Logic get unmatchedOutputs => output('unmatchedOutputs');

  /// Creates a grouped single-pass bipartite arbiter.
  GroupedBipartiteArbiter({
    required Logic clk,
    required Logic reset,
    required Logic requests,
    required Logic committed,
    required List<int> groupSizes,
    required this.outputCount,
    this.policy = BipartiteArbiterPolicy.fixedPriority,
    super.name = 'grouped_bipartite_arbiter',
  })  : groupSizes = List.unmodifiable(groupSizes),
        requesterCount =
            groupSizes.fold(0, (total, groupSize) => total + groupSize),
        super(
          definitionName: 'GroupedBipartiteArbiter_'
              'G${groupSizes.join('x')}_O${outputCount}_${policy.name}',
        ) {
    if (this.groupSizes.isEmpty ||
        this.groupSizes.any((size) => size < 1) ||
        outputCount < 1) {
      throw ArgumentError(
          'groupSizes and outputCount must contain positive values.');
    }
    final matrixWidth = requesterCount * outputCount;
    if (requests.width != matrixWidth || committed.width != matrixWidth) {
      throw ArgumentError(
          'Request and commit matrices must both be $matrixWidth bits.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localRequests = addInput('requests', requests, width: matrixWidth);
    final localCommitted = addInput('committed', committed, width: matrixWidth);
    addOutput('grant', width: matrixWidth);
    addOutput('invalidCommit', width: matrixWidth);
    addOutput('ungrantedRequests', width: matrixWidth);
    addOutput('matchedGroups', width: groupCount);
    addOutput('matchedOutputs', width: outputCount);
    addOutput('unmatchedGroups', width: groupCount);
    addOutput('unmatchedOutputs', width: outputCount);

    final nominated = [
      for (var crosspoint = 0; crosspoint < matrixWidth; crosspoint++)
        Logic(name: '${name}_nominated_$crosspoint'),
    ];
    for (var output = 0; output < outputCount; output++) {
      final outputRequests = [
        for (var requester = 0; requester < requesterCount; requester++)
          localRequests[requester * outputCount + output],
      ];
      final outputCommit = [
        for (var requester = 0; requester < requesterCount; requester++)
          localCommitted[requester * outputCount + output],
      ].rconcat().or();
      final arbiter = _buildArbiter(
        requests: outputRequests,
        advance: outputCommit,
        clk: localClk,
        reset: localReset,
        name: '${name}_output_$output',
      );
      for (var requester = 0; requester < requesterCount; requester++) {
        nominated[requester * outputCount + output] <=
            arbiter.grants[requester];
      }
    }

    final granted = [
      for (var crosspoint = 0; crosspoint < matrixWidth; crosspoint++)
        Logic(name: '${name}_granted_$crosspoint'),
    ];
    final groupHasRequest = <Logic>[];
    final groupHasGrant = <Logic>[];
    var firstRequester = 0;
    for (var group = 0; group < groupCount; group++) {
      final groupSize = this.groupSizes[group];
      final nominations = <Logic>[];
      final groupRequests = <Logic>[];
      final groupCommits = <Logic>[];
      for (var localRequester = 0;
          localRequester < groupSize;
          localRequester++) {
        final requester = firstRequester + localRequester;
        for (var output = 0; output < outputCount; output++) {
          final crosspoint = requester * outputCount + output;
          nominations.add(nominated[crosspoint]);
          groupRequests.add(localRequests[crosspoint]);
          groupCommits.add(localCommitted[crosspoint]);
        }
      }
      final arbiter = _buildArbiter(
        requests: nominations,
        advance: groupCommits.rconcat().or(),
        clk: localClk,
        reset: localReset,
        name: '${name}_group_$group',
      );
      for (var localCrosspoint = 0;
          localCrosspoint < nominations.length;
          localCrosspoint++) {
        final requester = firstRequester + localCrosspoint ~/ outputCount;
        final output = localCrosspoint % outputCount;
        granted[requester * outputCount + output] <=
            arbiter.grants[localCrosspoint];
      }
      groupHasRequest.add(groupRequests.rconcat().or());
      groupHasGrant.add(arbiter.grants.rconcat().or());
      firstRequester += groupSize;
    }

    grant <= granted.reversed.toList(growable: false).concat();
    invalidCommit <= localCommitted & ~grant;
    ungrantedRequests <= localRequests & ~grant;
    matchedGroups <= groupHasGrant.rconcat();
    unmatchedGroups <=
        [
          for (var group = 0; group < groupCount; group++)
            groupHasRequest[group] & ~groupHasGrant[group],
        ].rconcat();

    final outputHasRequest = <Logic>[];
    final outputHasGrant = <Logic>[];
    for (var output = 0; output < outputCount; output++) {
      outputHasRequest.add([
        for (var requester = 0; requester < requesterCount; requester++)
          localRequests[requester * outputCount + output],
      ].rconcat().or());
      outputHasGrant.add([
        for (var requester = 0; requester < requesterCount; requester++)
          grant[requester * outputCount + output],
      ].rconcat().or());
    }
    matchedOutputs <= outputHasGrant.rconcat();
    unmatchedOutputs <=
        [
          for (var output = 0; output < outputCount; output++)
            outputHasRequest[output] & ~outputHasGrant[output],
        ].rconcat();
  }

  Arbiter _buildArbiter({
    required List<Logic> requests,
    required Logic advance,
    required Logic clk,
    required Logic reset,
    required String name,
  }) =>
      switch (policy) {
        BipartiteArbiterPolicy.fixedPriority =>
          PriorityArbiter(requests, name: name),
        BipartiteArbiterPolicy.roundRobin => PolicyArbiter(
            requests,
            clk: clk,
            reset: reset,
            policy: roundRobinArbitrationPolicy,
            advanceMode: ArbitrationAdvanceMode.onAccepted,
            accepted: advance,
            name: name,
          ),
      };
}
