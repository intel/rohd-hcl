// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// switch_core.dart
// Protocol-neutral, destination-routed switch.
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Selects at most one requesting input for one output of a [Switch].
///
/// Select independently of `service`; use it to advance arbitration state
/// only when a grant is taken.
typedef SwitchGrantGenerator = List<Logic> Function({
  required List<Logic> requests,
  required Logic service,
  required Logic clk,
  required Logic reset,
  required String name,
});

/// A destination-routed action switch with independent output arbitration.
///
/// The parent supplies an unsigned destination for each offered input. Each
/// output arbitrates among its requesters, and distinct outputs can transfer
/// together. The default arbiter rotates only when its output is serviced
/// with an offer. An invalid destination is reported and never transfers.
///
/// There is no data storage or packet lock. Offers can change while not
/// serviced; put retention or provisioned credit storage at the boundaries
/// that need it. Reset resets the arbitration policy, not external storage.
/// {@category Flow Control}
class Switch<LogicType extends Logic> extends Module {
  /// Number of offered inputs.
  final int inputCount;

  /// Number of serviceable outputs.
  final int outputCount;

  /// Input-major one-hot matching grants.
  Logic get grant => output('grant');

  /// One bit per input offering an out-of-range destination.
  Logic get invalidRoute => output('invalidRoute');

  /// One bit per input whose selected output is serviced.
  Logic get inputCanAccept => output('inputCanAccept');

  /// One bit per input transferring its offered payload.
  Logic get inputAccepted => output('inputAccepted');

  /// One bit per output with a selected offer.
  Logic get outputOffered => output('outputOffered');

  /// One bit per output servicing an offer.
  Logic get outputAccepted => output('outputAccepted');

  /// Selected payloads, meaningful on ports set in [outputOffered].
  late final List<LogicType> outputData;

  /// Creates an action-driven switch around a [Crossbar].
  ///
  /// Each `destinations` element must be wide enough for all output indices.
  /// Use an extra encoding if a decoder needs to report an address miss.
  /// `outputSchemas` optionally specifies compatible output shapes.
  Switch({
    required Logic clk,
    required Logic reset,
    required List<LogicType> inputData,
    required Logic inputOffers,
    required List<Logic> destinations,
    required Logic outputServices,
    SwitchGrantGenerator? grantGenerator,
    List<LogicType>? outputSchemas,
    super.name = 'routed_switch',
  })  : inputCount = inputData.length,
        outputCount = outputServices.width,
        super(
          definitionName: schemaQualifiedDefinitionName(
            'Switch_N${inputData.length}x${outputServices.width}_'
            'D${destinations.map((route) => route.width).join('x')}_',
            [...inputData, ...?outputSchemas],
          ),
        ) {
    if (inputCount == 0 ||
        outputCount == 0 ||
        inputOffers.width != inputCount ||
        destinations.length != inputCount) {
      throw ArgumentError(
        'Provide nonempty ports, with one offer and destination per input.',
      );
    }
    final indexWidth = max(1, outputCount.log2Ceil);
    if (destinations.any((destination) => destination.width < indexWidth)) {
      throw ArgumentError(
        'Each destination must be at least $indexWidth bits wide.',
      );
    }
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final offers = addInput('inputOffers', inputOffers, width: inputCount);
    final services = addInput(
      'outputServices',
      outputServices,
      width: outputCount,
    );
    final inputs = [
      for (var input = 0; input < inputCount; input++)
        addTypedInput('inputData$input', inputData[input]),
    ];
    final routes = [
      for (var input = 0; input < inputCount; input++)
        addInput(
          'destination$input',
          destinations[input],
          width: destinations[input].width,
        ),
    ];
    Logic invalid(Logic route) => route.width < outputCount.bitLength
        ? Const(0)
        : route.gte(Const(outputCount, width: route.width));
    addOutput('invalidRoute', width: inputCount) <=
        [
          for (var input = 0; input < inputCount; input++)
            offers[input] & invalid(routes[input]),
        ].rconcat();

    final perOutput = <List<Logic>>[];
    for (var output = 0; output < outputCount; output++) {
      final requests = [
        for (var input = 0; input < inputCount; input++)
          offers[input] & routes[input].eq(output),
      ];
      final arbiterName = '${name}_output_$output';
      final selected = grantGenerator == null
          ? PolicyArbiter(
              requests,
              clk: localClk,
              reset: localReset,
              policy: roundRobinArbitrationPolicy,
              advanceMode: ArbitrationAdvanceMode.onAccepted,
              accepted: services[output],
              name: arbiterName,
            ).grants
          : grantGenerator(
              requests: requests,
              service: services[output],
              clk: localClk,
              reset: localReset,
              name: arbiterName,
            );
      if (selected.length != inputCount ||
          selected.any((bit) => bit.width != 1)) {
        throw ArgumentError('Provide one grant bit per switch input.');
      }
      perOutput.add(selected);
    }
    final matches = [
      for (var input = 0; input < inputCount; input++)
        for (var output = 0; output < outputCount; output++)
          perOutput[output][input],
    ].rconcat();
    addOutput('grant', width: matches.width) <= matches;
    final crossbar = Crossbar<LogicType>(
      inputData: inputs,
      inputOffers: offers,
      outputServices: services,
      grant: matches,
      outputSchemas: outputSchemas,
      name: '${name}_crossbar',
    );
    addOutput('inputCanAccept', width: inputCount) <= crossbar.inputCanAccept;
    addOutput('inputAccepted', width: inputCount) <= crossbar.inputAccepted;
    addOutput('outputOffered', width: outputCount) <= crossbar.outputOffered;
    addOutput('outputAccepted', width: outputCount) <= crossbar.outputAccepted;
    outputData = List.unmodifiable([
      for (var port = 0; port < outputCount; port++)
        addTypedPayloadOutput(
          this,
          'outputData$port',
          crossbar.outputData[port],
        )..gets(crossbar.outputData[port]),
    ]);
  }
}
