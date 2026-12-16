// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_two_error_decoder.dart
// Implementation of Bch Two Error Decoder.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_berlekamp_massey.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_code.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_correction_stage.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_syndrome_calculator.dart';

/// Combinational BCH decoder for clean and exactly-two-error codewords.
///
/// This bounded decoder composes syndrome generation, the two-error locator,
/// and Chien correction. Clean codewords pass through unchanged; non-clean
/// patterns that do not produce a valid two-error locator are uncorrectable.
class BchTwoErrorDecoder extends Module {
  /// Corrected or unchanged codeword.
  Logic get correctedCodeword => output('correctedCodeword');

  /// Systematic decoded message.
  Logic get message => output('message');

  /// Whether a nonzero syndrome was detected.
  Logic get errorDetected => output('errorDetected');

  /// Whether the bounded two-error correction was applied.
  Logic get corrected => output('corrected');

  /// Whether the received pattern is not supported by this decoder.
  Logic get uncorrectable => output('uncorrectable');

  /// Creates a bounded two-error BCH decoder.
  BchTwoErrorDecoder(
    Logic codeword, {
    required BchCode code,
    super.name = 'bch_two_error_decoder',
  }) : super(
          definitionName:
              'BchTwoErrorDecoder_N${code.length}_K${code.messageBits}',
        ) {
    if (codeword.width != code.length) {
      throw PortWidthMismatchException(codeword, code.length);
    }
    final localCodeword = addInput('codeword', codeword, width: code.length);
    final syndromeCalculator = BchSyndromeCalculator(localCodeword, code: code);
    final locator = BchBerlekampMassey(
      syndromeCalculator.syndromes,
      code: code,
      correctionCapacity: 2,
    );
    final correction = BchCorrectionStage(
      localCodeword,
      locator.locator,
      locator.locatorDegree,
      code: code,
      correctionCapacity: 2,
    );
    final detected = syndromeCalculator.syndromes.or();

    addOutput('correctedCodeword', width: code.length) <=
        correction.correctedCodeword;
    addOutput('message', width: code.messageBits) <= correction.message;
    addOutput('errorDetected') <= detected;
    addOutput('corrected') <= detected & locator.valid;
    addOutput('uncorrectable') <= detected & ~locator.valid;
  }
}
