// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// config_reed_solomon.dart
// Configurator for Reed-Solomon encoders and decoders.
//
// 2026 October 25
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Available Reed--Solomon encoding and decoding implementations.
enum ReedSolomonArchitecture {
  /// Combinational encoder.
  encoder,

  /// Framed encoder.
  readyValidEncoder,

  /// Combinational errors-only decoder.
  decoder,

  /// Framed errors-only decoder.
  readyValidDecoder,

  /// Combinational errors-and-erasures decoder.
  erasureDecoder,

  /// Framed errors-and-erasures decoder.
  erasureReadyValidDecoder,
}

/// Configures a Reed--Solomon code, interface, and correction capability.
/// {@category Component Config}
class ReedSolomonConfigurator extends Configurator {
  /// Hardware architecture and interface.
  final architectureKnob = ChoiceConfigKnob(
    ReedSolomonArchitecture.values,
    value: ReedSolomonArchitecture.decoder,
    choiceLabels: const {
      ReedSolomonArchitecture.encoder: 'Encoder',
      ReedSolomonArchitecture.readyValidEncoder: 'Encoder (Ready/Valid)',
      ReedSolomonArchitecture.decoder: 'Decoder',
      ReedSolomonArchitecture.readyValidDecoder: 'Decoder (Ready/Valid)',
      ReedSolomonArchitecture.erasureDecoder: 'Errors and Erasures Decoder',
      ReedSolomonArchitecture.erasureReadyValidDecoder:
          'Errors and Erasures Decoder (Ready/Valid)',
    },
  );

  /// Integer bitmask of the primitive binary field polynomial.
  final polynomialKnob = PositiveIntConfigKnob(value: 0xb);

  /// Number of symbols in a transmitted codeword.
  final lengthKnob = PositiveIntConfigKnob(value: 4);

  /// Number of payload symbols.
  final messageSymbolsKnob = PositiveIntConfigKnob(value: 1);

  /// First consecutive generator root.
  final firstRootKnob = NonNegativeIntConfigKnob(value: 0);

  /// Number of shortened leading symbols.
  final shorteningKnob = NonNegativeIntConfigKnob(value: 0);

  /// Unknown symbol-error correction capacity.
  final correctionCapacityKnob = PositiveIntConfigKnob(value: 1);

  /// Number of symbols indicated by the decoder's erasure mask.
  final erasureCountKnob = NonNegativeIntConfigKnob(value: 1);

  bool get _encoding => {
        ReedSolomonArchitecture.encoder,
        ReedSolomonArchitecture.readyValidEncoder,
      }.contains(architectureKnob.value);

  bool get _erasures => {
        ReedSolomonArchitecture.erasureDecoder,
        ReedSolomonArchitecture.erasureReadyValidDecoder,
      }.contains(architectureKnob.value);

  @override
  String get name => 'Reed-Solomon';

  @override
  ComponentCategory get category => ComponentCategory.errorControl;

  @override
  String get subcategory => 'reed-solomon';

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Architecture': architectureKnob,
        'Primitive Polynomial': polynomialKnob,
        'Codeword Symbols': lengthKnob,
        'Message Symbols': messageSymbolsKnob,
        'First Root': firstRootKnob,
        'Shortening': shorteningKnob,
        if (!_encoding) 'Correction Capacity': correctionCapacityKnob,
        if (_erasures) 'Erasure Count': erasureCountKnob,
      };

  @override
  Module createModule() {
    final code = ReedSolomonCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial(BigInt.from(polynomialKnob.value)),
      ),
      length: lengthKnob.value,
      messageSymbols: messageSymbolsKnob.value,
      firstRoot: firstRootKnob.value,
      shortening: shorteningKnob.value,
    );
    final messageWidth = code.messageSymbols * code.field.degree;
    final codewordWidth = code.length * code.field.degree;
    final upstream = ReadyValidCodecInterface(
      Logic(width: _encoding ? messageWidth : codewordWidth),
    );
    final downstream = ReadyValidCodecInterface(
      Logic(width: _encoding ? codewordWidth : messageWidth),
    );
    switch (architectureKnob.value) {
      case ReedSolomonArchitecture.encoder:
        return ReedSolomonEncoder(Logic(width: messageWidth), code: code);
      case ReedSolomonArchitecture.readyValidEncoder:
        return ReedSolomonReadyValidEncoder(
          code: code,
          upstream: upstream,
          downstream: downstream,
        );
      case ReedSolomonArchitecture.decoder:
        return ReedSolomonDecoder(
          Logic(width: codewordWidth),
          code: code,
          correctionCapacity: correctionCapacityKnob.value,
        );
      case ReedSolomonArchitecture.readyValidDecoder:
        return ReedSolomonReadyValidDecoder(
          code: code,
          correctionCapacity: correctionCapacityKnob.value,
          upstream: upstream,
          downstream: downstream,
        );
      case ReedSolomonArchitecture.erasureDecoder:
        return ReedSolomonErasureDecoder(
          Logic(width: codewordWidth),
          Logic(width: code.length),
          code: code,
          erasureCount: erasureCountKnob.value,
          unknownErrorCapacity: correctionCapacityKnob.value,
        );
      case ReedSolomonArchitecture.erasureReadyValidDecoder:
        return ReedSolomonErasureReadyValidDecoder(
          code: code,
          erasureCount: erasureCountKnob.value,
          unknownErrorCapacity: correctionCapacityKnob.value,
          upstream: upstream,
          downstream: downstream,
          erasureMask: Logic(width: code.length),
        );
    }
  }
}
