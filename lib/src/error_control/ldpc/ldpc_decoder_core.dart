// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ldpc_decoder_core.dart
// Protocol-neutral LDPC decoder contracts and typed engine construction.
//
// 2026 September 19
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_code.dart';
import 'package:rohd_hcl/src/error_control/protection/codec_engine.dart';
import 'package:rohd_hcl/src/error_control/protection/codec_payloads.dart';
import 'package:rohd_hcl/src/static_or_runtime_control.dart';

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

  /// Capabilities shared by the soft-decision min-sum implementations.
  const LdpcDecoderContract.minSum({
    required this.schedule,
    required this.stateStorage,
    required this.maximumIterations,
    required this.checkParallelism,
  })  : inputKind = LdpcDecoderInputKind.softDecision,
        supportsEarlyTermination = true,
        supportsNormalization = true,
        supportsOffset = true,
        supportsInPlaceRefinement = false;
}

/// Common protocol-neutral action and status surface for LDPC engines.
abstract class LdpcDecoderCore<Input extends Logic, Output extends Logic>
    extends CodecEngine<Input, Output> {
  /// Registers the typed action boundary of an LDPC decoder.
  LdpcDecoderCore({
    required super.accept,
    required super.inputFrame,
    required super.resultSchema,
    required super.definitionName,
    super.consumeResult,
    super.name,
  });

  /// Code descriptor accepted by the implementation.
  LdpcCode get code;

  /// Width of each input reliability value.
  int get llrWidth;

  /// Static implementation capabilities.
  LdpcDecoderContract get decoderContract;

  /// Status associated with [result].
  CodecDecodeStatus get status;

  /// Best hard-decision codeword associated with [result].
  Logic get decodedCodeword;

  /// Final syndrome associated with [result].
  Logic get syndrome;

  /// High while the implementation owns an input block.
  Logic get busy;
}

/// Builds an LDPC engine without requiring a transport interface.
typedef TypedLdpcDecoderCoreBuilder = LdpcDecoderCore<Input, Output>
    Function<Input extends Logic, Output extends Logic>({
  required Logic clk,
  required Logic reset,
  required LdpcCode code,
  required int llrWidth,
  required Logic accept,
  required CodecFrame<Input> inputFrame,
  required CodecFrame<Output> resultSchema,
  required StaticOrRuntimeParameter? consumeResult,
  required String name,
});

/// A named, replaceable protocol-neutral LDPC engine implementation.
class LdpcDecoderCoreFunctor {
  final TypedLdpcDecoderCoreBuilder _build;

  /// Stable implementation identity.
  final String identity;

  /// Static capabilities of decoders built by this functor.
  final LdpcDecoderContract contract;

  /// Creates an engine recipe that preserves declared payload types.
  const LdpcDecoderCoreFunctor({
    required this.identity,
    required this.contract,
    required TypedLdpcDecoderCoreBuilder build,
  }) : _build = build;

  /// Instantiates a decoder with the declared types of both payloads.
  ///
  /// Omit [consumeResult] for a scheduled consumer, or supply a runtime action
  /// to retain each result. Packed Logic remains a supported payload schema.
  LdpcDecoderCore<Input, Output>
      buildTyped<Input extends Logic, Output extends Logic>({
    required Logic clk,
    required Logic reset,
    required LdpcCode code,
    required int llrWidth,
    required Logic accept,
    required CodecFrame<Input> inputFrame,
    required CodecFrame<Output> resultSchema,
    required String name,
    StaticOrRuntimeParameter? consumeResult,
  }) =>
          _build<Input, Output>(
            clk: clk,
            reset: reset,
            code: code,
            llrWidth: llrWidth,
            accept: accept,
            inputFrame: inputFrame,
            resultSchema: resultSchema,
            consumeResult: consumeResult,
            name: name,
          );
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
