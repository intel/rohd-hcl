// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// byte_masked_write_request.dart
// Typed word-addressed write payload with byte enables.
//
// 2026 November 23
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/memory/contracts/legacy_names.dart';

/// One word-addressed write with one enable per byte, least-significant first.
/// {@category Memory}
class ByteMaskedWriteRequest extends LogicStructure {
  /// Word address, not byte address.
  Logic get address => elements[0];

  /// Data to write.
  Logic get data => elements[1];

  /// Enables for corresponding bytes of [data].
  Logic get byteEnable => elements[2];

  /// Width of [address].
  final int addrWidth;

  /// Former name of [addrWidth].
  @Deprecated('Use addrWidth instead.')
  int get addressWidth => addrWidth;

  /// Width of [data].
  final int dataWidth;

  /// Creates a byte-masked request for a positive number of whole bytes.
  ///
  /// `addressWidth` is the deprecated former name of [addrWidth].
  ByteMaskedWriteRequest({
    required this.dataWidth,
    int? addrWidth,
    String? name,
    @Deprecated('Use addrWidth instead.') int? addressWidth,
  })  : addrWidth = resolveAddrWidth(addrWidth, addressWidth),
        super(_fields(resolveAddrWidth(addrWidth, addressWidth), dataWidth),
            name: name ?? 'byte_masked_write_request');

  static List<Logic> _fields(int addressWidth, int dataWidth) {
    if (addressWidth < 1 || dataWidth < 8 || dataWidth % 8 != 0) {
      throw ArgumentError(
        'addrWidth must be positive and dataWidth must be whole bytes.',
      );
    }
    return [
      Logic(name: 'address', width: addressWidth),
      Logic(name: 'data', width: dataWidth),
      Logic(name: 'byteEnable', width: dataWidth ~/ 8),
    ];
  }

  @override
  ByteMaskedWriteRequest clone({String? name}) => ByteMaskedWriteRequest(
      addrWidth: addrWidth, dataWidth: dataWidth, name: name ?? this.name);
}
