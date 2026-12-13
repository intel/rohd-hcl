// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// config_bch.dart
// Configurator for binary BCH encoders and decoders.
//
// 2026 October 25
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Available BCH encoding and decoding implementations.
enum BchArchitecture {
  /// Combinational framed encoder.
  encoder,

  /// Clocked, serial polynomial-division encoder.
  iterativeEncoder,

  /// Combinational single-error decoder.
  singleErrorDecoder,

  /// Combinational two-error decoder.
  twoErrorDecoder,

  /// Combinational decoder with configurable correction capacity.
  generalDecoder,

  /// Framed single-error decoder.
  readyValidDecoder,

  /// Pipelined single-error decoder.
  pipelinedDecoder,

  /// Pipelined two-error decoder.
  twoErrorPipelinedDecoder,

  /// Pipelined decoder with configurable correction capacity.
  generalPipelinedDecoder,
}

/// Configures a primitive binary BCH code and its hardware architecture.
/// {@category Component Config}
class BchConfigurator extends Configurator {
  /// Hardware architecture and interface.
  final architectureKnob = ChoiceConfigKnob(
    BchArchitecture.values,
    value: BchArchitecture.generalDecoder,
    choiceLabels: const {
      BchArchitecture.encoder: 'Encoder (Ready/Valid)',
      BchArchitecture.iterativeEncoder: 'Iterative Encoder (Ready/Valid)',
      BchArchitecture.singleErrorDecoder: 'Single-Error Decoder',
      BchArchitecture.twoErrorDecoder: 'Two-Error Decoder',
      BchArchitecture.generalDecoder: 'General Decoder',
      BchArchitecture.readyValidDecoder: 'Single-Error Decoder (Ready/Valid)',
      BchArchitecture.pipelinedDecoder: 'Single-Error Decoder (Pipelined)',
      BchArchitecture.twoErrorPipelinedDecoder: 'Two-Error Decoder (Pipelined)',
      BchArchitecture.generalPipelinedDecoder: 'General Decoder (Pipelined)',
    },
  );

  /// Integer bitmask of the primitive binary field polynomial.
  final polynomialKnob = PositiveIntConfigKnob(value: 0xb);

  /// BCH designed minimum distance.
  final designedDistanceKnob = IntConfigKnob(value: 5, minValue: 2);

  /// First consecutive generator root.
  final firstRootKnob = NonNegativeIntConfigKnob(value: 1);

  /// Number of omitted leading message bits.
  final shorteningKnob = NonNegativeIntConfigKnob(value: 0);

  /// Error capacity of general decoders.
  final correctionCapacityKnob = PositiveIntConfigKnob(value: 1);

  /// Number of pipeline stages, validated by the selected decoder.
  final pipelineDepthKnob = IntConfigKnob(value: 3, minValue: 2);

  bool get _isGeneral => {
        BchArchitecture.generalDecoder,
        BchArchitecture.generalPipelinedDecoder,
      }.contains(architectureKnob.value);

  bool get _isPipelined => {
        BchArchitecture.pipelinedDecoder,
        BchArchitecture.twoErrorPipelinedDecoder,
        BchArchitecture.generalPipelinedDecoder,
      }.contains(architectureKnob.value);

  @override
  String get name => 'BCH';

  @override
  ComponentCategory get category => ComponentCategory.errorControl;

  @override
  String get subcategory => 'bch';

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Architecture': architectureKnob,
        'Primitive Polynomial': polynomialKnob,
        'Designed Distance': designedDistanceKnob,
        'First Root': firstRootKnob,
        'Shortening': shorteningKnob,
        if (_isGeneral) 'Correction Capacity': correctionCapacityKnob,
        if (_isPipelined) 'Pipeline Depth': pipelineDepthKnob,
      };

  @override
  Module createModule() {
    final code = BchCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial(BigInt.from(polynomialKnob.value)),
      ),
      designedDistance: designedDistanceKnob.value,
      firstRoot: firstRootKnob.value,
      shortening: shorteningKnob.value,
    );
    final encoding = {
      BchArchitecture.encoder,
      BchArchitecture.iterativeEncoder,
    }.contains(architectureKnob.value);
    final upstream = ReadyValidCodecInterface(
      Logic(width: encoding ? code.messageBits : code.length),
    );
    final downstream = ReadyValidCodecInterface(
      Logic(width: encoding ? code.length : code.messageBits),
    );
    final clk = Logic(name: 'clk');
    final reset = Logic(name: 'reset');
    switch (architectureKnob.value) {
      case BchArchitecture.encoder:
        return ReadyValidBchEncoder(
            code: code, upstream: upstream, downstream: downstream);
      case BchArchitecture.iterativeEncoder:
        return ReadyValidBchIterativeEncoder(
          clk: clk,
          reset: reset,
          code: code,
          upstream: upstream,
          downstream: downstream,
        );
      case BchArchitecture.singleErrorDecoder:
        return BchSingleErrorDecoder(Logic(width: code.length), code: code);
      case BchArchitecture.twoErrorDecoder:
        return BchTwoErrorDecoder(Logic(width: code.length), code: code);
      case BchArchitecture.generalDecoder:
        return BchGeneralDecoder(
          Logic(width: code.length),
          code: code,
          correctionCapacity: correctionCapacityKnob.value,
        );
      case BchArchitecture.readyValidDecoder:
        return ReadyValidBchSingleErrorDecoder(
          code: code,
          upstream: upstream,
          downstream: downstream,
        );
      case BchArchitecture.pipelinedDecoder:
        return ReadyValidBchSingleErrorPipelinedDecoder(
          clk: clk,
          reset: reset,
          code: code,
          upstream: upstream,
          downstream: downstream,
          pipelineDepth: pipelineDepthKnob.value,
        );
      case BchArchitecture.twoErrorPipelinedDecoder:
        return ReadyValidBchTwoErrorPipelinedDecoder(
          clk: clk,
          reset: reset,
          code: code,
          upstream: upstream,
          downstream: downstream,
          pipelineDepth: pipelineDepthKnob.value,
        );
      case BchArchitecture.generalPipelinedDecoder:
        return ReadyValidBchGeneralPipelinedDecoder(
          clk: clk,
          reset: reset,
          code: code,
          correctionCapacity: correctionCapacityKnob.value,
          upstream: upstream,
          downstream: downstream,
          pipelineDepth: pipelineDepthKnob.value,
        );
    }
  }
}
