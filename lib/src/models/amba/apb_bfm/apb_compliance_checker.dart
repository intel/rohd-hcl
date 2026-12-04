// Copyright (C) 2023-2024 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// apb_completer.dart
// An agent for completing APB requests.
//
// 2023 June 14
// Author: Max Korbel <max.korbel@intel.com>

import 'dart:async';
import 'dart:collection';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_vf/rohd_vf.dart';

/// A checker for some of the rules defined in the APB interface specification.
///
/// This does not necessarily cover all rules defined in the spec.
class ApbComplianceChecker extends Component {
  /// The interface being checked.
  final ApbInterface intf;

  /// Whether to log violations at `SEVERE`.
  final bool reportViolations;

  final _violations = <String>[];

  /// Diagnostics in observation order, retained across reset.
  List<String> get violations => UnmodifiableListView(_violations);

  final ApbParityChecker? _parityChecker;

  /// Creates a new compliance checker for [intf].
  ApbComplianceChecker(
    this.intf, {
    required Component parent,
    this.reportViolations = true,
    String name = 'apbComplianceChecker',
  })  : _parityChecker = intf.includeParity ? ApbParityChecker(intf) : null,
        super(name, parent);

  void _record(String message) {
    _violations.add(message);
    if (reportViolations) {
      logger.severe(message);
    }
  }

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));

    // wait for reset to complete
    await intf.resetN.nextPosedge;

    var accessLastCycle = false;

    LogicValue? lastWrite;
    LogicValue? lastAddr;
    List<LogicValue>? lastSel;
    LogicValue? lastWriteData;
    LogicValue? lastStrb;
    LogicValue? lastProt;
    LogicValue? lastNse;
    LogicValue? lastAuser;
    LogicValue? lastWuser;

    final ready = intf.readyPort;
    intf.clk.posedge.listen((event) {
      if (intf.resetN.previousValue != LogicValue.one) {
        accessLastCycle = false;
        lastWrite = null;
        lastAddr = null;
        lastSel = null;
        lastWriteData = null;
        lastStrb = null;
        lastProt = null;
        lastNse = null;
        lastAuser = null;
        lastWuser = null;
        return;
      }
      final parityChecker = _parityChecker;
      if (parityChecker != null) {
        for (final entry in parityChecker.errors.entries) {
          if (entry.value.previousValue != LogicValue.zero) {
            _record('apb.parity.${entry.key}: parity mismatch or unknown '
                'protected payload/check bits.');
          }
        }
      }
      final currSels = intf.sel.map((e) => e.previousValue!).toList();
      final selected = currSels.contains(LogicValue.one);
      final access = selected && intf.enable.previousValue == LogicValue.one;
      final sampledReady = ready == null ? LogicValue.one : ready.previousValue;
      final transferred = access && sampledReady == LogicValue.one;
      final strobe = intf.strbPort?.previousValue;
      final prot = intf.protPort?.previousValue;
      final nse = intf.nsePort?.previousValue;

      if (selected) {
        // valid checks
        if (!intf.write.previousValue!.isValid) {
          _record('Write must be valid during select.');
        }
        if (!intf.addr.previousValue!.isValid) {
          _record('Addr must be valid during select.');
        }
        if (!intf.wData.previousValue!.isValid) {
          _record('WData must be valid during select.');
        }
        if (strobe?.isValid == false) {
          _record('Strobe must be valid during select.');
        }
        if (!intf.enable.previousValue!.isValid) {
          _record('Enable must be valid during select.');
        }

        // stability checks
        if (access) {
          if (sampledReady?.isValid != true) {
            _record('Ready must be valid during access.');
          }
          if (lastWrite != null && lastWrite != intf.write.previousValue!) {
            _record('Write must be stable until ready.');
          }
          if (lastAddr != null && lastAddr != intf.addr.previousValue!) {
            _record('Addr must be stable until ready.');
          }
          if (lastSel != null) {
            for (var i = 0; i < intf.numSelects; i++) {
              if (intf.sel[i].previousValue! != lastSel![i]) {
                _record('Sel must be stable until ready.');
              }
            }
          }
          if (lastWriteData != null &&
              lastWriteData != intf.wData.previousValue!) {
            _record('Write data must be stable until ready.');
          }
          if (lastStrb != null && lastStrb != strobe) {
            _record('Strobe must be stable until ready.');
          }
          if (lastProt != null && lastProt != prot) {
            _record('Prot must be stable until ready.');
          }
          if (lastNse != null && lastNse != nse) {
            _record('Nse must be stable until ready.');
          }
          if (lastAuser != null && lastAuser != intf.aUser?.previousValue!) {
            _record('AUser must be stable until ready.');
          }
          if (lastWuser != null && lastWuser != intf.wUser?.previousValue!) {
            _record('WUser must be stable until ready.');
          }

          // collect "last" items for next check
          lastWrite = intf.write.previousValue;
          lastAddr = intf.addr.previousValue;
          lastSel = currSels;
          lastWriteData = intf.wData.previousValue;
          lastStrb = strobe;
          lastProt = prot;
          lastNse = nse;
          lastAuser = intf.aUser?.previousValue;
          lastWuser = intf.wUser?.previousValue;
        }
      }

      if (transferred) {
        lastWrite = null;
        lastAddr = null;
        lastSel = null;
        lastWriteData = null;
        lastStrb = null;
        lastProt = null;
        lastNse = null;
        lastAuser = null;
        lastWuser = null;
      }

      if (selected &&
          intf.write.previousValue == LogicValue.zero &&
          strobe != null &&
          strobe.isValid &&
          strobe.toInt() > 0) {
        // strobe must not be "active" during read xfer (all low during read)
        _record('Strobe must not be active during read transfer.');
      }

      if (transferred) {
        if (accessLastCycle) {
          _record('Cannot have back-to-back accesses.');
        }

        if (intf.includeSlvErr && !intf.slvErr!.previousValue!.isValid) {
          _record('SlvErr must be valid during transfer.');
        }

        accessLastCycle = true;
      } else {
        accessLastCycle = false;
      }
    });
  }
}
