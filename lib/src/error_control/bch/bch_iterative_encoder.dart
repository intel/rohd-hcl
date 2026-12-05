// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_iterative_encoder.dart
// Implementation of Bch Iterative Encoder.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_code.dart';
import 'package:rohd_hcl/src/error_control/protection/codec_engine.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/adapters/ready_valid_codec.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A registered, one-entry iterative BCH encoder.
///
/// One accepted message is divided by the generator polynomial over
/// `code.fullLength - code.parityBits` clock cycles. A runtime consumption
/// control holds the completed codeword; omission schedules consumption.
class BchIterativeEncoderCore<Input extends Logic, Output extends Logic>
    extends CodecEngine<Input, Output> {
  /// Creates a registered BCH encoder.
  BchIterativeEncoderCore({
    required Logic clk,
    required Logic reset,
    required BchCode code,
    required super.accept,
    required super.inputFrame,
    required super.resultSchema,
    super.consumeResult,
    super.name = 'bch_iterative_encoder',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            'BchIterativeEncoderCore_${code.configurationSignature}_',
            [inputFrame, resultSchema],
          ),
        ) {
    if (inputFrame.data.width != code.messageBits) {
      throw PortWidthMismatchException(inputFrame.data, code.messageBits);
    }
    if (result.data.width != code.length) {
      throw PortWidthMismatchException(result.data, code.length);
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);

    final processing = Logic(name: 'processing');
    final outputValid = Logic(name: 'outputValid');
    final exponentWidth = code.fullLength.bitLength;
    final exponent = Logic(name: 'exponent', width: exponentWidth);
    final remainder = Logic(name: 'remainder', width: code.fullLength);
    final shiftedMessage =
        Logic(name: 'shiftedMessage', width: code.fullLength);
    final outputData = Logic(name: 'outputData', width: code.length);
    final outputStart = Logic(name: 'outputStart');
    final outputLast = Logic(name: 'outputLast');
    final shiftedInput =
        inputFrame.data.packed.zeroExtend(code.fullLength) << code.parityBits;
    final generator = Const(
      code.generatorPolynomial.coefficients,
      width: code.fullLength,
    );
    final divisionRemainder = mux(remainder[exponent],
        remainder ^ (generator << (exponent - code.parityBits)), remainder);
    final completed =
        processing & exponent.eq(Const(code.parityBits, width: exponentWidth));
    final outputAccepted = outputValid & resultReady;

    canAccept <= ~processing & ~outputValid;
    resultValid <= outputValid;
    connectPackedPayload(result.data, outputData);
    result.start <= outputStart;
    result.last <= outputLast;

    Sequential(localClk, reset: localReset, resetValues: {
      processing: 0,
      outputValid: 0,
      exponent: code.fullLength - 1,
    }, [
      If(outputAccepted, then: [
        outputValid < 0,
      ]),
      If(accepted, then: [
        shiftedMessage < shiftedInput,
        remainder < shiftedInput,
        exponent < code.fullLength - 1,
        outputStart < inputFrame.start,
        outputLast < inputFrame.last,
        processing < 1,
      ]),
      If(processing, then: [
        remainder < divisionRemainder,
        If(completed, then: [
          outputData <
              (shiftedMessage | divisionRemainder).slice(code.length - 1, 0),
          outputValid < 1,
          processing < 0,
        ], orElse: [
          exponent < exponent - 1,
        ]),
      ]),
    ]);
  }
}

/// Compatible ready/valid shell over [BchIterativeEncoderCore].
class BchIterativeEncoder<Input extends Logic, Output extends Logic>
    extends ReadyValidCodecEngineShell<Input, Output,
        BchIterativeEncoderCore<Input, Output>> {
  /// Creates the established registered BCH encoder boundary.
  BchIterativeEncoder({
    required super.clk,
    required super.reset,
    required BchCode code,
    required super.upstream,
    required super.downstream,
    super.name = 'bch_iterative_encoder',
  }) : super(
          supportsSameCycleReplacement: false,
          definitionName: schemaQualifiedDefinitionName(
            'BchIterativeEncoder_${code.configurationSignature}_',
            [upstream.data, downstream.data],
          ),
          buildEngine: ({
            required clk,
            required reset,
            required accept,
            required inputFrame,
            required resultSchema,
            required consumeResult,
            required name,
          }) =>
              BchIterativeEncoderCore<Input, Output>(
            clk: clk,
            reset: reset,
            code: code,
            accept: accept,
            inputFrame: inputFrame,
            resultSchema: resultSchema,
            consumeResult: consumeResult,
            name: name,
          ),
        );
}
