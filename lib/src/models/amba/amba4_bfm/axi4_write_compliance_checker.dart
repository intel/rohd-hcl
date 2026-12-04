// Copyright (C) 2024-2025 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// axi4_compliance_checker.dart
// Compliance checking for AXI4.
//
// 2025 January
// Author: Josh Kimmel <joshua1.kimmel@intel.com>

import 'dart:collection';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/models/amba/amba4_bfm/axi4_compliance.dart';
import 'package:rohd_vf/rohd_vf.dart';

typedef _WriteBeat = ({LogicValue? last, BigInt? strobes, int cycle});

/// Checks sampled AXI4 and AXI4-Lite AW/W/B timing and burst rules.
///
/// Matches accepted AW and W traffic in order, even when W arrives first,
/// and requires both before a B offer. Based on public Arm IHI 0022H.c,
/// sections A3 and B1. This does not check data correctness or ACE coherency.
class Axi4WriteComplianceChecker extends Axi4ComplianceChecker {
  /// AXI4 AW Channel.
  final Axi4BaseAwChannelInterface reqIntf;

  /// AXI4 W Channel.
  final Axi4BaseWChannelInterface dataIntf;

  /// AXI4 B Channel.
  final Axi4BaseBChannelInterface respIntf;

  final _writesById = <BigInt, Queue<Axi4BurstState>>{};
  final _addresses = Queue<Axi4BurstState>();
  final _data = Queue<_WriteBeat>();

  /// Creates a new compliance checker for AXI4.
  Axi4WriteComplianceChecker(
    Axi4SystemInterface sIntf,
    this.reqIntf,
    this.dataIntf,
    this.respIntf, {
    required Component parent,
    super.reportViolations,
    String name = 'axi4WriteComplianceChecker',
  }) : super(name, parent, sIntf, [reqIntf, dataIntf, respIntf]);

  @override
  void resetTransactions() {
    _writesById.clear();
    _addresses.clear();
    _data.clear();
  }

  @override
  void sampleTransactions() {
    final ordinary = reqIntf is! Ace4RequestChannel;
    if (ordinary) {
      _sampleResponse();
    }
    final burst = acceptedRequest(reqIntf, dataIntf.dataWidth ~/ 8);
    if (burst != null) {
      if (ordinary) {
        _writesById
            .putIfAbsent(burst.id, Queue<Axi4BurstState>.new)
            .addLast(burst);
      }
      _addresses.addLast(burst);
      _matchWriteData();
    }

    final accepted = acceptedIfOffered(dataIntf);
    if (accepted == null) {
      return;
    }
    final last = dataIntf.last;
    final beat = (
      last: last == null ? null : sample(last),
      strobes: ordinary ? sample(dataIntf.strb)?.toBigInt() : null,
      cycle: cycle,
    );
    if (accepted) {
      _data.addLast(beat);
      _matchWriteData();
    } else if (_addresses.isNotEmpty) {
      _checkBeat(_addresses.first, beat);
    }
  }

  void _matchWriteData() {
    while (_addresses.isNotEmpty && _data.isNotEmpty) {
      final request = _addresses.first;
      final beat = _data.removeFirst();
      _checkBeat(request, beat);
      if (++request.beats == request.length) {
        _addresses.removeFirst();
        request.writeDataAccepted =
            dataIntf.last == null || beat.last == LogicValue.one;
      }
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
    final requests = _writesById[id];
    if (requests == null) {
      report('B ID $id has no outstanding AW.');
      return;
    }
    final burst = requests.first;
    checkResponse('B', burst, respIntf.resp);
    if (!burst.writeDataAccepted) {
      report('B ID $id arrived before its final write data was accepted.');
    } else if (accepted) {
      requests.removeFirst();
      if (requests.isEmpty) {
        _writesById.remove(id);
      }
    }
  }

  void _checkBeat(Axi4BurstState burst, _WriteBeat beat) {
    checkLast('W', burst, beat.last, atCycle: beat.cycle);
    if (reqIntf is Axi4LiteAwChannelInterface) {
      return;
    }
    final allowed = burst.geometry?.laneMask(burst.beats, dataIntf.strbWidth);
    final strobes = beat.strobes;
    if (allowed != null &&
        strobes != null &&
        (strobes & ~allowed) != BigInt.zero) {
      report(
        'W ID ${burst.id} beat ${burst.beats + 1} has '
        'WSTRB 0x${strobes.toRadixString(16)} outside allowed byte lanes '
        '0x${allowed.toRadixString(16)}.',
        atCycle: beat.cycle,
      );
    }
  }
}
