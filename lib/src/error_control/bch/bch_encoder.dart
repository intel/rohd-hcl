// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_encoder.dart
// Implementation of Bch Encoder.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_code.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/adapters/ready_valid_codec.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/adapters/ready_valid_metadata_adapter.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A combinational, single-block BCH encoder on a framed ready/valid channel.
///
/// Each accepted input beat is treated as one complete BCH message block.
/// Frame markers are preserved, and the output codeword is held stable whenever
/// the downstream contract stalls it.
class BchEncoder<Input extends Logic, Output extends Logic> extends Module {
  /// Creates a BCH encoder from [code].
  BchEncoder({
    required BchCode code,
    required ReadyValidCodecInterface<Input> upstream,
    required ReadyValidCodecInterface<Output> downstream,
    String name = 'bch_encoder',
  }) : super(
          name: name,
          definitionName: schemaQualifiedDefinitionName(
            'BchEncoder_${code.configurationSignature}_',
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
      throw PortWidthMismatchException(
        downstream.data.data,
        code.length,
      );
    }

    final input = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    final output = addPairInterface(downstream, PairRole.provider,
        uniquify: (original) => 'downstream_$original');
    ReadyValidMetadataAdapter<CodecFrame<Input>, CodecFrame<Output>>(
      upstream: input,
      downstream: output,
      transform: (frame) => _encodeFrame(frame, code, output.data),
      transformName: 'bch_${code.configurationSignature}',
      name: name,
    );
  }

  static CodecFrame<T> _encodeFrame<T extends Logic>(
      CodecFrame<Logic> frame, BchCode code, CodecFrame<T> prototype) {
    final shiftedMessage =
        frame.data.packed.zeroExtend(code.fullLength) << code.parityBits;
    var remainder = shiftedMessage;
    for (var exponent = code.fullLength - 1;
        exponent >= code.parityBits;
        exponent--) {
      final shiftedGenerator = Const(
          code.generatorPolynomial.coefficients << (exponent - code.parityBits),
          width: code.fullLength);
      remainder =
          mux(remainder[exponent], remainder ^ shiftedGenerator, remainder);
    }

    final fullCodeword = shiftedMessage | remainder;
    final codeword = Logic(name: 'codeword', width: code.length)
      ..gets(fullCodeword.slice(code.length - 1, 0));
    final result = prototype.cloneTyped(name: 'encoded_frame');
    connectPackedPayload(result.data, codeword);
    result.start <= frame.start;
    result.last <= frame.last;
    return result;
  }
}
