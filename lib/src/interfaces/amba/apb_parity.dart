// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// apb_parity.dart
// Synthesizable APB5 odd-parity generation and qualified checking.
//
// 2026 December 4
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

String _paritySignature(ApbInterface apb, ApbDirection? direction) {
  final ports = direction == null ? apb.ports : apb.getPorts([direction]);
  return [
    for (final entry in apb.parityPayloads.entries)
      if (ports.containsKey(entry.key))
        '${entry.key}_${entry.value.map((pin) => pin.width).join('_')}',
  ].join('_');
}

void _requireParity(ApbInterface apb) {
  if (!apb.includeParity) {
    throw ArgumentError('APB parity components require includeParity: true.');
  }
}

/// Drives APB5 check pins without driving their protected payload signals.
///
/// Instantiate one generator per endpoint direction. Check pins are generated
/// continuously, including every write-data byte regardless of PSTRB.
/// {@category Interfaces}
class ApbParityGenerator extends Module {
  /// Creates an odd-parity generator for the requester or completer.
  ApbParityGenerator(
    ApbInterface apb, {
    required ApbDirection direction,
    super.name = 'apb_parity_generator',
  }) : super(
            definitionName:
                'ApbParityGenerator_${_paritySignature(apb, direction)}') {
    _requireParity(apb);
    if (direction != ApbDirection.fromRequester &&
        direction != ApbDirection.fromCompleter) {
      throw ArgumentError.value(
          direction, 'direction', 'Must be fromRequester or fromCompleter.');
    }
    final checks = apb.getPorts([direction]);
    for (final entry in apb.parityPayloads.entries) {
      if (!checks.containsKey(entry.key)) {
        continue;
      }
      final data = [
        for (final pin in entry.value)
          addInput(pin.name, pin, width: pin.width),
      ].rconcat();
      final transmitter = GroupedParityTransmitter(data, oddParity: true);
      apb.port(entry.key) <=
          (addOutput(entry.key, width: transmitter.code.width)
            ..gets(transmitter.code));
    }
  }
}

/// Checks APB5 parity in the enable windows of Arm IHI 0024E table 5-1.
///
/// Outputs are combinational indications to sample at rising PCLK edges. Reset
/// suppresses checking; idle checks still protect PSEL and optional PWAKEUP.
/// Unknown protected bits or check bits can produce an unknown error output.
/// This component neither corrects data nor changes transfer completion.
/// {@category Interfaces}
class ApbParityChecker extends Module {
  final _errors = <String, Logic>{};

  /// Qualified error output for each check signal, keyed by its APB pin name.
  Map<String, Logic> get errors => UnmodifiableMapView(_errors);

  /// Any requester-driven check reports an error in its enabled window.
  Logic get requestError => output('request_error');

  /// Any completer-driven check reports an error in its enabled window.
  Logic get responseError => output('response_error');

  /// Any enabled check reports an error.
  Logic get error => output('error');

  /// Creates a passive checker for a parity-enabled APB5 interface.
  ApbParityChecker(ApbInterface apb, {super.name = 'apb_parity_checker'})
      : super(
            definitionName: 'ApbParityChecker_${_paritySignature(apb, null)}') {
    _requireParity(apb);
    apb = addInterfacePorts(apb, inputTags: {
      ApbDirection.misc,
      ApbDirection.fromRequester,
      ApbDirection.fromCompleter,
    });
    final selected = apb.sel.rconcat().or();
    final access = selected & apb.enable;
    final transferred = access & (apb.readyPort ?? Const(1));
    final requester = apb.getPorts([ApbDirection.fromRequester]);
    final requestErrors = <Logic>[];
    final responseErrors = <Logic>[];
    for (final entry in apb.parityPayloads.entries) {
      final pin = entry.key;
      final data = entry.value.rconcat();
      final receiver = GroupedParityReceiver(
        [data, apb.port(pin)].rconcat(),
        oddParity: true,
      );
      final enabled = switch (pin) {
        'PADDRCHK' || 'PCTRLCHK' || 'PENABLECHK' || 'PAUSERCHK' => selected,
        'PWDATACHK' || 'PSTRBCHK' || 'PWUSERCHK' => selected & apb.write,
        'PREADYCHK' => access,
        'PRDATACHK' || 'PRUSERCHK' => transferred & ~apb.write,
        'PSLVERRCHK' || 'PBUSERCHK' => transferred,
        _ => Const(1), // PSELxCHK and PWAKEUPCHK are checked outside transfers.
      };
      final qualified = addOutput('${pin}_error')
        ..gets(mux(apb.resetN & enabled, receiver.error, Const(0)));
      _errors[pin] = qualified;
      (requester.containsKey(pin) ? requestErrors : responseErrors)
          .add(qualified);
    }
    addOutput('request_error') <= requestErrors.rconcat().or();
    addOutput('response_error') <= responseErrors.rconcat().or();
    addOutput('error') <= requestError | responseError;
  }
}
