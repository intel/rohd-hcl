// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_ldpc_encoder.dart
// Framed ready/valid wrapper for systematic LDPC encoding.
//
// 2026 September 19
// Updated: 2026 December 13
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_code.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_encoder.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/adapters/ready_valid_codec.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

String _encoderIdentity(LdpcEncoderFunctor? implementation) =>
    implementation?.identity ?? denseLdpcEncoderFunctor.identity;

/// A combinational systematic LDPC encoder on a framed ready/valid channel.
///
/// Each accepted input beat is one complete message block. Frame markers are
/// preserved and the input contract supplies stalled-offer stability.
/// {@category Error Control}
class ReadyValidLdpcEncoder<Input extends Logic, Output extends Logic>
    extends Module {
  /// Input message channel.
  late final ReadyValidCodecInterface<Input> upstream;

  /// Output codeword channel.
  late final ReadyValidCodecInterface<Output> downstream;

  /// Creates a framed LDPC encoder.
  ReadyValidLdpcEncoder({
    required LdpcCode code,
    required ReadyValidCodecInterface<Input> upstream,
    required ReadyValidCodecInterface<Output> downstream,
    LdpcEncoderFunctor? encoderImplementation,
    super.name = 'ready_valid_ldpc_encoder',
  }) : super(
          definitionName: widthQualifiedDefinitionName(
            'ReadyValidLdpcEncoder_N${code.length}_K${code.messageBits}_'
            '${_encoderIdentity(encoderImplementation)}_'
            '${code.configurationSignature}_',
            [upstream.data, downstream.data],
          ),
        ) {
    if (upstream.data.data.width != code.messageBits) {
      throw PortWidthMismatchException(
        upstream.data.data,
        code.messageBits,
      );
    }
    if (downstream.data.data.width != code.length) {
      throw PortWidthMismatchException(downstream.data.data, code.length);
    }
    upstream.requireProviderComposableWith(downstream.contract,
        consumerName: name);
    this.upstream = addPairInterfacePorts(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    this.downstream = addPairInterfacePorts(
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );
    final selectedEncoder = encoderImplementation ?? denseLdpcEncoderFunctor;
    final encoder = selectedEncoder(
      message: this.upstream.data.data.packed,
      code: code,
      name: 'block',
    );
    this.upstream.ready <= this.downstream.ready;
    this.downstream.valid <= this.upstream.valid;
    connectPackedPayload(this.downstream.data.data, encoder.codeword);
    this.downstream.data.start <= this.upstream.data.start;
    this.downstream.data.last <= this.upstream.data.last;
  }
}
