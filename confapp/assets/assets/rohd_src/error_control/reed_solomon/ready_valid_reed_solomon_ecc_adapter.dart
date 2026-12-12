// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_reed_solomon_ecc_adapter.dart
// Ready/valid Reed-Solomon reliability adapter.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Protects a ready/valid payload with a systematic Reed--Solomon code.
///
/// The adapter encodes each upstream payload, applies the externally supplied
/// packed symbol fault mask, and decodes the resulting codeword before
/// presenting the corrected message downstream. The mask is one field element
/// per codeword symbol, packed least-significant symbol first. It must remain
/// stable with any stalled valid input.
/// {@category Error Control}
class ReadyValidReedSolomonEccAdapter<T extends Logic> extends Module {
  /// Input channel carrying uncoded message symbols.
  late final ReadyValidInterface<T> upstream;

  /// Output channel carrying the corrected message.
  late final ReadyValidInterface<T> downstream;

  /// Reed--Solomon decode status for the current transaction.
  late final CodecDecodeStatus decodeStatus;

  /// Creates a combinational Reed--Solomon reliability adapter.
  ReadyValidReedSolomonEccAdapter({
    required ReedSolomonCode code,
    required int correctionCapacity,
    required ReadyValidInterface<T> upstream,
    required ReadyValidInterface<T> downstream,
    required Logic errorMask,
    String name = 'ready_valid_reed_solomon_ecc_adapter',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            'ReadyValidReedSolomonEccAdapter_${code.configurationSignature}_'
            'T${correctionCapacity}_',
            [upstream.data, downstream.data],
          ),
          name: name,
        ) {
    final fieldWidth = code.field.degree;
    final messageWidth = code.messageSymbols * fieldWidth;
    final codewordWidth = code.length * fieldWidth;
    if (upstream.data.width != messageWidth) {
      throw PortWidthMismatchException(upstream.data, messageWidth);
    }
    if (downstream.data.width != messageWidth) {
      throw PortWidthMismatchException(downstream.data, messageWidth);
    }
    if (!rohdPayloadsCompatible([upstream.data, downstream.data],
        allowRenamedClones: true)) {
      throw ArgumentError(
          'Upstream and downstream payloads must be compatible.');
    }
    if (errorMask.width != codewordWidth) {
      throw PortWidthMismatchException(errorMask, codewordWidth);
    }
    upstream.requireProviderComposableWith(
      downstream.contract,
      consumerName: name,
    );

    this.upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    this.downstream = addPairInterface(downstream, PairRole.provider,
        uniquify: (original) => 'downstream_$original');

    final encoder = ReedSolomonEncoder(
      this.upstream.data.packed,
      code: code,
      name: '${name}_tx',
    );
    final localErrorMask =
        addInput('errorMask', errorMask, width: codewordWidth);
    final injector = XorErrorInjector(
      encoder.codeword,
      localErrorMask,
      name: '${name}_injector',
    );
    final decoder = ReedSolomonDecoder(
      injector.result,
      code: code,
      correctionCapacity: correctionCapacity,
      name: '${name}_rx',
    );

    this.upstream.ready <= this.downstream.ready;
    this.downstream.valid <= this.upstream.valid;
    connectPackedPayload(this.downstream.data, decoder.message);

    decodeStatus = addTypedOutput(
      'decodeStatus',
      CodecDecodeStatus(iterationWidth: code.length.bitLength).clone,
    );
    decodeStatus.errorDetected <= decoder.errorDetected;
    decodeStatus.corrected <= decoder.errorDetected & decoder.correctedValid;
    decodeStatus.uncorrectable <= decoder.uncorrectable;
    decodeStatus.frameDone <= this.downstream.valid;
    decodeStatus.iterationCount <=
        Const(
          0,
          width: decodeStatus.iterationCount.width,
        );
  }
}
