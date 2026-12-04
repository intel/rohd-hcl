// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ldpc_decoder.dart
// Replaceable LDPC decoder contracts and builders.
//
// 2026 September 19
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_code.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/adapters/ready_valid_codec.dart';

/// Kind of channel evidence accepted by an LDPC decoder.
enum LdpcDecoderInputKind {
  /// One hard bit per codeword variable.
  hardDecision,

  /// One quantized signed LLR per codeword variable.
  softDecision,
}

/// Message-passing schedule used by an LDPC decoder.
enum LdpcDecoderScheduleKind {
  /// All check messages are updated before all variable messages.
  flooding,

  /// Each check layer immediately updates its connected variable beliefs.
  layered,
}

/// Primary storage organization used for decoder state.
enum LdpcDecoderStateStorageKind {
  /// State is retained directly in registers.
  registers,

  /// State is retained behind synchronous-memory bindings.
  synchronousMemory,
}

/// Static capability description for an LDPC decoder implementation.
class LdpcDecoderContract {
  /// Kind of input evidence consumed by the decoder.
  final LdpcDecoderInputKind inputKind;

  /// Message-passing schedule.
  final LdpcDecoderScheduleKind schedule;

  /// Primary state-storage organization.
  final LdpcDecoderStateStorageKind stateStorage;

  /// Maximum number of decode iterations.
  final int maximumIterations;

  /// Number of check rows processed concurrently.
  ///
  /// Zero means the complete parity-check graph is elaborated in parallel.
  final int checkParallelism;

  /// Whether decoding can terminate before [maximumIterations].
  final bool supportsEarlyTermination;

  /// Whether check magnitudes support normalization.
  final bool supportsNormalization;

  /// Whether check magnitudes support an offset.
  final bool supportsOffset;

  /// Whether a busy decoder can absorb refined channel evidence.
  final bool supportsInPlaceRefinement;

  /// Creates an immutable decoder capability contract.
  const LdpcDecoderContract({
    required this.inputKind,
    required this.schedule,
    required this.stateStorage,
    required this.maximumIterations,
    required this.checkParallelism,
    required this.supportsEarlyTermination,
    required this.supportsNormalization,
    required this.supportsOffset,
    required this.supportsInPlaceRefinement,
  });
}

/// Common transaction and status surface for an LDPC decoder module.
abstract interface class LdpcDecoder<Input extends Logic,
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

  /// Status associated with [downstream].
  CodecDecodeStatus get status;

  /// Best hard-decision codeword associated with [downstream].
  Logic get decodedCodeword;

  /// Final syndrome associated with [downstream].
  Logic get syndrome;

  /// High while the implementation owns an input block.
  Logic get busy;
}

/// Builds one LDPC decoder through the packed-compatible API.
typedef LdpcDecoderBuilder = LdpcDecoder<Logic, Logic> Function({
  required Logic clk,
  required Logic reset,
  required LdpcCode code,
  required int llrWidth,
  required ReadyValidCodecInterface<Logic> upstream,
  required ReadyValidCodecInterface<Logic> downstream,
  required String name,
});

/// Builds one LDPC decoder while preserving the types of its framed ports.
typedef TypedLdpcDecoderBuilder = LdpcDecoder<Input, Output>
    Function<Input extends Logic, Output extends Logic>({
  required Logic clk,
  required Logic reset,
  required LdpcCode code,
  required int llrWidth,
  required ReadyValidCodecInterface<Input> upstream,
  required ReadyValidCodecInterface<Output> downstream,
  required String name,
});

/// A named, replaceable LDPC decoder implementation.
class LdpcDecoderFunctor {
  final LdpcDecoderBuilder? _build;
  final TypedLdpcDecoderBuilder? _buildTyped;

  /// Stable implementation identity.
  final String identity;

  /// Static capabilities of decoders built by this functor.
  final LdpcDecoderContract contract;

  /// Whether this functor can build with declared payload types.
  bool get supportsTypedPayloads => _buildTyped != null;

  /// Creates a decoder implementation with the packed-compatible builder.
  const LdpcDecoderFunctor({
    required this.identity,
    required this.contract,
    required LdpcDecoderBuilder build,
  })  : _build = build,
        _buildTyped = null;

  /// Creates a decoder implementation that preserves declared payload types.
  const LdpcDecoderFunctor.typed({
    required this.identity,
    required this.contract,
    required TypedLdpcDecoderBuilder build,
  })  : _build = null,
        _buildTyped = build;

  /// Instantiates a decoder through the packed-compatible API.
  LdpcDecoder<Logic, Logic> call({
    required Logic clk,
    required Logic reset,
    required LdpcCode code,
    required int llrWidth,
    required ReadyValidCodecInterface<Logic> upstream,
    required ReadyValidCodecInterface<Logic> downstream,
    required String name,
  }) {
    final builder = _build ?? _buildTyped!<Logic, Logic>;
    return builder(
      clk: clk,
      reset: reset,
      code: code,
      llrWidth: llrWidth,
      upstream: upstream,
      downstream: downstream,
      name: name,
    );
  }

  /// Instantiates a decoder with the declared types of both payloads.
  ///
  /// For a soft-decision decoder, array inputs have one signed
  /// two's-complement sample per code variable, starting at index zero.
  /// A functor created with the packed builder must instead use [call].
  LdpcDecoder<Input, Output>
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

/// Checks the declared array geometry and the packed widths of decoder ports.
void validateLdpcDecoderPayloads(
  Logic samples,
  Logic message, {
  required LdpcCode code,
  required int llrWidth,
}) {
  final inputWidth = code.length * llrWidth;
  if (samples.width != inputWidth) {
    throw PortWidthMismatchException(samples, inputWidth);
  }
  if (samples is TypedLogicArray<Logic, Object?> &&
      (samples.dimensions.length != 1 ||
          samples.dimensions.single != code.length ||
          samples.elementWidth != llrWidth)) {
    throw ArgumentError(
      'Expected ${code.length} soft samples of $llrWidth bits each.',
    );
  }
  if (message.width != code.messageBits) {
    throw PortWidthMismatchException(message, code.messageBits);
  }
}
