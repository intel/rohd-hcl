// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// crossbar_core.dart
// Protocol-neutral, grant-driven crossbar.
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A combinational typed crossbar driven by parent-owned actions.
///
/// The caller supplies a legal match: bit `input * outputCount + output` of
/// `grant` connects one input to one output. No row or column may have more
/// than one grant. Port bit zero corresponds to list index zero. An offered
/// input transfers only if its matched output is serviced on the same edge.
///
/// The crossbar does not arbitrate, retain data, or advertise credit capacity.
/// The caller must provide any retention or storage its boundaries require.
/// {@category Flow Control}
class Crossbar<LogicType extends Logic> extends Module {
  /// Number of offered inputs.
  final int inputCount;

  /// Number of serviceable outputs.
  final int outputCount;

  /// One bit per input whose matched output is serviced, offer or not.
  Logic get inputCanAccept => output('inputCanAccept');

  /// One bit per input transferring its offered payload.
  Logic get inputAccepted => output('inputAccepted');

  /// One bit per output whose matched input offers a payload.
  Logic get outputOffered => output('outputOffered');

  /// One bit per output servicing an offered payload.
  Logic get outputAccepted => output('outputAccepted');

  /// Selected payloads, meaningful on ports set in [outputOffered].
  late final List<LogicType> outputData;

  /// Creates a crossbar with one action bit per input and output.
  ///
  /// `outputSchemas` optionally declares one compatible schema per output.
  /// Otherwise the first input defines the shape of every output. A packed
  /// input cannot bridge two incompatible declared input schemas.
  Crossbar({
    required List<LogicType> inputData,
    required Logic inputOffers,
    required Logic outputServices,
    required Logic grant,
    List<LogicType>? outputSchemas,
    super.name = 'crossbar',
  })  : inputCount = inputData.length,
        outputCount = outputServices.width,
        super(
          definitionName: schemaQualifiedDefinitionName(
            'Crossbar_N${inputData.length}x${outputServices.width}_',
            [...inputData, ...?outputSchemas],
          ),
        ) {
    if (inputCount == 0 ||
        outputCount == 0 ||
        inputOffers.width != inputCount ||
        grant.width != inputCount * outputCount) {
      throw ArgumentError(
        'Provide nonempty ports, one offer per input, and one grant per '
        'input/output crosspoint.',
      );
    }
    if (outputSchemas != null && outputSchemas.length != outputCount) {
      throw ArgumentError('Provide one schema per crossbar output.');
    }
    if (!rohdPayloadsCompatible(inputData, ignoreConstantNames: true) ||
        (outputSchemas?.any(
              (schema) => !rohdPayloadsCompatible([
                ...inputData,
                schema,
              ], ignoreConstantNames: true),
            ) ??
            false)) {
      throw ArgumentError(
        'Crossbar input and output schemas are incompatible.',
      );
    }

    final inputs = [
      for (var input = 0; input < inputCount; input++)
        addTypedInput('inputData$input', inputData[input]),
    ];
    final offers = addInput('inputOffers', inputOffers, width: inputCount);
    final services = addInput(
      'outputServices',
      outputServices,
      width: outputCount,
    );
    final matches = addInput('grant', grant, width: grant.width);
    outputData = List.unmodifiable([
      for (var port = 0; port < outputCount; port++)
        addTypedPayloadOutput(
          this,
          'outputData$port',
          outputSchemas?[port] ?? inputs.first,
        ),
    ]);

    Logic crosspoint(int input, int output) =>
        matches[input * outputCount + output];
    addOutput('inputCanAccept', width: inputCount) <=
        [
          for (var input = 0; input < inputCount; input++)
            [
              for (var output = 0; output < outputCount; output++)
                crosspoint(input, output) & services[output],
            ].rconcat().or(),
        ].rconcat();
    addOutput('inputAccepted', width: inputCount) <= inputCanAccept & offers;
    addOutput('outputOffered', width: outputCount) <=
        [
          for (var output = 0; output < outputCount; output++)
            [
              for (var input = 0; input < inputCount; input++)
                crosspoint(input, output) & offers[input],
            ].rconcat().or(),
        ].rconcat();
    addOutput('outputAccepted', width: outputCount) <= outputOffered & services;
    for (var output = 0; output < outputCount; output++) {
      Logic selected = inputs.last;
      for (var input = inputCount - 2; input >= 0; input--) {
        selected = mux(crosspoint(input, output), inputs[input], selected);
      }
      outputData[output] <= selected;
    }
  }
}
