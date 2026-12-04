// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// byte_masked_store_forwarder.dart
// Per-byte merging from ordered store-forwarding candidates.
//
// 2026 October 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Merges bytes from ordered stores over a baseline data word.
///
/// Candidates are ordered from oldest to youngest in row-major order. Every
/// enabled byte from a younger matching store overrides the same byte from an
/// older store. This allows one result to combine bytes from several stores.
///
/// Addresses are compared after removing the byte offset implied by the data
/// width. The data width must therefore be a power-of-two number of bytes.
/// [fullCoverage] is high only when every byte in the query byte-enable mask
/// is supplied by at least one matching store.
/// {@category Flow Control}
class ByteMaskedStoreForwarder<StoreType extends ByteMaskedStore>
    extends Module {
  /// Number of forwarding candidates.
  final int candidateCount;

  /// Number of byte lanes in each candidate.
  final int byteCount;

  /// Baseline data with matching store bytes overlaid.
  Logic get mergedData => output('mergedData');

  /// Byte lanes supplied by at least one matching store.
  Logic get forwardedByteMask => output('forwardedByteMask');

  /// High when any byte is supplied by a matching store.
  Logic get anyForwarded => output('anyForwarded');

  /// High when stores supply every requested byte.
  Logic get fullCoverage => output('fullCoverage');

  /// Creates a per-byte youngest-store forwarding merge.
  ByteMaskedStoreForwarder({
    required Logic queryAddress,
    required Logic queryByteEnable,
    required Logic baseData,
    required TypedLogicArray<StoreType, LogicValue> candidates,
    super.name = 'byte_masked_store_forwarder',
  })  : candidateCount = candidates.arrayElements.length,
        byteCount = baseData.width ~/ 8,
        super(
          definitionName: 'ByteMaskedStoreForwarder_'
              'E${candidates.arrayElements.length}_'
              'A${queryAddress.width}_D${baseData.width}_'
              '${payloadShapeIdentity(candidates)}',
        ) {
    if (candidateCount < 1) {
      throw ArgumentError.value(
        candidateCount,
        'candidates',
        'Must contain at least one candidate.',
      );
    }
    if (baseData.width < 8 ||
        baseData.width % 8 != 0 ||
        (byteCount & (byteCount - 1)) != 0) {
      throw ArgumentError.value(
        baseData.width,
        'baseData',
        'Width must be a power-of-two number of bytes.',
      );
    }
    if (queryByteEnable.width != byteCount) {
      throw ArgumentError.value(
        queryByteEnable.width,
        'queryByteEnable',
        'Must contain one bit per data byte.',
      );
    }
    if (queryAddress.width <= byteCount.log2Ceil ||
        candidates.arrayElements.any(
          (candidate) =>
              candidate.address.width != queryAddress.width ||
              candidate.data.width != baseData.width ||
              candidate.byteEnable.width != byteCount,
        )) {
      throw ArgumentError(
        'Every candidate must match the query address and data geometry.',
      );
    }

    final localQueryAddress =
        addInput('queryAddress', queryAddress, width: queryAddress.width);
    final localQueryByteEnable = addInput(
      'queryByteEnable',
      queryByteEnable,
      width: queryByteEnable.width,
    );
    final localBaseData = addInput('baseData', baseData, width: baseData.width);
    final localCandidates = addTypedInput('candidates', candidates);
    final mergedData = addOutput('mergedData', width: baseData.width);
    final forwardedByteMask = addOutput('forwardedByteMask', width: byteCount);
    final anyForwarded = addOutput('anyForwarded');
    final fullCoverage = addOutput('fullCoverage');

    final offsetWidth = byteCount.log2Ceil;
    final queryWordAddress =
        localQueryAddress.getRange(offsetWidth, localQueryAddress.width);
    final mergedBytes = <Logic>[];
    final forwardedBytes = <Logic>[];
    for (var byte = 0; byte < byteCount; byte++) {
      var selected = localBaseData.getRange(byte * 8, (byte + 1) * 8);
      Logic forwarded = Const(0);
      for (final candidate in localCandidates.arrayElements) {
        final candidateWordAddress =
            candidate.address.getRange(offsetWidth, candidate.address.width);
        final select = candidate.valid &
            candidate.byteEnable[byte] &
            candidateWordAddress.eq(queryWordAddress);
        selected = mux(
          select,
          candidate.data.getRange(byte * 8, (byte + 1) * 8),
          selected,
        );
        forwarded = forwarded | select;
      }
      mergedBytes.add(selected);
      forwardedBytes.add(forwarded);
    }

    final forwardedMask =
        forwardedBytes.rconcat().named('${name}_forwarded_byte_mask');
    mergedData <= mergedBytes.rconcat();
    forwardedByteMask <= forwardedMask;
    anyForwarded <= forwardedMask.or();
    fullCoverage <=
        localQueryByteEnable.or() &
            (forwardedMask & localQueryByteEnable).eq(localQueryByteEnable);
  }
}
