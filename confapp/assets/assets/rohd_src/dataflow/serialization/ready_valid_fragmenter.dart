// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_fragmenter.dart
// Ready/valid shell for scheduled typed fragmentation.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/dataflow/serialization/scheduled_fragmenter_engine.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/payloads/ready_valid_frame.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/utils.dart';

export 'scheduled_fragmenter_engine.dart';

/// Generates one fragment payload from a retained transaction and its index.
typedef ReadyValidFragmentPayloadGenerator<InputLogicType extends Logic,
        OutputLogicType extends Logic>
    = OutputLogicType Function(InputLogicType input, Logic fragmentIndex);

/// Expands each typed transaction into a bounded framed fragment sequence.
///
/// [ScheduledFragmenterEngine] owns transaction retention, count validation,
/// indexing, and payload generation. This shell maps accepted ready/valid
/// transfers to its load and advance actions. A final accepted fragment may
/// hand off directly to the next valid transaction.
/// {@category Dataflow}
class ReadyValidFragmenter<InputLogicType extends Logic,
    OutputLogicType extends Logic> extends Module {
  /// Maximum fragments emitted for one input transaction.
  final int maximumFragments;

  /// Typed transaction input.
  late final ReadyValidInterface<InputLogicType> _upstream;

  /// Framed generated fragments.
  late final IrrevocableReadyValidInterface<Frame<OutputLogicType>> _downstream;

  /// High while an input transaction is being fragmented.
  Logic get active => output('active');

  /// Current zero-based fragment index.
  Logic get fragmentIndex => output('fragmentIndex');

  /// High when an accepted input declares zero or too many fragments.
  Logic get invalidFragmentCount => output('invalidFragmentCount');

  /// Creates a semantic typed fragmenter.
  ///
  /// [generatorName] must be a stable SystemVerilog identifier unique to the
  /// generator's behavior and output schema.
  ReadyValidFragmenter({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<InputLogicType> upstream,
    required ReadyValidInterface<Frame<OutputLogicType>> downstream,
    required Logic fragmentCount,
    required this.maximumFragments,
    required ReadyValidFragmentPayloadGenerator<InputLogicType, OutputLogicType>
        fragmentGenerator,
    required String generatorName,
    String name = 'ready_valid_fragmenter',
  }) : super(
          definitionName: 'ReadyValidFragmenter_M${maximumFragments}_'
              'C${fragmentCount.width}_G${generatorName}_'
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
    final requiredCountWidth = widthFor(maximumFragments + 1);
    if (fragmentCount.width < requiredCountWidth) {
      throw ArgumentError.value(
        fragmentCount.width,
        'fragmentCount',
        'Must represent every count through $maximumFragments.',
      );
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localFragmentCount = addInput(
      'fragmentCount',
      fragmentCount,
      width: fragmentCount.width,
    );
    addOutput('active');
    addOutput(
      'fragmentIndex',
      width: widthFor(maximumFragments),
    );
    addOutput('invalidFragmentCount');
    _upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    _downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<Frame<OutputLogicType>>(
        downstream.data.cloneTyped(),
      ),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );

    final inputAccepted = Logic(name: '${name}_input_accepted');
    final outputAccepted = Logic(name: '${name}_output_accepted');
    final input = cloneTypedPayload(_upstream.data, name: '${name}_input');
    final core = ScheduledFragmenterEngine<InputLogicType, OutputLogicType>(
      clk: localClk,
      reset: localReset,
      transaction: input,
      fragmentCount: localFragmentCount,
      load: inputAccepted,
      advance: outputAccepted,
      clear: Const(0),
      maximumFragments: maximumFragments,
      fragmentGenerator: fragmentGenerator,
      generatorName: generatorName,
      name: '${name}_core',
    );
    if (!rohdPayloadsCompatible([core.data, _downstream.data.data],
        ignoreConstantNames: true)) {
      throw ArgumentError('Generated and output fragment payloads must match.');
    }

    ReadyValidIngressAttachmentPolicy<InputLogicType>(
      supportsSameCycleReplacement: true,
    ).attach(
      upstream: _upstream,
      canAccept: ~core.active | (outputAccepted & core.last),
      accept: inputAccepted,
      payload: input,
    );
    final offer = cloneTypedPayload(_downstream.data, name: '${name}_offer');
    offer.data <= core.data;
    offer.last <= core.last;
    ReadyValidEgressAttachmentPolicy<Frame<OutputLogicType>>().attach(
      downstream: _downstream,
      offerValid: core.active,
      payload: offer,
      transfer: outputAccepted,
    );
    active <= core.active;
    fragmentIndex <= core.fragmentIndex;
    invalidFragmentCount <= core.invalidFragmentCount;
  }
}
