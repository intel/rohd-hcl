// Copyright (C) 2024-2025 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// axi4_compliance_checker.dart
// Compliance checking for AXI4.
//
// 2025 January
// Author: Josh Kimmel <joshua1.kimmel@intel.com>

import 'dart:collection';

import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/models/amba/amba4_bfm/axi4_compliance.dart';
import 'package:rohd_vf/rohd_vf.dart';

/// Checks sampled AXI4 and AXI4-Lite AR/R timing and burst rules.
///
/// Responses must follow an accepted address even when R is stalled. Beats
/// are counted only on transfer and matched in request order within each ID.
/// Based on public Arm IHI 0022H.c, sections A3 and B1. This does not check
/// data correctness or ACE coherency.
class Axi4ReadComplianceChecker extends Axi4ComplianceChecker {
  /// AXI4 Read Request Interface.
  final Axi4BaseArChannelInterface reqIntf;

  /// AXI4 Read Response Interface.
  final Axi4BaseRChannelInterface respIntf;

  final _readsById = <BigInt, Queue<Axi4BurstState>>{};

  /// Creates a new compliance checker for AXI4.
  Axi4ReadComplianceChecker(
    Axi4SystemInterface sIntf,
    this.reqIntf,
    this.respIntf, {
    required Component parent,
    super.reportViolations,
    String name = 'axi4ReadComplianceChecker',
  }) : super(name, parent, sIntf, [reqIntf, respIntf]);

  @override
  void resetTransactions() => _readsById.clear();

  @override
  void sampleTransactions() {
    _sampleResponse();
    final burst = acceptedRequest(reqIntf, respIntf.dataWidth ~/ 8);
    if (burst != null) {
      _readsById
          .putIfAbsent(burst.id, Queue<Axi4BurstState>.new)
          .addLast(burst);
    }
  }

  void _sampleResponse() {
    final accepted = acceptedIfOffered(respIntf);
    if (accepted == null) {
      return;
    }
    final id = sample(respIntf.id)?.toBigInt();
    if (id == null) {
      return;
    }
    final requests = _readsById[id];
    if (requests == null) {
      report('R ID $id has no outstanding AR.');
      return;
    }
    final burst = requests.first;
    final last = respIntf.last;
    checkLast('R', burst, last == null ? null : sample(last));
    if (reqIntf is! Ace4RequestChannel) {
      checkResponse('R', burst, respIntf.resp);
    }
    if (accepted && ++burst.beats == burst.length) {
      requests.removeFirst();
      if (requests.isEmpty) {
        _readsById.remove(id);
      }
    }
  }
}
