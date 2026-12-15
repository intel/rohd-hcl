// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// protection_codec.dart
// Implementation of Protection Codec.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/protection/decode_status.dart';
import 'package:rohd_hcl/src/error_control/protection/ecc.dart';
import 'package:rohd_hcl/src/exceptions.dart';
import 'package:rohd_hcl/src/memory/contracts/protected_partial_write_policy.dart';

export 'package:rohd_hcl/src/memory/contracts/protected_partial_write_policy.dart';

/// Builds protected transport data from a logical payload.
typedef ProtectionEncoder<Logical extends Logic, Protected extends Logic>
    = Protected Function(Logical input);

/// Recovers a logical payload from protected transport data.
typedef ProtectionDecoder<Logical extends Logic, Protected extends Logic>
    = Logical Function(Protected input);

/// Decodes a protected payload and exposes typed correction status.
typedef ProtectionStatusDecoder<Protected extends Logic>
    = BlockDecodeStatus<Logic> Function(Protected input);

/// Creates a codec descriptor backed by the existing Hamming implementation.
ProtectionCodec<Logic, Logic> hammingProtectionCodec(
  int logicalWidth, {
  HammingType hammingType = HammingType.secded,
  String identity = 'hamming',
}) {
  if (!hammingType.hasCorrection) {
    throw ArgumentError('A Hamming protection codec must support correction.');
  }

  final prototype = HammingEccTransmitter(
    Logic(width: logicalWidth),
    hammingType: hammingType,
  );
  return ProtectionCodec<Logic, Logic>(
    identity: identity,
    logicalWidth: logicalWidth,
    protectedWidth: prototype.transmission.width,
    encode: (input) =>
        HammingEccTransmitter(input, hammingType: hammingType).transmission,
    decode: (input) =>
        HammingEccReceiver(input, hammingType: hammingType).correctedData!,
    decodeStatus: (input) =>
        HammingEccReceiver(input, hammingType: hammingType).decodeStatus,
  );
}

/// A reusable encode/decode capability for protected datapaths.
///
/// The descriptor carries no storage or protocol behavior. Existing metadata
/// adapters, registers, pipelines, queues, and memory implementations can
/// place the protected representation between [encode] and [decode].
class ProtectionCodec<Logical extends Logic, Protected extends Logic> {
  /// Stable identity for generated definition names and diagnostics.
  final String identity;

  /// Width of the logical payload.
  final int logicalWidth;

  /// Width of the protected transport payload.
  final int protectedWidth;

  /// Encodes a logical payload.
  // Function fields intentionally bind codec endpoint types in both positions.
  // ignore: unsafe_variance
  final ProtectionEncoder<Logical, Protected> encode;

  /// Decodes a protected payload.
  // Function fields intentionally bind codec endpoint types in both positions.
  // ignore: unsafe_variance
  final ProtectionDecoder<Logical, Protected> decode;

  /// Optional typed status decoder for the protected payload.
  // Function fields intentionally bind codec endpoint types in both positions.
  // ignore: unsafe_variance
  final ProtectionStatusDecoder<Protected>? decodeStatus;

  /// Creates a reusable protection capability.
  ProtectionCodec({
    required this.identity,
    required this.logicalWidth,
    required this.protectedWidth,
    required this.encode,
    required this.decode,
    this.decodeStatus,
  }) {
    if (logicalWidth < 1 || protectedWidth < 1) {
      throw RohdHclException('Protection codec widths must be positive.');
    }
  }
}

/// Describes how a protection codec is laid out across stored memory lanes.
///
/// [ProtectedPartialWritePolicy.independentLanes] is required for masked writes
/// that must not perform a read-modify-write operation. Each lane is encoded
/// and updated independently.
class ProtectedMemoryLayout {
  /// Codec applied independently to each lane.
  final ProtectionCodec<Logic, Logic> laneCodec;

  /// Number of independently protected lanes in one logical word.
  final int laneCount;

  /// Partial-write behavior for the layout.
  final ProtectedPartialWritePolicy partialWritePolicy;

  /// Creates and validates a protected memory layout.
  ProtectedMemoryLayout({
    required this.laneCodec,
    required this.laneCount,
    required this.partialWritePolicy,
  }) {
    if (laneCount < 1) {
      throw RohdHclException('Protected memory lane count must be positive.');
    }
    if (partialWritePolicy == ProtectedPartialWritePolicy.independentLanes &&
        laneCount == 1) {
      throw RohdHclException(
          'Independent-lane protection requires at least two lanes.');
    }
  }

  /// Logical width of the complete memory word.
  int get logicalWidth => laneCodec.logicalWidth * laneCount;

  /// Protected width of the complete memory word.
  int get protectedWidth => laneCodec.protectedWidth * laneCount;

  /// Encodes a packed logical word one lane at a time.
  Logic encodeWord(Logic logicalWord) {
    if (logicalWord.width != logicalWidth) {
      throw RohdHclException(
          'Logical word width must equal $logicalWidth bits.');
    }
    final bits = logicalWord.packed;
    final lanes = [
      for (var lane = 0; lane < laneCount; lane++)
        laneCodec.encode(bits.slice((lane + 1) * laneCodec.logicalWidth - 1,
            lane * laneCodec.logicalWidth)),
    ];
    return lanes.reversed.toList().concat();
  }

  /// Decodes a packed protected word one lane at a time.
  Logic decodeWord(Logic protectedWord) {
    if (protectedWord.width != protectedWidth) {
      throw RohdHclException(
          'Protected word width must equal $protectedWidth bits.');
    }
    final bits = protectedWord.packed;
    final lanes = [
      for (var lane = 0; lane < laneCount; lane++)
        laneCodec.decode(bits.slice((lane + 1) * laneCodec.protectedWidth - 1,
            lane * laneCodec.protectedWidth)),
    ];
    return lanes.reversed.toList().concat();
  }

  /// Decodes and aggregates per-lane correction status.
  ///
  /// The syndrome is the bitwise OR across lanes. The correction count sums
  /// corrected lanes' counts, but is zero if any lane is uncorrectable.
  BlockDecodeStatus<Logic>? decodeWordStatus(Logic protectedWord) {
    final decoder = laneCodec.decodeStatus;
    if (decoder == null) {
      return null;
    }
    if (protectedWord.width != protectedWidth) {
      throw RohdHclException(
          'Protected word width must equal $protectedWidth bits.');
    }
    final bits = protectedWord.packed;
    final statuses = [
      for (var lane = 0; lane < laneCount; lane++)
        decoder(bits.slice((lane + 1) * laneCodec.protectedWidth - 1,
            lane * laneCodec.protectedWidth)),
    ];
    final countWidth = statuses
        .map((lane) => (BigInt.one << lane.correctionCount.width) - BigInt.one)
        .reduce((a, b) => a + b)
        .bitLength;
    final status = BlockDecodeStatus(
      Logic(name: 'data', width: logicalWidth)
        ..gets(statuses.map((lane) => lane.data.packed).toList().rconcat()),
      syndromeWidth: statuses.first.syndrome.width,
      correctionCountWidth: countWidth,
    );
    status.syndrome <=
        statuses.map((value) => value.syndrome).reduce((a, b) => a | b);
    final uncorrectable =
        statuses.map((lane) => lane.uncorrectable).reduce((a, b) => a | b);
    final corrected =
        statuses.map((lane) => lane.corrected).reduce((a, b) => a | b);
    final totalCount = statuses
        .map((lane) => lane.correctionCount.zeroExtend(countWidth))
        .reduce((a, b) => a + b);
    status.uncorrectable <= uncorrectable;
    status.corrected <= corrected & ~uncorrectable;
    status.errorDetected <= corrected | uncorrectable;
    status.correctionCount <=
        mux(uncorrectable, Const(0, width: countWidth), totalCount);
    return status;
  }

  /// Returns whether [mask] selects complete codec lanes.
  bool acceptsMask(Logic mask) => mask.width == laneCount;

  /// Validates a partial-write request for this layout.
  void validateMask(Logic mask) {
    if (!acceptsMask(mask)) {
      throw RohdHclException(
          'Protected memory mask width must equal laneCount=$laneCount.');
    }
    if (partialWritePolicy == ProtectedPartialWritePolicy.none &&
        mask.width != 1) {
      throw RohdHclException(
          'An unprotected layout cannot use a multi-lane protection mask.');
    }
  }
}
