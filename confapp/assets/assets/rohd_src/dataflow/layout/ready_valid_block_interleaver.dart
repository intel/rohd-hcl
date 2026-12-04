// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_block_interleaver.dart
// Implementation of Ready Valid Block Interleaver.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/dataflow/layout/permutation_descriptor.dart';
import 'package:rohd_hcl/src/dataflow/layout/scheduled_permutation_engine.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/adapters/ready_valid_codec.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A buffered row-column block interleaver on a framed ready/valid channel.
///
/// Exactly rows times columns input beats are collected row-major before they
/// are replayed column-major. Input frame markers do not control collection.
/// The output markers and payload remain stable while stalled. The next
/// block can start only after the final output beat is accepted.
class ReadyValidBlockInterleaver<LogicType extends Logic> extends Module {
  /// Input element channel.
  late final ReadyValidCodecInterface<LogicType> _upstream;

  /// Interleaved output element channel.
  late final ReadyValidCodecInterface<LogicType> _downstream;

  /// Typed input interface.
  ReadyValidCodecInterface<LogicType> get upstream => _upstream;

  /// Typed output interface.
  ReadyValidCodecInterface<LogicType> get downstream => _downstream;

  /// Creates a clocked fixed-block interleaver.
  ReadyValidBlockInterleaver({
    required Logic clk,
    required Logic reset,
    required int rows,
    required int columns,
    required int elementWidth,
    required ReadyValidCodecInterface<LogicType> upstream,
    required ReadyValidCodecInterface<LogicType> downstream,
    super.name = 'ready_valid_block_interleaver',
  }) : super(
          definitionName: 'ReadyValidBlockInterleaver_R${rows}_C${columns}_E'
              '${elementWidth}_${payloadShapesIdentity([
                upstream.data,
                downstream.data
              ])}',
        ) {
    if (rows <= 0 || columns <= 0 || elementWidth <= 0) {
      throw ArgumentError(
          'Block dimensions and element width must be positive.');
    }
    if (upstream.data.data.width != elementWidth) {
      throw PortWidthMismatchException(upstream.data.data, elementWidth);
    }
    if (downstream.data.data.width != elementWidth) {
      throw PortWidthMismatchException(downstream.data.data, elementWidth);
    }
    if (!rohdPayloadsCompatible([upstream.data.data, downstream.data.data],
        ignoreConstantNames: true)) {
      throw ArgumentError('Input and output element payloads must match.');
    }
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    _upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    _downstream = addPairInterface(downstream, PairRole.provider,
        uniquify: (original) => 'downstream_$original');

    final write = Logic(name: '${name}_write');
    final advance = Logic(name: '${name}_advance');
    final input = cloneTypedPayload(_upstream.data, name: '${name}_input');
    final engine = ScheduledPermutationEngine<LogicType>(
      clk: localClk,
      reset: localReset,
      element: input.data,
      write: write,
      advance: advance,
      clear: Const(0),
      descriptor: PermutationDescriptor.blockInterleave(rows, columns),
      elementWidth: elementWidth,
      name: '${name}_engine',
    );

    ReadyValidIngressAttachmentPolicy<CodecFrame<LogicType>>(
      supportsSameCycleReplacement: false,
    ).attach(
      upstream: _upstream,
      canAccept: engine.collecting,
      accept: write,
      payload: input,
    );
    final offer = cloneTypedPayload(_downstream.data, name: '${name}_offer');
    connectPackedPayload(offer.data, engine.data.packed);
    offer.start <= engine.first;
    offer.last <= engine.last;
    ReadyValidEgressAttachmentPolicy<CodecFrame<LogicType>>().attach(
      downstream: _downstream,
      offerValid: engine.emitting,
      payload: offer,
      transfer: advance,
    );
  }
}
