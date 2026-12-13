// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_encoder.dart
// Implementation of Reed Solomon Encoder.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/arithmetic/finite_field/gf_logic.dart';
import 'package:rohd_hcl/src/error_control/reed_solomon/reed_solomon_code.dart';

/// A combinational systematic Reed--Solomon encoder.
///
/// Message symbols and codeword symbols are packed least-significant symbol
/// first. The generated codeword places parity symbols in the low positions.
class ReedSolomonEncoder extends Module {
  /// Packed systematic codeword.
  Logic get codeword => output('codeword');

  /// Creates a combinational RS encoder.
  ReedSolomonEncoder(
    Logic message, {
    required ReedSolomonCode code,
    super.name = 'reed_solomon_encoder',
  }) : super(
          definitionName:
              'ReedSolomonEncoder_N${code.length}_K${code.messageSymbols}',
        ) {
    final width = code.field.degree;
    final messageWidth = code.messageSymbols * width;
    if (message.width != messageWidth) {
      throw PortWidthMismatchException(message, messageWidth);
    }
    final localMessage = addInput('message', message, width: messageWidth);
    var work = <GfLogic>[
      for (var index = 0; index < code.paritySymbols; index++)
        GfLogic.constant(code.field.zero),
      for (var index = 0; index < code.messageSymbols; index++)
        GfLogic.of(
          localMessage.slice((index + 1) * width - 1, index * width),
          field: code.field,
        ),
    ];
    for (var index = code.length - 1; index >= code.paritySymbols; index--) {
      final scale = work[index];
      final next = List<GfLogic>.from(work);
      for (var coefficient = 0;
          coefficient <= code.paritySymbols;
          coefficient++) {
        final target = index - coefficient;
        final generator = GfLogic.constant(
          code.generatorPolynomial[code.paritySymbols - coefficient],
        );
        next[target] = next[target] + scale * generator;
      }
      work = next;
    }
    final codeword = <GfLogic>[
      ...work.take(code.paritySymbols),
      for (var index = 0; index < code.messageSymbols; index++)
        GfLogic.of(
          localMessage.slice((index + 1) * width - 1, index * width),
          field: code.field,
        ),
    ];
    addOutput('codeword', width: code.length * width).gets(codeword.rconcat());
  }
}
