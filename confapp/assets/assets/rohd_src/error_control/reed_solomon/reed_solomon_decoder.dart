// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_decoder.dart
// Implementation of Reed Solomon Decoder.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/reed_solomon/reed_solomon_berlekamp_massey.dart';
import 'package:rohd_hcl/src/error_control/reed_solomon/reed_solomon_chien_search.dart';
import 'package:rohd_hcl/src/error_control/reed_solomon/reed_solomon_code.dart';
import 'package:rohd_hcl/src/error_control/reed_solomon/reed_solomon_correction.dart';
import 'package:rohd_hcl/src/error_control/reed_solomon/reed_solomon_forney_magnitude.dart';
import 'package:rohd_hcl/src/error_control/reed_solomon/reed_solomon_syndrome_calculator.dart';

/// A combinational Reed--Solomon decoder for unknown errors.
///
/// This composition currently handles the no-erasure path. Erasure-aware
/// decoding remains decomposed into the modified-syndrome and locator stages.
class ReedSolomonDecoder extends Module {
  /// Corrected packed codeword.
  Logic get corrected => output('corrected');

  /// Corrected systematic message symbols.
  Logic get message => output('message');

  /// Whether a nonzero error mask was produced.
  Logic get errorDetected => output('errorDetected');

  /// Whether the locator and correction stages accepted the result.
  Logic get correctedValid => output('correctedValid');

  /// Whether the root count did not match the locator degree.
  Logic get uncorrectable => output('uncorrectable');

  /// Creates a no-erasure combinational Reed--Solomon decoder.
  ReedSolomonDecoder(
    Logic received, {
    required ReedSolomonCode code,
    required int correctionCapacity,
    super.name = 'reed_solomon_decoder',
  }) : super(
          definitionName:
              'ReedSolomonDecoder_N${code.length}_K${code.messageSymbols}_T'
              '$correctionCapacity',
        ) {
    if (correctionCapacity < 1) {
      throw ArgumentError.value(correctionCapacity, 'correctionCapacity');
    }
    if (code.paritySymbols < correctionCapacity * 2) {
      throw ArgumentError(
        'The parity-symbol count must provide twice the correction capacity.',
      );
    }
    final width = code.field.degree;
    final packedWidth = code.length * width;
    if (received.width != packedWidth) {
      throw PortWidthMismatchException(received, packedWidth);
    }
    final localReceived = addInput('received', received, width: packedWidth);
    final syndrome = ReedSolomonSyndromeCalculator(
      localReceived,
      code: code,
    );
    final locator = ReedSolomonBerlekampMassey(
      syndrome.syndromes,
      field: code.field,
      correctionCapacity: correctionCapacity,
    );
    final chien = ReedSolomonChienSearch(
      locator.locator,
      locator.locatorDegree,
      code: code,
      correctionCapacity: correctionCapacity,
    );
    final magnitude = ReedSolomonForneyMagnitude(
      locator.locator,
      syndrome.syndromes,
      chien.errorMask,
      code: code,
      correctionCapacity: correctionCapacity,
    );
    final correction = ReedSolomonCorrection(
      localReceived,
      magnitude.magnitudes,
      chien.errorMask,
      code: code,
    );
    addOutput('corrected', width: packedWidth) <= correction.corrected;
    addOutput('message', width: code.messageSymbols * width) <=
        correction.message;
    addOutput('errorDetected') <= syndrome.syndromes.or();
    final clean = ~syndrome.syndromes.or();
    addOutput('correctedValid') <= (locator.valid & chien.valid) | clean;
    addOutput('uncorrectable') <= locator.valid & chien.uncorrectable;
  }
}
