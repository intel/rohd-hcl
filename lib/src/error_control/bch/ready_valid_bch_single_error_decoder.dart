// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_bch_single_error_decoder.dart
// Implementation of Bch Ready Valid Decoder.
//
// 2026 September 5
// Updated: 2026 December 13
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_code.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_single_error_decoder.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/adapters/ready_valid_codec.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A combinational single-error BCH decoder on a framed ready/valid channel.
///
/// Each accepted input beat is treated as one complete BCH codeword block.
/// The decoded message and [status] sideband retain the input frame markers,
/// and all output fields remain stable when the downstream channel stalls.
class ReadyValidBchSingleErrorDecoder<Input extends Logic, Output extends Logic>
    extends Module {
  /// Input codeword channel.
  late final ReadyValidCodecInterface<Input> upstream;

  /// Output message channel.
  late final ReadyValidCodecInterface<Output> downstream;

  /// Decode status associated with the output beat.
  late final CodecDecodeStatus status;

  /// Creates a framed ready/valid BCH single-error decoder.
  ReadyValidBchSingleErrorDecoder({
    required BchCode code,
    required ReadyValidCodecInterface<Input> upstream,
    required ReadyValidCodecInterface<Output> downstream,
    super.name = 'ready_valid_bch_single_error_decoder',
  }) : super(
          definitionName: widthQualifiedDefinitionName(
            'ReadyValidBchSingleErrorDecoder_${code.configurationSignature}_',
            [upstream.data, downstream.data],
          ),
        ) {
    if (upstream.data.data.width != code.length) {
      throw PortWidthMismatchException(upstream.data.data, code.length);
    }
    if (downstream.data.data.width != code.messageBits) {
      throw PortWidthMismatchException(
        downstream.data.data,
        code.messageBits,
      );
    }

    upstream.requireProviderComposableWith(downstream.contract,
        consumerName: name);
    this.upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    this.downstream = addPairInterface(downstream, PairRole.provider,
        uniquify: (original) => 'downstream_$original');

    final decoder =
        BchSingleErrorDecoder(this.upstream.data.data.packed, code: code);
    final decodedMessage = decoder.message;

    this.upstream.ready <= this.downstream.ready;
    this.downstream.valid <= this.upstream.valid;
    connectPackedPayload(this.downstream.data.data, decodedMessage);
    this.downstream.data.start <= this.upstream.data.start;
    this.downstream.data.last <= this.upstream.data.last;

    status = addTypedOutput(
      'status',
      CodecDecodeStatus(iterationWidth: code.length.bitLength).clone,
    );
    status.errorDetected <= decoder.errorDetected;
    status.corrected <= decoder.corrected;
    status.uncorrectable <= decoder.uncorrectable;
    status.frameDone <= this.downstream.data.last;
    status.iterationCount <= Const(0, width: status.iterationCount.width);
  }
}
