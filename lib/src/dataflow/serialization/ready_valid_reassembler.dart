// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_reassembler.dart
// Ready/valid shell for scheduled typed reassembly.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/dataflow/serialization/scheduled_reassembler_engine.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/payloads/ready_valid_frame.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/utils.dart';

export 'scheduled_reassembler_engine.dart';

/// Reconstructs one typed transaction from retained framed fragments.
typedef ReadyValidReassemblyPayloadGenerator<FragmentLogicType extends Logic,
        OutputLogicType extends Logic>
    = OutputLogicType Function(
        List<FragmentLogicType> fragments, Logic fragmentCount);

/// Collects one bounded typed frame and reconstructs one transaction.
///
/// [ScheduledReassemblerEngine] owns fragment storage, frame completion,
/// overflow handling, and reconstruction. This shell maps ready/valid
/// transfers to explicit write and release actions.
/// {@category Dataflow}
class ReadyValidReassembler<FragmentLogicType extends Logic,
    OutputLogicType extends Logic> extends Module {
  /// Maximum fragments retained for one reconstructed transaction.
  final int maximumFragments;

  /// Framed typed fragments.
  late final ReadyValidInterface<Frame<FragmentLogicType>> _upstream;

  /// Reconstructed typed transactions.
  late final IrrevocableReadyValidInterface<OutputLogicType> _downstream;

  /// Number of fragments in the currently completed transaction.
  Logic get fragmentCount => output('fragmentCount');

  /// High for one cycle when a frame exceeds [maximumFragments].
  Logic get framingError => output('framingError');

  /// Creates a bounded semantic reassembler.
  ///
  /// [generatorName] must be a stable SystemVerilog identifier unique to the
  /// generator's behavior and output schema.
  ReadyValidReassembler({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<Frame<FragmentLogicType>> upstream,
    required ReadyValidInterface<OutputLogicType> downstream,
    required this.maximumFragments,
    required ReadyValidReassemblyPayloadGenerator<FragmentLogicType,
            OutputLogicType>
        reassemblyGenerator,
    required String generatorName,
    String name = 'ready_valid_reassembler',
  }) : super(
          definitionName: 'ReadyValidReassembler_M${maximumFragments}_'
              'G${generatorName}_'
              '${payloadShapesIdentity([upstream.data, downstream.data])}',
          name: name,
        ) {
    if (maximumFragments < 1) {
      throw ArgumentError.value(
        maximumFragments,
        'maximumFragments',
        'Must be at least one.',
      );
    }
    upstream.requireProviderComposableWith(
      ReadyValidContract.validThenReady,
      consumerName: '$name upstream',
    );
    downstream.requireConsumerComposableWith(
      ReadyValidContract.readyAndValid,
      providerName: name,
    );

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final countWidth = widthFor(maximumFragments + 1);
    addOutput('fragmentCount', width: countWidth);
    addOutput('framingError');
    _upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    _downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<OutputLogicType>(
        downstream.data.cloneTyped(),
      ),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );

    final inputAccepted = Logic(name: '${name}_input_accepted');
    final outputAccepted = Logic(name: '${name}_output_accepted');
    final input = cloneTypedPayload(_upstream.data, name: '${name}_input');
    final core = ScheduledReassemblerEngine<FragmentLogicType, OutputLogicType>(
      clk: localClk,
      reset: localReset,
      fragment: input.data,
      last: input.last,
      write: inputAccepted,
      release: outputAccepted,
      clear: Const(0),
      maximumFragments: maximumFragments,
      reassemblyGenerator: reassemblyGenerator,
      generatorName: generatorName,
      name: '${name}_core',
    );
    if (!rohdPayloadsCompatible([core.data, _downstream.data],
        ignoreConstantNames: true)) {
      throw ArgumentError(
          'Generated and output transaction payloads must match.');
    }

    ReadyValidIngressAttachmentPolicy<Frame<FragmentLogicType>>(
      supportsSameCycleReplacement: true,
    ).attach(
      upstream: _upstream,
      canAccept: core.canWrite,
      accept: inputAccepted,
      payload: input,
    );
    final offer = cloneTypedPayload(_downstream.data, name: '${name}_offer');
    offer <= core.data;
    ReadyValidEgressAttachmentPolicy<OutputLogicType>().attach(
      downstream: _downstream,
      offerValid: core.outputAvailable,
      payload: offer,
      transfer: outputAccepted,
    );
    fragmentCount <= core.fragmentCount;
    framingError <= core.framingError;
  }
}
