// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// protected_read_data_port.dart
// Implementation of Protected Read Data Port.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/memory/contracts/memory.dart';

/// A synchronous read port carrying decoder status with each response.
class ProtectedSynchronousReadDataPortInterface<T extends Logic>
    extends SynchronousReadDataPortInterface<T> {
  /// Decoder status for the returned data.
  Logic get errorDetected => port('errorDetected');

  /// High when the decoder corrected the returned data.
  Logic get corrected => port('corrected');

  /// High when the decoder could not reliably correct the returned data.
  Logic get uncorrectable => port('uncorrectable');

  /// Decoder syndrome or residual value.
  Logic get syndrome => port('syndrome');

  /// Number of corrected symbols or bits.
  Logic get correctionCount => port('correctionCount');

  /// Creates a status-capable synchronous read port.
  ProtectedSynchronousReadDataPortInterface(
    super.dataWidth,
    super.addrWidth, {
    int syndromeWidth = 1,
    int correctionCountWidth = 1,
  }) {
    _addStatusPorts(syndromeWidth, correctionCountWidth);
  }

  /// Creates a status-capable read port with a detached data schema.
  ProtectedSynchronousReadDataPortInterface.typed(
    super.data,
    super.addrWidth, {
    int syndromeWidth = 1,
    int correctionCountWidth = 1,
  }) : super.typed() {
    _addStatusPorts(syndromeWidth, correctionCountWidth);
  }

  void _addStatusPorts(int syndromeWidth, int correctionCountWidth) {
    if (syndromeWidth < 1 || correctionCountWidth < 1) {
      throw ArgumentError('Status widths must be positive.');
    }
    setPorts([
      Logic.port('errorDetected'),
      Logic.port('corrected'),
      Logic.port('uncorrectable'),
      Logic.port('syndrome', syndromeWidth),
      Logic.port('correctionCount', correctionCountWidth),
    ], [
      DataPortGroup.data
    ]);
  }

  /// Makes a status-capable port copy.
  @override
  ProtectedSynchronousReadDataPortInterface<T> clone() =>
      ProtectedSynchronousReadDataPortInterface<T>.typed(
        data,
        addrWidth,
        syndromeWidth: syndrome.width,
        correctionCountWidth: correctionCount.width,
      );
}
