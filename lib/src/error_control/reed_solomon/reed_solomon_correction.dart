// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_correction.dart
// Implementation of Reed Solomon Correction.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/reed_solomon/reed_solomon_code.dart';

/// Combinational Reed--Solomon symbol correction and message extraction.
///
/// Received symbols and magnitudes are packed least-significant symbol first.
/// Magnitudes are expected to be zero for positions without errors.
class ReedSolomonCorrection extends Module {
  /// Corrected packed codeword.
  Logic get corrected => output('corrected');

  /// Corrected systematic message symbols.
  Logic get message => output('message');

  /// Whether the correction mask identifies at least one symbol.
  Logic get valid => output('valid');

  /// Creates a packed Reed--Solomon correction stage.
  ReedSolomonCorrection(
    Logic received,
    Logic magnitudes,
    Logic errorMask, {
    required ReedSolomonCode code,
    super.name = 'reed_solomon_correction',
  }) : super(
          definitionName:
              'ReedSolomonCorrection_N${code.length}_K${code.messageSymbols}',
        ) {
    final width = code.field.degree;
    final packedWidth = code.length * width;
    if (received.width != packedWidth) {
      throw PortWidthMismatchException(received, packedWidth);
    }
    if (magnitudes.width != packedWidth) {
      throw PortWidthMismatchException(magnitudes, packedWidth);
    }
    if (errorMask.width != code.length) {
      throw PortWidthMismatchException(errorMask, code.length);
    }
    final localReceived = addInput('received', received, width: packedWidth);
    final localMagnitudes =
        addInput('magnitudes', magnitudes, width: packedWidth);
    final localMask = addInput('errorMask', errorMask, width: code.length);
    final correctedValue = localReceived ^ localMagnitudes;
    addOutput('corrected', width: packedWidth) <= correctedValue;
    addOutput('message', width: code.messageSymbols * width) <=
        correctedValue.slice(packedWidth - 1, code.paritySymbols * width);
    addOutput('valid') <= localMask.or();
  }
}
