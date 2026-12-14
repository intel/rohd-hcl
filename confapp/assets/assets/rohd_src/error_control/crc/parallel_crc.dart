// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// parallel_crc.dart
// Registered parallel cyclic redundancy check hardware.
//
// 2026 September 4
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/binary_math/recurrence/binary_linear_recurrence.dart';
import 'package:rohd_hcl/src/error_control/crc/crc_configuration.dart';
import 'package:rohd_hcl/src/error_control/crc/crc_descriptor.dart';

/// Accumulates a CRC over one packed input beat per enabled clock edge.
///
/// Reflected configurations consume `dataIn` bit zero first. Non-reflected
/// configurations consume its most-significant bit first. Reset and `clear`
/// restore the configured initial value.
/// {@category Error Control}
class ParallelCrc extends Module {
  /// The CRC recurrence implemented by this module.
  final CrcDescriptor descriptor;

  /// Whether reset is asynchronous.
  final bool asyncReset;

  /// Current internal, unfinalized CRC remainder.
  Logic get remainder => output('remainder');

  /// Combinational unfinalized remainder including the current input beat.
  Logic get nextRemainder => output('next_remainder');

  /// Current finalized CRC checksum.
  Logic get checksum => output('checksum');

  /// Finalized checksum including the current input beat.
  Logic get nextChecksum => output('next_checksum');

  /// Creates registered parallel CRC hardware.
  ParallelCrc({
    required Logic clk,
    required Logic reset,
    required Logic dataIn,
    required CrcConfiguration configuration,
    Logic? enable,
    Logic? clear,
    this.asyncReset = false,
    int radix = 2,
    super.name = 'parallel_crc',
    super.reserveName,
    super.reserveDefinitionName,
    String? definitionName,
  })  : descriptor = CrcDescriptor(
          configuration: configuration,
          inputWidth: dataIn.width,
        ),
        super(
          definitionName: definitionName ??
              'ParallelCrc_${configuration.configurationSignature}_'
                  'D${dataIn.width}_R${radix}_A${asyncReset ? 1 : 0}_'
                  'E${enable == null ? 0 : 1}_C${clear == null ? 0 : 1}',
        ) {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    dataIn = addInput('data_in', dataIn, width: descriptor.inputWidth);
    if (enable != null) {
      enable = addInput('enable', enable);
    }
    if (clear != null) {
      clear = addInput('clear', clear);
    }

    final recurrence = BinaryLinearRecurrence(
      clk: clk,
      reset: reset,
      dataIn: dataIn,
      descriptor: descriptor.recurrence,
      enable: enable,
      load: clear,
      loadState: clear == null
          ? null
          : Const(
              configuration.initialValue,
              width: configuration.width,
            ),
      initialState: configuration.initialValue,
      asyncReset: asyncReset,
      radix: radix,
      name: 'crcRecurrence',
    );
    addOutput('remainder', width: configuration.width) <= recurrence.state;
    addOutput('next_remainder', width: configuration.width) <=
        recurrence.nextState;
    addOutput('checksum', width: configuration.width) <=
        _finalize(recurrence.state, configuration);
    addOutput('next_checksum', width: configuration.width) <=
        _finalize(recurrence.nextState, configuration);
  }

  static Logic _finalize(Logic state, CrcConfiguration configuration) {
    final oriented = configuration.reflectOutput == configuration.reflectInput
        ? state
        : state.reversed;
    return oriented ^ Const(configuration.finalXor, width: configuration.width);
  }
}
