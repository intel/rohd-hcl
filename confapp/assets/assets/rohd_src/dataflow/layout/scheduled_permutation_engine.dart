// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// scheduled_permutation_engine.dart
// Buffered collect/replay engine for static permutations.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/dataflow/layout/permutation_descriptor.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/utils.dart';

/// Collects a block in input order and replays it through a static permutation.
///
/// `write` captures `element` while [collecting]. `advance` consumes the
/// current permuted output while [emitting]. `clear` discards partial or
/// replaying work. The engine contains no transport ownership signals.
/// {@category Dataflow}
class ScheduledPermutationEngine<LogicType extends Logic> extends Module {
  /// Typed element input sampled by `write`.
  late final LogicType element;

  /// Current permuted output element.
  late final LogicType data;

  /// Whether the engine can capture an input element.
  Logic get collecting => output('collecting');

  /// Whether [data] contains a replayed element.
  Logic get emitting => output('emitting');

  /// Zero-based index of the replayed output element.
  Logic get outputIndex => output('outputIndex');

  /// Whether [data] is the first replayed element.
  Logic get first => output('first');

  /// Whether [data] is the final replayed element.
  Logic get last => output('last');

  /// Static output-to-source mapping used during replay.
  final PermutationDescriptor descriptor;

  /// Width of each buffered element.
  final int elementWidth;

  /// Module clock.
  @protected
  late final Logic clk;

  /// Module reset.
  @protected
  late final Logic reset;

  /// Creates a scheduled buffered permutation engine.
  ScheduledPermutationEngine({
    required Logic clk,
    required Logic reset,
    required LogicType element,
    required Logic write,
    required Logic advance,
    required Logic clear,
    required this.descriptor,
    required this.elementWidth,
    String name = 'scheduled_permutation_engine',
  }) : super(
          definitionName: 'ScheduledPermutationEngine_N${descriptor.length}_'
              'E${elementWidth}_P${descriptor.configurationSignature}_'
              '${payloadShapeIdentity(element)}',
          name: name,
        ) {
    if (elementWidth < 1 || element.width != elementWidth) {
      throw ArgumentError.value(
          elementWidth, 'elementWidth', 'Must match a positive element width.');
    }
    this.clk = addInput('clk', clk);
    this.reset = addInput('reset', reset);
    this.element = addTypedInput('element', element);
    write = addInput('write', write);
    advance = addInput('advance', advance);
    clear = addInput('clear', clear);

    final indexWidth = widthFor(descriptor.length);
    final localCollecting = Logic(name: '${name}_collecting');
    final localEmitting = Logic(name: '${name}_emitting');
    final writeIndex = Logic(name: '${name}_write_index', width: indexWidth);
    final readIndex = Logic(name: '${name}_read_index', width: indexWidth);
    // Replay selects packed slots; typed ports preserve the element schema.
    final storage = List<Logic>.generate(
      descriptor.length,
      (index) => Logic(name: '${name}_storage_$index', width: elementWidth),
    );
    data = addTypedPayloadOutput(this, 'data', this.element);
    final localLast = readIndex.eq(descriptor.length - 1);

    addOutput('collecting') <= localCollecting;
    addOutput('emitting') <= localEmitting;
    addOutput('outputIndex', width: indexWidth) <= readIndex;
    addOutput('first') <= localEmitting & readIndex.eq(0);
    addOutput('last') <= localEmitting & localLast;
    connectPackedPayload(
      data,
      [
        for (var outputIndex = 0;
            outputIndex < descriptor.length;
            outputIndex++)
          storage[descriptor.sourceIndex(outputIndex)],
      ].selectIndex(readIndex),
    );

    Sequential(this.clk, reset: this.reset, resetValues: {
      localCollecting: 1,
      localEmitting: 0,
      writeIndex: 0,
      readIndex: 0,
    }, [
      If(clear, then: [
        localCollecting < 1,
        localEmitting < 0,
        writeIndex < 0,
        readIndex < 0,
      ], orElse: [
        If(write & localCollecting, then: [
          for (var index = 0; index < descriptor.length; index++)
            If(writeIndex.eq(index), then: [
              storage[index] < this.element.packed,
            ]),
          If(writeIndex.eq(descriptor.length - 1), then: [
            localCollecting < 0,
            localEmitting < 1,
            writeIndex < 0,
            readIndex < 0,
          ], orElse: [
            writeIndex < writeIndex + 1,
          ]),
        ]),
        If(advance & localEmitting, then: [
          If(localLast, then: [
            localCollecting < 1,
            localEmitting < 0,
            readIndex < 0,
          ], orElse: [
            readIndex < readIndex + 1,
          ]),
        ]),
      ]),
    ]);
  }
}
