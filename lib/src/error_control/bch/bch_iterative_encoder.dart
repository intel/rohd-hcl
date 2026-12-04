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
import 'package:rohd_hcl/src/flow_control/ready_valid/adapters/ready_valid_codec.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A registered, one-entry iterative BCH encoder.
///
/// One accepted message beat is divided by the generator polynomial over
/// [BchCode.parityBits] clock cycles. The completed codeword remains valid and
/// stable until the downstream interface accepts it.
class BchIterativeEncoder<Input extends Logic, Output extends Logic>
    extends Module {
  /// Input message channel.
  late final ReadyValidInterface<CodecFrame<Input>> upstream;

  /// Output codeword channel.
  late final ReadyValidInterface<CodecFrame<Output>> downstream;

  /// Creates a registered BCH encoder.
  BchIterativeEncoder({
    required Logic clk,
    required Logic reset,
    required BchCode code,
    required ReadyValidCodecInterface<Input> upstream,
    required ReadyValidCodecInterface<Output> downstream,
    super.name = 'bch_iterative_encoder',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            'BchIterativeEncoder_${code.configurationSignature}_',
            [upstream.data, downstream.data],
          ),
        ) {
    if (upstream.data.data.width != code.messageBits) {
      throw PortWidthMismatchException(upstream.data.data, code.messageBits);
    }
    if (downstream.data.data.width != code.length) {
      throw PortWidthMismatchException(downstream.data.data, code.length);
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    this.downstream = addPairInterface(downstream, PairRole.provider,
        uniquify: (original) => 'downstream_$original');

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
        this.upstream.data.data.packed.zeroExtend(code.fullLength) <<
            code.parityBits;
    final generator = Const(
      code.generatorPolynomial.coefficients,
      width: code.fullLength,
    );
    final divisionRemainder = mux(remainder[exponent],
        remainder ^ (generator << (exponent - code.parityBits)), remainder);
    final accepted = this.upstream.valid & this.upstream.ready;
    final completed =
        processing & exponent.eq(Const(code.parityBits, width: exponentWidth));
    final outputAccepted = outputValid & this.downstream.ready;

    this.upstream.ready <= ~processing & ~outputValid;
    this.downstream.valid <= outputValid;
    connectPackedPayload(this.downstream.data.data, outputData);
    this.downstream.data.start <= outputStart;
    this.downstream.data.last <= outputLast;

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
        outputStart < this.upstream.data.start,
        outputLast < this.upstream.data.last,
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
