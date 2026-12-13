// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_reed_solomon_encoder.dart
// Implementation of Reed Solomon Ready Valid Encoder.
//
// 2026 September 5
// Updated: 2026 December 13
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/reed_solomon/reed_solomon_code.dart';
import 'package:rohd_hcl/src/error_control/reed_solomon/reed_solomon_encoder.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/adapters/ready_valid_codec.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A combinational systematic RS encoder on a framed ready/valid channel.
class ReadyValidReedSolomonEncoder<Input extends Logic, Output extends Logic>
    extends Module {
  /// Input message channel.
  late final ReadyValidCodecInterface<Input> upstream;

  /// Output codeword channel.
  late final ReadyValidCodecInterface<Output> downstream;

  /// Creates a framed ready/valid RS encoder.
  ReadyValidReedSolomonEncoder({
    required ReedSolomonCode code,
    required ReadyValidCodecInterface<Input> upstream,
    required ReadyValidCodecInterface<Output> downstream,
    super.name = 'ready_valid_reed_solomon_encoder',
  }) : super(
          definitionName: widthQualifiedDefinitionName(
            'ReadyValidReedSolomonEncoder_${code.configurationSignature}_',
            [upstream.data, downstream.data],
          ),
        ) {
    final width = code.field.degree;
    if (upstream.data.data.width != code.messageSymbols * width) {
      throw PortWidthMismatchException(
        upstream.data.data,
        code.messageSymbols * width,
      );
    }
    if (downstream.data.data.width != code.length * width) {
      throw PortWidthMismatchException(
        downstream.data.data,
        code.length * width,
      );
    }
    upstream.requireProviderComposableWith(downstream.contract,
        consumerName: name);
    this.upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    this.downstream = addPairInterface(downstream, PairRole.provider,
        uniquify: (original) => 'downstream_$original');
    final encoder = ReedSolomonEncoder(
      this.upstream.data.data.packed,
      code: code,
    );
    this.upstream.ready <= this.downstream.ready;
    this.downstream.valid <= this.upstream.valid;
    connectPackedPayload(this.downstream.data.data, encoder.codeword);
    this.downstream.data.start <= this.upstream.data.start;
    this.downstream.data.last <= this.upstream.data.last;
  }
}
