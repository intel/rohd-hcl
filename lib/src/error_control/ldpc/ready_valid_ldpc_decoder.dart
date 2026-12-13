// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_ldpc_decoder.dart
// Compatible ready/valid LDPC decoder contracts and builders.
//
// 2026 December 4
// Updated: 2026 December 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_code.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_decoder.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/adapters/ready_valid_codec.dart';

export 'ldpc_decoder.dart';

/// Existing ready/valid transaction and status surface for LDPC shells.
abstract interface class ReadyValidLdpcDecoder<Input extends Logic,
    Output extends Logic> {
  /// Code descriptor accepted by the implementation.
  LdpcCode get code;

  /// Width of each input reliability value.
  int get llrWidth;

  /// Static implementation capabilities.
  LdpcDecoderContract get decoderContract;

  /// Framed encoded-block input.
  ReadyValidCodecInterface<Input> get upstream;

  /// Framed decoded-message output.
  ReadyValidCodecInterface<Output> get downstream;

  /// Status associated with downstream.
  CodecDecodeStatus get status;

  /// Best hard-decision codeword associated with downstream.
  Logic get decodedCodeword;

  /// Final syndrome associated with downstream.
  Logic get syndrome;

  /// High while the implementation owns an input block.
  Logic get busy;
}

/// Builds one LDPC shell through the packed-compatible API.
typedef ReadyValidLdpcDecoderBuilder = ReadyValidLdpcDecoder<Logic, Logic>
    Function({
  required Logic clk,
  required Logic reset,
  required LdpcCode code,
  required int llrWidth,
  required ReadyValidCodecInterface<Logic> upstream,
  required ReadyValidCodecInterface<Logic> downstream,
  required String name,
});

/// Builds an LDPC shell preserving the types of its framed ports.
typedef TypedReadyValidLdpcDecoderBuilder = ReadyValidLdpcDecoder<Input, Output>
    Function<Input extends Logic, Output extends Logic>({
  required Logic clk,
  required Logic reset,
  required LdpcCode code,
  required int llrWidth,
  required ReadyValidCodecInterface<Input> upstream,
  required ReadyValidCodecInterface<Output> downstream,
  required String name,
});

/// A compatible recipe for ready/valid LDPC decoder shells.
///
/// Use [LdpcDecoderFunctor] for a protocol-neutral action boundary.
class ReadyValidLdpcDecoderFunctor {
  final ReadyValidLdpcDecoderBuilder? _build;
  final TypedReadyValidLdpcDecoderBuilder? _buildTyped;

  /// Stable implementation identity.
  final String identity;

  /// Static capabilities of decoders built by this functor.
  final LdpcDecoderContract contract;

  /// Whether this functor can build with declared payload types.
  bool get supportsTypedPayloads => _buildTyped != null;

  /// Creates a decoder recipe with a packed-compatible builder.
  const ReadyValidLdpcDecoderFunctor({
    required this.identity,
    required this.contract,
    required ReadyValidLdpcDecoderBuilder build,
  })  : _build = build,
        _buildTyped = null;

  /// Creates a decoder recipe preserving declared payload types.
  const ReadyValidLdpcDecoderFunctor.typed({
    required this.identity,
    required this.contract,
    required TypedReadyValidLdpcDecoderBuilder build,
  })  : _build = null,
        _buildTyped = build;

  /// Instantiates a decoder through the packed-compatible API.
  ReadyValidLdpcDecoder<Logic, Logic> call({
    required Logic clk,
    required Logic reset,
    required LdpcCode code,
    required int llrWidth,
    required ReadyValidCodecInterface<Logic> upstream,
    required ReadyValidCodecInterface<Logic> downstream,
    required String name,
  }) =>
      (_build ?? _buildTyped!<Logic, Logic>)(
        clk: clk,
        reset: reset,
        code: code,
        llrWidth: llrWidth,
        upstream: upstream,
        downstream: downstream,
        name: name,
      );

  /// Instantiates a decoder with the declared types of both payloads.
  ReadyValidLdpcDecoder<Input, Output>
      buildTyped<Input extends Logic, Output extends Logic>({
    required Logic clk,
    required Logic reset,
    required LdpcCode code,
    required int llrWidth,
    required ReadyValidCodecInterface<Input> upstream,
    required ReadyValidCodecInterface<Output> downstream,
    required String name,
  }) {
    final builder = _buildTyped;
    if (builder == null) {
      throw StateError('LDPC decoder $identity does not have a typed builder.');
    }
    return builder<Input, Output>(
      clk: clk,
      reset: reset,
      code: code,
      llrWidth: llrWidth,
      upstream: upstream,
      downstream: downstream,
      name: name,
    );
  }
}
