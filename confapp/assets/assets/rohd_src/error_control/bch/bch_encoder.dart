// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_encoder.dart
// Implementation of Bch Encoder.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/binary_math/algebra/binary_linear_transform.dart';
import 'package:rohd_hcl/src/binary_math/algebra/binary_matrix.dart';
import 'package:rohd_hcl/src/binary_math/algebra/binary_polynomial.dart';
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
class ReadyValidBchEncoder<Input extends Logic, Output extends Logic>
    extends Module {
  /// Creates a BCH encoder from [code].
  ReadyValidBchEncoder({
    required BchCode code,
    required ReadyValidCodecInterface<Input> upstream,
    required ReadyValidCodecInterface<Output> downstream,
    super.name = 'ready_valid_bch_encoder',
  }) : super(
          definitionName: widthQualifiedDefinitionName(
            'ReadyValidBchEncoder_${code.configurationSignature}_',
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
      name: 'frame_adapter',
    );
  }

  static CodecFrame<T> _encodeFrame<T extends Logic>(
      CodecFrame<Logic> frame, BchCode code, CodecFrame<T> prototype) {
    final encoder = BchEncoder(
      message: frame.data,
      codewordSchema: prototype.data,
      code: code,
    );
    final result = prototype.cloneTyped(name: 'encoded_frame');
    connectPackedPayload(result.data, encoder.codeword.packed);
    result.start <= frame.start;
    result.last <= frame.last;
    return result;
  }
}

/// A protocol-neutral combinational BCH encoder.
///
/// The message and encoded codeword retain their independently declared types.
class BchEncoder<Input extends Logic, Output extends Logic> extends Module {
  /// Registered message payload.
  late final Input message;

  /// Encoded codeword with the declared output schema.
  late final Output codeword;

  /// Creates a BCH encoder without transport or frame-handshake ports.
  BchEncoder({
    required Input message,
    required Output codewordSchema,
    required BchCode code,
    super.name = 'bch_encoder',
  }) : super(
          definitionName: widthQualifiedDefinitionName(
            'BchEncoder_${code.configurationSignature}_',
            [message, codewordSchema],
          ),
        ) {
    if (message.width != code.messageBits) {
      throw PortWidthMismatchException(message, code.messageBits);
    }
    if (codewordSchema.width != code.length) {
      throw PortWidthMismatchException(codewordSchema, code.length);
    }
    this.message = addTypedInput('message', message);
    codeword = addTypedPayloadOutput(this, 'codeword', codewordSchema);
    final packedMessage = this.message.packed;
    final generator = code.generatorPolynomial;
    var remainder = BinaryPolynomial(BigInt.one << code.parityBits) % generator;
    final parityColumns = <BigInt>[];
    for (var bit = 0; bit < code.messageBits; bit++) {
      parityColumns.add(remainder.coefficients);
      remainder = BinaryPolynomial(remainder.coefficients << 1) % generator;
    }
    final parity = BinaryLinearTransform(
      packedMessage,
      matrix:
          BinaryMatrix(parityColumns, columnCount: code.parityBits).transpose(),
    ).result;
    connectPackedPayload(codeword, [packedMessage, parity].concat());
  }
}
