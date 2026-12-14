// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_read_response_buffer.dart
// Elastic response buffering for raw synchronous-memory ports.
//
// 2026 September 22
// Updated: 2026 December 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Converts raw memory responses into an irrevocable elastic output stream.
///
/// Raw synchronous-memory ports provide `{valid, data}` without response
/// `ready`. [responseReady] indicates capacity for a response in the current
/// cycle; it does not reserve space for responses to outstanding reads. The
/// controller must reserve capacity for each issued read until its response
/// is consumed. [depth] selects the number of retained response stages.
/// {@category Memory}
class MemoryReadResponseBuffer<LogicType extends Logic> extends Module {
  /// Number of raw responses that can be retained.
  final int depth;

  /// Number of responses currently retained.
  Logic get occupancy => output('occupancy');

  /// High when a raw response can be retained in the current cycle.
  Logic get responseReady => output('responseReady');

  /// High when a raw response arrives while no slot is available.
  Logic get overflow => output('overflow');

  /// Internal connection to the caller-owned buffered response interface.
  late final IrrevocableReadyValidInterface<LogicType> _downstream;

  /// Creates a raw-memory response front buffer.
  MemoryReadResponseBuffer({
    required Logic clk,
    required Logic reset,
    required Logic responseValid,
    required LogicType responseData,
    required ReadyValidInterface<LogicType> downstream,
    required this.depth,
    super.name = 'memory_read_response_buffer',
  }) : super(
          definitionName: widthQualifiedDefinitionName(
              'MemoryReadResponseBuffer_D${depth}_',
              [responseData, downstream.data]),
        ) {
    if (depth < 1) {
      throw ArgumentError.value(depth, 'depth', 'Must be positive.');
    }
    if (!rohdPayloadsCompatible([responseData, downstream.data],
        ignoreConstantNames: true)) {
      throw ArgumentError('Response and downstream payloads must match.');
    }
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localResponseValid = addInput('responseValid', responseValid);
    final localResponseData = addTypedInput('responseData', responseData);
    final countWidth = max(1, (depth + 1).log2Ceil);
    final pointerWidth = max(1, depth.log2Ceil);
    final count = Logic(name: 'count', width: countWidth);
    addOutput('occupancy', width: countWidth) <= count;
    final readPointer = Logic(name: 'read_pointer', width: pointerWidth);
    final writePointer = Logic(name: 'write_pointer', width: pointerWidth);
    final entries = List.generate(
      depth,
      (index) => localResponseData.cloneTyped(name: 'entry_$index'),
      growable: false,
    );
    _downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<LogicType>(
        downstream.data.cloneTyped(),
      ),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );

    var headData = localResponseData.cloneTyped(name: 'head');
    for (var index = depth - 1; index >= 0; index--) {
      headData = mux<LogicType>(readPointer.eq(index), entries[index], headData,
          outputGenerator: localResponseData.cloneTyped);
    }
    final responseCanBeRetained = count.lt(depth) | _downstream.ready;
    final enqueue = localResponseValid & responseCanBeRetained;
    final dequeue = _downstream.accepted;
    addOutput('responseReady') <= responseCanBeRetained;
    addOutput('overflow') <= localResponseValid & ~responseCanBeRetained;
    _downstream.valid <= count.neq(0);
    _downstream.data <= headData;

    final lastIndex = Const(depth - 1, width: pointerWidth);
    final nextReadPointer = mux(
      readPointer.eq(lastIndex),
      Const(0, width: pointerWidth),
      readPointer + 1,
    );
    final nextWritePointer = mux(
      writePointer.eq(lastIndex),
      Const(0, width: pointerWidth),
      writePointer + 1,
    );
    Sequential(localClk, reset: localReset, resetValues: {
      count: 0,
      readPointer: 0,
      writePointer: 0,
      for (final entry in entries) entry: 0,
    }, [
      If(enqueue, then: [
        for (var index = 0; index < depth; index++)
          If(writePointer.eq(index), then: [
            entries[index] < localResponseData,
          ]),
        writePointer < nextWritePointer,
      ]),
      If(dequeue, then: [readPointer < nextReadPointer]),
      If(enqueue & ~dequeue, then: [count < count + 1]),
      If(~enqueue & dequeue, then: [count < count - 1]),
    ]);
  }
}
