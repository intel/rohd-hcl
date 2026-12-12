// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ldpc_encoder.dart
// Constant systematic LDPC encoding hardware.
//
// 2026 September 19
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/binary_math/algebra/binary_linear_transform.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_code.dart';

/// Common result surface for a combinational LDPC encoder.
abstract interface class LdpcEncoderImplementation {
  /// Code descriptor accepted by the implementation.
  LdpcCode get code;

  /// Encoded systematic codeword.
  Logic get codeword;
}

/// Builds one combinational LDPC encoder implementation.
typedef LdpcEncoderBuilder = LdpcEncoderImplementation Function({
  required Logic message,
  required LdpcCode code,
  required String name,
});

/// A named, replaceable LDPC encoder implementation.
class LdpcEncoderFunctor {
  final LdpcEncoderBuilder _build;

  /// Stable implementation identity.
  final String identity;

  /// Creates a named encoder implementation.
  const LdpcEncoderFunctor({
    required this.identity,
    required LdpcEncoderBuilder build,
  }) : _build = build;

  /// Instantiates the selected encoder.
  LdpcEncoderImplementation call({
    required Logic message,
    required LdpcCode code,
    required String name,
  }) =>
      _build(message: message, code: code, name: name);
}

/// Dense constant-matrix systematic encoder implementation.
final denseLdpcEncoderFunctor = LdpcEncoderFunctor(
  identity: 'denseGenerator',
  build: ({required message, required code, required name}) =>
      LdpcEncoder(message, code: code, name: name),
);

/// A combinational systematic binary LDPC encoder.
///
/// Message-bit order follows [LdpcCode.messageColumns]. The encoded codeword
/// satisfies [LdpcCode.parityCheckMatrix] by construction.
/// {@category Error Control}
class LdpcEncoder extends Module implements LdpcEncoderImplementation {
  /// Code descriptor used by this encoder.
  @override
  final LdpcCode code;

  /// Encoded systematic codeword.
  @override
  Logic get codeword => output('codeword');

  /// Creates a constant-matrix LDPC encoder.
  LdpcEncoder(
    Logic message, {
    required this.code,
    super.name = 'ldpc_encoder',
  }) : super(
          definitionName: 'LdpcEncoder_N${code.length}_K${code.messageBits}_'
              '${code.configurationSignature}',
        ) {
    if (message.width != code.messageBits) {
      throw PortWidthMismatchException(message, code.messageBits);
    }
    final localMessage = addInput('message', message, width: code.messageBits);
    final encoded = BinaryLinearTransform(
      localMessage,
      matrix: code.generatorMatrix,
      name: '${name}_generator',
    );
    addOutput('codeword', width: code.length) <= encoded.result;
  }
}
