// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// execution_writeback.dart
// Implementation of Execution Writeback.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

/// Metadata and result produced by an execution unit for writeback.
///
/// The payload is typed by [LogicType], allowing execution units to preserve
/// structured results while arbitration and fanout remain protocol-generic.
/// {@category Flow Control}
class ExecutionWritebackEvent<LogicType extends Logic> extends LogicStructure {
  /// Result produced by the execution unit.
  LogicType get result => elements[0] as LogicType;

  /// Destination register or architectural slot.
  Logic get destination => elements[1];

  /// Destination domain or register-file bank.
  Logic get domain => elements[2];

  /// High when the execution produced an exception.
  Logic get exception => elements[3];

  /// High when the result requests replay.
  Logic get replay => elements[4];

  /// Width of [destination].
  final int destinationWidth;

  /// Width of [domain].
  final int domainWidth;

  /// Creates an execution writeback event.
  ExecutionWritebackEvent(
    LogicType result, {
    required this.destinationWidth,
    required this.domainWidth,
    String? name,
  }) : super([
          result,
          Logic(name: 'destination', width: destinationWidth),
          Logic(name: 'domain', width: domainWidth),
          Logic(name: 'exception'),
          Logic(name: 'replay'),
        ], name: name ?? '${result.name}_execution_writeback') {
    if (destinationWidth < 1 || domainWidth < 1) {
      throw ArgumentError('Destination and domain widths must be positive.');
    }
  }

  ExecutionWritebackEvent._clone(
    LogicStructure original,
    this.destinationWidth,
    this.domainWidth,
    String? name,
  ) : super(
          original.elements.map((element) => element.cloneTyped()).toList(),
          name: name ?? original.name,
        );

  @override
  ExecutionWritebackEvent<LogicType> clone({String? name}) =>
      ExecutionWritebackEvent<LogicType>._clone(
        this,
        destinationWidth,
        domainWidth,
        name,
      );
}
