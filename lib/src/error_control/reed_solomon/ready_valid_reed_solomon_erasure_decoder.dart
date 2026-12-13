// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_reed_solomon_erasure_decoder.dart
// Implementation of Reed Solomon Erasure Ready Valid Decoder.
//
// 2026 September 5
// Updated: 2026 December 13
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/reed_solomon/reed_solomon_code.dart';
import 'package:rohd_hcl/src/error_control/reed_solomon/reed_solomon_erasure_decoder.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/adapters/ready_valid_codec.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A framed ready/valid wrapper for a fixed-count erasure-aware RS decoder.
///
/// The erasure mask is metadata for the current input beat and must remain
/// stable whenever the upstream valid beat is stalled.
class ReadyValidReedSolomonErasureDecoder<Input extends Logic,
    Output extends Logic> extends Module {
  /// Input codeword channel.
  late final ReadyValidCodecInterface<Input> upstream;

  /// Output message channel.
  late final ReadyValidCodecInterface<Output> downstream;

  /// Decoder status associated with the output beat.
  late final CodecDecodeStatus status;

  /// Creates a framed ready/valid erasure-aware RS decoder.
  ReadyValidReedSolomonErasureDecoder({
    required ReedSolomonCode code,
    required int erasureCount,
    required int unknownErrorCapacity,
    required ReadyValidCodecInterface<Input> upstream,
    required ReadyValidCodecInterface<Output> downstream,
    required Logic erasureMask,
    super.name = 'ready_valid_reed_solomon_erasure_decoder',
  }) : super(
          definitionName: widthQualifiedDefinitionName(
            'ReadyValidReedSolomonErasureDecoder_'
            '${code.configurationSignature}_E${erasureCount}_'
            'T${unknownErrorCapacity}_',
            [upstream.data, downstream.data],
          ),
        ) {
    final width = code.field.degree;
    if (upstream.data.data.width != code.length * width) {
      throw PortWidthMismatchException(
        upstream.data.data,
        code.length * width,
      );
    }
    if (downstream.data.data.width != code.messageSymbols * width) {
      throw PortWidthMismatchException(
        downstream.data.data,
        code.messageSymbols * width,
      );
    }
    if (erasureMask.width != code.length) {
      throw PortWidthMismatchException(erasureMask, code.length);
    }

    upstream.requireProviderComposableWith(downstream.contract,
        consumerName: name);
    this.upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    this.downstream = addPairInterface(downstream, PairRole.provider,
        uniquify: (original) => 'downstream_$original');
    final localMask = addInput('erasureMask', erasureMask, width: code.length);

    final decoder = ReedSolomonErasureDecoder(
      this.upstream.data.data.packed,
      localMask,
      code: code,
      erasureCount: erasureCount,
      unknownErrorCapacity: unknownErrorCapacity,
    );
    this.upstream.ready <= this.downstream.ready;
    this.downstream.valid <= this.upstream.valid;
    connectPackedPayload(this.downstream.data.data, decoder.message);
    this.downstream.data.start <= this.upstream.data.start;
    this.downstream.data.last <= this.upstream.data.last;

    status = addTypedOutput(
      'status',
      CodecDecodeStatus(iterationWidth: code.length.bitLength).clone,
    );
    status.errorDetected <= decoder.errorDetected;
    status.corrected <= decoder.errorDetected & decoder.correctedValid;
    status.uncorrectable <= decoder.uncorrectable;
    status.frameDone <= this.downstream.data.last;
    status.iterationCount <= Const(0, width: status.iterationCount.width);
  }
}
