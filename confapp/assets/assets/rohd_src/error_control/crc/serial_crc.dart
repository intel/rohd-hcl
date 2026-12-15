// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// serial_crc.dart
// Registered serial cyclic redundancy check hardware.
//
// 2026 September 4
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/crc/parallel_crc.dart';

/// A one-bit-per-cycle specialization of [ParallelCrc].
/// {@category Error Control}
class SerialCrc extends ParallelCrc {
  /// Creates registered serial CRC hardware.
  SerialCrc({
    required super.clk,
    required super.reset,
    required Logic dataIn,
    required super.configuration,
    super.enable,
    super.clear,
    super.asyncReset,
    super.radix,
    super.name = 'serial_crc',
    super.reserveName,
    super.reserveDefinitionName,
    String? definitionName,
  }) : super(
          dataIn: _validateData(dataIn),
          definitionName: definitionName ??
              'SerialCrc_${configuration.configurationSignature}_'
                  'R${radix}_A${asyncReset ? 1 : 0}_'
                  'E${enable == null ? 0 : 1}_C${clear == null ? 0 : 1}',
        );

  static Logic _validateData(Logic dataIn) {
    if (dataIn.width != 1) {
      throw PortWidthMismatchException(dataIn, 1);
    }
    return dataIn;
  }
}
