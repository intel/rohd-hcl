// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_general_decoder.dart
// Implementation of Bch General Decoder.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_berlekamp_massey.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_code.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_correction_stage.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_syndrome_calculator.dart';

/// A combinational BCH decoder parameterized by correction capacity.
///
/// The configured code must provide at least `2 * correctionCapacity`
/// consecutive syndromes. The decoder composes syndrome generation,
/// Berlekamp--Massey locator construction, Chien search, and correction.
class BchGeneralDecoder extends Module {
  /// Corrected or unchanged codeword.
  Logic get correctedCodeword => output('correctedCodeword');

  /// Systematic decoded message.
  Logic get message => output('message');

  /// Whether a nonzero syndrome was detected.
  Logic get errorDetected => output('errorDetected');

  /// Whether the correction stage accepted the locator.
  Logic get corrected => output('corrected');

  /// Whether the locator or root set was invalid.
  Logic get uncorrectable => output('uncorrectable');

  /// Creates a capacity-parameterized combinational BCH decoder.
  BchGeneralDecoder(
    Logic codeword, {
    required BchCode code,
    required int correctionCapacity,
    super.name = 'bch_general_decoder',
  }) : super(
          definitionName:
              'BchGeneralDecoder_N${code.length}_K${code.messageBits}_T'
              '$correctionCapacity',
        ) {
    if (correctionCapacity < 1) {
      throw ArgumentError.value(correctionCapacity, 'correctionCapacity');
    }
    if (code.designedDistance - 1 < correctionCapacity * 2) {
      throw ArgumentError(
        'BCH designed distance must provide twice the correction capacity '
        'in consecutive syndromes.',
      );
    }
    if (codeword.width != code.length) {
      throw PortWidthMismatchException(codeword, code.length);
    }
    final localCodeword = addInput('codeword', codeword, width: code.length);
    final syndromeCalculator = BchSyndromeCalculator(localCodeword, code: code);
    final locator = BchBerlekampMassey(
      syndromeCalculator.syndromes,
      code: code,
      correctionCapacity: correctionCapacity,
    );
    final correction = BchCorrectionStage(
      localCodeword,
      locator.locator,
      locator.locatorDegree,
      code: code,
      correctionCapacity: correctionCapacity,
    );
    final detected = syndromeCalculator.syndromes.or();

    addOutput('correctedCodeword', width: code.length) <=
        correction.correctedCodeword;
    addOutput('message', width: code.messageBits) <= correction.message;
    addOutput('errorDetected') <= detected;
    addOutput('corrected') <= detected & locator.valid & correction.valid;
    addOutput('uncorrectable') <=
        detected & (~locator.valid | correction.uncorrectable);
  }
}
