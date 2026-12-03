// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_codec.dart
// Implementation of Ready Valid Codec.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A payload beat with explicit frame boundaries for a streaming codec.
///
/// [start] and [last] are carried with the payload and are sampled only when
/// the enclosing ready/valid interface is accepted.
class CodecFrame<LogicType extends Logic> extends LogicStructure {
  /// The codec input or output payload.
  LogicType get data => elements[0] as LogicType;

  /// High on the first beat of a frame.
  Logic get start => elements[1];

  /// High on the final beat of a frame.
  Logic get last => elements[2];

  /// Creates a framed codec payload.
  CodecFrame(LogicType data, {String? name})
      : super(
          [data, Logic(name: 'start'), Logic(name: 'last')],
          name: name ?? '${data.name}_codec_frame',
        );

  CodecFrame._clone(LogicStructure original, {String? name})
      : super(
          original.elements.map((element) => element.cloneTyped()).toList(),
          name: name ?? original.name,
        );

  @override
  CodecFrame<LogicType> clone({String? name}) =>
      CodecFrame<LogicType>._clone(this, name: name);
}

/// Decoder status carried alongside the final response beat.
class CodecDecodeStatus extends LogicStructure {
  /// Whether any error was detected in the decoded frame.
  Logic get errorDetected => elements[0];

  /// Whether the decoder corrected an error.
  Logic get corrected => elements[1];

  /// Whether the frame is not guaranteed to be correct.
  Logic get uncorrectable => elements[2];

  /// High when the response completes the frame.
  Logic get frameDone => elements[3];

  /// Current or final iterative decoder count.
  Logic get iterationCount => elements[4];

  /// Width of [iterationCount].
  final int iterationWidth;

  /// Creates a codec response status structure.
  CodecDecodeStatus({this.iterationWidth = 1, String? name})
      : super(
          [
            Logic(name: 'errorDetected'),
            Logic(name: 'corrected'),
            Logic(name: 'uncorrectable'),
            Logic(name: 'frameDone'),
            Logic(name: 'iterationCount', width: iterationWidth),
          ],
          name: name ?? 'codec_decode_status',
        );

  CodecDecodeStatus._clone(LogicStructure original,
      {required this.iterationWidth, String? name})
      : super(
          original.elements.map((element) => element.cloneTyped()).toList(),
          name: name ?? original.name,
        );

  @override
  CodecDecodeStatus clone({String? name}) => CodecDecodeStatus._clone(
        this,
        iterationWidth: iterationWidth,
        name: name,
      );
}

/// A ready/valid channel for framed codec input or output.
///
/// The default contract is irrevocable: a stalled beat, including its frame
/// markers, must remain stable until accepted.
class ReadyValidCodecInterface<LogicType extends Logic>
    extends ReadyValidInterface<CodecFrame<LogicType>> {
  /// Creates a framed codec channel.
  ReadyValidCodecInterface(
    LogicType data, {
    super.contract = ReadyValidContract.irrevocable,
    String? name,
  }) : super(
          CodecFrame<LogicType>(data, name: name),
        );

  @override
  ReadyValidCodecInterface<LogicType> clone() =>
      ReadyValidCodecInterface<LogicType>(
        cloneInterfacePayload<LogicType>(data.data),
        contract: contract,
        name: data.name,
      );
}
